/**
 * /api/desk: what the placement officer's agent in Gemini Enterprise calls.
 * Every request carries x-desk-key (DESK_KEY, kept in Secret Manager).
 */
import { timingSafeEqual } from "node:crypto";
import { Hono, type Context, type Next } from "hono";
import { z } from "zod";
import { config } from "../config.js";
import { db } from "../db.js";
import { logDesk } from "../live/eventlog.js";
import {
  assignmentCohort,
  assignmentOverview,
  createAssignment,
  approveList,
  bookGroupSession,
  centres,
  costs,
  decideBooking,
  deskSummary,
  findTrainees,
  linkTrainee,
  pendingBookings,
  pilot,
  recordOutcome,
} from "./store.js";

export const desk = new Hono();

function keyOk(given: string | undefined) {
  const want = config.deskKey;
  if (!want || !given) return false;
  const a = Buffer.from(given);
  const b = Buffer.from(want);
  return a.length === b.length && timingSafeEqual(a, b);
}

desk.use("*", async (c: Context, next: Next) => {
  if (!keyOk(c.req.header("x-desk-key"))) return c.json({ error: "Not allowed." }, 401);
  // Every officer action through the agent is logged: what was asked, and how it went.
  const started = Date.now();
  const body = c.req.method === "POST" ? await c.req.json().catch(() => undefined) : undefined;
  await next();
  void logDesk(c.req.method, c.req.path, c.res.status, body, Date.now() - started);
});

/** The centre to work on: ?centre=, else the first one. */
async function centreOf(c: Context): Promise<string | null> {
  const asked = c.req.query("centre");
  const all = await centres();
  if (asked) return all.find((x) => x.id === asked)?.id ?? null;
  return all[0]?.id ?? null;
}

const json = async <T extends z.ZodTypeAny>(c: Context, schema: T) => {
  const r = schema.safeParse(await c.req.json().catch(() => null));
  return r.success ? (r.data as z.infer<T>) : null;
};

desk.get("/centres", async (c) => c.json({ centres: await centres() }));

desk.get("/summary", async (c) => {
  const cid = await centreOf(c);
  const s = cid ? await deskSummary(cid) : null;
  return s ? c.json(s) : c.json({ error: "No centre set up yet." }, 404);
});

desk.get("/pending", async (c) => {
  const cid = await centreOf(c);
  return c.json({ pending: cid ? await pendingBookings(cid) : [] });
});

desk.post("/bookings/:id/:decision{approve|decline}", async (c) => {
  const cid = await centreOf(c);
  const r = cid && await decideBooking(cid, c.req.param("id"), c.req.param("decision") === "approve");
  return r ? c.json({ ok: true, booking: r }) : c.json({ error: "That booking isn't waiting for a decision." }, 404);
});

const Names = z.object({ names: z.array(z.string().min(1)).min(1).max(40) });

desk.post("/drives/:id/approve-list", async (c) => {
  const cid = await centreOf(c);
  const body = await json(c, Names);
  if (!cid || !body) return c.json({ error: "Send the trainees' names." }, 400);
  const found = await findTrainees(cid, body.names);
  const ids = found.filter((f) => f.traineeId).map((f) => f.traineeId!);
  const booked = await approveList(c.req.param("id"), ids);
  return c.json({ booked: found.filter((f) => f.traineeId).map((f) => f.name), notFound: found.filter((f) => !f.traineeId).map((f) => f.asked), count: booked.length });
});

const Session = z.object({
  skill: z.string().min(2).max(200),
  startsAt: z.string().min(8),
  names: z.array(z.string().min(1)).max(40).default([]),
  trainer: z.string().max(80).default(""),
});

desk.post("/group-sessions", async (c) => {
  const cid = await centreOf(c);
  const body = await json(c, Session);
  const at = body ? new Date(body.startsAt) : null;
  if (!cid || !body || !at || Number.isNaN(at.getTime())) {
    return c.json({ error: "Send skill, startsAt (ISO date-time) and names." }, 400);
  }
  const found = await findTrainees(cid, body.names);
  const r = await bookGroupSession(cid, body.skill, at, found.filter((f) => f.traineeId).map((f) => f.traineeId!), body.trainer);
  return c.json({ ...r, notFound: found.filter((f) => !f.traineeId).map((f) => f.asked) });
});

const Outcome = z.object({ name: z.string().min(1), driveId: z.string().min(1), offer: z.boolean(), attended: z.boolean().default(true) });

desk.post("/outcomes", async (c) => {
  const cid = await centreOf(c);
  const body = await json(c, Outcome);
  if (!cid || !body) return c.json({ error: "Send name, driveId and offer." }, 400);
  const [hit] = await findTrainees(cid, [body.name]);
  if (!hit?.traineeId) return c.json({ error: `No trainee called ${body.name}.` }, 404);
  await recordOutcome(hit.traineeId, body.driveId, body.offer, body.attended);
  return c.json({ ok: true, trainee: hit.name });
});

desk.get("/pilot", async (c) => {
  const cid = await centreOf(c);
  return cid ? c.json(await pilot(cid)) : c.json({ error: "No centre set up yet." }, 404);
});

desk.get("/costs", async (c) => {
  const cid = await centreOf(c);
  return cid ? c.json(await costs(cid)) : c.json({ error: "No centre set up yet." }, 404);
});

const Link = z.object({
  email: z.string().trim().email(), name: z.string().trim().min(1).max(60),
  cohort: z.enum(["plico", "usual"]).default("plico"),
  allowTransfer: z.boolean().default(true), // Existing API callers can move an account.
});

/** Enrols a Plico account as a trainee of the centre, so their live mocks show on the desk. */
desk.post("/trainees/link", async (c) => {
  const cid = await centreOf(c);
  const body = await json(c, Link);
  if (!cid || !body) return c.json({ error: "Send email and name." }, 400);
  const u = await db().query("select id from users where lower(email) = lower($1)", [body.email]);
  if (!u.rows[0]) return c.json({ error: "No Plico account with that email." }, 404);
  const tid = await linkTrainee(cid, u.rows[0].id, body.name, body.cohort, body.allowTransfer);
  if (!tid) return c.json({ error: "This account already belongs to another centre." }, 409);
  return c.json({ ok: true, traineeId: tid });
});

/* ------------------------------------------------------------- assignments -- */

const NewAssignment = z.object({
  customerComplaint: z.string().trim().max(300).optional(),
  title: z.string().trim().min(2).max(120),
  role: z.string().trim().min(2).max(200),
  purpose: z.string().trim().max(500).default(""),
  language: z.enum(["en", "hi", "hinglish", "ta"]).default("hinglish"),
  questions: z.array(z.string().trim().min(3).max(300)).max(12).default([]),
  material: z.string().trim().max(12000).default(""),
  passScore: z.number().int().min(30).max(100).default(70),
  dueAt: z.string().optional(),
  names: z.array(z.string().min(1)).max(200).default([]),
  traineeIds: z.array(z.string().min(1)).max(200).optional(),
  everyone: z.boolean().default(false),
  setBy: z.string().trim().max(60).optional(),
  /** How much of the check is practical, 0 to 100. Leave out to let the panel pick for the role. */
  practical: z.number().int().min(0).max(100).nullable().optional(),
});

/** A manager sets a check: what to ask, the pass bar, the deadline and who takes it. */
desk.post("/assignments", async (c) => {
  const cid = await centreOf(c);
  const body = await json(c, NewAssignment);
  if (!cid || !body) return c.json({ error: "Send title, role, and names or everyone: true." }, 400);
  const due = body.dueAt ? new Date(body.dueAt) : null;
  if (due && Number.isNaN(due.getTime())) return c.json({ error: "dueAt must be an ISO date-time." }, 400);
  const found = body.everyone || body.traineeIds ? [] : await findTrainees(cid, body.names);
  const traineeIds = body.everyone ? [] : body.traineeIds ?? found.flatMap(f => f.traineeId ? [f.traineeId] : []);
  if (!body.everyone && !traineeIds.length) return c.json({ error: "Select people at this centre or choose everyone." }, 400);
  const assignment = await createAssignment({
    centreId: cid,
    title: body.title,
    role: body.role,
    purpose: body.purpose,
    customerComplaint: body.customerComplaint,
    language: body.language,
    questions: body.questions,
    material: body.material,
    passScore: body.passScore,
    practical: body.practical,
    dueAt: due,
    traineeIds,
    everyone: body.everyone,
    setBy: body.setBy,
  });
  if (!assignment) return c.json({ error: "The selected people must all belong to this centre. Refresh the roster and try again." }, 400);
  return c.json({
    id: assignment.id,
    assignedTo: body.everyone ? "everyone at the centre" : assignment.names,
    notFound: found.filter((f) => !f.traineeId).map((f) => f.asked),
  });
});

desk.get("/assignments", async (c) => {
  const cid = await centreOf(c);
  return c.json({ assignments: cid ? await assignmentOverview(cid) : [] });
});

desk.get("/assignments/:id", async (c) => {
  const cid = await centreOf(c);
  const r = cid ? await assignmentCohort(cid, c.req.param("id") ?? "") : null;
  return r ? c.json(r) : c.json({ error: "No such assignment." }, 404);
});
