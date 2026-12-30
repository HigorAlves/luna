import type { ScanFinding, ScanReport, ScanTool } from "@hardness/contracts";
import type { StageContext } from "@application/shared/ports.ts";
import type { ChangeScanDeps } from "../change-scan.ts";
import type { ScanRequest } from "../ports.ts";

export const HEAD = "a".repeat(40);
export const START = "b".repeat(40);

export const found = (over: Partial<ScanFinding> = {}): ScanFinding => ({ tool: "semgrep", rule: "no-eval", path: "src/a.js", line: 3, severity: "high", title: "eval runs text", detail: "eval runs text as code", key: "1".repeat(32), cwe: [], url: null, ...over });
export const secretAt = (atHead: boolean): ScanFinding => found({ tool: "gitleaks", rule: "github-pat", path: "src/key.js", severity: "critical", title: "a secret", key: "2".repeat(32), secret: { commit: HEAD, atHead } });

/** A scan that answers `findings`, and what it was asked. */
export function scanDeps(findings: readonly ScanFinding[] | (() => readonly ScanFinding[]), policy: Partial<Awaited<ReturnType<ChangeScanDeps["policy"]>>> = {}): ChangeScanDeps & { asked: ScanRequest[]; head: { now: string } } {
  const asked: ScanRequest[] = [];
  const head = { now: HEAD };
  return {
    asked,
    head,
    scan: {
      enabled: true,
      run: async (request): Promise<ScanReport> => {
        asked.push(request);
        const all = typeof findings === "function" ? findings() : findings;
        return { schema: 1, head: request.head, base: request.base, tools: Object.fromEntries(request.tools.map((t: ScanTool) => [t, { state: "ran" as const }])), findings: all.filter((f) => request.tools.includes(f.tool)) };
      },
    },
    git: { headCommit: async () => head.now, branchBase: async () => START, scopeStartOf: async (_w, _r, start) => start },
    policy: async () => ({ scan: "block", block_severity: "high", tools: ["gitleaks", "osv", "trivy", "semgrep"], daily_scan: "on", ...policy }),
  };
}

export const contextOf = (over: Partial<StageContext> = {}, route = "feature"): StageContext =>
  ({ task: { id: "t1", route, repoPath: "/repo", worktreePath: "/w/card", branch: "task/x" }, stage: "implementing", runId: "run-1", attempt: 1, approvals: [], signal: new AbortController().signal, ...over }) as unknown as StageContext;
