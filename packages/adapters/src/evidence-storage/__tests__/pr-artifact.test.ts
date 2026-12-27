import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { GitHubError, type GitHub, noTokenGitHub, RepositoryMovedError } from "@hardness/application/shared";
import { fakeGitHub } from "@hardness/testing/github";
import { answerKeep } from "@adapters/fs/answer-keep.ts";
import { prArtifactStorage } from "../pr-artifact.ts";

const MB = 1024 * 1024;
const asset = (id: string) => `https://github.com/user-attachments/assets/${id}`;
const released = (name: string) => `https://github.com/o/a/releases/download/luna-evidence/${name}`;

describe("the PR artifact storage", () => {
  const dir = mkdtempSync(join(tmpdir(), "art-"));
  const file = (name: string, content: string | Buffer = name) => {
    const path = join(dir, name);
    writeFileSync(path, content);
    return path;
  };
  const refuse = (status?: number, message = "refused") => async () => {
    throw new GitHubError(message, status);
  };
  const setup = (answers: Partial<GitHub> = {}, stateDir = mkdtempSync(join(tmpdir(), "art-state-"))) => {
    let uploads = 0;
    const assets: { id: number; name: string; url: string }[] = [];
    const github = fakeGitHub({
      prArtifacts: async () => [],
      uploadPrMedia: async () => ({ url: asset(`u-${++uploads}`) }),
      putPrArtifact: async () => ({ number: 3, url: "https://github.com/o/a/pull/7/artifacts/3" }),
      ensureRelease: async () => ({ id: 5, url: "u" }),
      releaseAssets: async () => assets,
      uploadReleaseAsset: async (_s, _r, name) => {
        assets.push({ id: assets.length + 1, name, url: released(name) });
        return { url: released(name) };
      },
      ...answers,
    });
    return { github, stateDir, storage: prArtifactStorage(github, 7, answerKeep(stateDir, "pr_media")) };
  };

  it("uploads a picture and a video as attachments of the PR, and says that they are there", async () => {
    const { github, storage } = setup();
    expect(await storage.has("o/a", "")).toBe(false);
    const picture = await storage.put({ slug: "o/a", name: "n.png", path: file("a.png", "png"), contentType: "image/png" });
    const video = await storage.put({ slug: "o/a", name: "n.mp4", path: file("a.mp4", "mp4"), contentType: "video/mp4" });
    expect([picture, video]).toEqual([{ url: asset("u-1") }, { url: asset("u-2") }]);
    expect(github.uploadPrMedia).toHaveBeenCalledWith("o/a", 7, "n.png", Buffer.from("png"), "image/png");
    expect(github.uploadPrMedia).toHaveBeenCalledWith("o/a", 7, "n.mp4", Buffer.from("mp4"), "video/mp4");
    expect(await storage.has("o/a", picture!.url)).toBe(true);
    expect(github.ensureRelease).not.toHaveBeenCalled();
  });

  it("puts what GitHub takes as no attachment on the release: another type, a picture over 10 MB, a video over 100 MB", async () => {
    const { github, storage } = setup();
    const put = (name: string, contentType: string, data: Buffer) => storage.put({ slug: "o/a", name, path: join(dir, "none"), contentType, data });
    expect(await put("t.txt", "text/plain", Buffer.from("text"))).toEqual({ url: released("t.txt") });
    expect(await put("big.png", "image/png", Buffer.alloc(10 * MB + 1))).toEqual({ url: released("big.png") });
    expect(await put("big.mp4", "video/mp4", Buffer.alloc(100 * MB + 1))).toEqual({ url: released("big.mp4") });
    expect(github.uploadPrMedia).not.toHaveBeenCalled();
    expect(await put("full.png", "image/png", Buffer.alloc(10 * MB))).toEqual({ url: asset("u-1") });
    expect(await storage.has("o/a", released("t.txt"))).toBe(true);
    expect(await storage.has("o/a", released("gone.txt"))).toBe(false);
  });

  it("puts a file that GitHub refuses on the release, and reads it only once", async () => {
    const { github, storage } = setup({ uploadPrMedia: refuse(422) });
    expect(await storage.put({ slug: "o/a", name: "n.mp4", path: file("b.mp4", "long"), contentType: "video/mp4" })).toEqual({ url: released("n.mp4") });
    expect(github.uploadReleaseAsset).toHaveBeenCalledWith("o/a", 5, "n.mp4", Buffer.from("long"), "video/mp4");
  });

  it("uses the release for everything, and writes no page, where GitHub has no artifacts", async () => {
    const { github, storage } = setup({ prArtifacts: refuse(404) });
    expect(await storage.has("o/a", "")).toBe(false);
    expect(await storage.put({ slug: "o/a", name: "n.png", path: file("c.png"), contentType: "image/png" })).toEqual({ url: released("n.png") });
    expect(await storage.page!({ slug: "o/a", body: "b", commitSha: "abc" })).toBeNull();
    expect(github.uploadPrMedia).not.toHaveBeenCalled();
    expect(github.putPrArtifact).not.toHaveBeenCalled();
  });

  it("does not upload a file twice: an upload cannot be removed, so a second publish of the same bytes takes the address of the first", async () => {
    const first = setup();
    const path = file("d.png", "same");
    const one = await first.storage.put({ slug: "o/a", name: "n1.png", path, contentType: "image/png" });
    const later = setup({}, first.stateDir);
    expect(await later.storage.put({ slug: "o/a", name: "n2.png", path, contentType: "image/png" })).toEqual({ url: one!.url, reused: true });
    expect(later.github.uploadPrMedia).not.toHaveBeenCalled();
    expect(await later.storage.has("o/a", one!.url)).toBe(true);
    // An attachment belongs to one PR of one repository.
    const other = prArtifactStorage(later.github, 8, answerKeep(first.stateDir, "pr_media"));
    expect((await other.put({ slug: "o/a", name: "n.png", path, contentType: "image/png" }))!.reused).toBeUndefined();
    expect((await later.storage.put({ slug: "o/b", name: "n.png", path, contentType: "image/png" }))!.reused).toBeUndefined();
  });

  it("uploads again when the kept address is no attachment of GitHub", async () => {
    const { github } = setup();
    const storage = prArtifactStorage(github, 7, { get: async () => "https://example.com/a.png", set: async () => {} });
    expect(await storage.put({ slug: "o/a", name: "n.png", path: file("e.png"), contentType: "image/png" })).toEqual({ url: asset("u-1") });
  });

  it("writes the page as the artifact Evidence of the commit; GitHub's refusal of it is no failure", async () => {
    const { github, storage } = setup();
    expect(await storage.page!({ slug: "o/a", body: "the page", commitSha: "abc123" })).toEqual({ url: "https://github.com/o/a/pull/7/artifacts/3" });
    expect(github.putPrArtifact).toHaveBeenCalledWith("o/a", 7, { name: "Evidence", body: "the page", commitSha: "abc123" });
    expect(await setup({ putPrArtifact: refuse(422) }).storage.page!({ slug: "o/a", body: "b", commitSha: "abc" })).toBeNull();
  });

  it("fails, and falls back to nothing, when a later try can work: no token, a moved repository, a rate limit, a fault of GitHub", async () => {
    await expect(prArtifactStorage(noTokenGitHub(), 7, answerKeep(dir, "k")).has("o/a", "")).rejects.toThrow(/no GitHub token/);
    const moved = async () => {
      throw new RepositoryMovedError("x");
    };
    await expect(setup({ prArtifacts: moved }).storage.has("o/a", "")).rejects.toThrow(/moved/);
    for (const fault of [refuse(429), refuse(403, "You have exceeded a secondary rate limit"), refuse(503), refuse()]) {
      const { github, storage } = setup({ uploadPrMedia: fault, putPrArtifact: fault });
      await expect(storage.put({ slug: "o/a", name: "n.png", path: file("f.png"), contentType: "image/png" })).rejects.toThrow(GitHubError);
      await expect(storage.page!({ slug: "o/a", body: "b", commitSha: "abc" })).rejects.toThrow(GitHubError);
      expect(github.uploadReleaseAsset).not.toHaveBeenCalled();
    }
  });
});
