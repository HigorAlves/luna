// The security scan joins Verify's findings (RFC 0021). It reads the commit that Verify ends on, so a commit of Verify's own is scanned too; when that is
// Build's last commit, the answer is Build's. A serious finding fails Verify. One that only a person can settle stops the card for a person.
import type { Finding } from "@hardness/contracts";
import type { StageResult, StageRunner } from "@application/shared/ports.ts";
import { type ChangeScan, type ChangeScanDeps, changeScan } from "@application/scan/change-scan.ts";
import { safe } from "@hardness/domain/shared";

/** The notes on a report: a person reads them, and the count of the rest is in the tool's line. */
const MAX_NOTES = 20;

const titles = (findings: readonly Finding[]): string => {
  const shown = findings.slice(0, 5).map((f) => `${safe(f.title).slice(0, 160)}${f.path ? ` (${safe(f.path).slice(0, 160)})` : ""}`);
  return `${shown.join("; ")}${findings.length > shown.length ? `; and ${findings.length - shown.length} more` : ""}`;
};

export function withScanJoin(inner: StageRunner, deps: ChangeScanDeps): StageRunner {
  return async (context) => {
    const result = await inner(context);
    if ((result.outcome !== "pass" && result.outcome !== "fail") || result.rateLimited || context.signal.aborted) return result;
    let found: ChangeScan | null;
    try {
      found = await changeScan(deps, context);
    } catch (error) {
      // Said, never silent: a report with no line for the scan reads as one that did not ask.
      const why = safe(error instanceof Error ? error.message : String(error)).slice(0, 300);
      return { ...result, detail: { ...result.detail, security: { lines: [`not scanned: ${why}`], serious: 0, notes: 0, accepted: 0 } } };
    }
    if (!found) return result;
    const { serious, notes, accepted, lines, head, base } = found;
    const added = [...serious, ...notes.slice(0, MAX_NOTES)];
    const had = Array.isArray(result.detail?.findings) ? (result.detail.findings as Finding[]) : (result.findings ?? []);
    const joined: StageResult = {
      ...result,
      detail: { ...result.detail, security: { head, base, lines, serious: serious.length, notes: notes.length, accepted }, ...(added.length > 0 ? { findings: [...had, ...added] } : {}) },
      ...(added.length > 0 ? { findings: [...(result.findings ?? []), ...added] } : {}),
    };
    const fixable = serious.filter((f) => !f.scan?.person);
    if (fixable.length > 0) return { ...joined, outcome: "fail", detail: { ...joined.detail, verdict: "fail", summary: `The security scan found: ${titles(fixable)}. ${String(result.detail?.summary ?? "")}`.trim() } };
    if (serious.length === 0 || result.outcome === "fail") return joined;
    return {
      ...joined,
      outcome: "escalated",
      detail: {
        ...joined.detail,
        escalation: "other",
        step: "security",
        reason: `the security scan found what Build cannot repair: ${titles(serious)}`,
        options: ["accept the finding on this ticket with a reason, then resume", "repair it by hand on the branch, then resume", "set security.scan to notes for this project, then resume"],
      },
    };
  };
}
