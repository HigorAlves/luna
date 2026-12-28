// Postgres implementation of the tokens of agents.
import type { DataSource } from "typeorm";

import type { AgentTokenStore, KeptAgentToken } from "@hardness/application/session-tools";
import type { AgentToken } from "@hardness/contracts";

type Row = { id: string; label: string; session: string | null; scope: string; created_at: Date; expires_at: Date; last_used_at: Date | null };

const COLUMNS = "id, label, session, scope, created_at, expires_at, last_used_at";
// A scope that this machine does not know opens the smaller set of tools, never the bigger one.
const view = (row: Row): AgentToken => ({ id: row.id, label: row.label, session: row.session, scope: row.scope === "full" ? "full" : "setup", createdAt: row.created_at.toISOString(), expiresAt: row.expires_at.toISOString(), lastUsedAt: row.last_used_at?.toISOString() ?? null });

export class PgAgentTokenStore implements AgentTokenStore {
  constructor(private readonly db: DataSource) {}

  async add(token: KeptAgentToken): Promise<void> {
    await this.db.query(`insert into agent_tokens (${COLUMNS}, hash) values ($1, $2, $3, $4, $5, $6, $7, $8)`, [token.id, token.label, token.session, token.scope, token.createdAt, token.expiresAt, token.lastUsedAt, token.hash]);
  }

  async live(hash: string, at: Date): Promise<AgentToken | null> {
    const [row] = (await this.db.query(`select ${COLUMNS} from agent_tokens where hash = $1 and expires_at > $2`, [hash, at])) as Row[];
    return row ? view(row) : null;
  }

  async list(at: Date): Promise<AgentToken[]> {
    return ((await this.db.query(`select ${COLUMNS} from agent_tokens where expires_at > $1 order by created_at desc, id`, [at])) as Row[]).map(view);
  }

  async used(id: string, at: Date): Promise<void> {
    await this.db.query("update agent_tokens set last_used_at = $2 where id = $1", [id, at]);
  }

  async remove(id: string): Promise<boolean> {
    const [, gone] = (await this.db.query("delete from agent_tokens where id = $1", [id])) as [unknown, number];
    return gone > 0;
  }

  async prune(at: Date): Promise<void> {
    await this.db.query("delete from agent_tokens where expires_at <= $1", [at]);
  }
}
