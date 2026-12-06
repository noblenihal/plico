import { EventEmitter } from "node:events";
import { beforeEach, describe, expect, it, vi } from "vitest";

/* A fake Gemini Live session: records what Plico sends, lets the test play the model. */
const sessions: FakeSession[] = [];
class FakeSession extends EventEmitter {
  sent: { kind: string; text?: string; turnComplete?: boolean; responses?: any[] }[] = [];
  audio = 0;
  closed = false;
  constructor(public opts: { voice: string; label: string; handle?: string | null }) {
    super();
    sessions.push(this);
  }
  get resumeHandle() {
    return null;
  }
  async connect() {}
  sendAudio() {
    this.audio++;
  }
  sendText(text: string, turnComplete: boolean) {
    this.sent.push({ kind: "text", text, turnComplete });
  }
  sendImage() {}
  sendToolResponse(responses: any[]) {
    this.sent.push({ kind: "tool", responses });
  }
  close() {
    this.closed = true;
  }
  /** The model says something: one audio chunk, its words, then the end of the turn. */
  speak(text: string) {
    this.emit("audio", Buffer.alloc(10));
    this.emit("output", text);
    this.emit("turnComplete");
  }
  /** The model calls a tool and gets Plico's answer. */
  async call(name: string, args: Record<string, unknown> = {}) {
    const before = this.sent.filter((s) => s.kind === "tool").length;
    this.emit("toolCall", [{ id: `${name}-${this.sent.length}`, name, args }]);
    await vi.waitFor(() => expect(this.sent.filter((s) => s.kind === "tool").length).toBe(before + 1));
    return this.lastTool()!.response;
  }
  lastTool() {
    return [...this.sent].reverse().find((s) => s.kind === "tool")?.responses?.[0];
  }
}

vi.mock("./vertexLive.js", () => ({
  LiveSession: FakeSession,
  priceLive: () => ({ textIn: 0, audioIn: 0, textOut: 0, audioOut: 0, thinking: 0, usd: 0.001 }),
}));
vi.mock("../db.js", () => ({
  saveInterview: vi.fn(async () => {}),
  loadInterview: vi.fn(async () => null),
  recordLiveUsage: vi.fn(async () => {}),
  charge: vi.fn(async () => ({ charged: 0, balance: 100 })),
  getUser: vi.fn(async () => ({ balanceMilli: 1000 })),
}));
vi.mock("../vertex.js", () => ({
  accessToken: async () => "t",
  generateJSON: vi.fn(async () => ({
    questions: [
      { panelist_id: "riya", question: "Why retail?", skill: "motivation", looking_for: "", hint: "Think of one thing you enjoy.", board_kind: "none", board: "" },
      { panelist_id: "tanmay", question: "How do you handle a refund without a receipt?", skill: "refunds", looking_for: "", hint: "Start with the policy.", board_kind: "none", board: "" },
    ],
  })),
}));

const { Interview } = await import("./interview.js");
const { detectLanguage, offListLanguage, cleanSpoken } = await import("./prompts.js");
const { overlap } = await import("./interview.js");

const setup = {
  role: "Retail sales associate",
  level: "BASIC" as const,
  language: "hinglish" as const,
  round: "general" as const,
  candidateName: "Ravi",
  material: { cv: "", jd: "", notes: "" },
  panel: [
    { id: "riya", name: "Riya", background: "store manager", style: "hr" as const, voice: "Aoede", strictness: "normal" as const, persistence: 2, tone: "warm" as const },
    { id: "tanmay", name: "Tanmay", background: "supervisor", style: "real" as const, voice: "Orus", strictness: "normal" as const, persistence: 2, tone: "blunt" as const },
  ],
};

function link() {
  const events: any[] = [];
  return { events, json: (m: any) => events.push(m), audio: () => {} };
}

/** The candidate says something (the app's voice detector, on then off). */
function answer(iv: { onClientMessage(m: Record<string, unknown>): void }) {
  iv.onClientMessage({ type: "voice", on: true });
  iv.onClientMessage({ type: "voice", on: false });
}

async function started() {
  const l = link();
  const iv = await Interview.start("u1", setup, l);
  const lead = sessions.at(-1)!;
  await vi.waitFor(() => expect(l.events.some((e) => e.type === "question" && e.question?.id === "q0")).toBe(true));
  return { iv, l, lead };
}

beforeEach(() => {
  sessions.length = 0;
  vi.useRealTimers();
});

describe("live interview state", () => {
  it("keeps a single customer through the Tamil, Hindi and English support exchanges", async () => {
    const iv = await Interview.start("u1", {
      ...setup, assignmentId: "sample-charge-sample-lucknow-multilingual",
      customerComplaint: "ஒரே ஆர்டருக்கு இரண்டு முறை பணம் எடுத்திருக்கீங்க!", language: "ta",
      panel: [{ ...setup.panel[0], id: "customer", name: "Customer" }],
    }, link());
    const customer = sessions.at(-1)!;
    try {
      customer.speak("ஒரே ஆர்டருக்கு இரண்டு முறை பணம் எடுத்திருக்கீங்க!");
      answer(iv);
      iv.onClientMessage({ type: "skip" });
      customer.speak("Dono payment successful hain.");
      answer(iv);
      customer.speak("Okay, I will wait for the refund.");
      answer(iv);
      expect((await customer.call("close_support_call", { note: "Refund follow-up agreed" })).done).toBe(true);
      expect(sessions).toHaveLength(1);
    } finally {
      await iv.end();
    }
  });

  it("disconnects after a spoken warning followed by continued silence", async () => {
    const iv = await Interview.start("u1", { ...setup, customerComplaint: "My order is missing." }, link());
    const caller = sessions.at(-1)!;
    vi.useFakeTimers();
    try {
      caller.speak("Where is my order?");
      await vi.advanceTimersByTimeAsync(45000);
      expect(caller.closed).toBe(false);
      caller.speak("I will complain and disconnect if nobody responds.");
      await vi.advanceTimersByTimeAsync(45000);
      expect(caller.closed).toBe(true);
    } finally {
      vi.useRealTimers();
      await iv.end();
    }
  });

  it("records a manually ended support exchange without assuming resolution", async () => {
    const iv = await Interview.start("u1", { ...setup, customerComplaint: "My groceries never arrived." }, link());
    const customer = sessions.at(-1)!;
    customer.speak("It says delivered. Where is the order?");
    customer.emit("input", "Let me check your delivery status.");
    await iv.end();
    expect(iv.report().questions[0].status).toBe("partly");
    expect(iv.result().ready).toBe(false);
  });

  it("keeps a missing-delivery rehearsal on one incident through silence and resolution", async () => {
    const iv = await Interview.start("u1", { ...setup,
      customerComplaint: "My app says delivered but my groceries never arrived.",
      panel: [{ ...setup.panel[0], id: "customer", name: "Customer" }],
    }, link());
    const caller = sessions.at(-1)!;
    vi.useFakeTimers();
    try {
      caller.speak("Where is my order?");
      await vi.advanceTimersByTimeAsync(45000);
      const cues = caller.sent.filter(m => m.kind === "text").map(m => m.text);
      expect(cues.some(t => t?.includes("still on the line"))).toBe(true);
      expect(cues.some(t => t?.includes("to the next one"))).toBe(false);
      caller.speak("Hello? I will complain and disconnect if you leave me waiting.");
      iv.onClientMessage({ type: "voice", on: true });
      await vi.advanceTimersByTimeAsync(45000);
      expect(caller.closed).toBe(false);
      iv.onClientMessage({ type: "voice", on: false });
      vi.useRealTimers();
      const result = await caller.call("close_support_call", { note: "Delivery follow-up agreed" });
      expect(result.done).toBe(true);
      expect(result.next_question).toBeUndefined();
    } finally {
      vi.useRealTimers();
      await iv.end();
    }
  });

  it("requires a spoken complaint warning and another agent reply before customer hang-up", async () => {
    const l = link();
    const { LiveSetup } = await import("./prompts.js");
    const liveSetup = LiveSetup.parse({ ...setup, language: "ta", assignmentId: "sample-charge-sample-lucknow-multilingual",
      customerComplaint: "ஒரே ஆர்டருக்கு இரண்டு முறை பணம் எடுத்திருக்கீங்க!", panel: [setup.panel[0]] });
    const iv = await Interview.start("u1", liveSetup, l);
    const caller = sessions.at(-1)!;
    const warn = () => caller.call("customer_complaint_warning", { detail: "Dismissed the payment complaint again" });
    expect((await warn()).instruction).toContain("supervisor");
    expect((await warn()).done).toBeUndefined();
    caller.speak("If you dismiss this again I will complain and disconnect.");
    expect((await warn()).instruction).toContain("Wait for a new reply");
    caller.emit("input", "Stop bothering me.");
    expect((await warn()).done).toBe(true);
    await vi.waitFor(() => expect(l.events.some(e => e.reason === "customer_hung_up")).toBe(true));
    expect(iv.result().ready).toBe(false);
  });

  it("opens with the lead and the introduction", async () => {
    const { lead } = await started();
    expect(lead.opts.voice).toBe("Aoede");
    expect(lead.sent[0].text).toContain("The candidate has joined");
  });

  it("can't close a question that hasn't been spoken yet", async () => {
    const { lead } = await started();
    const r = await lead.call("finish_question", { outcome: "skipped_by_candidate", candidate_language: "Hinglish" });
    expect(r.instruction).toContain("haven't asked this question yet");
  });

  it("won't close a question until the candidate has answered what was just asked", async () => {
    const { lead, iv } = await started();
    lead.speak("Please introduce yourself?");
    // Mid-turn: a new question, then finish_question before the turn ends.
    lead.emit("audio", Buffer.alloc(10));
    lead.emit("output", "Customer handling ka koi experience hai?");
    const r = await lead.call("finish_question", { outcome: "answered", candidate_language: "Hinglish" });
    expect(r.instruction).toContain("Wait for their answer first");
    lead.emit("turnComplete");
    // Still no answer: still not allowed.
    const still = await lead.call("finish_question", { outcome: "answered", candidate_language: "Hinglish" });
    expect(still.instruction).toContain("Wait for their answer first");
    answer(iv);
    const again = await lead.call("finish_question", { outcome: "answered", candidate_language: "Hinglish" });
    expect(again.instruction).not.toContain("Wait for their answer first");
  });

  it("warns about seriousness once, then only notes it", async () => {
    const { lead } = await started();
    lead.speak("Please introduce yourself?");
    const first = await lead.call("flag_behaviour", { kind: "not_serious", detail: "Laughing and giving joke answers" });
    expect(first.instruction).toContain("take it seriously");
    const again = await lead.call("flag_behaviour", { kind: "not_serious", detail: "Still joking" });
    expect(again.instruction).toContain("Already warned once");
  });

  it("next_question returns the open question instead of a new one", async () => {
    const { lead } = await started();
    lead.speak("Hi Ravi, please introduce yourself?");
    const r = await lead.call("next_question");
    expect(r.status).toBe("open");
    expect(r.question).toBe("Please introduce yourself briefly.");
  });

  it("gives exactly one hint per question", async () => {
    const { lead } = await started();
    lead.speak("Please introduce yourself?");
    const first = await lead.call("candidate_stuck", { candidate_language: "Hinglish" });
    expect(first.hint).toBeTruthy();
    lead.speak("Your name, and why this job.");
    const second = await lead.call("candidate_stuck", { candidate_language: "Hinglish" });
    expect(second.hint).toBeUndefined();
    expect(second.instruction).toContain("already used");
  });

  it("a skipped question is closed for good and the card clears", async () => {
    const { lead, l } = await started();
    lead.speak("Please introduce yourself?");
    await lead.call("finish_question", { outcome: "skipped_by_candidate", candidate_language: "Hinglish" });
    const closed = l.events.find((e) => e.type === "question" && e.question === null);
    expect(closed).toMatchObject({ outcome: "skipped", clearBoard: true });
    // The next planned question is open now; asking again returns it, never the skipped one.
    const r = await lead.call("next_question");
    expect(r.question).toBe("Why retail?");
    expect(JSON.stringify(r)).not.toContain("introduce yourself briefly");
  });

  it("hands over to the next interviewer after the closing line, with the language", async () => {
    const { lead, l, iv } = await started();
    lead.speak("Please introduce yourself?");
    answer(iv);
    await lead.call("finish_question", { outcome: "answered", candidate_language: "Hinglish" });
    lead.speak("Thank you.");
    // q1 is Riya's: she asks it herself. Then q2 is Tanmay's.
    const r1 = lead.lastTool()!.response;
    expect(r1.next_question).toBe("Why retail?");
    lead.speak("Why retail?");
    answer(iv);
    const r2 = await lead.call("finish_question", { outcome: "answered", candidate_language: "Tamil" });
    expect(r2.handover_to).toBe("Tanmay");
    lead.speak("நன்றி.");
    await vi.waitFor(() => expect(l.events.some((e) => e.type === "floor" && e.panelistId === "tanmay")).toBe(true));
    const tanmay = sessions.find((s) => s.opts.voice === "Orus")!;
    const cueText = tanmay.sent.filter((s) => s.kind === "text" && s.turnComplete).at(-1)!.text!;
    expect(cueText).toContain("speak Tamil");
    expect(cueText).toContain("already handled");
    expect(lead.closed).toBe(true);
  });

  it("the silence hint repeated through candidate_stuck is still the one hint", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const { lead, iv } = await started();
    lead.speak("Please introduce yourself?");
    iv.onClientMessage({ type: "voice", on: false });
    await vi.advanceTimersByTimeAsync(16_000);
    expect(lead.sent.at(-1)?.text).toContain("Say this one hint now");
    const r = await lead.call("candidate_stuck", { candidate_language: "Hinglish" });
    expect(r.hint).toBeTruthy();
  });

  it("speech pauses the silence timers", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const { lead, iv } = await started();
    lead.speak("Please introduce yourself?");
    iv.onClientMessage({ type: "voice", on: true });
    const before = lead.sent.length;
    await vi.advanceTimersByTimeAsync(40_000);
    expect(lead.sent.length).toBe(before);
  });
});

describe("language and text helpers", () => {
  it("detects Tamil, Hinglish and English from full answers only", () => {
    expect(detectLanguage("நான் கஸ்டமர்கிட்ட ரொம்ப பொறுமையாக பேசுவேன் அப்புறம் உதவுவேன்")).toBe("Tamil");
    expect(detectLanguage("Main customer ki baat dhyan se sunta hoon aur unki help karta hoon")).toBe("Hinglish");
    expect(detectLanguage("I always listen to the customer first and then help them")).toBe("English");
    expect(detectLanguage("okay haan")).toBeNull();
  });

  it("flags a turn in a script the panel shouldn't use", () => {
    expect(offListLanguage("আমি একজন এআই, আমি আপনাকে সাহায্য করতে পারি এবং তথ্য দিতে পারি")).toBe(true);
    expect(offListLanguage("Main ek AI hoon, aapki madad ke liye")).toBe(false);
  });

  it("strips non-speech markers, even half-arrived ones", () => {
    expect(cleanSpoken("<no speech>{pause}")).toBe("");
    expect(cleanSpoken("Thank you. <nos")).toBe("Thank you.");
  });

  it("measures echo overlap", () => {
    expect(overlap("What made you choose retail sales", "what made you choose retail")).toBeGreaterThan(0.8);
    expect(overlap("What made you choose retail sales", "main fashion pasand karta hoon")).toBe(0);
  });
});
