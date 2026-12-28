// The branch a setup's proposal lives on (RFC 0019). The branch and its work folder are the machine's own: nothing is written in the person's
// working folder. The setup stage commits the proposal there and shows the commit in the person's repository as that branch, so a draft proof
// reads it with no push. The approval of the gate makes the commit again from the texts that the gate showed, pushes the branch and opens the
// draft pull request. The same files on the same parent are the same commit each time, so a branch that the person checked out does not move.
// A failed step is reported, never thrown: the settings are saved before this runs.
import { lstat, mkdir, realpath, writeFile } from "node:fs/promises";
import { basename, dirname, join } from "node:path";

import { SetupDevcontainer } from "@hardness/contracts";

import { type GitHub, NoAccountError, type PrRef } from "@application/shared/github.ts";
import type { GitPort } from "@application/shared/ports/git.ts";
import { type ExecFn, pushBranch } from "@application/ship/stages/deliver.ts";
import { CONFIG_FILE } from "@hardness/domain/projects";
import { setupDevcontainerFiles } from "@hardness/domain/sandbox";
import { HOST_GIT } from "@hardness/domain/shared";
import { inert } from "./retro-text.ts";

export interface SetupFile {
  /** From the repository root, with `/` between the parts. The machine chooses it, never a model. */
  path: string;
  text: string;
}

export interface SetupBranchDeps {
  git: Pick<GitPort, "at" | "ensureClone" | "defaultHead" | "defaultBranchCommit" | "headCommit" | "publishBranch" | "pushRemote" | "originSlugOf" | "removeWorktree">;
  exec: ExecFn;
  /** Where the machine's work folders live: the setup's is `<dir>/<repo>/luna-setup-<ticket>`. */
  worktreesDir: string;
  github?: Pick<GitHub, "openPr" | "findPr">;
  /** The `owner/name` of a work folder (default: its origin); tests give one. */
  slugOf?: (cwd: string) => Promise<string | null>;
}

export interface SetupTarget {
  repoPath: string;
  taskId: string;
  files: readonly SetupFile[];
}

export interface SetupCommit {
  /** The machine's work folder of the branch. */
  path: string;
  branch: string;
  /** The default branch's head that the branch was cut from. */
  base: string;
  /** The commit that holds the files: `base` itself when the default branch holds them already. */
  commit: string;
  /** Whether the person's repository has the commit, as the branch. A draft proof needs it there. */
  shown: { ok: true } | { ok: false; note: string };
}

export type SetupPr =
  | { kind: "opened"; url: string; number: number; branch: string }
  /** The default branch holds the files already: there is nothing to propose. */
  | { kind: "nothing"; branch: string }
  /** The repository cannot have a pull request from the machine: its origin is not on GitHub, or the machine holds no GitHub account for it.
   *  No later try opens one. Nothing was pushed. `byHand` says how the person gets the files into the repository. */
  | { kind: "unavailable"; reason: string; byHand: string; branch: string }
  /** This try failed, and a later one can open it. `byHand` says how the person opens the pull request themselves. */
  | { kind: "failed"; reason: string; byHand: string; branch: string };

const COMMIT_MESSAGE = "chore: set Luna up on this repository";

/** The files of a proposal: `luna.yaml` with the config's text, then the devcontainer's, each under the name the machine gives it. */
export const setupFiles = (config: string, devcontainer: SetupDevcontainer | null): SetupFile[] => [{ path: CONFIG_FILE, text: config }, ...(devcontainer ? setupDevcontainerFiles(devcontainer) : [])];

/** The files of the proposal that a setup gate shows, from its payload: what the person read is what is committed. Null when the gate shows no config. */
export function setupFilesOf(requested: Record<string, unknown>): SetupFile[] | null {
  if (typeof requested.config !== "string") return null;
  const shown = requested.devcontainer as Record<string, unknown> | undefined;
  const proposed = shown && typeof shown === "object" ? SetupDevcontainer.safeParse({ dir: shown.dir, json: shown.json, dockerfile: shown.dockerfile, ...(shown.dockerignore !== undefined ? { dockerignore: shown.dockerignore } : {}) }) : null;
  return setupFiles(requested.config, proposed?.success ? proposed.data : null);
}

const line = (text: unknown, max: number): string => inert(typeof text === "string" ? text : "").replace(/\s+/g, " ").trim().slice(0, max);

/** The title and the body of the setup's pull request: the machine's words around the proposal's own (model text: inert, one line each, capped). */
export function setupPrText(requested: Record<string, unknown>, files: readonly SetupFile[]): { title: string; body: string } {
  const proof = Array.isArray(requested.proof) ? (requested.proof as Array<{ name?: unknown; cmd?: unknown; ok?: unknown }>) : [];
  const app = requested.app as { ok?: unknown; seconds?: unknown; reason?: unknown } | undefined;
  const notes = Array.isArray(requested.notes) ? requested.notes.filter((note): note is string => typeof note === "string") : [];
  const proven = [
    ...proof.slice(0, 50).map((check) => `- ${check.ok === true ? "passed" : "failed"}: ${line(check.name, 120)} (\`${line(check.cmd, 200).replaceAll("`", "'")}\`)`),
    ...(app ? [app.ok === true ? `- the app started and answered in ${Number(app.seconds) || 0} s` : `- the app did not start: ${line(app.reason, 300)}`] : []),
  ];
  const body = [
    "Sets Luna up on this repository.",
    ...(line(requested.summary, 2000) ? ["", line(requested.summary, 2000)] : []),
    "",
    "## Files",
    ...files.map((file) => `- \`${file.path}\``),
    "",
    "## Proven in the sandbox",
    ...(proven.length > 0 ? proven : ["- nothing was proven before this pull request"]),
    ...(notes.length > 0 ? ["", "## Notes", ...notes.slice(0, 30).map((note) => `- ${line(note, 500)}`)] : []),
    "",
    "The settings are saved in Luna already. The merge gives the repository its files and its image: the approval of a Dockerfile holds after the merge.",
  ].join("\n");
  return { title: COMMIT_MESSAGE, body };
}

/** The branch of a ticket's setup: the machine's name, never a model's. */
export const setupBranchName = (taskId: string): string => `luna/setup-${taskId.replace(/[^0-9a-f]/gi, "").slice(0, 8) || "repo"}`;

const message = (error: unknown): string => (error instanceof Error ? error.message : String(error));

/** Writes one file of the proposal. No folder on its way, and not the file itself, may be a link (the repository can hold one, and the host
 *  would write through it, outside the work folder), and the file is a regular file or new. */
async function writeGuarded(root: string, file: SetupFile): Promise<void> {
  const parts = file.path.split("/");
  if (parts.some((part) => part === "" || part === "." || part === "..")) throw new Error(`${file.path} is not a path inside the repository`);
  for (let i = 1; i <= parts.length; i += 1) {
    const rel = parts.slice(0, i).join("/");
    const info = await lstat(join(root, rel)).catch(() => null);
    if (info?.isSymbolicLink()) throw new Error(`${rel} is a symlink in the repository: the setup files are not written`);
    if (info && (i < parts.length ? !info.isDirectory() : !info.isFile())) throw new Error(`${rel} is not a ${i < parts.length ? "folder" : "regular file"} in the repository: the setup files are not written`);
  }
  const target = join(root, file.path);
  await mkdir(dirname(target), { recursive: true });
  if ((await realpath(dirname(target))) !== join(await realpath(root), dirname(file.path))) throw new Error(`${dirname(file.path)} is not inside the work folder: the setup files are not written`);
  await writeFile(target, file.text);
}

/** The commit of the branch in the person's repository, where a person can have it checked out; null when the repository has no such branch. */
async function shownTip(deps: Pick<SetupBranchDeps, "exec">, repoPath: string, branch: string): Promise<string | null> {
  const out = await deps.exec("git", [...HOST_GIT, "-C", repoPath, "rev-parse", "--verify", "--quiet", "--end-of-options", `refs/heads/${branch}^{commit}`]).catch(() => null);
  const sha = out?.code === 0 ? out.stdout.trim() : "";
  return /^[0-9a-f]{40,64}$/.test(sha) ? sha : null;
}

/**
 * Commits the files on the ticket's setup branch, cut from the default branch's head (fetched first), and shows
 * the branch in the person's repository. A second call replaces the branch: it starts from the default branch again, so what an earlier
 * proposal wrote and this one does not is gone. A call that changes nothing (the same files on the same head) keeps the commit that the
 * person's repository shows, so no ref moves there. Throws when the files cannot be written or committed.
 */
export async function commitSetup(deps: SetupBranchDeps, target: SetupTarget): Promise<SetupCommit> {
  const { repoPath, files } = target;
  const branch = setupBranchName(target.taskId);
  const path = join(deps.worktreesDir, basename(repoPath), branch.replaceAll("/", "-"));
  // `defaultHead` fetches origin. With no `origin/HEAD` it answers the person's own HEAD, which can be a branch of theirs: the default branch as a
  // ticket reads it (`origin/HEAD`, else main, else master) comes first.
  const fetched = await deps.git.defaultHead(repoPath);
  const base = (await deps.git.defaultBranchCommit(repoPath))?.commit ?? fetched;
  // The gate's note names the branch, so a person may have it checked out to read it, and git moves no branch that is checked out.
  const tip = await shownTip(deps, repoPath, branch);
  // The folder is put at the default branch's head each time: its tracked files as committed, the files of an earlier proposal removed.
  await deps.git.ensureClone(repoPath, { path, branch }, { commit: base });
  for (const file of files) await writeGuarded(path, file);
  const run = (args: string[]) => deps.exec("git", [...HOST_GIT, ...deps.git.at(path), ...args]);
  const must = async (what: string, args: string[]) => {
    const out = await run(args);
    if (out.code !== 0) throw new Error(`git ${what} failed: ${(out.stderr || out.stdout).trim()}`);
  };
  // Forced: a repository that ignores `luna.yaml` or its devcontainer still gets the files of its setup.
  await must("add", ["add", "--force", "--", ...files.map((file) => file.path)]);
  const staged = await run(["diff", "--cached", "--quiet"]);
  if (staged.code !== 0) {
    // A new commit has a new date, so a new id. The commit that is shown stays when it is this one: one parent, the head, and the same files.
    const kept = tip !== null && (await run(["rev-list", "--parents", "-n", "1", tip])).stdout.trim() === `${tip} ${base}` && (await run(["diff", "--cached", "--quiet", tip])).code === 0;
    if (kept) await must("reset", ["reset", "--soft", "--quiet", tip]);
    else await must("commit", ["-c", "commit.gpgsign=false", "commit", "--quiet", "-m", COMMIT_MESSAGE]);
  }
  const commit = await deps.git.headCommit(path);
  // The repository shows this commit already: nothing is fetched there, because git refuses a fetch into a branch that is checked out.
  return { path, branch, base, commit, shown: commit === tip ? { ok: true } : await deps.git.publishBranch(repoPath, path, branch) };
}

/**
 * Makes the commit again from the approved texts, pushes the branch and opens the draft pull request (an open one of the branch is reused).
 * The machine's work folder goes once the pull request is open. A repository that cannot have a pull request is told apart from a try that
 * failed, before anything is pushed. Never throws.
 */
export async function openSetupPr(deps: SetupBranchDeps, target: SetupTarget & { title: string; body: string }): Promise<SetupPr> {
  const branch = setupBranchName(target.taskId);
  let made: SetupCommit;
  try {
    made = await commitSetup(deps, target);
  } catch (error) {
    return { kind: "failed", branch, reason: `the files were not committed on the machine's branch: ${message(error)}`, byHand: "write the files that this gate shows in your checkout, commit them on a branch and open a pull request from it" };
  }
  if (made.commit === made.base) return { kind: "nothing", branch };
  const unshown = made.shown.ok ? "" : ` (the branch ${branch} could not be shown in your repository: ${made.shown.note})`;
  const fromCheckout = made.shown.ok ? `the branch ${branch} is in your repository: run \`git push -u origin ${branch}\` in your checkout, then \`gh pr create --draft --fill --head ${branch}\`` : `write the files that this gate shows in your checkout, commit them on a branch and open a pull request from it${unshown}`;
  let slug: string | null;
  let open: PrRef | null;
  try {
    slug = await (deps.slugOf ?? deps.git.originSlugOf)(made.path);
    if (!slug) return { kind: "unavailable", branch, reason: "the repository's origin is not a repository on GitHub", byHand: made.shown.ok ? `the branch ${branch} is in your repository with the files: merge it, or push it where the repository lives` : `write the files that this gate shows in your checkout and commit them${unshown}` };
    if (!deps.github) return { kind: "unavailable", branch, reason: `the machine holds no GitHub account for ${slug}`, byHand: fromCheckout };
    // Asked before the push: the answer says whether an account of the machine's acts on this repository at all.
    open = await deps.github.findPr(slug, branch);
  } catch (error) {
    if (error instanceof NoAccountError) return { kind: "unavailable", branch, reason: `the machine holds no GitHub account for this repository (${message(error)})`, byHand: fromCheckout };
    return { kind: "failed", branch, reason: `GitHub did not say whether the branch ${branch} has a pull request: ${message(error)}`, byHand: fromCheckout };
  }
  const pushError = await pushBranch(deps.git, deps.exec, branch, made.path, { force: true }).catch(message);
  if (pushError) return { kind: "failed", branch, reason: `the branch was not pushed: ${pushError}`, byHand: fromCheckout };
  try {
    const pr = open ?? (await deps.github.openPr(slug, { title: target.title, body: target.body, head: branch, draft: true }));
    await deps.git.removeWorktree(target.repoPath, made.path).catch(() => {});
    return { kind: "opened", url: pr.url, number: pr.number, branch };
  } catch (error) {
    return { kind: "failed", branch, reason: `the branch ${branch} is pushed, but the pull request was not opened: ${message(error)}`, byHand: `open a pull request from the branch ${branch} on GitHub, or run \`gh pr create --draft --fill --head ${branch}\` in your checkout` };
  }
}
