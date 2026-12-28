// Postgres implementation of the change sets. The set itself is one document; the columns beside it are what the queries ask for.
import type { DataSource } from "typeorm";

import type { ChangeSetStore } from "@hardness/application/changes";
import type { Tx } from "@hardness/application/tasks";
import type { ChangeSetState } from "@hardness/contracts";
import type { KeptChangeSet } from "@hardness/domain/changes";

type Row = { value: KeptChangeSet };

const KEEP_DAYS = 90;
const PRUNE_EVERY_MS = 3_600_000;
const args = (set: KeptChangeSet) => [set.id, set.state, set.from.id, JSON.stringify(set), set.createdAt, set.decidedAt];
const write = (db: Pick<Tx, "query">, set: KeptChangeSet) =>
  db.query("insert into change_sets (id, state, source_id, value, created_at, decided_at) values ($1, $2, $3, $4, $5, $6) on conflict (id) do update set state = excluded.state, value = excluded.value, decided_at = excluded.decided_at", args(set));

export class PgChangeSetStore implements ChangeSetStore {
  private prunedAt = 0;

  constructor(private readonly db: DataSource) {}

  async add(set: KeptChangeSet, max: number): Promise<"added" | "too_many" | "not_waiting"> {
    const added = await this.db.transaction(async (tx) => {
      // Two proposals of one source at once would each count without the other.
      await tx.query("select pg_advisory_xact_lock(hashtext($1))", [`changes:${set.from.id}`]);
      if (set.replaces !== null) {
        const [old] = (await tx.query("select value from change_sets where id = $1 and source_id = $2 and state in ('open', 'partial') for update", [set.replaces, set.from.id])) as Row[];
        if (!old) return "not_waiting";
        await write(tx, { ...old.value, state: "replaced", decidedAt: set.createdAt });
      }
      const [row] = (await tx.query("select count(*)::int as n from change_sets where source_id = $1 and state in ('open', 'applying', 'partial')", [set.from.id])) as Array<{ n: number }>;
      if (row!.n >= max) return "too_many";
      await write(tx, set);
      return "added";
    });
    await this.prune();
    return added as "added" | "too_many" | "not_waiting";
  }

  async get(id: string): Promise<KeptChangeSet | null> {
    const [row] = (await this.db.query("select value from change_sets where id = $1", [id])) as Row[];
    return row?.value ?? null;
  }

  async list({ session, states, limit }: { session?: string; states?: readonly ChangeSetState[]; limit: number }): Promise<KeptChangeSet[]> {
    const args: unknown[] = [];
    const where = ["true"];
    if (session !== undefined) where.push(`source_id = $${args.push(session)}`);
    if (states) where.push(`state = any($${args.push([...states])}::text[])`);
    const rows = (await this.db.query(`select value from change_sets where ${where.join(" and ")} order by created_at desc, id limit $${args.push(limit)}`, args)) as Row[];
    return rows.map((row) => row.value);
  }

  async take(id: string, from: ChangeSetState): Promise<KeptChangeSet | null> {
    const [[row]] = (await this.db.query(`update change_sets set state = 'applying', value = jsonb_set(value, '{state}', '"applying"') where id = $1 and state = $2 returning value`, [id, from])) as [Row[], number];
    return row?.value ?? null;
  }

  async save(set: KeptChangeSet): Promise<void> {
    await write(this.db, set);
  }

  // A failed clean-up must not lose the set just stored, so it never throws.
  private async prune(): Promise<void> {
    const now = Date.now();
    if (now - this.prunedAt < PRUNE_EVERY_MS) return;
    this.prunedAt = now;
    try {
      await this.db.query("delete from change_sets where state in ('applied', 'dismissed', 'replaced') and coalesce(decided_at, created_at) < now() - make_interval(days => $1)", [KEEP_DAYS]);
    } catch {
      this.prunedAt = 0;
    }
  }
}
