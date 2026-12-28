// A person approves what a repository builds its image from: the exact base reference luna.yaml or the devcontainer names now, or the
// exact key of the Dockerfile its devcontainer builds now (`dockerfile=sha256:<hex>`, computed from the default branch of the user's checkout, never taken on trust).
// The key of a draft that waits (RFC 0019) is approved the same way, computed again from the draft's commit: the key names no commit, so it counts after the merge.
import { isDockerfileKey } from "@hardness/domain/sandbox";
import { imageSpecOf } from "@hardness/domain/sandbox";
import { baseRefusal, safe } from "@hardness/domain/shared";
import type { GitPort } from "@application/shared/ports/git.ts";
import type { RepoImageSource, RepoImageSourceOf } from "./repo-image-source.ts";
import type { RepoImages } from "./repo-images.ts";

/** A draft that waits, whose ref no longer names the commit that its proof read. */
export interface DraftMoved {
  moved: string;
}

export interface ApproveBaseDeps {
  knownRepos: () => Promise<string[]>;
  policyOf: (repo: string) => Promise<Parameters<typeof baseRefusal>[0]>;
  sourceOf: (repo: string) => Promise<RepoImageSourceOf>;
  /** The source at the commit of the repository's draft that waits, read now; null when none waits. `moved` names the draft's ref when it no longer names
   *  that commit: nothing of such a draft is approved. Absent, only the default branch's key is approved. */
  draftSourceOf?: (repo: string) => Promise<RepoImageSourceOf | DraftMoved | null>;
  approvals: { approve(repo: string, ref: string): Promise<void> };
  /** What was remembered of the repository's refusals and failures is forgotten. */
  approved: (repo: string) => void;
}

export async function approveRepoBase(deps: ApproveBaseDeps, repo: string, base: string): Promise<{ ok: true } | { ok: false; reason: string }> {
  if (!(await deps.knownRepos()).includes(repo)) return { ok: false, reason: "the machine does not know that repository" };
  const source = await deps.sourceOf(repo);
  const refusal = baseRefusal(await deps.policyOf(repo)) ?? source.bounds[0] ?? null;
  if (refusal) return { ok: false, reason: refusal };
  if (isDockerfileKey(base) && source.dockerfile?.key !== base) {
    const draft = await deps.draftSourceOf?.(repo);
    // The person read the branch as it is now. The key is of the commit that the proof read.
    if (draft && "moved" in draft) return { ok: false, reason: `the branch ${safe(draft.moved).slice(0, 255)} moved since the proof: prove again` };
    if (draft?.dockerfile?.key !== base) return { ok: false, reason: "that is not the Dockerfile in the repository's devcontainer.json on the default branch now, or of a draft that waits" };
  } else if (!isDockerfileKey(base)) {
    const spec = imageSpecOf({ base: source.base });
    if (spec.kind !== "repo" || spec.base !== base) return { ok: false, reason: "that is not the base in the repository's luna.yaml now" };
  }
  await deps.approvals.approve(repo, base);
  deps.approved(repo);
  return { ok: true };
}

/**
 * The source of the repository's draft that waits (RFC 0019), for `approveRepoBase`: read at the commit that the proof recorded, and only while the
 * draft's ref still names that commit. The row and the inbox show the ref, so a branch that moved is not what the key was computed from.
 */
export function waitingDraftSource(deps: { images: Pick<RepoImages, "pendingDraft">; source: Pick<RepoImageSource, "forCommit">; git: Pick<GitPort, "commitOf"> }): NonNullable<ApproveBaseDeps["draftSourceOf"]> {
  return async (repo) => {
    const draft = await deps.images.pendingDraft(repo);
    if (!draft) return null;
    if ((await deps.git.commitOf(repo, draft.ref)) !== draft.commit) return { moved: draft.ref };
    return deps.source.forCommit(repo, draft.commit, null);
  };
}

/**
 * The approval of the Dockerfile that a setup gate waits for (RFC 0019): the key of the devcontainer at the proposal's commit, in the store and with the
 * checks of `approveRepoBase`. The gate shows the file's text, so the person approves what they read. A key that a person approved elsewhere meanwhile
 * (the inbox, the repository's row) is approved already.
 */
export async function approveSetupDockerfile(
  deps: Omit<ApproveBaseDeps, "draftSourceOf" | "approvals"> & { sourceAt: (repo: string, commit: string) => Promise<RepoImageSourceOf>; approvals: ApproveBaseDeps["approvals"] & { isApproved(repo: string, ref: string): Promise<boolean> } },
  repo: string,
  commit: string,
  key: string,
): Promise<{ ok: true } | { ok: false; reason: string }> {
  if (!isDockerfileKey(key)) return { ok: false, reason: "that is not a Dockerfile key" };
  if (await deps.approvals.isApproved(repo, key)) return { ok: true };
  return approveRepoBase({ ...deps, draftSourceOf: (r) => deps.sourceAt(r, commit) }, repo, key);
}
