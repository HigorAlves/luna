// A check's verdict and its place on the Checks tab. Pure.
import type { PrCheck, PrCheckRun } from "@hardness/contracts";

export type CheckVerdict = "passed" | "failed" | "pending";

const FAILED = new Set(["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "STALE", "ERROR"]);
const PASSED = new Set(["SUCCESS", "SKIPPED", "NEUTRAL"]);

/** A check's state word (a run's conclusion or status, a status context's state; any case). RUN_FAILED and ERROR fail; SUCCESS, SKIPPED and NEUTRAL pass; the rest are pending. */
export function checkVerdict(state: string): CheckVerdict {
  const word = state.toUpperCase();
  return FAILED.has(word) ? "failed" : PASSED.has(word) ? "passed" : "pending";
}

/** The workflow run an Actions link of `repo` (`owner/name`) names; null for another link. The rule of `PrWrites.runOf` (`pr-writes.ts:100-104`). */
export function runIdOf(repo: string, link: string | null): string | null {
  const start = `https://github.com/${repo}/actions/runs/`.toLowerCase();
  return link?.toLowerCase().startsWith(start) ? (/^\d+/.exec(link.slice(start.length))?.[0] ?? null) : null;
}

const ORDER: Record<CheckVerdict, number> = { failed: 0, pending: 1, passed: 2 };

/** The checks on a head as the Checks tab shows them: failed first, then pending, then passed; each with its run. */
export function checkRunsOf(repo: string, checks: readonly PrCheck[]): PrCheckRun[] {
  return checks
    .map((c): PrCheckRun => ({ name: c.name, state: c.state, verdict: checkVerdict(c.state), url: c.url, runId: runIdOf(repo, c.url), startedAt: null, completedAt: null }))
    .sort((a, b) => ORDER[a.verdict] - ORDER[b.verdict]);
}
