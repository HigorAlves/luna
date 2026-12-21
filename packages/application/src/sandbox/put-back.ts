import type { GitPort } from "@application/shared/ports/git.ts";
import { changedSince } from "./install.ts";

/** What puts a worktree back after a run: git's dirty lines, the tracked files at a commit, and the untracked paths to delete. */
export interface PutBackTree {
  dirtyFiles(path: string): Promise<string[]>;
  restoreFiles(path: string, ref: string, files: string[]): Promise<void>;
  head(path: string): Promise<string>;
  removeFiles(path: string, files: string[]): Promise<void>;
}

/** Puts back what the run changed: the untracked files it made go, the tracked files it changed return to the commit. What was dirty before the run stays. */
async function putBack(tree: PutBackTree, worktree: string, before: string[]): Promise<void> {
  const after = await tree.dirtyFiles(worktree);
  const had = new Set(before);
  // A quoted path (git quotes odd names) cannot be read safely here, so it stays.
  const made = after.filter((l) => l.startsWith("??") && !had.has(l)).map((l) => l.slice(3)).filter((p) => !p.startsWith('"'));
  const changed = changedSince(before, after);
  if (changed.length > 0) await tree.restoreFiles(worktree, await tree.head(worktree), changed);
  if (made.length > 0) await tree.removeFiles(worktree, made);
}

/** Notes what is dirty now; the function it returns puts back what came after. Without a tree, or when git cannot list the files, it does nothing. */
export async function beginPutBack(tree: PutBackTree | undefined, worktree: string): Promise<() => Promise<void>> {
  const before = tree ? await tree.dirtyFiles(worktree).catch(() => null) : null;
  return async () => {
    if (tree && before) await putBack(tree, worktree, before).catch(() => {});
  };
}

/** Runs `run`, then puts the worktree back (also when `run` throws). */
export async function withPutBack<T>(tree: PutBackTree | undefined, worktree: string, run: () => Promise<T>): Promise<T> {
  const restore = await beginPutBack(tree, worktree);
  try {
    return await run();
  } finally {
    await restore();
  }
}

/** The put-back tree that a git port gives. */
export const putBackTreeOf = (git: Pick<GitPort, "dirtyFiles" | "restoreFiles" | "headCommit" | "removeFiles">): PutBackTree => ({
  dirtyFiles: (path) => git.dirtyFiles(path),
  restoreFiles: (path, ref, files) => git.restoreFiles(path, ref, files),
  head: (path) => git.headCommit(path),
  removeFiles: (path, files) => git.removeFiles(path, files),
});
