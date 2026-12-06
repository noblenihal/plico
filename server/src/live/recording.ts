/**
 * Records a live interview: the candidate's mic and the panel's voices, mixed into
 * one 16 kHz mono WAV per connection, stored privately in Cloud Storage.
 *
 * Panel audio arrives faster than it plays, so each panel turn is laid down from
 * its first chunk onward, back to back, and cut where the candidate interrupted.
 * A dropped connection saves what it has as one part; resuming starts the next.
 */
import { createHmac } from "node:crypto";
import { config } from "../config.js";
import { accessToken } from "../vertex.js";

const RATE = 16_000;
const MAX_SECONDS = 50 * 60;

export class CallRecorder {
  private start = Date.now();
  private mic: { at: number; pcm: Buffer }[] = [];
  private panel: { turn: number; at: number; pcm: Buffer }[] = [];
  private cuts = new Map<number, number>(); // panel turn -> ms when the candidate cut in
  private bytes = 0;

  /** 16 kHz PCM from the candidate. */
  candidate(pcm: Buffer) {
    if (this.full(pcm.length)) return;
    this.mic.push({ at: Date.now() - this.start, pcm });
  }

  /** 24 kHz PCM from the panel, for one turn. */
  panelAudio(turn: number, pcm: Buffer) {
    if (this.full(pcm.length)) return;
    this.panel.push({ turn, at: Date.now() - this.start, pcm });
  }

  interrupted(turn: number) {
    this.cuts.set(turn, Date.now() - this.start);
  }

  get empty() {
    return this.mic.length === 0 && this.panel.length === 0;
  }

  private full(n: number) {
    this.bytes += n;
    return this.bytes > MAX_SECONDS * 24_000 * 2 * 2;
  }

  /** The mix as a WAV file. */
  wav(): Buffer {
    const seconds = Math.min(MAX_SECONDS, (Date.now() - this.start) / 1000 + 30);
    const mix = new Float32Array(Math.ceil(seconds * RATE));
    const at = (ms: number) => Math.floor((ms / 1000) * RATE);

    // The candidate: contiguous 40 ms frames, placed when they arrived.
    let cursor = 0;
    for (const f of this.mic) {
      const pos = Math.max(cursor, at(f.at) - f.pcm.length / 2);
      for (let i = 0; i < f.pcm.length / 2 && pos + i < mix.length; i++) mix[pos + i] += f.pcm.readInt16LE(i * 2) / 32768;
      cursor = pos + f.pcm.length / 2;
    }

    // The panel: each turn plays from its first chunk, chunk after chunk, until it ends or is cut.
    let turnStart = -1;
    let turnCursor = 0;
    let currentTurn = -1;
    for (const c of this.panel) {
      if (c.turn !== currentTurn) {
        currentTurn = c.turn;
        turnStart = Math.max(at(c.at), turnCursor);
        turnCursor = turnStart;
      }
      const cut = this.cuts.has(c.turn) ? at(this.cuts.get(c.turn)!) : Infinity;
      const n = Math.floor(c.pcm.length / 2);
      // Resample 24 kHz -> 16 kHz by linear interpolation.
      const outLen = Math.floor((n * RATE) / 24_000);
      for (let k = 0; k < outLen; k++) {
        const j = turnCursor + k;
        if (j >= mix.length || j >= cut) break;
        const s = (k * 24_000) / RATE;
        const i0 = Math.floor(s);
        const i1 = Math.min(n - 1, i0 + 1);
        const v = (c.pcm.readInt16LE(i0 * 2) * (1 - (s - i0)) + c.pcm.readInt16LE(i1 * 2) * (s - i0)) / 32768;
        mix[j] += v;
      }
      turnCursor += outLen;
    }

    // Trim the silent tail and write 16-bit PCM.
    let end = mix.length;
    while (end > 0 && Math.abs(mix[end - 1]) < 1e-4) end--;
    const pcm = Buffer.alloc(end * 2);
    for (let i = 0; i < end; i++) pcm.writeInt16LE(Math.max(-32768, Math.min(32767, Math.round(mix[i] * 32767))), i * 2);
    const h = Buffer.alloc(44);
    h.write("RIFF", 0);
    h.writeUInt32LE(36 + pcm.length, 4);
    h.write("WAVEfmt ", 8);
    h.writeUInt32LE(16, 16);
    h.writeUInt16LE(1, 20);
    h.writeUInt16LE(1, 22);
    h.writeUInt32LE(RATE, 24);
    h.writeUInt32LE(RATE * 2, 28);
    h.writeUInt16LE(2, 32);
    h.writeUInt16LE(16, 34);
    h.write("data", 36);
    h.writeUInt32LE(pcm.length, 40);
    return Buffer.concat([h, pcm]);
  }
}

/* ---------------------------------------------------------------- storage -- */

const objectName = (interviewId: string, part: number) => `interviews/${interviewId}/part-${String(part).padStart(2, "0")}.wav`;

/** Saves one part of an interview's recording. Returns the object name, or null when storage isn't set up. */
export async function saveRecording(interviewId: string, part: number, wav: Buffer): Promise<string | null> {
  if (!config.recordingsBucket) return null;
  const name = objectName(interviewId, part);
  const url =
    `https://storage.googleapis.com/upload/storage/v1/b/${encodeURIComponent(config.recordingsBucket)}/o` +
    `?uploadType=media&name=${encodeURIComponent(name)}`;
  const res = await fetch(url, {
    method: "POST",
    headers: { Authorization: `Bearer ${await accessToken()}`, "Content-Type": "audio/wav" },
    body: new Uint8Array(wav),
  });
  if (!res.ok) throw new Error(`recording upload ${res.status}: ${(await res.text()).slice(0, 200)}`);
  return name;
}

/** Streams a stored part back (owner checks happen in the route). */
export async function fetchRecording(objectPath: string): Promise<Response> {
  const url =
    `https://storage.googleapis.com/storage/v1/b/${encodeURIComponent(config.recordingsBucket)}/o/` +
    `${encodeURIComponent(objectPath)}?alt=media`;
  return fetch(url, { headers: { Authorization: `Bearer ${await accessToken()}` } });
}

/* --------------------------------------------------------- playback links -- */

const sign = (payload: string) => createHmac("sha256", config.accounts.sessionSecret || "dev").update(payload).digest("base64url");

/** A link that plays one recording for an hour, without putting a session token in the URL. */
export function playbackLink(interviewId: string, part: number) {
  const exp = Math.floor(Date.now() / 1000) + 3600;
  return `/api/recording/${interviewId}/${part}?exp=${exp}&k=${sign(`${interviewId}.${part}.${exp}`)}`;
}

export function playbackOk(interviewId: string, part: number, exp: string, k: string) {
  if (!exp || !k || Number(exp) < Date.now() / 1000) return false;
  const want = sign(`${interviewId}.${part}.${exp}`);
  return want.length === k.length && want === k;
}

export const recordingObject = objectName;
