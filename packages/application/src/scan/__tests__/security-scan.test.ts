import { describe, expect, it } from "vitest";

import type { ScanReport } from "@hardness/contracts";

import type { ScanJob } from "../ports.ts";
import { SecurityScan, type SecurityScanDeps } from "../security-scan.ts";

const HEAD = "a".repeat(40);
const BASE = "b".repeat(40);
const clean = (job: ScanJob): ScanReport => ({ schema: 1, head: job.head, base: job.base, tools: Object.fromEntries(job.tools.map((t) => [t, { state: "ran" as const }])), findings: [] });
const ask = { source: { workspace: "/w/card" }, head: HEAD, base: BASE, tools: ["gitleaks", "osv"] as const };

function setup(over: Partial<SecurityScanDeps> = {}) {
  const jobs: ScanJob[] = [];
  const kept = new Map<string, unknown>();
  let stamp = "db-1";
  const scan = new SecurityScan({
    enabled: true,
    scanner: { version: async () => "image-1", scan: async (job) => (jobs.push(job), clean(job)) },
    db: { current: async () => ({ dir: `/db/${stamp}`, stamp }) },
    keep: { get: async (key) => kept.get(key), set: async (key, value) => void kept.set(key, value) },
    ...over,
  });
  return { scan, jobs, kept, newDb: () => (stamp = "db-2") };
}

describe("SecurityScan", () => {
  it("scans a commit once: the next stage gets the kept report", async () => {
    const { scan, jobs } = setup();
    const first = await scan.run(ask);
    expect(await scan.run({ ...ask, tools: ["osv", "gitleaks"] })).toEqual(first);
    expect(jobs).toEqual([{ ...ask, tools: ["gitleaks", "osv"], db: "/db/db-1" }]);
  });

  it("scans again for another base, other tools or new databases", async () => {
    const { scan, jobs, newDb } = setup();
    await scan.run(ask);
    await scan.run({ ...ask, base: null });
    await scan.run({ ...ask, tools: ["gitleaks"] });
    newDb();
    await scan.run(ask);
    expect(jobs).toHaveLength(4);
  });

  it("runs one scan for two callers at the same time", async () => {
    const { scan, jobs } = setup();
    await Promise.all([scan.run(ask), scan.run(ask)]);
    expect(jobs).toHaveLength(1);
  });

  it("says why it did not scan, for each tool, and tries again the next time", async () => {
    let up = false;
    const { scan } = setup({ scanner: { version: async () => "image-1", scan: async (job) => (up ? clean(job) : Promise.reject(new Error("the image is not built"))) } });
    expect((await scan.run(ask)).tools).toEqual({ gitleaks: { state: "failed", note: "the image is not built" }, osv: { state: "failed", note: "the image is not built" } });
    up = true;
    expect((await scan.run(ask)).tools.osv).toEqual({ state: "ran" });
  });

  it("does not keep a report with a tool that failed", async () => {
    const { scan, kept } = setup({ scanner: { version: async () => "image-1", scan: async (job) => ({ ...clean(job), tools: { gitleaks: { state: "ran" }, osv: { state: "failed" } } }) } });
    await scan.run(ask);
    expect(kept.size).toBe(0);
  });

  it("scans without databases, so that the tools that need none still run", async () => {
    const { scan, jobs, kept } = setup({ db: { current: async () => Promise.reject(new Error("offline")) } });
    await scan.run(ask);
    expect(jobs[0]!.db).toBeNull();
    // A clean report that had no databases is not an answer for later.
    expect(kept.size).toBe(0);
  });

  it("stops with its caller, and a second caller of the same scan is not stopped by the first", async () => {
    const stop = new AbortController();
    let calls = 0;
    const { scan } = setup({
      scanner: {
        version: async () => "image-1",
        scan: (job) => (++calls === 1 ? new Promise((_, reject) => job.signal!.addEventListener("abort", () => reject(new Error("aborted")))) : Promise.resolve(clean(job))),
      },
    });
    const first = scan.run({ ...ask, signal: stop.signal });
    const second = scan.run(ask);
    await new Promise((r) => setTimeout(r, 5));
    stop.abort();
    await expect(first).rejects.toThrow();
    expect((await second).tools.osv).toEqual({ state: "ran" });
  });

  it("does nothing when the machine's switch is off", async () => {
    const { scan, jobs } = setup({ enabled: false });
    expect(scan.enabled).toBe(false);
    expect((await scan.run(ask)).tools.osv).toMatchObject({ state: "failed", note: expect.stringContaining("MACHINE_SECURITY_SCAN") });
    expect(jobs).toHaveLength(0);
  });
});
