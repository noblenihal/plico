import { createHmac, timingSafeEqual } from "node:crypto";

import { config } from "./config.js";

/** Razorpay's REST API, with the account's key id and secret. */
const API = "https://api.razorpay.com/v1";

export class RazorpayError extends Error {}

async function call<T>(method: "GET" | "POST", path: string, body?: unknown): Promise<T> {
  const { keyId, keySecret } = config.payments;
  const res = await fetch(`${API}${path}`, {
    method,
    headers: {
      Authorization: `Basic ${Buffer.from(`${keyId}:${keySecret}`).toString("base64")}`,
      ...(body ? { "Content-Type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(20_000),
  });
  const json = (await res.json().catch(() => ({}))) as Record<string, unknown>;
  if (!res.ok) {
    const err = (json.error as { description?: string } | undefined)?.description;
    throw new RazorpayError(err || `Razorpay ${res.status}`);
  }
  return json as T;
}

export interface Order {
  id: string;
  amount: number;
  currency: string;
}

export interface Payment {
  id: string;
  order_id: string;
  amount: number;
  currency: string;
  status: "created" | "authorized" | "captured" | "refunded" | "failed";
  method?: string;
}

export function createOrder(input: { amountPaise: number; receipt: string; notes: Record<string, string> }) {
  return call<Order>("POST", "/orders", {
    amount: input.amountPaise,
    currency: "INR",
    receipt: input.receipt,
    notes: input.notes,
  });
}

export function fetchPayment(paymentId: string) {
  return call<Payment>("GET", `/payments/${encodeURIComponent(paymentId)}`);
}

/** Captures an authorised payment, for accounts that don't capture automatically. */
export function capturePayment(paymentId: string, amountPaise: number) {
  return call<Payment>("POST", `/payments/${encodeURIComponent(paymentId)}/capture`, {
    amount: amountPaise,
    currency: "INR",
  });
}

function sameHex(a: string, b: string) {
  const x = Buffer.from(a, "utf8");
  const y = Buffer.from(b, "utf8");
  return x.length === y.length && timingSafeEqual(x, y);
}

/** Checkout's proof of payment: HMAC-SHA256 of "order_id|payment_id" with the key secret. */
export function validPaymentSignature(orderId: string, paymentId: string, signature: string, secret = config.payments.keySecret) {
  if (!secret || !signature) return false;
  const expected = createHmac("sha256", secret).update(`${orderId}|${paymentId}`).digest("hex");
  return sameHex(expected, signature);
}

/** A webhook's X-Razorpay-Signature: HMAC-SHA256 of the raw body with the webhook secret. */
export function validWebhookSignature(rawBody: string, signature: string, secret = config.payments.webhookSecret) {
  if (!secret || !signature) return false;
  const expected = createHmac("sha256", secret).update(rawBody).digest("hex");
  return sameHex(expected, signature);
}
