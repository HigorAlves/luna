// The GitHub area of RFC 0015: the accounts and which one each repository uses, and a client's own writes on a PR.
import type { Context } from "hono";

import { githubAreaRoutes, githubErrors, type PullsAccounts } from "@hardness/adapters/http";
import { githubRefusal } from "@hardness/adapters/http";
import type { GitHubAccountStore, GitHubActivity, GitHubPicks } from "@hardness/application/github";
import { type GitHub, GitHubError } from "@hardness/application/shared";
import { NoPullError } from "@hardness/application/github";
import { GitHubAvatars, PrReads, PrWrites } from "@hardness/application/github";
import type { SendOnce } from "@hardness/application/ops";
import { GITHUB_HOST } from "@hardness/domain/github";

export interface GitHubAreaDeps {
  store: GitHubAccountStore;
  picks: GitHubPicks;
  /** The routed port: each call goes to its repository's account. */
  github: GitHub;
  pulls: PullsAccounts;
  once: SendOnce;
  /** The feed and the seen mark; absent: a PR's story and its checks are read with no recorded facts, and the feed is not mounted. */
  activity?: GitHubActivity;
  /** `settings/github.enabled`; absent, on. */
  enabled?: () => boolean | Promise<boolean>;
  /** What the area runs beside its routes (git's credential socket). */
  loops?: ReadonlyArray<{ name: string; start(): void | Promise<void>; stop(): void | Promise<void> }>;
}

export function githubArea({ store, picks, github, pulls, once, activity, enabled = () => true, loops = [] }: GitHubAreaDeps) {
  // The lists first: they hold a PR's title and author, so a read of its story needs no call to GitHub for them.
  const listed = (repo: string, number: number) => [...pulls.snapshot.prs, ...pulls.all.prs].find((p) => p.number === number && p.repo.toLowerCase() === repo.toLowerCase()) ?? null;
  const reads = new PrReads({ github, pull: listed, ...(activity ? { facts: (repo, number) => activity.forPr(repo, number), you: () => activity.yours() } : {}) });
  return {
    id: "github",
    routes: githubAreaRoutes({ store, picks, pulls, once, reads, avatars: new GitHubAvatars({ github }), ...(activity ? { activity } : {}), writes: new PrWrites({ github, repoll: () => pulls.pollOnce() }) }),
    loops,
    capabilities: async () => ({ id: "github", enabled: await enabled(), accounts: (await store.list()).filter((a) => a.host === GITHUB_HOST).map((a) => a.id) }),
    onError: (error: Error, c: Context): Response | null => {
      const own = githubErrors(error, c);
      if (own) return own;
      if (error instanceof NoPullError) return c.json({ error: "no_pull", message: error.message }, 404);
      if (error instanceof GitHubError && (error.status !== undefined || error.graphqlType !== undefined)) return githubRefusal(c, error);
      return null;
    },
  };
}
