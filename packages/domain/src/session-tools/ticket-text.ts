// One ticket as a session reads it (RFC 0018): what the machine says of it in its own words, and every word that somebody wrote between marks.
// The machine cannot tell a text that the user typed from one that Luna copied from an issue, so it marks both. Pure.
import type { Comment, Subtask, Task, TaskDetail, TaskDiff, TaskPrView, TaskTimeline } from "@hardness/contracts";

import { statusLabel } from "@domain/tasks/ticket-facts.ts";
import { duration } from "@domain/tasks/task-timeline.ts";
import { cleanLine, cutText, listText, untrusted } from "./tool-text.ts";

export const TICKET_SECTIONS = ["text", "triage", "plan", "progress", "tests", "pr", "timeline", "parts", "spend", "comments", "diff"] as const;
export type TicketSection = (typeof TICKET_SECTIONS)[number];
/** What a reader gets who names no section: enough to talk about the ticket. */
export const TICKET_SECTIONS_DEFAULT: readonly TicketSection[] = ["text", "triage", "plan", "progress", "comments"];

/** What was read of a ticket. A part that no section asked for is absent. */
export interface TicketReads {
  task: Task;
  detail?: TaskDetail;
  comments?: readonly Comment[];
  /** In their order: a step is named by its place, from 0. */
  subtasks?: readonly Subtask[];
  timeline?: TaskTimeline;
  pr?: TaskPrView;
  diff?: TaskDiff;
  /** The tickets that it names: its parts, its origin, those it waits for. */
  related?: readonly Task[];
  /** What could not be read, and why. */
  problems?: readonly string[];
}

/** One section holds no more than this, so that a long one leaves room for the others. */
const SECTION_MAX = 8_000;
const PATCH_MAX = 12_000;
const TITLE = 160;

export const usd = (value: number): string => `$${value.toFixed(2)}`;
const count = (n: number, one: string, many = `${one}s`): string => `${n} ${n === 1 ? one : many}`;
/** A name or a sentence of somebody's, on one line. */
export const line = (text: string): string => cleanLine(text, 400);
const bullets = (items: readonly string[]): string => items.map((item) => `- ${item}`).join("\n");
const parts = (items: ReadonlyArray<string | null | undefined | false>): string => items.filter(Boolean).join(" · ");
/** A name that the machine made, held to what such a name is written with. */
const plainName = (name: string): string => name.replace(/[^\p{L}\p{N}-]/gu, "");

/** What a person calls a ticket: its number, or its id when it has none. */
export const ticketName = (task: Pick<Task, "id" | "identifier">): string => (task.identifier ? plainName(task.identifier) : task.id);

/** A ticket in a list. It holds the title, so the list goes between marks. */
export function ticketRow(task: Task): string {
  return parts([
    ticketName(task), cleanLine(task.title, TITLE), task.projectRef && cleanLine(task.projectRef.name, 80), task.column, statusLabel(task),
    task.waitingOnYou && "waits on the user", task.session && "held by a session", task.jira?.key, task.manualPriority !== "none" && task.manualPriority,
  ]);
}

/** What it is called and where it stands: the machine's own words, and nobody's text. */
function head(task: Task): string {
  return parts([
    ticketName(task), `id ${task.id}`, task.column, statusLabel(task), task.waitingOnYou && "waits on the user", task.session && "held by a session",
    task.jira && `Jira ${task.jira.site ? `${task.jira.site}/` : ""}${task.jira.key}`,
  ]);
}

function text({ task, subtasks }: TicketReads): string {
  return [
    `# ${cleanLine(task.title)}`,
    task.description || "It has no description.",
    task.criteria.length > 0 ? `Acceptance criteria:\n${bullets(task.criteria.map(line))}` : "It has no acceptance criteria.",
    subtasks && (subtasks.length > 0 ? `Subtasks:\n${subtasks.map((step, i) => `${i}. [${step.done ? "x" : " "}] ${line(step.text)}`).join("\n")}` : "It has no subtasks."),
    parts([task.projectRef && `Project: ${task.projectRef.name}`, task.repo && `Repository: ${task.repo}`, task.labelRefs.length > 0 && `Labels: ${task.labelRefs.map((l) => l.name).join(", ")}`, task.dueAt && `Due: ${task.dueAt}`]),
  ].filter(Boolean).join("\n\n");
}

function triage({ task, detail }: TicketReads): string {
  const { record } = task;
  const questions = [...(detail?.questions ?? [])].sort((a, b) => Number(b.open) - Number(a.open));
  const asked = questions.map((q) => `[${q.id}] ${line(q.text)}${q.options?.length ? ` (${q.options.map(line).join(" / ")})` : ""}: ${q.open ? "open" : `${line(q.answer ?? "no answer")}${q.answeredBy ? ` (${q.answeredBy})` : ""}`}`);
  if (!record && asked.length === 0) return "Triage has not run.";
  return [
    record && [
      `Goal: ${line(record.goal)}`,
      record.summary && `Summary: ${line(record.summary)}`,
      parts([`Kind: ${line(record.kind)}`, `size ${line(record.size)}`, `risk ${record.risk}`, `urgency ${line(record.urgencyDetail?.priority ?? record.urgency)}`]),
      `Decision: ${record.decision}, because ${line(record.reason)}`,
    ].filter(Boolean).join("\n"),
    asked.length > 0 && `Questions:\n${bullets(asked)}`,
  ].filter(Boolean).join("\n\n");
}

const PLAN_STATE = { waiting: "waiting for an approval", approved: "approved", sent_back: "sent back" } as const;

function plan({ detail }: TicketReads): string {
  const found = detail?.plan;
  if (!found) return "There is no plan yet.";
  const steps = found.steps.map((s, i) => `${i + 1}. ${line(s.description)} (${[...s.files.map(line), `about ${s.est_loc} lines`].join(", ")})`);
  const coverage = (detail?.criteriaStatus ?? []).map((c) => `${line(c.text)}: ${c.cases === 0 ? "no test proves it" : count(c.cases, "test")}${c.planned ? "" : ", and the plan does not name it"}`);
  return [
    parts([`Version ${found.version}, ${PLAN_STATE[found.state]}`, found.risk && `risk ${found.risk.level}${Object.keys(found.risk.scores).length > 0 ? ` (${Object.entries(found.risk.scores).map(([name, score]) => `${name} ${score}`).join(", ")})` : ""}`, found.lane && `lane ${found.lane}`, found.council && `the council ${found.council.passed ? "passed" : "did not pass"} it`, found.approvers.length > 0 && `approved by ${found.approvers.map(line).join(", ")}`]),
    cutText(found.brief, 3_000),
    `Steps:\n${steps.join("\n")}`,
    coverage.length > 0 && `Acceptance criteria:\n${bullets(coverage)}`,
    found.assumptions.length > 0 && `Assumptions:\n${bullets(found.assumptions.map(line))}`,
    found.rollback && `Rollback: ${line(found.rollback)}`,
    found.flags.length > 0 && `Flags: ${found.flags.map(line).join(", ")}`,
    found.commentsSince > 0 && `${count(found.commentsSince, "comment")} since it was written.`,
  ].filter(Boolean).join("\n\n");
}

/** What keeps a ticket from going on, in the machine's words and in those of whoever stopped it. */
export function stopsOf(task: Task): string[] {
  const { reason, hold, queued, shipWait, failedCheck, jira } = task;
  return [
    reason && line(reason),
    hold && `a budget (${hold.scope}): ${usd(hold.spentUsd)} of ${usd(hold.limitUsd)} spent`,
    queued && "it waits for a free slot",
    shipWait && (shipWait.ready ? `a person merges it: ${line(shipWait.why)}` : line(shipWait.why)),
    failedCheck && `Failed check: ${line(failedCheck)}`,
    jira?.blocked && `Jira refused the move to "${line(jira.blocked.wanted)}": ${line(jira.blocked.why)}`,
  ].filter((why): why is string => typeof why === "string");
}

function progress({ task, detail }: TicketReads): string {
  const runs = (detail?.stageRuns ?? []).slice(-12).map((r) => `${r.stage}, try ${r.attempt}: ${r.outcome ?? r.status}${r.error ? ` (${line(r.error)})` : ""}`);
  const findings = (detail?.reports?.verify?.findings ?? []).slice(0, 20).map((f) => `${f.severity}: ${line(f.title)} (${line(f.path ?? "")}${f.line ? `:${f.line}` : ""})`);
  const stops = stopsOf(task);
  return [
    parts([`${task.column}: ${statusLabel(task)}`, task.running && "a stage runs now", task.activity && line(task.activity.label), task.retries.total > 0 && count(task.retries.total, "retry", "retries")]),
    task.buildPhase && `Build: ${task.buildPhase.n} of ${count(task.buildPhase.of, "slice")} done, now ${line(task.buildPhase.name)}`,
    stops.length > 0 && `What stops it:\n${bullets(stops)}`,
    task.lastRun?.summary && `The last run (${task.lastRun.stage}) said: ${cutText(task.lastRun.summary, 1_500)}`,
    runs.length > 0 ? `Runs:\n${bullets(runs)}` : "No stage has run.",
    findings.length > 0 && `Findings of Verify:\n${bullets(findings)}`,
  ].filter(Boolean).join("\n\n");
}

function tests({ detail }: TicketReads): string {
  const found = detail?.tests;
  if (!found || found.cases.length === 0) return "There are no tests yet.";
  const { totals, coverage, mutation } = found;
  return [
    parts([`${totals.passed} passed, ${totals.failed} failed, ${totals.pending} not run yet`, coverage && `${coverage.covered} of ${coverage.added} new lines covered`, mutation && `mutation score ${mutation.score}, at least ${mutation.min} wanted`]),
    bullets(found.cases.map((c) => `${c.verdict}: ${line(c.title)} (${c.type}${c.layer ? `, ${c.layer}` : ""})`)),
  ].join("\n\n");
}

/** The state of a pull request's checks, with the names of the red ones. */
export const checksWords = (checks: { state: string; failed: readonly string[] }): string => (checks.failed.length > 0 ? `checks ${checks.state}: ${checks.failed.map(line).join(", ")}` : `checks ${checks.state}`);

function pullRequest({ pr: view, detail }: TicketReads): string {
  const live = view?.pr;
  const known = detail?.pr;
  const ship = detail?.ship;
  if (!live && !known) return "There is no pull request.";
  return [
    live
      ? parts([`${live.repo}#${live.number}`, live.draft ? "draft" : live.state, `${line(live.headRef)} into ${line(live.baseRef)}`, checksWords(live.checks), `review ${live.reviewDecision.replaceAll("_", " ")}`, live.mergeable !== "mergeable" && live.mergeable, live.unresolvedThreads > 0 && count(live.unresolvedThreads, "open thread")])
      : parts([`${known!.repo}#${known!.number}`, known!.state]),
    ship && `Before it merges:\n${bullets(ship.checklist.map((c) => `${c.ok ? "done" : "open"}: ${line(c.id)}${c.detail ? `, ${line(c.detail)}` : ""}`))}`,
    ship && `The machine ${ship.autoMerge.allowed ? "may merge it" : "does not merge it"}: ${line(ship.autoMerge.reason)}`,
    ...(view?.problems ?? []).map((p) => line(p.message)),
  ].filter(Boolean).join("\n\n");
}

function timeline({ timeline: found }: TicketReads): string {
  if (!found) return "Its history was not read.";
  const { totals } = found;
  return [
    `${duration(totals.wallMs)} since it was made: agents ${duration(totals.agentsMs)}, waiting on the user ${duration(totals.onYouMs)}, waiting for a slot ${duration(totals.waitingForStartMs)}, before triage ${duration(totals.notTriagedMs)}.`,
    bullets(found.stages.map((s) => parts([`${s.stage}${s.current ? " (now)" : ""}`, duration(s.durationMs), line(s.by.how), s.summary && line(s.summary)]))),
    found.next && `Next: ${found.next.stage}, ${found.next.when}`,
    found.movesBack > 0 && `It went back ${count(found.movesBack, "time")}.`,
  ].filter(Boolean).join("\n\n");
}

function family({ task, related = [] }: TicketReads): string {
  const rows = (ids: readonly string[]): string => bullets(ids.map((id) => { const found = related.find((t) => t.id === id); return found ? ticketRow(found) : id; }));
  const groups: Array<[string, readonly string[]]> = [["Split from", task.splitFrom ? [task.splitFrom] : []], ["Split into", task.splitInto ?? []], ["Waits for", task.dependsOn ?? []], ["Related to", task.related ?? []]];
  const named = groups.filter(([, ids]) => ids.length > 0).map(([name, ids]) => `${name}:\n${rows(ids)}`);
  return named.length > 0 ? named.join("\n\n") : "It has no parts, and it waits for no other ticket.";
}

function spend({ task, detail }: TicketReads): string {
  const { budget } = task;
  const engines = (detail?.engines ?? []).filter((e) => e.runs > 0).map((e) => `${e.pack}: ${usd(e.costUsd)} in ${count(e.runs, "run")}, on ${e.ranOn ?? e.default}`);
  return [
    parts([task.spentUsd === null ? "What it cost is not known." : `It cost ${usd(task.spentUsd)}`, task.workedMs !== null && `${duration(task.workedMs)} of work`, budget && (budget.ceilingUsd === null ? "no ceiling" : `ceiling ${usd(budget.ceilingUsd)}`)]),
    engines.length > 0 && bullets(engines),
  ].filter(Boolean).join("\n\n");
}

function comments({ comments: found = [] }: TicketReads): string {
  if (found.length === 0) return "There are no comments.";
  return found.slice(-20).map((c) => `${line(c.name ?? c.author)}, ${c.at}:\n${cutText(c.body, 2_000)}`).join("\n\n");
}

function diff({ diff: found }: TicketReads): string {
  if (!found) return "Its branch was not read.";
  const files = listText(found.files.map((f) => `${f.status} ${line(f.path)} +${f.added} −${f.removed}`), "It changes no file.");
  return found.patch === undefined ? files : `${files}\n\n${cutText(found.patch, PATCH_MAX)}${found.truncated ? "\n(cut by the machine)" : ""}`;
}

const SECTIONS: Readonly<Record<TicketSection, { title: string; write(reads: TicketReads): string; max?: number }>> = {
  text: { title: "Text", write: text },
  triage: { title: "Triage", write: triage },
  plan: { title: "Plan", write: plan },
  progress: { title: "Progress", write: progress },
  tests: { title: "Tests", write: tests },
  pr: { title: "Pull request", write: pullRequest },
  timeline: { title: "Timeline", write: timeline },
  parts: { title: "Parts", write: family },
  spend: { title: "Spend", write: spend },
  comments: { title: "Comments", write: comments },
  diff: { title: "Changes of its branch", write: diff, max: SECTION_MAX + PATCH_MAX },
};

/** A ticket by section. */
export function ticketAnswer(reads: TicketReads, sections: readonly TicketSection[], mark: string): string {
  const written = TICKET_SECTIONS.filter((name) => sections.includes(name)).map((name) => {
    const { title, write, max = SECTION_MAX } = SECTIONS[name];
    return `## ${title}\n\n${cutText(write(reads), max)}`;
  });
  if (reads.problems?.length) written.push(...reads.problems.map((why) => `Not read: ${line(why)}`));
  return `${head(reads.task)}\n\n${untrusted("the ticket and those who wrote on it", written.join("\n\n"), mark)}`;
}
