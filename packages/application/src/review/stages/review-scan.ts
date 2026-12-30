// The security scan beside a review (RFC 0021): the PR's head against its merge base. A serious finding joins the draft as it is, so no model can drop or
// lower it. The rest goes as facts to the pass that reads that kind of problem, and the pass decides if it is worth a comment.
import type { Finding, ReviewContext, ReviewHelperPack, ScanTool } from "@hardness/contracts";
import { safe } from "@hardness/domain/shared";
import { type ChangeScanDeps, scanCommits } from "@application/scan/change-scan.ts";
import type { GitPort } from "@application/shared/ports/git.ts";
import { messageOf } from "@application/shared/github.ts";
import { parseDiff } from "./review-diff.ts";

export interface ReviewScanDeps extends Pick<ChangeScanDeps, "scan" | "policy" | "accepted"> {
  git: Pick<GitPort, "headCommit">;
  /** The PR's merge base with its base branch, as the diff was read from; null when the workspace does not hold it. */
  baseOf: (repoPath: string, baseRef: string, worktree: string) => Promise<string | null>;
}

export interface ReviewScan {
  serious: Finding[];
  notes: Finding[];
  /** What the run's detail keeps, as Verify's does. */
  security: { head?: string; base?: string; lines: string[]; serious: number; notes: number; accepted: number };
}

const READER: Record<ScanTool, ReviewHelperPack> = { gitleaks: "review_security", semgrep: "review_security", osv: "review_supply", trivy: "review_iac" };
/** What one pass is told of; the count of the rest is said. */
const MAX_FACTS = 40;
/** The scan leaves room for the reviewers under the review's own cap of line comments. What is over is named in the body. */
const MAX_COMMENTS = 10;
const MAX_NAMED = 20;

/** Null: the scan is off. A scan that could not run says so in its lines, and the review goes on. */
export async function scanReview(deps: ReviewScanDeps, pr: { repoPath: string | null; worktreePath: string | null; baseRef: string; signal: AbortSignal }): Promise<ReviewScan | null> {
  const { repoPath, worktreePath } = pr;
  if (!deps.scan.enabled || !repoPath || !worktreePath) return null;
  try {
    const policy = await deps.policy(repoPath);
    if (policy.scan === "off" || policy.tools.length === 0) return null;
    const base = await deps.baseOf(repoPath, pr.baseRef, worktreePath);
    if (!base) return notScanned("the workspace does not hold the base of the pull request");
    const head = await deps.git.headCommit(worktreePath);
    const { serious, notes, accepted, lines } = await scanCommits(deps, { worktreePath, repoPath, head, base, policy, signal: pr.signal });
    return { serious, notes, security: { head, base, lines, serious: serious.length, notes: notes.length, accepted } };
  } catch (error) {
    return notScanned(messageOf(error));
  }
}

const notScanned = (why: string): ReviewScan => ({ serious: [], notes: [], security: { lines: [`not scanned: ${safe(why).slice(0, 300)}`], serious: 0, notes: 0, accepted: 0 } });

/** The facts of each pass. `paths`, on a re-review, keeps the notes on what changed since: the pass read the others last time. */
export function scanFacts(scan: ReviewScan | null, paths: ReadonlySet<string> | null): Partial<Record<ReviewHelperPack, Pick<ReviewContext, "scan">>> {
  const facts: Partial<Record<ReviewHelperPack, NonNullable<ReviewContext["scan"]>>> = {};
  const add = (f: Finding, inReview: boolean): void => {
    if (!f.scan) return;
    const mine = (facts[READER[f.scan.tool]] ??= { findings: [], more: 0 });
    if (mine.findings.length >= MAX_FACTS) mine.more++;
    else mine.findings.push({ tool: f.scan.tool, rule: f.scan.rule, severity: f.scan.severity, path: f.path, line: f.line, title: f.title, detail: f.body.slice(0, 600), inReview });
  };
  for (const f of scan?.serious ?? []) add(f, true);
  for (const f of scan?.notes ?? []) if (!paths || paths.has(f.path)) add(f, false);
  return Object.fromEntries(Object.entries(facts).map(([pack, scanned]) => [pack, { scan: scanned }]));
}

/** The lines of the new side that a comment can stand on, by path. */
function newLinesOf(diff: string): Map<string, Set<number>> {
  const lines = new Map<string, Set<number>>();
  for (const file of parseDiff(diff)) {
    const mine = new Set<number>();
    let at = 0;
    for (const row of file.text.split("\n")) {
      const hunk = /^@@ -\d+(?:,\d+)? \+(\d+)/.exec(row);
      if (hunk) at = Number(hunk[1]);
      else if (at > 0 && (row.startsWith("+") || row.startsWith(" "))) mine.add(at++);
    }
    lines.set(file.path, mine);
  }
  return lines;
}

export interface PlacedScan {
  comments: Array<{ path: string; line: number; side: "RIGHT"; body: string }>;
  /** What the review's body says of the scan; empty when it ran and every serious finding has its comment. */
  said: string;
}

/** Where each serious finding goes in the draft: on its line, else by name in the body (GitHub refuses a comment outside the diff, and one that the PR has already is not made twice). */
export function placeScan(scan: ReviewScan | null, diff: string, existing: ReviewContext["existingComments"]): PlacedScan {
  if (!scan) return { comments: [], said: "" };
  const lines = scan.serious.length > 0 ? newLinesOf(diff) : new Map<string, Set<number>>();
  const comments: PlacedScan["comments"] = [];
  const named: Finding[] = [];
  for (const f of scan.serious) {
    const raised = existing.some((c) => c.path === f.path && c.body.includes(f.title));
    if (!raised && comments.length < MAX_COMMENTS && lines.get(f.path)?.has(f.line)) comments.push({ path: f.path, line: f.line, side: "RIGHT", body: `${f.title}: ${f.body}` });
    else named.push(f);
  }
  // The reason stays in the run's detail: it can name a folder of this machine, and the body is posted.
  const missed = scan.security.lines.flatMap((l) => /^([^:]+): not scanned/.exec(l)?.[1] ?? []);
  const said = [
    named.length > 0 ? `The security scan also found: ${named.slice(0, MAX_NAMED).map((f) => `${safe(f.title).slice(0, 160)} (\`${safe(f.path).replaceAll("`", "'").slice(0, 160)}:${f.line}\`)`).join("; ")}${named.length > MAX_NAMED ? `; and ${named.length - MAX_NAMED} more` : ""}.` : "",
    scan.security.head === undefined ? "The security scan did not run." : missed.length > 0 ? `The security scan did not run ${missed.join(", ")}.` : "",
  ];
  return { comments, said: said.filter(Boolean).join(" ") };
}
