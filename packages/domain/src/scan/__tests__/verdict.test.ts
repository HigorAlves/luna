import { FACTORY_DEFAULTS, Finding, type ScanFinding, type ScanReport, severityOf } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { scanVerdict } from "../verdict.ts";

const policy = FACTORY_DEFAULTS.security;
let n = 0;
const key = (): string => (++n).toString(16).padStart(32, "0");
const f = (over: Partial<ScanFinding> = {}): ScanFinding => ({ tool: "semgrep", rule: "eval", path: "a.js", line: 3, severity: "high", title: "eval", detail: "d", key: key(), cwe: [], url: null, ...over });
const vuln = (id: string, over: Partial<ScanFinding> = {}, fixed = ["4.17.21"]): ScanFinding => f({ tool: "osv", rule: id, path: "package-lock.json", line: 1, title: `lodash 4.17.15 has a known vulnerability: ${id}`, package: { name: "lodash", version: "4.17.15", ecosystem: "npm", ids: [id], fixed }, ...over });
const report = (findings: ScanFinding[], tools: ScanReport["tools"] = { gitleaks: { state: "ran" }, osv: { state: "ran" }, trivy: { state: "ran" }, semgrep: { state: "ran" } }): ScanReport => ({ schema: 1, head: "a", base: "b", tools, findings });

describe("scanVerdict", () => {
  it("stops the card for what is at the project's severity or over, and notes the rest", () => {
    const v = scanVerdict(report([f({ severity: "medium" }), f({ severity: "critical", title: "worst" }), f()]), policy);
    expect(v.serious.map((x) => x.title)).toEqual(["worst", "eval"]);
    expect(v.serious.every((x) => severityOf(x.severity) === "blocker" && x.confidence === 1 && x.review_note === undefined)).toBe(true);
    expect(v.notes).toMatchObject([{ severity: "suggestion", review_note: true, scan: { severity: "medium" } }]);
    expect(scanVerdict(report([f({ severity: "medium" })]), { ...policy, block_severity: "medium" }).serious).toHaveLength(1);
    expect(() => [...v.serious, ...v.notes].map((x) => Finding.parse(x))).not.toThrow();
  });

  it("always stops the card for a secret, and asks a person when only an earlier commit holds it", () => {
    const secret = (atHead: boolean) => f({ tool: "gitleaks", severity: "low", secret: { commit: "0123456789abcdef", atHead } });
    expect(scanVerdict(report([secret(true)]), { ...policy, block_severity: "critical" }).serious[0]!.scan).not.toHaveProperty("person");
    const [gone] = scanVerdict(report([secret(false)]), policy).serious;
    expect(gone).toMatchObject({ scan: { person: true } });
    expect(gone!.body).toContain("0123456789ab still holds it");
  });

  it("makes one finding of a package's advisories, and a separate one for those that no version fixes", () => {
    const [a, b, c] = [vuln("GHSA-1"), vuln("GHSA-2", { severity: "critical" }), vuln("GHSA-3", {}, [])];
    const v = scanVerdict(report([a, b, c, vuln("GHSA-4", { severity: "low" })]), policy);
    expect(v.serious.map((x) => [x.title, x.scan!.keys, x.scan!.person])).toEqual([
      ["lodash 4.17.15 has 2 known vulnerabilities", [a.key, b.key], undefined],
      ["lodash 4.17.15 has a known vulnerability: GHSA-3", [c.key], true],
    ]);
    expect(v.notes).toHaveLength(1);
  });

  it("leaves out what a person accepted, and counts it", () => {
    const [a, b] = [vuln("GHSA-1"), vuln("GHSA-2")];
    const v = scanVerdict(report([a, b]), policy, new Set([a.key]));
    expect(v).toMatchObject({ accepted: 1, serious: [{ scan: { keys: [b.key] } }] });
  });

  it("stops nothing when the project wants notes only", () => {
    const v = scanVerdict(report([f(), f({ severity: "low" })]), { ...policy, scan: "notes" });
    expect(v.serious).toEqual([]);
    expect(v.notes.map((x) => x.severity)).toEqual(["suggestion", "suggestion"]);
  });

  it("says for each tool what it did: a tool that did not run is never clean", () => {
    const v = scanVerdict(report([f(), f({ severity: "low" })], { gitleaks: { state: "ran" }, osv: { state: "ran", note: "not read, no lockfile: a/package.json" }, trivy: { state: "nothing" }, semgrep: { state: "ran" } }), policy);
    expect(v.lines).toEqual(["gitleaks (secrets): passed", "osv-scanner (vulnerable packages): passed (not read, no lockfile: a/package.json)", "trivy (settings): nothing to read in this change", "semgrep (code): 1 serious, 1 to note"]);
    expect(scanVerdict(report([], { osv: { state: "failed", note: "no database" } }), { ...policy, tools: ["osv", "trivy"] }).lines).toEqual(["osv-scanner (vulnerable packages): not scanned: no database", "trivy (settings): not scanned"]);
  });
});
