// The daily scan of a project (RFC 0021): the whole tree of the default branch, for the problems that it has already. The alert job (`compliance/vulns.ts`) makes the tickets.
// The scan of a change never reports these, because the base commit has them.
import { ScanFinding, ScanTool } from "@hardness/contracts";
import { type SecurityPolicy, isSerious } from "@hardness/domain/scan";
import { z } from "zod";

import type { AnswerKeep } from "@application/shared/ports/answer-keep.ts";
import type { SecurityScan } from "./security-scan.ts";

const DailyFindings = z.object({
  findings: z.array(ScanFinding),
  /** The tools that read the tree. A finding that is gone from another tool is not repaired: the tool did not look. */
  read: z.array(ScanTool),
});
export type DailyFindings = z.infer<typeof DailyFindings>;

export interface DailyScanDeps {
  scan: Pick<SecurityScan, "enabled" | "run">;
  policy: (repoPath: string) => Promise<SecurityPolicy>;
  /** The commit of the default branch, after a fetch. */
  head: (repoPath: string) => Promise<string>;
  /** The keys of what a person accepted in this project. */
  accepted: (repoPath: string) => Promise<ReadonlySet<string>>;
  keep: AnswerKeep;
  now?: () => Date;
}

export class DailyScan {
  constructor(private readonly deps: DailyScanDeps) {}

  /** The answer of today, from the first call of the day that every tool answered. Null: the project or the machine does not want it. */
  async at(repoPath: string): Promise<DailyFindings | null> {
    if (!this.deps.scan.enabled) return null;
    const policy = await this.deps.policy(repoPath);
    if (policy.scan === "off" || policy.daily_scan === "off" || policy.tools.length === 0) return null;
    const today = (this.deps.now?.() ?? new Date()).toISOString().slice(0, 10);
    const key = JSON.stringify(["daily", repoPath, today, policy.tools]);
    const kept = DailyFindings.safeParse(await this.deps.keep.get(key));
    const answer = kept.success ? kept.data : await this.scan(repoPath, policy.tools);
    if (!kept.success && answer.read.length === policy.tools.length) await this.deps.keep.set(key, answer);
    const accepted = await this.deps.accepted(repoPath);
    return { ...answer, findings: answer.findings.filter((f) => !accepted.has(f.key)) };
  }

  private async scan(repoPath: string, tools: ScanTool[]): Promise<DailyFindings> {
    const report = await this.deps.scan.run({ source: { repo: repoPath }, head: await this.deps.head(repoPath), base: null, tools });
    return {
      findings: report.findings.filter((f) => isSerious(f, { block_severity: "high" })),
      read: tools.filter((tool) => report.tools[tool] && report.tools[tool].state !== "failed"),
    };
  }
}
