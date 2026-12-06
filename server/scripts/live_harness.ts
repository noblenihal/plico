/**
 * Live interview harness: plays a candidate against the real /api/live, with no microphone.
 *
 * The candidate's answers are written by Gemini Flash-Lite and spoken with Gemini TTS,
 * mixed into continuous pink noise (a noisy classroom), and streamed in real time.
 * Each question gets a scripted behaviour:
 *   q0 introduction with a 2.5 s thinking pause mid-answer
 *   q1 barge-in: talks over the question, asks to repeat, then answers
 *   q2 asks to skip ("aage badhiye, next question")
 *   q3 stays silent (expect one hint, then moving on)
 *   q4 "pata nahi" (expect the hint), then answers
 *   q5+ switches to Tamil
 * Usage (server running locally with DEV_AUTH=true):
 *   npx tsx scripts/live_harness.ts [--drop] [--out DIR]
 * Writes DIR/timeline.jsonl, DIR/summary.json and DIR/call.wav (panel + candidate audio).
 */
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync, appendFileSync } from "node:fs";
import { join } from "node:path";
import WebSocket from "ws";

const API = process.env.API ?? "http://localhost:8787";
const argv = process.argv.slice(2);
const DROP = argv.includes("--drop");
const OUT = argv.includes("--out") ? argv[argv.indexOf("--out") + 1] : "harness-out";
const CACHE = join(OUT, "tts");
mkdirSync(CACHE, { recursive: true });
const TIMELINE = join(OUT, "timeline.jsonl");
writeFileSync(TIMELINE, "");

const t0 = Date.now();
const now = () => ((Date.now() - t0) / 1000).toFixed(1);
function log(kind: string, data: Record<string, unknown> = {}) {
  const line = { t: Number(now()), kind, ...data };
  appendFileSync(TIMELINE, JSON.stringify(line) + "\n");
  const brief = JSON.stringify(data);
  console.log(`${now().padStart(6)}s ${kind} ${brief.length > 220 ? brief.slice(0, 220) + "…" : brief}`);
}

/* ---------------------------------------------------------------- gemini -- */

const token = () =>
  execFileSync("gcloud", ["auth", "print-access-token"], { env: { ...process.env, CLOUDSDK_ACTIVE_CONFIG_NAME: "dharam" } })
    .toString()
    .trim();
let gtoken = token();

async function gemini(model: string, body: unknown) {
  const url = `https://aiplatform.googleapis.com/v1/projects/dharam-live/locations/global/publishers/google/models/${model}:generateContent`;
  const res = await fetch(url, {
    method: "POST",
    headers: { Authorization: `Bearer ${gtoken}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  if (res.status === 401) gtoken = token();
  const j = (await res.json()) as any;
  return j.candidates?.[0]?.content?.parts ?? [];
}

/** A candidate's spoken answer to what the panel just said. */
async function answerText(panelSaid: string, lang: string, style = ""): Promise<string> {
  const parts = await gemini("gemini-3.5-flash-lite", {
    contents: [
      {
        role: "user",
        parts: [
          {
            text:
              `You are a 21-year-old candidate in a mock interview for a retail sales associate job in a mall store. ` +
              `The interviewer just said: "${panelSaid}". Reply as the candidate would, out loud, in ${lang}, in 2 or 3 short sentences. ` +
              `${style} Output only the spoken words.`,
          },
        ],
      },
    ],
    generationConfig: { temperature: 0.9 },
  });
  return parts.map((p: any) => p.text ?? "").join("").trim() || "Ji, main customer ki baat dhyaan se sunta hoon.";
}

/** 16 kHz mono PCM of a line, cached. */
async function speech(text: string, voice = "Puck"): Promise<Buffer> {
  const key = join(CACHE, Buffer.from(voice + text).toString("base64url").slice(0, 80) + ".pcm");
  if (existsSync(key)) return readFileSync(key);
  const parts = await gemini("gemini-3.8-flash-tts", {
    contents: [{ role: "user", parts: [{ text }] }],
    generationConfig: { responseModalities: ["AUDIO"], speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: voice } } } },
  });
  const p = parts.find((x: any) => x.inlineData);
  if (!p) throw new Error("TTS returned nothing");
  const rate = Number(/rate=(\d+)/.exec(p.inlineData.mimeType)?.[1] ?? 24000);
  writeFileSync(key + ".raw", Buffer.from(p.inlineData.data, "base64"));
  execFileSync("ffmpeg", ["-loglevel", "error", "-y", "-f", "s16le", "-ar", String(rate), "-ac", "1", "-i", key + ".raw", "-ar", "16000", "-ac", "1", "-f", "s16le", key]);
  return readFileSync(key);
}

/* ------------------------------------------------------------------- mic -- */

const FRAME = 640; // samples: 40 ms at 16 kHz
const noise = (() => {
  // Pink-ish noise at about -38 dBFS: a quiet but busy room.
  const n = 16000 * 10;
  const b = Buffer.alloc(n * 2);
  let b0 = 0, b1 = 0, b2 = 0;
  for (let i = 0; i < n; i++) {
    const w = Math.random() * 2 - 1;
    b0 = 0.99765 * b0 + w * 0.099046;
    b1 = 0.963 * b1 + w * 0.2965164;
    b2 = 0.57 * b2 + w * 1.0526913;
    b.writeInt16LE(Math.max(-32768, Math.min(32767, Math.round((b0 + b1 + b2 + w * 0.1848) * 250))), i * 2);
  }
  return b;
})();
let noisePos = 0;
let speechQueue: Buffer[] = [];
let speechBuf: Buffer | null = null;
let speechPos = 0;
let speakingNow = false;
let silentFrames = 0;
const micLog: Buffer[] = [];
const panelLog: { at: number; pcm: Buffer }[] = [];

function mixFrame(): Buffer {
  const out = Buffer.alloc(FRAME * 2);
  for (let i = 0; i < FRAME; i++) {
    let v = noise.readInt16LE(noisePos);
    noisePos = (noisePos + 2) % noise.length;
    if (speechBuf && speechPos < speechBuf.length) {
      v += speechBuf.readInt16LE(speechPos);
      speechPos += 2;
    }
    out.writeInt16LE(Math.max(-32768, Math.min(32767, v)), i * 2);
  }
  if (speechBuf && speechPos >= speechBuf.length) {
    speechBuf = speechQueue.shift() ?? null;
    speechPos = 0;
  }
  return out;
}

function say(...clips: Buffer[]) {
  speechQueue.push(...clips);
  if (!speechBuf) {
    speechBuf = speechQueue.shift() ?? null;
    speechPos = 0;
  }
}
const pause = (ms: number) => Buffer.alloc(Math.round((ms / 1000) * 16000) * 2);
const isSilence = (b: Buffer) => b.every((x) => x === 0);

/* ------------------------------------------------------------------ call -- */

const setup = {
  role: "Retail sales associate at a mall clothing store",
  level: "BASIC",
  language: "hinglish",
  round: "general",
  candidateName: "Ravi",
  material: { cv: "", jd: "Handle customers on the floor, billing, returns and refunds, keep the store tidy. Hindi and English.", notes: "" },
  panel: [
    { id: "riya", name: "Riya", background: "store manager", style: "hr", voice: "Aoede", strictness: "normal", persistence: 2, tone: "warm" },
    { id: "tanmay", name: "Tanmay", background: "senior floor supervisor", style: "real", voice: "Orus", strictness: "normal", persistence: 2, tone: "blunt" },
  ],
};

interface State {
  ws: WebSocket | null;
  interviewId: string;
  q: { id: string; index: number; panelistId: string; text: string } | null;
  stepDone: Set<string>;
  lastPanel: string;
  panelTurnText: string;
  questionsSeen: { id: string; index: number; text: string; panelistId: string }[];
  outcomes: Record<string, string>;
  hints: Record<string, number>;
  latencies: number[];
  interrupts: number;
  panelTurns: { turn: number; who: string; text: string; q: string | null }[];
  ended: boolean;
  dropped: boolean;
  lang: string;
}
const st: State = {
  ws: null,
  interviewId: "",
  q: null,
  stepDone: new Set(),
  lastPanel: "",
  panelTurnText: "",
  questionsSeen: [],
  outcomes: {},
  hints: {},
  latencies: [],
  interrupts: 0,
  panelTurns: [],
  ended: false,
  dropped: false,
  lang: "Hinglish (Hindi and English mixed, in Roman script)",
};

let busy = false;
async function act(kind: string, fn: () => Promise<void>) {
  if (busy) return;
  busy = true;
  try {
    log("act", { kind, q: st.q?.index });
    await fn();
  } catch (err) {
    log("act_error", { kind, err: String(err) });
  } finally {
    busy = false;
  }
}

async function answer(style = "") {
  const text = await answerText(st.lastPanel, st.lang, style);
  log("candidate_says", { text });
  say(await speech(text));
}

/** Decides what the candidate does after the panel finishes a turn. */
function onPanelDone() {
  if (st.ended || !st.q) return;
  const i = Number(st.q.id.slice(1)); // q0 is the introduction
  const key = (s: string) => `${st.q!.id}:${s}`;
  if (i === 0 && !st.stepDone.has(key("intro"))) {
    st.stepDone.add(key("intro"));
    return act("intro_with_pause", async () => {
      const a = await speech("Hi, main Ravi hoon. Maine abhi B.Com complete kiya hai, Lucknow se.");
      const b = await speech("Aur... retail mein isliye aana chahta hoon kyunki mujhe logon se baat karna achha lagta hai.");
      say(a, pause(2500), b);
    });
  }
  if (i === 2 && !st.stepDone.has(key("skip"))) {
    st.stepDone.add(key("skip"));
    return act("skip_by_voice", async () => say(await speech("Sorry, ye wala mujhe nahi aata. Aage badhiye, next question please.")));
  }
  if (i === 3) {
    log("act", { kind: "stay_silent", q: i });
    return;
  }
  if (i === 4 && !st.stepDone.has(key("dontknow"))) {
    st.stepDone.add(key("dontknow"));
    return act("dont_know", async () => say(await speech("Hmm... pata nahi, mujhe iska idea nahi hai.")));
  }
  if (i >= 5 && !st.stepDone.has("tamil")) {
    st.stepDone.add("tamil");
    st.lang = "Tamil (in Tamil script)";
    return act("switch_to_tamil", () => answer("Answer in Tamil only."));
  }
  if (DROP && i === 1 && !st.dropped && st.stepDone.has(key("barge"))) {
    st.dropped = true;
    return act("drop_connection", async () => {
      await answer();
      setTimeout(() => {
        log("drop", {});
        st.ws?.terminate();
        setTimeout(() => connect(true), 2500);
      }, 4000);
    });
  }
  // A hand-over "thank you" or a bare acknowledgement isn't a question: wait for one.
  if (!st.lastPanel.includes("?") && st.lastPanel.split(/\s+/).length < 12) {
    log("act", { kind: "wait", q: i });
    return;
  }
  return act("answer", () => answer());
}

/** The panel started speaking: q1's question gets talked over once. */
function onPanelStart() {
  if (st.q?.id === "q1" && !st.stepDone.has(`${st.q.id}:barge`)) {
    st.stepDone.add(`${st.q.id}:barge`);
    setTimeout(async () => {
      log("act", { kind: "barge_in", q: 1 });
      say(await speech("Sorry sorry, ek second, aap phir se bol sakte hain? Aawaz cut ho gayi."));
    }, 1200);
  }
}

async function connect(resume = false) {
  const auth = (await (
    await fetch(`${API}/api/auth/dev`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: "harness@plico.test", name: "Ravi" }),
    })
  ).json()) as { token: string };
  const ws = new WebSocket(`${API.replace(/^http/, "ws")}/api/live`);
  st.ws = ws;
  ws.binaryType = "nodebuffer";
  ws.on("open", () => {
    ws.send(JSON.stringify({ type: "hello", token: auth.token, setup, ...(resume ? { interviewId: st.interviewId } : {}) }));
    log(resume ? "reconnect" : "connect", {});
  });
  ws.on("message", (data, isBinary) => {
    if (isBinary) {
      const b = data as Buffer;
      panelLog.push({ at: Date.now(), pcm: b.subarray(4) });
      return;
    }
    const m = JSON.parse(data.toString());
    switch (m.type) {
      case "ready":
        st.interviewId = m.interviewId;
        log("ready", m);
        break;
      case "question":
        if (m.question) {
          st.q = m.question;
          st.questionsSeen.push(m.question);
          log("question", { index: m.question.index, by: m.question.panelistId, text: m.question.text });
        } else {
          if (st.q) st.outcomes[st.q.id] = m.outcome;
          log("question_closed", { outcome: m.outcome, clearBoard: m.clearBoard });
        }
        break;
      case "speaker":
        if (typeof m.afterVoiceMs === "number") st.latencies.push(m.afterVoiceMs);
        st.panelTurnText = "";
        log("speaker", { who: m.panelistId, turn: m.turn, afterVoiceMs: m.afterVoiceMs });
        onPanelStart();
        break;
      case "caption":
        if (m.who !== "you") st.panelTurnText = m.full ? m.text : st.panelTurnText + m.text;
        break;
      case "interrupted":
        st.interrupts++;
        log("interrupted", { turn: m.turn, said: st.panelTurnText });
        break;
      case "turn_done":
        st.lastPanel = st.panelTurnText.trim();
        st.panelTurns.push({ turn: m.turn, who: "", text: st.lastPanel, q: st.q?.id ?? null });
        log("panel_said", { text: st.lastPanel });
        onPanelDone();
        break;
      case "trace":
        if (m.event === "hint") st.hints[m.q] = (st.hints[m.q] ?? 0) + 1;
        log("trace", m);
        break;
      case "ended":
        st.ended = true;
        log("ended", { reason: m.reason, questions: m.report?.questions?.map((q: any) => `${q.id}:${q.status}${q.hintUsed ? "+hint" : ""}`) });
        finish(m.report);
        break;
      case "cost":
      case "balance":
        break;
      default:
        log(m.type, m);
    }
  });
  ws.on("close", (code) => log("closed", { code }));
}

/* ------------------------------------------------------------------ loop -- */

setInterval(() => {
  const frame = mixFrame();
  micLog.push(frame);
  const ws = st.ws;
  if (!ws || ws.readyState !== WebSocket.OPEN) return;
  // The app's voice detector, simplified: speech on when the clip plays, off after 600 ms without it.
  const voiced = speechBuf !== null && !isSilence(speechBuf.subarray(Math.max(0, speechPos - FRAME * 2), speechPos));
  if (voiced) {
    silentFrames = 0;
    if (!speakingNow) {
      speakingNow = true;
      ws.send(JSON.stringify({ type: "voice", on: true }));
    }
  } else if (speakingNow && ++silentFrames >= 15) {
    speakingNow = false;
    ws.send(JSON.stringify({ type: "voice", on: false }));
  }
  ws.send(frame);
}, 40);

function finish(report?: any) {
  // Repeated questions: the same planned question shown twice, or a closed question asked again.
  const ids = st.questionsSeen.map((q) => q.id);
  const repeatedIds = ids.filter((id, i) => ids.indexOf(id) !== i);
  const lat = [...st.latencies].sort((a, b) => a - b);
  const pct = (p: number) => (lat.length ? lat[Math.min(lat.length - 1, Math.floor(p * lat.length))] : null);
  const summary = {
    interviewId: st.interviewId,
    questions: st.questionsSeen.map((q) => ({ id: q.id, by: q.panelistId, text: q.text, outcome: st.outcomes[q.id] ?? "open", hints: st.hints[q.id] ?? 0 })),
    repeatedQuestionIds: [...new Set(repeatedIds)],
    maxHintsPerQuestion: Math.max(0, ...Object.values(st.hints)),
    interruptions: st.interrupts,
    latencyMs: { p50: pct(0.5), p95: pct(0.95), n: lat.length },
    costInr: report?.inr ?? null,
    seconds: Math.round((Date.now() - t0) / 1000),
    report,
  };
  writeFileSync(join(OUT, "summary.json"), JSON.stringify(summary, null, 2));
  writeCallWav();
  console.log("\nSUMMARY", JSON.stringify({ ...summary, report: undefined }, null, 2));
  setTimeout(() => process.exit(0), 300);
}

/** Candidate mic and panel audio on one timeline, for listening back. */
function writeCallWav() {
  const mic = Buffer.concat(micLog); // 16 kHz
  const seconds = mic.length / 32000 + 5;
  const rate = 24000;
  const out = new Int16Array(Math.ceil(seconds * rate));
  for (let i = 0; i < out.length; i++) {
    const j = Math.floor((i * 16000) / rate) * 2;
    if (j + 1 < mic.length) out[i] = mic.readInt16LE(j);
  }
  let cursor = 0;
  for (const p of panelLog) {
    const start = Math.max(cursor, Math.floor(((p.at - t0) / 1000) * rate));
    for (let k = 0; k < p.pcm.length / 2 && start + k < out.length; k++) {
      out[start + k] = Math.max(-32768, Math.min(32767, out[start + k] + p.pcm.readInt16LE(k * 2)));
    }
    cursor = start + p.pcm.length / 2;
  }
  const data = Buffer.from(out.buffer);
  const h = Buffer.alloc(44);
  h.write("RIFF", 0);
  h.writeUInt32LE(36 + data.length, 4);
  h.write("WAVEfmt ", 8);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(1, 20);
  h.writeUInt16LE(1, 22);
  h.writeUInt32LE(rate, 24);
  h.writeUInt32LE(rate * 2, 28);
  h.writeUInt16LE(2, 32);
  h.writeUInt16LE(16, 34);
  h.write("data", 36);
  h.writeUInt32LE(data.length, 40);
  writeFileSync(join(OUT, "call.wav"), Buffer.concat([h, data]));
}

setTimeout(() => {
  log("timeout", {});
  finish();
}, Number(process.env.HARNESS_MAX_S ?? 600) * 1000);

void connect();
