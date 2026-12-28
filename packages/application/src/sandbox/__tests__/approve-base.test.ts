import { describe, expect, it } from "vitest";

import { type DraftMoved, approveRepoBase, approveSetupDockerfile, waitingDraftSource } from "../approve-base.ts";
import type { RepoImageSourceOf } from "../repo-image-source.ts";

const KEY = `dockerfile=sha256:${"f".repeat(64)}`;
const none: RepoImageSourceOf = { base: null, origin: null, containerEnv: {}, notes: [], bounds: [], dockerfile: null };
const withDockerfile: RepoImageSourceOf = { ...none, dockerfile: { path: "Dockerfile", commit: "c0ffee", contextRel: ".", args: {}, text: "FROM x\n", key: KEY } };

function make(source: RepoImageSourceOf, over: { known?: string[]; refusal?: string | null; draft?: RepoImageSourceOf | DraftMoved | null } = {}) {
  const approved: Array<[string, string]> = [];
  let forgot = 0;
  const approve = (repo: string, base: string) =>
    approveRepoBase({
      knownRepos: async () => over.known ?? ["/r"],
      policyOf: async () => ({ bounds: { image: over.refusal ? [over.refusal] : [] } }),
      sourceOf: async () => source,
      ...(over.draft !== undefined ? { draftSourceOf: async () => over.draft! } : {}),
      approvals: { approve: async (r, b) => void approved.push([r, b]) },
      approved: () => void forgot++,
    }, repo, base);
  return { approve, approved, forgot: () => forgot };
}

describe("approving what a repository builds its image from", () => {
  it("approves the base luna.yaml or the devcontainer names now, and no other reference", async () => {
    const t = make({ ...none, base: "debian:12", origin: "luna.yaml" });
    expect(await t.approve("/r", "debian:12")).toEqual({ ok: true });
    expect(await t.approve("/r", "debian:13")).toMatchObject({ ok: false, reason: expect.stringContaining("not the base") });
    expect(t.approved).toEqual([["/r", "debian:12"]]);
    expect(t.forgot()).toBe(1);
  });

  it("approves a Dockerfile key only when it is the key computed from the default branch now", async () => {
    const t = make(withDockerfile);
    expect(await t.approve("/r", KEY)).toEqual({ ok: true });
    expect(t.approved).toEqual([["/r", KEY]]);
    const stale = `dockerfile=sha256:${"0".repeat(64)}`;
    expect(await t.approve("/r", stale)).toMatchObject({ ok: false, reason: expect.stringContaining("not the Dockerfile") });
    expect(t.approved).toHaveLength(1);
  });

  it("refuses the key of a Dockerfile only the working tree has", async () => {
    const workingTreeKey = `dockerfile=sha256:${"a".repeat(64)}`;
    const t = make(withDockerfile);
    expect(await t.approve("/r", workingTreeKey)).toMatchObject({ ok: false, reason: expect.stringContaining("on the default branch now") });
    expect(t.approved).toEqual([]);
  });

  it("refuses a Dockerfile key when the default branch has no Dockerfile to build, or a base wins", async () => {
    expect(await make(none).approve("/r", KEY)).toMatchObject({ ok: false });
    expect(await make({ ...withDockerfile, dockerfile: null, base: "go:1", origin: "devcontainer" }).approve("/r", KEY)).toMatchObject({ ok: false });
  });

  it("approves the key of a draft that waits, read again at the draft's commit: the hash is the approval", async () => {
    const DRAFT = `dockerfile=sha256:${"d".repeat(64)}`;
    const draft: RepoImageSourceOf = { ...none, dockerfile: { path: ".devcontainer/Dockerfile", commit: "d".repeat(40), contextRel: ".devcontainer", args: {}, text: "FROM debian:12\n", key: DRAFT } };
    // The default branch has no devcontainer yet: the setup's branch brings it.
    const t = make(none, { draft });
    expect(await t.approve("/r", DRAFT)).toEqual({ ok: true });
    expect(t.approved).toEqual([["/r", DRAFT]]);
    expect(t.forgot()).toBe(1);
    // The default branch's own key is approved as before, with a draft waiting beside it.
    const both = make(withDockerfile, { draft });
    expect(await both.approve("/r", KEY)).toEqual({ ok: true });
    expect(await both.approve("/r", DRAFT)).toEqual({ ok: true });
  });

  it("refuses a key that is neither the default branch's nor the waiting draft's, and a draft's key the source at its commit no longer gives", async () => {
    const DRAFT = `dockerfile=sha256:${"d".repeat(64)}`;
    const other = `dockerfile=sha256:${"a".repeat(64)}`;
    const draft: RepoImageSourceOf = { ...none, dockerfile: { path: "Dockerfile", commit: "d".repeat(40), contextRel: ".", args: {}, text: "FROM x\n", key: DRAFT } };
    expect(await make(withDockerfile, { draft }).approve("/r", other)).toMatchObject({ ok: false, reason: expect.stringContaining("not the Dockerfile") });
    // No draft waits, or its commit gives no Dockerfile now (the machine's policy turned the devcontainer off): the key is taken from nobody's word.
    expect(await make(none, { draft: null }).approve("/r", DRAFT)).toMatchObject({ ok: false });
    expect(await make(none, { draft: none }).approve("/r", DRAFT)).toMatchObject({ ok: false });
    expect(await make(none).approve("/r", DRAFT)).toMatchObject({ ok: false });
  });

  it("refuses the key of a draft whose branch moved since its proof: the person read another commit than the key is of", async () => {
    const DRAFT = `dockerfile=sha256:${"d".repeat(64)}`;
    const t = make(none, { draft: { moved: "luna/setup" } });
    expect(await t.approve("/r", DRAFT)).toEqual({ ok: false, reason: "the branch luna/setup moved since the proof: prove again" });
    expect(t.approved).toEqual([]);
    // The default branch's own key needs no draft: it is approved as before.
    const both = make(withDockerfile, { draft: { moved: "luna/setup" } });
    expect(await both.approve("/r", KEY)).toEqual({ ok: true });
    expect(await both.approve("/r", DRAFT)).toMatchObject({ ok: false, reason: expect.stringContaining("moved since the proof") });
  });

  it("refuses a repository the machine does not know, and what the machine's policy refuses", async () => {
    expect(await make(withDockerfile, { known: [] }).approve("/r", KEY)).toMatchObject({ ok: false, reason: expect.stringContaining("does not know") });
    expect(await make(withDockerfile, { refusal: "images.repo_base: deny" }).approve("/r", KEY)).toEqual({ ok: false, reason: "images.repo_base: deny" });
    expect(await make({ ...withDockerfile, bounds: ["devcontainer.json build.dockerfile is refused (images.repo_base: deny)"] }).approve("/r", KEY)).toMatchObject({ ok: false });
  });
});

describe("the source of a draft that waits", () => {
  const A = "a".repeat(40);
  const B = "b".repeat(40);
  const DRAFT = `dockerfile=sha256:${"d".repeat(64)}`;
  const atA: RepoImageSourceOf = { ...none, dockerfile: { path: ".devcontainer/Dockerfile", commit: A, contextRel: ".", args: {}, text: "FROM debian:12\n", key: DRAFT } };
  function waiting(branchAt: string | null, draft: { ref: string; commit: string } | null = { ref: "luna/setup", commit: A }) {
    const read: string[] = [];
    const asked: string[] = [];
    const source = waitingDraftSource({
      images: { pendingDraft: async () => (draft ? { path: ".devcontainer/Dockerfile", key: DRAFT, changed: false, ...draft } : null) },
      source: { forCommit: async (_repo, commit) => (read.push(commit), atA) },
      git: { commitOf: async (_repo, ref) => (asked.push(ref), branchAt) },
    });
    return { source, read, asked };
  }

  it("is read at the commit that the proof recorded, while the draft's ref still names that commit", async () => {
    const { source, read, asked } = waiting(A);
    expect(await source("/r")).toBe(atA);
    expect([asked, read]).toEqual([["luna/setup"], [A]]);
    expect(await waiting(A, null).source("/r")).toBeNull();
  });

  it("is `moved` when the ref names another commit, or none: commit A was proven as luna/setup, and the branch is at B now", async () => {
    for (const now of [B, null]) {
      const { source, read } = waiting(now);
      expect(await source("/r")).toEqual({ moved: "luna/setup" });
      expect(read, "nothing of the draft is read").toEqual([]);
    }
  });

  it("makes the approval refuse the key of commit A once the branch is at B", async () => {
    const approved: string[] = [];
    const approve = (branchAt: string) =>
      approveRepoBase({ knownRepos: async () => ["/r"], policyOf: async () => ({}), sourceOf: async () => none, draftSourceOf: waiting(branchAt).source, approvals: { approve: async (_r, b) => void approved.push(b) }, approved: () => {} }, "/r", DRAFT);
    expect(await approve(B)).toEqual({ ok: false, reason: "the branch luna/setup moved since the proof: prove again" });
    expect(approved).toEqual([]);
    expect(await approve(A)).toEqual({ ok: true });
    expect(approved).toEqual([DRAFT]);
  });
});

describe("approving the Dockerfile a setup gate waits for (RFC 0019)", () => {
  const COMMIT = "c".repeat(40);
  const OTHER = `dockerfile=sha256:${"0".repeat(64)}`;

  function gate(over: { known?: string[]; already?: boolean; refusal?: string | null } = {}) {
    const approved: Array<[string, string]> = [];
    const read: Array<[string, string]> = [];
    let forgot = 0;
    const approve = (repo: string, key: string) =>
      approveSetupDockerfile({
        knownRepos: async () => over.known ?? ["/r"],
        policyOf: async () => ({ bounds: { image: over.refusal ? [over.refusal] : [] } }),
        // The default branch has no devcontainer yet: the key is the proposal's own.
        sourceOf: async () => none,
        sourceAt: async (repo, commit) => (read.push([repo, commit]), withDockerfile),
        approvals: { approve: async (r, b) => void approved.push([r, b]), isApproved: async () => over.already ?? false },
        approved: () => void forgot++,
      }, repo, COMMIT, key);
    return { approve, approved, read, forgot: () => forgot };
  }

  it("approves the key of the devcontainer at the proposal's commit, and no other", async () => {
    const t = gate();
    expect(await t.approve("/r", KEY)).toEqual({ ok: true });
    expect(t.read).toEqual([["/r", COMMIT]]);
    expect(t.approved).toEqual([["/r", KEY]]);
    expect(t.forgot()).toBe(1);
    expect(await t.approve("/r", OTHER)).toMatchObject({ ok: false, reason: expect.stringContaining("not the Dockerfile") });
    expect(t.approved).toHaveLength(1);
  });

  it("is done already when a person approved the key elsewhere meanwhile", async () => {
    const t = gate({ already: true });
    expect(await t.approve("/r", KEY)).toEqual({ ok: true });
    expect(t.approved).toEqual([]);
    expect(t.read).toEqual([]);
  });

  it("keeps the rules of any image approval: a repository the machine knows, within the machine's policy", async () => {
    expect(await gate({ known: [] }).approve("/r", KEY)).toMatchObject({ ok: false, reason: expect.stringContaining("does not know") });
    expect(await gate({ refusal: "images.repo_base: deny" }).approve("/r", KEY)).toMatchObject({ ok: false, reason: "images.repo_base: deny" });
    expect(await gate().approve("/r", "python:3.12")).toMatchObject({ ok: false, reason: expect.stringContaining("not a Dockerfile key") });
  });
});
