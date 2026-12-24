// The machine's records of what happened on the PRs in memory. Its sort and its keyset are those of the Postgres store.
import type { GitHubActivityStore } from "@hardness/application/github";
import type { GitHubFact } from "@hardness/domain/github";

type Place = { at: Date; seq: string };

/** Newest first: the later `at`, then the higher row id. */
const newest = (a: Place, b: Place): number => b.at.getTime() - a.at.getTime() || (BigInt(b.seq) > BigInt(a.seq) ? 1 : BigInt(b.seq) < BigInt(a.seq) ? -1 : 0);

export function memoryGitHubActivityStore(): GitHubActivityStore {
  const rows: GitHubFact[] = [];
  let next = 1;
  let seenAt: Date | null = null;

  return {
    facts: async (q) =>
      rows
        .filter(
          (f) =>
            (q.since === null || f.at > q.since) &&
            (q.pr === null || (f.repo.toLowerCase() === q.pr.repo.toLowerCase() && f.number === q.pr.number)) &&
            (q.before === null || newest(f, q.before) > 0),
        )
        .sort(newest)
        .slice(0, q.limit),
    async add(facts) {
      return facts.map((f) => {
        const seq = String(next++);
        const row: GitHubFact = { ...f, id: `g${seq}`, seq };
        rows.push(row);
        return row;
      });
    },
    seenAt: async () => seenAt,
    async seen(at) {
      if (seenAt === null || at > seenAt) seenAt = at;
    },
  };
}
