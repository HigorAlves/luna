// What a person accepted of the security scan in a project (RFC 0021): a false alarm, or a problem that is real and allowed. It is kept by the match keys
// of the finding, so the next scans of the project, on any ticket, do not report it. Only a person makes one or takes one away.
import { randomUUID } from "node:crypto";
import type { AcceptScanFindingInput, Finding, ScanException } from "@hardness/contracts";
import { safe } from "@hardness/domain/shared";

export type KeptScanException = ScanException & { keys: string[] };

export interface ScanExceptionStore {
  add(project: string, exception: KeptScanException): Promise<void>;
  /** Newest first. */
  list(project: string): Promise<KeptScanException[]>;
  remove(project: string, id: string): Promise<boolean>;
}

export class ScanExceptions {
  constructor(
    private readonly store: ScanExceptionStore,
    /** The project of a checkout, as its settings are kept (`ProjectSettings.keyOf`). */
    private readonly projectOf: (repoPath: string) => Promise<string>,
    private readonly now: () => Date = () => new Date(),
  ) {}

  /** The match keys that a scan of this checkout leaves out. */
  async keysAt(repoPath: string): Promise<ReadonlySet<string>> {
    return new Set((await this.store.list(await this.projectOf(repoPath))).flatMap((e) => e.keys));
  }

  /** Keeps one. A finding whose every key is accepted already adds nothing. */
  async accept(repoPath: string, finding: Pick<Finding, "path" | "title"> & { scan: NonNullable<Finding["scan"]> }, input: AcceptScanFindingInput, taskId: string): Promise<void> {
    const project = await this.projectOf(repoPath);
    const { keys, tool, rule } = finding.scan;
    const had = new Set((await this.store.list(project)).flatMap((e) => e.keys));
    if (keys.every((key) => had.has(key))) return;
    await this.store.add(project, { id: randomUUID(), kind: input.kind, reason: safe(input.reason).slice(0, 500), tool, rule, path: finding.path, title: finding.title, taskId, at: this.now().toISOString(), keys: [...keys] });
  }

  async list(project: string): Promise<ScanException[]> {
    return (await this.store.list(project)).map(({ keys: _keys, ...view }) => view);
  }

  remove(project: string, id: string): Promise<boolean> {
    return this.store.remove(project, id);
  }
}
