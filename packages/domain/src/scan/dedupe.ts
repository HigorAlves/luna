// The findings of the daily scan as alerts, one for each repair, less what GitHub reports already (RFC 0021). An advisory has an id, so an exact match is enough: no model. Pure.
import { createHash } from "node:crypto";
import type { ScanFinding, ScanSeverity } from "@hardness/contracts";

import { isSerious } from "./verdict.ts";

/** What GitHub's open alerts are about, each under the key that the alert job knows it by. */
export interface GitHubTwins {
  packages: Array<{ key: string; package: string; manifestPath: string; ids: string[] }>;
  code: Array<{ key: string; path: string; cwe: string[] }>;
}

export interface ScanAlert {
  /** The same for the same package in a manifest, or the same rule in a file, whatever the line and the advisories are. */
  key: string;
  /** The gravest first. */
  findings: ScanFinding[];
  /** The alerts of GitHub that the ticket of this one stands for too. */
  covers: string[];
}

const RANK: Record<ScanSeverity, number> = { critical: 2, high: 1, medium: 0, low: 0 };
/** A secret whose shape a rule knows is first. A rule's guess at one is last, so guesses do not use up the tickets of a day. */
const gravity = (f: ScanFinding): number => (f.tool === "gitleaks" ? (f.severity === "critical" ? 3 : 0) : RANK[f.severity]);

const folderOf = (path: string): string => path.replace(/^\.?\//, "").split("/").slice(0, -1).join("/");
/** PyPI reads `Foo_Bar` and `foo-bar` as one name. The ids must match as well, so this cannot join two packages of another registry. */
const nameOf = (name: string): string => name.toLowerCase().replace(/[-_.]+/g, "-");
/** `CWE-89: SQL injection` and `external/cwe/cwe-089` are both 89. */
const cweOf = (tags: readonly string[]): string[] => tags.flatMap((t) => /cwe-0*(\d+)/i.exec(t)?.[1] ?? []);

function twinsOf(f: ScanFinding, github: GitHubTwins): string[] {
  const own = f.package;
  // Dependabot can name `package.json` where the scan reads the lockfile beside it: the folder is what they share.
  if (own) return github.packages.filter((a) => nameOf(a.package) === nameOf(own.name) && folderOf(a.manifestPath) === folderOf(f.path) && a.ids.some((id) => own.ids.includes(id))).map((a) => a.key);
  // A secret keeps its own ticket: that one says to revoke the key.
  if (f.tool === "gitleaks") return [];
  const cwe = cweOf(f.cwe);
  return github.code.filter((a) => a.path === f.path && cweOf(a.cwe).some((c) => cwe.includes(c))).map((a) => a.key);
}

const keyOf = (f: ScanFinding): string => {
  const what = f.package ? [f.path, f.package.ecosystem, f.package.name] : [f.path, f.rule];
  return `luna_scan:${f.tool}:${createHash("sha256").update(what.join("\n")).digest("hex").slice(0, 16)}`;
};

/** Only secrets, critical and high ones, the gravest first. `ticketed` holds the keys that have a ticket: such an alert stays, and GitHub's later alert is the double. */
export function scanAlerts(findings: readonly ScanFinding[], github: GitHubTwins, ticketed: ReadonlySet<string>): ScanAlert[] {
  const groups = new Map<string, ScanAlert>();
  for (const f of findings) {
    if (!isSerious(f, { block_severity: "high" })) continue;
    const key = keyOf(f);
    const twins = twinsOf(f, github);
    if (twins.length > 0 && !ticketed.has(key)) continue;
    const alert = groups.get(key) ?? { key, findings: [], covers: [] };
    alert.findings.push(f);
    alert.covers = [...new Set([...alert.covers, ...twins])];
    groups.set(key, alert);
  }
  const alerts = [...groups.values()];
  for (const a of alerts) a.findings.sort((x, y) => gravity(y) - gravity(x));
  return alerts.sort((x, y) => gravity(y.findings[0]!) - gravity(x.findings[0]!));
}

const numbers = (version: string): number[] => version.replace(/^v/, "").split(/[^0-9]+/).filter(Boolean).map(Number);
function newer(a: string, b: string): boolean {
  const [x, y] = [numbers(a), numbers(b)];
  for (let i = 0; i < Math.max(x.length, y.length); i++) if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) > (y[i] ?? 0);
  return false;
}

/** The lowest version that repairs every advisory of one package; null when one of them has none. An advisory can name a fix for each line of releases: one under the installed version is not an upgrade. */
export function fixedVersion(findings: readonly ScanFinding[]): string | null {
  let best: string | null = null;
  for (const { package: own } of findings) {
    const up = (own?.fixed ?? []).filter((v) => newer(v, own!.version)).reduce<string | null>((low, v) => (low === null || newer(low, v) ? v : low), null);
    if (up === null) return null;
    if (best === null || newer(up, best)) best = up;
  }
  return best;
}
