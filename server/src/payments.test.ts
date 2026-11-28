/**
 * Credit purchases: signatures, and credits added exactly once.
 * The settle tests need TEST_DATABASE_URL; the signature tests always run.
 */
import { createHmac } from "node:crypto";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

const url = process.env.TEST_DATABASE_URL;
process.env.DATABASE_URL = url ?? "";
process.env.SIGNUP_BONUS_CREDITS = "10";
process.env.SIGNUP_BONUS_LIMIT = "100";
process.env.USD_PER_CREDIT = "0.005";
process.env.SESSION_SECRET = "test-secret";

describe("razorpay signatures", () => {
  it("accepts Checkout's signature and rejects a tampered one", async () => {
    const { validPaymentSignature } = await import("./razorpay.js");
    const sig = createHmac("sha256", "key-secret").update("order_1|pay_1").digest("hex");
    expect(validPaymentSignature("order_1", "pay_1", sig, "key-secret")).toBe(true);
    expect(validPaymentSignature("order_1", "pay_2", sig, "key-secret")).toBe(false);
    expect(validPaymentSignature("order_1", "pay_1", sig, "other-secret")).toBe(false);
    expect(validPaymentSignature("order_1", "pay_1", "", "key-secret")).toBe(false);
    expect(validPaymentSignature("order_1", "pay_1", sig, "")).toBe(false);
  });

  it("checks webhook bodies byte for byte", async () => {
    const { validWebhookSignature } = await import("./razorpay.js");
    const body = '{"event":"payment.captured"}';
    const sig = createHmac("sha256", "hook-secret").update(body).digest("hex");
    expect(validWebhookSignature(body, sig, "hook-secret")).toBe(true);
    expect(validWebhookSignature(body + " ", sig, "hook-secret")).toBe(false);
    expect(validWebhookSignature(body, sig, "")).toBe(false);
  });
});

const run = url ? describe : describe.skip;

run("settling orders", () => {
  let db: typeof import("./db.js");

  beforeAll(async () => {
    db = await import("./db.js");
    const pool = db.db();
    await pool.query(
      "drop table if exists class_events; drop table if exists payments; drop table if exists ledger; drop table if exists users; drop sequence if exists signup_seq;",
    );
    await db.migrate(pool);
  });

  afterAll(async () => {
    await db?.closeDb();
  });

  it("adds a pack's credits once, however many times it's confirmed", async () => {
    const { user } = await db.signIn({ id: "dev:buyer@test", email: "buyer@test", name: "Buyer", picture: "" });
    await db.recordOrder({ orderId: "order_A", userId: user.id, packId: "starter", credits: 50, amountPaise: 9900 });

    const first = await db.settleOrder("order_A", "pay_A", "upi");
    expect(first.credited).toBe(50);
    expect(first.balance).toBe(60); // 10 signup + 50

    // The webhook and a retried verify arrive too: nothing more is added.
    const again = await Promise.all([db.settleOrder("order_A", "pay_A"), db.settleOrder("order_A", "pay_A")]);
    expect(again.map((r) => r.credited)).toEqual([0, 0]);
    expect(again[0].balance).toBe(60);

    const purchases = await db
      .db()
      .query("select count(*)::int as n, sum(delta_milli)::bigint as total from ledger where user_id = $1 and kind = 'purchase'", [user.id]);
    expect(purchases.rows[0].n).toBe(1);
    expect(Number(purchases.rows[0].total)).toBe(50_000);
    expect((await db.getOrder("order_A"))?.status).toBe("paid");
  });

  it("knows nothing of orders it didn't create", async () => {
    expect(await db.getOrder("order_from_dharam")).toBeNull();
    const r = await db.settleOrder("order_from_dharam", "pay_X");
    expect(r.credited).toBe(0);
  });
});
