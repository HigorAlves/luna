import type { Finding, ReviewContext, ScanFinding } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import type { TaskRow } from "@hardness/domain/tasks";
import { fakeGitHub } from "@hardness/testing/github";
import type { StageContext, StageResult } from "@application/shared/ports.ts";
import { found, scanDeps, secretAt } from "@application/scan/__tests__/fixtures.ts";
import { prReviewRunner } from "../pr-review.ts";
import { type ReviewScan, placeScan, scanFacts } from "../review-scan.ts";

const node = { number: 12, title: "Export CSV", body: "Adds the export.", url: "https://github.com/o/a/pull/12", isDraft: false, updatedAt: "t", baseRefName: "main", headRefName: "feat/export", author: { login: "them" }, headRepository: { nameWithOwner: "o/a" }, reviewDecision: null, mergeable: "MERGEABLE", reviewRequests: { nodes: [] }, reviewThreads: { nodes: [] }, commits: { nodes: [] } };
const context = { task: { id: "t1", route: "review", branch: "feat/export", worktreePath: "/wt", repoPath: "/r/a", source: { kind: "github_pr", repo: "o/a", number: 12, url: node.url, headRef: "feat/export", baseRef: "main" } } as unknown as TaskRow, stage: "reviewing", attempt: 1, runId: "r1", approvals: [], signal: new AbortController().signal } as StageContext;
const MERGE_BASE = "c".repeat(40);

const diff = ["diff --git a/src/a.js b/src/a.js", "--- a/src/a.js", "+++ b/src/a.js", "@@ -1,2 +1,3 @@", " one", " two", "+eval(input)", "diff --git a/src/key.js b/src/key.js", "--- /dev/null", "+++ b/src/key.js", "@@ -0,0 +1,3 @@", "+a", "+b", "+c", ""].join("\n");
const clean = { verdict: "approve", summary: "Fine.", findings: [], comments: [] };

type Options = { policy?: Parameters<typeof scanDeps>[1]; base?: string | null; comments?: Array<{ path: string; line: number; author: string; body: string }>; decide?: boolean; fails?: boolean };

function setup(findings: ScanFinding[], options: Options = {}) {
  const github = fakeGitHub({ prFacts: async () => node as never, prDiff: async () => diff, prFiles: async () => [], prComments: async () => (options.comments ?? []) as never, viewer: async () => ({ login: "luna" }) as never });
  const seen: Record<string, ReviewContext> = {};
  const judged: unknown[] = [];
  const deps = scanDeps(findings, options.policy);
  if (options.fails) deps.scan.run = async () => Promise.reject(new Error("no such commit in /Users/me/secret-place"));
  let main: ReviewContext | null = null;
  const run = prReviewRunner({
    github,
    localDiff: async () => diff,
    runPack: async (_c, review) => ((main = review), { outcome: "pass", detail: { answer: clean, summary: "Fine." } }),
    helpers: {
      run: async (_c, pack, review) => ((seen[pack] = review), { outcome: "pass", detail: { answer: { summary: "looked", findings: [] } } }),
      decide: options.decide ? ((async (...args: unknown[]) => (judged.push(args), null)) as never) : null,
    },
    scan: { ...deps, baseOf: async () => (options.base === undefined ? MERGE_BASE : options.base) },
  });
  return { run, seen, judged, asked: deps.asked, main: () => main };
}
const draftOf = (r: StageResult) => r.requested![0]!.payload as { event: string; body: string; comments: Array<{ path: string; line: number; body: string }> };

describe("the security scan in a review", () => {
  it("scans the PR's head against its merge base", async () => {
    const { run, asked } = setup([]);
    const result = await run(context);
    expect(asked).toHaveLength(1);
    expect(asked[0]).toMatchObject({ source: { workspace: "/wt" }, base: MERGE_BASE });
    expect(draftOf(result).event).toBe("APPROVE");
    expect(draftOf(result).body).not.toContain("scan");
    expect(result.detail!.security).toMatchObject({ base: MERGE_BASE, serious: 0, notes: 0 });
  });

  it("puts a serious finding in the draft with no model asked about it", async () => {
    const { run, judged } = setup([found({ line: 3 })], { decide: true, comments: [{ path: "src/a.js", line: 3, author: "someone", body: "is this wise?" }] });
    const result = await run(context);
    const draft = draftOf(result);
    expect(draft.event).toBe("REQUEST_CHANGES");
    expect(draft.comments).toHaveLength(1);
    expect(draft.comments[0]).toMatchObject({ path: "src/a.js", line: 3 });
    expect(draft.comments[0]!.body).toContain("eval runs text");
    expect(JSON.stringify(judged)).not.toContain("eval runs text");
    expect(result.detail!.findings).toEqual([expect.objectContaining({ severity: "security", path: "src/a.js" })]);
  });

  it("names a serious finding in the body when its line is not in the diff, or a comment of the PR says it already", async () => {
    const outside = draftOf(await setup([found({ line: 90 })]).run(context));
    expect(outside.comments).toEqual([]);
    expect(outside.body).toContain("`src/a.js:90`");
    expect(outside.event).toBe("REQUEST_CHANGES");
    const said = draftOf(await setup([found({ line: 3 })], { comments: [{ path: "src/a.js", line: 3, author: "luna", body: "[Security] eval runs text: eval runs text as code" }] }).run(context));
    expect(said.comments).toEqual([]);
    expect(said.body).toContain("`src/a.js:3`");
    expect(said.event).toBe("REQUEST_CHANGES");
  });

  it("gives the rest to the pass that reads that kind, and to no other reviewer", async () => {
    const code = found({ severity: "medium", title: "weak hash" });
    const pkg = found({ tool: "osv", rule: "GHSA-1", path: "pnpm-lock.yaml", line: 1, severity: "low", title: "old package", key: "3".repeat(32), package: { name: "old", version: "1.0.0", ecosystem: "npm", ids: ["GHSA-1"], fixed: ["1.0.1"] } });
    const iac = found({ tool: "trivy", rule: "DS-0026", path: "Dockerfile", line: 1, severity: "low", title: "no healthcheck", key: "4".repeat(32) });
    const { run, seen, main } = setup([code, pkg, iac, secretAt(true)]);
    const result = await run(context);
    const facts = (pack: string) => (seen[pack]!.scan?.findings ?? []).map((f) => [f.title, f.inReview]);
    expect(facts("review_security")).toEqual([["a secret", true], ["weak hash", false]]);
    expect(facts("review_supply")).toEqual([["old package", false]]);
    expect(facts("review_iac")).toEqual([["no healthcheck", false]]);
    expect(seen.review_privacy!.scan).toBeUndefined();
    expect(main()!.scan).toBeUndefined();
    expect(result.detail!.findings).toHaveLength(1);
  });

  it("stops nothing in a project that wants notes only", async () => {
    const { run, seen } = setup([found()], { policy: { scan: "notes" } });
    expect(draftOf(await run(context)).event).toBe("APPROVE");
    expect(seen.review_security!.scan!.findings).toEqual([expect.objectContaining({ title: "eval runs text", inReview: false })]);
  });

  it("asks no scan when the project turned it off", async () => {
    const { run, asked } = setup([found()], { policy: { scan: "off" } });
    const result = await run(context);
    expect(asked).toEqual([]);
    expect(result.detail!.security).toBeUndefined();
  });

  it("says in the review that the scan did not run, without the reason, which can name a folder of this machine", async () => {
    for (const options of [{ fails: true }, { base: null }]) {
      const result = await setup([], options).run(context);
      expect(draftOf(result).body).toContain("The security scan did not run.");
      expect(draftOf(result).body).not.toContain("/Users/");
      expect((result.detail!.security as { lines: string[] }).lines[0]).toMatch(/^not scanned: /);
    }
  });
});

describe("what the passes are told of a scan", () => {
  const note = (path: string): Finding => ({ path, line: 1, start_line: null, severity: "suggestion", title: `note in ${path}`, body: "x", suggestion_code: null, confidence: 1, scan: { tool: "semgrep", rule: "r", severity: "low", keys: ["1".repeat(32)] } }) as Finding;
  const scan = (serious: Finding[], notes: Finding[]): ReviewScan => ({ serious, notes, security: { head: "a", base: "b", lines: [], serious: serious.length, notes: notes.length, accepted: 0 } });

  it("keeps the notes of a re-review on what changed since, and every serious finding", () => {
    const facts = scanFacts(scan([note("old.js")], [note("old.js"), note("new.js")]), new Set(["new.js"]));
    expect(facts.review_security!.scan!.findings.map((f) => [f.path, f.inReview])).toEqual([["old.js", true], ["new.js", false]]);
  });

  it("says how many more there are than a prompt holds", () => {
    const facts = scanFacts(scan([], Array.from({ length: 45 }, (_, i) => note(`${i}.js`))), null);
    expect(facts.review_security!.scan).toMatchObject({ more: 5 });
  });

  it("names in the body what is over the line comments' room", () => {
    const many = Array.from({ length: 40 }, () => note("src/key.js"));
    const placed = placeScan(scan(many, []), diff, []);
    expect(placed.comments).toHaveLength(10);
    expect(placed.said).toMatch(/; and 10 more\.$/);
  });

  it("names the scanner that did not run, without its reason", () => {
    const partial = scan([], []);
    partial.security.lines = ["gitleaks (secrets): passed (ended at /Users/me: not scanned by hand)", "trivy (settings): not scanned: no database in /Users/me"];
    expect(placeScan(partial, diff, []).said).toBe("The security scan did not run trivy (settings).");
  });
});
