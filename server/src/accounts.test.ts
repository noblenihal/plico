/**
 * Account and credit rules, against a real Postgres.
 * Needs TEST_DATABASE_URL; skipped without it.
 */
import { afterAll, beforeAll, describe, expect, it } from "vitest";

const url = process.env.TEST_DATABASE_URL;
process.env.DATABASE_URL = url ?? "";
process.env.SIGNUP_BONUS_CREDITS = "10";
process.env.SIGNUP_BONUS_LIMIT = "3";
process.env.REFERRAL_REFERRER_CREDITS = "10";
process.env.REFERRAL_NEW_USER_CREDITS = "10";
process.env.REFERRAL_MAX_PER_USER = "2";
process.env.USD_PER_CREDIT = "0.005";
process.env.SESSION_SECRET = "test-secret";

const run = url ? describe : describe.skip;

run("accounts", () => {
  let db: typeof import("./db.js");
  let auth: typeof import("./auth.js");

  const person = (n: number, referralCode?: string) => ({
    id: `dev:user${n}@test`,
    email: `user${n}@test`,
    name: `User ${n}`,
    picture: "",
    referralCode,
  });

  beforeAll(async () => {
    db = await import("./db.js");
    auth = await import("./auth.js");
    const pool = db.db();
    await pool.query(
      "drop table if exists class_events; drop table if exists payments; drop table if exists ledger; drop table if exists users; drop sequence if exists signup_seq;",
    );
    await db.migrate(pool);
  });

  afterAll(async () => {
    await db?.closeDb();
  });

  it("gives the signup bonus to the first N users only", async () => {
    const a = await db.signIn(person(1));
    const b = await db.signIn(person(2));
    const c = await db.signIn(person(3));
    const d = await db.signIn(person(4));
    expect([a, b, c].map((r) => r.user.balanceMilli)).toEqual([10_000, 10_000, 10_000]);
    expect(d.user.balanceMilli).toBe(0);
    expect(d.grants).toEqual([]);
    expect(new Set([a, b, c, d].map((r) => r.user.referralCode)).size).toBe(4);
  });

  it("does not grant anything on a second sign-in", async () => {
    const again = await db.signIn(person(1));
    expect(again.created).toBe(false);
    expect(again.user.balanceMilli).toBe(10_000);
  });

  it("pays both sides of a referral at sign-up", async () => {
    const referrer = (await db.getUser(person(1).id))!;
    const r = await db.signIn(person(5, referrer.referralCode.toLowerCase()));
    expect(r.user.referredBy).toBe(referrer.id);
    expect(r.user.balanceMilli).toBe(10_000); // no signup bonus (past 3), 10 from the referral
    expect((await db.getUser(referrer.id))!.balanceMilli).toBe(20_000);
    expect(await db.referralStats(referrer.id)).toEqual({ referred: 1, earned: 10 });
  });

  it("rejects own code, a second code, and unknown codes", async () => {
    const u4 = (await db.getUser(person(4).id))!;
    expect(await db.applyReferral(u4.id, u4.referralCode)).toEqual({ ok: false, reason: "own_code" });
    expect(await db.applyReferral(u4.id, "NOPE99")).toEqual({ ok: false, reason: "invalid" });
    const u2 = (await db.getUser(person(2).id))!;
    expect(await db.applyReferral(u4.id, u2.referralCode)).toEqual({ ok: true });
    expect(await db.applyReferral(u4.id, u2.referralCode)).toEqual({ ok: false, reason: "already_referred" });
    expect((await db.getUser(u4.id))!.balanceMilli).toBe(10_000);
  });

  it("stops paying a referrer past the cap, but still pays the new user", async () => {
    const referrer = (await db.getUser(person(1).id))!;
    await db.signIn(person(6, referrer.referralCode)); // second referral: still paid
    const before = (await db.getUser(referrer.id))!.balanceMilli;
    const third = await db.signIn(person(7, referrer.referralCode)); // over the cap of 2
    expect(third.user.balanceMilli).toBe(10_000);
    expect((await db.getUser(referrer.id))!.balanceMilli).toBe(before);
  });

  it("refuses a code after the window", async () => {
    const u = (await db.getUser(person(3).id))!;
    await db.db().query("update users set created_at = now() - interval '30 days' where id = $1", [u.id]);
    const other = (await db.getUser(person(2).id))!;
    expect(await db.applyReferral(u.id, other.referralCode)).toEqual({ ok: false, reason: "too_late" });
  });

  it("charges the real cost as fractional credits", async () => {
    const u = person(2);
    const before = (await db.getUser(u.id))!.balanceMilli;
    const r = await db.charge(u.id, 0.0013, "judge:test"); // $0.0013 at $0.005/credit = 0.26
    expect(r.charged).toBeCloseTo(0.26);
    expect((await db.getUser(u.id))!.balanceMilli).toBe(before - 260);
    const zero = await db.charge(u.id, 0, "tts:cached");
    expect(zero.charged).toBe(0);
  });

  it("retains a historical customer rehearsal and claims its report once across workers", async () => {
    const userId = person(1).id;
    const id = "legacy-support-call";
    const complaint = "My payment went through twice.";
    await db.saveInterview({
      id, userId, role: "Support agent", resumeHandle: null, usd: 0, chargedUsd: 0, ended: true,
      state: { questions: [{ status: "open", skill: "customer support", text: complaint }], transcript: [{ who: "you", text: "I will check both payments." }] },
    });
    expect(await db.listInterviews(userId)).toContainEqual(expect.objectContaining({
      id, practiceKind: "customer_call", customerComplaint: complaint, questions: 1,
    }));
    const claims = await Promise.all([db.claimReport(id, userId), db.claimReport(id, userId)]);
    expect(claims.filter(Boolean)).toHaveLength(1);
    const first = claims.find(Boolean)!;
    await db.db().query("update interviews set report_started_at = now() - interval '11 minutes' where id = $1", [id]);
    const replacement = (await db.claimReport(id, userId))!;
    expect(replacement).toBeTruthy();
    expect(await db.finishReport(id, userId, first, null)).toBe(false);
    expect(await db.finishReport(id, userId, replacement, { overall: { score: 78 } })).toBe(true);
    expect(await db.claimReport(id, userId)).toBeNull();
  });

  it("issues sessions that verify and can't be forged", () => {
    const t = auth.issueSession("dev:user1@test");
    expect(auth.readSession(t)).toBe("dev:user1@test");
    expect(auth.readSession(t.slice(0, -2) + "xx")).toBeNull();
    expect(auth.readSession(t.replace("v1.", "v1.ZXZpbA."))).toBeNull();
    expect(auth.readSession(undefined)).toBeNull();
  });
});
