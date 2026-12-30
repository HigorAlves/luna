// The rules of the scan (RFC 0021): which files each tool reads, what its output says in one shape, and which findings are new.
// Pure, and erasable TypeScript: the image runs it on Node as it is.
import { createHmac } from "node:crypto";

export const TOOLS = ["gitleaks", "osv", "trivy", "semgrep"] as const;
export type Tool = (typeof TOOLS)[number];
export type Severity = "critical" | "high" | "medium" | "low";

export interface ScanFinding {
  tool: Tool;
  rule: string;
  path: string;
  line: number;
  severity: Severity;
  title: string;
  detail: string;
  /** What names the finding in the next scan: a keyed hash of the tool, the rule, the path and the text of the line (an advisory: the package). */
  key: string;
  cwe: string[];
  url: string | null;
  package?: { name: string; version: string; ecosystem: string; ids: string[]; fixed: string[] };
  /** gitleaks on a change: the commit that added it, and whether the head still has it. */
  secret?: { commit: string | null; atHead: boolean };
}
export type Raw = Omit<ScanFinding, "key">;

export interface ToolState {
  state: "ran" | "nothing" | "failed";
  /** Why it failed, or what it could not read. */
  note?: string;
}

const base = (path: string): string => path.slice(path.lastIndexOf("/") + 1);
const dir = (path: string): string => path.slice(0, Math.max(0, path.lastIndexOf("/")));

/** Files that turn findings off. The scan reads them as the base commit has them: a change cannot hide its own finding. */
export const isIgnoreFile = (path: string): boolean => [".gitleaks.toml", ".gitleaksignore", ".trivyignore", "osv-scanner.toml", ".semgrepignore"].includes(base(path));

const LOCKFILES = new Set(["package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "poetry.lock", "uv.lock", "Pipfile.lock", "pdm.lock", "pylock.toml", "go.mod", "Cargo.lock", "Gemfile.lock", "gems.locked", "composer.lock", "gradle.lockfile", "buildscript-gradle.lockfile", "pom.xml", "packages.lock.json", "pubspec.lock", "mix.lock"]);
export const isLockfile = (path: string): boolean => LOCKFILES.has(base(path)) || /^requirements[\w.-]*\.txt$/.test(base(path));

/** What `trivy config` reads: Dockerfiles, Terraform, Kubernetes and Helm. */
export const isConfigFile = (path: string): boolean => !isLockfile(path) && (/^(Dockerfile|Containerfile)(\..+)?$|\.(dockerfile|containerfile)$/i.test(base(path)) || /\.(tf|tfvars|tf\.json|ya?ml|tpl)$/.test(path));

/** Manifests whose packages the offline scan reads only from a lockfile. */
const NEEDS_LOCK: Record<string, string[]> = {
  "package.json": ["package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock"],
  "pyproject.toml": ["poetry.lock", "uv.lock", "pdm.lock", "pylock.toml", "requirements.txt"],
  "Cargo.toml": ["Cargo.lock"],
  Gemfile: ["Gemfile.lock"],
  "composer.json": ["composer.lock"],
};

/** The changed manifests that have no lockfile in their folder or above it. */
export function unlocked(changed: readonly string[], tree: readonly string[]): string[] {
  const all = new Set(tree);
  return changed.filter((path) => {
    const locks = NEEDS_LOCK[base(path)];
    if (!locks || !all.has(path)) return false;
    for (let at = dir(path); ; at = dir(at)) {
      if (locks.some((l) => all.has(at ? `${at}/${l}` : l))) return false;
      if (at === "") return true;
    }
  });
}

export interface Change {
  /** Paths at the head that the change added or edited. */
  head: string[];
  /** Paths at the base that it edited, removed or moved. */
  base: string[];
  /** A moved file's path at the base, and its path at the head. */
  moved: Map<string, string>;
}

/** `git diff --name-status -z -M base head`. */
export function parseNameStatus(text: string): Change {
  const parts = text.split("\0");
  const out: Change = { head: [], base: [], moved: new Map() };
  for (let i = 0; i < parts.length; ) {
    const status = parts[i++];
    if (!status) continue;
    const first = parts[i++] ?? "";
    if (status[0] === "R" || status[0] === "C") {
      const second = parts[i++] ?? "";
      out.head.push(second);
      out.base.push(first);
      if (status[0] === "R") out.moved.set(first, second);
      continue;
    }
    if (status[0] !== "D") out.head.push(first);
    if (status[0] !== "A") out.base.push(first);
  }
  return out;
}

const cap = (text: unknown, max: number): string => String(text ?? "").replace(/\s+/g, " ").trim().slice(0, max);
const relative = (path: string, root: string): string => (path.startsWith(`${root}/`) ? path.slice(root.length + 1) : path.replace(/^\.\//, ""));
type Json = Record<string, any>;

export function readGitleaks(rows: Json[], root: string): Raw[] {
  return rows.map((r) => ({
    tool: "gitleaks" as const,
    rule: cap(r.RuleID, 200),
    path: relative(String(r.File ?? ""), root),
    line: Number(r.StartLine) || 1,
    // This rule knows no key's shape. It guesses from how random a text looks, and on real projects it mostly finds test data.
    severity: r.RuleID === "generic-api-key" ? ("high" as const) : ("critical" as const),
    title: `A secret: ${cap(r.RuleID, 100)}`,
    detail: `${cap(r.Description, 400)} The scan does not show the value.`,
    cwe: ["CWE-798"],
    url: null,
    secret: { commit: r.Commit ? String(r.Commit) : null, atHead: true },
  }));
}

const ofScore = (score: number): Severity => (score >= 9 ? "critical" : score >= 7 ? "high" : score >= 4 ? "medium" : "low");
const WORDS: Record<string, Severity> = { CRITICAL: "critical", HIGH: "high", MODERATE: "medium", MEDIUM: "medium", LOW: "low" };

export function readOsv(report: Json, root: string): Raw[] {
  const out: Raw[] = [];
  for (const result of report.results ?? []) {
    const path = relative(String(result.source?.path ?? ""), root);
    for (const p of result.packages ?? []) {
      for (const group of p.groups ?? []) {
        const ids: string[] = [...new Set<string>([...(group.ids ?? []), ...(group.aliases ?? [])])].sort();
        const vulns: Json[] = (p.vulnerabilities ?? []).filter((v: Json) => ids.includes(v.id));
        const score = Number.parseFloat(group.max_severity ?? "");
        const word = vulns.map((v) => WORDS[String(v.database_specific?.severity ?? "").toUpperCase()]).find(Boolean);
        // A malicious package (MAL-…) has no score. It is the worst case.
        const severity: Severity = ids.some((id) => id.startsWith("MAL-")) ? "critical" : Number.isFinite(score) ? ofScore(score) : (word ?? "medium");
        const fixed = new Set<string>();
        for (const v of vulns)
          for (const a of v.affected ?? [])
            if (a.package?.name === p.package?.name && a.package?.ecosystem === p.package?.ecosystem)
              for (const range of a.ranges ?? []) if (range.type !== "GIT") for (const e of range.events ?? []) if (e.fixed) fixed.add(String(e.fixed));
        const id = ids.find((i) => i.startsWith("GHSA-")) ?? ids[0] ?? "unknown";
        const name = cap(p.package?.name, 200);
        const version = cap(p.package?.version, 100);
        out.push({
          tool: "osv",
          rule: id,
          path,
          line: 1,
          severity,
          title: `${name} ${version} has a known vulnerability: ${id}`,
          detail: `${cap(vulns[0]?.summary ?? vulns[0]?.details, 400)} ${fixed.size > 0 ? `Fixed in ${[...fixed].slice(0, 5).join(", ")}.` : "No version fixes it yet."}`.trim(),
          cwe: [...new Set<string>(vulns.flatMap((v) => v.database_specific?.cwe_ids ?? []))],
          url: `https://osv.dev/vulnerability/${encodeURIComponent(id)}`,
          package: { name, version, ecosystem: cap(p.package?.ecosystem, 50), ids, fixed: [...fixed].slice(0, 20) },
        });
      }
    }
  }
  return out;
}

export function readTrivy(report: Json, root: string): Raw[] {
  return (report.Results ?? []).flatMap((r: Json) =>
    (r.Misconfigurations ?? [])
      .filter((m: Json) => (m.Status ?? "FAIL") === "FAIL")
      .map((m: Json) => ({
        tool: "trivy" as const,
        rule: cap(m.ID, 100),
        path: relative(String(r.Target ?? ""), root),
        // 0: the finding is about the whole file (a missing HEALTHCHECK), so no line's text names it.
        line: Number(m.CauseMetadata?.StartLine) || 0,
        severity: WORDS[String(m.Severity).toUpperCase()] ?? "low",
        title: cap(m.Title, 200),
        detail: `${cap(m.Message ?? m.Description, 400)} ${cap(m.Resolution, 300)}`.trim(),
        cwe: [],
        url: typeof m.PrimaryURL === "string" ? m.PrimaryURL : null,
      })),
  );
}

/** Semgrep puts the folders of the config file before each rule id. */
const ruleOf = (id: string): string => id.replace(/^.*?semgrep-rules\./, "");
/** `trivy` reads these files: one problem is one finding. */
const TRIVYS = /^(dockerfile|terraform|yaml\.(kubernetes|docker-compose))\./;

export function readSemgrep(report: Json, root: string): Raw[] {
  return (report.results ?? [])
    .map((r: Json) => ({ ...r, rule: ruleOf(String(r.check_id)) }))
    .filter((r: Json) => !TRIVYS.test(r.rule))
    .map((r: Json) => {
      const meta: Json = r.extra?.metadata ?? {};
      const sure = String(meta.confidence ?? "").toUpperCase() !== "LOW";
      const level = String(r.extra?.severity ?? "").toUpperCase();
      return {
        tool: "semgrep" as const,
        rule: cap(r.rule, 200),
        path: relative(String(r.path), root),
        line: Number(r.start?.line) || 1,
        // An ERROR that its own rule is not sure of is worth a look, not a stop.
        severity: level === "ERROR" || level === "HIGH" || level === "CRITICAL" ? (sure ? "high" : "medium") : level === "WARNING" || level === "MEDIUM" ? "medium" : "low",
        title: cap(String(r.rule).split(".").at(-1)?.replace(/-/g, " "), 200),
        detail: cap(r.extra?.message, 700),
        cwe: [meta.cwe ?? []].flat().map((c: unknown) => String(c).split(":")[0]!),
        url: typeof meta.source === "string" ? meta.source : null,
      };
    });
}

/** The added lines of config files that turn a check of `trivy` off, which `trivy` itself obeys. */
export function readInlineIgnores(patch: string): Raw[] {
  const out: Raw[] = [];
  let path = "";
  let line = 0;
  for (const text of patch.split("\n")) {
    if (text.startsWith("+++ ")) path = text.slice(4).replace(/^b\//, "").replace(/\t$/, "");
    else if (text.startsWith("@@")) line = Number(/\+(\d+)/.exec(text)?.[1] ?? 1);
    else if (text.startsWith("+")) {
      if (/(trivy|tfsec):ignore/.test(text))
        out.push({ tool: "trivy", rule: "inline-ignore", path, line, severity: "high", title: "The change turns a security check off", detail: "A trivy:ignore comment hides a finding from the scan. Repair the finding, or ask a person to accept it.", cwe: [], url: null });
      line++;
    }
  }
  return out;
}

/** The finding with its key. `text` is the text of its line, and never leaves this function. */
export function keyed(raw: Raw, text: string, salt: string): ScanFinding {
  const what = raw.package ? `${raw.package.ecosystem}\n${raw.package.name}` : text.trim().replace(/\s+/g, " ");
  return { ...raw, line: Math.max(1, raw.line), key: createHmac("sha256", salt).update([raw.tool, raw.rule, raw.path, what].join("\n")).digest("hex").slice(0, 32) };
}

/** What the head has and the base does not. Two equal lines are two findings: one more than the base had is new. */
export function newOnly(head: readonly ScanFinding[], old: readonly ScanFinding[]): ScanFinding[] {
  const left = new Map<string, number>();
  for (const f of old) left.set(f.key, (left.get(f.key) ?? 0) + 1);
  return head.filter((f) => {
    const n = left.get(f.key) ?? 0;
    if (n > 0) left.set(f.key, n - 1);
    return n === 0;
  });
}
