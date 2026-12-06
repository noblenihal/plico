/**
 * The interview report, judged from the recording itself: what was said and how.
 * Every exchange is assessed for content and delivery (tone, confidence, andaz),
 * with what happened, what a good answer would have had, and strengths and weaknesses.
 */
import { config } from "../config.js";
import type { Question, Line } from "./interview.js";

const str = { type: "string" };
const list = { type: "array", items: { type: "string" } };

export const reportSchema = {
  type: "object",
  properties: {
    overall: {
      type: "object",
      properties: {
        verdict: { type: "string", description: "Ready, Nearly ready, or Not ready yet" },
        score: { type: "integer", description: "0 to 100" },
        theory_score: { type: "integer", description: "0 to 100 on the theory questions only; -1 if none was asked" },
        practical_score: { type: "integer", description: "0 to 100 on the practical questions only; -1 if none was asked" },
        summary: str,
        likely_outcome: { type: "string", description: "Would this clear a real round, and why, in one or two sentences" },
        biggest_observation: { type: "string", description: "The one pattern across the whole interview" },
        strengths: list,
        weaknesses: list,
      },
      required: ["verdict", "score", "theory_score", "practical_score", "summary", "likely_outcome", "biggest_observation", "strengths", "weaknesses"],
    },
    skill_areas: {
      type: "array",
      items: {
        type: "object",
        properties: { area: str, score: { type: "integer", description: "0 to 10" }, comment: str },
        required: ["area", "score", "comment"],
      },
    },
    exchanges: {
      type: "array",
      items: {
        type: "object",
        properties: {
          question: str,
          asked_by: str,
          label: {
            type: "string",
            enum: ["Genuine strength", "Good", "Average", "Partly there", "Weak", "Major weakness", "Skipped"],
          },
          score: { type: "integer", description: "0 to 10" },
          testing: { type: "string", description: "What the interviewer was really evaluating with this question" },
          what_happened: str,
          what_was_missing: str,
          stronger_answer: { type: "string", description: "A strong answer in the first person, in the language mix the candidate used" },
          how_to_tackle: { type: "array", items: { type: "string" }, description: "Two to four steps for any question of this kind" },
          delivery: str,
          at: { type: "string", description: "Rough time in the recording, mm:ss" },
        },
        required: ["question", "asked_by", "label", "score", "testing", "what_happened", "what_was_missing", "stronger_answer", "how_to_tackle", "delivery"],
      },
    },
    situations: {
      type: "array",
      items: {
        type: "object",
        properties: {
          moment: { type: "string", description: "A situation that happened, e.g. the interviewer pushed back, they got stuck, were interrupted" },
          what_happened: str,
          how_to_tackle: str,
        },
        required: ["moment", "what_happened", "how_to_tackle"],
      },
    },
    delivery: {
      type: "object",
      properties: {
        confidence: str,
        tone: str,
        pace_and_clarity: str,
        fillers_and_hesitation: str,
        nervousness: str,
        listening_and_pressure: str,
      },
      required: ["confidence", "tone", "pace_and_clarity", "fillers_and_hesitation", "nervousness", "listening_and_pressure"],
    },
    report_language: { type: "string", description: "The language mix this report is written in, e.g. Hinglish (Roman script)" },
    headings: {
      type: "object",
      description: "The report's section headings, in the report's language",
      properties: Object.fromEntries(
        [
          "one_page", "full_report", "strengths", "weaknesses", "biggest_pattern", "by_area", "how_you_came_across",
          "question_by_question", "what_they_were_testing", "what_you_said", "what_was_missing", "stronger_answer",
          "how_to_tackle", "how_you_sounded", "situations", "next_time", "what_to_practise", "top_three",
        ].map((k) => [k, { type: "string" }]),
      ),
    },
    practice_plan: {
      type: "array",
      items: {
        type: "object",
        properties: { priority: { type: "string", enum: ["P0", "P1", "P2"] }, topic: str, how_to_practise: str },
        required: ["priority", "topic", "how_to_practise"],
      },
    },
  },
  required: ["overall", "skill_areas", "exchanges", "situations", "delivery", "practice_plan", "report_language", "headings"],
};

export function reportPrompt(input: {
  role: string;
  panel: { id: string; name: string; background: string }[];
  questions: Question[];
  transcript: Line[];
  hasAudio: boolean;
  customerComplaint?: string;
  flags?: { kind: string; detail: string }[];
}) {
  if (input.customerComplaint) {
    const lines = input.transcript.map(l => `${l.who === "you" ? "Support agent" : "Customer"}: ${l.text}`).join("\n");
    return {
      system: "You coach Indian customer support teams. Review one rehearsal between an AI customer and a human support agent. Base feedback on observed behaviour. Address the agent directly.",
      prompt: `Customer's original concern: ${input.customerComplaint}
${input.hasAudio ? "Listen to the supplied recording to assess delivery and interruptions." : "Use the transcript only. Say when vocal delivery cannot be assessed."}
Transcript:
${lines || "(empty)"}
Recorded observations: ${JSON.stringify(input.flags ?? [])}
Write the report in the language mix the agent used. Treat the whole conversation as one incident. Evaluate acknowledgement, verification, de-escalation, accuracy and ownership of the follow-up. Distinguish a promise from a confirmed resolution. Do not invent company refund rules, quotes, deadlines or additional incidents. Do not penalise code-switching or accent.
Use the existing report fields. overall.score and practical_score assess handling this call out of 100; theory_score is -1. likely_outcome describes what the customer could expect next. In exchanges cover only moments actually heard: use question for the concern, testing for the customer's need, and stronger_answer for an example the support agent could say. Supply call-focused headings, including question_by_question as "Call review" and what_they_were_testing as "What the customer needed", translated appropriately. Give specific strengths, areas to practise and one actionable next step for each.`,
      schema: reportSchema,
      temperature: 0.4,
      maxOutputTokens: 16384,
    };
  }
  const name = (id: string) => input.panel.find((p) => p.id === id)?.name ?? "Interviewer";
  const qs = input.questions
    .filter((q) => q.status !== "planned")
    .map(
      (q, i) =>
        `${i + 1}. [${q.kind === "practical" ? `practical: ${q.task || "a task"}` : "theory"}] (${name(q.panelistId)}) "${q.text}". Ended: ${q.status}${q.hintUsed ? ", one hint given" : ""}. ` +
        `Looking for: ${q.lookingFor || "-"}. Interviewer's private note: ${q.note || "-"}. Delivery noted live: ${q.delivery || "-"}`,
    )
    .join("\n");
  const lines = input.transcript.map((l) => `${l.who === "you" ? "Candidate" : name(l.who)}: ${l.text}`).join("\n");
  return {
    system:
      "You are a senior Indian interview coach writing an honest, specific report after a mock job interview on Plico. " +
      "You judge both what the candidate said and how they said it. Plain English, direct, no flattery, no padding.",
    prompt: `Role: "${input.role}". The panel: ${input.panel.map((p) => `${p.name}${p.background ? ` (${p.background})` : ""}`).join(", ")}.
${input.hasAudio ? "The attached audio is the full recording of the interview (candidate and panel). Listen to it: judge tone, confidence, nervousness, pace, fillers, hesitation and how the candidate handled interruptions and pushback, from the audio itself." : "No recording: judge from the transcript only and say so in the delivery fields."}

The questions, how each ended, and the interviewers' private notes:
${qs || "(none)"}

Behaviour the interviewers flagged during the call: ${input.flags?.length ? input.flags.map((f) => `${f.kind}: ${f.detail}`).join("; ") : "none"}. If anything was flagged, say so plainly in the summary and in situations, with what to do differently.

The transcript (machine-made; the audio is the truth where they differ, and it may mix Hindi, Tamil and English):
${lines || "(empty)"}

Write the report, as an honest senior coach would after hearing the whole thing:
- overall: verdict; score out of 100 for readiness for this role; theory_score and practical_score: the same judgement on the theory questions alone and the practical ones alone (role-plays, calculations, procedures, problems), -1 for a kind that wasn't asked; summary in three sentences at most; likely_outcome: would this clear a real round for this role, and why; biggest_observation: the one pattern across the interview (for example: knows what, can't explain why; strong on stories, weak under pushback); the three biggest strengths and weaknesses.
- skill_areas: four to seven areas that matter for this role and came up (for example introduction, customer handling, role knowledge, examples and specifics, communication under pressure), each scored out of 10 with one line.
- exchanges: one per question asked, in order, including the introduction. label and score out of 10. testing: what the interviewer was really evaluating. what_happened: what the candidate actually said and did, specifically. what_was_missing. stronger_answer: how a strong candidate would have answered, in the first person, in the same language mix the candidate used, short enough to say out loud. how_to_tackle: two to four steps for any question of this kind. delivery: how they sounded in this answer (andaz): confidence, tone, nervousness, fillers. at: rough mm:ss in the recording.
- situations: the moments that actually happened in this interview (the interviewer pushed back, cut in, asked for specifics; the candidate got stuck, went silent, rambled, got defensive, asked to repeat, or skipped; the line dropped). For each: what happened, and exactly how to handle that situation next time. Only moments that really happened.
- delivery: across the whole interview, one or two sentences each, from the audio.
- practice_plan: four to eight items, P0 first: what to practise and how (for example: record three answers using situation, action, result; drill this kind of question out loud).
- LANGUAGE OF THE REPORT: write every text field, and the headings, in the language mix the candidate mostly spoke in this interview, the way they'd write it: Hinglish in Roman script if they spoke Hinglish, Hindi in Devanagari if they spoke Hindi, Tamil, Bengali mixed with English, Hindi mixed with Tamil, and so on. Plain, everyday words; keep work and technical terms in English. Only label and priority stay as given. report_language: name the mix you used. headings: every heading in that language.
- Be specific to this interview, never generic. Mixed languages are normal: never mark the candidate down for code-switching, only for unclear answers. Never invent anything that isn't in the recording or transcript.`,
    schema: reportSchema,
    temperature: 0.4,
    maxOutputTokens: 16384,
  };
}

export const recordingUri = (object: string) => `gs://${config.recordingsBucket}/${object}`;
