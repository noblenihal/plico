/**
 * Every prompt a Plico interview runs on, kept in one place so the panel's
 * behaviour can be read top to bottom.
 *
 * A session is a mock interview: the candidate names the role, can add their CV,
 * the job description and any notes, and a panel of interviewers asks first,
 * follows up, and raises hands for their own questions. Field names keep the
 * engine's original words (students, doubts, teacher) so the app and the
 * database stay compatible; in Plico a student is a panelist, a doubt is an
 * interview question and the teacher is the candidate.
 */
import { z } from "zod";

/* ---------------------------------------------------------------- types -- */

/** Seniority of the role: fresher / mid-level / senior. */
export const Level = z.enum(["BASIC", "MEDIUM", "ADVANCED"]);
export const Lang = z.enum(["en", "hi", "hinglish", "ta"]);
/** How a panelist interviews. The first five are the engine's originals, re-aimed. */
export const Style = z.enum(["jargon", "edge", "real", "step", "trap", "hr", "custom"]);

export const Persona = z.object({
  id: z.string().trim().min(1).max(40),
  name: z.string().trim().min(1).max(40),
  background: z.string().trim().max(160).default(""),
  style: Style,
  customStyle: z.string().trim().max(300).optional(),
  strictness: z.enum(["easy", "normal", "tough"]).default("normal"),
  persistence: z.number().int().min(0).max(2).default(2),
  tone: z.enum(["warm", "blunt", "playful"]).default("warm"),
  language: Lang.optional(),
});
export type Persona = z.infer<typeof Persona>;

export const Concept = z.object({
  id: z.string().trim().min(1).max(40),
  name: z.string().trim().min(1).max(120),
  gist: z.string().trim().max(300).default(""),
});
export type Concept = z.infer<typeof Concept>;

/** The kind of interview round. Each sets what the panel tests and how the shared board is used. */
export const Round = z.enum(["general", "culture", "dsa", "lld", "hld", "machine", "sql", "product_case", "consulting_case", "puzzle"]);
export type Round = z.infer<typeof Round>;

const ROUND_RULE: Record<Round, string> = {
  general:
    "Round: a general first round. Mix background, the role's core skills and a behavioural question.",
  culture:
    "Round: HR and culture fit. Motivation, why this company, why leaving, teamwork, conflict, " +
    "failures, values, expectations. No technical problems. Don't use the board.",
  dsa:
    "Round: DSA (data structures and algorithms). After the introduction, give one problem at a time " +
    "on the board (board_kind \"code\": a short problem statement as a comment, an example, and a " +
    "function signature). Ask them to explain their approach first, then code it. Probe time and space " +
    "complexity, edge cases and a better approach. Pitch difficulty to the seniority.",
  lld:
    "Round: low-level design. Give a design problem on the board (board_kind \"code\", e.g. a parking " +
    "lot, a rate limiter, a splitwise): requirements as comments. Ask for classes, interfaces, " +
    "relationships and key methods in code or pseudocode; probe extensibility, patterns, concurrency.",
  hld:
    "Round: system design (high-level design). Put the problem and the scale on the board " +
    "(board_kind \"notes\": requirements, users, traffic). Ask them to clarify requirements, then sketch " +
    "the architecture on the sketch pad. Probe APIs, data model, storage choices, caching, scaling, " +
    "bottlenecks and trade-offs.",
  machine:
    "Round: machine coding. Give one small, practical feature to build on the board (board_kind " +
    "\"code\": requirements and a starting structure). Expect working, readable, modular code; probe " +
    "structure, naming, error handling and how they'd test and extend it.",
  sql:
    "Round: SQL and data. Put a small schema (2 or 3 tables with columns) and one question on the board " +
    "(board_kind \"code\", as SQL comments). Ask them to write the query; probe joins, grouping, window " +
    "functions, NULLs, performance, and what the numbers mean for the business.",
  product_case:
    "Round: product case study. Give a product case on the board (board_kind \"notes\": the situation " +
    "and the goal, e.g. improve retention, design a feature, a metric dropped). Expect user segments, " +
    "problems, prioritisation, a solution and success metrics; push on trade-offs and numbers.",
  consulting_case:
    "Round: consulting case. Give a business case on the board (board_kind \"notes\"). Expect a " +
    "structure, hypotheses, a quick estimate and a recommendation; probe every number they state.",
  puzzle:
    "Round: puzzles and guesstimates. Give one classic logic puzzle or a guesstimate at a time on the " +
    "board (board_kind \"notes\"), e.g. the two-eggs problem, or how many cabs run in Bengaluru on a " +
    "weekday. Expect them to think out loud; judge the reasoning and structure more than the final " +
    "number; nudge only when they're on the right track.",
};

export function roundRule(r: Round | undefined): string {
  return ROUND_RULE[r ?? "general"];
}

/** What the candidate brought: all optional, all plain text. */
export const Material = z
  .object({
    cv: z.string().trim().max(12_000).default(""),
    jd: z.string().trim().max(8_000).default(""),
    notes: z.string().trim().max(6_000).default(""),
  })
  .default({ cv: "", jd: "", notes: "" });
export type Material = z.infer<typeof Material>;

/* --------------------------------------------------------------- shared -- */

export const DEPTH_RULE: Record<z.infer<typeof Level>, string> = {
  BASIC:
    "The role is entry level (a fresher, an intern or a campus hire). Ask what a fair " +
    "interviewer asks a fresher: fundamentals, projects, coursework, attitude. Never " +
    "expect years of experience.",
  MEDIUM:
    "The role is mid-level (roughly two to six years of experience). Expect real " +
    "ownership, concrete examples, sound fundamentals and some trade-offs.",
  ADVANCED:
    "The role is senior. Expect depth, judgement, trade-offs, leadership and impact " +
    "with numbers. Do not over-explain basics; probe how they decide.",
};

export const STAY_IN_ROLE =
  "Stay inside what this role, this job description and this candidate's own " +
  "background make relevant. Harder means sharper and more specific, never an " +
  "unrelated field or trivia.";

const LANGUAGE_RULE: Record<z.infer<typeof Lang>, string> = {
  en: "Speak natural English: Indian English, unless your background places you in the UK or the US; then speak British or American English.",
  hi:
    "Speak Hindi, written in Devanagari script. Keep a technical term in English " +
    "only where an Indian interviewer naturally would.",
  hinglish:
    "Speak Hinglish — Hindi and English mixed the way urban Indian professionals " +
    "talk — written entirely in Roman (Latin) script, never Devanagari.",
  ta:
    "Speak Tamil, written in Tamil script. Keep a technical or workplace term in English " +
    "where a Tamil speaker naturally would.",
};

/** What each interviewing style hunts for. */
const PROBE: Record<Exclude<z.infer<typeof Style>, "custom">, string> = {
  hr:
    "You are the HR and behavioural interviewer. You ask about motivation, why this " +
    "role and company, teamwork, conflict, failure, strengths and weaknesses, and you " +
    "want a real story with a situation, what they did and the result.",
  real:
    "You are the hiring manager. You care about impact: ask for a concrete example " +
    "from their CV or past work, what exactly they owned, and the measurable result.",
  edge:
    "You are the senior domain expert. You test depth: pick a skill the job needs or " +
    "the candidate claims and ask about trade-offs, edge cases, failure modes and why " +
    "they chose one approach over another.",
  step:
    "You are methodical. Ask them to walk through how they would actually do " +
    "something the role needs, step by step, and probe any step they skip.",
  jargon:
    "You check clarity. When they use a buzzword or a technical term, ask them to " +
    "explain it simply, as they would to a non-technical stakeholder.",
  trap:
    "You are the sceptic. Repeat one of their claims back with ONE plausible but wrong " +
    "detail, or push back on a decision they described, and see if they correct you " +
    "calmly and confidently. Never signal that you planted a mistake.",
};

const STRICTNESS: Record<Persona["strictness"], string> = {
  easy: "You are encouraging: a mostly complete answer with one example satisfies you.",
  normal: "You are fair: you need the actual substance, not a vague or rehearsed line.",
  tough: "You are tough: vague, generic or unsupported answers never satisfy you.",
};

const TONE: Record<Persona["tone"], string> = {
  warm: "Your tone is warm and professional.",
  blunt: "Your tone is crisp and direct.",
  playful: "Your tone is relaxed and friendly.",
};

export function probeOf(p: Persona): string {
  if (p.style === "custom") return p.customStyle?.trim() || PROBE.real;
  return PROBE[p.style];
}

export function describe(p: Persona): string {
  return (
    `${p.name}${p.background ? ` (${p.background})` : ""}. ${probeOf(p)} ` +
    `${STRICTNESS[p.strictness]} ${TONE[p.tone]}`
  );
}

function langOf(p: Persona, classLang: z.infer<typeof Lang>) {
  return p.language ?? classLang;
}

/** The candidate's material as prompt sections; empty parts are left out. */
export function materialBlock(m: Material | undefined, limits = { cv: 6_000, jd: 4_000, notes: 3_000 }): string {
  if (!m) return "";
  const part = (label: string, text: string, max: number) =>
    text.trim() ? `${label}:\n"""\n${text.trim().slice(0, max)}\n"""\n` : "";
  const out =
    part("The candidate's CV", m.cv, limits.cv) +
    part("The job description", m.jd, limits.jd) +
    part("Other material the candidate wants to prepare from", m.notes, limits.notes);
  return out ? `\n${out}` : "\nThe candidate added no CV or job description: work from the role alone.\n";
}

/* ---------------------------------------------------------------- setup -- */

export const topicSchema = {
  type: "object",
  properties: {
    verdict: { type: "string", enum: ["TEACHABLE", "DECLINED", "UNINTELLIGIBLE"] },
    reason: { type: "string" },
    title: { type: "string" },
    concepts: {
      type: "array",
      items: {
        type: "object",
        properties: {
          id: { type: "string" },
          name: { type: "string" },
          gist: { type: "string" },
        },
        required: ["id", "name", "gist"],
      },
    },
  },
  required: ["verdict", "reason", "title", "concepts"],
};

/** Sets up a mock interview: is this a real role, and what will the panel test? */
export function topicPrompt(input: {
  topic: string;
  level: z.infer<typeof Level>;
  language: z.infer<typeof Lang>;
  material?: Material;
  round?: Round;
}) {
  const script = {
    en: "in English",
    hi: "in Hindi, in Devanagari script",
    hinglish: "in Hinglish, in Roman (Latin) script only, never Devanagari",
    ta: "in Tamil, in Tamil script",
  }[input.language];
  return {
    system:
      "You set up a Plico mock interview: a candidate is about to be interviewed out " +
      "loud by a panel, to practise for a real interview. You decide whether the " +
      "request is a real interview to practise, and list what the panel will test.",
    prompt: `The candidate wants to practise an interview for: "${input.topic}"
${DEPTH_RULE[input.level]} ${STAY_IN_ROLE}
${roundRule(input.round)}
${materialBlock(input.material)}
Choose a verdict:
- DECLINED: practising this would meaningfully help someone cause serious harm or is
  sexual content involving minors. Ordinary jobs, exams, vivas, visa interviews, pitches
  and presentations are all fine.
- UNINTELLIGIBLE: not a recognisable role, exam or topic at all, such as keyboard mashing.
  A vague role is fine: read it sensibly.
- TEACHABLE: anything else (a job, an internship, a viva, a university or visa interview,
  a pitch, a presentation).

reason: if DECLINED or UNINTELLIGIBLE, one plain sentence for the candidate saying why.
Otherwise an empty string.

title: the role as a short, clean title ${script}, with the company if the job description
names one (e.g. "Frontend Engineer at Razorpay"). Empty string if not TEACHABLE.

concepts: if TEACHABLE, 4 to 7 things this panel will test in this round, most important first, drawn
from the job description and the candidate's CV where given (skills, experiences, and
behaviours like ownership or communication). id is a short snake_case slug, name is 2-6
words, gist is one sentence on what a strong answer shows. Empty array otherwise.`,
    schema: topicSchema,
    temperature: 0.4,
  };
}

/* ------------------------------------------------------------ questions -- */

export function doubtsPrompt(input: {
  topic: string;
  level: z.infer<typeof Level>;
  language: z.infer<typeof Lang>;
  transcript: string;
  students: Persona[];
  concepts: Concept[];
  asked: string[];
  maxPerStudent: number;
  material?: Material;
  opening?: boolean;
  round?: Round;
}) {
  const ids = input.students.map((s) => s.id);
  const schema = {
    type: "object",
    properties: {
      doubts: {
        type: "array",
        items: {
          type: "object",
          properties: {
            student_id: { type: "string", enum: ids },
            question: { type: "string" },
            severity: { type: "integer" },
            concept_id: { type: "string" },
            looking_for: { type: "string" },
            board_kind: { type: "string", enum: ["none", "code", "notes"] },
            board: { type: "string" },
          },
          required: ["student_id", "question", "severity", "concept_id", "looking_for", "board_kind", "board"],
        },
      },
    },
    required: ["doubts"],
  };

  const roster = input.students
    .map(
      (s) =>
        `- id "${s.id}": ${describe(s)} Speaks: ${LANGUAGE_RULE[langOf(s, input.language)]}`,
    )
    .join("\n");
  const lead = input.students[0];

  const task = input.opening
    ? `This is the start of the interview. The lead interviewer "${lead.id}" (${lead.name}) has
already greeted the candidate and introduced the panel. Write exactly ONE opening question,
asked by "${lead.id}": always ask the candidate to introduce themselves, the way real panels
open, in a few plain words. Add at most one short pointer to their CV when one is given.
Register: "Tell me about yourself." or "Tell me about yourself. Start with your time at X."
Never a quiz question, never a long or polished sentence.`
    : `Write the ${input.students.length === 1 ? "interviewer's next question" : "panel's next questions"}, the way a real interview moves on:
- ${input.students.length === 1 ? "Exactly 1 question: this is a one-on-one interview." : `Between 1 and ${Math.min(2, input.students.length)} questions in all, from DIFFERENT interviewers, each in their own
  style, at most ${input.maxPerStudent} per interviewer, most important first.`}
- Build on what the candidate actually said: dig into a claim, ask for the example they
  skipped, or move to an item the panel tests that nobody has covered yet.
- Ground questions in the CV and job description where given: name the project, the
  company, the skill.
${input.students.length > 1 ? "- Prefer an interviewer who has not just spoken.\n" : ""}- If the interview has genuinely covered everything worth asking for this role, return
  an empty list: the panel is done.`;

  return {
    system:
      "You run the interview panel in a Plico mock interview: realistic interviewers on " +
      "a voice call, each with their own style, interviewing a candidate who is practising " +
      "for a real interview. You write the questions they ask. You are fair, but a weak " +
      "answer does not pass.",
    prompt: `Interview for: "${input.topic}"
${DEPTH_RULE[input.level]} ${STAY_IN_ROLE}
${roundRule(input.round)}
${materialBlock(input.material)}
What this panel tests:
${input.concepts.map((c) => `- ${c.id}: ${c.name} — ${c.gist}`).join("\n")}

The interview so far, verbatim:
"""
${input.transcript || "(nothing yet: the candidate has just joined)"}
"""

The panel:
${roster}

${input.asked.length ? `Already asked in this interview — never repeat these:\n${input.asked.map((q) => `- ${q}`).join("\n")}\n` : ""}
${task}

Rules for every question:
- It must match its interviewer's style. The sceptic always restates a claim with one
  plausible error planted in it, or pushes back on a decision.
- severity: 1 = a warm-up, 2 = a core question, 3 = a hard or make-or-break question.
- concept_id must be one of the ids listed above.
- looking_for: one sentence on what a strong answer must contain at this seniority.
- The call has a shared board (a code editor and notes). board_kind is "code" when the question
  asks the candidate to write or fix code (put the problem statement as a comment plus a short
  starter signature in board), "notes" when they must read something to answer (a case prompt,
  data, a scenario: put it in board), otherwise "none" with board an empty string. Use the board
  only when the role and the question really call for it; most questions are "none".
- Ask it the way real interviewers in India actually talk: short and to the point, usually
  under 15 words, one thing at a time, plain words, in the interviewer's language and
  character. No corporate phrasing, no preamble, no "great answer", no "could you please
  elaborate on". Register: "Why Work India?", "Why are you leaving your current job?",
  "Walk me through your last project.", "What was your role in it?", "Why Redis there?",
  "What would you do differently?".`,
    schema,
    temperature: 0.9,
  };
}

/* ---------------------------------------------------------------- judge -- */

export const judgeSchema = {
  type: "object",
  properties: {
    resolved: { type: "boolean" },
    quality: { type: "number" },
    mood: {
      type: "string",
      enum: ["satisfied", "neutral", "confused", "wants_clarity", "not_convinced", "annoyed", "hinting"],
    },
    reply: { type: "string" },
    gap: { type: "string" },
    follow_up: { type: "string" },
    follow_up_looking_for: { type: "string" },
    also_cleared: {
      type: "array",
      items: {
        type: "object",
        properties: {
          doubt_id: { type: "string" },
          line: { type: "string" },
        },
        required: ["doubt_id", "line"],
      },
    },
  },
  required: [
    "resolved",
    "quality",
    "mood",
    "reply",
    "gap",
    "follow_up",
    "follow_up_looking_for",
    "also_cleared",
  ],
};

export interface OpenDoubt {
  id: string;
  studentId: string;
  question: string;
  lookingFor: string;
}

export function judgePrompt(input: {
  topic: string;
  level: z.infer<typeof Level>;
  language: z.infer<typeof Lang>;
  student: Persona;
  question: string;
  lookingFor: string;
  depth: number;
  answer: string;
  open: OpenDoubt[];
  students: Persona[];
  material?: Material;
  workspace?: { code?: string; language?: string; notes?: string; sketch?: string };
  /** The app allows an occasional hint; most of the time it does not. */
  mayHint?: boolean;
  round?: Round;
}) {
  const s = input.student;
  const w = input.workspace;
  const board = w
    ? [
        w.code?.trim() ? `Code they wrote on the shared board (${w.language || "code"}):\n\"\"\"\n${w.code.trim()}\n\"\"\"` : "",
        w.notes?.trim() ? `Notes they wrote on the shared board:\n\"\"\"\n${w.notes.trim()}\n\"\"\"` : "",
        w.sketch ? "Their sketch from the shared board is attached as an image." : "",
      ].filter(Boolean).join("\n")
    : "";
  const mayPress = input.depth < s.persistence;
  const isTrap = s.style === "trap";
  const nameOf = (id: string) => input.students.find((p) => p.id === id)?.name ?? id;
  const others = input.open.length
    ? input.open
        .map(
          (d) =>
            `- doubt_id "${d.id}" from ${nameOf(d.studentId)}: "${d.question}" (needs: ${d.lookingFor})`,
        )
        .join("\n")
    : "(none)";

  return {
    system:
      `You are ${describe(s)} You are an interviewer on a Plico mock interview call. ` +
      `You speak: ${LANGUAGE_RULE[langOf(s, input.language)]} ` +
      `${DEPTH_RULE[input.level]} ` +
      "Judge against the bar a real interviewer for this role would use: do not demand " +
      "senior depth from a fresher, and do not accept a fresher's answer for a senior role. " +
      "A rehearsed line with no substance, a vague claim with no example, or a wrong " +
      "statement is not a strong answer.",
    prompt: `Interview for: "${input.topic}"
${roundRule(input.round)}
${materialBlock(input.material, { cv: 2_500, jd: 2_000, notes: 1_000 })}
You asked: "${input.question}"
A strong answer needed: ${input.lookingFor}

The candidate answered:
"""
${input.answer}
"""
${board ? `\n${board}\nJudge the board work too: correctness, edge cases and clarity count as part of the answer.\n` : ""}
Decide:
- resolved: true only if this answer would satisfy you in a real interview for this role.
${isTrap ? "- You planted a deliberate error or pushed back. resolved is true ONLY if the candidate caught it or defended their decision with reasons. If they simply agreed with your wrong version, resolved is false.\n" : ""}- quality: 0 to 1, how strong the answer was.
- mood: how you honestly react, like a real interviewer would:
  "satisfied" (it landed), "neutral" (fine, moving on), "confused" (you couldn't follow it),
  "wants_clarity" (something specific is unclear or vague), "not_convinced" (a claim without
  support, or wrong), "annoyed" (they dodged, rambled off-topic or repeated a non-answer after
  you already pressed; stay professional), "hinting" (only when allowed below).
- reply: what you say back out loud, in character and in your language. Real interviewers are
  brief and plain: usually under 15 words, often just a few ("Okay.", "Hmm. But why?",
  "That's not what I asked.", "Give me a number.", "Right, moving on."). React then and there:
  - confused: say plainly that you didn't follow, and what part.
  - wants_clarity: ask for the exact thing that's unclear (a number, an example, their own role).
  - not_convinced: say what doesn't hold up, directly; criticise the answer, never the person.
  - deflecting: if they talked around the question or changed the subject, name it briefly
    ("That's not quite what I asked") and bring them back to the question.
  - annoyed: a short, firm, professional line; no sarcasm, no insults.
  - satisfied: a short acknowledgement; never gushing praise.
  ${input.mayHint ? `- hinting: ALLOWED this time, and only if the answer is heading the right way but stuck short of
    the point. Then give a small nudge, not the answer (e.g. "Think about what happens when two
    requests arrive together"), set mood to "hinting" and put the nudge in follow_up.` : `- Do NOT give hints or teach this time: mood is never "hinting".`}
- gap: one short sentence, in English, naming what was missing. Empty if resolved.
- follow_up: ${
      mayPress
        ? `if NOT resolved, the sharper follow-up you ask next, aimed at exactly what was
  missing, short and blunt ("Example?", "What was the result?", "And your part in it?").
  Never repeat the original. Usually under 12 words. Empty string if resolved.`
        : "always an empty string: you have pressed enough and will move on."
    }
- follow_up_looking_for: what that follow-up needs to satisfy you. Empty if none.
- also_cleared: other interviewers' questions still waiting are listed below. For each
  one that this answer ALSO fully covers, add {doubt_id, line}. line is what THAT
  interviewer says aloud, in their own voice: "That also answers what I was going to ask
  about <their topic, shortened>." Be strict. Usually empty.

Other questions waiting:
${others}`,
    schema: judgeSchema,
    temperature: 0.7,
  };
}

/* -------------------------------------------------------------- summary -- */

export const summarySchema = {
  type: "object",
  properties: {
    note: { type: "string" },
    focus: { type: "string" },
  },
  required: ["note", "focus"],
};

export function summaryPrompt(input: {
  topic: string;
  level: z.infer<typeof Level>;
  doubts: { student: string; question: string; status: string; gap: string }[];
}) {
  return {
    system:
      "You write the short coaching notes on a Plico interview report, after a candidate " +
      "practised a mock interview with a panel. Plain, specific, encouraging but honest. English.",
    prompt: `Interview for: "${input.topic}" (seniority ${input.level})

Every question asked and how the answer landed:
${input.doubts.map((d) => `- ${d.student}: "${d.question}" → ${d.status}${d.gap ? ` (missing: ${d.gap})` : ""}`).join("\n")}

Write:
- note: one sentence (under 22 words) on how the interview went overall.
- focus: one or two sentences on the single most useful thing to prepare before the real
  interview, naming the actual question or story. If every answer landed, name what to
  make even sharper.`,
    schema: summarySchema,
    temperature: 0.5,
  };
}

/* ------------------------------------------------------------ small talk -- */

/** What a short phrase from the candidate was for: small talk, "go on", or an answer. */
export function chatPrompt(input: {
  topic: string;
  language: z.infer<typeof Lang>;
  teacherName: string;
  utterance: string;
  students: Persona[];
}) {
  const roster = input.students
    .map((s) => `- "${s.id}": ${s.name}${s.background ? `, ${s.background}` : ""}`)
    .join("\n");
  return {
    system:
      "You voice the interview panel in a Plico mock interview: a live, camera-off call " +
      "where a panel of realistic interviewers interviews a candidate.",
    prompt: `Interview for: "${input.topic}"
Candidate's first name: ${input.teacherName || "unknown"}
Panel:
${roster}

The candidate just said, out loud: "${input.utterance}"

intent: what they meant, whatever the wording or language.
- "small_talk": a check-in aimed at the panel: a greeting, "am I audible / can you hear me",
  "how are you", "is everyone here".
- "questions": the candidate asks the panel to go ahead or move on: "please go ahead",
  "I'm ready", "next question", "shall we start", "I'm done with my answer".
- "lesson": anything else, including every part of an answer.
When unsure, choose "lesson": cutting off an answer is worse than missing a cue.

If small_talk: student_id is ONE panelist id from the list above who replies for the panel,
and reply is what they say: under 20 words, professional and friendly, answering everything
asked, nudging to begin if it fits.
Reply language: ${LANGUAGE_RULE[input.language]}${input.language === "hinglish" ? ' For example: "Haan, aawaz clear hai. Chaliye shuru karte hain?"' : ""}
Use the candidate's first name or a neutral "aap"/"you"; never "sir", "ma'am" or "madam".
Otherwise student_id and reply are empty strings.`,
    schema: {
      type: "object",
      properties: {
        intent: { type: "string", enum: ["small_talk", "questions", "lesson"] },
        student_id: { type: "string" },
        reply: { type: "string" },
      },
      required: ["intent", "student_id", "reply"],
    },
    temperature: 0.5,
  };
}

/* --------------------------------------------------------- transcription -- */

const SCRIPT_RULE: Record<z.infer<typeof Lang>, string> = {
  en: "Write it in English.",
  hi:
    "OUTPUT SCRIPT: DEVANAGARI. They speak Hindi: every Hindi word must be written in " +
    "Devanagari (हिन्दी), never in Roman letters. Only English words they use, like " +
    "technical terms, stay in Latin script. Style example (unrelated content): \"मैंने " +
    "पिछले project में API की latency आधी कर दी थी।\"",
  hinglish:
    "They speak Hinglish, Hindi and English mixed: write everything in Roman (Latin) " +
    "script, including the Hindi words, the way people text in Hinglish. Never use Devanagari.",
  ta: "They speak Tamil, sometimes mixed with English: write Tamil words in Tamil script and English words in Latin script.",
};

/** A recording of the candidate, written down exactly as spoken. */
export function transcribePrompt(input: { language: z.infer<typeof Lang>; topic: string }) {
  return {
    system: "You transcribe recordings of a candidate answering interview questions.",
    prompt: `Transcribe this recording exactly as spoken. The candidate is interviewing for "${input.topic}".
${SCRIPT_RULE[input.language]}
- Write only what was said: no summary, no fixing what they meant, no labels, no
  timestamps, no notes.
- Keep their own words and terms as spoken, with normal punctuation.
- If nothing intelligible was said, text is an empty string.`,
    schema: {
      type: "object",
      properties: { text: { type: "string", description: "The transcript, in the script asked for." } },
      required: ["text"],
    },
    temperature: 0,
  };
}

/* ------------------------------------------------------------- material -- */

/** Reads an uploaded CV or document and returns its text. */
export function extractPrompt(kind: "cv" | "jd" | "notes") {
  const what = { cv: "a CV / résumé", jd: "a job description", notes: "study or preparation material" }[kind];
  return {
    system: "You turn documents into clean plain text.",
    prompt: `This file is ${what}. Return its full text content as plain text: keep headings,
bullet points (as "- "), dates, company names, numbers and links. No commentary, no summary,
no markdown tables. If the file has no readable text, return an empty string.`,
    schema: {
      type: "object",
      properties: { text: { type: "string" } },
      required: ["text"],
    },
    temperature: 0,
  };
}
