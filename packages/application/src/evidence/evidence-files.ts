// The files of an Evidence Pack for a place other than its PR (a Jira ticket): exactly the media the PR got. Each has a link already, so it passed the
// publisher's checks (or a person's approval); a text file is redacted and checked again, because the copy on disk is the raw one.
import type { EvidencePack } from "@hardness/contracts";

import { slug } from "@hardness/domain/jira";
import type { FsPort } from "@application/shared/ports/fs.ts";
import { clearedMedia, contentType, extensionOf, isWeb } from "./evidence-publish.ts";

export interface EvidenceFile {
  label: string;
  /** Its link on GitHub. */
  url: string;
  /** Null when the machine's copy is gone, or may not leave it. */
  file: { name: string; contentType: string; read(): Promise<Buffer> } | null;
}

/** A file is held in memory while it is sent: a larger one keeps its link. */
const FILE_MAX_BYTES = 100 * 1024 * 1024;
const SHOWN: ReadonlySet<string> = new Set(["screenshot", "video", "report"]);

export const publishedFiles =
  ({ fs }: { fs: Pick<FsPort, "readRegularBytes"> }) =>
  async (pack: EvidencePack, localDir: string): Promise<EvidenceFile[]> => {
    const shown = pack.media.filter((m) => SHOWN.has(m.kind) && isWeb(m.url));
    const { files } = await clearedMedia(fs, shown.map((m) => ({ ...m, url: m.localPath ?? m.url })), localDir, true);
    return shown.map((m, i) => {
      const found = files.get(i);
      if (!found) return { label: m.label, url: m.url, file: null };
      const ext = extensionOf(found.real);
      const name = `evidence-${i + 1}-${slug(m.label.endsWith(ext) ? m.label.slice(0, m.label.length - ext.length) : m.label)}${ext}`;
      return { label: m.label, url: m.url, file: { name, contentType: contentType(found.real), read: async () => found.data ?? fs.readRegularBytes(found.real, FILE_MAX_BYTES) } };
    });
  };
