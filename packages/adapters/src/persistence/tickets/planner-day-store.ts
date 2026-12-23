// What a planner day reads from Postgres: tickets that ended or began, stage runs, the focus log, the roll log and titles. Reads only.
import type { ArchiveReason } from "@hardness/contracts";
import type { DataSource } from "typeorm";

import type { PlannerDayStore, PlannerRow } from "@hardness/application/tickets";
import { COLUMNS, type Raw, rowOf } from "./planner-store.ts";

export class PgPlannerDayStore implements PlannerDayStore {
  constructor(private readonly db: DataSource) {}

  async ended(from: Date, to: Date): Promise<Array<{ id: string; state: "closed" | "archived"; archiveReason: ArchiveReason | null; at: Date }>> {
    const found = (await this.db.query(`select id, state, "archiveReason", state_since from tasks where state in ('closed', 'archived') and state_since >= $1 and state_since < $2 order by state_since, id`, [from, to])) as Array<{ id: string; state: "closed" | "archived"; archiveReason: ArchiveReason | null; state_since: Date }>;
    return found.map((r) => ({ id: r.id, state: r.state, archiveReason: r.archiveReason ?? null, at: new Date(r.state_since) }));
  }

  async created(from: Date, to: Date): Promise<Array<{ id: string; at: Date }>> {
    const found = (await this.db.query("select id, created_at from tasks where created_at >= $1 and created_at < $2 order by created_at, id", [from, to])) as Array<{ id: string; created_at: Date }>;
    return found.map((r) => ({ id: r.id, at: new Date(r.created_at) }));
  }

  async runs(from: Date, to: Date): Promise<Array<{ taskId: string; startedAt: Date; endedAt: Date | null; costUsd: number | null }>> {
    const found = (await this.db.query("select task_id, started_at, ended_at, cost_usd from stage_runs where started_at < $2 and (ended_at is null or ended_at >= $1) order by started_at, id", [from, to])) as Array<{ task_id: string; started_at: Date; ended_at: Date | null; cost_usd: string | null }>;
    // numeric comes back as a string.
    return found.map((r) => ({ taskId: r.task_id, startedAt: new Date(r.started_at), endedAt: r.ended_at ? new Date(r.ended_at) : null, costUsd: r.cost_usd === null ? null : Number(r.cost_usd) }));
  }

  /** In one snapshot with the stream's seq, as `PgPlannerStore.list` reads it. */
  async focus(query: { fromDay?: string; toDay?: string; taskId?: string }): Promise<{ rows: PlannerRow[]; seq: number }> {
    return this.db.transaction("REPEATABLE READ", async (tx) => {
      const found = (await tx.query(
        `select ${COLUMNS} from planner_items where entity = 'focus' and deleted_at is null and ($1::text is null or value->>'day' >= $1) and ($2::text is null or value->>'day' <= $2) and ($3::text is null or value->>'taskId' = $3) order by seq`,
        [query.fromDay ?? null, query.toDay ?? null, query.taskId ?? null],
      )) as Raw[];
      const [last] = (await tx.query("select greatest((select max(seq) from tasks), (select max(seq) from task_tombstones), (select max(seq) from planner_items), 0) as seq")) as Array<{ seq: string }>;
      return { rows: found.map(rowOf), seq: Number(last!.seq) };
    });
  }

  async rolls(fromDay: string, toDay: string): Promise<Array<{ taskId: string; from: string; onto: string; at: Date }>> {
    const found = (await this.db.query("select task_id, from_day, onto_day, at from planner_rolls where (from_day >= $1 and from_day <= $2) or (onto_day >= $1 and onto_day <= $2) order by id", [fromDay, toDay])) as Array<{ task_id: string; from_day: string; onto_day: string; at: Date }>;
    return found.map((r) => ({ taskId: r.task_id, from: r.from_day, onto: r.onto_day, at: new Date(r.at) }));
  }

  async titles(ids: readonly string[]): Promise<Map<string, string>> {
    if (ids.length === 0) return new Map();
    const found = (await this.db.query("select id, title from tasks where id = any($1::uuid[])", [ids])) as Array<{ id: string; title: string }>;
    return new Map(found.map((r) => [r.id, r.title]));
  }
}
