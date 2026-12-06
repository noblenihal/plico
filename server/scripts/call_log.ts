/**
 * A live interview's full log as a readable timeline.
 * Usage: npx tsx --env-file-if-exists=.env scripts/call_log.ts [interview-id | latest | list]
 * Production: DATABASE_URL=$(gcloud secrets versions access latest --secret=plico-database-url --configuration=dharam) npx tsx scripts/call_log.ts latest
 */
import { closeDb, db } from "../src/db.js";

const arg = process.argv[2] ?? "latest";
const short = (v: unknown, n = 400) => {
  const s = typeof v === "string" ? v : JSON.stringify(v);
  return s && s.length > n ? `${s.slice(0, n)}…` : (s ?? "");
};
const clock = (ms: number) =>
  `${String(Math.floor(ms / 60000)).padStart(2, "0")}:${((ms % 60000) / 1000).toFixed(1).padStart(4, "0")}`;

if (arg === "list") {
  const r = await db().query(
    `select i.id, i.role, i.created_at, i.ended_at is not null as ended, round((i.usd * 85)::numeric, 2) as inr,
            (select count(*) from live_events e where e.interview_id = i.id) as events
       from interviews i order by i.created_at desc limit 20`,
  );
  for (const x of r.rows) {
    console.log(`${x.created_at.toISOString().slice(0, 16)}  ${x.id}  ${x.ended ? "ended " : "open  "} ₹${x.inr}  ${x.events} events  ${x.role}`);
  }
} else {
  const id =
    arg === "latest"
      ? (await db().query("select interview_id from live_events order by id desc limit 1")).rows[0]?.interview_id
      : arg;
  const r = await db().query("select seq, ms, kind, who, data from live_events where interview_id = $1 order by seq", [id]);
  console.log(`interview ${id}: ${r.rows.length} events\n`);
  for (const e of r.rows) {
    const d = e.data ?? {};
    const who = e.who ? `${e.who}: ` : "";
    let line: string;
    switch (e.kind) {
      case "panel_said":
        line = `PANEL  ${who}${d.text}${d.interrupted ? "  [cut off]" : ""}`;
        break;
      case "candidate_said":
        line = `CAND   ${d.text}   (${d.lang}, ${d.question})`;
        break;
      case "tool_call":
        line = `TOOL   ${who}${d.name}(${short(d.args, 200)})${d.floor ? "" : "  [not on floor]"}`;
        break;
      case "tool_result":
        line = `   ->  ${short(d.responses, 300)}`;
        break;
      case "to_model":
        line = `CUE    to ${who}${d.turnComplete ? "[reply] " : "[context] "}${short(d.text, 300)}`;
        break;
      case "usage":
        line = `COST   ${who}$${Number(d.usd).toFixed(5)} (in ${d.textIn}t/${d.audioIn}a, out ${d.textOut}t/${d.audioOut}a, think ${d.thinking})`;
        break;
      default:
        line = `.      ${e.kind} ${who}${short(d, 300)}`;
    }
    console.log(`${clock(e.ms)}  ${line}`);
  }
}
await closeDb();
