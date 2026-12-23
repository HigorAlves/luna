// What happened on the PRs, in words: the feed, one PR's facts, and where the person last looked.
import type { GitHubActivityItem, GitHubActivityPage, GitHubActivityQuery } from "@hardness/contracts";
import { type GitHubFact, githubActivityOf, type NewGitHubFact } from "@hardness/domain/github";

export interface GitHubFactQuery {
  since: Date | null;
  /** One PR's facts only; null for every PR. */
  pr: { repo: string; number: number } | null;
  limit: number;
  /** Only what is before this place, by (`at`, row id). Null: from the newest. */
  before: { at: Date; seq: string } | null;
}

/** The machine's records of what happened on the PRs. `PgGitHubActivityStore` (slice 21); `memoryGitHubActivityStore` for tests (slice 12). */
export interface GitHubActivityStore {
  /** Newest first by (`at`, row id); `pr` matches the repository without case. */
  facts(query: GitHubFactQuery): Promise<GitHubFact[]>;
  add(facts: readonly NewGitHubFact[]): Promise<GitHubFact[]>;
  seenAt(): Promise<Date | null>;
  /** Moves the mark to `at` only when `at` is later. */
  seen(at: Date): Promise<void>;
}

export const GITHUB_ACTIVITY_LIMIT = 50;
export const GITHUB_ACTIVITY_MAX = 200;
const YOU_TTL_MS = 3_600_000;

/** A cursor this machine did not write: 400 `invalid_request`. */
export class BadActivityCursorError extends Error {
  constructor() {
    super("the cursor is not one of the activity's");
    this.name = "BadActivityCursorError";
  }
}

type Place = { at: Date; seq: string };

export function writeGitHubCursor(place: Place): string {
  return Buffer.from(JSON.stringify([place.at.toISOString(), place.seq])).toString("base64url");
}

export function readGitHubCursor(text: string): Place {
  try {
    const v: unknown = JSON.parse(Buffer.from(text, "base64url").toString("utf8"));
    if (Array.isArray(v) && v.length === 2 && typeof v[0] === "string" && typeof v[1] === "string" && /^\d{1,19}$/.test(v[1])) {
      const at = new Date(v[0]);
      if (!Number.isNaN(at.getTime())) return { at, seq: v[1] };
    }
  } catch {
    // Not a cursor.
  }
  throw new BadActivityCursorError();
}

export class GitHubActivity {
  private readonly store: GitHubActivityStore;
  private readonly publish: (items: GitHubActivityItem[]) => void;
  private readonly you: () => Promise<readonly string[]>;
  private readonly now: () => Date;
  private logins: ReadonlySet<string> = new Set();
  private askedAt: number | null = null;

  constructor(deps: {
    store: GitHubActivityStore;
    publish?: (items: GitHubActivityItem[]) => void;
    you?: () => Promise<readonly string[]>;
    now?: () => Date;
  }) {
    this.store = deps.store;
    this.publish = deps.publish ?? (() => {});
    this.you = deps.you ?? (async () => []);
    this.now = deps.now ?? (() => new Date());
  }

  /** GET /github/activity: worded, newest first, `limit` (50, at most 200); the cursor when more may follow. */
  async page(query: GitHubActivityQuery): Promise<GitHubActivityPage> {
    const limit = Math.min(Math.max(query.limit ?? GITHUB_ACTIVITY_LIMIT, 1), GITHUB_ACTIVITY_MAX);
    const before = query.cursor ? readGitHubCursor(query.cursor) : null;
    const facts = await this.store.facts({ since: query.since ? new Date(query.since) : null, pr: null, limit, before });
    const you = await this.yours();
    const last = facts[facts.length - 1];
    const cursor = facts.length >= limit && last ? writeGitHubCursor({ at: last.at, seq: last.seq }) : null;
    const seenAt = await this.store.seenAt();
    return { items: facts.map((f) => githubActivityOf(f, you)), cursor, seenAt: seenAt ? seenAt.toISOString() : null };
  }

  /** POST /github/seen. Never moves back, never past now. */
  async seen(at: Date): Promise<void> {
    const now = this.now();
    await this.store.seen(at > now ? now : at);
  }

  /** Stores the facts, words them and publishes them as one `github.feed`. Nothing for none. Never throws: a failure is a warning. */
  async record(facts: readonly NewGitHubFact[]): Promise<void> {
    if (facts.length === 0) return;
    try {
      const stored = await this.store.add(facts);
      const you = await this.yours();
      this.publish(stored.map((f) => githubActivityOf(f, you)));
    } catch (error) {
      warn("changes were not recorded", error);
    }
  }

  /** One PR's facts, newest first, 50 at most. */
  async forPr(repo: string, number: number): Promise<GitHubFact[]> {
    return this.store.facts({ since: null, pr: { repo, number }, limit: GITHUB_ACTIVITY_LIMIT, before: null });
  }

  /** The logins `you` gave, lower case, as last asked. */
  async yours(): Promise<ReadonlySet<string>> {
    const now = this.now().getTime();
    if (this.askedAt !== null && now - this.askedAt < YOU_TTL_MS) return this.logins;
    try {
      this.logins = new Set((await this.you()).map((l) => l.toLowerCase()));
      this.askedAt = now;
    } catch (error) {
      // No "You" in the words until the next ask works.
      this.logins = new Set();
      warn("the accounts were not read", error);
    }
    return this.logins;
  }
}

// The PR's text is not in the warning: it is the person's.
function warn(what: string, error: unknown): void {
  console.warn(`github activity: ${what} (${error instanceof Error ? error.name : "error"})`);
}
