import type { PrSnapshot, PullRequest } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { activityOf, changesOf, digestOf, pushesOf } from "../pr-activity.ts";

const pr = (number: number, over: Partial<PullRequest> = {}): PullRequest => ({
  repo: "o/a",
  number,
  title: `PR ${number}`,
  url: `https://github.com/o/a/pull/${number}`,
  author: "me",
  mine: true,
  reviewRequested: false,
  isDraft: false,
  headRef: `feat/${number}`,
  baseRef: "main",
  fromFork: false,
  reviewDecision: null,
  mergeable: "MERGEABLE",
  mergeState: "UNKNOWN",
  checks: { state: "pending", passed: 0, total: 1, failed: [], all: [] },
  unresolvedThreads: 0,
  split: "ci_running",
  localPath: "/r/a",
  task: null,
  updatedAt: "2026-11-27T10:00:00Z",
  createdAt: "2026-11-26T10:00:00Z",
  reviewRequestedAt: null,
  threadsComplete: true,
  actions: [],
  headSha: null,
  headCommittedAt: null,
  myReview: null,
  updatedSinceMyReview: false,
  nodeId: null,
  body: null,
  ...over,
});

const snap = (prs: PullRequest[], polledAt: string | null = "2026-11-27T10:00:00Z"): PrSnapshot => ({ prs, polledAt, error: null });
const AT = "2026-11-27T10:02:00Z";
const red = { state: "failure" as const, passed: 0, total: 1, failed: [{ name: "lint", state: "FAILURE", url: null }], all: [] };
const green = { state: "success" as const, passed: 1, total: 1, failed: [], all: [] };
const theirs = (number: number) => pr(number, { author: "them", mine: false, reviewRequested: true, split: "review_requested" });

describe("activityOf: what changed between two polls", () => {
  it("says nothing on the first poll: the digest sums that one up", () => {
    expect(activityOf(snap([], null), snap([theirs(1)]), AT)).toEqual([]);
  });

  it("a review newly asked of you, never on your own PR", () => {
    const got = activityOf(snap([]), snap([theirs(1), pr(2, { reviewRequested: true })]), AT);
    expect(got).toEqual([{ kind: "review_requested", repo: "o/a", number: 1, title: "PR 1", url: "https://github.com/o/a/pull/1", at: AT }]);
    expect(activityOf(snap([theirs(1)]), snap([theirs(1)]), AT)).toEqual([]);
  });

  it("your PR's checks turning red, and back to green when it is not ready to merge yet", () => {
    expect(activityOf(snap([pr(3)]), snap([pr(3, { checks: red, split: "ci_failed" })]), AT).map((a) => a.kind)).toEqual(["checks_failed"]);
    expect(activityOf(snap([pr(3, { checks: red, split: "ci_failed" })]), snap([pr(3, { checks: green, split: "mine" })]), AT).map((a) => a.kind)).toEqual(["checks_passed"]);
  });

  it("ready to merge says so once, in place of checks passing", () => {
    const got = activityOf(snap([pr(4, { checks: red, split: "ci_failed" })]), snap([pr(4, { checks: green, split: "ready_to_merge" })]), AT);
    expect(got.map((a) => a.kind)).toEqual(["ready_to_merge"]);
    expect(activityOf(snap([pr(4, { split: "ready_to_merge" })]), snap([pr(4, { split: "ready_to_merge" })]), AT)).toEqual([]);
  });

  it("changes newly requested on your PR; a PR first seen now raises nothing but a review", () => {
    expect(activityOf(snap([pr(5)]), snap([pr(5, { reviewDecision: "CHANGES_REQUESTED", split: "changes_requested" })]), AT).map((a) => a.kind)).toEqual(["changes_requested"]);
    expect(activityOf(snap([]), snap([pr(6, { checks: red, split: "ci_failed" })]), AT)).toEqual([]);
  });
});

describe("digestOf: one line of what waits on you", () => {
  it("counts reviews, red checks and ready merges, and is null when nothing waits", () => {
    expect(digestOf(snap([theirs(1), theirs(2), pr(3, { checks: red, split: "ci_failed" }), pr(4, { split: "ready_to_merge" })]))).toBe(
      "2 PRs are waiting for your review · 1 of your PRs has failing checks · 1 is ready to merge",
    );
    expect(digestOf(snap([pr(7)]))).toBeNull();
  });
});

describe("changesOf: what the feed records between two polls", () => {
  const WHEN = new Date(AT);
  const kinds = (got: { kind: string }[]) => got.map((g) => g.kind);

  it("gives nothing on the first poll", () => {
    expect(changesOf(snap([], null), snap([theirs(1)]), WHEN)).toEqual([]);
  });

  it("a review asked, with who asked and the team", () => {
    const asked = theirs(1);
    const got = changesOf(snap([]), snap([{ ...asked, reviewRequestedBy: "ana-l", requestedTeam: "o/core" }]), WHEN);
    expect(got).toEqual([{ at: WHEN, kind: "review_requested", repo: "o/a", number: 1, title: "PR 1", url: "https://github.com/o/a/pull/1", actor: "ana-l", payload: { team: "o/core" } }]);
    expect(changesOf(snap([]), snap([asked]), WHEN)[0]).toMatchObject({ actor: null, payload: {} });
  });

  it("a PR first seen gives only a review asked", () => {
    const first = pr(5, { checks: red, split: "ci_failed", commentCount: 3, unresolvedThreads: 2, mergeState: "BEHIND" });
    expect(changesOf(snap([]), snap([first, { ...theirs(6), headSha: "a" }]), WHEN).map((f) => f.number)).toEqual([6]);
    expect(changesOf(snap([]), snap([theirs(6)]), WHEN, new Set(), new Set(["o/a#6"]))).toEqual([]);
  });

  it("checks failed with names, and red suppression as activityOf has it", () => {
    const failed = pr(3, { checks: { ...red, total: 4, failed: [{ name: "lint", state: "FAILURE", url: null }, { name: "test", state: "FAILURE", url: null }] }, split: "ci_failed" });
    const got = changesOf(snap([pr(3)]), snap([failed]), WHEN);
    expect(got).toMatchObject([{ kind: "checks_failed", actor: null, payload: { checks: ["lint", "test"], failed: 2, total: 4 } }]);
    expect(changesOf(snap([pr(3)]), snap([failed]), WHEN, new Set(["o/a#3"]))).toEqual([]);
    expect(kinds(changesOf(snap([failed]), snap([pr(3, { checks: green, split: "mine" })]), WHEN))).toEqual(["checks_passed"]);
    expect(changesOf(snap([failed]), snap([pr(3, { checks: green, split: "ready_to_merge" })]), WHEN).map((f) => f.kind)).toEqual(["ready_to_merge"]);
  });

  it("changes requested names who asked", () => {
    const after = pr(3, { reviewDecision: "CHANGES_REQUESTED", latestReviews: [{ author: "bo", state: "CHANGES_REQUESTED", at: null }] });
    expect(changesOf(snap([pr(3)]), snap([after]), WHEN)).toMatchObject([{ kind: "changes_requested", actor: "bo" }]);
  });

  it("a push with a commit count and without one", () => {
    const a = pr(4, { headSha: "a", commitCount: 2, headAuthor: "mkato", mine: false });
    expect(changesOf(snap([a]), snap([{ ...a, headSha: "b", commitCount: 4 }]), WHEN)).toMatchObject([{ kind: "pushed", actor: "mkato", payload: { commits: 2 } }]);
    const bare = pr(4, { headSha: "a", mine: false });
    expect(changesOf(snap([bare]), snap([{ ...bare, headSha: "b" }]), WHEN)).toMatchObject([{ kind: "pushed", actor: null, payload: {} }]);
    expect(changesOf(snap([a]), snap([a]), WHEN)).toEqual([]);
  });

  it("a new approval per person; an old one is no news", () => {
    const one = { author: "ana", state: "APPROVED" as const, at: null };
    const two = { author: "bo", state: "APPROVED" as const, at: null };
    const a = pr(4, { latestReviews: [one] });
    expect(changesOf(snap([a]), snap([{ ...a, latestReviews: [one, two] }]), WHEN)).toMatchObject([{ kind: "approved", actor: "bo" }]);
    expect(changesOf(snap([a]), snap([a]), WHEN)).toEqual([]);
    expect(changesOf(snap([pr(4)]), snap([a]), WHEN)).toEqual([]);
  });

  it("a comment with its actor and excerpt; two new comments with no actor", () => {
    const a = pr(4, { commentCount: 1 });
    const last = { author: "ana", at: AT, excerpt: "Looks fine" };
    expect(changesOf(snap([a]), snap([{ ...a, commentCount: 2, lastComment: last }]), WHEN)).toMatchObject([{ kind: "commented", actor: "ana", payload: { comments: 1, quote: "Looks fine" } }]);
    expect(changesOf(snap([a]), snap([{ ...a, commentCount: 3, lastComment: last }]), WHEN)).toMatchObject([{ kind: "commented", actor: null, payload: { comments: 2 } }]);
    expect(changesOf(snap([a]), snap([{ ...a, commentCount: 3, lastComment: last }]), WHEN)[0]?.payload.quote).toBeUndefined();
  });

  it("conflicts and behind only on the change", () => {
    const a = pr(4, { baseRef: "develop" });
    expect(changesOf(snap([a]), snap([{ ...a, mergeable: "CONFLICTING" }]), WHEN)).toMatchObject([{ kind: "conflict", payload: { base: "develop" } }]);
    expect(changesOf(snap([{ ...a, mergeState: "DIRTY" }]), snap([{ ...a, mergeState: "DIRTY" }]), WHEN)).toEqual([]);
    expect(changesOf(snap([a]), snap([{ ...a, mergeState: "BEHIND" }]), WHEN)).toMatchObject([{ kind: "behind", payload: { base: "develop" } }]);
    expect(changesOf(snap([{ ...a, mergeState: "BEHIND" }]), snap([{ ...a, mergeState: "BEHIND" }]), WHEN)).toEqual([]);
  });

  it("threads rose", () => {
    const a = pr(4, { unresolvedThreads: 1 });
    expect(changesOf(snap([a]), snap([{ ...a, unresolvedThreads: 3 }]), WHEN)).toMatchObject([{ kind: "threads", payload: { threads: 2 } }]);
    expect(changesOf(snap([a]), snap([{ ...a, unresolvedThreads: 0 }]), WHEN)).toEqual([]);
  });
});

describe("pushesOf: pushes on PRs you reviewed", () => {
  const WHEN = new Date(AT);
  const reviewed = pr(7, { mine: false, author: "them", headSha: "a", commitCount: 1, headAuthor: "them", myReview: { state: "APPROVED", submittedAt: AT } });
  const moved = { ...reviewed, headSha: "b", commitCount: 3 };

  it("records a push on a PR you reviewed", () => {
    expect(pushesOf(snap([reviewed]), snap([moved]), WHEN)).toMatchObject([{ kind: "pushed", actor: "them", payload: { commits: 2, reviewed: true } }]);
  });

  it("records none on your own PR or one you did not review", () => {
    expect(pushesOf(snap([{ ...reviewed, mine: true }]), snap([{ ...moved, mine: true }]), WHEN)).toEqual([]);
    expect(pushesOf(snap([{ ...reviewed, myReview: null }]), snap([{ ...moved, myReview: null }]), WHEN)).toEqual([]);
  });

  it("records none for a key the inbox holds", () => {
    expect(pushesOf(snap([reviewed]), snap([moved]), WHEN, new Set(["o/a#7"]))).toEqual([]);
  });
});
