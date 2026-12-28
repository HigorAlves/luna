import type { AgentToken } from "@hardness/contracts";

/** A token as it is kept: never its value, only the digest of it. */
export type KeptAgentToken = AgentToken & { hash: string };

/** Where the tokens of agents are kept (RFC 0018). */
export interface AgentTokenStore {
  add(token: KeptAgentToken): Promise<void>;
  /** The one with that digest that is not over at `at`; null when there is none. */
  live(hash: string, at: Date): Promise<AgentToken | null>;
  /** Those that are not over at `at`, newest first. */
  list(at: Date): Promise<AgentToken[]>;
  used(id: string, at: Date): Promise<void>;
  /** Whether there was one. */
  remove(id: string): Promise<boolean>;
  /** Forgets those that are over at `at`. */
  prune(at: Date): Promise<void>;
}
