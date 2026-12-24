// Postgres implementation of the machine's records of what happened on the PRs, and the seen mark.
import type { DataSource } from "typeorm";

import type { GitHubActivityStore, GitHubFactQuery } from "@hardness/application/github";
import type { GitHubFact, NewGitHubFact } from "@hardness/domain/github";

interface Row {
  seq: string;
  at: Date;
  kind: GitHubFact["kind"];
  repo: string;
  number: number;
  title: string;
  url: string;
  actor: string | null;
  payload: GitHubFact["payload"];
}

const COLUMNS = "id::text as seq, at, kind, repo, number, title, url, actor, payload";
const KEEP_DAYS = 90;
const PRUNE_EVERY_MS = 3_600_000;

const factOf = (r: Row): GitHubFact => ({ id: `g${r.seq}`, ...r });

export class PgGitHubActivityStore implements GitHubActivityStore {
  private prunedAt = 0;

  constructor(private readonly db: DataSource) {}

  async facts(q: GitHubFactQuery): Promise<GitHubFact[]> {
    const args: unknown[] = [];
    const where = ["true"];
    if (q.since) where.push(`at > $${args.push(q.since)}`);
    if (q.pr) where.push(`lower(repo) = $${args.push(q.pr.repo.toLowerCase())} and number = $${args.push(q.pr.number)}`);
    if (q.before) where.push(`(at, id) < ($${args.push(q.before.at)}, $${args.push(q.before.seq)}::bigint)`);
    const rows = (await this.db.query(`select ${COLUMNS} from github_activity where ${where.join(" and ")} order by at desc, id desc limit $${args.push(q.limit)}`, args)) as Row[];
    return rows.map(factOf);
  }

  async add(facts: readonly NewGitHubFact[]): Promise<GitHubFact[]> {
    if (facts.length === 0) return [];
    const args: unknown[] = [];
    const values = facts.map((f) => `($${args.push(f.at)}, $${args.push(f.kind)}, $${args.push(f.repo)}, $${args.push(f.number)}, $${args.push(f.title)}, $${args.push(f.url)}, $${args.push(f.actor)}, $${args.push(JSON.stringify(f.payload))})`);
    const rows = (await this.db.query(`insert into github_activity (at, kind, repo, number, title, url, actor, payload) values ${values.join(", ")} returning ${COLUMNS}`, args)) as Row[];
    await this.prune();
    // `returning` has no promised order, so the rows go back in the order of the facts.
    return rows.sort((a, b) => (BigInt(a.seq) < BigInt(b.seq) ? -1 : 1)).map(factOf);
  }

  async seenAt(): Promise<Date | null> {
    const [row] = (await this.db.query("select at from github_seen")) as Array<{ at: Date }>;
    return row?.at ?? null;
  }

  async seen(at: Date): Promise<void> {
    await this.db.query("insert into github_seen (at) values ($1) on conflict (one) do update set at = greatest(github_seen.at, excluded.at)", [at]);
  }

  // A failed clean-up must not lose the facts just stored, so it never throws.
  private async prune(): Promise<void> {
    const now = Date.now();
    if (now - this.prunedAt < PRUNE_EVERY_MS) return;
    this.prunedAt = now;
    try {
      await this.db.query("delete from github_activity where at < now() - make_interval(days => $1)", [KEEP_DAYS]);
    } catch {
      this.prunedAt = 0;
    }
  }
}
