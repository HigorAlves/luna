import { describe, expect, it } from "vitest";

import type { StageContext, StageResult } from "@application/shared/ports.ts";
import type { ScanFinding } from "@hardness/contracts";
import { contextOf, found, scanDeps, secretAt } from "@application/scan/__tests__/fixtures.ts";
import { withScanRound } from "../scan-round.ts";

function setup(findings: readonly ScanFinding[] | (() => readonly ScanFinding[]), results: StageResult[] = [{ outcome: "pass", usage: { turns: 2, costUsd: 1 } }]) {
  const runs: StageContext[] = [];
  const deps = scanDeps(findings);
  let at = 0;
  const implement = withScanRound(async (context) => (runs.push(context), results[Math.min(runs.length - 1, results.length - 1)]!), deps, () => (at += 60_000));
  return { implement, runs, deps };
}

describe("withScanRound", () => {
  it("sends a serious finding back to the implementer once, with the time that is left", async () => {
    const { implement, runs } = setup([found(), found({ severity: "low", key: "3".repeat(32) })]);
    const notes: string[] = [];
    const out = await implement(contextOf({ budgetMinutes: 30, note: async (text) => void notes.push(text) }), {});
    expect(runs).toHaveLength(2);
    expect(runs[1]).toMatchObject({ budgetMinutes: 29, priorFindings: [{ path: "src/a.js", severity: "security" }] });
    expect(runs[1]!.priorFindings).toHaveLength(1);
    expect(out).toMatchObject({ outcome: "pass", usage: { turns: 4, costUsd: 2 } });
    expect(notes).toEqual(["the security scan found 1 serious problem in the change: sent back to the implementer"]);
    // The next fix run of the same Build does not get another round.
    await implement(contextOf(), {});
    expect(runs).toHaveLength(3);
  });

  it("does not hand over what only a person can settle, and does not scan a run that failed", async () => {
    const person = setup([secretAt(false)]);
    await person.implement(contextOf(), {});
    expect(person.runs).toHaveLength(1);
    const failed = setup([found()], [{ outcome: "fail" }]);
    await failed.implement(contextOf(), {});
    expect(failed.deps.asked).toEqual([]);
  });

  it("starts no round with no time left", async () => {
    const { implement, runs } = setup([found()]);
    await implement(contextOf({ budgetMinutes: 1.5 }), {});
    expect(runs).toHaveLength(1);
  });
});
