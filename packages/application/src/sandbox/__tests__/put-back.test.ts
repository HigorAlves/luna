import { describe, expect, it } from "vitest";

import { withPutBack } from "../put-back.ts";

function tree(before: string[], during: string[]) {
  let lines = before;
  const calls = { restored: [] as string[][], removed: [] as string[][] };
  return {
    calls,
    set: () => void (lines = during),
    tree: {
      dirtyFiles: async () => lines,
      head: async () => "abc123",
      restoreFiles: async (_w: string, ref: string, files: string[]) => void calls.restored.push([ref, ...files]),
      removeFiles: async (_w: string, files: string[]) => void calls.removed.push(files),
    },
  };
}

describe("withPutBack", () => {
  it("removes the files the run made and restores the tracked files it changed", async () => {
    const t = tree(["?? tests/test_x.py"], ["?? tests/test_x.py", "?? coverage.xml", " M src/a.py"]);
    const out = await withPutBack(t.tree, "/w", async () => (t.set(), "done"));
    expect(out).toBe("done");
    expect(t.calls).toEqual({ restored: [["abc123", "src/a.py"]], removed: [["coverage.xml"]] });
  });

  it("puts back when the run throws, and keeps the error", async () => {
    const t = tree([], ["?? coverage.xml"]);
    await expect(withPutBack(t.tree, "/w", async () => (t.set(), Promise.reject(new Error("boom"))))).rejects.toThrow("boom");
    expect(t.calls.removed).toEqual([["coverage.xml"]]);
  });

  it("keeps a quoted path", async () => {
    const t = tree([], ['?? "a b.xml"']);
    await withPutBack(t.tree, "/w", async () => t.set());
    expect(t.calls.removed).toEqual([]);
  });

  it("only runs when there is no tree", async () => {
    expect(await withPutBack(undefined, "/w", async () => 7)).toBe(7);
  });
});
