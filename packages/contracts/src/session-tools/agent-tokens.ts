// The limited token of an agent (RFC 0018). It opens the machine's MCP server, `POST /agent/mcp`, and no other route: what it can do is read, and propose.
import { z } from "zod";

/** How long a token lives when nobody says: a session's for a day, a terminal's for a season. */
export const SESSION_TOKEN_HOURS = 24;
export const TERMINAL_TOKEN_HOURS = 90 * 24;

/** Which tools a token opens (RFC 0019): every tool (`full`), or the tools that set a repository up and no other (`setup`). */
export const AgentTokenScope = z.enum(["full", "setup"]);
export type AgentTokenScope = z.infer<typeof AgentTokenScope>;

/** `POST /agent/tokens`. */
export const AgentTokenInput = z
  .object({
    /** What a card says of who proposed it: the session's title, or the name of the agent in the terminal. */
    label: z.string().trim().min(1).max(100),
    /** The session that Luna runs. Without it the token is a terminal's, and its proposals wait in the inbox. */
    session: z.string().min(1).max(200).optional(),
    hours: z.number().int().min(1).max(365 * 24).optional(),
    /** Left out: `full`. A `setup` token takes no `session`. */
    scope: AgentTokenScope.optional(),
  })
  .strict();
export type AgentTokenInput = z.infer<typeof AgentTokenInput>;

/** A token without its value, which the machine does not keep. */
export const AgentToken = z.object({
  id: z.string(),
  label: z.string(),
  session: z.string().nullable(),
  scope: AgentTokenScope,
  createdAt: z.string(),
  expiresAt: z.string(),
  /** To the minute; null when nobody used it yet. */
  lastUsedAt: z.string().nullable(),
});
export type AgentToken = z.infer<typeof AgentToken>;

/** The one answer that holds the value. */
export const NewAgentToken = AgentToken.extend({ token: z.string() });
export type NewAgentToken = z.infer<typeof NewAgentToken>;
