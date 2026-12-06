/**
 * Gemini on Vertex AI over plain fetch.
 *
 * Locally, tokens come from a named gcloud configuration so the developer's
 * default gcloud account is never touched. On Cloud Run, GoogleAuth picks up
 * the service account from the metadata server.
 */
import { execFile } from "node:child_process";
import { GoogleAuth } from "google-auth-library";
import { config } from "./config.js";
import { recordUsage, type UsageMetadata } from "./usage.js";
import { pcmToWav, rateFromMime } from "./wav.js";

/** Which route and class session a call belongs to, for cost tracking. */
export interface CallTag {
  route: string;
  session?: string;
  /** Accumulates the real cost of the calls made for one request. */
  meter?: { usd: number };
}

export type FailureKind =
  | "blocked"
  | "rate_limited"
  | "timeout"
  | "config"
  | "unavailable"
  | "unknown";

export class GeminiError extends Error {
  constructor(
    public kind: FailureKind,
    public userMessage: string,
    public detail?: string,
  ) {
    super(`${kind}: ${userMessage}${detail ? ` (${detail})` : ""}`);
  }
  get retryable(): boolean {
    return this.kind === "rate_limited" || this.kind === "timeout" || this.kind === "unavailable";
  }
  get status(): number {
    switch (this.kind) {
      case "blocked":
        return 422;
      case "rate_limited":
        return 429;
      case "timeout":
        return 504;
      case "config":
        return 500;
      default:
        return 502;
    }
  }
}

/* ---------------------------------------------------------------- auth -- */

let cached: { token: string; expires: number } | null = null;
const googleAuth = new GoogleAuth({
  scopes: ["https://www.googleapis.com/auth/cloud-platform"],
});

function gcloudToken(configuration: string): Promise<string> {
  return new Promise((resolve, reject) => {
    execFile(
      "gcloud",
      ["auth", "print-access-token"],
      { env: { ...process.env, CLOUDSDK_ACTIVE_CONFIG_NAME: configuration } },
      (err, stdout) => (err ? reject(err) : resolve(stdout.trim())),
    );
  });
}

export async function accessToken(): Promise<string> {
  try {
    // On Cloud Run, GoogleAuth caches the token and refreshes it before it expires. Caching it again
    // here for a fixed 45 minutes served expired tokens, and every live call failed until a restart.
    if (!config.gcloudConfig) {
      const token = (await googleAuth.getAccessToken()) ?? "";
      if (!token) throw new Error("empty token");
      return token;
    }
    if (cached && cached.expires > Date.now() + 60_000) return cached.token;
    const token = await gcloudToken(config.gcloudConfig);
    if (!token) throw new Error("empty token");
    cached = { token, expires: Date.now() + 45 * 60_000 };
    return token;
  } catch (err) {
    throw new GeminiError("config", "The server can't sign in to Google right now.", String(err));
  }
}

/* ---------------------------------------------------------------- call -- */

interface Part {
  text?: string;
  inlineData?: { mimeType: string; data: string };
}

async function generate(
  model: string,
  body: unknown,
  timeoutMs: number,
  tag: CallTag,
): Promise<Part[]> {
  const url =
    `https://aiplatform.googleapis.com/v1/projects/${config.project}` +
    `/locations/${config.location}/publishers/google/models/${model}:generateContent`;
  const token = await accessToken();

  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  let res: Response;
  try {
    res = await fetch(url, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: ctrl.signal,
    });
  } catch (err) {
    if (ctrl.signal.aborted) {
      throw new GeminiError("timeout", "That took too long. Try again.");
    }
    throw new GeminiError("unavailable", "Couldn't reach Gemini. Try again in a moment.", String(err));
  } finally {
    clearTimeout(timer);
  }

  if (!res.ok) {
    const detail = (await res.text().catch(() => "")).slice(0, 400);
    if (res.status === 401 || res.status === 403) cached = null;
    if (res.status === 429) {
      throw new GeminiError("rate_limited", "Too many requests just now. Wait a few seconds and retry.", detail);
    }
    if (res.status >= 500) {
      throw new GeminiError("unavailable", "Gemini is having trouble. Try again in a moment.", detail);
    }
    throw new GeminiError("unknown", "Gemini rejected that request.", `${res.status}: ${detail}`);
  }

  const json = (await res.json()) as {
    promptFeedback?: { blockReason?: string };
    candidates?: { finishReason?: string; content?: { parts?: Part[] } }[];
    usageMetadata?: UsageMetadata;
  };
  // Billed whether or not the answer is usable, so record it first.
  if (json.usageMetadata) {
    const rec = recordUsage(tag.route, tag.session ?? "", model, json.usageMetadata);
    if (tag.meter) tag.meter.usd += rec.usd;
  }

  if (json.promptFeedback?.blockReason) {
    throw new GeminiError("blocked", "That was blocked by safety filters.", json.promptFeedback.blockReason);
  }
  const candidate = json.candidates?.[0];
  const finish = candidate?.finishReason;
  if (finish === "SAFETY" || finish === "PROHIBITED_CONTENT" || finish === "BLOCKLIST") {
    throw new GeminiError("blocked", "That was blocked by safety filters.", finish);
  }
  const parts = candidate?.content?.parts;
  if (!Array.isArray(parts) || parts.length === 0) {
    throw new GeminiError("blocked", "Gemini returned nothing for this one.", `finishReason: ${finish ?? "none"}`);
  }
  return parts;
}

/** Schema-constrained JSON: the API enforces the shape, so parsing can't fail on prose. */
export async function generateJSON<T>(
  opts: {
    system: string;
    prompt: string;
    schema: Record<string, unknown>;
    temperature?: number;
    /** Defaults to TEXT_MODEL. Thinking is only set for TEXT_MODEL. */
    model?: string;
    /** Audio or images sent along with the prompt, base64 encoded. */
    media?: { mimeType: string; data: string }[];
    /** Files Gemini reads straight from Cloud Storage (gs://…), e.g. an interview recording. */
    files?: { mimeType: string; fileUri: string }[];
    /** Output budget; long structured reports need more than the default. */
    maxOutputTokens?: number;
  },
  tag: CallTag,
): Promise<T> {
  const model = opts.model ?? config.textModel;
  const thinking = model === config.textModel && config.thinkingLevel !== "default";
  const parts = await generate(
    model,
    {
      systemInstruction: { parts: [{ text: opts.system }] },
      contents: [
        {
          role: "user",
          parts: [
            ...(opts.files ?? []).map((f) => ({ fileData: f })),
            ...(opts.media ?? []).map((m) => ({ inlineData: m })),
            { text: opts.prompt },
          ],
        },
      ],
      generationConfig: {
        responseMimeType: "application/json",
        responseSchema: opts.schema,
        temperature: opts.temperature ?? 0.8,
        ...(opts.maxOutputTokens ? { maxOutputTokens: opts.maxOutputTokens } : {}),
        ...(thinking ? { thinkingConfig: { thinkingLevel: config.thinkingLevel } } : {}),
      },
    },
    opts.files?.length ? 180_000 : 60_000,
    tag,
  );
  const text = parts.map((p) => p.text ?? "").join("");
  try {
    return JSON.parse(text) as T;
  } catch {
    throw new GeminiError("unknown", "Gemini returned something unreadable.", text.slice(0, 200));
  }
}

/**
 * One spoken line as a playable WAV.
 *
 * Only the line itself is sent. Gemini TTS has no separate style field and
 * rejects a system instruction, and any delivery note written into the prompt
 * ("Say this cheerfully…") sometimes gets read aloud. A student's character
 * comes through their voice and the way their lines are written.
 */
export async function generateSpeech(
  opts: { text: string; voice: string },
  tag: CallTag,
): Promise<Buffer> {
  const prompt = opts.text;
  const parts = await generate(
    config.ttsModel,
    {
      contents: [{ role: "user", parts: [{ text: prompt }] }],
      generationConfig: {
        responseModalities: ["AUDIO"],
        speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: opts.voice } } },
      },
    },
    60_000,
    tag,
  );
  const audio = parts.find((p) => p.inlineData?.data)?.inlineData;
  if (!audio) throw new GeminiError("unknown", "No audio came back.");
  const bytes = Buffer.from(audio.data, "base64");
  return /wav/i.test(audio.mimeType) ? bytes : pcmToWav(bytes, rateFromMime(audio.mimeType));
}
