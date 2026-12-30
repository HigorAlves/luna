// What the security scan needs of the outside (RFC 0021): a container that scans, and the databases it reads. The adapters are in `adapters/scan`.
import type { ScanReport, ScanTool } from "@hardness/contracts";

/** Where the commits are: the machine's own repository of a card's workspace, or a repository of the person's. Neither's working tree is read. */
export type ScanSource = { workspace: string } | { repo: string };

export interface ScanRequest {
  source: ScanSource;
  head: string;
  /** Null: the whole tree of `head`. */
  base: string | null;
  tools: readonly ScanTool[];
  signal?: AbortSignal;
}

export interface ScanJob extends ScanRequest {
  /** The folder of the databases; null when there is none yet. */
  db: string | null;
}

export interface ScannerPort {
  /** What a report depends on beside the commits: another image, or another key for the findings, is another answer. Throws in words when the image is not there. */
  version(): Promise<string>;
  /** Throws in words when the scan did not end with a report. */
  scan(job: ScanJob): Promise<ScanReport>;
}

export interface ScanDbPort {
  /** The databases to scan with, downloaded first when there is none; null when they cannot be had. An old set is used while a new one downloads. */
  current(signal?: AbortSignal): Promise<{ dir: string; stamp: string } | null>;
}
