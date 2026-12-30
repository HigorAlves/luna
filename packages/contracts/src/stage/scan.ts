// What the scan image writes (apps/machine/runner-scan/scan.ts, RFC 0021): each tool's state, and what the change adds or the whole tree holds.
import { z } from "zod";

export const ScanTool = z.enum(["gitleaks", "osv", "trivy", "semgrep"]);
export type ScanTool = z.infer<typeof ScanTool>;
export const ScanSeverity = z.enum(["critical", "high", "medium", "low"]);
export type ScanSeverity = z.infer<typeof ScanSeverity>;

export const ScanFinding = z.object({
  tool: ScanTool,
  rule: z.string().max(300),
  path: z.string().max(4096),
  line: z.number().int().min(1),
  severity: ScanSeverity,
  title: z.string().max(500),
  detail: z.string().max(2000),
  /** What names the finding in the next scan, and what an exception is kept under. */
  key: z.string().regex(/^[0-9a-f]{32}$/),
  cwe: z.array(z.string().max(40)).max(50),
  url: z.string().max(2000).nullable(),
  package: z.object({ name: z.string(), version: z.string(), ecosystem: z.string(), ids: z.array(z.string()), fixed: z.array(z.string()) }).optional(),
  secret: z.object({ commit: z.string().nullable(), atHead: z.boolean() }).optional(),
});
export type ScanFinding = z.infer<typeof ScanFinding>;

/** `nothing`: the change has no file that the tool reads. `failed` is never read as clean. */
export const ScanToolState = z.object({ state: z.enum(["ran", "nothing", "failed"]), note: z.string().max(1000).optional() });
export type ScanToolState = z.infer<typeof ScanToolState>;

export const ScanReport = z.object({
  schema: z.literal(1),
  head: z.string(),
  /** Null: the whole tree of `head`, not a change. */
  base: z.string().nullable(),
  tools: z.partialRecord(ScanTool, ScanToolState),
  findings: z.array(ScanFinding).max(20_000),
});
export type ScanReport = z.infer<typeof ScanReport>;

/** What a person accepted of the scan in a project: a false alarm, or a problem that is real and allowed. The next scans do not report it. */
export const ScanException = z.object({
  id: z.string(),
  kind: z.enum(["false_alarm", "accepted"]),
  reason: z.string(),
  tool: ScanTool,
  rule: z.string(),
  path: z.string(),
  title: z.string(),
  /** The ticket where a person accepted it. */
  taskId: z.string().nullable(),
  at: z.string(),
});
export type ScanException = z.infer<typeof ScanException>;
