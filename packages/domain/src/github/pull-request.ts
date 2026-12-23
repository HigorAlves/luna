// A pull request as the inbox shows it: the GraphQL node the host fetched, mapped to the
// board's shape and placed in one split. Pure: no I/O, so every rule is unit tested.
import type { ChecksState, PrActionState, PrBlocker, PrCheck, PrFacts, PrMenuAction, PrReview, PrSplit, PullRequest } from "@hardness/contracts";

import { checkVerdict } from "./pr-checks.ts";

export type { PrFacts };

/** How many of each nested list a PR's fields read. A query for one PR can afford a hundred; the bulk one reads hundreds of PRs a call and keeps GitHub's node limit and cost low. */
export interface PrFieldLimits {
  requests: number;
  threads: number;
  contexts: number;
  /** Labels read; 10 when left out. */
  labels?: number;
  /** Latest opinionated reviews read; 10 when left out. */
  reviews?: number;
  /** Ask each check whether it is required (`isRequired(pullRequestNumber:$number)`). Only a query with `$number` can; false when left out. */
  required?: boolean;
}

/** The fields of a PR the inbox needs, shared by the per-PR query and the bulk one so both map through `fromGraphQl` alike. */
export const prFields = ({ requests, threads, contexts, labels = 10, reviews = 10, required = false }: PrFieldLimits): string => {
  const isRequired = required ? " isRequired(pullRequestNumber:$number)" : "";
  return `id number title body url isDraft createdAt updatedAt baseRefName headRefName
    author{login} authorAssociation headRepository{nameWithOwner} viewerLatestReview{state submittedAt}
    reviewDecision mergeable mergeStateStatus
    additions deletions changedFiles
    comments(last:1){totalCount nodes{author{login} createdAt bodyText}}
    labels(first:${labels}){nodes{name color}}
    latestOpinionatedReviews(first:${reviews}){nodes{author{login} state submittedAt}}
    reviewRequests(first:${requests}){nodes{requestedReviewer{__typename ... on User{login} ... on Team{slug combinedSlug}}}}
    timelineItems(itemTypes:[REVIEW_REQUESTED_EVENT],last:10){nodes{... on ReviewRequestedEvent{createdAt actor{login} requestedReviewer{__typename ... on User{login} ... on Team{slug combinedSlug}}}}}
    reviewThreads(first:${threads}){totalCount pageInfo{hasNextPage endCursor} nodes{isResolved}}
    commits(last:1){totalCount nodes{commit{oid committedDate author{user{login}} statusCheckRollup{state contexts(first:${contexts}){nodes{__typename
      ... on CheckRun{name status conclusion detailsUrl${isRequired}}
      ... on StatusContext{context state targetUrl${isRequired}}}}}}}}`;
};

/** One GraphQL query per PR: everything the inbox needs about it. Variables: owner, name, number. */
export const PR_QUERY = `query($owner:String!,$name:String!,$number:Int!){
  repository(owner:$owner,name:$name){ pullRequest(number:$number){
    ${prFields({ requests: 50, threads: 100, contexts: 100, required: true })}
  } } }`;

export interface CheckRunNode {
  __typename: "CheckRun";
  name: string;
  status: string;
  conclusion: string | null;
  detailsUrl: string | null;
  /** Present when the query asked (`required`). */
  isRequired?: boolean | null;
}

export interface StatusContextNode {
  __typename: "StatusContext";
  context: string;
  state: string;
  targetUrl: string | null;
  isRequired?: boolean | null;
}

/** A requested reviewer: `__typename` is absent from older fixtures. */
interface ReviewerNode {
  __typename?: string;
  login?: string;
  slug?: string;
  combinedSlug?: string;
}

/** The `pullRequest` object `PR_QUERY` answers with. */
export interface PrNode {
  /** The GraphQL node id; absent from older fixtures. */
  id?: string | null;
  number: number;
  title: string;
  /** Absent from older fixtures; the review pack reads it. */
  body?: string | null;
  url: string;
  isDraft: boolean;
  /** Absent from older fixtures. */
  createdAt?: string | null;
  updatedAt: string;
  baseRefName: string;
  headRefName: string;
  author: { login: string } | null;
  /** GitHub's `authorAssociation` of the PR's author; absent from older fixtures. */
  authorAssociation?: string | null;
  /** Null when the fork the head lived in was deleted. */
  headRepository: { nameWithOwner: string } | null;
  reviewDecision: PullRequest["reviewDecision"];
  mergeable: PullRequest["mergeable"];
  /** Absent from older fixtures. */
  mergeStateStatus?: PullRequest["mergeState"] | null;
  /** The latest review by the account that read the PR; absent from older fixtures. */
  viewerLatestReview?: { state: string; submittedAt: string | null } | null;
  reviewRequests: { nodes: Array<{ requestedReviewer: ReviewerNode | null }> };
  /** When a review was asked of whom, and by whom; absent from older fixtures. */
  timelineItems?: { nodes: Array<{ createdAt?: string; actor?: { login: string } | null; requestedReviewer?: ReviewerNode | null }> } | null;
  /** The cheap facts below are absent from older fixtures. */
  additions?: number | null;
  deletions?: number | null;
  changedFiles?: number | null;
  comments?: { totalCount: number; nodes: Array<{ author: { login: string } | null; createdAt: string; bodyText: string }> } | null;
  labels?: { nodes: Array<{ name: string; color: string }> } | null;
  latestOpinionatedReviews?: { nodes: Array<{ author: { login: string } | null; state: string; submittedAt: string | null }> } | null;
  /** `totalCount` is absent from older fixtures, which read as complete. */
  reviewThreads: { totalCount?: number; pageInfo?: { hasNextPage: boolean; endCursor: string | null }; nodes: Array<{ isResolved: boolean }> };
  commits: {
    totalCount?: number;
    nodes: Array<{
      commit: { oid?: string | null; committedDate?: string | null; author?: { user: { login: string } | null } | null; statusCheckRollup: { state: string; contexts: { nodes: Array<CheckRunNode | StatusContextNode> } } | null };
    }>;
  };
}


const RUN_FAILED = new Set(["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "STALE"]);
const STATUS_FAILED = new Set(["FAILURE", "ERROR"]);

type Verdict = "passed" | "failed" | "pending";

function verdictOf(node: CheckRunNode | StatusContextNode): { check: PrCheck; verdict: Verdict } {
  if (node.__typename === "StatusContext") {
    const state = node.state.toUpperCase();
    const verdict: Verdict = state === "SUCCESS" ? "passed" : STATUS_FAILED.has(state) ? "failed" : "pending";
    return { check: { name: node.context, state: node.state, url: node.targetUrl, ...requiredOf(node) }, verdict };
  }
  const conclusion = (node.conclusion ?? "").toUpperCase();
  const verdict: Verdict =
    node.status.toUpperCase() !== "COMPLETED" ? "pending" : RUN_FAILED.has(conclusion) ? "failed" : "passed";
  return { check: { name: node.name, state: node.conclusion ?? node.status, url: node.detailsUrl, ...requiredOf(node) }, verdict };
}

const requiredOf = (node: { isRequired?: boolean | null }): { required?: boolean | null } => (node.isRequired === undefined ? {} : { required: node.isRequired });

/** The checks rolled up: `none` when the PR has no checks at all. */
export function summarizeChecks(nodes: Array<CheckRunNode | StatusContextNode>): PullRequest["checks"] {
  let passed = 0;
  let pending = 0;
  const failed: PrCheck[] = [];
  const all: PrCheck[] = [];
  for (const node of nodes) {
    const { check, verdict } = verdictOf(node);
    all.push(check);
    if (verdict === "passed") passed++;
    else if (verdict === "failed") failed.push(check);
    else pending++;
  }
  const state: ChecksState = nodes.length === 0 ? "none" : failed.length > 0 ? "failure" : pending > 0 ? "pending" : "success";
  return { state, passed, total: nodes.length, failed, all };
}

/** The reader reviewed the PR and a commit came after: a draft or your own PR never counts. */
export function updatedSinceReview(pr: Pick<PrFacts, "myReview" | "mine" | "isDraft" | "headCommittedAt">): boolean {
  if (!pr.myReview || pr.mine || pr.isDraft || !pr.headCommittedAt) return false;
  return Date.parse(pr.headCommittedAt) > Date.parse(pr.myReview.submittedAt);
}

const REVIEW_STATES = new Set<string>(["APPROVED", "CHANGES_REQUESTED", "COMMENTED", "DISMISSED"]);

/** The submitted review of the node; a pending one has no `submittedAt` and does not count. */
function reviewOf(node: PrNode): PrReview | null {
  const r = node.viewerLatestReview;
  return r?.submittedAt && REVIEW_STATES.has(r.state) ? { state: r.state as PrReview["state"], submittedAt: r.submittedAt } : null;
}

/** Maps the node `PR_QUERY` answered for `repo` (`owner/name`) to the inbox's facts about it. */
export function fromGraphQl(node: PrNode, repo: string, me: string, teams: string[]): PrFacts {
  const author = node.author?.login ?? "ghost";
  const teamSet = new Set(teams.map((t) => t.toLowerCase()));
  const isMe = (who: ReviewerNode | null | undefined): boolean => {
    if (!who) return false;
    if (who.login) return who.login.toLowerCase() === me.toLowerCase();
    return who.slug !== undefined && teamSet.has(who.slug.toLowerCase());
  };
  const reviewRequested = node.reviewRequests.nodes.some((r) => isMe(r.requestedReviewer));
  const askedAt = (node.timelineItems?.nodes ?? [])
    .filter((e) => e.createdAt && isMe(e.requestedReviewer))
    .map((e) => e.createdAt as string)
    .sort();
  const asker = (node.timelineItems?.nodes ?? [])
    .filter((e) => e.createdAt && isMe(e.requestedReviewer))
    .sort((a, b) => (a.createdAt as string).localeCompare(b.createdAt as string))
    .at(-1);
  const reviewers = node.reviewRequests.nodes.flatMap((r) => (r.requestedReviewer ? [r.requestedReviewer] : []));
  // `__typename` marks a node from the current query; an old fixture has none, so it adds no key.
  const typed = reviewers.some((r) => r.__typename !== undefined);
  const asksMeDirectly = reviewers.some((r) => r.login && isMe(r));
  const myTeam = asksMeDirectly ? undefined : reviewers.find((r) => !r.login && isMe(r));
  const lastComment = node.comments?.nodes[0];
  const excerpt = lastComment ? excerptOf(lastComment.bodyText) : "";
  const headAuthor = node.commits.nodes[0]?.commit.author;
  const threads = node.reviewThreads;
  const head = node.headRepository?.nameWithOwner ?? null;
  const mine = author.toLowerCase() === me.toLowerCase();
  const myReview = reviewOf(node);
  const headCommittedAt = node.commits.nodes[0]?.commit.committedDate ?? null;
  return {
    repo,
    number: node.number,
    title: node.title,
    url: node.url,
    author,
    ...(node.authorAssociation ? { authorAssociation: node.authorAssociation } : {}),
    mine,
    reviewRequested,
    isDraft: node.isDraft,
    headRef: node.headRefName,
    baseRef: node.baseRefName,
    fromFork: head === null || head.toLowerCase() !== repo.toLowerCase(),
    reviewDecision: node.reviewDecision ?? null,
    mergeable: node.mergeable ?? "UNKNOWN",
    mergeState: node.mergeStateStatus ?? "UNKNOWN",
    checks: summarizeChecks(node.commits.nodes[0]?.commit.statusCheckRollup?.contexts.nodes ?? []),
    unresolvedThreads: threads.nodes.filter((t) => !t.isResolved).length,
    updatedAt: node.updatedAt,
    createdAt: node.createdAt ?? node.updatedAt,
    reviewRequestedAt: askedAt.at(-1) ?? null,
    threadsComplete: threads.totalCount === undefined || threads.nodes.length >= threads.totalCount,
    headSha: node.commits.nodes[0]?.commit.oid ?? null,
    headCommittedAt,
    myReview,
    updatedSinceMyReview: updatedSinceReview({ myReview, mine, isDraft: node.isDraft, headCommittedAt }),
    nodeId: node.id ?? null,
    body: node.body ?? null,
    ...(node.additions !== undefined ? { additions: node.additions } : {}),
    ...(node.deletions !== undefined ? { deletions: node.deletions } : {}),
    ...(node.changedFiles !== undefined ? { changedFiles: node.changedFiles } : {}),
    ...(node.comments ? { commentCount: node.comments.totalCount } : {}),
    ...(node.commits.totalCount !== undefined ? { commitCount: node.commits.totalCount } : {}),
    ...(headAuthor !== undefined ? { headAuthor: headAuthor?.user?.login ?? null } : {}),
    ...(node.labels ? { labels: node.labels.nodes.map((l) => ({ name: l.name, color: l.color })) } : {}),
    ...(typed
      ? {
          requestedReviewers: reviewers.map((r) => (r.login ? { login: r.login, team: null } : { login: null, team: r.combinedSlug ?? r.slug ?? null })),
          requestedTeam: myTeam ? (myTeam.combinedSlug ?? myTeam.slug ?? null) : null,
        }
      : {}),
    ...((node.timelineItems?.nodes ?? []).some((e) => e.actor !== undefined) ? { reviewRequestedBy: asker?.actor?.login ?? null } : {}),
    ...(node.latestOpinionatedReviews
      ? {
          latestReviews: node.latestOpinionatedReviews.nodes.flatMap((r) =>
            r.author && (r.state === "APPROVED" || r.state === "CHANGES_REQUESTED") ? [{ author: r.author.login, state: r.state, at: r.submittedAt }] : [],
          ),
        }
      : {}),
    ...(node.comments ? { lastComment: lastComment && excerpt ? { author: lastComment.author?.login ?? "ghost", at: lastComment.createdAt, excerpt } : null } : {}),
  };
}

/** The first line of a comment that has words, without its Markdown lead (`#`, `>`, `-`, `*`), 140 characters at most. */
function excerptOf(body: string): string {
  for (const line of body.split("\n")) {
    const text = line.replace(/^[\s#>*-]+/, "").trim();
    if (text) return text.slice(0, 140);
  }
  return "";
}

/** GitHub's own answer decides whether the Merge button works: CLEAN, HAS_HOOKS or UNSTABLE (only
 *  checks that are not required are red). Only while GitHub has not said yet does the rule below
 *  stand in: approved (or the repo asks for no review, which GitHub reports as no decision at all),
 *  green (or no checks), mergeable, not a draft, nothing left to resolve. */
export function readyToMerge(pr: PrFacts): boolean {
  if (pr.isDraft) return false;
  if (pr.mergeState === "CLEAN" || pr.mergeState === "HAS_HOOKS") return true;
  // Mergeable with a check that is not required still red or running: red is CI failed, running is not ready yet.
  if (pr.mergeState === "UNSTABLE") return pr.checks.state !== "pending";
  if (pr.mergeState !== "UNKNOWN") return false;
  return (
    (pr.reviewDecision === "APPROVED" || pr.reviewDecision === null) &&
    (pr.checks.state === "success" || pr.checks.state === "none") &&
    pr.mergeable === "MERGEABLE" &&
    !pr.isDraft &&
    pr.unresolvedThreads === 0
  );
}

/**
 * The one split a PR lands in. A teammate's PR is Review requested or nothing; your own
 * runs CI failed > Changes requested > Ready to merge > CI running > Mine.
 */
export function splitOf(pr: PrFacts): PrSplit {
  if (!pr.mine) return pr.reviewRequested ? "review_requested" : "mine";
  if (pr.checks.state === "failure") return "ci_failed";
  // Threads cut short count as open: the ones not read may be.
  if (pr.reviewDecision === "CHANGES_REQUESTED" || threadsMayBeOpen(pr)) return "changes_requested";
  if (readyToMerge(pr)) return "ready_to_merge";
  if (pr.checks.state === "pending") return "ci_running";
  return "mine";
}

/**
 * GitHub answers `UNKNOWN` while it works mergeability out again, which it does whenever the base moves: a PR that was ready stays
 * ready through that while its head, draft state and review decision are the same and nothing else moved it to another split.
 */
export function carriedSplit(pr: Omit<PullRequest, "actions">, before: PullRequest | undefined): PrSplit {
  if (before?.split !== "ready_to_merge" || pr.split !== "mine") return pr.split;
  const working = pr.mergeState === "UNKNOWN" && pr.mergeable !== "CONFLICTING";
  return working && !pr.isDraft && pr.headSha === before.headSha && pr.reviewDecision === before.reviewDecision ? "ready_to_merge" : pr.split;
}

/** The splits that count on the board's badge and raise a notice. */
export const needsMe = (split: PrSplit): boolean => split !== "mine" && split !== "ci_running";

const people = (n: number, names: string[], verb: string): string =>
  n === 0 ? "changes were asked" : n === 1 ? `${names[0]} ${verb}` : n === 2 ? `${names[0]} and ${names[1]} ${verb}` : `${n} people ${verb}`;

/** The first thing that stands in the way of a merge, in the order a person meets it; null when nothing does. Pure. */
export function whyBlocked(pr: Omit<PullRequest, "actions" | "blocker">): PrBlocker | null {
  const found = (kind: PrBlocker["kind"], reason: string, extra: { checks?: string[]; who?: string[] } = {}): PrBlocker => ({
    kind,
    reason: reason.slice(0, 120),
    checks: extra.checks ?? [],
    who: extra.who ?? [],
  });
  const base = pr.baseRef || "its base";
  if (pr.isDraft || pr.mergeState === "DRAFT") return found("draft", "still a draft");
  if (pr.reviewRequested && !pr.mine) return found("review_asked", "waiting on your review", { who: pr.requestedTeam ? [`@${pr.requestedTeam}`] : [] });
  // A failure that is not required does not stop a merge; a failure with no list (cut short) still counts.
  const failed = pr.checks.failed.filter((c) => c.required !== false);
  if (failed.length > 0 || (pr.checks.state === "failure" && pr.checks.failed.length === 0)) {
    const names = [...failed.filter((c) => c.required === true), ...failed.filter((c) => c.required !== true)].map((c) => c.name);
    const reason = names.length === 0 ? "a check failed" : names.length === 1 ? `${names[0]} failed` : `${names.length} checks failed`;
    return found("check_failed", reason, { checks: names });
  }
  if (pr.reviewDecision === "CHANGES_REQUESTED") {
    const who = (pr.latestReviews ?? []).filter((r) => r.state === "CHANGES_REQUESTED").map((r) => r.author);
    return found("changes_requested", people(who.length, who, "asked for changes"), { who });
  }
  if (pr.unresolvedThreads > 0) return found("threads_open", pr.unresolvedThreads === 1 ? "1 thread is open" : `${pr.unresolvedThreads} threads are open`);
  if (!pr.threadsComplete) return found("threads_open", "threads may be open");
  if (pr.mergeable === "CONFLICTING" || pr.mergeState === "DIRTY") return found("conflicts", `the branch has conflicts with ${base}`);
  if (pr.mergeState === "BEHIND") return found("behind", `the branch is behind ${base}`);
  if (pr.checks.state === "pending") return found("checks_running", "checks are still running", { checks: pr.checks.all.filter((c) => checkVerdict(c.state) === "pending").map((c) => c.name) });
  if (pr.reviewDecision === "REVIEW_REQUIRED") {
    return found("review_missing", "a review is still missing", { who: (pr.requestedReviewers ?? []).map((r) => (r.login ?? `@${r.team}`)) });
  }
  if (pr.mergeState === "BLOCKED") return found("blocked", "a rule of the repository still waits");
  return null;
}

/** Whether the machine can push a fix to this PR's branch: a checkout, and not a fork. */
export const canPush = (pr: Pick<PullRequest, "fromFork" | "localPath">): boolean => !pr.fromFork && pr.localPath !== null;

/** An unresolved thread, or threads not all read. */
export const threadsMayBeOpen = (pr: Pick<PullRequest, "unresolvedThreads" | "threadsComplete">): boolean => pr.unresolvedThreads > 0 || !pr.threadsComplete;

/** The menu's order: the three PR tasks, then Merge and Close. */
export const MENU: readonly PrMenuAction[] = ["ci_fix", "address", "review", "merge", "close"];

/** Why Merge is off, in GitHub's words when it said so: its merge state is the authority. */
function mergeBlocker(pr: Omit<PullRequest, "actions">): string {
  switch (pr.mergeState) {
    case "BLOCKED":
      return "GitHub: blocked, a required review or check is still missing";
    case "BEHIND":
      return "GitHub: the branch is behind its base; update it first";
    case "DIRTY":
      return "GitHub: the branch has conflicts with its base";
    case "DRAFT":
      return "GitHub: still a draft";
    default:
      return pr.checks.state === "failure" ? "a check is red" : pr.checks.state === "pending" ? "checks are still running" : "not ready to merge";
  }
}

/** Whether a task in this state works on its PR here: a card only watching it (`pr_watch`) runs nothing and blocks nothing, nor does a ticket a session holds (`in_session`; the client knows whether its own session is busy). */
export const worksOnPr = (state: string): boolean => state !== "pr_watch" && state !== "in_session";
/** The open task a PR's row shows: one at work before one that only watches or that a session holds, so the row says what a key will do. */
export const firstOnPr = <T extends { state: string }>(open: readonly T[]): T | undefined => open.find((t) => worksOnPr(t.state)) ?? open[0];
const busy = (pr: Omit<PullRequest, "actions">): boolean => pr.task !== null && worksOnPr(pr.task.state);

/**
 * Why an action is off for this PR, or null when it can run: the board's refusals (they mirror the
 * machine's own, so a greyed key never round-trips to a 409), then the notch's: Fix CI wants a red
 * check, Answer threads a thread open or a change asked. `checkedOut` stands in for `localPath`.
 */
function blocker(pr: Omit<PullRequest, "actions">, action: PrMenuAction, checkedOut = pr.localPath !== null): string | null {
  const running = "a task is already running for it";
  if (action === "merge") return pr.split === "ready_to_merge" ? null : mergeBlocker(pr);
  if (action === "close") return !pr.mine ? "closing is for your own PRs" : busy(pr) ? running : null;
  if (busy(pr)) return running;
  // A fork can't be pushed to whether or not it is cloned, so it is said before the checkout.
  if (action !== "review" && pr.fromFork) return "the head is in a fork; nothing can push to it";
  if (!checkedOut) return "no checkout";
  if (action === "review") return pr.mine ? "review is for other people's PRs" : null;
  if (action === "address") {
    if (!pr.mine) return "threads are answered on your own PRs";
    if (pr.unresolvedThreads > 0 || pr.reviewDecision === "CHANGES_REQUESTED") return null;
    // Some were not read: there may be one open, but Answer threads cannot be said to have anything to answer.
    return pr.threadsComplete ? "no unresolved threads" : "not every review thread could be read; check them on GitHub";
  }
  switch (pr.checks.state) {
    case "failure":
      return null;
    case "success":
      return "checks are green";
    case "pending":
      return "checks are still running";
    case "none":
      return "there are no checks";
  }
}

/** Each menu action on the PR and why it can't run, as a client greys it. `noAccount` says why no GitHub account acts on the repository: then nothing can run. */
export function actionsOf(pr: Omit<PullRequest, "actions">, noAccount: string | null = null): PrActionState[] {
  return MENU.map((action) => {
    if (noAccount !== null) return { action, allowed: false, reason: noAccount, needsClone: false };
    const reason = blocker(pr, action);
    const task = action !== "merge" && action !== "close";
    return { action, allowed: reason === null, reason, needsClone: task && reason === "no checkout" && blocker(pr, action, true) === null };
  });
}
