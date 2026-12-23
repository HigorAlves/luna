// The machine's records of Jira in memory. Its sort and its keyset are those of the Postgres store.
import type { NewJiraOutcome } from "@hardness/contracts";

import type { JiraActivityStore, JiraFactQuery } from "@hardness/application/jira";
import type { JiraFact } from "@hardness/domain/jira";
import { issueId } from "@hardness/domain/shared";

type Place = { at: Date; seq: string };

/** Newest first: the later `at`, then the higher row id. */
const newest = (a: Place, b: Place): number => b.at.getTime() - a.at.getTime() || (BigInt(b.seq) > BigInt(a.seq) ? 1 : BigInt(b.seq) < BigInt(a.seq) ? -1 : 0);
const isBefore = (f: Place, place: Place): boolean => newest(f, place) > 0;

export type MemoryJiraActivityStore = JiraActivityStore & {
  /** A `jira.*` event of a ticket, as the machine would have recorded it. */
  addEvent(fact: Omit<JiraFact, "id" | "seq">): JiraFact;
};

export function memoryJiraActivityStore(): MemoryJiraActivityStore {
  const events: JiraFact[] = [];
  const outcomes: JiraFact[] = [];
  let next = 1;
  let seenAt: Date | null = null;

  const pick = (rows: JiraFact[], q: JiraFactQuery, source: "events" | "outcomes"): JiraFact[] => {
    const place = q.before?.[source] ?? null;
    return rows
      .filter((f) => (q.since === null || f.at > q.since) && (q.site === null || f.site === q.site) && (q.key === null || f.key === q.key) && (place === null || isBefore(f, place)))
      .sort(newest)
      .slice(0, q.limit);
  };
  const lastBy = (rows: JiraFact[], keyOf: (f: JiraFact) => string | null, wanted: ReadonlySet<string>): Map<string, JiraFact> => {
    const out = new Map<string, JiraFact>();
    for (const f of [...rows].sort(newest)) {
      const k = keyOf(f);
      if (k !== null && wanted.has(k) && !out.has(k)) out.set(k, f);
    }
    return out;
  };

  return {
    addEvent(fact) {
      const seq = String(next++);
      const row = { ...fact, id: `e${seq}`, seq };
      events.push(row);
      return row;
    },
    facts: async (q) => ({ events: pick(events, q, "events"), outcomes: pick(outcomes, q, "outcomes") }),
    lastEvents: async (taskIds) => lastBy(events, (f) => f.taskId, new Set(taskIds)),
    lastOutcomes: async (issues) => lastBy(outcomes, (f) => (f.site !== null && f.key !== null ? issueId(f.site, f.key) : null), new Set(issues.map((i) => issueId(i.site, i.key)))),
    event: async (id) => events.find((f) => f.id === id && f.kind.startsWith("jira.")) ?? null,
    async addOutcome(outcome: NewJiraOutcome, at) {
      const seq = String(next++);
      const row: JiraFact = { id: `o${seq}`, seq, at, kind: outcome.kind, payload: outcome.payload, site: outcome.site, key: outcome.key, taskId: null, ticket: null };
      outcomes.push(row);
      return row;
    },
    seenAt: async () => seenAt,
    async seen(at) {
      if (seenAt === null || at > seenAt) seenAt = at;
    },
  };
}

