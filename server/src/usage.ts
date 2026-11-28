/**
 * Real-money cost tracking.
 *
 * Every Vertex call reports its token usage. We price it with the rates in
 * config (USD per 1M tokens), log it, keep running totals per class session,
 * and append each call to a JSONL file so the numbers survive a restart.
 * GET /api/usage reads it back.
 */
import { appendFile } from "node:fs/promises";
import { config } from "./config.js";

export interface UsageMetadata {
  promptTokenCount?: number;
  candidatesTokenCount?: number;
  thoughtsTokenCount?: number;
  candidatesTokensDetails?: { modality?: string; tokenCount?: number }[];
}

export interface UsageRecord {
  at: string;
  route: string;
  session: string;
  model: string;
  inputTokens: number;
  outputTokens: number;
  thinkingTokens: number;
  audioTokens: number;
  usd: number;
}

interface Totals {
  calls: number;
  inputTokens: number;
  outputTokens: number;
  thinkingTokens: number;
  audioTokens: number;
  usd: number;
}

const empty = (): Totals => ({
  calls: 0,
  inputTokens: 0,
  outputTokens: 0,
  thinkingTokens: 0,
  audioTokens: 0,
  usd: 0,
});

const totals = empty();
const byRoute = new Map<string, Totals>();
const bySession = new Map<string, Totals & { first: string; last: string }>();
const SESSION_MAX = 200;

function add(t: Totals, r: UsageRecord) {
  t.calls += 1;
  t.inputTokens += r.inputTokens;
  t.outputTokens += r.outputTokens;
  t.thinkingTokens += r.thinkingTokens;
  t.audioTokens += r.audioTokens;
  t.usd += r.usd;
}

/** Prices one call. Thinking tokens bill as output; audio output has its own rate. */
export function price(model: string, u: UsageMetadata) {
  const input = u.promptTokenCount ?? 0;
  const thinking = u.thoughtsTokenCount ?? 0;
  const candidates = u.candidatesTokenCount ?? 0;
  const audio =
    u.candidatesTokensDetails
      ?.filter((d) => d.modality === "AUDIO")
      .reduce((n, d) => n + (d.tokenCount ?? 0), 0) ?? 0;
  const textOut = Math.max(0, candidates - audio);

  const p =
    model === config.ttsModel
      ? config.prices.tts
      : model === config.chatModel
        ? config.prices.chat
        : config.prices.text;
  const usd =
    (input * p.inputPer1M + (textOut + thinking) * p.outputPer1M + audio * p.audioOutPer1M) /
    1_000_000;
  return { input, output: textOut, thinking, audio, usd };
}

export function recordUsage(route: string, session: string, model: string, u: UsageMetadata) {
  const p = price(model, u);
  const rec: UsageRecord = {
    at: new Date().toISOString(),
    route,
    session: session || "-",
    model,
    inputTokens: p.input,
    outputTokens: p.output,
    thinkingTokens: p.thinking,
    audioTokens: p.audio,
    usd: p.usd,
  };

  add(totals, rec);
  if (!byRoute.has(route)) byRoute.set(route, empty());
  add(byRoute.get(route)!, rec);
  if (rec.session !== "-") {
    if (!bySession.has(rec.session)) {
      bySession.set(rec.session, { ...empty(), first: rec.at, last: rec.at });
      if (bySession.size > SESSION_MAX) bySession.delete(bySession.keys().next().value!);
    }
    const s = bySession.get(rec.session)!;
    add(s, rec);
    s.last = rec.at;
  }

  console.log(
    `[usage] ${route} ${model} in=${rec.inputTokens} out=${rec.outputTokens} ` +
      `think=${rec.thinkingTokens} audio=${rec.audioTokens} $${rec.usd.toFixed(5)} ` +
      `(₹${(rec.usd * config.prices.usdToInr).toFixed(3)}) session=${rec.session}`,
  );
  if (config.usageLog) {
    appendFile(config.usageLog, JSON.stringify(rec) + "\n").catch(() => {});
  }
  return rec;
}

const withInr = (t: Totals) => ({ ...t, inr: t.usd * config.prices.usdToInr });

export function usageReport(session?: string) {
  if (session) {
    const s = bySession.get(session);
    return s ? withInr(s) : null;
  }
  return {
    since: startedAt,
    prices: config.prices,
    total: withInr(totals),
    byRoute: Object.fromEntries([...byRoute].map(([k, v]) => [k, withInr(v)])),
    sessions: [...bySession]
      .reverse()
      .slice(0, 20)
      .map(([id, s]) => ({ id, ...withInr(s) })),
  };
}

const startedAt = new Date().toISOString();
