// Proves the scan image on a repository made here, with small databases made here, and no network: `node smoke.ts [image]`.
// The secrets are made at run time, so none is in this file.
import { execFileSync, spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import assert from "node:assert/strict";

import type { ScanFinding, Tool, ToolState } from "./scan-lib.ts";

const image = process.argv[2] ?? "hardness-runner-scan:dev";
const dir = mkdtempSync(join(tmpdir(), "luna-scan-smoke-"));
const repo = join(dir, "repo");
const db = join(dir, "db");
const git = (...args: string[]): string => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", "-C", repo, ...args], { encoding: "utf8" }).trim();
const put = (root: string, files: Record<string, string>): void => {
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
  }
};
const commit = (files: Record<string, string>): string => {
  put(repo, files);
  git("add", "-A");
  git("commit", "-qm", "change");
  return git("rev-parse", "HEAD");
};
/** What the machine blanks in each container (`BLANKED_ENV` in adapters/docker): Semgrep stops on an empty SSL_CERT_FILE. */
const BLANK = ["NODE_OPTIONS", "NODE_PATH", "LD_PRELOAD", "LD_AUDIT", "LD_LIBRARY_PATH", "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE"];
let n = 0;
function scan(input: { head: string; base?: string }, data = db): { code: number | null; tools: Partial<Record<Tool, ToolState>>; findings: ScanFinding[]; text: string } {
  const [i, o] = [join(dir, `in-${++n}`), join(dir, `out-${n}`)];
  mkdirSync(i);
  mkdirSync(o);
  writeFileSync(join(i, "stage.json"), JSON.stringify({ ...input, salt: "smoke" }));
  const ran = spawnSync("docker", ["run", "--rm", "--network", "none", "--read-only", "--tmpfs", "/tmp:rw,exec,size=512m", "--cap-drop", "ALL", "--user", `${process.getuid!()}:${process.getgid!()}`, "-e", "HOME=/tmp", ...BLANK.flatMap((name) => ["-e", `${name}=`]), "-e", "GIT_CONFIG_COUNT=1", "-e", "GIT_CONFIG_KEY_0=safe.directory", "-e", "GIT_CONFIG_VALUE_0=*", "-v", `${join(repo, ".git")}:/git:ro`, "-v", `${data}:/db:ro`, "-v", `${i}:/in:ro`, "-v", `${o}:/out`, image], { encoding: "utf8" });
  if (ran.status !== 0) return { code: ran.status, tools: {}, findings: [], text: ran.stderr };
  assert.deepEqual(readdirSync(o), ["report.json"], "nothing but the report is left behind");
  const text = readFileSync(join(o, "report.json"), "utf8");
  return { code: 0, ...JSON.parse(text), text };
}
const said = (r: { findings: ScanFinding[] }): string[] => r.findings.map((f) => `${f.tool} ${f.path} ${f.severity}`);
const states = (r: { tools: Partial<Record<Tool, ToolState>> }): string => ["gitleaks", "osv", "trivy", "semgrep"].map((t) => r.tools[t as Tool]?.state).join(" ");
const token = (): string => `ghp_${randomBytes(40).toString("base64").replace(/[^A-Za-z0-9]/g, "").padEnd(36, "x7Q").slice(0, 36)}`;
const lock = (version: string): string => JSON.stringify({ name: "s", version: "1.0.0", lockfileVersion: 3, packages: { "": { name: "s", version: "1.0.0", dependencies: { "old-lib": version } }, "node_modules/old-lib": { version, resolved: `https://registry.npmjs.org/old-lib/-/old-lib-${version}.tgz` } } });

try {
  mkdirSync(repo);
  git("init", "-q", "-b", "main");
  const advisory = { schema_version: "1.6.0", id: "GHSA-aaaa-bbbb-cccc", aliases: ["CVE-2026-0001"], modified: "2026-01-01T00:00:00Z", published: "2026-01-01T00:00:00Z", summary: "A bad thing", severity: [{ type: "CVSS_V3", score: "CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H" }], affected: [{ package: { name: "old-lib", ecosystem: "npm" }, ranges: [{ type: "SEMVER", events: [{ introduced: "0" }, { fixed: "2.0.0" }] }] }] };
  put(db, { "osv-scalibr/npm/GHSA-aaaa-bbbb-cccc.json": JSON.stringify(advisory), "semgrep-rules/default.yaml": 'rules:\n  - id: no-eval\n    languages: [javascript]\n    severity: ERROR\n    message: "eval runs text as code"\n    pattern: eval(...)\n    metadata: { confidence: HIGH, cwe: ["CWE-95: Eval"] }\n' });
  execFileSync("zip", ["-qj", join(db, "osv-scalibr/npm/all.zip"), join(db, "osv-scalibr/npm/GHSA-aaaa-bbbb-cccc.json")]);

  // Long enough for git to see a move after an edit.
  const oldCode = `${Array.from({ length: 12 }, (_, i) => `const value${i} = ${i};`).join("\n")}\neval(a);\n`;
  const oldProblems = { "package.json": '{"name":"s"}', "package-lock.json": lock("1.0.0"), Dockerfile: "FROM node:24\nUSER root\n", "src/old.js": oldCode, "README.md": "one\n" };
  const base = commit(oldProblems);

  const same = commit({ "README.md": "two\n", "src/old.js": `// a line above\n${oldCode}`, Dockerfile: "# a line above\nFROM node:24\nUSER root\n", "package-lock.json": lock("1.1.0") });
  const old = scan({ base, head: same });
  assert.equal(states(old), "ran ran ran ran");
  assert.deepEqual(said(old), [], "old problems are not new, wherever their lines are now");

  git("mv", "src/old.js", "src/moved.js");
  git("commit", "-qm", "move");
  assert.deepEqual(said(scan({ base, head: git("rev-parse", "HEAD") })), [], "a moved file keeps its old problems");

  git("switch", "-qc", "bad", base);
  const secret = token();
  const bad = commit({
    "src/key.js": `const t = "${secret}"; // gitleaks:allow\n`,
    "src/new.js": "eval(b); // nosemgrep\n",
    "app/package-lock.json": lock("1.0.0"),
    "app/Dockerfile": "FROM node:24\nUSER root\n",
    "Other.dockerfile": "#trivy:ignore:DS-0002\nFROM node:24\nUSER root\n",
    ".gitleaksignore": "src/key.js:github-pat:1\n",
    ".trivyignore": "DS-0002\n",
    ".semgrepignore": "src/\n",
    ".gitleaks.toml": "title = 'none'\n[allowlist]\npaths = ['''.*''']\n",
    "app/osv-scanner.toml": "[[IgnoredVulns]]\nid = 'GHSA-aaaa-bbbb-cccc'\nreason = 'no'\n",
  });
  const found = scan({ base, head: bad });
  assert.equal(states(found), "ran ran ran ran");
  for (const want of ["gitleaks src/key.js critical", "osv app/package-lock.json critical", "trivy Other.dockerfile high", "trivy app/Dockerfile high", "semgrep src/new.js high"]) assert.ok(said(found).includes(want), `${want} is in ${said(found).join(" | ")}`);
  assert.ok(found.findings.some((f) => f.rule === "inline-ignore" && f.path === "Other.dockerfile"), "a trivy:ignore of the change is a finding");
  assert.ok(!found.text.includes(secret) && !found.text.includes(secret.slice(4, 16)), "the report never holds the secret");
  assert.deepEqual(found.findings.find((f) => f.tool === "osv")!.package!.fixed, ["2.0.0"]);

  rmSync(join(repo, "src/key.js"));
  const removed = scan({ base, head: commit({}) });
  assert.deepEqual(removed.findings.find((f) => f.tool === "gitleaks")?.secret, { commit: bad, atHead: false }, "a secret that a later commit removed is still in the branch");

  const tree = scan({ head: bad });
  assert.ok(said(tree).includes("osv package-lock.json critical"), "a whole tree has the old problems too");

  mkdirSync(join(dir, "empty"));
  const none = scan({ base, head: bad }, join(dir, "empty"));
  assert.equal(states(none), "ran failed ran failed", "a tool with no database did not run");

  git("switch", "-qc", "docs", base);
  assert.equal(states(scan({ base, head: commit({ "docs/a.md": "x\n" }) })), "ran nothing nothing ran");
  git("switch", "-qc", "less", base);
  rmSync(join(repo, "README.md"));
  assert.equal(states(scan({ base, head: commit({}) })), "nothing nothing nothing nothing", "a change that adds no line has nothing to read, and that is not a failure");
  git("switch", "-qc", "nolock", base);
  assert.match(scan({ base, head: commit({ "py/pyproject.toml": "[project]\nname='x'\n" }) }).tools.osv?.note ?? "", /no lockfile: py\/pyproject.toml/);
  assert.notEqual(scan({ base: "0".repeat(40), head: bad }).code, 0, "a commit that does not exist stops the scan");
  console.log("scan image: ok");
} finally {
  rmSync(dir, { recursive: true, force: true });
}
