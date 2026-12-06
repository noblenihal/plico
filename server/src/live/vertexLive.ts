/**
 * One Gemini Live session on Vertex AI: native audio in and out.
 *
 * Wraps the BidiGenerateContent WebSocket. Audio goes in as 16 kHz PCM and
 * comes back as 24 kHz PCM. The session keeps its latest resumption handle and
 * reconnects with it when Vertex says goAway or the socket drops, so callers see
 * one continuous session.
 */
import { EventEmitter } from "node:events";
import WebSocket from "ws";
import { config } from "../config.js";
import { accessToken } from "../vertex.js";

export interface LiveUsage {
  promptTokenCount?: number;
  candidatesTokenCount?: number;
  responseTokenCount?: number;
  thoughtsTokenCount?: number;
  promptTokensDetails?: { modality?: string; tokenCount?: number }[];
  candidatesTokensDetails?: { modality?: string; tokenCount?: number }[];
  responseTokensDetails?: { modality?: string; tokenCount?: number }[];
}

export interface FunctionCall {
  id: string;
  name: string;
  args: Record<string, unknown>;
}

export interface LiveOptions {
  /** Prebuilt voice, e.g. "Kore". Fixed for the session's lifetime. */
  voice: string;
  systemInstruction: string;
  tools: Record<string, unknown>[];
  /** Resume an earlier session's context. */
  handle?: string | null;
  /** BCP-47 speech language, e.g. "en-IN". Left out, the model picks. */
  languageCode?: string;
  label: string;
}

/** Prices one usage report. Live re-bills the whole context each turn. */
export function priceLive(u: LiveUsage) {
  const by = (list: { modality?: string; tokenCount?: number }[] | undefined, m: string) =>
    (list ?? []).filter((d) => d.modality === m).reduce((n, d) => n + (d.tokenCount ?? 0), 0);
  const out = u.candidatesTokensDetails ?? u.responseTokensDetails;
  const audioIn = by(u.promptTokensDetails, "AUDIO");
  const textIn = Math.max(0, (u.promptTokenCount ?? 0) - audioIn);
  const audioOut = by(out, "AUDIO");
  const textOut = Math.max(0, (u.candidatesTokenCount ?? u.responseTokenCount ?? 0) - audioOut);
  const thinking = u.thoughtsTokenCount ?? 0;
  const p = config.live.prices;
  const usd =
    (textIn * p.textInPer1M +
      audioIn * p.audioInPer1M +
      (textOut + thinking) * p.textOutPer1M +
      audioOut * p.audioOutPer1M) /
    1_000_000;
  return { textIn, audioIn, textOut, audioOut, thinking, usd };
}

/**
 * Events: setup, audio(Buffer), output(text), input(text), interrupted, turnComplete,
 * toolCall(FunctionCall[]), usage(LiveUsage), handle(string), reconnecting, resumed,
 * closed(reason), error(Error).
 */
export class LiveSession extends EventEmitter {
  private ws: WebSocket | null = null;
  private handle: string | null;
  private closedByUs = false;
  private ready = false;
  private pending: string[] = [];
  private reconnects = 0;

  constructor(private opts: LiveOptions) {
    super();
    this.handle = opts.handle ?? null;
  }

  get resumeHandle() {
    return this.handle;
  }

  get isReady() {
    return this.ready;
  }

  /** Opens the session; resolves once Vertex has accepted the setup. */
  async connect(): Promise<void> {
    const token = await accessToken();
    const host =
      config.live.location === "global" ? "aiplatform.googleapis.com" : `${config.live.location}-aiplatform.googleapis.com`;
    const ws = new WebSocket(`wss://${host}/ws/google.cloud.aiplatform.v1.LlmBidiService/BidiGenerateContent`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    this.ws = ws;
    this.ready = false;

    await new Promise<void>((resolve, reject) => {
      const fail = (err: Error) => {
        cleanup();
        reject(err);
      };
      const onOpen = () => ws.send(JSON.stringify({ setup: this.setup() }));
      const onFirst = (raw: WebSocket.RawData) => {
        const m = parse(raw);
        if (m?.setupComplete) {
          cleanup();
          this.ready = true;
          for (const msg of this.pending.splice(0)) ws.send(msg);
          resolve();
        }
      };
      const onClose = (code: number, reason: Buffer) => fail(new Error(`closed ${code}: ${String(reason).slice(0, 300)}`));
      const timer = setTimeout(() => fail(new Error("setup timed out")), 15_000);
      const cleanup = () => {
        clearTimeout(timer);
        ws.off("open", onOpen);
        ws.off("message", onFirst);
        ws.off("close", onClose);
        ws.off("error", fail);
      };
      ws.on("open", onOpen);
      ws.on("message", onFirst);
      ws.on("close", onClose);
      ws.on("error", fail);
    });

    ws.on("message", (raw) => this.onMessage(raw));
    ws.on("close", (code, reason) => this.onClose(code, String(reason)));
    ws.on("error", (err) => this.emit("error", err));
  }

  private setup() {
    return {
      model: `projects/${config.project}/locations/${config.live.location}/publishers/google/models/${config.live.model}`,
      generationConfig: {
        responseModalities: ["AUDIO"],
        speechConfig: {
          voiceConfig: { prebuiltVoiceConfig: { voiceName: this.opts.voice } },
          ...(this.opts.languageCode ? { languageCode: this.opts.languageCode } : {}),
        },
      },
      systemInstruction: { parts: [{ text: this.opts.systemInstruction }] },
      tools: this.opts.tools,
      inputAudioTranscription: {},
      outputAudioTranscription: {},
      // Lets the model stay quiet when what it hears isn't meant for it (room chatter).
      proactivity: { proactiveAudio: true },
      realtimeInputConfig: {
        automaticActivityDetection: {
          startOfSpeechSensitivity: "START_SENSITIVITY_LOW",
          endOfSpeechSensitivity: "END_SENSITIVITY_LOW",
          prefixPaddingMs: 200,
          silenceDurationMs: config.live.silenceMs,
        },
      },
      contextWindowCompression: {
        triggerTokens: config.live.compressionTokens,
        slidingWindow: { targetTokens: Math.round(config.live.compressionTokens / 2) },
      },
      sessionResumption: this.handle ? { handle: this.handle } : {},
    };
  }

  private send(msg: unknown) {
    const s = JSON.stringify(msg);
    if (this.ready && this.ws?.readyState === WebSocket.OPEN) this.ws.send(s);
    else if (this.pending.length < 200) this.pending.push(s); // ~8 s of audio while reconnecting
  }

  /** 16 kHz mono 16-bit PCM from the candidate's mic. */
  sendAudio(pcm: Buffer) {
    this.send({ realtimeInput: { audio: { mimeType: "audio/pcm;rate=16000", data: pcm.toString("base64") } } });
  }

  /**
   * Text into the conversation. turnComplete:false adds context without a reply;
   * true asks the model to respond now.
   */
  sendText(text: string, turnComplete: boolean) {
    this.emit("sent", { kind: "text", text, turnComplete });
    this.send({ clientContent: { turns: [{ role: "user", parts: [{ text }] }], turnComplete } });
  }

  sendImage(mimeType: string, data: string, caption: string, turnComplete = true) {
    this.emit("sent", { kind: "image", text: caption, turnComplete, bytes: Math.round((data.length * 3) / 4) });
    this.send({
      clientContent: { turns: [{ role: "user", parts: [{ inlineData: { mimeType, data } }, { text: caption }] }], turnComplete },
    });
  }

  sendToolResponse(responses: { id: string; name: string; response: Record<string, unknown> }[]) {
    this.emit("sent", { kind: "tool_response", responses });
    this.send({ toolResponse: { functionResponses: responses } });
  }

  private onMessage(raw: WebSocket.RawData) {
    const m = parse(raw);
    if (!m) return;
    if (m.sessionResumptionUpdate?.newHandle && m.sessionResumptionUpdate.resumable !== false) {
      this.handle = m.sessionResumptionUpdate.newHandle;
      this.emit("handle", this.handle);
    }
    if (m.goAway) void this.reconnect("goAway");
    if (m.toolCall?.functionCalls?.length) {
      this.emit(
        "toolCall",
        m.toolCall.functionCalls.map((f: FunctionCall) => ({ id: f.id, name: f.name, args: f.args ?? {} })),
      );
    }
    if (m.usageMetadata) this.emit("usage", m.usageMetadata as LiveUsage);
    const sc = m.serverContent;
    if (!sc) return;
    if (sc.interrupted) this.emit("interrupted");
    for (const p of sc.modelTurn?.parts ?? []) {
      if (p.inlineData?.data) this.emit("audio", Buffer.from(p.inlineData.data, "base64"));
    }
    if (sc.inputTranscription?.text) this.emit("input", sc.inputTranscription.text);
    if (sc.outputTranscription?.text) this.emit("output", sc.outputTranscription.text);
    if (sc.turnComplete) this.emit("turnComplete");
  }

  private onClose(code: number, reason: string) {
    this.ready = false;
    if (this.closedByUs) return;
    // 1000 after goAway is handled by reconnect(); anything else unexpected: try to resume.
    void this.reconnect(`closed ${code}: ${reason.slice(0, 200)}`);
  }

  private reconnecting = false;

  private async reconnect(why: string) {
    if (this.closedByUs || this.reconnecting) return;
    this.reconnecting = true;
    this.ready = false;
    const old = this.ws;
    old?.removeAllListeners();
    try {
      old?.close();
    } catch {}
    this.emit("reconnecting", why);
    for (let attempt = 0; attempt < 4 && !this.closedByUs; attempt++) {
      try {
        await new Promise((r) => setTimeout(r, attempt === 0 ? 0 : 500 * 2 ** attempt));
        await this.connect();
        this.reconnects++;
        this.reconnecting = false;
        this.emit("resumed", this.reconnects);
        return;
      } catch (err) {
        console.warn(`[live ${this.opts.label}] reconnect ${attempt + 1} failed:`, (err as Error).message);
      }
    }
    this.reconnecting = false;
    this.emit("closed", `could not reconnect after ${why}`);
  }

  close() {
    this.closedByUs = true;
    this.ready = false;
    try {
      this.ws?.close(1000);
    } catch {}
    this.ws = null;
    this.removeAllListeners();
  }
}

function parse(raw: WebSocket.RawData): any {
  try {
    return JSON.parse(raw.toString());
  } catch {
    return null;
  }
}
