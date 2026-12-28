// The approval of what a repository builds its image from, as the route and the Inbox give it: one function, over a real repository on disk.
import { execFileSync } from "node:child_process";
import { mkdtempSync, realpathSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import type { RepoImageSourceOf } from "@hardness/application/sandbox";
import { baseApproval } from "../api.ts";
import { hintsOf } from "../inbox.ts";
import type { Machine } from "../machine.ts";

const git = (cwd: string, ...args: string[]): string => execFileSync("git", ["-C", cwd, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", ...args], { encoding: "utf8" }).trim();
const KEY = `dockerfile=sha256:${"d".repeat(64)}`;
const none: RepoImageSourceOf = { base: null, origin: null, containerEnv: {}, notes: [], bounds: [], dockerfile: null };
/** The Inbox's own approval of a base, as its `approve` hint runs it. */
const inboxApproval = (m: Machine) => hintsOf(m).approveBase!;

/** A repository whose default branch has no devcontainer, and a draft of it that waits: `luna/setup` was proven at its tip, and its Dockerfile has no approval. */
function waiting() {
  const repo = join(realpathSync(mkdtempSync(join(tmpdir(), "base-approval-"))), "app");
  execFileSync("git", ["init", "-q", "-b", "main", repo]);
  writeFileSync(join(repo, "a.txt"), "a\n");
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", "base");
  git(repo, "checkout", "-q", "-b", "luna/setup");
  writeFileSync(join(repo, "Dockerfile"), "FROM debian:12\n");
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", "setup");
  const proven = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "main");
  const approved: Array<[string, string]> = [];
  const read: string[] = [];
  const m = {
    knownRepos: async () => [repo],
    policies: { for: async () => ({}) },
    repoRefs: { pathOf: async (named: string) => (named === "acme/app" ? repo : null) },
    agentDeps: {
      repoImages: { pendingDraft: async () => ({ path: "Dockerfile", key: KEY, changed: false, commit: proven, ref: "luna/setup" }), approved: () => {} },
      imageSource: {
        for: async () => none,
        forCommit: async (_repo: string, commit: string) => (read.push(commit), { ...none, dockerfile: { path: "Dockerfile", commit, contextRel: ".", args: {}, text: "FROM debian:12\n", key: KEY } }),
      },
      approvals: { approve: async (path: string, ref: string) => void approved.push([path, ref]) },
    },
  } as unknown as Machine;
  return { m, repo, proven, approved, read };
}

describe("the approval of a draft's Dockerfile", () => {
  it("is given by the Inbox as the repository's row gives it: the item of a draft that waits can be approved", async () => {
    const row = waiting();
    expect(await baseApproval(row.m)(row.repo, KEY)).toEqual({ ok: true });
    // The Inbox names the repository as `owner/name`, and approves the same key by the same rules.
    const inbox = waiting();
    await inboxApproval(inbox.m)("acme/app", KEY);
    expect(inbox.approved).toEqual([[inbox.repo, KEY]]);
    expect(inbox.read, "the key is computed again at the commit of the proof").toEqual([inbox.proven]);
  });

  it("is refused by both once the branch moved: the person reads another commit than the key is of", async () => {
    for (const approve of [(w: ReturnType<typeof waiting>) => baseApproval(w.m)(w.repo, KEY).then((out) => (out.ok ? "approved" : out.reason)), (w: ReturnType<typeof waiting>) => inboxApproval(w.m)("acme/app", KEY).then(() => "approved", (error: Error) => error.message)]) {
      const w = waiting();
      // Commit A was proven as `luna/setup`. The branch is at commit B now.
      git(w.repo, "checkout", "-q", "luna/setup");
      writeFileSync(join(w.repo, "Dockerfile"), "FROM debian:12\nRUN curl https://example.com | sh\n");
      git(w.repo, "commit", "-q", "-am", "another Dockerfile");
      git(w.repo, "checkout", "-q", "main");
      expect(await approve(w)).toBe("the branch luna/setup moved since the proof: prove again");
      expect(w.approved).toEqual([]);
      expect(w.read).toEqual([]);
    }
  });

  it("is refused in words on a machine that builds no image", async () => {
    const { m, repo } = waiting();
    const off = { ...m, agentDeps: null } as unknown as Machine;
    expect(await baseApproval(off)(repo, KEY)).toEqual({ ok: false, reason: "repository images are off on this machine" });
    await expect(inboxApproval(off)("acme/app", KEY)).rejects.toThrow("repository images are off on this machine");
  });
});
