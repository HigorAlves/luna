// Postgres implementation of the machine's records of Jira: the `jira.*` events of the tickets, the outcomes, and the seen mark.
import type { JiraLink, NewJiraOutcome, TaskSource } from "@hardness/contracts";
import type { DataSource } from "typeorm";

import type { JiraActivityStore, JiraFactQuery } from "@hardness/application/jira";
import { type JiraFact, jiraOf } from "@hardness/domain/jira";
import { issueId, siteOfLink } from "@hardness/domain/shared";

interface EventRow {
  seq: string;
  at: Date;
  kind: string;
  payload: Record<string, unknown>;
  task_id: string;
  jira: JiraLink | null;
  source: TaskSource | null;
  number: number | null;
  prefix: string | null;
}

interface OutcomeRow {
  seq: string;
  at: Date;
  kind: string;
  payload: Record<string, unknown>;
  site: string;
  key: string | null;
}

// The key is chosen here, so that a filter on it happens before the limit.
const EVENT_KEY = "coalesce(e.payload->>'key', t.jira->>'key', t.source->>'key')";
const EVENT_SELECT = `e.id::text as seq, e.at, e.kind, e.payload, e.task_id, t.jira, t.source, t.number, pp.value->>'prefix' as prefix
  from events e
  join tasks t on t.id = e.task_id
  left join task_plan tp on tp.task_id = t.id
  left join planner_items pp on pp.entity = 'project' and pp.id = tp.project_id::text and pp.deleted_at is null`;
const OUTCOME_SELECT = "o.id::text as seq, o.at, o.kind, o.payload, o.site, o.key from jira_outcomes o";

const str = (v: unknown): string | null => (typeof v === "string" && v !== "" ? v : null);

function eventFact(r: EventRow): JiraFact {
  const link = jiraOf({ jira: r.jira, source: r.source });
  return {
    id: `e${r.seq}`,
    seq: r.seq,
    at: r.at,
    kind: r.kind,
    payload: r.payload,
    site: str(r.payload.site) ?? (link ? siteOfLink(link) : null),
    key: str(r.payload.key) ?? link?.key ?? null,
    taskId: r.task_id,
    ticket: r.prefix && r.number !== null ? `${r.prefix}-${r.number}` : null,
  };
}

const outcomeFact = (r: OutcomeRow): JiraFact => ({ id: `o${r.seq}`, seq: r.seq, at: r.at, kind: r.kind, payload: r.payload, site: r.site, key: r.key, taskId: null, ticket: null });

export class PgJiraActivityStore implements JiraActivityStore {
  constructor(private readonly db: DataSource) {}

  async facts(q: JiraFactQuery): Promise<{ events: JiraFact[]; outcomes: JiraFact[] }> {
    const [events, outcomes] = await Promise.all([this.eventFacts(q), this.outcomeFacts(q)]);
    return { events, outcomes };
  }

  private async eventFacts(q: JiraFactQuery): Promise<JiraFact[]> {
    const args: unknown[] = [];
    const where = ["e.kind like 'jira.%'"];
    if (q.since) where.push(`e.at > $${args.push(q.since)}`);
    if (q.key !== null) where.push(`${EVENT_KEY} = $${args.push(q.key)}`);
    if (q.before?.events) where.push(`(e.at, e.id) < ($${args.push(q.before.events.at)}, $${args.push(q.before.events.seq)}::bigint)`);
    const rows = (await this.db.query(`select ${EVENT_SELECT} where ${where.join(" and ")} order by e.at desc, e.id desc limit $${args.push(q.limit)}`, args)) as EventRow[];
    const facts = rows.map(eventFact);
    // A site is known only after the read, so a page may hold fewer than `limit`.
    return q.site === null ? facts : facts.filter((f) => f.site === q.site);
  }

  private async outcomeFacts(q: JiraFactQuery): Promise<JiraFact[]> {
    const args: unknown[] = [];
    const where = ["true"];
    if (q.since) where.push(`o.at > $${args.push(q.since)}`);
    if (q.site !== null) where.push(`o.site = $${args.push(q.site)}`);
    if (q.key !== null) where.push(`o.key = $${args.push(q.key)}`);
    if (q.before?.outcomes) where.push(`(o.at, o.id) < ($${args.push(q.before.outcomes.at)}, $${args.push(q.before.outcomes.seq)}::bigint)`);
    const rows = (await this.db.query(`select ${OUTCOME_SELECT} where ${where.join(" and ")} order by o.at desc, o.id desc limit $${args.push(q.limit)}`, args)) as OutcomeRow[];
    return rows.map(outcomeFact);
  }

  async lastEvents(taskIds: readonly string[]): Promise<Map<string, JiraFact>> {
    const out = new Map<string, JiraFact>();
    if (taskIds.length === 0) return out;
    const rows = (await this.db.query(
      `select distinct on (e.task_id) ${EVENT_SELECT} where e.kind like 'jira.%' and e.task_id = any($1::uuid[]) order by e.task_id, e.at desc, e.id desc`,
      [taskIds],
    )) as EventRow[];
    for (const r of rows) out.set(r.task_id, eventFact(r));
    return out;
  }

  async lastOutcomes(issues: readonly { site: string; key: string }[]): Promise<Map<string, JiraFact>> {
    const out = new Map<string, JiraFact>();
    if (issues.length === 0) return out;
    const rows = (await this.db.query(
      `select distinct on (o.site, o.key) ${OUTCOME_SELECT}
       join unnest($1::text[], $2::text[]) as want(site, key) on want.site = o.site and want.key = o.key
       order by o.site, o.key, o.at desc, o.id desc`,
      [issues.map((i) => i.site), issues.map((i) => i.key)],
    )) as OutcomeRow[];
    for (const r of rows) out.set(issueId(r.site, r.key!), outcomeFact(r));
    return out;
  }

  async event(id: string): Promise<JiraFact | null> {
    const seq = /^e(\d{1,19})$/.exec(id)?.[1];
    if (!seq) return null;
    const [row] = (await this.db.query(`select ${EVENT_SELECT} where e.kind like 'jira.%' and e.id = $1::bigint`, [seq])) as EventRow[];
    return row ? eventFact(row) : null;
  }

  async addOutcome(outcome: NewJiraOutcome, at: Date): Promise<JiraFact> {
    const [row] = (await this.db.query(
      "insert into jira_outcomes (site, key, kind, payload, at) values ($1, $2, $3, $4, $5) returning id::text as seq, at, kind, payload, site, key",
      [outcome.site, outcome.key, outcome.kind, JSON.stringify(outcome.payload), at],
    )) as OutcomeRow[];
    return outcomeFact(row!);
  }

  async seenAt(): Promise<Date | null> {
    const [row] = (await this.db.query("select at from jira_seen")) as Array<{ at: Date }>;
    return row?.at ?? null;
  }

  async seen(at: Date): Promise<void> {
    await this.db.query("insert into jira_seen (at) values ($1) on conflict (one) do update set at = greatest(jira_seen.at, excluded.at)", [at]);
  }
}
