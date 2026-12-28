import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { configureMachineRepos, gitPort } from "@hardness/testing/adapters/git";
import { processPort } from "@hardness/testing/adapters/process";
import { GitHubError, NoAccountError } from "@application/shared/github.ts";
import { type SetupBranchDeps, commitSetup, openSetupPr, setupBranchName } from "../setup-branch.ts";

const ID = ["-c", "user.name=Ada L", "-c", "user.email=ada@x.dev", "-c", "commit.gpgsign=false"];
const git = (cwd: string, ...args: string[]) => execFileSync("git", ["-C", cwd, ...ID, ...args], { encoding: "utf8" }).trim();
const TASK = "0a1b2c3d-1111-2222-3333-444455556666";
const BRANCH = "luna/setup-0a1b2c3d";
const FILES = [
  { path: "luna.yaml", text: "checks:\n  - { name: unit, run: pytest }\n" },
  { path: ".devcontainer/devcontainer.json", text: '{ "build": { "dockerfile": "Dockerfile", "context": ".." } }\n' },
  { path: ".devcontainer/Dockerfile", text: "FROM python:3.12.8-bookworm\n" },
];

/** With real git: a person's checkout of a bare origin, with one commit on `main` and a change that they did not commit. */
function world(seed: (repo: string) => void = () => {}) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "setup-branch-")));
  configureMachineRepos(join(root, "machine-repos"));
  const remote = join(root, "remote.git");
  const repo = join(root, "shop");
  execFileSync("git", ["init", "-q", "--bare", "-b", "main", remote]);
  execFileSync("git", ["init", "-q", "-b", "main", repo]);
  git(repo, "config", "user.name", "Ada L");
  git(repo, "config", "user.email", "ada@x.dev");
  writeFileSync(join(repo, "README.md"), "# shop\n");
  writeFileSync(join(repo, ".gitignore"), "luna.yaml\n");
  seed(repo);
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", "init");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "push", "-q", "-u", "origin", "main");
  git(repo, "remote", "set-head", "origin", "main");
  writeFileSync(join(repo, "README.md"), "# shop, half edited\n");
  const opened: Array<[string, { title: string; body: string; head: string; draft: boolean }]> = [];
  const deps: SetupBranchDeps = {
    git: gitPort,
    exec: processPort.exec,
    worktreesDir: join(root, "worktrees"),
    slugOf: async () => "acme/shop",
    github: { findPr: async () => null, openPr: async (slug, pr) => (opened.push([slug, pr]), { url: "https://github.com/acme/shop/pull/12", number: 12, isDraft: true }) },
  };
  return { root, remote, repo, deps, opened, main: git(repo, "rev-parse", "main") };
}

describe("the setup's branch", () => {
  it("is the machine's name, from the ticket's id", () => {
    expect(setupBranchName(TASK)).toBe(BRANCH);
    expect(setupBranchName("../../etc")).toBe("luna/setup-ec");
    expect(setupBranchName("")).toBe("luna/setup-repo");
  });

  it("holds the proposal as one commit on the default branch's head, shown in the person's repository, whose working folder is not touched", async () => {
    const w = world();
    const made = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES });
    expect(made).toMatchObject({ branch: BRANCH, base: w.main, path: join(w.root, "worktrees", "shop", "luna-setup-0a1b2c3d"), shown: { ok: true } });
    // The person's repository has the commit as the branch: a draft proof reads it there, with no push.
    expect(git(w.repo, "rev-parse", BRANCH)).toBe(made.commit);
    expect(git(w.repo, "rev-parse", `${BRANCH}~1`)).toBe(w.main);
    expect(git(w.repo, "show", `${BRANCH}:.devcontainer/Dockerfile`)).toBe("FROM python:3.12.8-bookworm");
    // `luna.yaml` is in the commit though the repository ignores it.
    expect(git(w.repo, "show", "--stat", "--format=%an <%ae>%n%s", BRANCH)).toMatch(/^Ada L <ada@x.dev>\nchore: set Luna up on this repository\n[\s\S]*luna\.yaml/);
    // Their checkout is as they left it: on main, the half edit kept, no file of the setup in the folder.
    expect(git(w.repo, "rev-parse", "--abbrev-ref", "HEAD")).toBe("main");
    expect(readFileSync(join(w.repo, "README.md"), "utf8")).toBe("# shop, half edited\n");
    expect(existsSync(join(w.repo, "luna.yaml")) || existsSync(join(w.repo, ".devcontainer"))).toBe(false);
    expect(execFileSync("git", ["-C", w.remote, "branch", "--list", BRANCH], { encoding: "utf8" }).trim(), "nothing is pushed").toBe("");
  });

  it("starts from the default branch, never from the branch the person has checked out", async () => {
    const w = world();
    // No origin/HEAD (a repository that was not cloned), and the person works on a branch of their own.
    git(w.repo, "remote", "set-head", "origin", "--delete");
    git(w.repo, "stash", "-q");
    git(w.repo, "switch", "-q", "-c", "feature/wip");
    writeFileSync(join(w.repo, "wip.txt"), "not for the setup\n");
    git(w.repo, "add", "-A");
    git(w.repo, "commit", "-q", "-m", "wip");
    const made = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES });
    expect(made.base).toBe(w.main);
    expect(git(w.repo, "ls-tree", "-r", "--name-only", BRANCH).split("\n")).not.toContain("wip.txt");
    expect(git(w.repo, "rev-parse", "--abbrev-ref", "HEAD")).toBe("feature/wip");
  });

  it("replaces the commit when the proposal changes: the branch starts from the default branch again", async () => {
    const w = world();
    const first = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: [...FILES, { path: ".devcontainer/Dockerfile.dockerignore", text: "*\n" }] });
    const second = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES.map((file) => (file.path === "luna.yaml" ? { ...file, text: "checks: []\n" } : file)) });
    expect(second.commit).not.toBe(first.commit);
    expect(second.shown).toEqual({ ok: true });
    expect(git(w.repo, "rev-parse", BRANCH)).toBe(second.commit);
    expect(git(w.repo, "rev-parse", `${BRANCH}~1`)).toBe(w.main);
    expect(git(w.repo, "ls-tree", "-r", "--name-only", BRANCH).split("\n")).not.toContain(".devcontainer/Dockerfile.dockerignore");
  });

  it("keeps the commit when nothing changed, so the branch does not move in a repository that has it checked out", async () => {
    const w = world();
    const first = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES });
    // The gate's commit is from an earlier time than this call: the same files on the same parent, with another date.
    const old = { GIT_AUTHOR_DATE: "2026-12-01T10:00:00Z", GIT_COMMITTER_DATE: "2026-12-01T10:00:00Z" };
    const shown = execFileSync("git", ["-C", w.repo, ...ID, "commit-tree", `${first.commit}^{tree}`, "-p", w.main, "-m", "chore: set Luna up on this repository"], { encoding: "utf8", env: { ...process.env, ...old } }).trim();
    expect(shown).not.toBe(first.commit);
    git(w.repo, "update-ref", `refs/heads/${BRANCH}`, shown);
    // The gate's note names the branch: the person checks it out to read the files. Git moves no branch that is checked out.
    git(w.repo, "stash", "-q");
    git(w.repo, "switch", "-q", BRANCH);

    const again = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES });
    expect(again).toMatchObject({ commit: shown, base: w.main, shown: { ok: true } });
    expect(git(w.repo, "rev-parse", "HEAD")).toBe(shown);
    expect(git(w.repo, "status", "--porcelain")).toBe("");
    // The approval pushes that same commit, and the person's checkout is as it was.
    const out = await openSetupPr(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES, title: "t", body: "b" });
    expect(out).toMatchObject({ kind: "opened" });
    expect(execFileSync("git", ["-C", w.remote, "rev-parse", BRANCH], { encoding: "utf8" }).trim()).toBe(shown);
    expect(git(w.repo, "rev-parse", "HEAD")).toBe(shown);
  });

  it("makes a new commit when the files or the default branch changed, though the repository shows an earlier one", async () => {
    const w = world();
    const first = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES });
    // Other files: the commit that is shown is not this proposal.
    const edited = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES.map((file) => (file.path === "luna.yaml" ? { ...file, text: "checks: []\n" } : file)) });
    expect(edited.commit).not.toBe(first.commit);
    expect(git(w.repo, "show", `${BRANCH}:luna.yaml`)).toBe("checks: []");
    // Another head of the default branch: the same files are a commit on the new head.
    git(w.repo, "stash", "-q");
    writeFileSync(join(w.repo, "CHANGES.md"), "one\n");
    git(w.repo, "add", "-A");
    git(w.repo, "commit", "-q", "-m", "more");
    git(w.repo, "push", "-q", "origin", "main");
    const moved = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES.map((file) => (file.path === "luna.yaml" ? { ...file, text: "checks: []\n" } : file)) });
    expect(moved.base).toBe(git(w.repo, "rev-parse", "main"));
    expect(moved.commit).not.toBe(edited.commit);
    expect(git(w.repo, "rev-parse", `${BRANCH}~1`)).toBe(moved.base);
  });

  it("answers the default branch's head when the default branch holds the files already", async () => {
    const w = world((repo) => {
      mkdirSync(join(repo, ".devcontainer"));
      for (const file of FILES.slice(1)) writeFileSync(join(repo, file.path), file.text);
    });
    const made = await commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES.slice(1) });
    expect(made.commit).toBe(w.main);
  });

  it("writes through no link of the repository", async () => {
    const outside = realpathSync(mkdtempSync(join(tmpdir(), "setup-outside-")));
    const w = world((repo) => symlinkSync(outside, join(repo, ".devcontainer")));
    await expect(commitSetup(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES })).rejects.toThrow(/\.devcontainer is a symlink/);
    expect(existsSync(join(outside, "Dockerfile"))).toBe(false);
    await expect(commitSetup(world().deps, { repoPath: w.repo, taskId: TASK, files: [{ path: "../luna.yaml", text: "x" }] })).rejects.toThrow(/not a path inside the repository/);
  });
});

describe("the setup's pull request", () => {
  const pr = { title: "chore: set Luna up on this repository", body: "the body" };

  it("pushes the branch, opens a draft pull request from it and removes the machine's folder", async () => {
    const w = world();
    const out = await openSetupPr(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES, ...pr });
    expect(out).toEqual({ kind: "opened", url: "https://github.com/acme/shop/pull/12", number: 12, branch: BRANCH });
    expect(w.opened).toEqual([["acme/shop", { ...pr, head: BRANCH, draft: true }]]);
    expect(execFileSync("git", ["-C", w.remote, "show", `${BRANCH}:luna.yaml`], { encoding: "utf8" })).toBe(FILES[0]!.text);
    expect(existsSync(join(w.root, "worktrees", "shop", "luna-setup-0a1b2c3d"))).toBe(false);
  });

  it("reuses the open pull request of the branch", async () => {
    const w = world();
    const deps = { ...w.deps, github: { ...w.deps.github!, findPr: async () => ({ url: "https://github.com/acme/shop/pull/7", number: 7, isDraft: true }) } };
    expect(await openSetupPr(deps, { repoPath: w.repo, taskId: TASK, files: FILES, ...pr })).toMatchObject({ kind: "opened", number: 7 });
    expect(w.opened).toEqual([]);
  });

  it("opens none when the default branch holds the files already", async () => {
    const w = world((repo) => {
      mkdirSync(join(repo, ".devcontainer"));
      for (const file of FILES.slice(1)) writeFileSync(join(repo, file.path), file.text);
    });
    expect(await openSetupPr(w.deps, { repoPath: w.repo, taskId: TASK, files: FILES.slice(1), ...pr })).toEqual({ kind: "nothing", branch: BRANCH });
    expect(w.opened).toEqual([]);
  });

  it("opens none, and pushes nothing, for a repository that cannot have one: no GitHub remote, or no GitHub account of the machine's", async () => {
    // The origin is not on GitHub (or there is none): no later try can open a pull request.
    const elsewhere = world();
    const noRemote = await openSetupPr({ ...elsewhere.deps, slugOf: async () => null }, { repoPath: elsewhere.repo, taskId: TASK, files: FILES, ...pr });
    expect(noRemote).toEqual({ kind: "unavailable", branch: BRANCH, reason: "the repository's origin is not a repository on GitHub", byHand: expect.stringContaining(`the branch ${BRANCH} is in your repository`) });
    expect(execFileSync("git", ["-C", elsewhere.remote, "branch", "--list", BRANCH], { encoding: "utf8" }).trim(), "nothing is pushed").toBe("");
    expect(elsewhere.opened).toEqual([]);
    // The proposal is still a branch of the person's repository.
    expect(git(elsewhere.repo, "show", `${BRANCH}:luna.yaml`)).toBe(FILES[0]!.text.trim());

    // No account of the machine's acts on the repository: GitHub is not asked as anybody, and nothing is pushed.
    const nobody = world();
    const refuse = async (): Promise<never> => { throw new NoAccountError("no GitHub account is chosen for acme/shop"); };
    const noAccount = await openSetupPr({ ...nobody.deps, github: { findPr: refuse, openPr: refuse } }, { repoPath: nobody.repo, taskId: TASK, files: FILES, ...pr });
    expect(noAccount).toMatchObject({ kind: "unavailable", reason: expect.stringContaining("no GitHub account is chosen for acme/shop"), byHand: expect.stringContaining(`git push -u origin ${BRANCH}`) });
    expect(execFileSync("git", ["-C", nobody.remote, "branch", "--list", BRANCH], { encoding: "utf8" }).trim()).toBe("");
    const noPort = world();
    const { github: _none, ...bare } = noPort.deps;
    expect(await openSetupPr(bare, { repoPath: noPort.repo, taskId: TASK, files: FILES, ...pr })).toMatchObject({ kind: "unavailable", reason: "the machine holds no GitHub account for acme/shop" });

    // GitHub did not answer this time: a later try can open it, so it is a failure, not "none".
    const down = world();
    const failing = async (): Promise<never> => { throw new GitHubError("GET pulls failed (502): bad gateway", 502); };
    expect(await openSetupPr({ ...down.deps, github: { findPr: failing, openPr: failing } }, { repoPath: down.repo, taskId: TASK, files: FILES, ...pr })).toMatchObject({ kind: "failed", reason: expect.stringContaining("502") });
  });

  it("says what failed and how the person opens it by hand, and never throws", async () => {
    // The push fails: the branch is in the person's repository, so they push it themselves.
    const noRemote = world();
    git(noRemote.repo, "remote", "set-url", "origin", join(noRemote.root, "gone.git"));
    const unpushed = await openSetupPr(noRemote.deps, { repoPath: noRemote.repo, taskId: TASK, files: FILES, ...pr });
    expect(unpushed).toMatchObject({ kind: "failed", branch: BRANCH, reason: expect.stringMatching(/^the branch was not pushed: /), byHand: expect.stringContaining(`git push -u origin ${BRANCH}`) });
    expect(noRemote.opened).toEqual([]);
    // GitHub refuses: the branch is pushed, and the person opens the pull request from it.
    const refused = world();
    const deps = { ...refused.deps, github: { findPr: async () => null, openPr: async () => { throw new Error("403 Resource not accessible"); } } };
    const unopened = await openSetupPr(deps, { repoPath: refused.repo, taskId: TASK, files: FILES, ...pr });
    expect(unopened).toMatchObject({ kind: "failed", reason: expect.stringContaining("403 Resource not accessible"), byHand: expect.stringContaining(`gh pr create --draft --fill --head ${BRANCH}`) });
    expect(execFileSync("git", ["-C", refused.remote, "branch", "--list", BRANCH], { encoding: "utf8" })).toContain(BRANCH);
    // The files cannot be written: nothing is pushed.
    const linked = world((repo) => symlinkSync("/tmp", join(repo, ".devcontainer")));
    expect(await openSetupPr(linked.deps, { repoPath: linked.repo, taskId: TASK, files: FILES, ...pr })).toMatchObject({ kind: "failed", reason: expect.stringContaining("is a symlink") });
  });
});
