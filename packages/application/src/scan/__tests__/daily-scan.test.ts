import type { ScanFinding } from "@hardness/contracts";
import { describe, expect, it, vi } from "vitest";

import { DailyScan, type DailyScanDeps } from "../daily-scan.ts";
import { HEAD, found, scanDeps } from "./fixtures.ts";

function daily(findings: readonly ScanFinding[], over: Partial<DailyScanDeps> = {}, policy: Parameters<typeof scanDeps>[1] = {}) {
  const deps = scanDeps(findings, policy);
  const kept = new Map<string, unknown>();
  const clock = { now: "2026-12-29T08:00:00Z" };
  const job = new DailyScan({
    scan: deps.scan,
    policy: deps.policy,
    head: async () => HEAD,
    accepted: async () => new Set(),
    keep: { get: async (key) => kept.get(key), set: async (key, value) => void kept.set(key, value) },
    now: () => new Date(clock.now),
    ...over,
  });
  return { job, asked: deps.asked, clock, kept };
}

describe("the daily scan of a project", () => {
  it("scans the whole tree of the default branch once a day", async () => {
    const { job, asked, clock } = daily([found()]);
    expect(await job.at("/repo")).toEqual({ findings: [found()], read: ["gitleaks", "osv", "trivy", "semgrep"] });
    await job.at("/repo");
    expect(asked).toEqual([{ source: { repo: "/repo" }, head: HEAD, base: null, tools: ["gitleaks", "osv", "trivy", "semgrep"] }]);
    clock.now = "2026-12-30T08:00:00Z";
    await job.at("/repo");
    expect(asked).toHaveLength(2);
  });

  it("is off for a project that says so, with either key, and on a machine with no scan", async () => {
    for (const policy of [{ scan: "off" as const }, { daily_scan: "off" as const }, { tools: [] }]) {
      const { job, asked } = daily([found()], {}, policy);
      expect(await job.at("/repo")).toBeNull();
      expect(asked).toEqual([]);
    }
    expect(await daily([], { scan: { enabled: false, run: vi.fn() } }).job.at("/repo")).toBeNull();
  });

  it("runs for a project that wants only notes on its tickets", async () => {
    expect((await daily([found()], {}, { scan: "notes" }).job.at("/repo"))?.findings).toHaveLength(1);
  });

  it("keeps only what can make a ticket, and leaves out what a person accepted, also after the scan of the day", async () => {
    const accepted = new Set<string>();
    const { job } = daily([found(), found({ severity: "medium", key: "3".repeat(32) })], { accepted: async () => accepted });
    expect((await job.at("/repo"))?.findings).toEqual([found()]);
    accepted.add(found().key);
    expect((await job.at("/repo"))?.findings).toEqual([]);
  });

  it("names only the tools that read the tree, and asks again when one failed", async () => {
    const run = vi.fn(async (r: { head: string }) => ({ schema: 1 as const, head: r.head, base: null, tools: { gitleaks: { state: "nothing" as const }, osv: { state: "failed" as const, note: "no database" } }, findings: [] }));
    const { job } = daily([], { scan: { enabled: true, run } }, { tools: ["gitleaks", "osv"] });
    expect((await job.at("/repo"))?.read).toEqual(["gitleaks"]);
    await job.at("/repo");
    expect(run).toHaveBeenCalledTimes(2);
  });
});
