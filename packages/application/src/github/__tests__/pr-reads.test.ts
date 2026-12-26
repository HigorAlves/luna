import { describe, expect, it } from "vitest";

import type { Check, GitHubFact, PrNode } from "@hardness/domain/github";
import { fakeGitHub } from "@hardness/testing/github";
import type { PrActivity } from "@application/shared/github.ts";
import { PrReads } from "../pr-reads.ts";
import { NoPullError } from "../pulls.ts";

const HEAD = "a".repeat(40);
const NEXT = "b".repeat(40);

const event = (over: Partial<PrActivity> = {}): PrActivity => ({
  id: "comment:1",
  kind: "comment",
  actor: "ana",
  isBot: false,
  body: "Looks good",
  association: null,
  state: null,
  at: "2026-11-27T10:00:00Z",
  url: null,
  ...over,
});

const fact = (over: Partial<GitHubFact> = {}): GitHubFact => ({
  id: "g1",
  seq: "1",
  at: new Date("2026-11-27T11:00:00Z"),
  kind: "checks_failed",
  repo: "o/a",
  number: 5,
  title: "PR 5",
  url: "https://github.com/o/a/pull/5",
  actor: null,
  payload: { checks: ["lint"] },
  ...over,
});

const node = {
  number: 5,
  title: "From GitHub",
  url: "https://github.com/o/a/pull/5",
  createdAt: "2026-11-26T09:00:00Z",
  author: { login: "me" },
} as unknown as PrNode;

const now = new Date("2026-11-27T12:00:00Z");

describe("PrReads.timeline", () => {
  it("merges GitHub's events and the recorded facts, newest first", async () => {
    const github = fakeGitHub({ prActivity: async () => [event()], prFacts: async () => node });
    const reads = new PrReads({ github, facts: async () => [fact()], now: () => now });
    const { items } = await reads.timeline("o/a", 5);
    expect(items.map((i) => i.kind)).toEqual(["checks_failed", "commented", "opened"]);
    expect(github.prActivity).toHaveBeenCalledWith("o/a", 5, null);
  });

  it("uses the list's PR when it has one, and reads GitHub when it has none", async () => {
    const github = fakeGitHub({ prActivity: async () => [], prFacts: async () => node });
    const listed = { title: "From the list", url: "u", author: "me", createdAt: "2026-11-26T09:00:00Z" };
    await new PrReads({ github, pull: () => listed, now: () => now }).timeline("o/a", 5);
    expect(github.prFacts).not.toHaveBeenCalled();
    const { items } = await new PrReads({ github, pull: () => null, now: () => now }).timeline("o/a", 5);
    expect(github.prFacts).toHaveBeenCalledTimes(1);
    expect(items.at(-1)?.text).toContain("#5");
  });

  it("reads GitHub on each call", async () => {
    const github = fakeGitHub({ prActivity: async () => [], prFacts: async () => node });
    const reads = new PrReads({ github, now: () => now });
    await reads.timeline("o/a", 5);
    await reads.timeline("o/a", 5);
    expect(github.prActivity).toHaveBeenCalledTimes(2);
  });

  it("is 404 when no list and no GitHub knows the PR", async () => {
    const github = fakeGitHub({ prActivity: async () => [], prFacts: async () => null });
    await expect(new PrReads({ github }).timeline("o/a", 5)).rejects.toBeInstanceOf(NoPullError);
  });
});

describe("PrReads.checks", () => {
  const checks = (): Check[] => [
    { name: "build", state: "SUCCESS", link: "https://github.com/o/a/actions/runs/10/job/1" },
    { name: "lint", state: "FAILURE", link: "https://github.com/o/a/actions/runs/11/job/2" },
    { name: "test", state: "FAILURE", link: "https://github.com/o/a/actions/runs/11/job/3" },
  ];
  const make = (over: Parameters<typeof fakeGitHub>[0] = {}) => {
    let at = now;
    const github = fakeGitHub({
      prHeadSha: async () => HEAD,
      prChecks: async () => checks(),
      failedRunLog: async () => "FAIL src/a.test.ts > adds\nAssertionError: nope",
      ...over,
    });
    const reads = new PrReads({ github, now: () => at });
    return { github, reads, tick: (ms: number) => (at = new Date(at.getTime() + ms)) };
  };

  it("puts failed checks first and reads one log per failed run", async () => {
    const { github, reads } = make();
    const view = await reads.checks("o/a", 5);
    expect(view.head).toBe(HEAD);
    expect(view.checks.map((c) => c.name)).toEqual(["lint", "test", "build"]);
    expect(github.failedRunLog).toHaveBeenCalledTimes(1);
    expect(view.failures).toEqual([{ runId: "11", checks: ["lint", "test"], gist: expect.stringContaining("FAIL src/a.test.ts") }]);
  });

  it("reads at most 3 failed runs", async () => {
    const many = Array.from({ length: 5 }, (_, i): Check => ({ name: `c${i}`, state: "FAILURE", link: `https://github.com/o/a/actions/runs/${20 + i}/job/1` }));
    const { github, reads } = make({ prChecks: async () => many });
    const view = await reads.checks("o/a", 5);
    expect(github.failedRunLog).toHaveBeenCalledTimes(3);
    expect(view.failures).toHaveLength(3);
  });

  it("keeps a run's gist: a new head reads no log again for the same run", async () => {
    let head = HEAD;
    const { github, reads, tick } = make({ prHeadSha: async () => head });
    await reads.checks("o/a", 5);
    head = NEXT;
    tick(1000);
    const view = await reads.checks("o/a", 5);
    expect(github.prChecks).toHaveBeenCalledTimes(2);
    expect(github.failedRunLog).toHaveBeenCalledTimes(1);
    expect(view.head).toBe(NEXT);
    expect(view.failures).toHaveLength(1);
  });

  it("keeps the answer 60 s for its head, then reads again", async () => {
    const { github, reads, tick } = make();
    await reads.checks("o/a", 5);
    tick(59_000);
    await reads.checks("o/a", 5);
    expect(github.prChecks).toHaveBeenCalledTimes(1);
    tick(2_000);
    await reads.checks("o/a", 5);
    expect(github.prChecks).toHaveBeenCalledTimes(2);
  });

  it("reads again at once for a new head", async () => {
    let head = HEAD;
    const { github, reads } = make({ prHeadSha: async () => head });
    await reads.checks("o/a", 5);
    head = NEXT;
    await reads.checks("o/a", 5);
    expect(github.prChecks).toHaveBeenCalledTimes(2);
    expect(github.prChecks).toHaveBeenLastCalledWith("o/a", NEXT);
  });

  it("cuts a log over 2 MB to its end", async () => {
    const log = `FAIL old.test.ts > early\n${"x".repeat(3 * 1024 * 1024)}\nFAIL new.test.ts > late\n`;
    const { reads } = make({ failedRunLog: async () => log });
    const [failure] = (await reads.checks("o/a", 5)).failures;
    expect(failure?.gist).toContain("new.test.ts");
    expect(failure?.gist).not.toContain("old.test.ts");
  });

  it("is 404 with no head", async () => {
    const { reads } = make({ prHeadSha: async () => null });
    await expect(reads.checks("o/a", 5)).rejects.toBeInstanceOf(NoPullError);
  });
});
