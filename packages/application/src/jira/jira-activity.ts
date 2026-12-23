// What happened to Jira's issues and sites, in words: the feed, a row's last event, an issue's own, and where the person last looked.
import type { JiraActivityItem, JiraActivityPage, JiraActivityQuery, JiraRowEvent, NewJiraOutcome } from "@hardness/contracts";
import { type JiraFact, jiraActivityOf, rowEventOf } from "@hardness/domain/jira";
import { issueId } from "@hardness/domain/shared";

import { BadCursorError } from "./jira-issues.ts";

/** Where each source of a page stopped: the last event and the last outcome it gave (their `at` and row id). */
export interface JiraActivityCursor {
  events: { at: Date; seq: string } | null;
  outcomes: { at: Date; seq: string } | null;
}

export interface JiraFactQuery {
  /** Only what is later than it. */
  since: Date | null;
  site: string | null;
  key: string | null;
  /** At most this many of each source. */
  limit: number;
  /** Only what is before each source's place, by (`at`, row id). Null: from the newest. */
  before: JiraActivityCursor | null;
}

/** The machine's records of Jira. Implemented by `PgJiraActivityStore` (slice 19); `memoryJiraActivityStore` for tests (slice 12). */
export interface JiraActivityStore {
  /** `jira.*` events of every ticket and the outcomes, each list newest first by (`at`, row id). An event's site and key are its link's
   *  (`jiraOf`, `siteOfLink`) unless its payload names them; `site` and `key` keep only those of that issue or site. */
  facts(query: JiraFactQuery): Promise<{ events: JiraFact[]; outcomes: JiraFact[] }>;
  /** Each ticket's newest `jira.*` event, by task id. */
  lastEvents(taskIds: readonly string[]): Promise<Map<string, JiraFact>>;
  /** Each issue's newest outcome, by its id (`site/KEY`). */
  lastOutcomes(issues: readonly { site: string; key: string }[]): Promise<Map<string, JiraFact>>;
  /** One event as a fact; null when it is gone or is not a `jira.*` event. */
  event(id: string): Promise<JiraFact | null>;
  addOutcome(outcome: NewJiraOutcome, at: Date): Promise<JiraFact>;
  seenAt(): Promise<Date | null>;
  /** Moves the mark to `at` only when `at` is later. */
  seen(at: Date): Promise<void>;
}

export const ACTIVITY_LIMIT = 50;
export const ACTIVITY_MAX = 200;

/** Higher than any row id, so that a cursor with it keeps every item of its time. Row ids are 64-bit integers. */
const SEQ_TOP = "9223372036854775807";

type Place = { at: Date; seq: string };
type Source = "events" | "outcomes";

const placeOf = (f: JiraFact): Place => ({ at: f.at, seq: f.seq });
const later = (a: Place, b: Place): number => a.at.getTime() - b.at.getTime() || (BigInt(a.seq) > BigInt(b.seq) ? 1 : BigInt(a.seq) < BigInt(b.seq) ? -1 : 0);

export function writeActivityCursor(cursor: JiraActivityCursor): string {
  const wire = (p: Place | null) => (p ? [p.at.toISOString(), p.seq] : null);
  return Buffer.from(JSON.stringify({ e: wire(cursor.events), o: wire(cursor.outcomes) })).toString("base64url");
}

/** A cursor this machine did not write: `BadCursorError` (400). */
export function readActivityCursor(text: string): JiraActivityCursor {
  const place = (v: unknown): Place | null => {
    if (v === null) return null;
    if (!Array.isArray(v) || v.length !== 2 || typeof v[0] !== "string" || typeof v[1] !== "string" || !/^\d{1,19}$/.test(v[1])) throw new BadCursorError();
    const at = new Date(v[0]);
    if (Number.isNaN(at.getTime())) throw new BadCursorError();
    return { at, seq: v[1] };
  };
  try {
    const parsed: unknown = JSON.parse(Buffer.from(text, "base64url").toString("utf8"));
    if (typeof parsed === "object" && parsed !== null && "e" in parsed && "o" in parsed) return { events: place(parsed.e), outcomes: place(parsed.o) };
  } catch {
    // Not a cursor.
  }
  throw new BadCursorError();
}

/** Both sources in one list, newest first; an event comes before an outcome of the same time. */
function merged(facts: { events: JiraFact[]; outcomes: JiraFact[] }): { fact: JiraFact; source: Source }[] {
  const all = [...facts.events.map((fact) => ({ fact, source: "events" as const })), ...facts.outcomes.map((fact) => ({ fact, source: "outcomes" as const }))];
  const rank = (s: Source) => (s === "events" ? 0 : 1);
  return all.sort((a, b) => b.fact.at.getTime() - a.fact.at.getTime() || rank(a.source) - rank(b.source) || later(placeOf(b.fact), placeOf(a.fact)));
}

export class JiraActivity {
  private readonly store: JiraActivityStore;
  private readonly publish: (items: JiraActivityItem[]) => void;
  private readonly now: () => Date;

  constructor(deps: { store: JiraActivityStore; publish?: (items: JiraActivityItem[]) => void; now?: () => Date }) {
    this.store = deps.store;
    this.publish = deps.publish ?? (() => {});
    this.now = deps.now ?? (() => new Date());
  }

  /** GET /jira/activity: both sources merged newest first, worded, `limit` (50, at most 200) of them; the cursor when more may follow. */
  async page(query: JiraActivityQuery): Promise<JiraActivityPage> {
    const limit = Math.min(Math.max(query.limit ?? ACTIVITY_LIMIT, 1), ACTIVITY_MAX);
    const before = query.cursor ? readActivityCursor(query.cursor) : null;
    const facts = await this.store.facts({ since: query.since ? new Date(query.since) : null, site: query.site ?? null, key: null, limit, before });
    const all = merged(facts);
    const items: JiraActivityItem[] = [];
    const last: Record<Source, Place | null> = { events: null, outcomes: null };
    let used = 0;
    for (const { fact, source } of all) {
      used += 1;
      last[source] = placeOf(fact);
      const item = jiraActivityOf(fact);
      if (item) items.push(item);
      if (items.length >= limit) break;
    }
    const more = used < all.length || facts.events.length >= limit || facts.outcomes.length >= limit;
    let cursor: string | null = null;
    if (more && used > 0) {
      const end = last.events && last.outcomes ? (later(last.events, last.outcomes) < 0 ? last.events : last.outcomes) : (last.events ?? last.outcomes);
      const stop = (source: Source): Place | null => {
        if (last[source]) return last[source];
        const place = end ? { at: end.at, seq: SEQ_TOP } : null;
        const prior = before?.[source] ?? null;
        // A place after the old one would show an item twice.
        return place && prior ? (later(place, prior) < 0 ? place : prior) : (place ?? prior);
      };
      cursor = writeActivityCursor({ events: stop("events"), outcomes: stop("outcomes") });
    }
    const seenAt = await this.store.seenAt();
    return { items, cursor, seenAt: seenAt ? seenAt.toISOString() : null };
  }

  /** POST /jira/seen. Never moves back, never past now. */
  async seen(at: Date): Promise<void> {
    const now = this.now();
    await this.store.seen(at > now ? now : at);
  }

  /** Records an outcome, words it and publishes it. Never throws: a failure is a warning. */
  async note(outcome: NewJiraOutcome): Promise<void> {
    try {
      const item = jiraActivityOf(await this.store.addOutcome(outcome, this.now()));
      if (item) this.publish([item]);
    } catch (error) {
      warn("an outcome was not recorded", error);
    }
  }

  /** A `jira.*` event was recorded: words it and publishes it. Never throws. */
  async announce(eventId: string): Promise<void> {
    try {
      const fact = await this.store.event(eventId);
      const item = fact ? jiraActivityOf(fact) : null;
      if (item) this.publish([item]);
    } catch (error) {
      warn("an event was not announced", error);
    }
  }

  async latest(of: { taskIds: readonly string[]; issues: readonly { site: string; key: string }[] }): Promise<Map<string, JiraRowEvent>> {
    const [events, outcomes] = await Promise.all([this.store.lastEvents(of.taskIds), this.store.lastOutcomes(of.issues)]);
    const newest = new Map<string, JiraFact>();
    // Events go first, so that an event wins a tie, as in a page.
    for (const fact of [...events.values(), ...outcomes.values()]) {
      if (fact.site === null || fact.key === null) continue;
      const id = issueId(fact.site, fact.key);
      const held = newest.get(id);
      if (!held || fact.at > held.at) newest.set(id, fact);
    }
    const out = new Map<string, JiraRowEvent>();
    for (const [id, fact] of newest) {
      const item = jiraActivityOf(fact);
      if (item) out.set(id, rowEventOf(item));
    }
    return out;
  }

  /** What happened to one issue, newest first, 50 at most. */
  async forIssue(site: string, key: string): Promise<JiraActivityItem[]> {
    const facts = await this.store.facts({ since: null, site, key, limit: ACTIVITY_LIMIT, before: null });
    const items: JiraActivityItem[] = [];
    for (const { fact } of merged(facts)) {
      const item = jiraActivityOf(fact);
      if (item) items.push(item);
    }
    return items.slice(0, ACTIVITY_LIMIT);
  }
}

// The issue's text is not in the warning: it is the person's.
function warn(what: string, error: unknown): void {
  console.warn(`jira activity: ${what} (${error instanceof Error ? error.name : "error"})`);
}
