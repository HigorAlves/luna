// The limited tokens of agents (RFC 0018). One opens the machine's MCP server and no other route. The value is shown once: the machine keeps a digest of it.
// A token's scope says which tools of that server it opens (RFC 0019).
import { createHash, randomBytes, randomUUID } from "node:crypto";

import { type AgentToken, type AgentTokenInput, type NewAgentToken, SESSION_TOKEN_HOURS, TERMINAL_TOKEN_HOURS } from "@hardness/contracts";
import { Refusal, notFound } from "@application/tickets/refusal.ts";
import type { AgentTokenStore } from "./agent-token-store.ts";

const HOUR_MS = 3_600_000;
/** How often the last use of a token is written. */
const USED_EVERY_MS = 60_000;

const digestOf = (token: string): string => createHash("sha256").update(token).digest("hex");

export class AgentTokens {
  private readonly now: () => Date;

  constructor(private readonly on: { store: AgentTokenStore; now?: () => Date }) {
    this.now = on.now ?? (() => new Date());
  }

  async make({ label, session, hours, scope = "full" }: AgentTokenInput): Promise<NewAgentToken> {
    // The setup tools are about a repository, and a session's token is about its ticket: one token is not both.
    if (scope === "setup" && session !== undefined) throw new Refusal(400, "invalid_request", "a setup token takes no session");
    const now = this.now();
    await this.on.store.prune(now);
    const token = `luna_agent_${randomBytes(32).toString("base64url")}`;
    const lives = (hours ?? (session === undefined ? TERMINAL_TOKEN_HOURS : SESSION_TOKEN_HOURS)) * HOUR_MS;
    const made: AgentToken = { id: randomUUID(), label, session: session ?? null, scope, createdAt: now.toISOString(), expiresAt: new Date(now.getTime() + lives).toISOString(), lastUsedAt: null };
    await this.on.store.add({ ...made, hash: digestOf(token) });
    return { ...made, token };
  }

  /** The tokens that work now. */
  list(): Promise<AgentToken[]> {
    return this.on.store.list(this.now());
  }

  async revoke(id: string): Promise<void> {
    if (!(await this.on.store.remove(id))) throw notFound("token");
  }

  /** Whose token this is; null for one that is over, that was revoked, or that nobody made. */
  async holder(token: string): Promise<AgentToken | null> {
    const now = this.now();
    const found = await this.on.store.live(digestOf(token), now);
    if (found && (found.lastUsedAt === null || now.getTime() - Date.parse(found.lastUsedAt) >= USED_EVERY_MS)) await this.on.store.used(found.id, now);
    return found;
  }
}
