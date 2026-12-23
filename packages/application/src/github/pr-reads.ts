// One PR read on demand for a client's side panel: its story and its checks with the failing lines. Each call is a person's pick, so nothing here polls.
import type { PrChecksView, PrTimeline, PullRequest } from "@hardness/contracts";
import { checkRunsOf, type GitHubFact, timelineOf } from "@hardness/domain/github";
import { failureGist } from "@hardness/domain/ship";
import type { GitHub } from "@application/shared/github.ts";
import { NoPullError } from "./pulls.ts";

const MAX_FAILED_RUNS = 3;
const MAX_LOG = 2 * 1024 * 1024;
const GIST_CAP = 600;
const MAX_GISTS = 200;
const ANSWER_MS = 60_000;

export interface PrReadsOptions {
  github: GitHub;
  /** A PR as the machine's lists hold it, for its title and author; absent or null: read from GitHub. */
  pull?: (repo: string, number: number) => Pick<PullRequest, "title" | "url" | "author" | "createdAt"> | null;
  /** The facts the machine recorded of one PR (`GitHubActivity.forPr`); absent: none. */
  facts?: (repo: string, number: number) => Promise<GitHubFact[]>;
  you?: () => Promise<ReadonlySet<string>>;
  now?: () => Date;
}

export class PrReads {
  /** A failed run's gist, by repository and run. A run's log does not change, so a new head reads none again. */
  private readonly gists = new Map<string, string>();
  /** The last answer for each PR, kept only for the head it was read at. */
  private readonly answers = new Map<string, { view: PrChecksView; at: number }>();

  constructor(private readonly options: PrReadsOptions) {}

  async timeline(repo: string, number: number): Promise<PrTimeline> {
    const { github, facts, you } = this.options;
    const pr = await this.pr(repo, number);
    const [events, recorded, mine] = await Promise.all([github.prActivity(repo, number, null), facts?.(repo, number) ?? [], you?.()]);
    return { items: timelineOf({ repo, number, ...pr }, events, recorded, mine) };
  }

  async checks(repo: string, number: number): Promise<PrChecksView> {
    const { github } = this.options;
    const head = await github.prHeadSha(repo, number);
    if (!head) throw new NoPullError(repo, number);
    const key = `${repo.toLowerCase()}#${number}`;
    const now = this.now();
    const kept = this.answers.get(key);
    if (kept && kept.view.head === head && now - kept.at < ANSWER_MS) return kept.view;

    const found = await github.prChecks(repo, head);
    const checks = checkRunsOf(repo, found.map((c) => ({ name: c.name, state: c.state, url: c.link })));
    const byRun = new Map<string, string[]>();
    for (const c of checks) {
      if (c.verdict !== "failed" || !c.runId) continue;
      byRun.set(c.runId, [...(byRun.get(c.runId) ?? []), c.name]);
    }
    const failures: PrChecksView["failures"] = [];
    for (const [runId, names] of [...byRun].slice(0, MAX_FAILED_RUNS)) {
      const gist = await this.gist(repo, runId);
      // A log that cannot be read leaves the run out: the checks are still worth showing.
      if (gist !== null) failures.push({ runId, checks: names, gist });
    }
    const view: PrChecksView = { head, checks, failures };
    this.answers.set(key, { view, at: now });
    if (this.answers.size > MAX_GISTS) this.answers.delete(this.answers.keys().next().value as string);
    return view;
  }

  private now(): number {
    return (this.options.now?.() ?? new Date()).getTime();
  }

  private async pr(repo: string, number: number): Promise<{ title: string; url: string; author: string; createdAt: string }> {
    const listed = this.options.pull?.(repo, number);
    if (listed) return { title: listed.title, url: listed.url, author: listed.author, createdAt: listed.createdAt };
    const node = await this.options.github.prFacts(repo, number);
    if (!node) throw new NoPullError(repo, number);
    return { title: node.title, url: node.url, author: node.author?.login ?? "", createdAt: node.createdAt ?? new Date(this.now()).toISOString() };
  }

  private async gist(repo: string, runId: string): Promise<string | null> {
    const key = `${repo.toLowerCase()}/${runId}`;
    const kept = this.gists.get(key);
    if (kept !== undefined) return kept;
    let log: string;
    try {
      log = await this.options.github.failedRunLog(repo, runId);
    } catch {
      return null;
    }
    // The failing lines come last in a log, so the end is the part to keep.
    const gist = failureGist(log.length > MAX_LOG ? log.slice(-MAX_LOG) : log, GIST_CAP);
    this.gists.set(key, gist);
    if (this.gists.size > MAX_GISTS) this.gists.delete(this.gists.keys().next().value as string);
    return gist;
  }
}
