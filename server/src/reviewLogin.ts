import { createHash, timingSafeEqual } from "node:crypto";

/**
 * Email + password sign-in for one reviewer account (e.g. Razorpay's website
 * review). Sign-in only: nobody can create an account this way. The password
 * lives in Secret Manager; everyone else signs in with Google.
 */
export function reviewLoginMatches(
  input: { email: string; password: string },
  account: { email: string; password: string },
): boolean {
  if (!account.email || !account.password) return false;
  const digest = (s: string) => createHash("sha256").update(s, "utf8").digest();
  // Hash both sides so the comparison takes the same time whatever was typed.
  const emailOk = timingSafeEqual(digest(input.email.trim().toLowerCase()), digest(account.email.trim().toLowerCase()));
  const passwordOk = timingSafeEqual(digest(input.password), digest(account.password));
  return emailOk && passwordOk;
}

/** Allows a few attempts per caller per window, so the password can't be guessed. */
export class AttemptLimiter {
  private readonly seen = new Map<string, { count: number; resetAt: number }>();

  constructor(
    private readonly max = 8,
    private readonly windowMs = 15 * 60_000,
  ) {}

  /** Records an attempt; false when this caller is over the limit. */
  allow(key: string, now = Date.now()): boolean {
    const e = this.seen.get(key);
    if (!e || e.resetAt <= now) {
      this.seen.set(key, { count: 1, resetAt: now + this.windowMs });
      if (this.seen.size > 10_000) this.prune(now);
      return true;
    }
    e.count += 1;
    return e.count <= this.max;
  }

  private prune(now: number) {
    for (const [k, v] of this.seen) if (v.resetAt <= now) this.seen.delete(k);
  }
}
