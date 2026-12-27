// The tokens of agents in memory, with the rules of the Postgres store: one that is over is not there.
import type { AgentTokenStore, KeptAgentToken } from "@hardness/application/session-tools";

export function memoryAgentTokenStore(): AgentTokenStore & { rows(): KeptAgentToken[] } {
  const tokens = new Map<string, KeptAgentToken>();
  const live = (token: KeptAgentToken, at: Date): boolean => Date.parse(token.expiresAt) > at.getTime();
  const view = ({ hash: _hash, ...token }: KeptAgentToken) => ({ ...token });
  return {
    rows: () => [...tokens.values()],
    add: async (token) => void tokens.set(token.id, { ...token }),
    async live(hash, at) {
      const found = [...tokens.values()].find((token) => token.hash === hash && live(token, at));
      return found ? view(found) : null;
    },
    list: async (at) => [...tokens.values()].filter((token) => live(token, at)).sort((a, b) => b.createdAt.localeCompare(a.createdAt)).map(view),
    async used(id, at) {
      const found = tokens.get(id);
      if (found) found.lastUsedAt = at.toISOString();
    },
    remove: async (id) => tokens.delete(id),
    async prune(at) {
      for (const token of tokens.values()) if (!live(token, at)) tokens.delete(token.id);
    },
  };
}
