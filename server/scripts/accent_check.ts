/**
 * Accent check: each chosen interviewer voice opens an English interview and reacts to
 * one answer; Gemini then listens to the recording and rates how Indian the accent is.
 * Usage: npx tsx --env-file-if-exists=.env scripts/accent_check.ts OUT_DIR [variants] [lang]
 *   variants: "live" (what a real call sends) and/or "plain" (no speech language). Default live.
 *   TAKES=n repeats each voice; ANSWER_LANG=en|hinglish sets the candidate's answer language.
 */
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { LIVE_TOOLS, START_LANG, cue, openingCue, panelistInstruction, speechLanguage, type LiveSetup } from "../src/live/prompts.js";
import { LiveSession } from "../src/live/vertexLive.js";
import { generateJSON } from "../src/vertex.js";

const OUT = process.argv[2] ?? "accent";
const VARIANTS = (process.argv[3] ?? "live").split(",");
const LANG = (process.argv[4] ?? "en") as LiveSetup["language"];
const TAKES = Number(process.env.TAKES ?? 1);
mkdirSync(OUT, { recursive: true });

const VOICES = [
  { id: "riya", name: "Riya", background: "HR partner", voice: "Achernar", style: "hr" as const },
  { id: "kiara", name: "Kiara", background: "a senior teammate who plays sceptic", voice: "Sulafat", style: "trap" as const },
  { id: "tanmay", name: "Tanmay", background: "the hiring manager", voice: "Sadachbia", style: "real" as const },
  { id: "iyer", name: "Dr. Iyer", background: "a senior domain expert", voice: "Charon", style: "edge" as const },
];

const ANSWER_LANG = process.env.ANSWER_LANG ?? (LANG === "en" ? "en" : "hinglish");
const ANSWER =
  ANSWER_LANG === "en"
    ? "Hi, I'm Ravi. I did my B.Com from Lucknow, and for the last year I've been working at a mobile store in Hazratganj. I like talking to customers, so I want to grow in sales."
    : "Hi, main Ravi hoon. Lucknow se B.Com kiya hai, aur pichhle ek saal se Hazratganj mein ek mobile store pe kaam kar raha hoon. Customers se baat karna achha lagta hai, isliye sales mein grow karna chahta hoon.";

function setupFor(lead: (typeof VOICES)[number]): LiveSetup {
  const base = { strictness: "normal" as const, persistence: 2, tone: "warm" as const };
  return {
    role: "Sales executive at a consumer electronics chain",
    level: "BASIC",
    language: LANG,
    round: "general",
    candidateName: "Ravi",
    material: { cv: "", jd: "", notes: "" },
    panel: [{ ...base, ...lead }, ...VOICES.filter((v) => v.id !== lead.id).slice(0, 2).map((v) => ({ ...base, ...v }))],
    mustAsk: [],
    purpose: "",
    practical: null,
  } as LiveSetup;
}

function wav(pcm: Buffer, rate = 24000) {
  const h = Buffer.alloc(44);
  h.write("RIFF", 0);
  h.writeUInt32LE(36 + pcm.length, 4);
  h.write("WAVEfmt ", 8);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(1, 20);
  h.writeUInt16LE(1, 22);
  h.writeUInt32LE(rate, 24);
  h.writeUInt32LE(rate * 2, 28);
  h.writeUInt16LE(2, 32);
  h.writeUInt16LE(16, 34);
  h.write("data", 36);
  h.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([h, pcm]);
}

async function take(variant: string, lead: (typeof VOICES)[number], n: number) {
  const setup = setupFor(lead);
  const s = new LiveSession({
    voice: lead.voice,
    systemInstruction: panelistInstruction(setup, setup.panel[0], true),
    tools: LIVE_TOOLS,
    label: `accent:${variant}:${lead.voice}`,
    // "live" is exactly what a real call sends; "plain" leaves the speech language to the model.
    languageCode: variant === "live" ? speechLanguage(setup) : undefined,
  });
  const chunks: Buffer[] = [];
  let text = "";
  let turns = 0;
  const done = new Promise<void>((resolve, reject) => {
    const timer = setTimeout(() => resolve(), 45_000);
    s.on("audio", (b: Buffer) => chunks.push(b));
    s.on("output", (t: string) => (text += t));
    s.on("toolCall", (calls: { id: string; name: string }[]) => {
      s.sendToolResponse(
        calls.map((c) => ({
          id: c.id,
          name: c.name,
          response:
            c.name === "finish_question"
              ? { next_question: "Why do you want to move from a mobile store to a bigger chain?", instruction: "Ask it now." }
              : { status: "open", question: "Please introduce yourself briefly." },
        })),
      );
    });
    let heard = 0;
    s.on("turnComplete", () => {
      if (chunks.length === heard) return;
      turns++;
      chunks.push(Buffer.alloc(24000 * 2 * 0.5));
      heard = chunks.length;
      text += "\n";
      if (turns === 1) s.sendText(`[The candidate says:] ${ANSWER}`, true);
      else {
        clearTimeout(timer);
        resolve();
      }
    });
    s.on("closed", (why: string) => reject(new Error(why)));
  });
  await s.connect();
  s.sendText(cue(openingCue(START_LANG[LANG])), true);
  await done;
  s.close();
  const audio = wav(Buffer.concat(chunks));
  const file = `${variant}-${lead.voice}-${n}.wav`;
  writeFileSync(join(OUT, file), audio);
  const judged = await generateJSON<{ accent: string; indian: number; natural: number; note: string }>(
    {
      system: "You are a phonetician who identifies the accents of English and Hindi speakers from recordings.",
      prompt:
        "Listen to the speaker in this recording (an interviewer). Judge only how they sound, not what they say.\n" +
        "accent: the accent you hear.\n" +
        "indian: 0 = clearly American or British, 5 = neutral or unclear, 10 = clearly a native Indian speaker, like an HR person in Delhi or Bengaluru.\n" +
        "natural: 0 = obviously a synthetic or voice-actor read, 10 = sounds like a real person on a work call.\n" +
        "note: one short line on what gives the accent away (vowels, r, t/d, rhythm, intonation).",
      schema: {
        type: "OBJECT",
        properties: {
          accent: { type: "STRING", enum: ["Indian", "American", "British", "Mixed", "Other"] },
          indian: { type: "INTEGER" },
          natural: { type: "INTEGER" },
          note: { type: "STRING" },
        },
        required: ["accent", "indian", "natural", "note"],
      },
      temperature: 0,
      media: [{ mimeType: "audio/wav", data: audio.toString("base64") }],
    },
    { route: "accent_check" },
  );
  return { variant, voice: lead.voice, n, file, text: text.trim(), ...judged };
}

const jobs: [string, (typeof VOICES)[number], number][] = [];
for (const v of VARIANTS) for (const lead of VOICES) for (let n = 1; n <= TAKES; n++) jobs.push([v, lead, n]);
const results: Awaited<ReturnType<typeof take>>[] = [];
await Promise.all(
  Array.from({ length: 4 }, async () => {
    for (let j = jobs.shift(); j; j = jobs.shift()) {
      try {
        const r = await take(...j);
        results.push(r);
        console.log(`${r.variant.padEnd(6)} ${r.voice.padEnd(10)} ${r.accent.padEnd(9)} indian ${r.indian} natural ${r.natural}  ${r.note}`);
      } catch (err) {
        console.log("failed", j[0], j[1].voice, (err as Error).message.slice(0, 200));
      }
    }
  }),
);
writeFileSync(join(OUT, "results.json"), JSON.stringify(results, null, 1));
for (const v of VARIANTS) {
  const rs = results.filter((r) => r.variant === v);
  if (!rs.length) continue;
  const avg = (k: "indian" | "natural") => (rs.reduce((a, r) => a + r[k], 0) / rs.length).toFixed(1);
  console.log(`== ${v}: indian ${avg("indian")} natural ${avg("natural")} (${rs.length})`);
}
process.exit(0);
