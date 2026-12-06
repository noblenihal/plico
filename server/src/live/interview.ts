/**
 * One live interview: the panel, the plan, the baton and the floor.
 *
 * - Only the interviewer holding the floor hears the mic and is heard. The next
 *   asker's session is opened early and takes over between questions.
 * - Only this class changes a question's state. The model asks through tools.
 * - Silence is measured by the app (voice on/off), not from transcripts.
 * - State and the resumption handle are saved to Postgres at every transition,
 *   so any server instance can pick the interview up after a drop.
 */
import { randomUUID } from "node:crypto";
import { config } from "../config.js";
import { charge, getUser, loadInterview, recordLiveUsage, saveInterview } from "../db.js";
import { generateJSON } from "../vertex.js";
import {
  assignmentForTrainee,
  recordAttempt,
  type Assignment,
  linkTrainee,
  requestBooking,
  saveMockResult,
  seedSampleCentre,
  suggestNextStep,
  traineeForUser,
  type NextStep,
  type TraineeLink,
} from "../desk/store.js";
import { LiveSession, priceLive, type FunctionCall } from "./vertexLive.js";
import { CallRecorder, saveRecording } from "./recording.js";
import { EventLog, lastEventSeq } from "./eventlog.js";
import {
  LIVE_TOOLS,
  CUSTOMER_TOOLS,
  START_LANG,
  cleanSpoken,
  cue,
  detectLanguage,
  type SpokenLang,
  introQuestion,
  isMultilingualRehearsal,
  offListLanguage,
  openingCue,
  panelistInstruction,
  planPrompt,
  speechLanguage,
  type LivePanelist,
  type LiveSetup,
  type PlannedQuestion,
} from "./prompts.js";

export type QStatus = "planned" | "open" | "answered" | "partly" | "skipped" | "to_learn";

export interface Question extends PlannedQuestion {
  id: string;
  status: QStatus;
  hintUsed: boolean;
  followUps: number;
  note: string;
  /** How the candidate came across in this answer, noted silently by the interviewer. */
  delivery?: string;
  /** The panel turn in which it was asked; later questioning turns are follow-ups. */
  askTurn: number;
  /** The panel has started saying it. Until then it can't be skipped or finished. */
  voiced?: boolean;
  /** The silence nudge was cued and not yet spoken: asking for the hint again gets the same one. */
  hintPending?: boolean;
}

export interface Line {
  who: string; // "you" or a panelist id
  text: string;
}

/** Where the interview's events go: the app's WebSocket, or a test harness. */
export interface ClientLink {
  json(msg: Record<string, unknown>): void;
  /** 24 kHz PCM for one panel turn. */
  audio(turn: number, pcm: Buffer): void;
}

export interface Snapshot {
  role?: string;
  customerComplaint?: string;
  /** Behaviour the interviewers flagged, for the manager and the report. */
  flags?: { kind: string; detail: string; at: string; by: string; question?: string }[];
  /** Who was on the panel, for the report (no CV or job description). */
  panel?: { id: string; name: string; background: string }[];
  /** Stored recording parts, one per connection. */
  recordings?: string[];
  warningStage?: "issued" | "spoken" | "replied";
  customerHungUp?: boolean;
  lang?: SpokenLang;
  noise?: "normal" | "lower" | "off";
  questions: Question[];
  current: number;
  floorId: string;
  turn: number;
  transcript: Line[];
  planReady: boolean;
  ended: boolean;
  outOfCredits: boolean;
}

type ToolResponse = Record<string, unknown>;

const TRANSCRIPT_KEEP = 60;
const LANGS: SpokenLang[] = ["Hindi", "Hinglish", "Tamil", "Tanglish", "English"];

export class Interview {
  readonly id: string;
  private questions: Question[] = [];
  private current = 0;
  private floorId: string;
  private turn = 0;
  private transcript: Line[] = [];
  private planReady = false;
  private ended = false;
  private outOfCredits = false;
  /** The language the candidate is speaking now; the panel follows it. */
  private lang: SpokenLang;

  private usd = 0;
  private chargedUsd = 0;
  /** Credits when this connection began, minus what's charged since; the header counts down from it. */
  private startCredits = 0;
  private startUsd = 0;
  private handle: string | null = null;

  private sessions = new Map<string, { session: LiveSession; ready: Promise<void> }>();
  private client: ClientLink | null;
  private plan: Promise<void> | null = null;

  // The current panel turn and the candidate's speech.
  private speaking = false;
  private outText = "";
  private inText = "";
  private candidateVoice = false;
  private voiceOffAt = 0;
  private boardHeld = false;
  private muted = false;
  private micOk = true;
  private pendingHandover: { to: string; index: number } | null = null;
  private handoverWait: NodeJS.Timeout | null = null;
  private wrapping = false;
  private warningStage?: Snapshot["warningStage"];
  private silenceWarning: "issued" | "spoken" | undefined;
  private customerHungUp = false;
  /** The manager's check this interview is for, if any. */
  private assignment: Assignment | null = null;
  /** The centre trainee behind this account, if any: their mock reaches the placement desk. */
  private trainee: TraineeLink | null = null;
  private offered: NextStep | null = null;
  /** The interviewers' background noise; the candidate can ask for it to go down. */
  private noise: "normal" | "lower" | "off" = "normal";
  /** This connection's recording; earlier connections' parts are already stored. */
  private recorder = new CallRecorder();
  /** Everything that happens, in order, for finding and fixing flaws. */
  private log: EventLog;
  private recordings: string[] = [];
  private flags: { kind: string; detail: string; at: string; by: string; question?: string }[] = [];
  private langWarn = false;
  private timer: NodeJS.Timeout | null = null;
  private saveTimer: NodeJS.Timeout | null = null;

  private constructor(
    private userId: string,
    private setup: LiveSetup,
    client: ClientLink,
    id?: string,
  ) {
    this.id = id ?? randomUUID();
    this.client = client;
    this.floorId = setup.panel[0].id;
    this.lang = START_LANG[setup.language];
    this.log = new EventLog(this.id);
  }

  /** A manager's assignment sets the role, language, required questions, material and pass bar. */
  private async applyAssignment() {
    const aid = this.setup.assignmentId;
    if (!aid || !this.trainee) return;
    const a = await assignmentForTrainee(aid, this.trainee.traineeId).catch(() => null);
    if (!a) return;
    this.assignment = a;
    const language = (["en", "hi", "hinglish", "ta"].includes(a.language) ? a.language : this.setup.language) as LiveSetup["language"];
    this.setup = {
      ...this.setup,
      role: a.role,
      customerComplaint: a.customerComplaint,
      language,
      mustAsk: a.questions,
      purpose: [a.title, a.purpose].filter(Boolean).join(": "),
      // The manager's mix, or the panel picks for the role.
      practical: a.practical,
      material: { ...this.setup.material, notes: [this.setup.material.notes, a.material].filter(Boolean).join("\n\n").slice(0, 6000) },
    };
    this.lang = START_LANG[language];
  }

  /** The account's credits now, and the cost so far: the live countdown starts here. */
  private async loadBalance() {
    const u = await getUser(this.userId).catch(() => null);
    this.startCredits = (u?.balanceMilli ?? 0) / 1000;
    this.startUsd = this.chargedUsd;
  }

  /** Credits left right now, counting what's been used but not yet charged. */
  private creditsLeft() {
    return Math.max(0, this.startCredits - (this.usd - this.startUsd) / config.accounts.usdPerCredit);
  }

  private setupSummary() {
    const s = this.setup;
    return {
      role: s.role,
      level: s.level,
      language: s.language,
      round: s.round,
      panel: s.panel.map((p) => ({ id: p.id, name: p.name, voice: p.voice, style: p.style })),
      cv: s.material.cv.length > 0,
      jd: s.material.jd.length > 0,
      notes: s.material.notes.length > 0,
      trainee: this.trainee?.name ?? null,
      assignment: this.setup.assignmentId ?? null,
      userId: this.userId,
    };
  }

  /* ------------------------------------------------------------ lifecycle -- */

  static async start(userId: string, setup: LiveSetup, client: ClientLink): Promise<Interview> {
    const iv = new Interview(userId, setup, client);
    iv.trainee = await traineeForUser(userId).catch(() => null);
    await iv.loadBalance();
    if (!iv.trainee && config.demoEnrol) {
      // The demo service enrols every tester in the sample centre, so the booking and the officer's approval can be tried.
      const centre = await seedSampleCentre();
      await linkTrainee(centre, userId, setup.candidateName || "Test trainee").catch(() => null);
      iv.trainee = await traineeForUser(userId).catch(() => null);
    }
    await iv.applyAssignment();
    const lead = setup.panel[0];
    iv.questions = [{ ...introQuestion(lead, iv.setup.customerComplaint), id: "q0", status: "open", hintUsed: false, followUps: 0, note: "", askTurn: 1 }];
    iv.log.add("start", iv.setupSummary());
    await iv.save();
    await iv.open(lead.id, null);
    iv.emit({ type: "ready", interviewId: iv.id, floor: lead.id });
    iv.emitQuestion();
    iv.floor()?.sendText(
      cue(iv.setup.customerComplaint ? `Begin the customer role-play in ${iv.lang}. Voice the opening complaint now.` : openingCue(iv.lang)),
      true,
    );
    iv.plan = iv.makePlan();
    return iv;
  }

  /** Picks an interview up after the app reconnected, on any server instance. */
  static async resume(userId: string, id: string, setup: LiveSetup, client: ClientLink): Promise<Interview | null> {
    const row = await loadInterview(id, userId);
    if (!row || row.ended) return null;
    const s = row.state as unknown as Snapshot;
    const iv = new Interview(userId, setup, client, id);
    iv.trainee = await traineeForUser(userId).catch(() => null);
    await iv.applyAssignment();
    Object.assign(iv, {
      questions: s.questions,
      current: s.current,
      floorId: setup.panel.some((p) => p.id === s.floorId) ? s.floorId : setup.panel[0].id,
      turn: s.turn,
      transcript: s.transcript ?? [],
      planReady: s.planReady,
      outOfCredits: s.outOfCredits,
      lang: s.lang ?? START_LANG[setup.language],
      noise: s.noise ?? "normal",
      recordings: s.recordings ?? [],
      flags: s.flags ?? [],
      warningStage: s.warningStage,
      customerHungUp: s.customerHungUp ?? false,
      handle: row.resumeHandle,
      usd: row.usd,
      chargedUsd: row.chargedUsd,
    });
    iv.log = new EventLog(id, await lastEventSeq(id).catch(() => 0));
    await iv.loadBalance();
    iv.log.add("resume", { floor: iv.floorId, hasHandle: Boolean(row.resumeHandle), current: iv.current });
    if (!iv.planReady) iv.plan = iv.makePlan();
    try {
      await iv.open(iv.floorId, row.resumeHandle);
    } catch {
      // The handle expired: start the same interviewer fresh, with the state card and recent lines.
      await iv.open(iv.floorId, null);
      iv.floor()?.sendText(cue(`${iv.stateCard()} Continue the conversation. ${iv.recent()}`), false);
    }
    iv.emit({ type: "ready", interviewId: iv.id, floor: iv.floorId, resumed: true });
    if (iv.noise !== "normal") iv.emit({ type: "ambience", level: iv.noise });
    iv.emitQuestion();
    iv.floor()?.sendText(
      cue(
        `${iv.stateCard()} The candidate's connection dropped for a moment and is back. ` +
          "Say in a few words that the line dropped, then have them carry on. Don't ask a new question.",
      ),
      true,
    );
    return iv;
  }

  /** The app went away. Save and let go; resume() picks it up. */
  detach() {
    this.client = null;
    this.clearTimer();
    if (this.ended) return;
    this.log.add("detach", { current: this.questions[this.current]?.id, turn: this.turn });
    void this.log.flush();
    this.closeAll();
    void this.storeRecording().then(() => this.save());
  }

  /** Saves this connection's audio as the next part of the interview's recording. */
  private async storeRecording() {
    if (this.recorder.empty) return;
    const rec = this.recorder;
    this.recorder = new CallRecorder();
    try {
      const name = await saveRecording(this.id, this.recordings.length, rec.wav());
      if (name) this.recordings.push(name);
    } catch (err) {
      console.warn(`[live ${this.id.slice(0, 8)}] recording:`, (err as Error).message);
    }
  }

  async end(reason = "candidate") {
    if (this.ended) return;
    this.ended = true;
    this.clearTimer();
    this.flushCandidate();
    const concern = this.questions[this.current];
    if (this.setup.customerComplaint && concern?.status === "open" && concern.voiced &&
        this.transcript.some(line => line.who === "you" && line.text.trim())) {
      concern.status = "partly";
      concern.note = "The call ended after the agent replied. Resolution was not confirmed.";
    }
    this.closeAll();
    await this.settle().catch(() => {});
    await this.storeRecording();
    await this.save(true);
    if (this.trainee && (this.customerHungUp || (this.setup.customerComplaint && this.questions.some(q => q.status === "answered" || q.status === "partly")) || this.questions.some((q) => q.id !== "q0" && q.status !== "planned"))) {
      const r = this.result();
      await saveMockResult({
        traineeId: this.trainee.traineeId,
        interviewId: this.id,
        role: this.setup.role,
        ...r,
        inr: round2(this.usd * config.prices.usdToInr),
        flags: this.flags,
      }).catch((err) => console.warn(`[live ${this.id.slice(0, 8)}] mock result:`, (err as Error).message));
      if (this.assignment) {
        await recordAttempt({
          assignmentId: this.assignment.id,
          traineeId: this.trainee.traineeId,
          interviewId: this.id,
          score: r.score,
          passed: r.ready,
          flagged: this.flags.length > 0,
        }).catch((err) => console.warn(`[live ${this.id.slice(0, 8)}] attempt:`, (err as Error).message));
        this.log.add("assignment_result", { assignment: this.assignment.id, score: r.score, passed: r.ready });
      }
    }
    this.emit({ type: "ended", reason, report: { ...this.report(), ...this.result() } });
    this.log.add("end", { reason, usd: this.usd, ...this.result() });
    await this.log.flush();
  }

  /* --------------------------------------------------------------- client -- */

  /** 16 kHz PCM from the app's mic: only the floor holder hears it. */
  audioIn(pcm: Buffer) {
    if (this.ended || this.muted) return;
    this.recorder.candidate(pcm);
    this.floor()?.sendAudio(pcm);
  }

  onClientMessage(m: Record<string, unknown>) {
    if (m.type === "board_update") {
      this.log.add("client:board_update", { text: String(m.text ?? "").slice(0, 2000), image: typeof m.image === "string" }, "you");
    } else if (m.type === "log") {
      this.log.add(`client:${String(m.event ?? "log")}`, { ...m, type: undefined, event: undefined }, "you");
      return;
    } else {
      this.log.add(`client:${String(m.type)}`, m, "you");
    }
    switch (m.type) {
      case "voice":
        this.candidateVoice = Boolean(m.on);
        if (this.candidateVoice && !this.speaking) this.awaitingAnswer = false;
        if (this.candidateVoice) {
          this.clearTimer();
          this.silenceWarning = undefined;
        }
        else {
          this.voiceOffAt = Date.now();
          this.armTimer();
        }
        break;
      case "mute":
        this.muted = Boolean(m.on);
        if (this.muted) this.clearTimer();
        else this.armTimer();
        break;
      case "mic":
        this.micOk = m.state === "ok";
        if (!this.micOk) this.clearTimer();
        else this.armTimer();
        break;
      case "board":
        this.boardHeld = Boolean(m.held);
        if (this.boardHeld) {
          this.clearTimer();
          this.floor()?.sendText(cue("The candidate is writing on the board. Stay quiet unless they ask you something directly."), false);
        } else this.armTimer();
        break;
      case "board_content": {
        const text = String(m.text ?? "").slice(0, 8000);
        const image = typeof m.image === "string" ? m.image : "";
        const what = `The candidate finished on the board${m.kind ? ` (${String(m.kind)})` : ""}. Respond to it.`;
        if (image) this.floor()?.sendImage("image/png", image, cue(`${what}${text ? `\n${text}` : ""}`));
        else if (text.trim()) this.floor()?.sendText(cue(`${what}\n${text}`), true);
        break;
      }
      case "board_update": {
        // Every few seconds while the board changes: the panel keeps the latest board in mind
        // and answers when the candidate speaks. Working on the board counts as activity.
        const text = String(m.text ?? "").slice(0, 8000);
        const image = typeof m.image === "string" ? m.image : "";
        const what = `The candidate's board right now. Don't respond to this by itself; use it when they speak or finish.${text ? `\n${text}` : ""}`;
        if (image) this.floor()?.sendImage("image/png", image, cue(what), false);
        else if (text.trim()) this.floor()?.sendText(cue(what), false);
        this.armTimer();
        break;
      }
      case "skip":
        if (this.setup.customerComplaint) break;
        this.clearTimer();
        this.floor()?.sendText(cue("The candidate pressed Skip question. Call finish_question with outcome skipped_by_candidate now."), true);
        break;
      case "end":
        void this.end("candidate");
        break;
    }
  }

  /* ------------------------------------------------------------- sessions -- */

  private floor(): LiveSession | null {
    return this.sessions.get(this.floorId)?.session ?? null;
  }

  private panelist(id: string): LivePanelist {
    return this.setup.panel.find((p) => p.id === id) ?? this.setup.panel[0];
  }

  /** Opens (or returns) an interviewer's live session. */
  private open(id: string, handle: string | null): Promise<void> {
    const existing = this.sessions.get(id);
    if (existing) return existing.ready;
    const p = this.panelist(id);
    const session = new LiveSession({
      voice: this.setup.customerComplaint ? "Sadachbia" : p.voice,
      systemInstruction: panelistInstruction(this.setup, p, id === this.setup.panel[0].id),
      tools: this.setup.customerComplaint ? CUSTOMER_TOOLS : LIVE_TOOLS,
      handle,
      label: `${this.id.slice(0, 8)}:${p.name}`,
      languageCode: speechLanguage(this.setup),
    });
    this.wire(id, session);
    const ready = session.connect();
    this.sessions.set(id, { session, ready });
    ready.catch(() => this.sessions.delete(id));
    return ready;
  }

  /** Opens the next asker's session early, with the context so far. */
  private prepareNext() {
    const next = this.questions.find((q, i) => i > this.current && q.status === "planned");
    if (!next || next.panelistId === this.floorId || this.sessions.has(next.panelistId)) return;
    const id = next.panelistId;
    this.open(id, null)
      .then(() => {
        this.sessions
          .get(id)
          ?.session.sendText(cue(`You are joining a live interview in progress. Stay silent until Plico gives you your turn. ${this.recent()}`), false);
      })
      .catch((err) => console.warn(`[live ${this.id.slice(0, 8)}] prepare ${id} failed:`, (err as Error).message));
  }

  private closeAll() {
    for (const { session } of this.sessions.values()) session.close();
    this.sessions.clear();
  }

  private wire(id: string, s: LiveSession) {
    const onFloor = () => id === this.floorId && !this.ended;

    s.on("audio", (pcm: Buffer) => {
      if (!onFloor()) return;
      if (!this.speaking) {
        this.speaking = true;
        this.turn++;
        this.clearTimer();
        this.flushCandidate();
        const open = this.questions[this.current];
        if (open?.status === "open" && this.turn >= open.askTurn) open.voiced = true;
        if (open) open.hintPending = false;
        const afterVoiceMs = this.voiceOffAt ? Date.now() - this.voiceOffAt : null;
        this.voiceOffAt = 0;
        this.emit({ type: "speaker", panelistId: id, turn: this.turn, afterVoiceMs });
      }
      this.recorder.panelAudio(this.turn, pcm);
      this.client?.audio(this.turn, pcm);
    });
    s.on("output", (t: string) => {
      if (!onFloor()) return;
      this.outText += t;
      // The whole turn so far, cleaned: markers like "<noise>" can arrive split across chunks.
      const shown = cleanSpoken(this.outText);
      if (shown) this.emit({ type: "caption", who: id, text: shown, turn: this.turn, full: true });
    });
    s.on("input", (t: string) => {
      if (!onFloor()) return;
      if (this.warningStage === "spoken" && t.trim()) this.warningStage = "replied";
      this.inText += t;
      this.emit({ type: "caption", who: "you", text: this.inText, full: true });
    });
    s.on("interrupted", () => {
      if (!onFloor()) return;
      this.emit({ type: "interrupted", turn: this.turn });
      this.recorder.interrupted(this.turn);
      this.checkEcho(this.outText, this.inText.length);
      this.endPanelTurn(true);
    });
    s.on("turnComplete", () => {
      if (!onFloor()) return;
      this.endPanelTurn(false);
    });
    s.on("toolCall", (calls: FunctionCall[]) => {
      for (const c of calls) this.log.add("tool_call", { name: c.name, args: c.args, floor: onFloor() }, id);
      void this.onTools(id, s, calls);
    });
    s.on("sent", (m: { kind: string; text?: string; turnComplete?: boolean; responses?: unknown; bytes?: number }) => {
      if (m.kind === "tool_response") this.log.add("tool_result", { responses: m.responses }, id);
      else this.log.add(m.kind === "image" ? "to_model_image" : "to_model", { text: m.text, turnComplete: m.turnComplete, bytes: m.bytes }, id);
    });
    s.on("usage", (u) => {
      const p = priceLive(u);
      this.log.add("usage", { ...p, raw: u }, id);
      this.usd += p.usd;
      void recordLiveUsage({ interviewId: this.id, panelist: id, ...p }).catch(() => {});
      this.emit({
        type: "cost",
        usd: round4(this.usd),
        inr: round2(this.usd * config.prices.usdToInr),
        creditsLeft: round2(this.creditsLeft()),
      });
    });
    s.on("handle", (h: string) => {
      if (id !== this.floorId) return;
      this.handle = h;
      this.saveSoon();
    });
    s.on("reconnecting", (why: string) => {
      this.log.add("session_reconnecting", { why, floor: onFloor() }, id);
      if (onFloor()) this.emit({ type: "status", status: "reconnecting" });
    });
    s.on("resumed", (n: number) => {
      this.log.add("session_resumed", { reconnects: n, floor: onFloor() }, id);
      if (!onFloor()) return;
      s.sendText(cue(this.stateCard()), false);
      this.emit({ type: "status", status: "ok" });
    });
    s.on("closed", (why: string) => {
      this.log.add("session_closed", { why, floor: onFloor() }, id);
      console.warn(`[live ${this.id.slice(0, 8)}] ${id} closed: ${why}`);
      if (onFloor()) this.emit({ type: "error", message: "The call dropped. Rejoin to carry on where you left off.", fatal: true });
    });
    s.on("error", (err: Error) => {
      this.log.add("session_error", { message: err.message }, id);
      console.warn(`[live ${this.id.slice(0, 8)}] ${id}:`, err.message);
    });
  }

  /** The floor holder stopped speaking (finished, or the candidate cut in). */
  private lastRaw = "";
  /** The floor holder's last turn asked the candidate something and they haven't spoken since. */
  private awaitingAnswer = false;

  private endPanelTurn(interrupted: boolean) {
    this.lastRaw = this.outText;
    const text = cleanSpoken(this.outText);
    this.outText = "";
    const wasSpeaking = this.speaking;
    this.speaking = false;
    if (this.silenceWarning === "issued" && text && wasSpeaking && !interrupted) this.silenceWarning = "spoken";
    if (this.warningStage === "issued" && text && wasSpeaking && !interrupted) {
      this.warningStage = "spoken";
      this.saveSoon();
    }
    if (text && !interrupted) this.awaitingAnswer = /\?\s*$/.test(text);
    if (text) {
      this.log.add("panel_said", { turn: this.turn, text, interrupted, raw: this.lastRaw }, this.floorId);
      this.push({ who: this.floorId, text: interrupted ? `${text} …` : text });
      if (offListLanguage(text)) this.langWarn = true;
      const q = this.questions[this.current];
      if (q?.status === "open" && this.turn > q.askTurn && text.includes("?")) q.followUps++;
    }
    if (!interrupted && wasSpeaking) this.emit({ type: "turn_done", turn: this.turn });
    if (interrupted) return;
    if (this.pendingHandover) {
      // A turn that was only a tool call: the closing line ("koi baat nahi", "thank you") is still to come.
      if (!wasSpeaking && !this.handoverWait) {
        this.handoverWait = setTimeout(() => {
          this.handoverWait = null;
          if (!this.speaking) void this.handOver();
        }, 2500);
        return;
      }
      void this.handOver();
      return;
    }
    if (this.wrapping) {
      // Same as a hand-over: a tool-only turn means the goodbye is still to come.
      if (!wasSpeaking && !this.handoverWait) {
        this.handoverWait = setTimeout(() => {
          this.handoverWait = null;
          if (!this.speaking) void this.end("finished");
        }, 4000);
        return;
      }
      if (this.handoverWait) clearTimeout(this.handoverWait);
      this.handoverWait = null;
      void this.end("finished");
      return;
    }
    this.armTimer();
  }

  /* ----------------------------------------------------------------- tools -- */

  private async onTools(id: string, s: LiveSession, calls: FunctionCall[]) {
    const responses = [];
    for (const c of calls) {
      this.emit({ type: "trace", tool: c.name, args: c.args, from: id, q: this.questions[this.current]?.id });
      let response: ToolResponse;
      try {
        response = id === this.floorId ? await this.tool(id, c) : { instruction: "It isn't your turn. Stay silent." };
      } catch (err) {
        console.warn(`[live ${this.id.slice(0, 8)}] tool ${c.name}:`, (err as Error).message);
        response = { instruction: "Something went wrong on Plico's side. Carry on with the current question." };
      }
      if (this.langWarn) {
        response.language = `You used a language the candidate doesn't speak. Speak only ${this.lang}.`;
        this.langWarn = false;
      }
      responses.push({ id: c.id, name: c.name, response: { ...response, state: this.stateCard() } });
    }
    s.sendToolResponse(responses);
  }

  private async tool(id: string, c: FunctionCall): Promise<ToolResponse> {
    const q = this.questions[this.current];
    const heard = c.args.candidate_language;
    if (!isMultilingualRehearsal(this.setup) && typeof heard === "string" && LANGS.includes(heard as SpokenLang) && heard !== this.lang) {
      this.lang = heard as SpokenLang;
      this.emit({ type: "trace", event: "language", lang: heard, via: "model" });
      this.saveSoon();
    }
    switch (c.name) {
      case "close_support_call": {
        if (!this.setup.customerComplaint || !q || this.awaitingAnswer) return { instruction: "Wait for the agent to respond." };
        q.status = "answered";
        q.note = String(c.args.note ?? "").slice(0, 200);
        this.clearTimer();
        await this.settle().catch(() => {});
        this.wrapping = true;
        return { done: true, instruction: "Confirm the agreed outcome briefly as the customer and end the call." };
      }
      case "customer_complaint_warning": {
        if (!this.setup.customerComplaint) return { instruction: "Continue the interview." };
        if (this.warningStage === "replied") {
          this.customerHungUp = true;
          if (q) { q.status = "to_learn"; q.note = String(c.args.detail ?? "Continued dismissal after the customer's warning").slice(0, 200); }
          this.log.add("customer_hangup", { question: q?.id, detail: q?.note });
          void this.end("customer_hung_up");
          return { done: true, instruction: "The customer has disconnected. Say nothing." };
        }
        if (this.warningStage === "spoken") return { instruction: "Wait for a new reply from the support agent." };
        this.warningStage = "issued";
        this.saveSoon();
        return { instruction: `In ${this.lang}, tell the agent firmly that if this continues you will complain to their supervisor and disconnect. Stay on the line and listen. If they take responsibility, let them recover.` };
      }
      case "next_question":
        if (q?.status === "open") {
          return {
            status: "open",
            question: q.text,
            instruction: "This question is still open. Don't ask anything new: wait for the answer, or follow up on it.",
          };
        }
        return this.advance(id);

      case "finish_question": {
        // Asking something and closing the question in the same breath leaves the candidate answering
        // a question nobody records (seen in the call logs): wait for the answer first.
        const outcome0 = String(c.args.outcome ?? "");
        const askedJustNow = /\?\s*$/.test(cleanSpoken(this.outText)) || this.awaitingAnswer;
        if (q?.status === "open" && q.voiced && askedJustNow && outcome0 !== "skipped_by_candidate" && outcome0 !== "stuck") {
          this.log.add("guard:finish_after_asking", { q: q.id, said: cleanSpoken(this.outText) }, id);
          return {
            instruction:
              "You've just asked them something in this turn. Wait for their answer first; call finish_question only after it. " +
              "Don't ask anything else now.",
          };
        }
        if (q?.status === "open" && !q.voiced) {
          return {
            instruction:
              `You haven't asked this question yet, so it can't be closed. Anything the candidate said before was about an ` +
              `earlier question and is already handled. Ask it now: "${q.text}"`,
          };
        }
        if (q?.status === "open") {
          const outcome = String(c.args.outcome ?? "answered");
          q.status =
            outcome === "skipped_by_candidate"
              ? "skipped"
              : outcome === "stuck"
                ? "to_learn"
                : outcome === "partly"
                  ? "partly"
                  : "answered";
          q.note = String(c.args.note ?? "").slice(0, 200);
          q.delivery = String(c.args.delivery ?? "").slice(0, 200);
          this.clearTimer();
          this.emit({ type: "question", question: null, outcome: q.status, clearBoard: q.status === "skipped" });
          await this.settle().catch(() => {});
          await this.save();
        }
        this.warningStage = undefined;
        return this.advance(id);
      }

      case "candidate_stuck":
        if (!q || q.status !== "open") return { instruction: "There's no open question. Call next_question." };
        if (q.hintPending) {
          return {
            hint: q.hint,
            instruction: `Say this hint now, briefly and plainly, in ${this.lang} (translate it). It's the only one. Then wait.`,
          };
        }
        if (!q.hintUsed) {
          q.hintUsed = true;
          this.saveSoon();
          this.emit({ type: "trace", event: "hint", q: q.id, via: "stuck" });
          if (q.followUps > 0) {
            return {
              instruction:
                `They're stuck on your follow-up. Give one quick pointer for what you last asked, in ${this.lang}, ` +
                "without giving the answer. This is the only nudge on this question. Then wait quietly.",
            };
          }
          return {
            hint: q.hint,
            instruction:
              `Give this one hint briefly and plainly, in ${this.lang} (translate it), ` +
              "without giving the answer. Then wait quietly.",
          };
        }
        return {
          instruction:
            "The hint was already used. Call finish_question with outcome stuck, then say in a few words that you're moving on. " +
            "Professionally neutral, with just a trace of disappointment in your voice. No comforting.",
        };

      case "book_next_step": {
        const step = this.offered;
        this.wrapping = true;
        if (!step || !this.trainee) {
          return { instruction: "Nothing to book. Wrap up in one or two short sentences." };
        }
        if (c.args.accept !== true) {
          this.emit({ type: "booking", label: step.label, status: "declined_by_candidate" });
          return { instruction: "Nothing booked. Close in one short, transactional sentence: that's all, they can end the call to see their report." };
        }
        await requestBooking(this.trainee.traineeId, step, `Booked by voice in mock ${this.id}`);
        this.emit({ type: "booking", label: step.label, status: "awaiting_officer" });
        return {
          booked: step.label,
          status: "Waiting for the placement officer to approve.",
          instruction:
            "Read it back in one line: it's requested, and it's confirmed once the placement officer approves. " +
            "Then close in one short, transactional sentence: that's all, they can end the call to see their report.",
        };
      }

      case "flag_behaviour": {
        const first = this.flags.length === 0;
        const flag = {
          kind: String(c.args.kind ?? "other"),
          detail: String(c.args.detail ?? "").slice(0, 200),
          at: new Date().toISOString(),
          by: id,
          question: q?.id,
        };
        this.flags.push(flag);
        this.log.add("flag", flag, id);
        this.emit({ type: "flag", kind: flag.kind });
        this.saveSoon();
        if (!first) {
          return { instruction: "Already warned once. Don't warn again: noted for the report. Carry on with the interview." };
        }
        // Only say a manager will see it when one exists: an assigned interview, not self-practice.
        const manager = this.trainee
          ? "this is being assessed and recorded, and the report goes to their placement officer or manager"
          : "this is being assessed and recorded, and it will show in their report";
        return {
          instruction:
            `Tell them once, firmly and professionally, in ${this.lang} and your own words, that ${manager}, so they should ` +
            "take it seriously. No lecture, no threat beyond that. Then carry on with the interview.",
        };
      }

      case "set_background_noise": {
        // Once lowered, a second complaint turns it off whatever the model asked for.
        this.noise = c.args.level === "off" || this.noise === "lower" ? "off" : "lower";
        this.emit({ type: "ambience", level: this.noise });
        this.saveSoon();
        return {
          noise: this.noise,
          instruction: "Done. Say in a few natural words what you did about it, then carry on where you were.",
        };
      }

      case "repeat_question":
        return q?.status === "open"
          ? { question: q.text, instruction: "Say it again, a little more simply. Don't add a new question." }
          : { instruction: "There's no open question. Call next_question." };

      default:
        return { instruction: "Unknown tool. Carry on." };
    }
  }

  /** What comes after the current question: ask it, hand over, or wrap up. */
  private async advance(id: string): Promise<ToolResponse> {
    if (!this.planReady && this.plan) {
      await Promise.race([this.plan, new Promise((r) => setTimeout(r, 10_000))]);
    }
    const index = this.questions.findIndex((q, i) => i > this.current && q.status === "planned");
    if ((index < 0 || this.outOfCredits) && this.setup.customerComplaint) {
      this.wrapping = true;
      return { done: true, instruction: `Acknowledge the agent's response briefly in ${this.lang} and end the call as the customer.` };
    }
    if ((index < 0 || this.outOfCredits) && this.trainee && !this.offered && !this.outOfCredits) {
      const r = this.result();
      const step = await suggestNextStep(this.trainee.centreId, this.setup.role, r.ready, r.weakSkills).catch(() => null);
      if (step) {
        this.offered = step;
        this.emit({ type: "next_step", label: step.label, kind: step.kind, ready: r.ready, score: r.score });
        return {
          done: true,
          next_step: step.label,
          instruction:
            "That was the last question. Don't tell them how they did, no score, no verdict. Close the way a real panel does, " +
            `and as plain logistics, mention the next thing on the calendar for them and ask if they're available: ${step.label}. ` +
            "Don't explain why. Wait for their answer, then call book_next_step.",
        };
      }
    }
    if (index < 0 || this.outOfCredits) {
      this.wrapping = true;
      return {
        done: true,
        instruction:
          "That was the last question. Close it the way a busy panel does: short and transactional, that's all from your " +
          "side and they can end the call to see their report. No warm thank-you speech. Don't ask anything else.",
      };
    }
    const next = this.questions[index];
    if (next.panelistId === id) {
      this.askNow(index);
      return {
        next_question: next.text,
        ...(next.task ? { practical_task: next.task } : {}),
        instruction: `Ask it now, in ${this.lang}, in your own words, keeping its meaning.${practicalRule(next)}`,
      };
    }
    this.pendingHandover = { to: next.panelistId, index };
    this.prepareNext();
    return {
      handover_to: this.panelist(next.panelistId).name,
      instruction:
        `${this.panelist(next.panelistId).name} asks next. Say nothing, or one word like "okay" at most. Don't ask anything.`,
    };
  }

  private askNow(index: number) {
    this.current = index;
    const q = this.questions[index];
    q.status = "open";
    q.askTurn = this.turn + 1;
    this.emitQuestion();
    this.saveSoon();
    this.prepareNext();
  }

  /** Passes the floor to the next asker, after the current one finished speaking. */
  private async handOver() {
    if (this.handoverWait) clearTimeout(this.handoverWait);
    this.handoverWait = null;
    const h = this.pendingHandover;
    if (!h) return;
    this.pendingHandover = null;
    const from = this.floorId;
    try {
      await this.open(h.to, null);
    } catch (err) {
      // Can't open their line: the current interviewer asks the question instead.
      console.warn(`[live ${this.id.slice(0, 8)}] handover to ${h.to} failed:`, (err as Error).message);
      this.questions[h.index].panelistId = from;
      this.askNow(h.index);
      this.floor()?.sendText(
        cue(`${this.stateCard()} Ask this question now: "${this.questions[h.index].text}"${practicalRule(this.questions[h.index])}`),
        true,
      );
      return;
    }
    this.floorId = h.to;
    this.askNow(h.index);
    this.emit({ type: "floor", panelistId: h.to });
    const q = this.questions[h.index];
    this.floor()?.sendText(
      cue(
        `It's your turn now. ${this.recent(6)}Anything the candidate asked for above (like skipping) was about the ` +
          `previous question and is already handled. ${this.stateCard()} ` +
          `Ask this question now, in ${this.lang}, in your own words: "${q.text}"${practicalRule(q)}`,
      ),
      true,
    );
    this.sessions.get(from)?.session.close();
    this.sessions.delete(from);
    void this.save();
  }

  /* -------------------------------------------------------------- silence -- */

  /** The one nudge with a hint, then moving on: only while the candidate is quiet. */
  private armTimer() {
    this.clearTimer();
    const q = this.questions[this.current];
    if (
      this.ended ||
      !q ||
      q.status !== "open" ||
      this.speaking ||
      this.candidateVoice ||
      this.boardHeld ||
      this.muted ||
      !this.micOk ||
      this.pendingHandover ||
      this.wrapping
    )
      return;
    if (this.setup.customerComplaint) {
      if (this.silenceWarning === "issued") return;
      const warned = this.silenceWarning === "spoken";
      this.timer = setTimeout(() => {
        if (this.ended || this.candidateVoice || this.speaking || q.status !== "open") return;
        if (warned) {
          this.customerHungUp = true;
          q.status = "to_learn";
          q.note = "The agent did not respond after the customer warned they would disconnect.";
          this.log.add("customer_hangup", { question: q.id, detail: q.note });
          void this.end("customer_hung_up");
          return;
        }
        this.silenceWarning = "issued";
        this.floor()?.sendText(cue("The agent has left you waiting. In the language you were just using, ask sharply if they are still on the line. Warn them you will complain to the supervisor and hang up if they keep you waiting. Pause for their reply."), true);
      }, warned ? config.live.moveOnAfterMs : config.live.nudgeAfterMs);
      return;
    }
    if (!q.hintUsed) {
      this.timer = setTimeout(() => {
        if (q.status !== "open" || q.hintUsed || this.candidateVoice || this.speaking) return;
        q.hintUsed = true;
        q.hintPending = true;
        this.saveSoon();
        this.emit({ type: "trace", event: "hint", q: q.id, via: "silence" });
        this.floor()?.sendText(
          cue(
            q.followUps > 0
              ? `The candidate has been quiet for a while after your follow-up. Give one quick nudge with a small pointer for ` +
                  `what you last asked, plainly, in ${this.lang}. This is the only nudge on this question. Then wait.`
              : `The candidate has been quiet for a while. Say this one hint now, briefly and plainly, in ${this.lang} ` +
                  `(translate it), with no tool call: "${q.hint}". Then wait.`,
          ),
          true,
        );
      }, config.live.nudgeAfterMs);
    } else {
      this.timer = setTimeout(() => {
        if (q.status !== "open" || this.candidateVoice || this.speaking) return;
        this.emit({ type: "trace", event: "move_on_cue", q: q.id });
        this.floor()?.sendText(cue(
            "Still quiet. Call finish_question with outcome stuck, then say in a few words, your own way, that you're moving on " +
              "to the next one. Sound professionally neutral, with just a trace of disappointment in your voice. No comforting.",
          ), true);
      }, config.live.moveOnAfterMs);
    }
  }

  private clearTimer() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  /* --------------------------------------------------------------- helpers -- */

  private async makePlan() {
    if (this.setup.customerComplaint) {
      this.planReady = true;
      this.saveSoon();
      return;
    }
    const t = { route: "live_plan", session: this.id, meter: { usd: 0 } };
    let planned: PlannedQuestion[] = [];
    for (let attempt = 0; attempt < 2 && planned.length === 0; attempt++) {
      try {
        const p = planPrompt(this.setup, config.live.questions);
        const out = await generateJSON<{ questions: Record<string, string>[] }>(p, t);
        planned = out.questions
          .filter((q) => q.question?.trim() && this.setup.panel.some((p) => p.id === q.panelist_id))
          .map((q) => ({
            panelistId: q.panelist_id,
            text: q.question.trim(),
            skill: q.skill ?? "",
            lookingFor: q.looking_for ?? "",
            hint: q.hint ?? "",
            boardKind: (["code", "notes"].includes(q.board_kind) ? q.board_kind : "none") as PlannedQuestion["boardKind"],
            board: q.board ?? "",
            kind: (q.kind === "practical" ? "practical" : "theory") as PlannedQuestion["kind"],
            task: q.kind === "practical" ? (q.task ?? "").trim() : "",
          }));
      } catch (err) {
        console.warn(`[live ${this.id.slice(0, 8)}] plan attempt ${attempt + 1}:`, (err as Error).message);
      }
    }
    this.usd += t.meter.usd;
    this.log.add("plan", { usd: t.meter.usd, fallback: planned.length === 0, questions: planned });
    if (planned.length === 0) planned = fallbackPlan(this.setup.panel[0].id);
    const base = this.questions.length;
    this.questions.push(
      ...planned.map((q, i) => ({ ...q, id: `q${base + i}`, status: "planned" as const, hintUsed: false, followUps: 0, note: "", askTurn: 0 })),
    );
    this.planReady = true;
    this.saveSoon();
    this.prepareNext();
  }

  /** What the model needs to stay on track after compression or a resume. */
  private stateCard(): string {
    if (this.setup.customerComplaint) return `Stay on the same complaint: ${this.setup.customerComplaint}. Keep speaking as the same customer.`;
    return `${this.questionCard()} The candidate is speaking ${this.lang}: speak ${this.lang}.`;
  }

  private questionCard(): string {
    const q = this.questions[this.current];
    const covered = this.questions.filter((x) => x.status !== "planned" && x.status !== "open").map((x) => x.skill || x.text);
    const left = this.questions.filter((x) => x.status === "planned").length;
    const name = q ? this.panelist(q.panelistId).name : "";
    return q?.status === "open"
      ? `Open question (${name}): "${q.text}". Follow-ups so far: ${q.followUps} of ${config.live.maxFollowUps}. ` +
          `Hint ${q.hintUsed ? "already used" : "not used"}. Already covered: ${covered.join("; ") || "nothing yet"}. ` +
          `Questions left after this one: ${left}. Never ask a covered question again.`
      : `No question is open. Already covered: ${covered.join("; ") || "nothing yet"}. Questions left: ${left}.`;
  }

  private recent(n = 8): string {
    const lines = this.transcript.slice(-n);
    if (!lines.length) return "";
    const who = (w: string) => (w === "you" ? "Candidate" : this.panelist(w).name);
    return `Recent conversation:\n${lines.map((l) => `${who(l.who)}: ${l.text}`).join("\n")}\n`;
  }

  private flushCandidate() {
    const t = this.inText.trim();
    this.inText = "";
    if (!t) return;
    // The panel's own words coming back through the speakers aren't an answer.
    const lastPanel = [...this.transcript].reverse().find((l) => l.who !== "you");
    if (lastPanel && overlap(lastPanel.text, t) >= 0.6) {
      this.log.add("echo_heard", { text: t, panel: lastPanel.text }, "you");
      this.emit({ type: "echo" });
      return;
    }
    this.awaitingAnswer = false;
    this.log.add("candidate_said", { text: t, lang: this.lang, question: this.questions[this.current]?.id }, "you");
    this.push({ who: "you", text: t });
    // Follow the candidate's language, but only on a full answer, never on a word or two.
    const lang = detectLanguage(t);
    if (!isMultilingualRehearsal(this.setup) && lang && lang !== this.lang && /[\u0B80-\u0BFF\u0D00-\u0D7F]/.test(t)) {
      this.lang = lang;
      this.emit({ type: "trace", event: "language", lang });
      this.saveSoon();
    }
  }

  private push(l: Line) {
    this.transcript.push(l);
    if (this.transcript.length > TRANSCRIPT_KEEP) this.transcript.splice(0, this.transcript.length - TRANSCRIPT_KEEP);
  }

  /** The panel's own words coming back through the mic (laptop speakers). */
  private checkEcho(said: string, inputMark: number) {
    if (said.trim().split(/\s+/).length < 4) return;
    setTimeout(() => {
      // Only what the mic picked up after the cut-in counts; nothing heard yet means no verdict.
      const heard = this.inText.slice(inputMark);
      if (heard.trim() && overlap(said, heard) >= 0.6) this.emit({ type: "echo" });
    }, 1500);
  }

  private emitQuestion() {
    const q = this.questions[this.current];
    if (!q || q.status !== "open") return;
    this.emit({
      type: "question",
      question: {
        id: q.id,
        panelistId: q.panelistId,
        text: q.text,
        boardKind: q.boardKind,
        board: q.board,
        kind: q.kind ?? "theory",
        index: this.questions.filter((x) => x.status !== "planned").length,
        total: this.planReady ? this.questions.length : null,
      },
    });
  }

  private emit(msg: Record<string, unknown>) {
    if (!["caption", "cost", "balance"].includes(String(msg.type))) {
      const { type, ...rest } = msg;
      this.log.add(`app:${String(type)}`, rest.report ? { ...rest, report: undefined } : rest);
    }
    try {
      this.client?.json(msg);
    } catch {}
  }

  /** Charges the real cost so far. Called at question boundaries and at the end. */
  private async settle() {
    const due = this.usd - this.chargedUsd;
    if (due <= 0) return;
    this.chargedUsd = this.usd;
    const { balance } = await charge(this.userId, due, `live:${this.id}`);
    if (balance <= 0) this.outOfCredits = true;
    this.emit({ type: "balance", credits: Math.round(balance * 100) / 100 });
  }

  private snapshot(): Snapshot {
    return {
      flags: this.flags,
      warningStage: this.warningStage,
      customerHungUp: this.customerHungUp,
      role: this.setup.role,
      customerComplaint: this.setup.customerComplaint,
      panel: this.setup.panel.map((p) => ({ id: p.id, name: p.name, background: p.background })),
      recordings: this.recordings,
      lang: this.lang,
      noise: this.noise,
      questions: this.questions,
      current: this.current,
      floorId: this.floorId,
      turn: this.turn,
      transcript: this.transcript,
      planReady: this.planReady,
      ended: this.ended,
      outOfCredits: this.outOfCredits,
    };
  }

  private saveSoon() {
    if (this.saveTimer) return;
    this.saveTimer = setTimeout(() => {
      this.saveTimer = null;
      void this.save();
    }, 1000);
  }

  private async save(ended = false) {
    try {
      await saveInterview({
        id: this.id,
        userId: this.userId,
        role: this.setup.role,
        state: this.snapshot(),
        resumeHandle: this.handle,
        usd: this.usd,
        chargedUsd: this.chargedUsd,
        ended,
      });
    } catch (err) {
      console.warn(`[live ${this.id.slice(0, 8)}] save failed:`, (err as Error).message);
    }
  }

  /** A score out of 100 and readiness, from how each main question ended. */
  result() {
    const support = Boolean(this.setup.customerComplaint);
    const main = this.questions.filter((q) => (support || q.id !== "q0") && q.status !== "planned");
    const points: Record<string, number> = { answered: 100, partly: 60 };
    const score = main.length ? Math.round(main.reduce((n, q) => n + (points[q.status] ?? 0), 0) / main.length) : 0;
    const weakSkills = main
      .filter((q) => q.status !== "answered")
      // A support call has one concern: what went wrong on it is more useful to the lead than "customer support".
      .map((q) => (support && q.note) || q.skill || q.text)
      .filter((s, i, all) => s && all.indexOf(s) === i)
      .slice(0, 3);
    const unanswered = main.filter((q) => q.status === "skipped" || q.status === "to_learn").length;
    const bar = this.assignment?.passScore ?? 75;
    return { score, ready: !this.customerHungUp && score >= bar && main.length >= (support ? this.questions.length : 4) && unanswered === 0, weakSkills };
  }

  /** What the report needs: every question, how it ended, and the conversation. */
  report() {
    return {
      interviewId: this.id,
      recordingParts: this.recordings.length,
      usd: round4(this.usd),
      inr: round2(this.usd * config.prices.usdToInr),
      questions: this.questions
        .filter((q) => q.status !== "planned")
        .map((q) => ({
          id: q.id,
          panelistId: q.panelistId,
          text: q.text,
          skill: q.skill,
          lookingFor: q.lookingFor,
          kind: q.kind ?? "theory",
          status: q.status === "open" ? "unanswered" : q.status,
          hintUsed: q.hintUsed,
          note: q.note,
          delivery: q.delivery ?? "",
        })),
      transcript: this.transcript,
      flags: this.flags,
    };
  }
}

/* ----------------------------------------------------------------- utils -- */

/** How to run a practical question: set it up, play the part, then step out. Empty for theory. */
function practicalRule(q: { kind?: string; task?: string }): string {
  if (q.kind !== "practical" || !q.task) return "";
  return (
    ` This one is practical, so the candidate does it rather than talks about it: ${q.task} ` +
    "Set it up in one line, then run it. In a role-play, stay in character for two or three exchanges until they've " +
    "handled it, then step out with a short \"okay\". Give any numbers exactly and let them work it out loud. Don't solve it for them."
  );
}

function fallbackPlan(leadId: string): PlannedQuestion[] {
  const q = (text: string, skill: string, hint: string): PlannedQuestion => ({
    panelistId: leadId,
    text,
    skill,
    lookingFor: "A specific, honest answer with one real example.",
    hint,
    boardKind: "none",
    board: "",
  });
  return [
    q("Why do you want this job?", "motivation", "Think of one thing about this work you'd enjoy, and say why."),
    q("Tell me about a time you solved a problem for someone.", "problem solving", "Pick one small moment: what was wrong, what you did, how it ended."),
    q("What will you do in your first month in this role?", "readiness", "Think about learning the work, the people, and one early result."),
  ];
}

const words = (s: string) =>
  s
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s]/gu, " ")
    .split(/\s+/)
    .filter((w) => w.length > 1);

/** Share of the heard words that were also in what the panel said. */
export function overlap(said: string, heard: string): number {
  const h = words(heard);
  if (h.length < 3) return 0;
  const s = new Set(words(said));
  return h.filter((w) => s.has(w)).length / h.length;
}

const round2 = (n: number) => Math.round(n * 100) / 100;
const round4 = (n: number) => Math.round(n * 10_000) / 10_000;

/** Refuses a live interview the account can't pay for. */
export async function canStart(userId: string): Promise<boolean> {
  const u = await getUser(userId);
  return Boolean(u && u.balanceMilli > 0);
}
