import { describe, expect, it } from "vitest";
import { config } from "./config.js";
import { Persona, doubtsPrompt,
  materialBlock, judgePrompt } from "./prompts.js";
import { price } from "./usage.js";
import { pcmToWav, rateFromMime } from "./wav.js";

describe("wav", () => {
  it("wraps PCM in a valid 44-byte RIFF header", () => {
    const wav = pcmToWav(Buffer.alloc(480), 24_000);
    expect(wav.subarray(0, 4).toString()).toBe("RIFF");
    expect(wav.subarray(8, 12).toString()).toBe("WAVE");
    expect(wav.readUInt32LE(24)).toBe(24_000);
    expect(wav.readUInt32LE(40)).toBe(480);
    expect(wav.length).toBe(524);
  });
  it("reads the sample rate from the mime type", () => {
    expect(rateFromMime("audio/l16; rate=16000")).toBe(16_000);
    expect(rateFromMime(undefined)).toBe(24_000);
  });
});

describe("cost", () => {
  it("bills thinking as output and audio at the audio rate", () => {
    const text = price(config.textModel, { promptTokenCount: 1_000_000, candidatesTokenCount: 0, thoughtsTokenCount: 1_000_000 });
    expect(text.usd).toBeCloseTo(config.prices.text.inputPer1M + config.prices.text.outputPer1M);

    const tts = price(config.ttsModel, {
      promptTokenCount: 0,
      candidatesTokenCount: 1_000_000,
      candidatesTokensDetails: [{ modality: "AUDIO", tokenCount: 1_000_000 }],
    });
    expect(tts.audio).toBe(1_000_000);
    expect(tts.usd).toBeCloseTo(config.prices.tts.audioOutPer1M);
  });
});

describe("prompts", () => {
  const kiara = Persona.parse({ id: "kiara", name: "Kiara", style: "trap" });
  const iyer = Persona.parse({ id: "iyer", name: "Dr. Iyer", style: "edge", persistence: 0 });

  it("fills persona defaults", () => {
    expect(kiara.strictness).toBe("normal");
    expect(kiara.persistence).toBe(2);
  });

  it("only lets students who exist raise doubts", () => {
    const p = doubtsPrompt({
      topic: "t", level: "BASIC", language: "hi", transcript: "x", students: [kiara, iyer],
      concepts: [{ id: "c", name: "C", gist: "" }], asked: [], maxPerStudent: 3,
    });
    const items = (p.schema.properties.doubts as { items: { properties: { student_id: { enum: string[] } } } }).items;
    expect(items.properties.student_id.enum).toEqual(["kiara", "iyer"]);
    expect(p.prompt).toContain("Devanagari");
  });

  it("checks the planted error for the trap student only", () => {
    const base = { topic: "t", level: "BASIC" as const, language: "en" as const, question: "q", lookingFor: "l", depth: 0, answer: "a", open: [], students: [] };
    expect(judgePrompt({ ...base, student: kiara }).prompt).toContain("planted a deliberate error");
    expect(judgePrompt({ ...base, student: iyer }).prompt).not.toContain("planted a deliberate error");
  });

  it("stops pressing once the student's persistence is used up", () => {
    const base = { topic: "t", level: "BASIC" as const, language: "en" as const, question: "q", lookingFor: "l", answer: "a", open: [], students: [] };
    expect(judgePrompt({ ...base, student: iyer, depth: 0 }).prompt).toContain("always an empty string");
    expect(judgePrompt({ ...base, student: kiara, depth: 1 }).prompt).toContain("sharper follow-up");
  });

  it("opens the interview with one question from the lead panelist, grounded in the CV", () => {
    const p = doubtsPrompt({
      topic: "Backend engineer", level: "MEDIUM", language: "en", transcript: "",
      students: [iyer, kiara], concepts: [{ id: "apis", name: "API design", gist: "g" }],
      asked: [], maxPerStudent: 3, opening: true,
      material: { cv: "Built payments APIs at Example Corp", jd: "", notes: "" },
    });
    expect(p.prompt).toContain("exactly ONE opening question");
    expect(p.prompt).toContain(`lead interviewer "${iyer.id}"`);
    expect(p.prompt).toContain("Built payments APIs at Example Corp");
    expect(p.prompt).not.toContain("job description:\n");
  });

  it("says when no CV or job description was given", () => {
    expect(materialBlock({ cv: "", jd: "", notes: "" })).toContain("no CV or job description");
    expect(materialBlock({ cv: "", jd: "Hiring an SRE", notes: "" })).toContain("Hiring an SRE");
  });
});
