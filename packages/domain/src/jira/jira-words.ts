// What the machine writes on a Jira ticket by itself, and what the activity feed quotes of it. The people who read a ticket do not all know the
// machine: no text names it, its board, its cards, a stage, a settings file or a model.
import type { TaskState } from "@hardness/contracts";

import { safe } from "@domain/shared/sanitize/safe.ts";

/** What a gate asks of a person. */
const ASKS: Partial<Record<TaskState, string>> = {
  awaiting_setup: "approve the setup of the repository",
  awaiting_answers: "answer the open questions",
  awaiting_approval: "approve the plan",
  awaiting_test_check: "check the tests",
  awaiting_design: "sign off the design",
  awaiting_ship: "choose how to ship",
  reviewing_memory: "review what to remember from this work",
};
export const gateAsk = (state: string): string => ASKS[state as TaskState] ?? "look at it";

/** An address people outside the machine can open. */
const PUBLIC = /^https:\/\/(?!localhost\b|127\.|\[)[^\s<>()]+$/i;

export const jiraWords = {
  pickedUp: "Picked up. Progress is posted here.",
  done: "Done.",
  prOpened: (url: string, where = ""): string => `PR opened${where && ` ${where}`}: ${url}`,
  /** `where`: which part of a split merged. */
  merged(event: { title: string; prUrl: string; mergedSha: string | null; howToVerify: string | null }, where = ""): string {
    const check = event.howToVerify && PUBLIC.test(event.howToVerify) ? `\n\nCheck it here: ${event.howToVerify}` : "";
    return `Merged${where && ` ${where}`}: ${safe(event.title)} — ${event.prUrl}${event.mergedSha ? ` (${event.mergedSha.slice(0, 7)})` : ""}.${check}`;
  },
  needsYou: (state: string): string => `Needs you: ${gateAsk(state)}.`,
  escalated: (reason: string | null): string => `Escalated: ${reason ?? "a person has to look at it"}.`,
  /** `since` null: the feed's quote, which has its own time. */
  reminder: (gate: string, since: Date | null = null): string => `Reminder: a person still has to ${gateAsk(gate)}.${since ? ` Waiting since ${since.toISOString().slice(0, 16).replace("T", " ")} UTC.` : ""}`,
  notPickedUp: (reason: string): string => `Not picked up: ${reason}`,
  /** What intake asks on an issue that is not ready. */
  brief(questions: ReadonlyArray<{ question: string; recommended?: string | null }>, reason: string): string {
    const asked = questions.length > 0 ? questions.map((q) => `- ${q.question}${q.recommended ? ` (suggested: ${q.recommended})` : ""}`) : [`- ${reason}`];
    return ["Before work starts on this, a few things need settling:", "", ...asked, "", "Edit the issue (or answer here) and it is picked up again."].join("\n");
  },
};

/** The evidence as the last lines of a comment: a link for each file, on the ticket when it is attached there. `more`: how many the comment leaves out. */
export function evidenceWords(files: ReadonlyArray<{ label: string; url: string; attached: boolean }>, more: number): string[] {
  if (files.length === 0) return [];
  // A label is a model's or a tool's words: with no bracket of its own it cannot end the link it stands in.
  const label = (text: string) => safe(text.replace(/\[|\](?!\()/g, "").replace(/\](?=\()/g, " ")).slice(0, 120) || "file";
  return ["", files.every((f) => f.attached) ? "Test evidence, attached to this ticket:" : "Test evidence:", ...files.map((f) => `- [${label(f.label)}](${f.url})`), ...(more > 0 ? [`- ${more} more on the pull request`] : [])];
}
