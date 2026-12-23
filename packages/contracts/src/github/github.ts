// The GitHub PR inbox: every open PR involving you, as the machine polls it and the board
// shows it. The machine classifies; the board only reads `split`.
import { z } from "zod";

/** Where a PR sits for you. One split per PR, picked by the machine's `splitOf`. */
export const PrSplit = z.enum(["review_requested", "ready_to_merge", "ci_failed", "ci_running", "changes_requested", "mine"]);
export type PrSplit = z.infer<typeof PrSplit>;

export const ChecksState = z.enum(["none", "pending", "success", "failure"]);
export type ChecksState = z.infer<typeof ChecksState>;

export interface PrCheck {
  name: string;
  state: string;
  url: string | null;
  /** GitHub needs it green to merge. Absent where the read can't ask (the all-list); null when GitHub did not say. */
  required?: boolean | null;
}

/** What you can ask the machine to do about a PR. */
export const PrAction = z.enum(["ci_fix", "review", "address"]);
export type PrAction = z.infer<typeof PrAction>;

/** What a PR's menu can do, in its order: three start a PR task, Merge and Close run on the machine. */
export const PrMenuAction = z.enum(["ci_fix", "address", "review", "merge", "close"]);
export type PrMenuAction = z.infer<typeof PrMenuAction>;

/** One action on one PR as a client shows it: greyed with the machine's reason, so a greyed one never round-trips to learn it would be refused. */
export interface PrActionState {
  action: PrMenuAction;
  /** True exactly when `reason` is null. */
  allowed: boolean;
  /** Why it can't run, in words for a person ("a check is red", "GitHub: still a draft"); null when it can. */
  reason: string | null;
  /** Off only for want of a checkout: a clone is all it needs. */
  needsClone: boolean;
}

/** A submitted review of a PR. */
export interface PrReview {
  state: "APPROVED" | "CHANGES_REQUESTED" | "COMMENTED" | "DISMISSED";
  /** ISO time. */
  submittedAt: string;
}

/** One open PR involving you. */
export interface PullRequest {
  /** `owner/name` */
  repo: string;
  /** The host of `repo` (`github.com`); absent from an older machine. */
  host?: string;
  /** The account (a credential id) that reads the PR: `mine` and `reviewRequested` are its own. Null when several see it and none is chosen for the repository:
   *  they are then true when one of them says so. Absent from an older machine. */
  account?: string | null;
  number: number;
  title: string;
  url: string;
  author: string;
  /** GitHub's `author_association` of the author (`OWNER`, `MEMBER`, `COLLABORATOR`, `CONTRIBUTOR`, `NONE`, …); absent from a source that does not say. A card made from the PR keeps it for its trust. */
  authorAssociation?: string | null;
  /** You authored it. */
  mine: boolean;
  /** Your review is requested, directly or through a team. */
  reviewRequested: boolean;
  isDraft: boolean;
  headRef: string;
  baseRef: string;
  /** The head lives in a fork: the machine cannot push to it. */
  fromFork: boolean;
  reviewDecision: "APPROVED" | "CHANGES_REQUESTED" | "REVIEW_REQUIRED" | null;
  mergeable: "MERGEABLE" | "CONFLICTING" | "UNKNOWN";
  /** GitHub's own verdict on merging now: CLEAN, HAS_HOOKS and UNSTABLE can; BLOCKED (a rule still waits), BEHIND, DIRTY (conflicts) and DRAFT cannot; UNKNOWN while it computes. */
  mergeState: "CLEAN" | "HAS_HOOKS" | "UNSTABLE" | "BLOCKED" | "BEHIND" | "DIRTY" | "DRAFT" | "UNKNOWN";
  /** `failed` is the red subset of `all`, which lists every check in the order GitHub reports them. */
  checks: { state: ChecksState; passed: number; total: number; failed: PrCheck[]; all: PrCheck[] };
  unresolvedThreads: number;
  split: PrSplit;
  /** The checkout the machine would act in; null means read-only until cloned. */
  localPath: string | null;
  /** The PR task in flight for this PR, if any. */
  task: { id: string; state: string; route: PrAction } | null;
  updatedAt: string;
  /** When it was opened; its last update for a source that does not say. */
  createdAt: string;
  /** When your review (or a team's you are in) was last asked; null when it was not. Waiting is counted from here for a review. */
  reviewRequestedAt: string | null;
  /** Every review thread was read; false when GitHub counts more than the query listed, so `unresolvedThreads` may be short. */
  threadsComplete: boolean;
  /** Each menu action and why it can't run, worked out by the machine (`actionsOf`). */
  actions: PrActionState[];
  /** The head commit and its date; null from sources that do not say (older fixtures). */
  headSha: string | null;
  headCommittedAt: string | null;
  /** The latest submitted (not pending) review by the account that reads the PR; null when it has none. */
  myReview: PrReview | null;
  /** You reviewed it and its head commit is newer than that review. Never true for your own PR or a draft. */
  updatedSinceMyReview: boolean;
  /** The GraphQL node id, for the merge queue. */
  nodeId: string | null;
  /** The PR's description; Ship reads `Depends on #N` from it. */
  body: string | null;
  /** Lines added and removed, and the files changed; absent from a read that did not ask. */
  additions?: number | null;
  deletions?: number | null;
  changedFiles?: number | null;
  /** The conversation's comments; review comments are not counted. */
  commentCount?: number | null;
  commitCount?: number | null;
  /** The login of the head commit's author; null when GitHub links no account. */
  headAuthor?: string | null;
  labels?: PrLabel[];
  requestedReviewers?: PrRequestedReviewer[];
  /** Your review is asked only through this team (`org/slug`); null when it is asked of you, or not at all. */
  requestedTeam?: string | null;
  /** Who last asked your review; null when GitHub does not say. */
  reviewRequestedBy?: string | null;
  latestReviews?: PrLatestReview[];
  lastComment?: PrLastComment | null;
  /** The first thing that stands in the way of a merge; null when nothing does. Absent from an older machine. */
  blocker?: PrBlocker | null;
}

/** One account of a PR list. */
export interface PrAccount {
  /** The credential's id. */
  id: string;
  error: string | null;
  /** When it was last read; null when it never was. */
  polledAt: string | null;
}

/** `GET /github/prs` and the `github.prs` stream event: the PRs that involve you (yours and those asking your review).
 *  `GET /github/prs/all` and the `github.prs.all` event carry the same shape for every open PR in the repos you can reach
 *  (owned, collaborator, organisation member): `split` is computed the same way, so a board can show either list. */
export interface PrSnapshot {
  prs: PullRequest[];
  polledAt: string | null;
  /** Why the poll failed as a whole: with several accounts, only when none could be read. */
  error: string | null;
  /** Each account's own state: what it last failed with, and when it was last read. The PRs of one that fails stay as last read. Absent from an older machine. */
  accounts?: PrAccount[];
  /** One line of what waits on you ("2 PRs are waiting for your review · 1 is ready to merge"); null when nothing does. Absent from the all-list and an older machine. */
  digest?: string | null;
  /** The clones the machine is running or ran lately (done and failed ones stay ten minutes), in both lists; absent from an older machine. */
  clones?: CloneStatus[];
}

/** What changed in the inbox that a client may say out loud. */
export const PrActivityKind = z.enum(["review_requested", "checks_failed", "checks_passed", "ready_to_merge", "changes_requested"]);
export type PrActivityKind = z.infer<typeof PrActivityKind>;

/** One change between two polls of the inbox (`github.activity`). The machine notices; a client decides when to say it. */
export interface PrActivity {
  kind: PrActivityKind;
  /** `owner/name` */
  repo: string;
  number: number;
  title: string;
  url: string;
  /** When the poll that saw it ended. */
  at: string;
}

/** One `git clone` the board asked for. A failed one keeps its `error` here, since a poll rewrites the snapshot's own. */
export interface CloneStatus {
  /** `owner/name` */
  repo: string;
  /** The folder being made. */
  dest: string;
  state: "cloning" | "done" | "failed";
  startedAt: string;
  finishedAt: string | null;
  error: string | null;
}

/** Everything about a PR but what the machine adds for the inbox (its split, checkout, task and menu). */
export type PrFacts = Omit<PullRequest, "split" | "localPath" | "task" | "actions">;

/** One review thread on a PR, resolved ones included. */
export interface PrThread {
  id: string;
  path: string | null;
  /** Null once the code has moved on (`outdated`). */
  line: number | null;
  resolved: boolean;
  outdated: boolean;
  comments: Array<{ author: string; body: string; at: string }>;
}

/** `GET /github/prs/{owner}/{name}/{number}`: one PR read now, for a client's PR tab. */
export interface PrDetail {
  /** `owner/name` */
  repo: string;
  number: number;
  state: "open" | "closed" | "merged";
  facts: PrFacts;
  threads: PrThread[];
  reviews: Array<{ author: string | null; state: string; at: string }>;
  files: Array<{ path: string; additions: number; deletions: number; previousPath?: string }>;
  /** The conversation's comments, oldest first, 100 at most. Absent from an older machine. */
  comments?: PrComment[];
}

/** `GET /github/prs/{owner}/{name}/{number}/files/patch`: one file's change. */
export interface PrFilePatch {
  path: string;
  /** The name before a rename; null for any other change. */
  previousPath: string | null;
  /** Null for a binary file, a pure rename, or a patch GitHub left out. */
  patch: string | null;
  /** GitHub left the patch out because it is too large. */
  truncated: boolean;
}

/** A PR by its link: what lookup and open answer. */
export interface PrLink {
  url: string;
  number: number;
  isDraft: boolean;
}

/** One PR or issue a search found. */
export interface IssueHit {
  number: number;
  title: string;
  url: string;
  state: "open" | "closed";
  author: string | null;
}

export const IssueKind = z.enum(["pr", "issue"]);
export type IssueKind = z.infer<typeof IssueKind>;

/** A branch name git takes as a name and never as something else: never an option (a leading `-`; `--mirror` passed as a branch
 *  would make a push delete the remote's other branches), never a forced push (a leading `+`) or HEAD's short name (`@`), no
 *  whitespace or control characters, none of `~^:?*[\`, no `..`, `@{` or `//`, no leading `/`, no trailing `/`, `.` or `.lock`. */
export function isSafeBranch(branch: string): boolean {
  return (
    branch.length >= 1 &&
    branch.length <= 255 &&
    // eslint-disable-next-line no-control-regex
    !/[\s\u0000-\u001f\u007f~^:?*[\\]/.test(branch) &&
    branch !== "@" &&
    !/^[-+/]/.test(branch) &&
    !/(\/|\.|\.lock)$/.test(branch) &&
    !branch.includes("..") &&
    !branch.includes("@{") &&
    !branch.includes("//")
  );
}

/** `POST /github/pr`: push a branch of a checkout under the machine's repositories folder and open its PR. */
export const OpenPrInput = z.object({
  path: z.string().min(1),
  branch: z.string().refine(isSafeBranch, "branch: not a name git takes (no leading -, + or /, no spaces or ~^:?*[\\, no .., @{ or //, not ending in /, . or .lock)"),
  title: z.string().min(1).max(256),
  body: z.string().max(65_536).default(""),
  base: z.string().min(1).max(255).optional(),
  draft: z.boolean().default(false),
});
export type OpenPrInput = z.infer<typeof OpenPrInput>;

/** A repository on the wire: `host/owner/name`. */
const WireRepo = z.string().regex(/^[\w.-]+\/[\w.-]+\/[\w.-]+$/, "repo must be host/owner/name");

/** `POST /github/pr` without a path: open the PR of a branch that is already on the host. Nothing is pushed. */
export const OpenBranchInput = OpenPrInput.omit({ path: true }).extend({ repo: WireRepo }).strict();
export type OpenBranchInput = z.infer<typeof OpenBranchInput>;

/** `POST /github/clone` without a folder: clone under the one the machine sees, by the repository's name. */
export const CloneByNameInput = z.object({ repo: WireRepo }).strict();
export type CloneByNameInput = z.infer<typeof CloneByNameInput>;

/** `release: true` answers a hold of the safety screen: the PR is not screened again, and its card runs untrusted. */
export const PrActionInput = z.object({ action: PrAction, release: z.boolean().optional() });
export type PrActionInput = z.infer<typeof PrActionInput>;

export const MergeInput = z.object({ method: z.enum(["squash"]).default("squash") });
export type MergeInput = z.infer<typeof MergeInput>;

export const CloneInput = z.object({
  repo: z.string().regex(/^[\w.-]+\/[\w.-]+$/, "repo must be owner/name"),
  dest: z.string().min(1),
});
export type CloneInput = z.infer<typeof CloneInput>;

/** A label on a PR. */
export interface PrLabel {
  name: string;
  /** Six hex digits, without `#`. */
  color: string;
}

/** One person or one team asked to review. */
export interface PrRequestedReviewer {
  /** A person's login; null for a team. */
  login: string | null;
  /** A team as `org/slug`; null for a person. */
  team: string | null;
}

/** Each person's latest review that approved or asked for changes (GitHub's `latestOpinionatedReviews`). */
export interface PrLatestReview {
  author: string;
  state: "APPROVED" | "CHANGES_REQUESTED";
  at: string | null;
}

/** The newest comment of the conversation (not a review comment). */
export interface PrLastComment {
  author: string;
  at: string;
  /** Its first line with words, 140 characters at most. */
  excerpt: string;
}

export const PrBlockerKind = z.enum(["draft", "review_asked", "check_failed", "changes_requested", "threads_open", "conflicts", "behind", "checks_running", "review_missing", "blocked"]);
export type PrBlockerKind = z.infer<typeof PrBlockerKind>;

/** The first thing that stands in the way of a merge, in the order a person meets it (`whyBlocked`). */
export interface PrBlocker {
  kind: PrBlockerKind;
  /** Lower case, to follow "Blocked: ": "waiting on your review", "lint failed", "jrocha asked for changes". 120 characters at most. */
  reason: string;
  /** The checks it names: the failed ones (the required ones first) or the ones that still run. Empty for another kind. */
  checks: string[];
  /** The people it names: who asked for changes, or who is asked to review (a team as `@org/slug`). Empty for another kind. */
  who: string[];
}

/** One conversation comment of a PR. */
export interface PrComment {
  id: string;
  /** Null for a deleted account. */
  author: string | null;
  body: string;
  at: string | null;
  url: string;
}

/** What the feed records: the five kinds `github.activity` tells, then the ones only the feed has. `opened` and `reviewed` come only from a PR's timeline. */
export const GitHubActivityKind = z.enum([
  "review_requested", "checks_failed", "checks_passed", "ready_to_merge", "changes_requested",
  "pushed", "approved", "commented", "conflict", "behind", "threads",
  "opened", "reviewed",
]);
export type GitHubActivityKind = z.infer<typeof GitHubActivityKind>;

export const GitHubActivityTone = z.enum(["plain", "warn", "bad", "good"]);
export type GitHubActivityTone = z.infer<typeof GitHubActivityTone>;

/** One thing that happened on a PR, in the machine's words (`githubActivityOf`, `prEventOf`). */
export interface GitHubActivityItem {
  /** `g<row id>` for a change the machine recorded; `comment:<id>`, `review:<id>`, `review_comment:<id>` for GitHub's own; `opened`. */
  id: string;
  at: string;
  kind: GitHubActivityKind;
  /** `owner/name` */
  repo: string;
  number: number;
  title: string;
  url: string;
  /** Who did it; null when a poll can't tell (a check, a conflict). */
  actor: string | null;
  /** The actor is one of the machine's accounts: the words then say "You". */
  mine: boolean;
  /** With the PR: "mkato pushed 2 commits to pandacode #212". */
  text: string;
  /** About "it": "mkato pushed 2 commits". */
  short: string;
  /** A part of `text` and `short` that a client may show in bold. */
  strong: string | null;
  /** A second line. One line, 200 characters at most. */
  detail: string | null;
  /** Words from a comment or a review. One line, 200 characters at most. */
  quote: string | null;
  /** A review comment's file and line; null for the rest. */
  path: string | null;
  line: number | null;
  tone: GitHubActivityTone;
}

/** `GET /github/activity`: newest first. */
export interface GitHubActivityPage {
  items: GitHubActivityItem[];
  /** For the older items; null at the end. */
  cursor: string | null;
  /** Where the person last looked (`POST /github/seen`); null before the first time. */
  seenAt: string | null;
}

/** `GET /github/activity?since=&limit=&cursor=`. */
export const GitHubActivityQuery = z.object({
  since: z.iso.datetime({ offset: true }).optional(),
  limit: z.coerce.number().int().min(1).max(200).optional(),
  cursor: z.string().min(1).max(2000).optional(),
});
export type GitHubActivityQuery = z.infer<typeof GitHubActivityQuery>;

/** `POST /github/seen`: the person looked at the activity up to `at`. */
export const GitHubSeenInput = z.object({ at: z.iso.datetime({ offset: true }) }).strict();
export type GitHubSeenInput = z.infer<typeof GitHubSeenInput>;

/** `GET /github/prs/{owner}/{name}/{number}/activity`: one PR's story, newest first, 100 at most. */
export interface PrTimeline {
  items: GitHubActivityItem[];
}

/** One check on a PR's head, as the Checks tab shows it. */
export interface PrCheckRun {
  name: string;
  state: string;
  verdict: "passed" | "failed" | "pending";
  url: string | null;
  /** The workflow run its Actions link names; null for another check. */
  runId: string | null;
  startedAt: string | null;
  completedAt: string | null;
}

/** `GET /github/prs/{owner}/{name}/{number}/checks`. */
export interface PrChecksView {
  /** The head they are on. */
  head: string;
  /** Failed first, then the ones that run, then passed. */
  checks: PrCheckRun[];
  /** For each failed workflow run, the failing lines of its log (`failureGist`), read once per run. */
  failures: Array<{ runId: string; checks: string[]; gist: string }>;
}

/** `POST /github/prs/{owner}/{name}/{number}/threads`: a new review thread on one line of the diff. */
export const PrLineCommentInput = z.object({
  commitId: z.string().regex(/^[0-9a-f]{40}$/, "commitId: a commit's 40 hex digits"),
  path: z.string().min(1).max(4096),
  line: z.number().int().min(1),
  side: z.enum(["RIGHT", "LEFT"]).default("RIGHT"),
  startLine: z.number().int().min(1).optional(),
  body: z.string().max(65_536).refine((b) => b.trim().length > 0, "body: it is empty"),
}).strict();
export type PrLineCommentInput = z.infer<typeof PrLineCommentInput>;

/** `POST /github/prs/{owner}/{name}/{number}/update-branch`: GitHub merges the base into the branch, only while the head is `expectedHead`. */
export const PrUpdateBranchInput = z.object({ expectedHead: z.string().regex(/^[0-9a-f]{40}$/, "expectedHead: a commit's 40 hex digits") }).strict();
export type PrUpdateBranchInput = z.infer<typeof PrUpdateBranchInput>;

/** `POST …/threads/{threadId}/resolve`: `false` opens the thread again. */
export const PrResolveInput = z.object({ resolved: z.boolean() });
export type PrResolveInput = z.infer<typeof PrResolveInput>;
