import { describe, expect, it } from "vitest";

import { type Raw, isConfigFile, isIgnoreFile, isLockfile, keyed, newOnly, parseNameStatus, readGitleaks, readInlineIgnores, readOsv, readSemgrep, readTrivy, unlocked } from "./scan-lib.ts";

const raw = (over: Partial<Raw> = {}): Raw => ({ tool: "semgrep", rule: "r", path: "a.js", line: 3, severity: "high", title: "t", detail: "d", cwe: [], url: null, ...over });

describe("which files a tool reads", () => {
  it("knows lockfiles, config files and ignore files by name", () => {
    expect(["pnpm-lock.yaml", "a/go.mod", "requirements-dev.txt"].every(isLockfile)).toBe(true);
    expect(["package.json", "notes.txt"].some(isLockfile)).toBe(false);
    expect(["Dockerfile", "a/Dockerfile.dev", "x.dockerfile", "main.tf", "k8s/app.yml", "chart/templates/a.tpl"].every(isConfigFile)).toBe(true);
    expect(["pnpm-lock.yaml", "a.ts"].some(isConfigFile)).toBe(false);
    expect(["a/osv-scanner.toml", ".trivyignore"].every(isIgnoreFile)).toBe(true);
  });

  it("names a changed manifest with no lockfile beside it or above it", () => {
    expect(unlocked(["a/package.json", "b/package.json", "gone/package.json"], ["a/package.json", "b/package.json", "b/yarn.lock"])).toEqual(["a/package.json"]);
    expect(unlocked(["packages/x/package.json"], ["pnpm-lock.yaml", "packages/x/package.json"])).toEqual([]);
  });

  it("reads added, edited, removed and moved files, with any name", () => {
    const change = parseNameStatus("A\0new.js\0M\0both.js\0D\0gone.js\0R096\0old name.js\0new\nname.js\0C100\0src.js\0copy.js\0");
    expect(change.head).toEqual(["new.js", "both.js", "new\nname.js", "copy.js"]);
    expect(change.base).toEqual(["both.js", "gone.js", "old name.js", "src.js"]);
    expect([...change.moved]).toEqual([["old name.js", "new\nname.js"]]);
  });
});

describe("what a tool says", () => {
  it("reads a secret with its commit, and never its value", () => {
    const [f] = readGitleaks([{ RuleID: "github-pat", Description: "A GitHub token.", File: "/out/tree/src/key.js", StartLine: 1, Secret: "abc123", Match: "t = abc123", Commit: "f6ffd21" }], "/out/tree");
    expect(f).toMatchObject({ rule: "github-pat", path: "src/key.js", severity: "critical", secret: { commit: "f6ffd21" } });
    expect(JSON.stringify(f)).not.toContain("abc123");
  });

  it("reads the guess of generic-api-key as high, not critical", () => {
    expect(readGitleaks([{ RuleID: "generic-api-key", Description: "d", File: "/t/a.test.ts", StartLine: 1 }], "/t")[0]!.severity).toBe("high");
  });

  const vulnerable = (group: object, vuln: object) => ({ results: [{ source: { path: "/t/package-lock.json" }, packages: [{ package: { name: "lodash", version: "4.17.15", ecosystem: "npm" }, groups: [group], vulnerabilities: [vuln] }] }] });

  it("reads one finding for each advisory, with its score, its ids and the versions that fix this package", () => {
    const [f] = readOsv(
      vulnerable(
        { ids: ["GHSA-35jh"], aliases: ["CVE-2021-23337", "GHSA-35jh"], max_severity: "7.2" },
        { id: "GHSA-35jh", summary: "Command injection", database_specific: { cwe_ids: ["CWE-94"] }, affected: [{ package: { name: "lodash", ecosystem: "npm" }, ranges: [{ type: "SEMVER", events: [{ introduced: "0" }, { fixed: "4.17.21" }] }] }, { package: { name: "lodash-es", ecosystem: "npm" }, ranges: [{ type: "SEMVER", events: [{ fixed: "9.9.9" }] }] }] },
      ),
      "/t",
    );
    expect(f).toMatchObject({ rule: "GHSA-35jh", path: "package-lock.json", severity: "high", cwe: ["CWE-94"], package: { ids: ["CVE-2021-23337", "GHSA-35jh"], fixed: ["4.17.21"] } });
  });

  it("reads the severity word when there is no score, and a malicious package as critical", () => {
    expect(readOsv(vulnerable({ ids: ["GHSA-x"], max_severity: "" }, { id: "GHSA-x", database_specific: { severity: "MODERATE" } }), "/t")[0]).toMatchObject({ severity: "medium", package: { fixed: [] } });
    expect(readOsv(vulnerable({ ids: ["MAL-1"] }, { id: "MAL-1" }), "/t")[0]!.severity).toBe("critical");
  });

  it("reads a failed check of trivy, and leaves a passed one", () => {
    const rows = readTrivy({ Results: [{ Target: "Dockerfile", Misconfigurations: [{ ID: "DS-0002", Severity: "HIGH", Title: "root", Status: "FAIL", CauseMetadata: { StartLine: 3 } }, { ID: "DS-0026", Severity: "LOW", Title: "No HEALTHCHECK", Status: "FAIL", CauseMetadata: {} }, { ID: "DS-9", Severity: "HIGH", Status: "PASS" }] }] }, "/t");
    expect(rows.map((r) => [r.rule, r.line, r.severity])).toEqual([["DS-0002", 3, "high"], ["DS-0026", 0, "low"]]);
  });

  it("reads only a sure ERROR of semgrep as serious, and leaves the files of trivy to trivy", () => {
    const row = (id: string, severity: string, confidence: string) => ({ check_id: `db.semgrep-rules.${id}`, path: "./src/a.js", start: { line: 9 }, extra: { severity, message: "m", metadata: { confidence, cwe: ["CWE-95: Eval"] } } });
    const rows = readSemgrep({ results: [row("javascript.eval", "ERROR", "HIGH"), row("javascript.exec", "ERROR", "LOW"), row("javascript.warn", "WARNING", "HIGH"), row("dockerfile.security.root", "ERROR", "HIGH")] }, "/t");
    expect(rows.map((r) => [r.rule, r.severity])).toEqual([["javascript.eval", "high"], ["javascript.exec", "medium"], ["javascript.warn", "medium"]]);
    expect(rows[0]).toMatchObject({ path: "src/a.js", line: 9, cwe: ["CWE-95"] });
  });

  it("finds a trivy:ignore that the change adds, on its line", () => {
    const patch = "diff --git a/x.tf b/x.tf\n--- a/x.tf\n+++ b/x.tf\n@@ -4,0 +5,2 @@\n+a = 1\n+#trivy:ignore:AVD-1\n@@ -9 +11 @@\n-#tfsec:ignore:old\n+b = 2\n";
    expect(readInlineIgnores(patch).map((f) => [f.path, f.line, f.severity])).toEqual([["x.tf", 6, "high"]]);
  });
});

describe("what is new", () => {
  it("names a finding by the text of its line, not by its number", () => {
    expect(keyed(raw({ line: 3 }), "  eval(a)", "s").key).toBe(keyed(raw({ line: 90 }), "eval(a)  ", "s").key);
    expect(keyed(raw(), "eval(a)", "s").key).not.toBe(keyed(raw(), "eval(b)", "s").key);
    expect(keyed(raw(), "eval(a)", "s").key).not.toBe(keyed(raw(), "eval(a)", "other salt").key);
  });

  it("names a vulnerability by its package and advisory: an upgrade that keeps it is not new", () => {
    const at = (version: string) => keyed(raw({ tool: "osv", package: { name: "lodash", version, ecosystem: "npm", ids: [], fixed: [] } }), "", "s").key;
    expect(at("4.17.15")).toBe(at("4.17.19"));
  });

  it("drops what the base has, and keeps one more of the same line", () => {
    const f = keyed(raw(), "eval(a)", "s");
    expect(newOnly([f], [f])).toEqual([]);
    expect(newOnly([f, { ...f, line: 8 }], [f])).toEqual([{ ...f, line: 8 }]);
  });

  it("gives a finding about a whole file the line 1", () => {
    expect(keyed(raw({ line: 0 }), "", "s").line).toBe(1);
  });
});
