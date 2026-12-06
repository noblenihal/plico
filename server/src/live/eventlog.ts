/**
 * Everything that happens in a live interview, in order: every line said by the
 * candidate and the panel, every tool call and its answer, every instruction Plico
 * sends the model, timers, hints, skips, hand-overs, language switches, latency,
 * reconnects and errors, plus what the app reports from the browser.
 *
 * Written in batches so logging never slows the call. Read it with
 * GET /api/admin/interviews/:id/log (x-admin-key) or straight from live_events.
 */
import type pg from "pg";
import { db } from "../db.js";

export async function migrateEventLog(client: pg.Pool = db()) {
  await client.query(`
    create table if not exists live_events (
      id            bigserial primary key,
      interview_id  text not null,
      seq           integer not null,
      at            timestamptz not null default now(),
      ms            integer not null default 0,
      kind          text not null,
      who           text not null default '',
      data          jsonb not null default '{}'::jsonb
    );
    create index if not exists live_events_interview on live_events(interview_id, seq);

    create table if not exists desk_events (
      id          bigserial primary key,
      at          timestamptz not null default now(),
      method      text not null,
      path        text not null,
      status      integer not null,
      body        jsonb,
      ms          integer not null default 0
    );
  `);
}

type Row = { seq: number; at: Date; ms: number; kind: string; who: string; data: unknown };

export class EventLog {
  private rows: Row[] = [];
  private seq = 0;
  private start = Date.now();
  private timer: NodeJS.Timeout | null = null;

  constructor(private interviewId: string, startSeq = 0) {
    this.seq = startSeq;
  }

  /** Records one event. Long text is kept whole; only binary data is never logged. */
  add(kind: string, data: Record<string, unknown> = {}, who = "") {
    this.rows.push({ seq: ++this.seq, at: new Date(), ms: Date.now() - this.start, kind, who, data });
    if (this.rows.length >= 40) void this.flush();
    else if (!this.timer) this.timer = setTimeout(() => void this.flush(), 2000);
  }

  get lastSeq() {
    return this.seq;
  }

  async flush() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
    const batch = this.rows.splice(0);
    if (!batch.length) return;
    const values: unknown[] = [];
    const tuples = batch.map((r, i) => {
      values.push(this.interviewId, r.seq, r.at, r.ms, r.kind, r.who, JSON.stringify(r.data));
      const b = i * 7;
      return `($${b + 1}, $${b + 2}, $${b + 3}, $${b + 4}, $${b + 5}, $${b + 6}, $${b + 7})`;
    });
    try {
      await db().query(
        `insert into live_events (interview_id, seq, at, ms, kind, who, data) values ${tuples.join(", ")}`,
        values,
      );
    } catch (err) {
      console.warn(`[log ${this.interviewId.slice(0, 8)}] flush failed:`, (err as Error).message);
    }
  }
}

/** Where a resumed interview's log carries on from. */
export async function lastEventSeq(interviewId: string): Promise<number> {
  const r = await db().query("select coalesce(max(seq), 0)::int as seq from live_events where interview_id = $1", [interviewId]);
  return r.rows[0]?.seq ?? 0;
}

export async function interviewLog(interviewId: string) {
  const r = await db().query(
    "select seq, at, ms, kind, who, data from live_events where interview_id = $1 order by seq",
    [interviewId],
  );
  return r.rows;
}

export async function recentInterviews(limit = 30) {
  const r = await db().query(
    `select i.id, i.user_id, i.role, i.created_at, i.ended_at, i.usd::float as usd,
            (select count(*)::int from live_events e where e.interview_id = i.id) as events,
            jsonb_array_length(coalesce(i.state->'questions', '[]'::jsonb)) as questions
       from interviews i order by i.created_at desc limit $1`,
    [limit],
  );
  return r.rows;
}

export async function logDesk(method: string, path: string, status: number, body: unknown, ms: number) {
  try {
    await db().query("insert into desk_events (method, path, status, body, ms) values ($1, $2, $3, $4, $5)", [
      method,
      path,
      status,
      body === undefined ? null : JSON.stringify(body),
      ms,
    ]);
  } catch {}
}
