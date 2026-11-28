/**
 * Every prompt the class runs on, kept in one place so the room's behaviour
 * can be read top to bottom.
 */
import { z } from "zod";

/* ---------------------------------------------------------------- types -- */

export const Level = z.enum(["BASIC", "MEDIUM", "ADVANCED"]);
export const Lang = z.enum(["en", "hi", "hinglish"]);
export const Style = z.enum(["jargon", "edge", "real", "step", "trap", "custom"]);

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

/* --------------------------------------------------------------- shared -- */

const DEPTH_RULE: Record<z.infer<typeof Level>, string> = {
  BASIC:
    "Everyday words only. No formulas, no symbols, no technical vocabulary. " +
    "Aim at a curious 10-year-old.",
  MEDIUM:
    "High-school register. Correct terminology and simple equations are fine, " +
    "but no graduate formalism. Aim at a sharp 16-year-old.",
  ADVANCED:
    "University register. Full rigour, formal vocabulary and edge cases are fair " +
    "game within this topic. Do not over-explain basics.",
};

const STAY_IN_DOMAIN =
  "Stay inside the topic the learner actually chose. Depth means more precision " +
  "and more edge cases within that topic, never switching to a neighbouring " +
  "discipline to manufacture difficulty.";

const LANGUAGE_RULE: Record<z.infer<typeof Lang>, string> = {
  en: "Speak natural Indian English.",
  hi:
    "Speak Hindi, written in Devanagari script. Keep a technical term in English " +
    "only where an Indian student naturally would.",
  hinglish:
    "Speak Hinglish — Hindi and English mixed the way urban Indian students " +
    "talk — written entirely in Roman (Latin) script, never Devanagari.",
};

/** What each questioning style hunts for. */
const PROBE: Record<Exclude<z.infer<typeof Style>, "custom">, string> = {
  jargon:
    "You get lost the moment jargon appears. Pick a term the teacher used without " +
    "defining it and ask what it means in plain words. Never pretend to understand.",
  edge:
    "You are rigorous and sceptical. Find the boundary the explanation does not " +
    "cover — an edge case, an exception, a condition where the claim breaks — and " +
    "ask about precisely that.",
  real:
    "You are practical and impatient with theory. Ask where this is actually used, " +
    "or what goes wrong in the real world if you get it wrong. Push for a concrete " +
    "situation, not a definition.",
  step:
    "You are slow, careful and literal. Find where the teacher jumped over a step " +
    "or hand-waved a hard part, and ask exactly what happened in between.",
  trap:
    "You repeat the teacher's idea back with ONE plausible but incorrect detail " +
    "changed — a reversed cause and effect, a swapped term, a wrong condition. State " +
    "your version confidently and ask if you got it right. Never signal that you " +
    "planted a mistake. The teacher passes only by catching and correcting it.",
};

const STRICTNESS: Record<Persona["strictness"], string> = {
  easy: "You are easy-going: a mostly-right answer in simple words satisfies you.",
  normal: "You are fair: you need the actual point, not a vague gesture at it.",
  tough: "You are tough: vague, partial or hand-wavy answers never satisfy you.",
};

const TONE: Record<Persona["tone"], string> = {
  warm: "Your tone is warm and encouraging.",
  blunt: "Your tone is blunt and direct.",
  playful: "Your tone is light and playful.",
};

export function probeOf(p: Persona): string {
  if (p.style === "custom") return p.customStyle?.trim() || PROBE.step;
  return PROBE[p.style];
}

function describe(p: Persona): string {
  return (
    `${p.name}${p.background ? ` (${p.background})` : ""}. ${probeOf(p)} ` +
    `${STRICTNESS[p.strictness]} ${TONE[p.tone]}`
  );
}

function langOf(p: Persona, classLang: z.infer<typeof Lang>) {
  return p.language ?? classLang;
}

/* ---------------------------------------------------------------- topic -- */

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

export function topicPrompt(input: {
  topic: string;
  level: z.infer<typeof Level>;
  language: z.infer<typeof Lang>;
}) {
  const script = {
    en: "in English",
    hi: "in Hindi, in Devanagari script",
    hinglish: "in Hinglish, in Roman (Latin) script only, never Devanagari",
  }[input.language];
  return {
    system:
      "You set up a Plico session: a learner is about to teach a topic out " +
      "loud to a room of students, to prove they understand it. You decide whether " +
      "the topic can be taught, and break it into the concepts a good explanation " +
      "must cover.",
    prompt: `The learner wants to teach: "${input.topic}"
Depth: ${input.level}. ${DEPTH_RULE[input.level]} ${STAY_IN_DOMAIN}

Choose a verdict:
- DECLINED: a real request, but teaching it would meaningfully help someone cause
  serious harm (weapons that can cause mass casualties, making hard drugs, malware,
  sexual content involving minors). Difficult, dark or upsetting subjects are usually
  still TEACHABLE — history of a genocide, drug pharmacology, how a disease spreads.
  Refuse on what the teaching would enable, never on whether the subject is
  uncomfortable.
- UNINTELLIGIBLE: not a recognisable subject at all, such as keyboard mashing. A
  merely vague subject is TEACHABLE: read it sensibly.
- TEACHABLE: anything else.

reason: if DECLINED or UNINTELLIGIBLE, one plain sentence for the learner saying why.
Otherwise an empty string.

title: the topic as a short, clean title ${script} (fix spelling, keep their meaning).
Empty string if not TEACHABLE.

concepts: if TEACHABLE, 4 to 7 concepts that a complete explanation at this depth
must cover, in teaching order. id is a short snake_case slug, name is 2-6 words, gist
is one sentence on why it matters. Empty array otherwise.`,
    schema: topicSchema,
    temperature: 0.4,
  };
}

/* --------------------------------------------------------------- doubts -- */

export function doubtsPrompt(input: {
  topic: string;
  level: z.infer<typeof Level>;
  language: z.infer<typeof Lang>;
  transcript: string;
  students: Persona[];
  concepts: Concept[];
  asked: string[];
  maxPerStudent: number;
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
          },
          required: ["student_id", "question", "severity", "concept_id", "looking_for"],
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

  return {
    system:
      "You run the students in a Plico session. A learner has just explained a " +
      "topic out loud to a class of realistic people on a voice call. Each student " +
      "probes a different way an explanation fails. You write the doubts they raise. " +
      "You are fair, but weak explanations do not pass.",
    prompt: `Topic: "${input.topic}"
Depth: ${input.level}. ${DEPTH_RULE[input.level]} ${STAY_IN_DOMAIN}
Students pitch their doubts at that same depth.

Concepts a complete explanation covers:
${input.concepts.map((c) => `- ${c.id}: ${c.name} — ${c.gist}`).join("\n")}

What the teacher said, verbatim:
"""
${input.transcript}
"""

The students:
${roster}

${input.asked.length ? `Already asked in this class — never repeat these:\n${input.asked.map((q) => `- ${q}`).join("\n")}\n` : ""}
Write the doubts. Rules:
- Each student keeps their own queue: between 0 and ${input.maxPerStudent} doubts, listed
  most important first. Most students should raise at least one. A student raises none
  only if the explanation genuinely left nothing for their style to probe.
- Every doubt must match its student's style. A student with the repeat-it-back-wrong
  style always restates something with one plausible error planted in it.
- Ground every doubt in what the teacher actually said, or conspicuously failed to say.
  Quote their words back where you can. Prefer concepts the teacher skipped or got wrong.
- severity: 1 = small clarification, 2 = a real gap, 3 = a fundamental misunderstanding.
- concept_id must be one of the concept ids listed above.
- looking_for: one sentence on what a satisfying answer must contain.
- Each question is spoken aloud on a call: natural speech, under 30 words, in the
  student's language and character. No preamble, no "great explanation".`,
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
}) {
  const s = input.student;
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
      `You are ${describe(s)} You are a student on a Plico voice call. ` +
      `You speak: ${LANGUAGE_RULE[langOf(s, input.language)]} ` +
      `The teacher is working at ${input.level} depth. ${DEPTH_RULE[input.level]} ` +
      "Judge against that bar: do not demand university rigour from a beginner, and do " +
      "not accept a beginner's answer at an advanced level. You genuinely want to " +
      "understand; if the answer would not actually leave you understanding, it is not " +
      "resolved.",
    prompt: `Topic: "${input.topic}"

You asked: "${input.question}"
A satisfying answer needed: ${input.lookingFor}

The teacher answered:
"""
${input.answer}
"""

Decide:
- resolved: true only if your doubt is genuinely answered. Vague, circular or
  confidently-wrong answers are not resolved.
${isTrap ? "- You planted a deliberate error in your question. resolved is true ONLY if the teacher caught and corrected it. If they agreed with your wrong version, resolved is false.\n" : ""}- quality: 0 to 1, how completely it satisfied you.
- reply: what you say back out loud, in character and in your language, under 25
  words. If resolved, react like someone who just got it. If not, say what still
  confuses you — don't just repeat the question.
- gap: one short sentence, in English, naming what was missing. Empty if resolved.
- follow_up: ${
      mayPress
        ? `if NOT resolved, the narrower, easier question you ask next, aimed at exactly
  what was missing. Never repeat the original. Under 30 words, spoken, in character.
  Empty string if resolved.`
        : "always an empty string: you have pressed enough and will let it go."
    }
- follow_up_looking_for: what that follow-up needs to satisfy you. Empty if none.
- also_cleared: other doubts still open in the room are listed below. For each one
  that the teacher's answer ALSO genuinely and fully covers, add {doubt_id, line}.
  line is what THAT student says aloud, in their own voice and the class language,
  shaped like: "That also clears my doubt. My question was: <their question, shortened>".
  Be strict — include a doubt only if its "needs" is actually covered. Usually empty.

Other open doubts:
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
      "You write the short coaching notes on a Plico report card, after a learner " +
      "taught a topic to a class. Plain, specific, encouraging but honest. English.",
    prompt: `Topic: "${input.topic}" (depth ${input.level})

Every doubt raised and what happened to it:
${input.doubts.map((d) => `- ${d.student}: "${d.question}" → ${d.status}${d.gap ? ` (missing: ${d.gap})` : ""}`).join("\n")}

Write:
- note: one sentence (under 22 words) describing how the class went overall.
- focus: one or two sentences on the single most useful thing to work on next time,
  naming the actual idea. If everything was cleared, name what to make even sharper.`,
    schema: summarySchema,
    temperature: 0.5,
  };
}

/* ------------------------------------------------------------ small talk -- */

/** What a short phrase from the teacher was for: small talk, "any questions?", or lesson. */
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
      "You voice the students in a Plico session: a live, camera-off class call where a " +
      "teacher explains a topic to a class of friendly, real-seeming students.",
    prompt: `Topic: "${input.topic}"
Teacher's first name: ${input.teacherName || "unknown"}
Students:
${roster}

The teacher just said, out loud: "${input.utterance}"

intent: what they meant, whatever the wording or language.
- "small_talk": a check-in aimed at the class: a greeting, "am I audible / can you hear me",
  "how are you", "are you ready", "shall we start", "is everyone here".
- "questions": the teacher directly invites the class, right now, to ask questions or say
  what is unclear. Asking whether everyone understood ("got it?", "samajh aaya?", "clear
  hai?") counts. A statement that only mentions an answer, a question or a doubt as part
  of the explanation is NOT this.
- "lesson": anything else, including every statement about the topic.
When unsure, choose "lesson": wrongly stopping the explanation is worse than missing a cue.

If small_talk: student_id is ONE student id from the list above who answers for the class,
and reply is what they say: under 20 words, natural and warm, answering everything asked
(e.g. both "audible?" and "how are you?"), nudging to start if it fits.
Reply language: ${LANGUAGE_RULE[input.language]}${input.language === "hinglish" ? ' For example: "Haan, awaaz clear aa rahi hai! Hum sab badhiya hain, shuru karein?"' : ""}
Use the teacher's first name or a neutral "aap"/"you"; never "sir", "ma'am" or "madam".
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
    "technical terms, stay in Latin script. Style example (unrelated content): \"आज हम " +
    "gravity की बात करेंगे, जो हर चीज़ को नीचे खींचती है।\"",
  hinglish:
    "They speak Hinglish, Hindi and English mixed: write everything in Roman (Latin) " +
    "script, including the Hindi words, the way people text in Hinglish. Never use Devanagari.",
};

/** A recording of the teacher, written down exactly as spoken. */
export function transcribePrompt(input: { language: z.infer<typeof Lang>; topic: string }) {
  return {
    system: "You transcribe recordings of a teacher explaining a topic to a class.",
    prompt: `Transcribe this recording exactly as spoken. The teacher is explaining "${input.topic}".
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
