// What a scan means for a card (RFC 0021): which findings stop it, which are notes, which only a person can settle. No model decides any of it. Pure.
import { type FactoryConfig, type Finding, type ScanFinding, type ScanReport, type ScanSeverity, type ScanTool, findingId } from "@hardness/contracts";

import { safe } from "@domain/shared/sanitize/safe.ts";

export type SecurityPolicy = FactoryConfig["security"];

const RANK: Record<ScanSeverity, number> = { critical: 3, high: 2, medium: 1, low: 0 };
const NAME: Record<ScanTool, string> = { gitleaks: "gitleaks (secrets)", osv: "osv-scanner (vulnerable packages)", trivy: "trivy (settings)", semgrep: "semgrep (code)" };

/** A secret always is. Any other finding is from the severity that the project names. */
export const isSerious = (f: ScanFinding, policy: Pick<SecurityPolicy, "block_severity">): boolean => f.tool === "gitleaks" || RANK[f.severity] >= RANK[policy.block_severity];

/** Build cannot repair these: no version fixes the package, or an earlier commit holds the secret and Build cannot rewrite commits. */
const needsPerson = (f: ScanFinding): boolean => (f.package ? f.package.fixed.length === 0 : f.secret ? !f.secret.atHead : false);

/** One finding of the pipeline from the scan's findings on one thing: the advisories of one package are one finding, because one upgrade repairs them. */
function findingOf(group: readonly ScanFinding[], serious: boolean): Finding {
  const first = group.reduce((a, b) => (RANK[b.severity] > RANK[a.severity] ? b : a));
  const person = group.some(needsPerson);
  const title = group.length > 1 && first.package ? `${first.package.name} ${first.package.version} has ${group.length} known vulnerabilities` : first.title;
  const lines = first.package
    ? group.map((f) => `- ${f.rule} (${f.severity}): ${f.detail}${f.url ? ` ${f.url}` : ""}`)
    : [first.detail, ...(first.secret && !first.secret.atHead ? [`The commit ${(first.secret.commit ?? "").slice(0, 12)} still holds it. Revoke the secret, and take the commit out of the branch.`] : []), ...(first.url ? [first.url] : [])];
  const at = { path: first.path, line: first.line, title: title.slice(0, 300) };
  return {
    // Its own id: a person accepts a finding by it, on the gate as in the report.
    id: findingId(at),
    ...at,
    start_line: null,
    severity: serious ? "security" : "suggestion",
    category: "security",
    body: [...lines, "", `Found by ${first.tool === "osv" ? "osv-scanner" : first.tool}, rule ${first.rule}.`].join("\n").slice(0, 4000),
    suggestion_code: null,
    confidence: 1,
    scan: { tool: first.tool, rule: first.rule, severity: first.severity, keys: group.map((f) => f.key), ...(serious && person ? { person: true } : {}) },
    // A note is for a person to read. It is never work for Build.
    ...(serious ? {} : { review_note: true }),
  };
}

export interface ScanVerdict {
  /** What stops the card, the gravest first. Empty when the project only wants notes. */
  serious: Finding[];
  notes: Finding[];
  /** How many findings a person accepted before. */
  accepted: number;
  /** One line for each tool, for a report. */
  lines: string[];
}

/** The report read under the project's policy. `accepted` holds the keys of the project's exceptions. */
export function scanVerdict(report: ScanReport, policy: SecurityPolicy, accepted: ReadonlySet<string> = new Set()): ScanVerdict {
  const open = report.findings.filter((f) => !accepted.has(f.key));
  const groups = new Map<string, ScanFinding[]>();
  for (const f of open) {
    const serious = isSerious(f, policy);
    // A vulnerability that has a fix and one that has none need different people: they are two findings.
    const id = f.package ? ["osv", f.path, f.package.ecosystem, f.package.name, f.package.version, serious, needsPerson(f)].join("\n") : `${f.key}\n${f.line}\n${f.secret?.commit ?? ""}`;
    groups.set(id, [...(groups.get(id) ?? []), f]);
  }
  const all = [...groups.values()].map((group) => ({ group, serious: isSerious(group[0]!, policy) }));
  const worst = (g: readonly ScanFinding[]): number => Math.max(...g.map((f) => RANK[f.severity]));
  const listed = (serious: boolean): Finding[] => all.filter((g) => g.serious === serious).sort((a, b) => worst(b.group) - worst(a.group)).map((g) => findingOf(g.group, serious && policy.scan === "block"));
  const lines = policy.tools.map((tool) => {
    const state = report.tools[tool];
    const note = state?.note ? `: ${safe(state.note).slice(0, 300)}` : "";
    if (!state || state.state === "failed") return `${NAME[tool]}: not scanned${note}`;
    if (state.state === "nothing") return `${NAME[tool]}: nothing to read in this change`;
    const mine = open.filter((f) => f.tool === tool);
    const grave = mine.filter((f) => isSerious(f, policy)).length;
    const said = mine.length === 0 ? "passed" : [grave > 0 ? `${grave} serious` : "", mine.length > grave ? `${mine.length - grave} to note` : ""].filter(Boolean).join(", ");
    return `${NAME[tool]}: ${said}${note ? ` (${note.slice(2)})` : ""}`;
  });
  const serious = listed(true);
  const notes = listed(false);
  return { serious: policy.scan === "block" ? serious : [], notes: policy.scan === "block" ? notes : [...serious, ...notes], accepted: report.findings.length - open.length, lines };
}
