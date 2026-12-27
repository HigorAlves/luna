// Every ticket in progress on one page (RFC 0018): where it is, for how long, what stops it, what comes next, its pull request and what it cost. Pure.
import type { Task } from "@hardness/contracts";

import { statusLabel } from "@domain/tasks/ticket-facts.ts";
import { duration, nextStage } from "@domain/tasks/task-timeline.ts";
import { stopsOf, ticketName, usd } from "./ticket-text.ts";
import { LIST_ROWS, cleanLine, untrusted } from "./tool-text.ts";

export interface WorkFacts {
  task: Task;
  /** When it entered its state; null when that was not kept. */
  since: string | null;
  /** Its pull request, in words; null with none. */
  pr: string | null;
}

/** Those that wait on the user first, and of each kind the one that has been there the longest. */
const longest = (a: WorkFacts, b: WorkFacts): number => Number(b.task.waitingOnYou) - Number(a.task.waitingOnYou) || Date.parse(a.since ?? a.task.updatedAt) - Date.parse(b.since ?? b.task.updatedAt);

function row({ task, since, pr }: WorkFacts, now: Date): string {
  const next = nextStage(task.state, task.column);
  const stops = stopsOf(task);
  const { buildPhase, spentUsd } = task;
  return [
    `- ${ticketName(task)} · ${cleanLine(task.title, 160)}`,
    `  ${task.column}: ${statusLabel(task)}${since ? `, for ${duration(now.getTime() - Date.parse(since))}` : ""}${task.waitingOnYou ? ". It waits on the user" : ""}${task.running && buildPhase ? `, slice ${buildPhase.n} of ${buildPhase.of}` : ""}`,
    stops.length > 0 && `  Stopped by: ${stops.join("; ")}`,
    next && `  Next: ${next.stage}, ${next.when}`,
    pr && `  Pull request: ${cleanLine(pr, 300)}`,
    spentUsd !== null && `  Spent: ${usd(spentUsd)}`,
  ].filter(Boolean).join("\n");
}

export function workStatus(work: readonly WorkFacts[], now: Date, mark: string): string {
  if (work.length === 0) return "No ticket is in progress.";
  const waiting = work.filter(({ task }) => task.waitingOnYou).length;
  const rows = [...work].sort(longest);
  const more = rows.length > LIST_ROWS ? ` The first ${LIST_ROWS} are here: ticket_list has the others.` : "";
  const said = `${work.length === 1 ? "1 ticket" : `${work.length} tickets`} in progress. ${waiting === 1 ? "1 waits" : `${waiting} wait`} on the user.${more}`;
  return `${said}\n\n${untrusted("the tickets", rows.slice(0, LIST_ROWS).map((facts) => row(facts, now)).join("\n"), mark)}`;
}
