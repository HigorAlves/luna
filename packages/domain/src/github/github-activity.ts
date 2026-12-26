// What the machine says about a PR: each change it recorded between two polls and each event GitHub kept,
// worded once here so every client shows the same sentence. Pure: a fact in, an item out.
import type { GitHubActivityItem, GitHubActivityKind, GitHubActivityTone } from "@hardness/contracts";

/** What a recorded change carries beside its kind. */
export interface GitHubFactPayload {
  commits?: number;
  checks?: string[];
  failed?: number;
  total?: number;
  base?: string;
  threads?: number;
  comments?: number;
  quote?: string;
  team?: string;
  /** A push on a PR you reviewed (the all-list's). */
  reviewed?: boolean;
}

/** One change the machine recorded between two polls, before it is worded. */
export interface GitHubFact {
  /** `g<row id>`: the item's id. */
  id: string;
  /** The bare row id, for a cursor. */
  seq: string;
  at: Date;
  kind: GitHubActivityKind;
  repo: string;
  number: number;
  title: string;
  url: string;
  actor: string | null;
  payload: GitHubFactPayload;
}
export type NewGitHubFact = Omit<GitHubFact, "id" | "seq">;

/** One thing GitHub itself recorded on a PR: the port's `PrActivity`, structurally. */
export interface PrEvent {
  id: string;
  kind: "comment" | "review" | "review_comment";
  actor: string | null;
  isBot: boolean;
  body: string;
  state: string | null;
  at: string;
  url: string | null;
  path?: string | null;
  line?: number | null;
}

/** The PR a timeline is about. */
export interface TimelinePr {
  repo: string;
  number: number;
  title: string;
  url: string;
  author: string;
  createdAt: string;
}

const DETAIL_MAX = 200;
const TIMELINE_MAX = 100;
/** GitHub's events already hold these; a recorded fact of one would tell the same twice. */
const RECORDED_KINDS: ReadonlySet<GitHubActivityKind> = new Set(["review_requested", "pushed", "checks_failed", "checks_passed", "ready_to_merge", "conflict", "behind", "threads"]);

/** The first line with words in it, cut to `max`; null when there is none. */
function firstLine(v: string | null | undefined, max: number): string | null {
  const line = v?.split(/\r?\n/).map((l) => l.trim()).find((l) => l !== "");
  return line ? line.slice(0, max) : null;
}

/** "pandacode #212": the name the words use. */
export function prKeyOf(repo: string, number: number): string {
  return `${repo.split("/").pop() ?? repo} #${number}`;
}

interface Words {
  text: string;
  short: string;
  strong?: string | null;
  detail?: string | null;
  quote?: string | null;
  tone?: GitHubActivityTone;
}

interface Subject {
  kind: GitHubActivityKind;
  /** The actor as the words say it: "You", the login, or null. */
  A: string | null;
  K: string;
  base?: string;
  payload: GitHubFactPayload;
  /** A review comment's place, `file.ts:41`. */
  place?: string | null;
  quote?: string | null;
}

/** "lint", "lint, test", "lint and 2 more". */
function namesOf(names: readonly string[]): string | null {
  if (names.length === 0) return null;
  if (names.length <= 2) return names.join(", ");
  return `${names[0]} and ${names.length - 1} more`;
}

function wordsOf(s: Subject): Words {
  const { A, K, payload: p } = s;
  const B = s.base ?? "its base";
  switch (s.kind) {
    case "review_requested":
      return {
        text: A ? `${A} asked you to review ${K}` : `Your review is asked on ${K}`,
        short: A ? `${A} asked you to review` : "Your review is asked",
        strong: A,
        detail: p.team ? `Through @${p.team}` : null,
      };
    case "checks_failed": {
      const names = namesOf(p.checks ?? []);
      return { text: names ? `CI failed on ${K}: ${names}` : `CI failed on ${K}`, short: names ? `CI failed: ${names}` : "CI failed", strong: names, tone: "bad" };
    }
    case "checks_passed":
      return { text: `Checks passed on ${K}`, short: "Checks passed", tone: "good" };
    case "ready_to_merge":
      return { text: `${K} is ready to merge`, short: "It is ready to merge", tone: "good" };
    case "changes_requested":
      return { text: A ? `${A} asked for changes on ${K}` : `Changes were asked on ${K}`, short: A ? `${A} asked for changes` : "Changes were asked", strong: A, quote: s.quote, tone: "warn" };
    case "pushed": {
      const n = p.commits;
      const what = n === undefined ? null : n === 1 ? "1 commit" : `${n} commits`;
      if (!A) return { text: `New commits on ${K}`, short: "New commits", detail: p.reviewed ? "After your review" : null };
      return { text: what ? `${A} pushed ${what} to ${K}` : `${A} pushed to ${K}`, short: what ? `${A} pushed ${what}` : `${A} pushed`, strong: A, detail: p.reviewed ? "After your review" : null };
    }
    case "approved":
      return { text: `${A ?? "Someone"} approved ${K}`, short: `${A ?? "Someone"} approved`, strong: A, quote: s.quote, tone: "good" };
    case "commented": {
      const n = p.comments ?? 1;
      const at = s.place ? ` at ${s.place}` : "";
      if (!A && n > 1) return { text: `${n} new comments on ${K}`, short: `${n} new comments`, quote: s.quote };
      const who = A ?? "Someone";
      return { text: `${who} commented on ${K}${at}`, short: `${who} commented${s.place ? ` on ${s.place}` : ""}`, strong: A, quote: s.quote };
    }
    case "conflict":
      return { text: `${K} has conflicts with ${B}`, short: `It has conflicts with ${B}`, tone: "warn" };
    case "behind":
      return { text: `${K} is behind ${B}`, short: `It is behind ${B}` };
    case "threads": {
      const n = p.threads ?? 1;
      const what = n === 1 ? "1 thread" : `${n} threads`;
      return { text: `${what} opened on ${K}`, short: `${what} opened`, tone: "warn" };
    }
    case "opened":
      return { text: `${A ?? "Someone"} opened ${K}`, short: `${A ?? "Someone"} opened it`, strong: A };
    case "reviewed":
      return { text: `${A ?? "Someone"} reviewed ${K}`, short: `${A ?? "Someone"} reviewed it`, strong: A, quote: s.quote };
  }
}

interface Base {
  id: string;
  at: string;
  kind: GitHubActivityKind;
  repo: string;
  number: number;
  title: string;
  url: string;
  actor: string | null;
  path?: string | null;
  line?: number | null;
  payload: GitHubFactPayload;
  quote?: string | null;
}

function itemOf(b: Base, you: ReadonlySet<string>): GitHubActivityItem {
  const mine = b.actor !== null && you.has(b.actor.toLowerCase());
  const place = b.path ? (b.line ? `${b.path.split("/").pop()}:${b.line}` : b.path.split("/").pop()!) : null;
  const w = wordsOf({ kind: b.kind, A: mine ? "You" : b.actor, K: prKeyOf(b.repo, b.number), base: b.payload.base, payload: b.payload, place, quote: b.quote ?? b.payload.quote });
  return {
    id: b.id,
    at: b.at,
    kind: b.kind,
    repo: b.repo,
    number: b.number,
    title: b.title,
    url: b.url,
    actor: b.actor,
    mine,
    text: w.text,
    short: w.short,
    strong: w.strong ?? null,
    detail: firstLine(w.detail, DETAIL_MAX),
    quote: firstLine(w.quote, DETAIL_MAX),
    path: b.path ?? null,
    line: b.line ?? null,
    tone: w.tone ?? "plain",
  };
}

/** A fact in words (the table in the plan). `you`: the accounts' logins, lower case. Pure. */
export function githubActivityOf(fact: GitHubFact, you: ReadonlySet<string> = new Set()): GitHubActivityItem {
  return itemOf({ ...fact, at: fact.at.toISOString() }, you);
}

/** One of GitHub's events in words; null for one no client shows (a dismissed or pending review, a review with no body and no verdict). */
export function prEventOf(event: PrEvent, pr: TimelinePr, you: ReadonlySet<string> = new Set()): GitHubActivityItem | null {
  let kind: GitHubActivityKind;
  if (event.kind === "review") {
    if (event.state === "APPROVED") kind = "approved";
    else if (event.state === "CHANGES_REQUESTED") kind = "changes_requested";
    else if (event.state === "COMMENTED" && firstLine(event.body, DETAIL_MAX)) kind = "reviewed";
    else return null;
  } else kind = "commented";
  return itemOf(
    { id: event.id, at: event.at, kind, repo: pr.repo, number: pr.number, title: pr.title, url: event.url ?? pr.url, actor: event.actor, path: event.path, line: event.line, payload: {}, quote: event.body },
    you,
  );
}

/** One PR's story, newest first, 100 at most: GitHub's events, the recorded facts of the kinds GitHub's events do not hold, and `opened` at `createdAt`. */
export function timelineOf(pr: TimelinePr, events: readonly PrEvent[], facts: readonly GitHubFact[], you: ReadonlySet<string> = new Set()): GitHubActivityItem[] {
  const repo = pr.repo.toLowerCase();
  const items: GitHubActivityItem[] = [];
  for (const e of events) {
    const item = prEventOf(e, pr, you);
    if (item) items.push(item);
  }
  for (const f of facts) {
    if (f.repo.toLowerCase() === repo && f.number === pr.number && RECORDED_KINDS.has(f.kind)) items.push(githubActivityOf(f, you));
  }
  const opened = itemOf({ id: "opened", at: pr.createdAt, kind: "opened", repo: pr.repo, number: pr.number, title: pr.title, url: pr.url, actor: pr.author, payload: {} }, you);
  items.push(opened);
  // `opened` goes last on a tie in time.
  return items.sort((a, b) => Date.parse(b.at) - Date.parse(a.at) || (a === opened ? 1 : b === opened ? -1 : 0)).slice(0, TIMELINE_MAX);
}
