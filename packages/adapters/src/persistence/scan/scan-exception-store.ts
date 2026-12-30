// Postgres implementation of the project's exceptions to the security scan (RFC 0021).
import type { DataSource } from "typeorm";

import type { KeptScanException, ScanExceptionStore } from "@hardness/application/scan";

type Row = { id: string; keys: string[]; kind: string; reason: string; tool: KeptScanException["tool"]; rule: string; path: string; title: string; task_id: string | null; created_at: Date };

const COLUMNS = "id, keys, kind, reason, tool, rule, path, title, task_id, created_at";
const kept = (row: Row): KeptScanException => ({ id: row.id, keys: row.keys, kind: row.kind === "false_alarm" ? "false_alarm" : "accepted", reason: row.reason, tool: row.tool, rule: row.rule, path: row.path, title: row.title, taskId: row.task_id, at: row.created_at.toISOString() });

export class PgScanExceptionStore implements ScanExceptionStore {
  constructor(private readonly db: DataSource) {}

  async add(project: string, e: KeptScanException): Promise<void> {
    await this.db.query(`insert into scan_exceptions (project, ${COLUMNS}) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)`, [project, e.id, e.keys, e.kind, e.reason, e.tool, e.rule, e.path, e.title, e.taskId, e.at]);
  }

  async list(project: string): Promise<KeptScanException[]> {
    return ((await this.db.query(`select ${COLUMNS} from scan_exceptions where project = $1 order by created_at desc, id`, [project])) as Row[]).map(kept);
  }

  async remove(project: string, id: string): Promise<boolean> {
    const [, gone] = (await this.db.query("delete from scan_exceptions where project = $1 and id = $2", [project, id])) as [unknown, number];
    return gone > 0;
  }
}
