// What changed in the PR inbox between two polls, and one line of what waits on you: what a client
// says out loud (Luna's buddy, a notice). The machine notices; a client decides when to say it.
// Pure: two snapshots in, the activity out. Ported from Luna's GitHubActivity.
import type { GitHubActivityKind, PrActivity, PrActivityKind, PrSnapshot, PullRequest } from "@hardness/contracts";

import type { NewGitHubFact } from "./github-activity.ts";

const key = (pr: Pick<PullRequest, "repo" | "number">): string => `${pr.repo.toLowerCase()}#${pr.number}`;

/** Asked of you and not your own: a team you are in being asked to review your PR is no ask of you. */
const asksYourReview = (pr: PullRequest): boolean => pr.split === "review_requested";

/**
 * The PRs whose checks went red and have not settled green since: pending, no checks yet or red again in between is the same
 * failure. A PR that left the list is forgotten.
 */
export function redAfter(red: ReadonlySet<string>, prs: readonly PullRequest[]): Set<string> {
  return new Set(prs.filter((pr) => pr.checks.state === "failure" || (pr.checks.state !== "success" && red.has(key(pr)))).map(key));
}

/**
 * What changed from `before` to `after`, stamped `at`. `red` is `redAfter` up to `before`; `unread` names the PRs not read
 * once since the first poll, which are no news when they turn up. The first poll (`before` never polled) has
 * nothing to compare with: the digest sums it up instead of one line per open PR. A PR first seen
 * now raises only a review asked of you; the rest need a before to change from.
 */
export function activityOf(before: PrSnapshot, after: PrSnapshot, at: string, red: ReadonlySet<string> = new Set(), unread: ReadonlySet<string> = new Set()): PrActivity[] {
  if (before.polledAt === null) return [];
  const was = new Map(before.prs.map((pr) => [key(pr), pr]));
  const out: PrActivity[] = [];
  const say = (kind: PrActivityKind, pr: PullRequest) => out.push({ kind, repo: pr.repo, number: pr.number, title: pr.title, url: pr.url, at });
  for (const pr of after.prs) {
    const then = was.get(key(pr));
    if (!then && unread.has(key(pr))) continue;
    if (asksYourReview(pr) && !(then && asksYourReview(then))) say("review_requested", pr);
    if (!then || !pr.mine) continue;
    const ready = pr.split === "ready_to_merge";
    const wasRed = red.has(key(pr)) || then.checks.state === "failure";
    if (pr.checks.state === "failure" && !wasRed) say("checks_failed", pr);
    else if (pr.checks.state === "success" && wasRed && !ready) say("checks_passed", pr);
    if (ready && then.split !== "ready_to_merge") say("ready_to_merge", pr);
    if (pr.reviewDecision === "CHANGES_REQUESTED" && then.reviewDecision !== "CHANGES_REQUESTED") say("changes_requested", pr);
  }
  return out;
}

const approvers = (pr: PullRequest): Set<string> => new Set((pr.latestReviews ?? []).filter((r) => r.state === "APPROVED").map((r) => r.author.toLowerCase()));
const conflicting = (pr: PullRequest): boolean => pr.mergeable === "CONFLICTING" || pr.mergeState === "DIRTY";

function factOf(pr: PullRequest, kind: GitHubActivityKind, at: Date, actor: string | null, payload: NewGitHubFact["payload"] = {}): NewGitHubFact {
  return { at, kind, repo: pr.repo, number: pr.number, title: pr.title, url: pr.url, actor, payload };
}

/** The head moved: who pushed and how many commits, when both polls know the count. */
function pushOf(then: PullRequest, pr: PullRequest, at: Date, reviewed?: true): NewGitHubFact | null {
  if (!then.headSha || !pr.headSha || then.headSha === pr.headSha) return null;
  const n = pr.commitCount != null && then.commitCount != null ? pr.commitCount - then.commitCount : 0;
  return factOf(pr, "pushed", at, pr.headAuthor ?? null, { ...(n > 0 ? { commits: n } : {}), ...(reviewed ? { reviewed } : {}) });
}

/**
 * What the feed records between two polls of the inbox, stamped `at`: the five kinds `activityOf` tells (by its rules, `red` and
 * `unread` alike), then pushed, approved, commented, conflict, behind and threads. The first poll gives nothing. A PR first seen
 * gives only a review asked of you.
 */
export function changesOf(before: PrSnapshot, after: PrSnapshot, at: Date, red: ReadonlySet<string> = new Set(), unread: ReadonlySet<string> = new Set()): NewGitHubFact[] {
  if (before.polledAt === null) return [];
  const was = new Map(before.prs.map((pr) => [key(pr), pr]));
  const out: NewGitHubFact[] = [];
  for (const pr of after.prs) {
    const then = was.get(key(pr));
    if (!then && unread.has(key(pr))) continue;
    if (asksYourReview(pr) && !(then && asksYourReview(then))) {
      out.push(factOf(pr, "review_requested", at, pr.reviewRequestedBy ?? null, pr.requestedTeam ? { team: pr.requestedTeam } : {}));
    }
    if (!then) continue;
    if (pr.mine) {
      const ready = pr.split === "ready_to_merge";
      const wasRed = red.has(key(pr)) || then.checks.state === "failure";
      if (pr.checks.state === "failure" && !wasRed) {
        out.push(factOf(pr, "checks_failed", at, null, { checks: pr.checks.failed.map((c) => c.name), failed: pr.checks.failed.length, total: pr.checks.total }));
      } else if (pr.checks.state === "success" && wasRed && !ready) out.push(factOf(pr, "checks_passed", at, null));
      if (ready && then.split !== "ready_to_merge") out.push(factOf(pr, "ready_to_merge", at, null));
      if (pr.reviewDecision === "CHANGES_REQUESTED" && then.reviewDecision !== "CHANGES_REQUESTED") {
        const asker = [...(pr.latestReviews ?? [])].reverse().find((r) => r.state === "CHANGES_REQUESTED");
        out.push(factOf(pr, "changes_requested", at, asker?.author ?? null));
      }
    }
    const push = pushOf(then, pr, at);
    if (push) out.push(push);
    // An old machine sends no `latestReviews`: without a list before, nobody's approval is new.
    if (then.latestReviews) {
      const had = approvers(then);
      for (const r of pr.latestReviews ?? []) if (r.state === "APPROVED" && !had.has(r.author.toLowerCase())) out.push(factOf(pr, "approved", at, r.author));
    }
    if (pr.commentCount != null && then.commentCount != null && pr.commentCount > then.commentCount) {
      const n = pr.commentCount - then.commentCount;
      const last = pr.lastComment;
      out.push(factOf(pr, "commented", at, n === 1 ? (last?.author ?? null) : null, { comments: n, ...(n === 1 && last?.excerpt ? { quote: last.excerpt } : {}) }));
    }
    if (conflicting(pr) && !conflicting(then)) out.push(factOf(pr, "conflict", at, null, pr.baseRef ? { base: pr.baseRef } : {}));
    if (pr.mergeState === "BEHIND" && then.mergeState !== "BEHIND") out.push(factOf(pr, "behind", at, null, pr.baseRef ? { base: pr.baseRef } : {}));
    if (pr.unresolvedThreads > then.unresolvedThreads) out.push(factOf(pr, "threads", at, null, { threads: pr.unresolvedThreads - then.unresolvedThreads }));
  }
  return out;
}

/** A push on a PR you reviewed and did not open, from the all-list. `skip` holds the inbox's PRs (`owner/name#n`, lower case), which `changesOf` records. */
export function pushesOf(before: PrSnapshot, after: PrSnapshot, at: Date, skip: ReadonlySet<string> = new Set()): NewGitHubFact[] {
  if (before.polledAt === null) return [];
  const was = new Map(before.prs.map((pr) => [key(pr), pr]));
  const out: NewGitHubFact[] = [];
  for (const pr of after.prs) {
    const then = was.get(key(pr));
    if (!then || pr.mine || !pr.myReview || skip.has(key(pr))) continue;
    const push = pushOf(then, pr, at, true);
    if (push) out.push(push);
  }
  return out;
}

/** One line of what waits on you; null when nothing does. */
export function digestOf(snapshot: PrSnapshot): string | null {
  const reviews = snapshot.prs.filter(asksYourReview).length;
  const failing = snapshot.prs.filter((pr) => pr.mine && pr.checks.state === "failure").length;
  const ready = snapshot.prs.filter((pr) => pr.mine && pr.split === "ready_to_merge").length;
  const parts: string[] = [];
  if (reviews > 0) parts.push(reviews === 1 ? "1 PR is waiting for your review" : `${reviews} PRs are waiting for your review`);
  if (failing > 0) parts.push(failing === 1 ? "1 of your PRs has failing checks" : `${failing} of your PRs have failing checks`);
  if (ready > 0) parts.push(ready === 1 ? "1 is ready to merge" : `${ready} are ready to merge`);
  return parts.length > 0 ? parts.join(" · ") : null;
}
