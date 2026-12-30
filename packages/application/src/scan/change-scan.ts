// The security scan of one ticket's change (RFC 0021), as Build, Verify and the push gate ask it: which commits, under which policy, less what a person accepted.
import type { ScanTool } from "@hardness/contracts";
import { type ScanVerdict, type SecurityPolicy, scanVerdict } from "@hardness/domain/scan";
import type { StageContext } from "@application/shared/ports.ts";
import { cardBaseOf } from "@application/shared/card-base.ts";
import type { GitPort } from "@application/shared/ports/git.ts";
import type { SecurityScan } from "./security-scan.ts";

export interface ChangeScanDeps {
  scan: Pick<SecurityScan, "enabled" | "run">;
  git: Pick<GitPort, "headCommit" | "branchBase" | "scopeStartOf">;
  policy: (repoPath: string) => Promise<SecurityPolicy>;
  /** The keys of what a person accepted in this project. */
  accepted?: (repoPath: string) => Promise<ReadonlySet<string>>;
}

export interface ChangeScan extends ScanVerdict {
  head: string;
  base: string;
}

/** Null: nothing to scan (the scan is off, there is no change, or its start is unknown). `before` is the head a run on someone's PR started from. */
export async function changeScan(deps: ChangeScanDeps, context: Pick<StageContext, "task" | "signal" | "firstInputCommit" | "changeStart">, options: { before?: string | null } = {}): Promise<ChangeScan | null> {
  const { worktreePath, repoPath, route } = context.task;
  if (!deps.scan.enabled || !worktreePath || !repoPath) return null;
  const policy = await deps.policy(repoPath);
  if (policy.scan === "off" || policy.tools.length === 0) return null;
  const head = await deps.git.headCommit(worktreePath);
  // On a PR that was there before the ticket, only what the ticket adds is its change: the rest is the author's, and code review reads it.
  const start = route === "feature" ? undefined : (context.changeStart ?? options.before);
  const base = start ?? (await cardBaseOf(deps.git, worktreePath, repoPath, context.firstInputCommit).catch(() => null));
  if (!base || base === head) return null;
  return scanCommits(deps, { worktreePath, repoPath, head, base, policy, signal: context.signal });
}

export async function scanCommits(
  deps: Pick<ChangeScanDeps, "scan" | "accepted">,
  change: { worktreePath: string; repoPath: string; head: string; base: string; policy: SecurityPolicy; tools?: ScanTool[]; signal?: AbortSignal },
): Promise<ChangeScan> {
  const { head, base } = change;
  const policy = change.tools ? { ...change.policy, tools: change.tools } : change.policy;
  const report = await deps.scan.run({ source: { workspace: change.worktreePath }, head, base, tools: policy.tools, ...(change.signal ? { signal: change.signal } : {}) });
  return { ...scanVerdict(report, policy, await deps.accepted?.(change.repoPath)), head, base };
}
