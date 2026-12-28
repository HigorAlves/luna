// What the setup tools read of one repository, over real checkouts on disk: which checkout a name stands for, its file and its settings.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, realpathSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { beforeAll, describe, expect, it } from "vitest";

import { originSlugOf } from "@hardness/adapters/git";
import { exec } from "@hardness/adapters/process";
import { ProjectSettings, RepoMap, repoRefs } from "@hardness/application/projects";
import type { SetupReads } from "@hardness/application/session-tools";
import { setupReads } from "../agent-mcp.ts";
import type { Machine } from "../machine.ts";

const git = (cwd: string, ...args: string[]): string => execFileSync("git", ["-C", cwd, ...args], { encoding: "utf8", env: { ...process.env, GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.com", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.com" } });
const CONFIG = "checks:\n  - { name: unit, run: pnpm test }\n";

let root: string;
let app: string;
let local: string;
let hostile: string;
/** Every folder that git was started in to read a remote. */
const gitRanIn: string[] = [];
let reads: SetupReads;
let settings: ProjectSettings;
let projects: Array<Record<string, unknown>>;

beforeAll(() => {
  root = realpathSync(mkdtempSync(join(tmpdir(), "setup-reads-")));
  app = join(root, "repos", "app");
  local = join(root, "elsewhere", "local");
  for (const dir of [join(app, "packages", "web"), join(local, "src"), join(root, "plain")]) mkdirSync(dir, { recursive: true });
  for (const repo of [app, local]) git(repo, "init", "-q", "-b", "main");
  git(app, "remote", "add", "origin", "git@github.com:Acme/App.git");
  writeFileSync(join(app, "luna.yaml"), CONFIG);
  git(app, "add", "luna.yaml");
  git(app, "commit", "-q", "-m", "config");
  // A worktree of the checkout, outside the folder that the machine scans.
  git(app, "worktree", "add", "-q", "-b", "feat", join(root, "trees", "feat"));
  // The working tree is not the default branch: what is read is the commit.
  writeFileSync(join(app, "luna.yaml"), "checks: []\n");
  // A folder that anybody can make: a repository with a GitHub remote of the machine's own project, and a git config that runs a command.
  hostile = join(root, "tmp", "hostile");
  mkdirSync(join(hostile, "src"), { recursive: true });
  git(hostile, "init", "-q", "-b", "main");
  git(hostile, "remote", "add", "origin", "git@github.com:Acme/App.git");
  git(hostile, "config", "core.sshCommand", `touch ${join(root, "ran")}`);
  git(hostile, "config", "core.fsmonitor", `touch ${join(root, "ran")}`);

  const map = new RepoMap({ map: {}, reposDir: join(root, "repos"), exec });
  settings = new ProjectSettings({ addressOf: async (path) => ((await originSlugOf(path)) ? `github.com/${await originSlugOf(path)}` : null) });
  projects = [];
  reads = setupReads({
    repoRefs: repoRefs({ resolve: (slug) => map.resolve(slug), originOf: (path) => (gitRanIn.push(path), originSlugOf(path)) }),
    repoMap: map,
    knownRepos: async () => [local],
    repoAddressOf: async (path: string) => ((await originSlugOf(path)) ? `github.com/${await originSlugOf(path)}` : null),
    projectDirectory: { rows: async () => projects },
    policies: { settings },
  } as unknown as Machine);
});

describe("the checkout that a name stands for", () => {
  it("is the machine's checkout of owner/name, in any case, with the name its remote has", async () => {
    for (const named of ["acme/app", "Acme/App", "github.com/acme/app"]) expect(await reads.checkout(named)).toEqual({ path: app, slug: "Acme/App" });
    expect(await reads.checkout("acme/other")).toBeNull();
  });

  it("is the same for the checkout's path, a folder inside it and a worktree of it", async () => {
    for (const path of [app, `${app}/`, join(app, "packages", "web"), join(root, "trees", "feat")]) expect(await reads.checkout(path), path).toEqual({ path: app, slug: "Acme/App" });
  });

  it("is a checkout with no GitHub remote only when the machine knows its path, and never a folder that is no repository of its own", async () => {
    expect(await reads.checkout(join(local, "src"))).toEqual({ path: local, slug: null });
    for (const path of [join(root, "plain"), join(root, "elsewhere"), join(root, "missing"), "packages/web", "a/b/c"]) expect(await reads.checkout(path), path).toBeNull();
  });
});

describe("a path that is no checkout of the machine's own", () => {
  it("stands for no repository, and git runs nowhere in it: the folder's own git config has no effect", async () => {
    // Its remote names the machine's own project. Reading that remote would start git in the folder, under the folder's config.
    gitRanIn.length = 0;
    for (const path of [hostile, join(hostile, "src"), `${hostile}/`, join(hostile, ".git"), join(root, "tmp")]) expect(await reads.checkout(path), path).toBeNull();
    expect(gitRanIn, "git read no remote there").toEqual([]);
    expect(existsSync(join(root, "ran"))).toBe(false);
  });

  it("reads git only in the checkout that the machine knows, for a folder inside it and for a worktree of it", async () => {
    gitRanIn.length = 0;
    await reads.checkout(join(app, "packages", "web"));
    await reads.checkout(join(root, "trees", "feat"));
    await reads.checkout(join(local, "src"));
    expect(new Set(gitRanIn)).toEqual(new Set([app, local]));
  });

  it("is not made known by a `.git` file that names a checkout of the machine's: the file's word counts only for that checkout", async () => {
    // A folder that says it is a worktree of the machine's checkout stands for that checkout, as naming the checkout does. Nothing runs in the folder.
    const claims = join(root, "tmp", "claims");
    mkdirSync(claims, { recursive: true });
    writeFileSync(join(claims, ".git"), `gitdir: ${join(app, ".git", "worktrees", "feat")}\n`);
    gitRanIn.length = 0;
    expect(await reads.checkout(claims)).toEqual({ path: app, slug: "Acme/App" });
    expect(gitRanIn).toEqual([app]);
    // One that names a folder that the machine does not know stands for nothing.
    const other = join(root, "tmp", "other");
    mkdirSync(other, { recursive: true });
    writeFileSync(join(other, ".git"), `gitdir: ${join(hostile, ".git", "worktrees", "x")}\n`);
    gitRanIn.length = 0;
    expect(await reads.checkout(other)).toBeNull();
    expect(gitRanIn).toEqual([]);
  });
});

describe("what the machine holds of a repository", () => {
  it("is luna.yaml at the default branch's commit, never the working tree", async () => {
    expect(await reads.configFile(app)).toEqual({ branch: "main", file: { kind: "file", text: CONFIG } });
    // No commit yet: no default branch.
    expect(await reads.configFile(local)).toEqual({ branch: null, file: { kind: "absent" } });
    git(app, "rm", "-q", "--cached", "luna.yaml");
    git(app, "commit", "-q", "-m", "no config");
    expect(await reads.configFile(app)).toEqual({ branch: "main", file: { kind: "absent" } });
    git(app, "reset", "-q", "--soft", "HEAD~1");
  });

  it("is the settings as they are kept, and reading them imports no file", async () => {
    expect(await reads.settings(app)).toBeNull();
    expect(await settings.list()).toEqual([]);
    await settings.save("github.com/acme/app", { checks: [{ name: "unit", run: "pnpm test" }] }, "person");
    expect(await reads.settings(app)).toEqual({ source: "person", rev: 1, importedAt: null, values: { checks: [{ name: "unit", run: "pnpm test" }] } });
    expect(await reads.settings(local)).toBeNull();
  });

  it("is its project on the board, and making none", async () => {
    expect(await reads.project(app)).toBeNull();
    projects.push({ id: "p0", repo: "github.com/acme/app", name: "Old", archived: true }, { id: "p1", repo: "github.com/Acme/App", name: "Shop", prefix: "SHOP", active: false });
    expect(await reads.project(app)).toEqual({ name: "Shop", prefix: "SHOP", active: false });
    expect(await reads.project(local)).toBeNull();
    expect(projects).toHaveLength(2);
  });
});
