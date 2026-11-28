/**
 * Sign-in and sessions.
 *
 * The app signs in with Google and sends us the ID token. We verify it against
 * our OAuth client IDs, then hand back our own signed session token, so later
 * requests don't depend on Google's token lifetime.
 */
import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { OAuth2Client } from "google-auth-library";
import { config } from "./config.js";

const google = new OAuth2Client();

// A random per-process secret if none is configured: sessions then end on restart.
const fallbackSecret = randomBytes(32).toString("hex");
const secret = () => config.accounts.sessionSecret || fallbackSecret;

const b64 = (s: string) => Buffer.from(s).toString("base64url");
const unb64 = (s: string) => Buffer.from(s, "base64url").toString();
const sign = (payload: string) => createHmac("sha256", secret()).update(payload).digest("base64url");

export function issueSession(userId: string, days = 60): string {
  const payload = `v1.${b64(userId)}.${Math.floor(Date.now() / 1000) + days * 86_400}`;
  return `${payload}.${sign(payload)}`;
}

/** Returns the user id for a valid, unexpired session token. */
export function readSession(token: string | undefined): string | null {
  if (!token) return null;
  const parts = token.split(".");
  if (parts.length !== 4 || parts[0] !== "v1") return null;
  const payload = parts.slice(0, 3).join(".");
  const expected = Buffer.from(sign(payload));
  const given = Buffer.from(parts[3]);
  if (expected.length !== given.length || !timingSafeEqual(expected, given)) return null;
  if (Number(parts[2]) < Date.now() / 1000) return null;
  try {
    return unb64(parts[1]);
  } catch {
    return null;
  }
}

export interface GoogleProfile {
  id: string;
  email: string;
  name: string;
  picture: string;
}

export async function verifyGoogle(idToken: string): Promise<GoogleProfile> {
  if (config.accounts.googleClientIds.length === 0) {
    throw new Error("Google sign-in is not configured (GOOGLE_CLIENT_IDS is empty).");
  }
  const ticket = await google.verifyIdToken({ idToken, audience: config.accounts.googleClientIds });
  const p = ticket.getPayload();
  if (!p?.sub || !p.email) throw new Error("Google did not return an account.");
  if (p.email_verified === false) throw new Error("That Google account's email isn't verified.");
  return { id: `g:${p.sub}`, email: p.email, name: p.name ?? "", picture: p.picture ?? "" };
}
