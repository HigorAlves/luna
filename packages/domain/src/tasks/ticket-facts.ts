// What a ticket says of itself to every reader (the inbox, an agent's tools): where it stands, in words, and which pull request is its branch's. Pure.
import type { PullRequest, Task } from "@hardness/contracts";

/** `owner/name` from `owner/name` or `host/owner/name`. */
export const ownerName = (repo: string): string => repo.split("/").slice(-2).join("/");

const STATUS: Readonly<Record<string, string>> = {
  draft: "intake",
  setup: "setting up",
  awaiting_setup: "approve setup",
  awaiting_answers: "answer questions",
  awaiting_approval: "approve plan",
  awaiting_test_check: "check tests",
  awaiting_design: "sign off design",
  shipping: "opening PR",
  pr_watch: "watching PR",
  paused_rate_limit: "paused: usage limit",
  ci_watch: "ci",
  test_design: "test design",
};

/** What the ticket is doing, in words: the gate it waits at or the stage that runs. */
export function statusLabel(task: Pick<Task, "state" | "route" | "waitingOnYou">): string {
  const { state, route, waitingOnYou } = task;
  if (state === "awaiting_ship") return route === "review" ? "post the verdict" : waitingOnYou ? "choose ship" : "watching the PR";
  if (state === "reviewing_memory") return waitingOnYou ? "review memory" : "retro";
  return STATUS[state] ?? state;
}

/** The pull request of a ticket's branch, among those that were read. */
export function pullOf(task: Pick<Task, "repo" | "branch">, prs: readonly PullRequest[]): PullRequest | undefined {
  const repo = task.repo === null ? null : ownerName(task.repo);
  return task.branch === null || repo === null ? undefined : prs.find((p) => p.headRef === task.branch && p.repo === repo);
}
