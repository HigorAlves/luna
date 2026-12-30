// The security scan at the end of Build's run (RFC 0021): a serious finding goes back to the implementer once, while its work is warm. After that round
// Verify decides. What only a person can settle is not handed over: Verify stops the card for it.
import type { StageContext, StageResult } from "@application/shared/ports.ts";
import { type ChangeScanDeps, changeScan } from "@application/scan/change-scan.ts";
import type { BuildTestsDeps } from "./build-tests.ts";
import { addUsage } from "./usage.ts";

type Implement = BuildTestsDeps["implement"];

export function withScanRound(implement: Implement, deps: ChangeScanDeps, now: () => number = Date.now): Implement {
  /** The Build runs that had their round. */
  const mended = new Set<string>();
  return async (context, extra) => {
    const began = now();
    const { worktreePath } = context.task;
    const before = worktreePath ? await deps.git.headCommit(worktreePath).catch(() => null) : null;
    const ran = await implement(context, extra);
    if (ran.outcome !== "pass" || mended.has(context.runId)) return ran;
    const left = context.budgetMinutes === undefined ? undefined : context.budgetMinutes - (now() - began) / 60_000;
    if (left !== undefined && left < 1) return ran;
    const task = ran.workspace ? { ...context.task, ...ran.workspace } : context.task;
    const found = await changeScan(deps, { ...context, task }, { before }).catch(() => null);
    const fixable = (found?.serious ?? []).filter((f) => !f.scan?.person);
    if (fixable.length === 0 || context.signal.aborted) return ran;
    mended.add(context.runId);
    await context.note?.(`the security scan found ${fixable.length} serious problem${fixable.length === 1 ? "" : "s"} in the change: sent back to the implementer`).catch(() => {});
    const next: StageContext = { ...context, task, priorFindings: fixable, ...(left !== undefined ? { budgetMinutes: left } : {}) };
    const again: StageResult = await implement(next, extra);
    return { ...again, usage: addUsage(ran.usage, again.usage), ...(again.workspace ?? ran.workspace ? { workspace: again.workspace ?? ran.workspace! } : {}) };
  };
}
