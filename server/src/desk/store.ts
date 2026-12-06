/**
 * The placement desk: a skilling centre's trainees, placement drives, group
 * sessions, bookings and offers. The officer works it from Gemini Enterprise
 * (an ADK agent calling /api/desk) or the desk API directly.
 *
 * Rows marked sample = true are demo data, clearly labelled everywhere they show:
 * the pilot hasn't started, so nothing here is a result.
 */
import { randomUUID } from "node:crypto";
import type pg from "pg";
import { db } from "../db.js";

export async function migrateDesk(client: pg.Pool = db()) {
  await client.query(`
    create table if not exists centres (
      id          text primary key,
      name        text not null,
      city        text not null default '',
      sample      boolean not null default false,
      created_at  timestamptz not null default now()
    );

    -- A trainee may have a Plico account (user_id): their live mocks then count.
    -- cohort: 'plico' (practises on Plico) or 'usual' (the usual one mock), for the pilot.
    create table if not exists trainees (
      id          text primary key,
      centre_id   text not null references centres(id),
      user_id     text references users(id),
      name        text not null,
      cohort      text not null default 'plico',
      sample      boolean not null default false,
      created_at  timestamptz not null default now()
    );
    create unique index if not exists trainees_user on trainees(user_id) where user_id is not null;

    -- Mock results. Live mocks write one row at the end; sample rows fill the demo.
    create table if not exists mock_results (
      id            text primary key,
      trainee_id    text not null references trainees(id),
      interview_id  text,
      role          text not null default '',
      score         integer not null,
      ready         boolean not null,
      weak_skills   text[] not null default '{}',
      inr           numeric(10, 2) not null default 0,
      sample        boolean not null default false,
      created_at    timestamptz not null default now()
    );
    create index if not exists mock_results_trainee on mock_results(trainee_id, created_at desc);
    alter table mock_results add column if not exists flags jsonb not null default '[]'::jsonb;

    create table if not exists drives (
      id          text primary key,
      centre_id   text not null references centres(id),
      employer    text not null,
      role        text not null,
      starts_at   timestamptz not null,
      seats       integer not null default 10,
      sample      boolean not null default false
    );

    create table if not exists group_sessions (
      id          text primary key,
      centre_id   text not null references centres(id),
      skill       text not null,
      starts_at   timestamptz not null,
      trainer     text not null default '',
      sample      boolean not null default false
    );

    -- kind: 'drive' | 'group_session'. status: 'awaiting_officer' | 'booked' | 'declined'.
    create table if not exists bookings (
      id           text primary key,
      trainee_id   text not null references trainees(id),
      kind         text not null,
      target_id    text not null,
      status       text not null default 'awaiting_officer',
      source       text not null default 'plico',
      note         text not null default '',
      created_at   timestamptz not null default now(),
      decided_at   timestamptz
    );
    create index if not exists bookings_trainee on bookings(trainee_id);

    create table if not exists outcomes (
      trainee_id   text not null references trainees(id),
      drive_id     text not null references drives(id),
      attended     boolean not null default true,
      offer        boolean not null,
      sample       boolean not null default false,
      recorded_at  timestamptz not null default now(),
      primary key (trainee_id, drive_id)
    );
  `);
}

const id = () => randomUUID().slice(0, 12);

/* ------------------------------------------------------------ trainee side -- */

export interface TraineeLink {
  traineeId: string;
  name: string;
  centreId: string;
  centreName: string;
}

/** The centre trainee behind a Plico account, if any. */
export async function traineeForUser(userId: string): Promise<TraineeLink | null> {
  const r = await db().query(
    `select t.id, t.name, c.id as centre_id, c.name as centre_name
       from trainees t join centres c on c.id = t.centre_id where t.user_id = $1`,
    [userId],
  );
  const row = r.rows[0];
  return row ? { traineeId: row.id, name: row.name, centreId: row.centre_id, centreName: row.centre_name } : null;
}

export async function saveMockResult(m: {
  traineeId: string;
  interviewId: string;
  role: string;
  score: number;
  ready: boolean;
  weakSkills: string[];
  inr: number;
  flags?: unknown[];
}) {
  await db().query(
    `insert into mock_results (id, trainee_id, interview_id, role, score, ready, weak_skills, inr, flags)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
    [id(), m.traineeId, m.interviewId, m.role, m.score, m.ready, m.weakSkills, m.inr, JSON.stringify(m.flags ?? [])],
  );
}

export interface NextStep {
  kind: "drive" | "group_session";
  targetId: string;
  /** Plain words for the interviewer to read back, e.g. "the StyleKart retail interview, Friday 10 am". */
  label: string;
}

/** What Plico suggests after a mock: a drive seat if ready, else the group session on their weakest skill. */
export async function suggestNextStep(centreId: string, role: string, ready: boolean, weakSkills: string[]): Promise<NextStep | null> {
  if (ready) {
    const r = await db().query(
      `select d.id, d.employer, d.role, d.starts_at from drives d
        where d.centre_id = $1 and d.starts_at > now()
        order by (lower(d.role) like '%' || lower(split_part($2, ' ', 1)) || '%') desc, d.starts_at limit 1`,
      [centreId, role],
    );
    const d = r.rows[0];
    if (d) return { kind: "drive", targetId: d.id, label: `the ${d.employer} ${d.role} interview, ${when(d.starts_at)}` };
  }
  const skill = weakSkills[0] ?? "";
  const r = await db().query(
    `select id, skill, starts_at from group_sessions
      where centre_id = $1 and starts_at > now()
      order by (lower(skill) like '%' || lower($2) || '%') desc, starts_at limit 1`,
    [centreId, skill.split(" ")[0] ?? ""],
  );
  const g = r.rows[0];
  return g ? { kind: "group_session", targetId: g.id, label: `the group session on ${g.skill}, ${when(g.starts_at)}` } : null;
}

export async function requestBooking(traineeId: string, step: NextStep, note = "") {
  const bid = id();
  await db().query(
    `insert into bookings (id, trainee_id, kind, target_id, note) values ($1, $2, $3, $4, $5)`,
    [bid, traineeId, step.kind, step.targetId, note],
  );
  return bid;
}

/** "Friday 10 am" in India time. */
export function when(t: Date | string): string {
  const d = new Date(t);
  const day = d.toLocaleDateString("en-IN", { weekday: "long", timeZone: "Asia/Kolkata" });
  const time = d
    .toLocaleTimeString("en-IN", { hour: "numeric", minute: "2-digit", hour12: true, timeZone: "Asia/Kolkata" })
    .replace(":00", "")
    .replace(/\s?([ap])\.?m\.?/i, " $1m");
  return `${day} ${time}`;
}

/* -------------------------------------------------------------- desk side -- */

export async function centres() {
  const r = await db().query("select id, name, city, sample from centres order by created_at");
  return r.rows;
}

/** Each trainee's latest mock, best score and weak skills. */
async function latestByTrainee(centreId: string) {
  const r = await db().query(
    `select t.id, t.name, t.cohort, t.sample, t.user_id is not null as on_plico,
            m.score, m.ready, m.weak_skills, m.role, m.created_at as last_mock, coalesce(m.flags, '[]'::jsonb) as flags,
            (select count(*)::int from mock_results x where x.trainee_id = t.id) as mocks
       from trainees t
       left join lateral (select * from mock_results m where m.trainee_id = t.id order by created_at desc limit 1) m on true
      where t.centre_id = $1
      order by m.score desc nulls last, t.name`,
    [centreId],
  );
  return r.rows;
}

export async function deskSummary(centreId: string) {
  const [centre] = (await db().query("select id, name, city, sample from centres where id = $1", [centreId])).rows;
  if (!centre) return null;
  const people = await latestByTrainee(centreId);
  const drives = (
    await db().query(
      `select d.id, d.employer, d.role, d.starts_at, d.seats, d.sample,
              (select count(*)::int from bookings b where b.kind = 'drive' and b.target_id = d.id and b.status = 'booked') as booked
         from drives d where d.centre_id = $1 and d.starts_at > now() - interval '1 day' order by d.starts_at`,
      [centreId],
    )
  ).rows.map((d) => ({ ...d, when: when(d.starts_at) }));
  const sessions = (
    await db().query(
      `select g.id, g.skill, g.starts_at, g.trainer, g.sample,
              (select count(*)::int from bookings b where b.kind = 'group_session' and b.target_id = g.id and b.status = 'booked') as booked
         from group_sessions g where g.centre_id = $1 and g.starts_at > now() - interval '1 day' order by g.starts_at`,
      [centreId],
    )
  ).rows.map((g) => ({ ...g, when: when(g.starts_at) }));
  const pending = await pendingBookings(centreId);

  const ready = people.filter((p) => p.ready);
  const notYet = people.filter((p) => p.score !== null && !p.ready);
  // A weak skill shared by two or more trainees is worth one group session.
  const counts = new Map<string, string[]>();
  for (const p of notYet) for (const s of p.weak_skills ?? []) counts.set(s, [...(counts.get(s) ?? []), p.name]);
  const shared = [...counts].filter(([, names]) => names.length >= 2).sort((a, b) => b[1].length - a[1].length);

  return {
    centre,
    sampleData: people.some((p) => p.sample),
    drives,
    groupSessions: sessions,
    ready: ready.map((p) => ({ traineeId: p.id, name: p.name, score: p.score, lastRole: p.role, mocks: p.mocks, sample: p.sample })),
    notYet: notYet.map((p) => ({ traineeId: p.id, name: p.name, score: p.score, needsWork: p.weak_skills, mocks: p.mocks, sample: p.sample })),
    noMockYet: people.filter((p) => p.score === null).map((p) => ({ traineeId: p.id, name: p.name })),
    groupSessionSuggestions: shared.map(([skill, names]) => ({ skill, trainees: names })),
    pendingApprovals: pending,
    behaviourFlags: people
      .filter((p) => Array.isArray(p.flags) && p.flags.length)
      .map((p) => ({ traineeId: p.id, name: p.name, flags: p.flags, lastMock: p.last_mock })),
  };
}

export async function pendingBookings(centreId: string) {
  const r = await db().query(
    `select b.id, b.kind, b.status, b.created_at, b.note, t.name as trainee, t.id as trainee_id,
            coalesce(d.employer || ' ' || d.role, 'Group session: ' || g.skill) as what,
            coalesce(d.starts_at, g.starts_at) as starts_at
       from bookings b join trainees t on t.id = b.trainee_id
       left join drives d on b.kind = 'drive' and d.id = b.target_id
       left join group_sessions g on b.kind = 'group_session' and g.id = b.target_id
      where t.centre_id = $1 and b.status = 'awaiting_officer'
      order by b.created_at`,
    [centreId],
  );
  return r.rows.map((b) => ({ ...b, when: b.starts_at ? when(b.starts_at) : "" }));
}

export async function decideBooking(bookingId: string, approve: boolean) {
  const r = await db().query(
    `update bookings set status = $2, decided_at = now() where id = $1 and status = 'awaiting_officer' returning id, status`,
    [bookingId, approve ? "booked" : "declined"],
  );
  return r.rows[0] ?? null;
}

/** The officer approves a list for a drive: each named trainee gets a booked seat. */
export async function approveList(driveId: string, traineeIds: string[]) {
  const out: string[] = [];
  for (const t of traineeIds) {
    const existing = await db().query(
      `update bookings set status = 'booked', decided_at = now()
        where trainee_id = $1 and kind = 'drive' and target_id = $2 and status = 'awaiting_officer' returning id`,
      [t, driveId],
    );
    if (existing.rowCount) out.push(t);
    else {
      const already = await db().query(
        `select 1 from bookings where trainee_id = $1 and kind = 'drive' and target_id = $2 and status = 'booked'`,
        [t, driveId],
      );
      if (!already.rowCount) {
        await db().query(
          `insert into bookings (id, trainee_id, kind, target_id, status, source, decided_at)
           values ($1, $2, 'drive', $3, 'booked', 'officer', now())`,
          [id(), t, driveId],
        );
      }
      out.push(t);
    }
  }
  return out;
}

export async function bookGroupSession(centreId: string, skill: string, startsAt: Date, traineeIds: string[], trainer = "") {
  // The same skill at the same time is the same session: book into it rather than creating a second one.
  const same = await db().query(
    `select id from group_sessions where centre_id = $1 and lower(skill) = lower($2) and abs(extract(epoch from starts_at - $3::timestamptz)) < 60`,
    [centreId, skill, startsAt],
  );
  const gid = (same.rows[0]?.id as string | undefined) ?? id();
  if (!same.rows[0]) {
    await db().query(
      `insert into group_sessions (id, centre_id, skill, starts_at, trainer) values ($1, $2, $3, $4, $5)`,
      [gid, centreId, skill, startsAt, trainer],
    );
  }
  for (const t of traineeIds) {
    await db().query(
      `insert into bookings (id, trainee_id, kind, target_id, status, source, decided_at)
       values ($1, $2, 'group_session', $3, 'booked', 'officer', now())`,
      [id(), t, gid],
    );
  }
  return { id: gid, skill, when: when(startsAt), booked: traineeIds.length };
}

export async function recordOutcome(traineeId: string, driveId: string, offer: boolean, attended = true) {
  await db().query(
    `insert into outcomes (trainee_id, drive_id, attended, offer) values ($1, $2, $3, $4)
     on conflict (trainee_id, drive_id) do update set attended = excluded.attended, offer = excluded.offer, recorded_at = now()`,
    [traineeId, driveId, attended, offer],
  );
}

/** The pilot: offer rate for trainees who practise on Plico vs the usual one mock. */
export async function pilot(centreId: string) {
  const r = await db().query(
    `select t.cohort,
            count(distinct t.id)::int as trainees,
            count(distinct o.trainee_id) filter (where o.attended)::int as attended,
            count(distinct o.trainee_id) filter (where o.offer)::int as offers,
            bool_or(t.sample) as sample
       from trainees t left join outcomes o on o.trainee_id = t.id
      where t.centre_id = $1
      group by t.cohort`,
    [centreId],
  );
  const by = Object.fromEntries(
    r.rows.map((x) => [x.cohort, { ...x, offerRate: x.attended ? Math.round((x.offers / x.attended) * 100) : null }]),
  );
  const p = by.plico?.offerRate ?? null;
  const u = by.usual?.offerRate ?? null;
  return {
    plico: by.plico ?? null,
    usual: by.usual ?? null,
    liftPoints: p !== null && u !== null ? p - u : null,
    sampleData: r.rows.some((x) => x.sample),
    note: "Offer rate = trainees with an offer / trainees who attended a drive. Lift = Plico group minus usual group, in percentage points.",
  };
}

/** What each live mock cost, from the Live API's own usage reports. */
export async function costs(centreId: string) {
  const r = await db().query(
    `select m.role, m.inr::float as inr, m.created_at, t.name
       from mock_results m join trainees t on t.id = m.trainee_id
      where t.centre_id = $1 and m.interview_id is not null
      order by m.created_at desc limit 50`,
    [centreId],
  );
  const total = r.rows.reduce((n, x) => n + x.inr, 0);
  return {
    measuredMocks: r.rows.length,
    averageInr: r.rows.length ? Math.round((total / r.rows.length) * 100) / 100 : null,
    totalInr: Math.round(total * 100) / 100,
    recent: r.rows.slice(0, 10),
  };
}

export async function findTrainees(centreId: string, names: string[]) {
  const r = await db().query("select id, name from trainees where centre_id = $1", [centreId]);
  const norm = (s: string) => s.toLowerCase().replace(/[^a-z]/g, "");
  return names.map((n) => {
    const hit = r.rows.find((t) => norm(t.name).startsWith(norm(n)) || norm(n).startsWith(norm(t.name).slice(0, 4)));
    return { asked: n, traineeId: hit?.id ?? null, name: hit?.name ?? null };
  });
}

/** Links a Plico account to a trainee (creating the trainee), so their live mocks reach the desk. */
export async function linkTrainee(centreId: string, userId: string, name: string, cohort = "plico") {
  const existing = await db().query("select id from trainees where user_id = $1", [userId]);
  if (existing.rows[0]) {
    await db().query("update trainees set centre_id = $2, name = $3 where id = $1", [existing.rows[0].id, centreId, name]);
    return existing.rows[0].id as string;
  }
  const tid = id();
  await db().query(`insert into trainees (id, centre_id, user_id, name, cohort) values ($1, $2, $3, $4, $5)`, [
    tid,
    centreId,
    userId,
    name,
    cohort,
  ]);
  return tid;
}

/* ------------------------------------------------------------------ sample -- */

/**
 * A demo centre with sample trainees, drives and a group session, so the desk has
 * something to show before a real pilot. Everything here is marked sample.
 */
export async function seedSampleCentre(): Promise<string> {
  const have = await db().query("select id from centres where sample = true limit 1");
  if (have.rows[0]) return have.rows[0].id;
  const cid = "sample-lucknow";
  await db().query(`insert into centres (id, name, city, sample) values ($1, $2, $3, true)`, [
    cid,
    "Lucknow Skills Centre (sample)",
    "Lucknow",
  ]);
  const nextDay = (weekday: number, hour: number) => {
    // weekday: 0 Sunday … 6 Saturday, in India time
    const now = new Date();
    const ist = new Date(now.getTime() + 5.5 * 3600_000);
    let add = (weekday - ist.getUTCDay() + 7) % 7;
    if (add === 0) add = 7;
    const d = new Date(Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate() + add, hour, 0));
    return new Date(d.getTime() - 5.5 * 3600_000);
  };
  const retail = "sample-drive-retail";
  await db().query(
    `insert into drives (id, centre_id, employer, role, starts_at, seats, sample) values
     ($1, $2, 'StyleKart', 'retail sales associate', $3, 6, true),
     ('sample-drive-telecaller', $2, 'CallServe', 'telecaller', $4, 10, true),
     ('sample-drive-past', $2, 'StyleKart', 'retail sales associate', now() - interval '20 days', 20, true)`,
    [retail, cid, nextDay(5, 10), nextDay(1, 11)],
  );
  await db().query(
    `insert into group_sessions (id, centre_id, skill, starts_at, trainer, sample) values
     ('sample-session-refunds', $1, 'explaining a refund to an upset customer', $2, 'Meena (trainer)', true)`,
    [cid, nextDay(4, 15)],
  );
  const people: [string, string, number, boolean, string[]][] = [
    ["Pooja S.", "plico", 84, true, []],
    ["Imran K.", "plico", 80, true, []],
    ["Ritu M.", "plico", 77, true, []],
    ["Arjun P.", "plico", 74, true, []],
    ["Sunita R.", "plico", 58, false, ["explaining a refund to an upset customer"]],
    ["Vikram T.", "plico", 52, false, ["explaining a refund to an upset customer", "speaking confidently"]],
    ["Neha G.", "plico", 63, false, ["giving a specific example"]],
    ["Farhan A.", "usual", 66, false, ["speaking confidently"]],
    ["Kavita D.", "usual", 71, true, []],
    ["Sanjay L.", "usual", 55, false, ["explaining a refund to an upset customer"]],
  ];
  for (const [name, cohort, score, ready, weak] of people) {
    const tid = id();
    await db().query(`insert into trainees (id, centre_id, name, cohort, sample) values ($1, $2, $3, $4, true)`, [
      tid,
      cid,
      name,
      cohort,
    ]);
    await db().query(
      `insert into mock_results (id, trainee_id, role, score, ready, weak_skills, sample)
       values ($1, $2, 'retail sales associate', $3, $4, $5, true)`,
      [id(), tid, score, ready, weak],
    );
  }
  return cid;
}

/* ------------------------------------------------------------- assignments -- */

/**
 * A check a manager sets: what it's for, the questions that must be asked, the
 * material to build the rest from, the pass bar and the deadline, and who takes it
 * (named trainees, or everyone at the centre).
 */
export async function migrateAssignments(client: pg.Pool = db()) {
  await client.query(`
    create table if not exists assignments (
      id          text primary key,
      centre_id   text not null references centres(id),
      title       text not null,
      role        text not null,
      purpose     text not null default '',
      language    text not null default 'hinglish',
      questions   jsonb not null default '[]'::jsonb,
      material    text not null default '',
      pass_score  integer not null default 70,
      due_at      timestamptz,
      audience    text not null default 'named',
      set_by      text not null default 'Placement officer',
      created_at  timestamptz not null default now()
    );
    create table if not exists assignment_targets (
      assignment_id  text not null references assignments(id),
      trainee_id     text not null references trainees(id),
      status         text not null default 'pending',
      score          integer,
      passed         boolean,
      flagged        boolean not null default false,
      interview_id   text,
      completed_at   timestamptz,
      primary key (assignment_id, trainee_id)
    );
    -- How much of the check is practical (0 to 100); null lets the panel pick for the role.
    alter table assignments add column if not exists practical integer;
  `);
}

export interface Assignment {
  id: string;
  title: string;
  role: string;
  purpose: string;
  language: string;
  questions: string[];
  material: string;
  passScore: number;
  dueAt: string | null;
  setBy: string;
  practical: number | null;
}

const toAssignment = (r: Record<string, unknown>): Assignment => ({
  id: r.id as string,
  title: r.title as string,
  role: r.role as string,
  purpose: (r.purpose as string) ?? "",
  language: (r.language as string) ?? "hinglish",
  questions: (r.questions as string[]) ?? [],
  material: (r.material as string) ?? "",
  passScore: Number(r.pass_score ?? 70),
  dueAt: r.due_at ? new Date(r.due_at as string).toISOString() : null,
  setBy: (r.set_by as string) ?? "Placement officer",
  practical: r.practical === null || r.practical === undefined ? null : Number(r.practical),
});

export async function createAssignment(a: {
  centreId: string;
  title: string;
  role: string;
  purpose?: string;
  language?: string;
  questions?: string[];
  material?: string;
  passScore?: number;
  dueAt?: Date | null;
  traineeIds?: string[];
  everyone?: boolean;
  setBy?: string;
  practical?: number | null;
}) {
  const aid = id();
  await db().query(
    `insert into assignments (id, centre_id, title, role, purpose, language, questions, material, pass_score, due_at, audience, set_by, practical)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)`,
    [
      aid,
      a.centreId,
      a.title,
      a.role,
      a.purpose ?? "",
      a.language ?? "hinglish",
      JSON.stringify(a.questions ?? []),
      a.material ?? "",
      a.passScore ?? 70,
      a.dueAt ?? null,
      a.everyone ? "all" : "named",
      a.setBy ?? "Placement officer",
      a.practical ?? null,
    ],
  );
  for (const t of a.traineeIds ?? []) {
    await db().query(`insert into assignment_targets (assignment_id, trainee_id) values ($1, $2) on conflict do nothing`, [aid, t]);
  }
  return aid;
}

/** What a trainee has been asked to take, newest first, with how they did. */
export async function assignmentsForTrainee(traineeId: string) {
  const r = await db().query(
    `select a.*, t.status, t.score, t.passed, t.completed_at
       from assignments a
       join trainees tr on tr.id = $1 and tr.centre_id = a.centre_id
       left join assignment_targets t on t.assignment_id = a.id and t.trainee_id = $1
      where a.audience = 'all' or t.trainee_id is not null
      order by (coalesce(t.status, 'pending') = 'done'), a.due_at nulls last, a.created_at desc`,
    [traineeId],
  );
  return r.rows.map((x) => ({
    ...toAssignment(x),
    status: (x.status as string) ?? "pending",
    score: x.score as number | null,
    passed: x.passed as boolean | null,
    completedAt: x.completed_at ? new Date(x.completed_at).toISOString() : null,
  }));
}

export async function assignmentForTrainee(assignmentId: string, traineeId: string): Promise<Assignment | null> {
  const r = await db().query(
    `select a.* from assignments a
       join trainees tr on tr.id = $2 and tr.centre_id = a.centre_id
       left join assignment_targets t on t.assignment_id = a.id and t.trainee_id = $2
      where a.id = $1 and (a.audience = 'all' or t.trainee_id is not null)`,
    [assignmentId, traineeId],
  );
  return r.rows[0] ? toAssignment(r.rows[0]) : null;
}

export async function recordAttempt(a: {
  assignmentId: string;
  traineeId: string;
  interviewId: string;
  score: number;
  passed: boolean;
  flagged: boolean;
}) {
  await db().query(
    `insert into assignment_targets (assignment_id, trainee_id, status, score, passed, flagged, interview_id, completed_at)
     values ($1, $2, 'done', $3, $4, $5, $6, now())
     on conflict (assignment_id, trainee_id) do update set
       status = 'done', score = excluded.score, passed = excluded.passed, flagged = excluded.flagged,
       interview_id = excluded.interview_id, completed_at = now()`,
    [a.assignmentId, a.traineeId, a.score, a.passed, a.flagged, a.interviewId],
  );
}

/** Every assignment at the centre, with how many have done it, passed, failed or been flagged. */
export async function assignmentOverview(centreId: string) {
  const r = await db().query(
    `select a.*,
            case when a.audience = 'all' then (select count(*)::int from trainees where centre_id = a.centre_id)
                 else (select count(*)::int from assignment_targets where assignment_id = a.id) end as assigned,
            (select count(*)::int from assignment_targets where assignment_id = a.id and status = 'done') as done,
            (select count(*)::int from assignment_targets where assignment_id = a.id and passed) as passed,
            (select count(*)::int from assignment_targets where assignment_id = a.id and status = 'done' and not passed) as failed,
            (select count(*)::int from assignment_targets where assignment_id = a.id and flagged) as flagged
       from assignments a where a.centre_id = $1 order by a.created_at desc`,
    [centreId],
  );
  return r.rows.map((x) => ({
    ...toAssignment(x),
    due: x.due_at ? when(x.due_at) : null,
    assigned: x.assigned,
    done: x.done,
    pending: Math.max(0, x.assigned - x.done),
    passed: x.passed,
    failed: x.failed,
    flagged: x.flagged,
  }));
}

/** One assignment's cohort: everyone it's for, done or not, with score, pass and flags. */
export async function assignmentCohort(centreId: string, assignmentId: string) {
  const a = await db().query("select * from assignments where id = $1 and centre_id = $2", [assignmentId, centreId]);
  if (!a.rows[0]) return null;
  const all = a.rows[0].audience === "all";
  const r = await db().query(
    `select tr.id, tr.name, tr.sample, t.status, t.score, t.passed, t.flagged, t.completed_at, t.interview_id
       from trainees tr
       left join assignment_targets t on t.trainee_id = tr.id and t.assignment_id = $1
      where tr.centre_id = $2 and ($3 or t.trainee_id is not null)
      order by (t.status = 'done') desc nulls last, t.score desc nulls last, tr.name`,
    [assignmentId, centreId, all],
  );
  return {
    assignment: { ...toAssignment(a.rows[0]), due: a.rows[0].due_at ? when(a.rows[0].due_at) : null },
    people: r.rows.map((x) => ({
      traineeId: x.id,
      name: x.name,
      status: x.status ?? "pending",
      score: x.score,
      passed: x.passed,
      flagged: x.flagged ?? false,
      completedAt: x.completed_at ? when(x.completed_at) : null,
    })),
  };
}
