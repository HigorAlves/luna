// The change sets in memory, with the rules of the Postgres store: one source has only so many that wait, and a set moves on only from where it is.
import type { ChangeSetStore } from "@hardness/application/changes";
import type { KeptChangeSet } from "@hardness/domain/changes";
import type { ChangeSetState } from "@hardness/contracts";

const WAITING: ReadonlySet<ChangeSetState> = new Set(["open", "applying", "partial"]);

export function memoryChangeSetStore(): ChangeSetStore {
  const sets = new Map<string, KeptChangeSet>();
  const copy = <T>(value: T): T => structuredClone(value);
  return {
    async add(set, max) {
      const old = set.replaces === null ? null : sets.get(set.replaces);
      if (old !== null && (!old || old.from.id !== set.from.id || (old.state !== "open" && old.state !== "partial"))) return "not_waiting";
      const waiting = [...sets.values()].filter((s) => s.from.id === set.from.id && WAITING.has(s.state) && s.id !== old?.id);
      if (waiting.length >= max) return "too_many";
      if (old) sets.set(old.id, { ...old, state: "replaced", decidedAt: set.createdAt });
      sets.set(set.id, copy(set));
      return "added";
    },
    get: async (id) => copy(sets.get(id) ?? null),
    list: async ({ session, states, limit }) =>
      copy([...sets.values()].filter((s) => (session === undefined || s.from.id === session) && (!states || states.includes(s.state))).sort((a, b) => b.createdAt.localeCompare(a.createdAt)).slice(0, limit)),
    async take(id, from) {
      const set = sets.get(id);
      if (!set || set.state !== from) return null;
      set.state = "applying";
      return copy(set);
    },
    save: async (set) => void sets.set(set.id, copy(set)),
  };
}
