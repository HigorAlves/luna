import { describe, expect, it } from "vitest";

import { checkRunsOf, checkVerdict, runIdOf } from "../pr-checks.ts";

describe("checkVerdict", () => {
  it("fails RUN_FAILED words and ERROR, in any case", () => {
    for (const word of ["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "STALE", "ERROR"]) {
      expect(checkVerdict(word)).toBe("failed");
      expect(checkVerdict(word.toLowerCase())).toBe("failed");
    }
  });

  it("passes SUCCESS, SKIPPED and NEUTRAL, in any case", () => {
    for (const word of ["SUCCESS", "SKIPPED", "NEUTRAL"]) {
      expect(checkVerdict(word)).toBe("passed");
      expect(checkVerdict(word.toLowerCase())).toBe("passed");
    }
  });

  it("leaves the rest pending", () => {
    for (const word of ["QUEUED", "IN_PROGRESS", "PENDING", "EXPECTED", "WAITING", ""]) {
      expect(checkVerdict(word)).toBe("pending");
      expect(checkVerdict(word.toLowerCase())).toBe("pending");
    }
  });
});

describe("runIdOf", () => {
  it("reads the run of an Actions link of the repository", () => {
    expect(runIdOf("o/a", "https://github.com/o/a/actions/runs/123/job/456")).toBe("123");
    expect(runIdOf("O/A", "https://github.com/o/a/actions/runs/77")).toBe("77");
  });

  it("is null for another repository, another link or no link", () => {
    expect(runIdOf("o/a", "https://github.com/o/b/actions/runs/123")).toBeNull();
    expect(runIdOf("o/a", "https://ci.example.com/build/1")).toBeNull();
    expect(runIdOf("o/a", "https://github.com/o/a/actions/runs/abc")).toBeNull();
    expect(runIdOf("o/a", null)).toBeNull();
  });
});

describe("checkRunsOf", () => {
  const link = (id: number) => `https://github.com/o/a/actions/runs/${id}/job/1`;
  it("puts failed first, then pending, then passed, each with its run", () => {
    const runs = checkRunsOf("o/a", [
      { name: "build", state: "SUCCESS", url: link(1) },
      { name: "e2e", state: "IN_PROGRESS", url: link(2) },
      { name: "lint", state: "FAILURE", url: link(3) },
      { name: "deploy", state: "ERROR", url: null },
      { name: "test", state: "SUCCESS", url: null },
    ]);
    expect(runs.map((r) => [r.name, r.verdict])).toEqual([
      ["lint", "failed"],
      ["deploy", "failed"],
      ["e2e", "pending"],
      ["build", "passed"],
      ["test", "passed"],
    ]);
    expect(runs[0]).toEqual({ name: "lint", state: "FAILURE", verdict: "failed", url: link(3), runId: "3", startedAt: null, completedAt: null });
    expect(runs[1]?.runId).toBeNull();
  });
});
