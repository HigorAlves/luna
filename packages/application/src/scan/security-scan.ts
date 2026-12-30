// The security scan of a change (RFC 0021). Build, Verify and code review ask the same question of the same commit, so the answer is kept.
// It never throws for a scan that did not run: the report then says so for each tool, and a stage shows it.
import { ScanReport, ScanTool } from "@hardness/contracts";

import type { AnswerKeep } from "@application/shared/ports/answer-keep.ts";
import type { ScanDbPort, ScanJob, ScannerPort, ScanRequest } from "./ports.ts";

export interface SecurityScanDeps {
  /** `MACHINE_SECURITY_SCAN`: the owner's switch for the whole machine. */
  enabled: boolean;
  scanner: ScannerPort;
  db: ScanDbPort;
  keep: AnswerKeep;
}

const reasonOf = (error: unknown): string => (error instanceof Error ? error.message : String(error)).slice(0, 400);

const notScanned = (request: ScanRequest, note: string): ScanReport => ({
  schema: 1,
  head: request.head,
  base: request.base,
  tools: Object.fromEntries(request.tools.map((tool) => [tool, { state: "failed" as const, note }])),
  findings: [],
});

export class SecurityScan {
  private readonly running = new Map<string, Promise<ScanReport>>();

  constructor(private readonly deps: SecurityScanDeps) {}

  get enabled(): boolean {
    return this.deps.enabled;
  }

  /** Gets the databases before the first scan needs them. */
  async warm(): Promise<void> {
    if (this.deps.enabled) await this.deps.db.current().catch(() => null);
  }

  /** Throws only when `signal` stopped it. */
  async run(request: ScanRequest): Promise<ScanReport> {
    // One order, so the same tools are the same question.
    const asked = { ...request, tools: ScanTool.options.filter((tool) => request.tools.includes(tool)) };
    if (!this.deps.enabled) return notScanned(asked, "the scan is off on this machine (MACHINE_SECURITY_SCAN)");
    try {
      return await this.answer(asked);
    } catch (error) {
      request.signal?.throwIfAborted();
      return notScanned(asked, reasonOf(error));
    }
  }

  private async answer(request: ScanRequest): Promise<ScanReport> {
    const version = await this.deps.scanner.version();
    const db = await this.deps.db.current(request.signal).catch(() => null);
    request.signal?.throwIfAborted();
    const key = JSON.stringify([version, db?.stamp ?? null, request.head, request.base, request.tools]);
    const kept = ScanReport.safeParse(await this.deps.keep.get(key));
    if (kept.success) return kept.data;
    for (;;) {
      const other = this.running.get(key);
      if (!other) break;
      const got = await other.catch(() => null);
      if (got) return got;
      // The scan of another caller stopped with that caller: this one makes its own.
      request.signal?.throwIfAborted();
    }
    const scan = this.scan({ ...request, db: db?.dir ?? null }, key).finally(() => this.running.delete(key));
    this.running.set(key, scan);
    return scan;
  }

  private async scan(job: ScanJob, key: string): Promise<ScanReport> {
    const report = await this.deps.scanner.scan(job);
    const whole = job.db !== null && job.tools.every((tool) => report.tools[tool] && report.tools[tool].state !== "failed");
    if (whole) await this.deps.keep.set(key, report);
    return report;
  }
}
