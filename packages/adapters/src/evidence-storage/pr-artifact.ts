// The `pr_artifact` target: pictures and videos become attachments of the PR, and the pack gets a page of its own on the PR's Artifacts tab. What GitHub
// takes as no attachment goes to the draft pre-release, and so does everything where GitHub has no artifacts (an Enterprise Server, a token with no right to them).
import { createHash } from "node:crypto";

import { type EvidenceStorage, MAX_MEDIA_BYTES } from "@hardness/application/evidence";
import { type AnswerKeep, type GitHub, GitHubError } from "@hardness/application/shared";
import { isAttachment } from "@hardness/domain/evidence";
import { readRegularBytes } from "@adapters/fs/bounded.ts";
import { releaseAssetStorage } from "./release-asset.ts";

const ARTIFACT_NAME = "Evidence";
const IMAGE_MAX_BYTES = 10 * 1024 * 1024;
/** 10 MB on a free plan: GitHub refuses the larger ones there. */
const VIDEO_MAX_BYTES = 100 * 1024 * 1024;
const MAX_BYTES: Record<string, number> = {
  "image/png": IMAGE_MAX_BYTES,
  "image/jpeg": IMAGE_MAX_BYTES,
  "image/gif": IMAGE_MAX_BYTES,
  "image/webp": IMAGE_MAX_BYTES,
  "video/mp4": VIDEO_MAX_BYTES,
  "video/quicktime": VIDEO_MAX_BYTES,
  "video/webm": VIDEO_MAX_BYTES,
};

const REFUSALS: ReadonlySet<number> = new Set([400, 403, 404, 409, 413, 415, 422]);
/** GitHub's answer to this request, which it would give again. A rate limit can be a 403, and passes. */
const refused = (error: unknown): boolean => error instanceof GitHubError && error.status !== undefined && REFUSALS.has(error.status) && !/rate limit/i.test(error.message);

/** `uploaded`: the address of each file that was uploaded, by its PR and its bytes. GitHub neither lists nor removes an attachment, so a second publish would leave a copy. */
export function prArtifactStorage(github: GitHub, number: number, uploaded: AnswerKeep): EvidenceStorage {
  const release = releaseAssetStorage(github);
  const attached = new Set<string>();
  let offered = true;
  return {
    async put(input) {
      const { slug, name, path, contentType } = input;
      const max = offered ? (MAX_BYTES[contentType] ?? 0) : 0;
      if (max === 0) return release.put(input);
      const data = input.data ?? (await readRegularBytes(path, MAX_MEDIA_BYTES));
      if (data.length > max) return release.put({ ...input, data });
      const key = `${slug}#${number} ${createHash("sha256").update(data).digest("hex")}`;
      const known = await uploaded.get(key);
      if (typeof known === "string" && isAttachment(known)) {
        attached.add(known);
        return { url: known, reused: true };
      }
      try {
        const { url } = await github.uploadPrMedia(slug, number, name, data, contentType);
        await uploaded.set(key, url);
        attached.add(url);
        return { url };
      } catch (error) {
        if (!refused(error)) throw error;
        return release.put({ ...input, data });
      }
    },
    async has(slug, url) {
      if (attached.has(url)) return true;
      if (url === "" && offered) {
        try {
          await github.prArtifacts(slug, number);
          return false;
        } catch (error) {
          if (!refused(error)) throw error;
          offered = false;
        }
      }
      return release.has(slug, url);
    },
    async page({ slug, body, commitSha }) {
      if (!offered) return null;
      try {
        return { url: (await github.putPrArtifact(slug, number, { name: ARTIFACT_NAME, body, commitSha })).url };
      } catch (error) {
        if (!refused(error)) throw error;
        return null;
      }
    },
  };
}
