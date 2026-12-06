/**
 * Voice audition: each Gemini Live voice opens an interview in Plico's live style,
 * hears a short answer and asks the next question. Writes one WAV per voice and a
 * page to play them side by side.
 * Usage: npx tsx --env-file-if-exists=.env scripts/voice_audition.ts OUT_DIR [lang]
 */
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { LIVE_TOOLS, cue, panelistInstruction, type LiveSetup } from "../src/live/prompts.js";
import { LiveSession } from "../src/live/vertexLive.js";

const OUT = process.argv[2] ?? "audition";
const LANG = (process.argv[3] ?? "hinglish") as LiveSetup["language"];
mkdirSync(OUT, { recursive: true });

// Optional 4th argument: only these voices, e.g. "f:Callirrhoe,m:Enceladus". Results merge into the page.
const only = (process.argv[4] ?? "").split(",").filter(Boolean);
const FEMALE = only.length
  ? only.filter((v) => v.startsWith("f:")).map((v) => v.slice(2))
  : ["Aoede", "Kore", "Leda", "Zephyr", "Laomedeia", "Achernar", "Sulafat", "Despina"];
const MALE = only.length
  ? only.filter((v) => v.startsWith("m:")).map((v) => v.slice(2))
  : ["Orus", "Charon", "Puck", "Fenrir", "Achird", "Sadachbia", "Alnilam", "Algieba"];

const answer =
  LANG === "ta"
    ? "வணக்கம், நான் ரவி. லக்னோவில் பி.காம் முடித்தேன். கஸ்டமர்களுடன் பேசுவது எனக்கு பிடிக்கும், அதனால் ரீடெயில் வேலை வேண்டும்."
    : "Hi, main Ravi hoon. Lucknow se B.Com kiya hai. Mujhe customers se baat karna achha lagta hai, isliye retail mein aana chahta hoon.";

function setupFor(voice: string, female: boolean): LiveSetup {
  const lead = female
    ? { id: "riya", name: "Riya", background: "HR, store hiring" }
    : { id: "tanmay", name: "Tanmay", background: "the store manager" };
  const other = female
    ? { id: "tanmay", name: "Tanmay", background: "floor supervisor" }
    : { id: "riya", name: "Riya", background: "HR" };
  const base = { style: "hr" as const, strictness: "normal" as const, persistence: 2, tone: "warm" as const };
  return {
    role: "Retail sales associate at a mall clothing store",
    level: "BASIC",
    language: LANG,
    round: "general",
    candidateName: "Ravi",
    material: { cv: "", jd: "", notes: "" },
    panel: [
      { ...base, ...lead, voice },
      { ...base, ...other, voice: female ? "Orus" : "Aoede", style: "real" },
    ],
  };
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

async function audition(voice: string, female: boolean) {
  const setup = setupFor(voice, female);
  const s = new LiveSession({
    voice,
    systemInstruction: panelistInstruction(setup, setup.panel[0], true),
    tools: LIVE_TOOLS,
    label: `audition:${voice}`,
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
              ? { next_question: "Why retail? What pulled you to it?", instruction: "Ask it now." }
              : { status: "open", question: "Please introduce yourself briefly." },
        })),
      );
    });
    let heard = 0;
    s.on("turnComplete", () => {
      // Only turns that said something count (a tool call ends a turn too).
      if (chunks.length === heard) return;
      turns++;
      chunks.push(Buffer.alloc(24000 * 2 * 0.6)); // a beat between turns
      heard = chunks.length;
      text += "\n";
      if (turns === 1) s.sendText(`[The candidate says:] ${answer}`, true);
      else {
        clearTimeout(timer);
        resolve();
      }
    });
    s.on("closed", (why: string) => reject(new Error(why)));
  });
  await s.connect();
  s.sendText(cue("The candidate has joined. Open the interview now, as the lead."), true);
  await done;
  s.close();
  const file = `${female ? "f" : "m"}-${voice}.wav`;
  writeFileSync(join(OUT, file), wav(Buffer.concat(chunks)));
  return { voice, female, file, text: text.trim() };
}

const saved = join(OUT, "voices.json");
const results: { voice: string; female: boolean; file: string; text: string }[] = existsSync(saved)
  ? JSON.parse(readFileSync(saved, "utf8"))
  : [];
const queue = [...FEMALE.map((v) => [v, true] as const), ...MALE.map((v) => [v, false] as const)];
await Promise.all(
  Array.from({ length: 4 }, async () => {
    for (let next = queue.shift(); next; next = queue.shift()) {
      try {
        const r = await audition(next[0], next[1]);
        const at = results.findIndex((x) => x.voice === r.voice);
        if (at >= 0) results.splice(at, 1);
        results.push(r);
        console.log("ok", r.voice);
      } catch (err) {
        console.log("failed", next[0], (err as Error).message.slice(0, 120));
      }
    }
  }),
);

writeFileSync(saved, JSON.stringify(results, null, 1));
const esc = (t: string) => t.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c]!);
const card = (r: (typeof results)[number]) => `
  <section><h3>${r.voice}</h3>
    <div class="row"><button onclick="play('${r.file}','${r.voice}',true)">Play on a call</button><button class="ghost" onclick="play('${r.file}','${r.voice}',false)">Play clean</button><button class="ghost" onclick="stop()">Stop</button></div>
    <p>${esc(r.text).replace(/\n/g, "<br>")}</p></section>`;
const order = (f: boolean) => results.filter((r) => r.female === f).sort((a, b) => a.voice.localeCompare(b.voice));
writeFileSync(
  join(OUT, "index.html"),
  `<!doctype html><meta charset="utf-8"><title>Voice audition</title>
<style>:root{color-scheme:dark}body{font:15px/1.45 system-ui;background:#0b1020;color:#e9e6dc;margin:0 auto;max-width:980px;padding:24px 16px}
button{font:600 13px system-ui;background:#f5a64a;color:#0b1020;border:0;border-radius:999px;padding:7px 12px;cursor:pointer}button.ghost{background:transparent;color:#f5a64a;border:1px solid #f5a64a55}.row{display:flex;gap:8px;flex-wrap:wrap}
h1{font-size:22px}h2{font-size:17px;margin-top:28px;color:#f5a64a}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:12px}
section{background:#141b2e;border:1px solid #26304a;border-radius:12px;padding:12px}h3{margin:0 0 8px;font-size:16px}audio{width:100%}p{color:#aab0c0;font-size:13px;margin:8px 0 0}</style>
<h1>Plico interviewer voices (${LANG === "ta" ? "Tamil" : "Hinglish"}, brisk style)</h1>
<p>Each plays: the opening, a reaction to a short answer, and the next question. Same model and instructions as the live call. "On a call" adds what the app adds: a laptop-mic sound, a small room, faint background noise.</p>
<script src="/live_audio.js"></script>
<script>
let ctx, current; const rooms = {};
function stop() { if (current) { try { current.stop(); } catch (e) {} current = null; } }
async function play(file, who, call) {
  ctx = ctx || new AudioContext(); await ctx.resume(); stop();
  const buf = await fetch(file).then((r) => r.arrayBuffer()).then((b) => ctx.decodeAudioData(b));
  const src = ctx.createBufferSource(); src.buffer = buf;
  if (call) {
    const room = rooms[who] || (rooms[who] = plicoCallSound.callRoom(ctx, who));
    src.connect(room.input); room.open(true); src.onended = () => room.open(false);
  } else src.connect(ctx.destination);
  src.start(); current = src;
}
</script>
<h2>Female</h2><div class="grid">${order(true).map(card).join("")}</div>
<h2>Male</h2><div class="grid">${order(false).map(card).join("")}</div>`,
);
console.log(`wrote ${results.length} voices to ${OUT}`);
process.exit(0);
