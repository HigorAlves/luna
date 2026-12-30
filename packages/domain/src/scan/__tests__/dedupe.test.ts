import type { ScanFinding } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { type GitHubTwins, fixedVersion, scanAlerts } from "../dedupe.ts";

let n = 0;
const code = (over: Partial<ScanFinding> = {}): ScanFinding => ({ tool: "semgrep", rule: "no-eval", path: "src/a.js", line: 3, severity: "high", title: "eval runs text", detail: "d", key: String(++n).padStart(32, "0"), cwe: ["CWE-95: Eval Injection"], url: null, ...over });
const vulnerable = (ids: string[], over: Partial<ScanFinding> & { fixed?: string[]; name?: string; version?: string } = {}): ScanFinding => {
  const { fixed = ["4.17.21"], name = "lodash", version = "4.17.15", ...rest } = over;
  return code({ tool: "osv", rule: ids[0]!, path: "pnpm-lock.yaml", line: 1, cwe: [], package: { name, version, ecosystem: "npm", ids, fixed }, ...rest });
};
const github = (over: Partial<GitHubTwins> = {}): GitHubTwins => ({ packages: [], code: [], ...over });
const NONE: ReadonlySet<string> = new Set();

describe("the alerts of the daily scan", () => {
  it("makes one alert of the vulnerabilities of one package in one manifest, the gravest first", () => {
    const alerts = scanAlerts([vulnerable(["GHSA-1"]), vulnerable(["GHSA-2"], { severity: "critical" }), vulnerable(["GHSA-3"], { path: "web/pnpm-lock.yaml" })], github(), NONE);
    expect(alerts.map((a) => a.findings.map((f) => f.rule))).toEqual([["GHSA-2", "GHSA-1"], ["GHSA-3"]]);
  });

  it("makes one alert of a rule in a file, and another for another file or rule", () => {
    const alerts = scanAlerts([code({ line: 3 }), code({ line: 9 }), code({ path: "src/b.js" }), code({ rule: "no-exec" })], github(), NONE);
    expect(alerts.map((a) => a.findings.length)).toEqual([2, 1, 1]);
  });

  it("leaves out what is not serious, and always keeps a secret", () => {
    const alerts = scanAlerts([code({ severity: "medium" }), code({ tool: "gitleaks", rule: "github-pat", severity: "low" })], github(), NONE);
    expect(alerts.map((a) => a.findings[0]!.tool)).toEqual(["gitleaks"]);
  });

  it("puts a guess at a secret last: a rule that knows no key's shape is often wrong", () => {
    const alerts = scanAlerts([code({ tool: "gitleaks", rule: "generic-api-key", severity: "high" }), code(), code({ tool: "gitleaks", rule: "github-pat", severity: "critical" })], github(), NONE);
    expect(alerts.map((a) => a.findings[0]!.rule)).toEqual(["github-pat", "no-eval", "generic-api-key"]);
  });

  it("puts the secrets first, then critical, then high", () => {
    const alerts = scanAlerts([code(), vulnerable(["GHSA-1"], { severity: "critical" }), code({ tool: "gitleaks", rule: "github-pat", severity: "critical" })], github(), NONE);
    expect(alerts.map((a) => a.findings[0]!.tool)).toEqual(["gitleaks", "osv", "semgrep"]);
  });

  it("keeps the key of an alert when its lines move and its advisories change", () => {
    const key = (f: ScanFinding) => scanAlerts([f], github(), NONE)[0]!.key;
    expect(key(vulnerable(["GHSA-1"]))).toBe(key(vulnerable(["GHSA-9"], { version: "4.17.16" })));
    expect(key(code({ line: 3 }))).toBe(key(code({ line: 90 })));
    expect(key(code())).toMatch(/^luna_scan:semgrep:[0-9a-f]{16}$/);
  });

  it("drops a vulnerability that Dependabot reports for the same package and folder, by either id", () => {
    const twin = { key: "dependabot:7", package: "Lodash", manifestPath: "package.json", ids: ["CVE-2021-1", "GHSA-1"] };
    expect(scanAlerts([vulnerable(["CVE-2021-1", "GHSA-other"])], github({ packages: [twin] }), NONE)).toEqual([]);
    // Another advisory, another package or another folder is another problem.
    for (const f of [vulnerable(["GHSA-2"]), vulnerable(["GHSA-1"], { name: "underscore" }), vulnerable(["GHSA-1"], { path: "web/pnpm-lock.yaml" })]) expect(scanAlerts([f], github({ packages: [twin] }), NONE)).toHaveLength(1);
  });

  it("drops a code finding when code scanning has the same file and CWE, but never a secret", () => {
    const twin = { key: "code_scanning:3", path: "src/a.js", cwe: ["external/cwe/cwe-095"] };
    expect(scanAlerts([code()], github({ code: [twin] }), NONE)).toEqual([]);
    expect(scanAlerts([code({ path: "src/b.js" })], github({ code: [twin] }), NONE)).toHaveLength(1);
    expect(scanAlerts([code({ cwe: ["CWE-79"] })], github({ code: [twin] }), NONE)).toHaveLength(1);
    expect(scanAlerts([code({ tool: "gitleaks", cwe: ["CWE-95"] })], github({ code: [twin] }), NONE)).toHaveLength(1);
  });

  it("keeps an alert that has a ticket when GitHub reports it later, and names GitHub's alert as covered", () => {
    const f = vulnerable(["GHSA-1"]);
    const { key } = scanAlerts([f], github(), NONE)[0]!;
    const twins = github({ packages: [{ key: "dependabot:7", package: "lodash", manifestPath: "pnpm-lock.yaml", ids: ["GHSA-1"] }] });
    expect(scanAlerts([f], twins, new Set([key]))).toEqual([{ key, findings: [f], covers: ["dependabot:7"] }]);
  });
});

describe("the version that repairs a package", () => {
  it("is the lowest one that repairs every advisory", () => {
    expect(fixedVersion([vulnerable(["a"], { fixed: ["4.17.19", "3.10.2"] }), vulnerable(["b"], { fixed: ["4.17.21"] })])).toBe("4.17.21");
    expect(fixedVersion([vulnerable(["a"], { version: "4.9.0", fixed: ["4.10.0"] })])).toBe("4.10.0");
  });
  it("is null when one advisory has none", () => {
    expect(fixedVersion([vulnerable(["a"]), vulnerable(["b"], { fixed: [] })])).toBeNull();
    expect(fixedVersion([code()])).toBeNull();
  });
});
