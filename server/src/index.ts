import { createHash } from "node:crypto";
import { createReadStream, existsSync } from "node:fs";
import { Readable } from "node:stream";
import { serve } from "@hono/node-server";
import { serveStatic } from "@hono/node-server/serve-static";
import { Hono, type Context, type Next } from "hono";
import { cors } from "hono/cors";
import { z } from "zod";
import { issueSession, readSession, verifyGoogle } from "./auth.js";
import { AttemptLimiter, reviewLoginMatches } from "./reviewLogin.js";
import {
  RazorpayError,
  capturePayment,
  createOrder,
  fetchPayment,
  validPaymentSignature,
  validWebhookSignature,
} from "./razorpay.js";

import { config, toCredits } from "./config.js";
import {
  getOrder,
  recordOrder,
  settleOrder,
  logClassEvent,
  MILLI,
  applyReferral,
  charge,
  getUser,
  migrate,
  referralStats,
  signIn,
  signupCount,
  spentTodayUsd,
  type User,
} from "./db.js";
import {
  Concept,
  Lang,
  Level,
  Persona,
  chatPrompt,
  transcribePrompt,
  doubtsPrompt,
  judgePrompt,
  summaryPrompt,
  topicPrompt,
} from "./prompts.js";
import { usageReport } from "./usage.js";
import { GeminiError, generateJSON, generateSpeech, type CallTag } from "./vertex.js";

type Env = { Variables: { user: User } };
export const app = new Hono<Env>();

app.use(
  "/api/*",
  cors({
    origin: config.corsOrigins === "*" ? "*" : config.corsOrigins.split(",").map((s) => s.trim()),
    allowHeaders: ["Content-Type", "Authorization", "x-session-id", "x-admin-key"],
    exposeHeaders: ["X-Credits", "X-Balance"],
  }),
);

function fail(c: Context, err: unknown, fallback: string) {
  if (err instanceof GeminiError) {
    console.error(`[${c.req.path}]`, err.message);
    return c.json(
      { error: err.userMessage, kind: err.kind, retryable: err.retryable },
      err.status as 422 | 429 | 500 | 502 | 504,
    );
  }
  console.error(`[${c.req.path}]`, err);
  return c.json({ error: fallback, kind: "unknown", retryable: true }, 500);
}

async function body<T extends z.ZodTypeAny>(c: Context, schema: T): Promise<z.infer<T> | null> {
  const parsed = schema.safeParse(await c.req.json().catch(() => null));
  return parsed.success ? parsed.data : null;
}

const round = (n: number) => Math.round(n * 100) / 100;

/* ------------------------------------------------------------- accounts -- */

async function profile(u: User) {
  const stats = await referralStats(u.id);
  return {
    id: u.id,
    email: u.email,
    name: u.name,
    picture: u.picture,
    credits: round(u.balanceMilli / MILLI),
    referralCode: u.referralCode,
    referred: u.referredBy !== null,
    canApplyReferral:
      u.referredBy === null &&
      Date.now() - u.createdAt.getTime() < config.accounts.referralWindowDays * 86_400_000,
    referrals: stats.referred,
    referralEarned: round(stats.earned),
  };
}

/** Signed-in requests only. Puts the user on the context. */
async function requireUser(c: Context<Env>, next: Next) {
  const header = c.req.header("Authorization") ?? "";
  const id = readSession(header.startsWith("Bearer ") ? header.slice(7) : undefined);
  const user = id ? await getUser(id) : null;
  if (!user) return c.json({ error: "Please sign in again.", kind: "unauthenticated" }, 401);
  c.set("user", user);
  return next();
}

/** Blocks Gemini calls once the balance has run out, or the day's budget is spent. */
async function requireCredits(c: Context<Env>, next: Next) {
  if (c.get("user").balanceMilli <= 0) {
    return c.json({ error: "You're out of credits.", kind: "out_of_credits", retryable: false }, 402);
  }
  if (config.dailySpendCapUsd > 0 && (await spentTodayUsd()) >= config.dailySpendCapUsd) {
    return c.json(
      {
        error: "Plico is at capacity for today. Classes open again at midnight.",
        kind: "daily_cap",
        retryable: false,
      },
      503,
    );
  }
  return next();
}

/** A cost-tracking tag whose meter is charged to the user afterwards. */
function tagFor(c: Context<Env>, route: string): CallTag & { meter: { usd: number } } {
  return {
    route,
    session: (c.req.header("x-session-id") ?? c.req.query("session") ?? "").slice(0, 64),
    meter: { usd: 0 },
  };
}

/** Adds a step to the class log, in the background. */
function record(c: Context<Env>, kind: string, topic: string, data: Record<string, unknown>, inClass = true) {
  const session = inClass ? (c.req.header("x-session-id") ?? "").slice(0, 64) : "";
  void logClassEvent({ userId: c.get("user").id, session, kind, topic, data });
}

async function settle(c: Context<Env>, t: ReturnType<typeof tagFor>) {
  const { charged, balance } = await charge(c.get("user").id, t.meter.usd, `${t.route}:${t.session}`);
  return { credits: round(charged), balance: round(balance) };
}

const SignInBody = z.object({
  idToken: z.string().min(10).max(4096),
  referralCode: z.string().max(20).optional(),
});

app.post("/api/auth/google", async (c) => {
  const input = await body(c, SignInBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  let google;
  try {
    google = await verifyGoogle(input.idToken);
  } catch (err) {
    console.error("[auth/google]", err);
    return c.json({ error: "Google sign-in failed. Try again.", kind: "unauthenticated" }, 401);
  }
  try {
    const r = await signIn({ ...google, referralCode: input.referralCode });
    return c.json({ token: issueSession(r.user.id), created: r.created, grants: r.grants, user: await profile(r.user) });
  } catch (err) {
    return fail(c, err, "Couldn't sign you in.");
  }
});

const DevBody = z.object({
  email: z.string().email().max(200),
  name: z.string().max(80).default(""),
  referralCode: z.string().max(20).optional(),
});

const PasswordBody = z.object({
  email: z.string().trim().max(200),
  password: z.string().max(200),
});
const passwordAttempts = new AttemptLimiter();

// Email + password, for the one reviewer account only (see reviewLogin.ts).
app.post("/api/auth/password", async (c) => {
  const account = { email: config.accounts.reviewEmail, password: config.accounts.reviewPassword };
  if (!account.email || !account.password) return c.json({ error: "Not found" }, 404);
  const ip = (c.req.header("x-forwarded-for") ?? "").split(",")[0].trim() || "local";
  if (!passwordAttempts.allow(ip)) {
    return c.json({ error: "Too many attempts. Try again in 15 minutes." }, 429);
  }
  const input = await body(c, PasswordBody);
  if (!input || !reviewLoginMatches(input, account)) {
    return c.json({ error: "That email and password don't match." }, 401);
  }
  try {
    const r = await signIn({ id: `pw:${account.email}`, email: account.email, name: "App Reviewer", picture: "" });
    return c.json({ token: issueSession(r.user.id), created: r.created, grants: r.grants, user: await profile(r.user) });
  } catch (err) {
    return fail(c, err, "Couldn't sign you in.");
  }
});

app.post("/api/auth/dev", async (c) => {
  if (!config.accounts.devAuth) return c.json({ error: "Not found" }, 404);
  const input = await body(c, DevBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  try {
    const r = await signIn({
      id: `dev:${input.email.toLowerCase()}`,
      email: input.email.toLowerCase(),
      name: input.name || input.email.split("@")[0],
      picture: "",
      referralCode: input.referralCode,
    });
    return c.json({ token: issueSession(r.user.id), created: r.created, grants: r.grants, user: await profile(r.user) });
  } catch (err) {
    return fail(c, err, "Couldn't sign you in.");
  }
});

app.get("/api/me", requireUser, async (c) => c.json(await profile(c.get("user"))));

const ReferralBody = z.object({ code: z.string().min(1).max(20) });
const REFERRAL_ERRORS: Record<string, string> = {
  invalid: "That code doesn't exist.",
  own_code: "You can't use your own code.",
  already_referred: "You've already used a referral code.",
  too_late: `Referral codes can only be used in your first ${config.accounts.referralWindowDays} days.`,
  referrer_capped: "That code has been used too many times.",
};

app.post("/api/referral/apply", requireUser, async (c) => {
  const input = await body(c, ReferralBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  const out = await applyReferral(c.get("user").id, input.code);
  if (!out.ok) return c.json({ error: REFERRAL_ERRORS[out.reason], kind: out.reason }, 400);
  const fresh = await getUser(c.get("user").id);
  return c.json({ ok: true, credits: config.accounts.referralNewUser, user: await profile(fresh!) });
});

/* ------------------------------------------------------------- open info -- */

// Not /healthz: Cloud Run reserves paths ending in "z".
app.get("/health", (c) => c.text("ok"));

app.get("/api/config", async (c) => {
  const used = config.databaseUrl ? await signupCount().catch(() => 0) : 0;
  return c.json({
    credits: {
      usdPerCredit: config.accounts.usdPerCredit,
      lowBalance: config.accounts.lowBalance,
      estimateVoice: round(toCredits(config.estimateUsd.voice)),
      estimateText: round(toCredits(config.estimateUsd.text)),
      signupBonus: config.accounts.signupBonus,
      signupBonusLeft: Math.max(0, config.accounts.signupBonusLimit - used),
      referralReferrer: config.accounts.referralReferrer,
      referralNewUser: config.accounts.referralNewUser,
    },
    auth: {
      google: config.accounts.googleClientIds.length > 0,
      googleWebClientId: config.accounts.googleWebClientId,
      googleIosClientId: config.accounts.googleIosClientId,
      dev: config.accounts.devAuth,
      password: Boolean(config.accounts.reviewEmail && config.accounts.reviewPassword),
    },
    payments: {
      provider: config.payments.provider,
      enabled: config.payments.enabled,
      keyId: config.payments.enabled ? config.payments.keyId : "",
      packs: config.payments.packs,
    },
    publicUrl: config.publicUrl,
    voices: ["Puck", "Charon", "Kore", "Fenrir", "Aoede", "Leda", "Orus", "Zephyr"],
  });
});

// Real-money spend across all users. Admin key, or open locally with DEV_AUTH.
app.get("/api/usage", (c) => {
  const admin = process.env.ADMIN_KEY?.trim();
  const ok = admin ? c.req.header("x-admin-key") === admin : config.accounts.devAuth;
  if (!ok) return c.json({ error: "Not found" }, 404);
  const session = c.req.query("session");
  if (session) {
    const s = usageReport(session);
    return s ? c.json(s) : c.json({ error: "Unknown session" }, 404);
  }
  return c.json(usageReport());
});

/* ----------------------------------------------------------------- class -- */

app.use("/api/topic", requireUser, requireCredits);
app.use("/api/doubts", requireUser, requireCredits);
app.use("/api/judge", requireUser, requireCredits);
app.use("/api/summary", requireUser, requireCredits);
app.use("/api/tts", requireUser, requireCredits);
app.use("/api/chat", requireUser, requireCredits);
app.use("/api/transcribe", requireUser, requireCredits);
app.use("/api/payments/order", requireUser);
app.use("/api/payments/verify", requireUser);

const TranscribeBody = z.object({
  // Base64 audio, up to about 15 MB (a long explanation is ~0.4 MB a minute).
  audio: z.string().min(100).max(20_000_000),
  mime: z.string().regex(/^audio\/[a-z0-9.+-]+$/),
  language: Lang.default("en"),
  topic: z.string().trim().max(160).default(""),
});

// The teacher's recording, written down in the class language. Charged like any call.
app.post("/api/transcribe", async (c) => {
  const input = await body(c, TranscribeBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  const t = tagFor(c, "transcribe");
  try {
    const out = await generateJSON<{ text: string }>(
      {
        ...transcribePrompt({ language: input.language, topic: input.topic }),
        model: config.chatModel,
        media: [{ mimeType: input.mime, data: input.audio }],
      },
      t,
    );
    const text = (out.text ?? "").trim();
    if (text) record(c, "said", input.topic, { text, language: input.language, by: "voice" });
    return c.json({ text, ...(await settle(c, t)) });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "Couldn't turn the recording into text.");
  }
});

const ChatBody = z.object({
  topic: z.string().trim().min(1).max(160),
  language: Lang.default("en"),
  teacherName: z.string().trim().max(60).default(""),
  utterance: z.string().trim().min(1).max(300),
  students: z.array(Persona).min(1).max(8),
});

// A short phrase from the teacher: small talk (one student answers), an invitation to ask
// questions (hands go up), or just part of the lesson. The model decides, in any wording.
const INTENTS = ["small_talk", "questions", "lesson"] as const;

app.post("/api/chat", async (c) => {
  const input = await body(c, ChatBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  const t = tagFor(c, "chat");
  try {
    const out = await generateJSON<{ intent: string; student_id: string; reply: string }>(
      { ...chatPrompt(input), model: config.chatModel },
      t,
    );
    let intent = (INTENTS as readonly string[]).includes(out.intent) ? out.intent : "lesson";
    const student = input.students.find((s) => s.id === out.student_id) ?? input.students[0];
    // The model sometimes says "sir" anyway: use the teacher's name rather than guess a gender.
    const name = input.teacherName.trim();
    const reply = (out.reply ?? "")
      .replace(/\b(sir|ma'?am|madam)\b/gi, name)
      .replace(/\s+([,!?.।])/g, "$1")
      .replace(/([,!?.।])\1+/g, "$1")
      .replace(/\s{2,}/g, " ")
      .replace(/^[\s,!.]+/, "")
      .trim();
    if (intent === "small_talk" && !reply) intent = "lesson";
    const small = intent === "small_talk";
    record(c, "phrase", input.topic, { text: input.utterance, intent, reply: small ? reply : "" });
    return c.json({
      intent,
      studentId: small ? student.id : "",
      reply: small ? reply : "",
      ...(await settle(c, t)),
    });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "The class didn't catch that.");
  }
});

const TopicBody = z.object({
  topic: z.string().trim().min(1).max(160),
  level: Level.default("MEDIUM"),
  language: Lang.default("en"),
});

app.post("/api/topic", async (c) => {
  const input = await body(c, TopicBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  const t = tagFor(c, "topic");
  try {
    const out = await generateJSON<{
      verdict: "TEACHABLE" | "DECLINED" | "UNINTELLIGIBLE";
      reason: string;
      title: string;
      concepts: Concept[];
    }>(topicPrompt(input), t);
    const teachable = out.verdict === "TEACHABLE" && out.concepts.length > 0;
    record(c, "topic", input.topic, {
      verdict: teachable ? "TEACHABLE" : out.verdict,
      title: out.title,
      reason: out.reason,
      concepts: teachable ? out.concepts.slice(0, 7).map((k) => k.name) : [],
      level: input.level,
      language: input.language,
    }, false);
    return c.json({
      verdict: teachable ? "TEACHABLE" : out.verdict === "TEACHABLE" ? "UNINTELLIGIBLE" : out.verdict,
      reason: out.reason,
      title: teachable ? out.title.trim() || input.topic : "",
      concepts: teachable ? out.concepts.slice(0, 7) : [],
      ...(await settle(c, t)),
    });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "Couldn't set up that topic.");
  }
});

const DoubtsBody = z.object({
  topic: z.string().trim().min(1).max(160),
  level: Level.default("MEDIUM"),
  language: Lang.default("en"),
  transcript: z.string().trim().min(1).max(12_000),
  students: z.array(Persona).min(1).max(8),
  concepts: z.array(Concept).min(1).max(10),
  asked: z.array(z.string().max(400)).max(60).default([]),
  maxPerStudent: z.number().int().min(1).max(3).default(3),
  style: z.enum(["interactive", "presentation"]).optional(),
  auto: z.boolean().optional(),
});

app.post("/api/doubts", async (c) => {
  const input = await body(c, DoubtsBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  const t = tagFor(c, "doubts");
  try {
    const raw = await generateJSON<{
      doubts: {
        student_id: string;
        question: string;
        severity: number;
        concept_id: string;
        looking_for: string;
      }[];
    }>(doubtsPrompt(input), t);

    const studentIds = new Set(input.students.map((s) => s.id));
    const conceptIds = new Set(input.concepts.map((k) => k.id));
    const perStudent = new Map<string, number>();
    const stamp = Date.now().toString(36);

    const doubts = raw.doubts
      .filter((d) => studentIds.has(d.student_id) && d.question.trim())
      .filter((d) => {
        const n = (perStudent.get(d.student_id) ?? 0) + 1;
        perStudent.set(d.student_id, n);
        return n <= input.maxPerStudent;
      })
      .map((d, i) => ({
        id: `${stamp}-${i}`,
        studentId: d.student_id,
        question: d.question.trim(),
        severity: Math.min(3, Math.max(1, Math.round(d.severity || 1))),
        conceptId: conceptIds.has(d.concept_id) ? d.concept_id : input.concepts[0].id,
        lookingFor: d.looking_for.trim(),
      }));

    const nameOf = new Map(input.students.map((s) => [s.id, s.name]));
    record(c, "doubts", input.topic, {
      style: input.style ?? "",
      opened: input.auto ? "by the class" : "by the teacher",
      level: input.level,
      language: input.language,
      students: input.students.map((s) => `${s.name} (${s.style})`),
      explanation: input.transcript,
      raised: doubts.map((d) => ({ student: nameOf.get(d.studentId) ?? d.studentId, question: d.question, severity: d.severity })),
    });
    return c.json({ doubts, ...(await settle(c, t)) });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "The room went quiet. Try explaining again.");
  }
});

const JudgeBody = z.object({
  topic: z.string().trim().min(1).max(160),
  level: Level.default("MEDIUM"),
  language: Lang.default("en"),
  student: Persona,
  students: z.array(Persona).max(8).default([]),
  question: z.string().trim().min(1).max(600),
  lookingFor: z.string().trim().min(1).max(600),
  depth: z.number().int().min(0).max(3).default(0),
  answer: z.string().trim().min(1).max(6000),
  open: z
    .array(
      z.object({
        id: z.string().max(60),
        studentId: z.string().max(40),
        question: z.string().max(600),
        lookingFor: z.string().max(600),
      }),
    )
    .max(30)
    .default([]),
});

app.post("/api/judge", async (c) => {
  const input = await body(c, JudgeBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  const t = tagFor(c, "judge");
  try {
    const v = await generateJSON<{
      resolved: boolean;
      quality: number;
      reply: string;
      gap: string;
      follow_up: string;
      follow_up_looking_for: string;
      also_cleared: { doubt_id: string; line: string }[];
    }>(judgePrompt(input), t);

    const mayPress = input.depth < input.student.persistence;
    const followUp =
      !v.resolved && mayPress && v.follow_up?.trim()
        ? {
            question: v.follow_up.trim(),
            lookingFor: v.follow_up_looking_for?.trim() || v.gap || input.lookingFor,
          }
        : null;

    const openIds = new Set(input.open.map((d) => d.id));
    const seen = new Set<string>();
    const alsoCleared = (v.also_cleared ?? [])
      .filter((a) => openIds.has(a.doubt_id) && !seen.has(a.doubt_id) && seen.add(a.doubt_id))
      .map((a) => ({ doubtId: a.doubt_id, line: a.line.trim() }));

    record(c, "answer", input.topic, {
      student: input.student.name,
      question: input.question,
      attempt: input.depth + 1,
      answer: input.answer,
      resolved: Boolean(v.resolved),
      quality: Number(v.quality) || 0,
      gap: v.resolved ? "" : v.gap,
      reply: v.reply,
      followUp: followUp?.question ?? "",
      alsoCleared: alsoCleared.length,
    });
    return c.json({
      resolved: Boolean(v.resolved),
      quality: Math.min(1, Math.max(0, Number(v.quality) || 0)),
      reply: v.reply.trim(),
      gap: v.resolved ? "" : v.gap.trim(),
      followUp,
      alsoCleared,
      ...(await settle(c, t)),
    });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "Couldn't judge that answer.");
  }
});

const SummaryBody = z.object({
  topic: z.string().trim().min(1).max(160),
  level: Level.default("MEDIUM"),
  doubts: z
    .array(
      z.object({
        student: z.string().max(40),
        question: z.string().max(600),
        status: z.string().max(40),
        gap: z.string().max(400).default(""),
      }),
    )
    .max(40),
});

app.post("/api/summary", async (c) => {
  const input = await body(c, SummaryBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  if (input.doubts.length === 0) {
    return c.json({ note: "The class ended before anyone asked anything.", focus: "", credits: 0 });
  }
  const t = tagFor(c, "summary");
  try {
    const out = await generateJSON<{ note: string; focus: string }>(summaryPrompt(input), t);
    record(c, "report", input.topic, { doubts: input.doubts, note: out.note, focus: out.focus });
    return c.json({ note: out.note.trim(), focus: out.focus.trim(), ...(await settle(c, t)) });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "Couldn't write the summary.");
  }
});

// GET so a plain audio fetch works everywhere. A cached line costs nothing.
const ttsCache = new Map<string, Buffer>();
const TTS_CACHE_MAX = 300;

const TtsQuery = z.object({
  text: z.string().trim().min(1).max(800),
  voice: z.string().trim().min(1).max(40),
});

// The line's text travels in a POST body, so it never lands in request logs.
// GET stays for app versions that still send it in the address.
app.get("/api/tts", async (c) => {
  const parsed = TtsQuery.safeParse({ text: c.req.query("text"), voice: c.req.query("voice") });
  if (!parsed.success) return c.json({ error: "Invalid request" }, 400);
  return speak(c, parsed.data);
});
app.post("/api/tts", async (c) => {
  const q = await body(c, TtsQuery);
  if (!q) return c.json({ error: "Invalid request" }, 400);
  return speak(c, q);
});

async function speak(c: Context<Env>, q: z.infer<typeof TtsQuery>) {
  const key = createHash("sha1").update(`${config.ttsModel}|${q.voice}|${q.text}`).digest("hex");
  const t = tagFor(c, "tts");
  try {
    let wav = ttsCache.get(key);
    if (!wav) {
      wav = await generateSpeech(q, t);
      ttsCache.set(key, wav);
      if (ttsCache.size > TTS_CACHE_MAX) ttsCache.delete(ttsCache.keys().next().value!);
    }
    const s = await settle(c, t);
    return c.body(new Uint8Array(wav), 200, {
      "Content-Type": "audio/wav",
      "Content-Length": String(wav.length),
      "Cache-Control": "private, max-age=86400",
      "X-Credits": String(s.credits),
      "X-Balance": String(s.balance),
    });
  } catch (err) {
    await settle(c, t).catch(() => {});
    return fail(c, err, "Voice unavailable.");
  }
}

/* ------------------------------------------------------------- android -- */

// plico.live/android downloads the app. release.sh puts the APK here.
// It's streamed without a Content-Length: Cloud Run caps fixed-size responses at
// 32 MB, and the APK (32- and 64-bit phones) is bigger than that.
const APK = "./web/download/Plico.apk";
app.get("/android", (c) => {
  if (!existsSync(APK)) return c.text("The Android app isn't available right now.", 404);
  const body = Readable.toWeb(createReadStream(APK)) as unknown as ReadableStream;
  return new Response(body, {
    headers: {
      "Content-Type": "application/vnd.android.package-archive",
      "Content-Disposition": 'attachment; filename="Plico.apk"',
      "Cache-Control": "no-cache",
    },
  });
});

/* ------------------------------------------------------------ payments -- */

const OrderBody = z.object({ packId: z.string().trim().min(1).max(40) });

// Starts a purchase: a Razorpay order for one credit pack, for Checkout to pay.
app.post("/api/payments/order", async (c) => {
  if (!config.payments.enabled) return c.json({ error: "Payments aren't available yet." }, 503);
  const input = await body(c, OrderBody);
  const pack = input && config.payments.packs.find((p) => p.id === input.packId);
  if (!pack) return c.json({ error: "Unknown pack" }, 400);
  const user = c.get("user");
  const amountPaise = Math.round(pack.price_inr * 100);
  try {
    const order = await createOrder({
      amountPaise,
      receipt: `cc_${user.signupNumber}_${Date.now().toString(36)}`,
      notes: { app: "plico", user_id: user.id, pack_id: pack.id, credits: String(pack.credits) },
    });
    await recordOrder({ orderId: order.id, userId: user.id, packId: pack.id, credits: pack.credits, amountPaise });
    return c.json({
      orderId: order.id,
      amount: amountPaise,
      currency: "INR",
      keyId: config.payments.keyId,
      credits: pack.credits,
      name: user.name,
      email: user.email,
    });
  } catch (err) {
    console.error("order failed:", (err as Error).message);
    return c.json({ error: "Couldn't start the payment. Try again." }, 502);
  }
});

/**
 * Confirms a payment with Razorpay itself and adds the credits. Captures it first
 * when the account doesn't capture automatically.
 */
async function confirmPayment(orderId: string, paymentId: string) {
  const order = await getOrder(orderId);
  if (!order) return { ok: false as const, reason: "unknown order" };
  if (order.status === "paid") return { ok: true as const, ...(await settleOrder(orderId, paymentId)) };
  let p = await fetchPayment(paymentId);
  if (p.order_id !== orderId || p.amount !== order.amountPaise || p.currency !== "INR") {
    return { ok: false as const, reason: "payment doesn't match the order" };
  }
  if (p.status === "authorized") p = await capturePayment(paymentId, order.amountPaise);
  if (p.status !== "captured") return { ok: false as const, reason: `payment ${p.status}` };
  return { ok: true as const, ...(await settleOrder(orderId, paymentId, p.method ?? "")) };
}

const VerifyBody = z.object({
  orderId: z.string().trim().min(1).max(64),
  paymentId: z.string().trim().min(1).max(64),
  signature: z.string().trim().min(1).max(200),
});

// Checkout finished: check its signature, confirm with Razorpay, add the credits.
app.post("/api/payments/verify", async (c) => {
  const input = await body(c, VerifyBody);
  if (!input) return c.json({ error: "Invalid request" }, 400);
  if (!validPaymentSignature(input.orderId, input.paymentId, input.signature)) {
    return c.json({ error: "That payment couldn't be verified." }, 400);
  }
  const order = await getOrder(input.orderId);
  if (!order || order.userId !== c.get("user").id) return c.json({ error: "Unknown order" }, 404);
  try {
    const r = await confirmPayment(input.orderId, input.paymentId);
    if (!r.ok) return c.json({ error: "The payment didn't go through." }, 402);
    return c.json({ credited: r.credited, balance: r.balance });
  } catch (err) {
    console.error("verify failed:", (err as Error).message);
    const msg = err instanceof RazorpayError ? "Couldn't confirm the payment yet. Your credits will arrive shortly." : "Something went wrong.";
    return c.json({ error: msg }, 502);
  }
});

// Razorpay's own notice that an order was paid: credits arrive even if the app
// closed mid-payment. Shared with Dharam's account, so other orders are ignored.
app.post("/api/payments/webhook", async (c) => {
  const raw = await c.req.text();
  if (!validWebhookSignature(raw, c.req.header("x-razorpay-signature") ?? "")) {
    return c.json({ error: "bad signature" }, 401);
  }
  let evt: { event?: string; payload?: { payment?: { entity?: { id?: string; order_id?: string } } } };
  try {
    evt = JSON.parse(raw);
  } catch {
    return c.json({ error: "bad json" }, 400);
  }
  if (evt.event !== "payment.captured" && evt.event !== "order.paid") return c.json({ ok: true });
  const pay = evt.payload?.payment?.entity;
  if (!pay?.id || !pay.order_id) return c.json({ ok: true });
  try {
    const r = await confirmPayment(pay.order_id, pay.id);
    if (!r.ok && r.reason !== "unknown order") console.warn("webhook:", r.reason, pay.order_id);
    return c.json({ ok: true });
  } catch (err) {
    console.error("webhook failed:", (err as Error).message);
    return c.json({ error: "retry" }, 500); // Razorpay retries
  }
});

/* ------------------------------------------------------------- web app -- */

// The Flutter web build, when deployed alongside the API (server/web).
// Flutter's file names aren't content-hashed, so nothing is cached long-term.
if (existsSync("./web/index.html")) {
  const noCache = (_path: string, c: Context) => {
    c.header("Cache-Control", "no-cache");
  };
  app.use("/*", serveStatic({ root: "./web", onFound: noCache }));
  app.get("*", serveStatic({ path: "./web/index.html", onFound: noCache }));
}

/* ----------------------------------------------------------------- serve -- */

if (process.env.NODE_ENV !== "test") {
  if (config.databaseUrl) await migrate();
  else console.warn("DATABASE_URL is not set: sign-in and class endpoints will fail.");
  serve({ fetch: app.fetch, port: config.port }, (info) => {
    console.log(`Plico API on http://localhost:${info.port}`);
  });
}
