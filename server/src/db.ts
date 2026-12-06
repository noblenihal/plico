/**
 * Accounts and the credit ledger, in Postgres.
 *
 * Balances are stored in milli-credits (integers) so metered charges of a
 * fraction of a credit add up exactly. Every change to a balance is a row in
 * `ledger`, so a balance can always be explained.
 */
import { randomInt, randomUUID } from "node:crypto";
import pg from "pg";
import { config } from "./config.js";

export const MILLI = 1000;

let pool: pg.Pool | null = null;

export function db(): pg.Pool {
  if (!pool) {
    if (!config.databaseUrl) throw new Error("DATABASE_URL is not set");
    pool = new pg.Pool({ connectionString: config.databaseUrl, max: 10 });
  }
  return pool;
}

export async function closeDb() {
  await pool?.end();
  pool = null;
}

export async function migrate(client: pg.Pool = db()) {
  await migrateBase(client);
  const { migrateDesk, migrateAssignments, seedSampleCentre } = await import("./desk/store.js");
  await migrateDesk(client);
  await migrateAssignments(client);
  const { migrateEventLog } = await import("./live/eventlog.js");
  await migrateEventLog(client);
  await seedSampleCentre();
}

async function migrateBase(client: pg.Pool) {
  await client.query(`
    create sequence if not exists signup_seq;

    create table if not exists users (
      id             text primary key,
      email          text not null unique,
      name           text not null default '',
      picture        text not null default '',
      referral_code  text not null unique,
      referred_by    text references users(id),
      balance_milli  bigint not null default 0,
      signup_number  bigint not null,
      created_at     timestamptz not null default now()
    );

    create table if not exists ledger (
      id           bigserial primary key,
      user_id      text not null references users(id),
      delta_milli  bigint not null,
      kind         text not null,
      ref          text not null default '',
      usd          numeric(12, 6) not null default 0,
      created_at   timestamptz not null default now()
    );
    create index if not exists ledger_user on ledger(user_id, created_at desc);

    -- Credit purchases through Razorpay. Credits are added once, when status turns 'paid'.
    create table if not exists payments (
      order_id     text primary key,
      user_id      text not null references users(id),
      pack_id      text not null,
      credits      integer not null,
      amount_paise integer not null,
      status       text not null default 'created',
      payment_id   text unique,
      method       text,
      created_at   timestamptz not null default now(),
      paid_at      timestamptz
    );
    create index if not exists payments_user on payments(user_id, created_at desc);

    -- Live interviews (Gemini Live). The CV and job description are never stored:
    -- the app sends them again when it reconnects. Audio is never stored.
    create table if not exists interviews (
      id             text primary key,
      user_id        text not null references users(id),
      role           text not null default '',
      state          jsonb not null default '{}'::jsonb,
      resume_handle  text,
      usd            numeric(12, 6) not null default 0,
      charged_usd    numeric(12, 6) not null default 0,
      created_at     timestamptz not null default now(),
      updated_at     timestamptz not null default now(),
      ended_at       timestamptz
    );
    create index if not exists interviews_user on interviews(user_id, created_at desc);
    alter table interviews add column if not exists report jsonb;
    alter table interviews add column if not exists report_status text;
    alter table interviews add column if not exists report_job text;
    alter table interviews add column if not exists report_started_at timestamptz;
    alter table interviews add column if not exists feedback jsonb;

    -- Every Live turn's token usage, priced by modality.
    create table if not exists live_usage (
      id            bigserial primary key,
      interview_id  text not null,
      panelist      text not null default '',
      text_in       integer not null default 0,
      audio_in      integer not null default 0,
      text_out      integer not null default 0,
      audio_out     integer not null default 0,
      thinking      integer not null default 0,
      usd           numeric(12, 6) not null default 0,
      created_at    timestamptz not null default now()
    );
    create index if not exists live_usage_interview on live_usage(interview_id);

    -- What people teach and how: one row per step of a class.
    create table if not exists class_events (
      id          bigserial primary key,
      user_id     text not null references users(id),
      session     text,
      kind        text not null,
      topic       text not null default '',
      data        jsonb not null default '{}'::jsonb,
      created_at  timestamptz not null default now()
    );
    create index if not exists class_events_user on class_events(user_id, created_at desc);
    create index if not exists class_events_session on class_events(session, created_at);
  `);
}

/* ------------------------------------------------------------ payments -- */

export async function recordOrder(p: {
  orderId: string;
  userId: string;
  packId: string;
  credits: number;
  amountPaise: number;
}) {
  await db().query(
    "insert into payments (order_id, user_id, pack_id, credits, amount_paise) values ($1, $2, $3, $4, $5)",
    [p.orderId, p.userId, p.packId, p.credits, p.amountPaise],
  );
}

export async function getOrder(orderId: string) {
  const r = await db().query("select * from payments where order_id = $1", [orderId]);
  const o = r.rows[0];
  if (!o) return null;
  return {
    orderId: o.order_id as string,
    userId: o.user_id as string,
    packId: o.pack_id as string,
    credits: Number(o.credits),
    amountPaise: Number(o.amount_paise),
    status: o.status as string,
  };
}

/**
 * Marks an order paid and adds its credits, exactly once: the checkout, a retry and
 * the webhook can all arrive, and only the first one credits.
 */
export async function settleOrder(orderId: string, paymentId: string, method = "") {
  const client = await db().connect();
  try {
    await client.query("begin");
    const r = await client.query(
      `update payments set status = 'paid', payment_id = $2, method = nullif($3, ''), paid_at = now()
        where order_id = $1 and status <> 'paid'
        returning user_id, credits, pack_id`,
      [orderId, paymentId, method],
    );
    let credited = 0;
    let userId = "";
    if (r.rows[0]) {
      userId = r.rows[0].user_id as string;
      credited = Number(r.rows[0].credits);
      await client.query("update users set balance_milli = balance_milli + $2 where id = $1", [userId, credited * MILLI]);
      await client.query(
        "insert into ledger (user_id, delta_milli, kind, ref) values ($1, $2, 'purchase', $3)",
        [userId, credited * MILLI, `${r.rows[0].pack_id}:${orderId}`],
      );
    } else {
      const o = await client.query("select user_id from payments where order_id = $1", [orderId]);
      userId = (o.rows[0]?.user_id as string) ?? "";
    }
    await client.query("commit");
    const bal = userId ? await client.query("select balance_milli from users where id = $1", [userId]) : null;
    return { credited, balance: Number(bal?.rows[0]?.balance_milli ?? 0) / MILLI };
  } catch (err) {
    await client.query("rollback").catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

/* --------------------------------------------------------- class log -- */

/**
 * One step of a class: the topic picked, what the teacher said, the questions
 * raised, each answer and its verdict, the report. Never blocks the request.
 */
export async function logClassEvent(e: {
  userId: string;
  session: string | null;
  kind: string;
  topic: string;
  data: Record<string, unknown>;
}) {
  try {
    await db().query(
      "insert into class_events (user_id, session, kind, topic, data) values ($1, $2, $3, $4, $5)",
      [e.userId, e.session || null, e.kind, e.topic.slice(0, 200), JSON.stringify(e.data)],
    );
  } catch (err) {
    console.warn("class log failed:", (err as Error).message);
  }
}

/* ---------------------------------------------------------------- users -- */

export interface User {
  id: string;
  email: string;
  name: string;
  picture: string;
  referralCode: string;
  referredBy: string | null;
  balanceMilli: number;
  signupNumber: number;
  createdAt: Date;
}

const row = (r: Record<string, unknown>): User => ({
  id: r.id as string,
  email: r.email as string,
  name: r.name as string,
  picture: r.picture as string,
  referralCode: r.referral_code as string,
  referredBy: (r.referred_by as string | null) ?? null,
  balanceMilli: Number(r.balance_milli),
  signupNumber: Number(r.signup_number),
  createdAt: r.created_at as Date,
});

export async function getUser(id: string): Promise<User | null> {
  const r = await db().query("select * from users where id = $1", [id]);
  return r.rows[0] ? row(r.rows[0]) : null;
}

// No 0/O/1/I/L, so a code read out loud or typed from a screenshot works.
const CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
export function newReferralCode(length = 6): string {
  let s = "";
  for (let i = 0; i < length; i++) s += CODE_ALPHABET[randomInt(CODE_ALPHABET.length)];
  return s;
}

export function normaliseCode(code: string): string {
  return code.trim().toUpperCase().replace(/[^A-Z0-9]/g, "");
}

/** A guest: a new account with its own credits, no email, and no signup number. */
export async function signInGuest(credits: number): Promise<SignInResult> {
  const client = await db().connect();
  try {
    await client.query("begin");
    const id = `guest:${randomUUID()}`;
    let created: User | null = null;
    for (let attempt = 0; attempt < 5 && !created; attempt++) {
      try {
        await client.query("savepoint code");
        const r = await client.query(
          `insert into users (id, email, name, picture, referral_code, signup_number)
           values ($1, $2, 'Guest', '', $3, 0) returning *`,
          [id, `${id.slice(6)}@guest.plico.live`, newReferralCode()],
        );
        created = row(r.rows[0]);
      } catch (err) {
        await client.query("rollback to savepoint code");
        if ((err as { code?: string }).code !== "23505") throw err;
      }
    }
    if (!created) throw new Error("Could not allocate a referral code");
    const grants: SignInResult["grants"] = [];
    if (credits > 0) {
      await grant(client, created.id, credits, "guest_bonus", "guest");
      grants.push({ kind: "guest_bonus", credits });
    }
    const fresh = await client.query("select * from users where id = $1", [created.id]);
    await client.query("commit");
    return { user: row(fresh.rows[0]), created: true, grants };
  } catch (err) {
    await client.query("rollback").catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

export interface SignInResult {
  user: User;
  created: boolean;
  grants: { kind: string; credits: number }[];
}

/**
 * Finds or creates a user. A new user gets the signup bonus if they are among
 * the first SIGNUP_BONUS_LIMIT, and both sides of a valid referral are paid.
 */
export async function signIn(profile: {
  id: string;
  email: string;
  name: string;
  picture: string;
  referralCode?: string;
}): Promise<SignInResult> {
  const client = await db().connect();
  try {
    await client.query("begin");
    const existing = await client.query("select * from users where id = $1 for update", [profile.id]);
    if (existing.rows[0]) {
      const r = await client.query(
        "update users set name = $2, picture = $3 where id = $1 returning *",
        [profile.id, profile.name, profile.picture],
      );
      await client.query("commit");
      return { user: row(r.rows[0]), created: false, grants: [] };
    }

    const seq = await client.query("select nextval('signup_seq') as n");
    const signupNumber = Number(seq.rows[0].n);

    let created: User | null = null;
    for (let attempt = 0; attempt < 5 && !created; attempt++) {
      try {
        await client.query("savepoint code");
        const r = await client.query(
          `insert into users (id, email, name, picture, referral_code, signup_number)
           values ($1, $2, $3, $4, $5, $6) returning *`,
          [profile.id, profile.email, profile.name, profile.picture, newReferralCode(), signupNumber],
        );
        created = row(r.rows[0]);
      } catch (err) {
        await client.query("rollback to savepoint code");
        if ((err as { code?: string }).code !== "23505") throw err;
        // Unique clash: a code (retry) or the email (another sign-in method).
        if (String((err as { constraint?: string }).constraint).includes("email")) throw err;
      }
    }
    if (!created) throw new Error("Could not allocate a referral code");

    const grants: SignInResult["grants"] = [];
    if (signupNumber <= config.accounts.signupBonusLimit && config.accounts.signupBonus > 0) {
      await grant(client, created.id, config.accounts.signupBonus, "signup_bonus", `#${signupNumber}`);
      grants.push({ kind: "signup_bonus", credits: config.accounts.signupBonus });
    }
    if (profile.referralCode) {
      const g = await applyReferralTx(client, created, profile.referralCode);
      if (g.ok) grants.push({ kind: "referred_bonus", credits: config.accounts.referralNewUser });
    }

    const fresh = await client.query("select * from users where id = $1", [created.id]);
    await client.query("commit");
    return { user: row(fresh.rows[0]), created: true, grants };
  } catch (err) {
    await client.query("rollback").catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

async function grant(
  client: pg.PoolClient,
  userId: string,
  credits: number,
  kind: string,
  ref: string,
) {
  const milli = Math.round(credits * MILLI);
  await client.query("update users set balance_milli = balance_milli + $2 where id = $1", [userId, milli]);
  await client.query(
    "insert into ledger (user_id, delta_milli, kind, ref) values ($1, $2, $3, $4)",
    [userId, milli, kind, ref],
  );
}

export type ReferralOutcome =
  | { ok: true }
  | { ok: false; reason: "invalid" | "own_code" | "already_referred" | "too_late" | "referrer_capped" };

async function applyReferralTx(client: pg.PoolClient, user: User, rawCode: string): Promise<ReferralOutcome> {
  const code = normaliseCode(rawCode);
  if (!code) return { ok: false, reason: "invalid" };
  if (user.referredBy) return { ok: false, reason: "already_referred" };
  if (code === user.referralCode) return { ok: false, reason: "own_code" };
  const ageDays = (Date.now() - user.createdAt.getTime()) / 86_400_000;
  if (ageDays > config.accounts.referralWindowDays) return { ok: false, reason: "too_late" };

  const ref = await client.query("select * from users where referral_code = $1 for update", [code]);
  if (!ref.rows[0]) return { ok: false, reason: "invalid" };
  const referrer = row(ref.rows[0]);
  if (referrer.id === user.id) return { ok: false, reason: "own_code" };

  const count = await client.query("select count(*)::int as n from users where referred_by = $1", [referrer.id]);
  const capped = count.rows[0].n >= config.accounts.referralMaxPerUser;

  const set = await client.query(
    "update users set referred_by = $2 where id = $1 and referred_by is null",
    [user.id, referrer.id],
  );
  if (set.rowCount === 0) return { ok: false, reason: "already_referred" };

  if (config.accounts.referralNewUser > 0) {
    await grant(client, user.id, config.accounts.referralNewUser, "referred_bonus", referrer.id);
  }
  if (!capped && config.accounts.referralReferrer > 0) {
    await grant(client, referrer.id, config.accounts.referralReferrer, "referral_bonus", user.id);
  }
  return { ok: true };
}

/** Applies a referral code after sign-up (within the referral window). */
export async function applyReferral(userId: string, code: string): Promise<ReferralOutcome> {
  const client = await db().connect();
  try {
    await client.query("begin");
    const u = await client.query("select * from users where id = $1 for update", [userId]);
    if (!u.rows[0]) throw new Error("No such user");
    const out = await applyReferralTx(client, row(u.rows[0]), code);
    await client.query(out.ok ? "commit" : "rollback");
    return out;
  } catch (err) {
    await client.query("rollback").catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

/* --------------------------------------------------------------- credits -- */

/** Deducts the real cost of a call. Returns credits charged and the new balance. */
export async function charge(
  userId: string,
  usd: number,
  ref: string,
): Promise<{ charged: number; balance: number }> {
  const milli = Math.round((usd / config.accounts.usdPerCredit) * MILLI);
  if (milli <= 0) {
    const u = await getUser(userId);
    return { charged: 0, balance: (u?.balanceMilli ?? 0) / MILLI };
  }
  const client = await db().connect();
  try {
    await client.query("begin");
    const r = await client.query(
      "update users set balance_milli = balance_milli - $2 where id = $1 returning balance_milli",
      [userId, milli],
    );
    await client.query(
      "insert into ledger (user_id, delta_milli, kind, ref, usd) values ($1, $2, 'usage', $3, $4)",
      [userId, -milli, ref, usd],
    );
    await client.query("commit");
    return { charged: milli / MILLI, balance: Number(r.rows[0]?.balance_milli ?? 0) / MILLI };
  } catch (err) {
    await client.query("rollback").catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

export async function referralStats(userId: string) {
  const r = await db().query(
    `select
       (select count(*)::int from users where referred_by = $1) as referred,
       (select coalesce(sum(delta_milli), 0)::bigint from ledger where user_id = $1 and kind = 'referral_bonus') as earned_milli`,
    [userId],
  );
  return { referred: r.rows[0].referred as number, earned: Number(r.rows[0].earned_milli) / MILLI };
}

let spentCache: { at: number; usd: number } | null = null;

/** Real Gemini spend charged to users today (India time), cached for 30 s. */
export async function spentTodayUsd(): Promise<number> {
  if (spentCache && Date.now() - spentCache.at < 30_000) return spentCache.usd;
  const r = await db().query(
    `select coalesce(sum(usd), 0)::float as usd from ledger
     where kind = 'usage'
       and created_at >= (date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata')`,
  );
  spentCache = { at: Date.now(), usd: Number(r.rows[0].usd) };
  return spentCache.usd;
}

export async function signupCount(): Promise<number> {
  const r = await db().query("select count(*)::int as n from users");
  return r.rows[0].n;
}

/* ------------------------------------------------------- live interviews -- */

export async function saveInterview(i: {
  id: string;
  userId: string;
  role: string;
  state: unknown;
  resumeHandle: string | null;
  usd: number;
  chargedUsd: number;
  ended?: boolean;
}) {
  await db().query(
    `insert into interviews (id, user_id, role, state, resume_handle, usd, charged_usd, ended_at)
     values ($1, $2, $3, $4, $5, $6, $7, case when $8 then now() end)
     on conflict (id) do update set
       state = excluded.state, resume_handle = excluded.resume_handle, usd = excluded.usd,
       charged_usd = excluded.charged_usd, updated_at = now(),
       ended_at = coalesce(interviews.ended_at, excluded.ended_at)`,
    [i.id, i.userId, i.role, JSON.stringify(i.state), i.resumeHandle, i.usd, i.chargedUsd, i.ended ?? false],
  );
}

export async function loadInterview(id: string, userId: string) {
  const r = await db().query(
    "select state, resume_handle, usd, charged_usd, ended_at from interviews where id = $1 and user_id = $2",
    [id, userId],
  );
  const row = r.rows[0];
  if (!row) return null;
  return {
    state: row.state as Record<string, unknown>,
    resumeHandle: (row.resume_handle as string | null) ?? null,
    usd: Number(row.usd),
    chargedUsd: Number(row.charged_usd),
    ended: row.ended_at !== null,
  };
}

export async function recordLiveUsage(u: {
  interviewId: string;
  panelist: string;
  textIn: number;
  audioIn: number;
  textOut: number;
  audioOut: number;
  thinking: number;
  usd: number;
}) {
  await db().query(
    `insert into live_usage (interview_id, panelist, text_in, audio_in, text_out, audio_out, thinking, usd)
     values ($1, $2, $3, $4, $5, $6, $7, $8)`,
    [u.interviewId, u.panelist, u.textIn, u.audioIn, u.textOut, u.audioOut, u.thinking, u.usd],
  );
}

/** Only one Cloud Run instance owns a report. Expired jobs can be reclaimed after a restart. */
export async function claimReport(id: string, userId: string): Promise<string | null> {
  const job = randomUUID();
  const r = await db().query(
    `update interviews set report_status = 'pending', report_job = $3, report_started_at = now()
      where id = $1 and user_id = $2 and report is null and
        (report_status is distinct from 'pending' or report_started_at is null or report_started_at < now() - interval '10 minutes')`,
    [id, userId, job],
  );
  return r.rowCount ? job : null;
}

export async function finishReport(id: string, userId: string, job: string, report: unknown | null) {
  const result = await db().query(
    `update interviews set report = $4, report_status = $5, report_job = null, report_started_at = null
      where id = $1 and user_id = $2 and report_job = $3`,
    [id, userId, job, report === null ? null : JSON.stringify(report), report === null ? "failed" : "ready"],
  );
  return result.rowCount === 1;
}

export async function interviewReport(id: string, userId: string) {
  const r = await db().query("select report from interviews where id = $1 and user_id = $2", [id, userId]);
  return (r.rows[0]?.report as Record<string, unknown> | null) ?? null;
}

/** The Reports tab: every live interview, newest first, with its report's status and score. */
export async function listInterviews(userId: string, limit = 50) {
  const r = await db().query(
    `select id, role, created_at, coalesce(ended_at, updated_at) as last_at, report_status,
            (report->'overall'->>'score') as score, (report->'overall'->>'verdict') as verdict,
            state->>'lang' as lang,
            coalesce(state->>'customerComplaint', case when state #>> '{questions,0,skill}' = 'customer support'
              then state #>> '{questions,0,text}' end) as customer_complaint,
            ended_at is not null and coalesce(state->'transcript', '[]'::jsonb) @> '[{"who":"you"}]'::jsonb as has_reply,
            (select count(*) from jsonb_array_elements(coalesce(state->'questions', '[]'::jsonb)) q
              where q->>'status' in ('answered', 'partly', 'skipped', 'to_learn'))::int as questions
       from interviews where user_id = $1
      order by created_at desc limit $2`,
    [userId, limit],
  );
  return r.rows.map((x) => ({
    id: x.id as string,
    role: (x.role as string) ?? "",
    startedAt: (x.created_at as Date).toISOString(),
    seconds: Math.max(0, Math.round(((x.last_at as Date).getTime() - (x.created_at as Date).getTime()) / 1000)),
    questions: x.customer_complaint && x.has_reply ? Math.max(1, Number(x.questions)) : Number(x.questions),
    customerComplaint: (x.customer_complaint as string | null) ?? null,
    practiceKind: x.customer_complaint ? "customer_call" : "interview",
    lang: (x.lang as string | null) ?? null,
    report: x.score !== null ? "ready" : ((x.report_status as string | null) ?? "none"),
    score: x.score !== null ? Number(x.score) : null,
    verdict: (x.verdict as string | null) ?? null,
  }));
}

export async function reportState(id: string, userId: string) {
  const r = await db().query("select report, report_status, (report_started_at is null or report_started_at < now() - interval '10 minutes') as expired from interviews where id = $1 and user_id = $2", [id, userId]);
  const row = r.rows[0];
  return row ? { report: (row.report as Record<string, unknown> | null) ?? null, status: (row.report_status as string | null) ?? null, expired: Boolean(row.expired) } : null;
}

export async function saveInterviewFeedback(id: string, userId: string, feedback: unknown) {
  await db().query("update interviews set feedback = $3 where id = $1 and user_id = $2", [id, userId, JSON.stringify(feedback)]);
}
