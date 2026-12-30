import { execFileSync } from "node:child_process";
import { mkdtempSync, realpathSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { afterEach, describe, expect, it } from "vitest";

import { configureMachineRepos, ensureClone, machineGitDir, machineRepoRoot, pushedBaseOf } from "../index.ts";

const git = (cwd: string, ...args: string[]): string => execFileSync("git", ["-C", cwd, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", ...args], { encoding: "utf8" }).trim();
const root = machineRepoRoot();
afterEach(() => configureMachineRepos(root));

describe("pushedBaseOf", () => {
  it("is the project's commit until the machine pushed, then the last push that the branch still holds", async () => {
    const dir = realpathSync(mkdtempSync(join(tmpdir(), "pushed-base-")));
    configureMachineRepos(join(dir, "repos"));
    const repo = join(dir, "repo");
    execFileSync("git", ["init", "-q", "-b", "main", repo]);
    writeFileSync(join(repo, "a"), "1");
    git(repo, "add", "-A");
    git(repo, "commit", "-qm", "one");
    const start = git(repo, "rev-parse", "HEAD");
    const work = join(dir, "work");
    await ensureClone(repo, { branch: "task/x", path: work });
    const at = (...args: string[]) => git(work, `--git-dir=${machineGitDir(work)}`, `--work-tree=${work}`, ...args);
    const commit = (text: string): string => {
      writeFileSync(join(work, "b"), text);
      at("add", "b");
      at("commit", "-qm", text);
      return at("rev-parse", "HEAD");
    };
    const first = commit("first");
    expect(await pushedBaseOf(work, repo)).toBe(start);
    at("update-ref", "refs/luna/pushed/wip/task/x", first);
    commit("second");
    expect(await pushedBaseOf(work, repo)).toBe(first);
    // Rewritten since the push: the remote does not have these commits.
    at("reset", "-q", "--hard", start);
    commit("again");
    expect(await pushedBaseOf(work, repo)).toBe(start);
  });
});
