import { describe, expect, it } from "vitest";

import type { PullRequest } from "@hardness/contracts";

import { type PrNode, actionsOf, canPush, firstOnPr, fromGraphQl, needsMe, prFields, splitOf, summarizeChecks, updatedSinceReview, whyBlocked, worksOnPr } from "../pull-request.ts";

const checkRun = (name: string, status: string, conclusion: string | null) => ({
  __typename: "CheckRun",
  name,
  status,
  conclusion,
  detailsUrl: `https://github.com/o/a/actions/runs/1/job/${name}`,
});
const statusContext = (context: string, state: string) => ({ __typename: "StatusContext", context, state, targetUrl: null });

function node(overrides: Partial<PrNode> & { contexts?: unknown[] } = {}): PrNode {
  const { contexts, ...rest } = overrides;
  return {
    number: 12,
    title: "Export CSV",
    url: "https://github.com/o/a/pull/12",
    isDraft: false,
    updatedAt: "2026-10-27T10:00:00Z",
    baseRefName: "main",
    headRefName: "feat/export",
    author: { login: "me" },
    headRepository: { nameWithOwner: "o/a" },
    reviewDecision: null,
    mergeable: "MERGEABLE",
    reviewRequests: { nodes: [] },
    reviewThreads: { nodes: [] },
    commits: {
      nodes: [{ commit: { statusCheckRollup: contexts ? { state: "x", contexts: { nodes: contexts as never } } : null } }],
    },
    ...rest,
  };
}

const facts = (overrides: Partial<PrNode> & { contexts?: unknown[] } = {}, me = "me") => fromGraphQl(node(overrides), "o/a", me, []);

const green = [checkRun("build", "COMPLETED", "SUCCESS"), checkRun("test", "COMPLETED", "SUCCESS")];
const red = [checkRun("build", "COMPLETED", "SUCCESS"), checkRun("lint", "COMPLETED", "FAILURE")];
const running = [checkRun("build", "IN_PROGRESS", null)];

describe("fromGraphQl", () => {
  it("keeps the reader's latest submitted review, and none for a pending one or an older node", () => {
    const review = { state: "APPROVED" as const, submittedAt: "2026-10-27T09:00:00Z" };
    expect(facts({ viewerLatestReview: review }).myReview).toEqual(review);
    expect(facts({ viewerLatestReview: { state: "PENDING" as never, submittedAt: null } }).myReview).toBeNull();
    expect(facts({}).myReview).toBeNull();
    expect(prFields({ requests: 1, threads: 1, contexts: 1 })).toContain("viewerLatestReview{state submittedAt}");
  });

  it("flags a PR with a commit after the reader's review", () => {
    const viewerLatestReview = { state: "COMMENTED" as const, submittedAt: "2026-10-27T09:00:00Z" };
    const commits = (committedDate: string) => ({ nodes: [{ commit: { committedDate, statusCheckRollup: null } }] });
    const them = { author: { login: "them" } };
    expect(facts({ ...them, viewerLatestReview, commits: commits("2026-10-27T10:00:00Z") }).updatedSinceMyReview).toBe(true);
    expect(facts({ ...them, commits: commits("2026-10-27T10:00:00Z") }).updatedSinceMyReview).toBe(false);
  });

  it("keeps GitHub's author association of the PR, and none when the node has none", () => {
    expect(facts({ authorAssociation: "FIRST_TIME_CONTRIBUTOR" }).authorAssociation).toBe("FIRST_TIME_CONTRIBUTOR");
    expect(facts({}).authorAssociation).toBeUndefined();
    expect(prFields({ requests: 1, threads: 1, contexts: 1 })).toContain("authorAssociation");
  });

  it("counts CheckRuns and StatusContexts alike and keeps the failed ones", () => {
    const pr = facts({ contexts: [checkRun("build", "COMPLETED", "SUCCESS"), statusContext("lint", "FAILURE"), checkRun("e2e", "QUEUED", null)] });
    expect(pr.checks).toEqual({
      state: "failure",
      passed: 1,
      total: 3,
      failed: [{ name: "lint", state: "FAILURE", url: null }],
      all: [
        { name: "build", state: "SUCCESS", url: "https://github.com/o/a/actions/runs/1/job/build" },
        { name: "lint", state: "FAILURE", url: null },
        { name: "e2e", state: "QUEUED", url: "https://github.com/o/a/actions/runs/1/job/e2e" },
      ],
    });
    expect(facts({ contexts: green }).checks.state).toBe("success");
    expect(facts({ contexts: running }).checks.state).toBe("pending");
    expect(facts({}).checks).toEqual({ state: "none", passed: 0, total: 0, failed: [], all: [] });
    expect(facts({ contexts: [checkRun("docs", "COMPLETED", "SKIPPED")] }).checks.state).toBe("success");
  });

  it("maps the head commit, its date, the node id and the body, and null when a fixture has none", () => {
    const oid = "9c1f0e2a7b3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f";
    const pr = facts({ id: "PR_node1", body: "Depends on #7", commits: { nodes: [{ commit: { oid, committedDate: "2026-11-01T09:00:00Z", statusCheckRollup: null } }] } });
    expect(pr).toMatchObject({ headSha: oid, headCommittedAt: "2026-11-01T09:00:00Z", nodeId: "PR_node1", body: "Depends on #7" });
    expect(facts({})).toMatchObject({ headSha: null, headCommittedAt: null, nodeId: null, body: null });
  });

  it("knows whose PR it is, who was asked, and whether the head is a fork", () => {
    expect(facts({}).mine).toBe(true);
    expect(facts({ author: { login: "them" } }).mine).toBe(false);
    expect(facts({ author: { login: "them" }, reviewRequests: { nodes: [{ requestedReviewer: { login: "me" } }] } }).reviewRequested).toBe(true);
    expect(fromGraphQl(node({ author: { login: "them" }, reviewRequests: { nodes: [{ requestedReviewer: { slug: "core" } }] } }), "o/a", "me", ["core"]).reviewRequested).toBe(true);
    expect(facts({ reviewRequests: { nodes: [{ requestedReviewer: { login: "someone" } }] } }).reviewRequested).toBe(false);
    expect(facts({ headRepository: { nameWithOwner: "someone/a" } }).fromFork).toBe(true);
    expect(facts({ headRepository: null }).fromFork).toBe(true);
    expect(facts({}).fromFork).toBe(false);
  });

  it("counts only the unresolved threads and carries the rest verbatim", () => {
    const pr = facts({ reviewThreads: { nodes: [{ isResolved: true }, { isResolved: false }, { isResolved: false }] }, reviewDecision: "APPROVED" });
    expect(pr.unresolvedThreads).toBe(2);
    expect(pr).toMatchObject({ repo: "o/a", number: 12, headRef: "feat/export", baseRef: "main", author: "me", reviewDecision: "APPROVED", updatedAt: "2026-10-27T10:00:00Z" });
  });
});

describe("splitOf", () => {
  const mine = (overrides: Partial<PrNode> & { contexts?: unknown[] } = {}) => splitOf(facts(overrides));
  const theirs = (overrides: Partial<PrNode> & { contexts?: unknown[] } = {}) => splitOf(facts({ author: { login: "them" }, ...overrides }));
  const asked = { reviewRequests: { nodes: [{ requestedReviewer: { login: "me" } }] } };

  it("a teammate's PR asking for my review is Review requested, even with red CI or a draft", () => {
    expect(theirs(asked)).toBe("review_requested");
    expect(theirs({ ...asked, contexts: red })).toBe("review_requested");
    expect(theirs({ ...asked, isDraft: true })).toBe("review_requested");
    expect(theirs({})).toBe("mine");
  });

  it("my PRs: CI failed, then changes requested, then ready, then CI running, then mine", () => {
    expect(mine({ contexts: red, reviewDecision: "CHANGES_REQUESTED" })).toBe("ci_failed");
    expect(mine({ contexts: green, reviewDecision: "CHANGES_REQUESTED" })).toBe("changes_requested");
    expect(mine({ contexts: green, reviewDecision: "APPROVED", reviewThreads: { nodes: [{ isResolved: false }] } })).toBe("changes_requested");
    expect(mine({ contexts: green, reviewDecision: "APPROVED" })).toBe("ready_to_merge");
    expect(mine({ reviewDecision: "APPROVED" })).toBe("ready_to_merge");
    expect(mine({ contexts: green, reviewDecision: "APPROVED", mergeable: "CONFLICTING" })).toBe("mine");
    expect(mine({ contexts: running, reviewDecision: "APPROVED" })).toBe("ci_running");
    expect(mine({ contexts: green, reviewDecision: "REVIEW_REQUIRED" })).toBe("mine");
  });

  it("a repo that asks for no review has no decision at all: green and mergeable is ready", () => {
    expect(mine({ contexts: green })).toBe("ready_to_merge");
    expect(mine({ contexts: green, mergeable: "CONFLICTING" })).toBe("mine");
    expect(mine({ contexts: green, isDraft: true })).toBe("mine");
    expect(mine({ contexts: green, reviewThreads: { nodes: [{ isResolved: false }] } })).toBe("changes_requested");
    expect(mine({ contexts: running })).toBe("ci_running");
  });

  it("a draft of mine is never ready", () => {
    expect(mine({ contexts: green, reviewDecision: "APPROVED", isDraft: true })).toBe("mine");
    expect(mine({ contexts: red, isDraft: true })).toBe("ci_failed");
  });
});

describe("GitHub's merge state decides ready to merge", () => {
  const mine = (overrides: Partial<PrNode> & { contexts?: unknown[] } = {}) => splitOf(facts(overrides));
  const withState = (mergeStateStatus: string, over: Record<string, unknown> = {}) => mine({ contexts: green, ...over, mergeStateStatus } as never);

  it("CLEAN and HAS_HOOKS are ready whatever the review decision says, because GitHub says the button works", () => {
    expect(withState("CLEAN")).toBe("ready_to_merge");
    expect(withState("HAS_HOOKS", { reviewDecision: null })).toBe("ready_to_merge");
    expect(withState("CLEAN", { reviewDecision: "REVIEW_REQUIRED" })).toBe("ready_to_merge");
  });

  it("BLOCKED, BEHIND and DIRTY are not, even approved and green", () => {
    for (const state of ["BLOCKED", "BEHIND", "DIRTY", "DRAFT"]) {
      expect(withState(state, { reviewDecision: "APPROVED" }), state).toBe("mine");
    }
  });

  it("UNSTABLE is ready only when nothing is still running", () => {
    expect(withState("UNSTABLE")).toBe("ready_to_merge");
    expect(mine({ contexts: running, mergeStateStatus: "UNSTABLE" } as never)).toBe("ci_running");
  });

  it("a draft is never ready, and an unresolved thread still sends it to changes requested", () => {
    expect(withState("CLEAN", { isDraft: true })).toBe("mine");
    expect(withState("CLEAN", { reviewThreads: { nodes: [{ isResolved: false }] } })).toBe("changes_requested");
  });
});

describe("needsMe and canPush", () => {
  it("four splits need you; pushing needs a checkout and no fork", () => {
    expect(["review_requested", "ready_to_merge", "ci_failed", "changes_requested"].every((s) => needsMe(s as never))).toBe(true);
    expect(needsMe("ci_running")).toBe(false);
    expect(needsMe("mine")).toBe(false);
    expect(canPush({ fromFork: false, localPath: "/r/a" })).toBe(true);
    expect(canPush({ fromFork: true, localPath: "/r/a" })).toBe(false);
    expect(canPush({ fromFork: false, localPath: null })).toBe(false);
  });
});

describe("when a PR began waiting, and whether its threads were read in full", () => {
  it("carries when it was opened, and falls back on its last update when a fixture has none", () => {
    expect(facts({ createdAt: "2026-10-20T08:00:00Z" }).createdAt).toBe("2026-10-20T08:00:00Z");
    expect(facts({}).createdAt).toBe("2026-10-27T10:00:00Z");
    expect(prFields({ requests: 1, threads: 1, contexts: 1 })).toContain("createdAt");
  });

  it("says when your review was last asked, by you or a team you are in, and null when it was not", () => {
    const asked = (login: string | null, slug: string | null, createdAt: string) => ({ createdAt, requestedReviewer: login ? { login } : slug ? { slug } : null });
    const timelineItems = { nodes: [asked("me", null, "2026-10-21T09:00:00Z"), asked("other", null, "2026-10-23T09:00:00Z"), asked(null, "core", "2026-10-22T09:00:00Z")] };
    const pr = fromGraphQl(node({ author: { login: "them" }, timelineItems }), "o/a", "me", ["core"]);
    expect(pr.reviewRequestedAt).toBe("2026-10-22T09:00:00Z");
    expect(facts({ timelineItems: { nodes: [asked("other", null, "2026-10-23T09:00:00Z")] } }).reviewRequestedAt).toBeNull();
    expect(facts({}).reviewRequestedAt).toBeNull();
    expect(prFields({ requests: 1, threads: 1, contexts: 1 })).toContain("REVIEW_REQUESTED_EVENT");
  });

  it("knows threads were cut short when GitHub counts more than it listed, and sends such a PR of yours to changes requested", () => {
    expect(facts({ reviewThreads: { totalCount: 1, nodes: [{ isResolved: true }] } }).threadsComplete).toBe(true);
    expect(facts({}).threadsComplete).toBe(true);
    const cut = facts({ contexts: green, reviewDecision: "APPROVED", reviewThreads: { totalCount: 140, nodes: [{ isResolved: true }] } });
    expect(cut.threadsComplete).toBe(false);
    expect(splitOf(cut)).toBe("changes_requested");
    expect(prFields({ requests: 1, threads: 1, contexts: 1 })).toContain("totalCount");
  });
});

describe("actionsOf: each action, and why it can't run", () => {
  const base = (over: Partial<PullRequest> = {}): Omit<PullRequest, "actions"> => {
    const f = facts({ contexts: red });
    const pr = { ...f, split: splitOf(f), localPath: "/r/a", task: null, ...over };
    return { ...pr, split: over.split ?? splitOf(pr) };
  };
  const reasons = (pr: Omit<PullRequest, "actions">) => Object.fromEntries(actionsOf(pr).map((a) => [a.action, a.reason]));

  it("lists every action in the menu's order, allowed exactly when nothing stands in the way", () => {
    const got = actionsOf(base());
    expect(got.map((a) => a.action)).toEqual(["ci_fix", "address", "review", "merge", "close"]);
    for (const a of got) expect(a.allowed).toBe(a.reason === null);
  });

  it("my red PR: Fix CI runs; the rest say why, in the TUI's words", () => {
    expect(reasons(base())).toEqual({
      ci_fix: null,
      address: "no unresolved threads",
      review: "review is for other people's PRs",
      merge: "a check is red",
      close: null,
    });
  });

  it("Merge is off in GitHub's words when its merge state says so, and on only when ready to merge", () => {
    expect(reasons(base({ mergeState: "BEHIND" })).merge).toBe("GitHub: the branch is behind its base; update it first");
    expect(reasons(base({ mergeState: "BLOCKED" })).merge).toBe("GitHub: blocked, a required review or check is still missing");
    expect(reasons(base({ split: "ready_to_merge" })).merge).toBeNull();
  });

  it("a task at work blocks every dispatch and Close; a card only watching the PR blocks nothing", () => {
    const busy = reasons(base({ task: { id: "t1", state: "ci_watch", route: "ci_fix" } }));
    expect([busy.ci_fix, busy.address, busy.review, busy.close]).toEqual(Array(4).fill("a task is already running for it"));
    expect(reasons(base({ task: { id: "t1", state: "pr_watch", route: "ci_fix" } })).ci_fix).toBeNull();
    // A ticket a session holds runs nothing here: the client adds its own session's busy.
    expect(reasons(base({ task: { id: "t1", state: "in_session", route: "ci_fix" } })).ci_fix).toBeNull();
  });

  it("no checkout: the agents wait for a clone, and say whether a clone is all they need", () => {
    const got = actionsOf(base({ localPath: null }));
    const fix = got.find((a) => a.action === "ci_fix")!;
    expect(fix).toMatchObject({ allowed: false, reason: "no checkout", needsClone: true });
    expect(got.find((a) => a.action === "review")).toMatchObject({ reason: "no checkout", needsClone: false });
    expect(got.find((a) => a.action === "close")!.needsClone).toBe(false);
    // A fork can't be pushed to, cloned or not: that is its reason, and no clone would help.
    expect(actionsOf(base({ localPath: null, fromFork: true })).find((a) => a.action === "ci_fix")).toMatchObject({ reason: "the head is in a fork; nothing can push to it", needsClone: false });
  });

  it("someone else's PR: review only, never close, threads or a fix on a fork", () => {
    const theirs = reasons(base({ mine: false, reviewRequested: true, fromFork: true }));
    expect(theirs).toMatchObject({
      review: null,
      close: "closing is for your own PRs",
      address: "the head is in a fork; nothing can push to it",
      ci_fix: "the head is in a fork; nothing can push to it",
    });
  });

  it("Fix CI wants a red check; Answer threads wants a thread open or a change asked", () => {
    const green = base({ checks: { state: "success", passed: 1, total: 1, failed: [], all: [] } });
    expect(reasons(green).ci_fix).toBe("checks are green");
    expect(reasons(base({ checks: { state: "pending", passed: 0, total: 1, failed: [], all: [] } })).ci_fix).toBe("checks are still running");
    expect(reasons(base({ checks: { state: "none", passed: 0, total: 0, failed: [], all: [] } })).ci_fix).toBe("there are no checks");
    expect(reasons(base({ unresolvedThreads: 2 })).address).toBeNull();
    expect(reasons(base({ reviewDecision: "CHANGES_REQUESTED" })).address).toBeNull();
    // Threads cut short with none open among those read: Answer threads would find nothing, so it says why instead of offering it.
    expect(reasons(base({ threadsComplete: false })).address).toBe("not every review thread could be read; check them on GitHub");
    expect(reasons(base({ threadsComplete: false, unresolvedThreads: 1 })).address).toBeNull();
  });
});

describe("the task shown on a PR's row", () => {
  it("is one that runs, never first one that only watches or that a session holds", () => {
    const of = (...states: ("pr_watch" | "in_session" | "ci_watch")[]) => firstOnPr(states.map((state) => ({ state })))?.state;
    expect(of("pr_watch", "in_session", "ci_watch")).toBe("ci_watch");
    expect(of("in_session", "pr_watch")).toBe("in_session");
    expect(of()).toBeUndefined();
    expect([worksOnPr("ci_watch"), worksOnPr("pr_watch"), worksOnPr("in_session")]).toEqual([true, false, false]);
  });
});

describe("updatedSinceReview", () => {
  const base = { myReview: { state: "APPROVED" as const, submittedAt: "2026-10-27T09:00:00Z" }, mine: false, isDraft: false, headCommittedAt: "2026-10-27T10:00:00Z" };
  it("is true for a commit later than the review", () => expect(updatedSinceReview(base)).toBe(true));
  it("is false without a review, on your own PR, on a draft, or without a head date", () => {
    expect(updatedSinceReview({ ...base, myReview: null })).toBe(false);
    expect(updatedSinceReview({ ...base, mine: true })).toBe(false);
    expect(updatedSinceReview({ ...base, isDraft: true })).toBe(false);
    expect(updatedSinceReview({ ...base, headCommittedAt: null })).toBe(false);
  });
  it("is false for a commit as old as or older than the review", () => {
    expect(updatedSinceReview({ ...base, headCommittedAt: "2026-10-27T09:00:00Z" })).toBe(false);
    expect(updatedSinceReview({ ...base, headCommittedAt: "2026-10-27T08:00:00Z" })).toBe(false);
  });
});

describe("prFields: the cheap facts", () => {
  const limits = { requests: 1, threads: 1, contexts: 1 };

  it("asks isRequired only with `required`", () => {
    expect(prFields({ ...limits, required: true })).toContain("isRequired(pullRequestNumber:$number)");
    expect(prFields(limits)).not.toContain("isRequired");
  });

  it("asks the facts beside the old ones", () => {
    const q = prFields(limits);
    for (const part of ["additions deletions changedFiles", "comments(last:1){totalCount nodes{author{login} createdAt bodyText}}", "commits(last:1){totalCount", "author{user{login}}", "combinedSlug", "actor{login}"]) {
      expect(q).toContain(part);
    }
  });

  it("limits labels and reviews, 10 when left out", () => {
    expect(prFields(limits)).toContain("labels(first:10)");
    expect(prFields(limits)).toContain("latestOpinionatedReviews(first:10)");
    const q = prFields({ ...limits, labels: 5, reviews: 3 });
    expect(q).toContain("labels(first:5)");
    expect(q).toContain("latestOpinionatedReviews(first:3)");
  });
});

describe("fromGraphQl: the cheap facts", () => {
  const user = (login: string) => ({ __typename: "User", login });
  const team = (slug: string, combinedSlug?: string) => ({ __typename: "Team", slug, ...(combinedSlug ? { combinedSlug } : {}) });
  const full = (overrides: Partial<PrNode> = {}): Partial<PrNode> => ({
    additions: 10,
    deletions: 4,
    changedFiles: 3,
    comments: { totalCount: 2, nodes: [{ author: { login: "kim" }, createdAt: "2026-10-27T09:00:00Z", bodyText: "> ## Looks fine\nsecond line" }] },
    labels: { nodes: [{ name: "bug", color: "d73a4a" }] },
    latestOpinionatedReviews: {
      nodes: [
        { author: { login: "ana" }, state: "APPROVED", submittedAt: "2026-10-27T08:00:00Z" },
        { author: { login: "bo" }, state: "CHANGES_REQUESTED", submittedAt: null },
        { author: { login: "cy" }, state: "COMMENTED", submittedAt: "2026-10-27T08:30:00Z" },
      ],
    },
    commits: { totalCount: 5, nodes: [{ commit: { author: { user: { login: "dev" } }, statusCheckRollup: null } }] },
    reviewRequests: { nodes: [{ requestedReviewer: user("zed") }, { requestedReviewer: team("core", "o/core") }] },
    timelineItems: { nodes: [] },
    ...overrides,
  });

  it("fills each fact from a node that carries every field", () => {
    const pr = facts(full());
    expect(pr).toMatchObject({
      additions: 10,
      deletions: 4,
      changedFiles: 3,
      commentCount: 2,
      commitCount: 5,
      headAuthor: "dev",
      labels: [{ name: "bug", color: "d73a4a" }],
      requestedReviewers: [
        { login: "zed", team: null },
        { login: null, team: "o/core" },
      ],
      requestedTeam: null,
      lastComment: { author: "kim", at: "2026-10-27T09:00:00Z", excerpt: "Looks fine" },
    });
  });

  it("adds no key for an old fixture", () => {
    const keys = Object.keys(facts({}));
    for (const key of ["additions", "deletions", "changedFiles", "commentCount", "commitCount", "headAuthor", "labels", "requestedReviewers", "requestedTeam", "reviewRequestedBy", "latestReviews", "lastComment", "blocker"]) {
      expect(keys).not.toContain(key);
    }
  });

  it("names the team only when no request names you", () => {
    const teamOnly = { reviewRequests: { nodes: [{ requestedReviewer: team("core", "o/core") }] } };
    const viaTeam = fromGraphQl(node(full(teamOnly)), "o/a", "me", ["core"]);
    expect(viaTeam.requestedTeam).toBe("o/core");
    expect(viaTeam.reviewRequested).toBe(true);
    const direct = fromGraphQl(node(full({ reviewRequests: { nodes: [{ requestedReviewer: team("core") }, { requestedReviewer: user("me") }] } })), "o/a", "me", ["core"]);
    expect(direct.requestedTeam).toBeNull();
    expect(fromGraphQl(node(full(teamOnly)), "o/a", "me", []).requestedTeam).toBeNull();
    expect(fromGraphQl(node(full({ reviewRequests: { nodes: [{ requestedReviewer: team("core") }] } })), "o/a", "me", ["core"]).requestedTeam).toBe("core");
  });

  it("takes reviewRequestedBy from the latest request event that names you", () => {
    const event = (createdAt: string, who: string, actor: string | null) => ({ createdAt, requestedReviewer: user(who), actor: actor ? { login: actor } : null });
    const nodes = [event("2026-10-27T08:00:00Z", "me", "old"), event("2026-10-27T09:00:00Z", "me", "new"), event("2026-10-27T10:00:00Z", "other", "late")];
    expect(facts(full({ timelineItems: { nodes } })).reviewRequestedBy).toBe("new");
    expect(facts(full({ timelineItems: { nodes: [event("2026-10-27T08:00:00Z", "me", null)] } })).reviewRequestedBy).toBeNull();
  });

  it("keeps the latest reviews that approved or asked for changes, and drops COMMENTED", () => {
    expect(facts(full()).latestReviews).toEqual([
      { author: "ana", state: "APPROVED", at: "2026-10-27T08:00:00Z" },
      { author: "bo", state: "CHANGES_REQUESTED", at: null },
    ]);
  });

  it("cuts the comment excerpt to 140 characters of its first line with words", () => {
    const comment = (bodyText: string) => facts(full({ comments: { totalCount: 1, nodes: [{ author: null, createdAt: "t", bodyText }] } })).lastComment;
    expect(comment("\n\n- * # > x".padEnd(300, "y"))?.excerpt).toHaveLength(140);
    expect(comment("> quoted")?.excerpt).toBe("quoted");
    expect(comment("a".repeat(200))?.excerpt).toBe("a".repeat(140));
    expect(comment("   ")).toBeNull();
    expect(comment("hi")?.author).toBe("ghost");
    expect(facts(full({ comments: { totalCount: 0, nodes: [] } })).lastComment).toBeNull();
  });
});

describe("summarizeChecks: required", () => {
  it("keeps isRequired on a check only when its node has it", () => {
    const sum = summarizeChecks([
      { ...checkRun("build", "COMPLETED", "FAILURE"), isRequired: true },
      { ...statusContext("lint", "FAILURE"), isRequired: false },
      checkRun("e2e", "COMPLETED", "SUCCESS"),
    ] as never);
    expect(sum.failed.map((c) => c.required)).toEqual([true, false]);
    expect(sum.all[2]).not.toHaveProperty("required");
  });
});

describe("whyBlocked", () => {
  const base = (overrides: Partial<PullRequest> = {}) => ({ ...facts({}), split: "mine", localPath: null, task: null, ...overrides }) as Omit<PullRequest, "actions" | "blocker">;
  const failedCheck = (name: string, required?: boolean | null) => ({ name, state: "FAILURE", url: null, ...(required === undefined ? {} : { required }) });
  const checks = (failed: ReturnType<typeof failedCheck>[], pending: string[] = []) => ({
    state: failed.length ? ("failure" as const) : pending.length ? ("pending" as const) : ("success" as const),
    passed: 1,
    total: 1 + failed.length + pending.length,
    failed,
    all: [{ name: "ok", state: "SUCCESS", url: null }, ...failed, ...pending.map((name) => ({ name, state: "QUEUED", url: null }))],
  });

  it("returns null when nothing stands in the way", () => {
    expect(whyBlocked(base())).toBeNull();
  });

  it("draft beats a review asked", () => {
    expect(whyBlocked(base({ isDraft: true, reviewRequested: true }))).toEqual({ kind: "draft", reason: "still a draft", checks: [], who: [] });
    expect(whyBlocked(base({ mergeState: "DRAFT" }))?.kind).toBe("draft");
  });

  it("a review asked beats a red check, and names the team", () => {
    const pr = base({ mine: false, reviewRequested: true, checks: checks([failedCheck("lint")]) });
    expect(whyBlocked(pr)).toEqual({ kind: "review_asked", reason: "waiting on your review", checks: [], who: [] });
    expect(whyBlocked({ ...pr, requestedTeam: "o/core" })?.who).toEqual(["@o/core"]);
    expect(whyBlocked({ ...pr, mine: true })?.kind).toBe("check_failed");
  });

  it("names the failed checks, the required first, and ignores one that is not required", () => {
    expect(whyBlocked(base({ checks: checks([failedCheck("lint")]) }))).toEqual({ kind: "check_failed", reason: "lint failed", checks: ["lint"], who: [] });
    const two = whyBlocked(base({ checks: checks([failedCheck("a", false), failedCheck("b", true), failedCheck("c", null)]) }));
    expect(two).toMatchObject({ reason: "2 checks failed", checks: ["b", "c"] });
    expect(whyBlocked(base({ checks: checks([failedCheck("a", false)]) }))).toBeNull();
    const noList = { ...checks([]), state: "failure" as const };
    expect(whyBlocked(base({ checks: noList }))).toMatchObject({ kind: "check_failed", reason: "a check failed", checks: [] });
  });

  it("words one, two and many people who asked for changes", () => {
    const review = (author: string) => ({ author, state: "CHANGES_REQUESTED" as const, at: null });
    const pr = (authors: string[]) => base({ reviewDecision: "CHANGES_REQUESTED", latestReviews: [{ author: "ok", state: "APPROVED", at: null }, ...authors.map(review)] });
    expect(whyBlocked(pr(["jrocha"]))).toEqual({ kind: "changes_requested", reason: "jrocha asked for changes", checks: [], who: ["jrocha"] });
    expect(whyBlocked(pr(["a", "b"]))?.reason).toBe("a and b asked for changes");
    expect(whyBlocked(pr(["a", "b", "c"]))?.reason).toBe("3 people asked for changes");
    expect(whyBlocked(pr([]))).toMatchObject({ reason: "changes were asked", who: [] });
  });

  it("counts open threads, and says so when they were cut short", () => {
    expect(whyBlocked(base({ unresolvedThreads: 1 }))).toMatchObject({ kind: "threads_open", reason: "1 thread is open" });
    expect(whyBlocked(base({ unresolvedThreads: 3 }))?.reason).toBe("3 threads are open");
    expect(whyBlocked(base({ threadsComplete: false }))).toMatchObject({ kind: "threads_open", reason: "threads may be open" });
  });

  it("conflicts by mergeable and by DIRTY, with the base named", () => {
    expect(whyBlocked(base({ mergeable: "CONFLICTING" }))).toMatchObject({ kind: "conflicts", reason: "the branch has conflicts with main" });
    expect(whyBlocked(base({ mergeState: "DIRTY", baseRef: "" }))?.reason).toBe("the branch has conflicts with its base");
  });

  it("behind", () => {
    expect(whyBlocked(base({ mergeState: "BEHIND" }))).toMatchObject({ kind: "behind", reason: "the branch is behind main" });
  });

  it("names the checks that still run", () => {
    expect(whyBlocked(base({ checks: checks([], ["e2e"]) }))).toEqual({ kind: "checks_running", reason: "checks are still running", checks: ["e2e"], who: [] });
  });

  it("a missing review names who is asked, a team as @team", () => {
    const pr = base({ reviewDecision: "REVIEW_REQUIRED", requestedReviewers: [{ login: "zed", team: null }, { login: null, team: "o/core" }] });
    expect(whyBlocked(pr)).toEqual({ kind: "review_missing", reason: "a review is still missing", checks: [], who: ["zed", "@o/core"] });
    expect(whyBlocked(base({ reviewDecision: "REVIEW_REQUIRED" }))?.who).toEqual([]);
  });

  it("blocked, last", () => {
    expect(whyBlocked(base({ mergeState: "BLOCKED" }))).toEqual({ kind: "blocked", reason: "a rule of the repository still waits", checks: [], who: [] });
  });
});
