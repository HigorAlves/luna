import type { Finding } from "@hardness/contracts";
import { describe, expect, it } from "vitest";

import { type KeptScanException, type ScanExceptionStore, ScanExceptions } from "../exceptions.ts";

const memory = (): ScanExceptionStore & { rows: Array<{ project: string } & KeptScanException> } => {
  const rows: Array<{ project: string } & KeptScanException> = [];
  return {
    rows,
    add: async (project, e) => void rows.unshift({ project, ...e }),
    list: async (project) => rows.filter((r) => r.project === project).map(({ project: _p, ...e }) => e),
    remove: async (project, id) => {
      const at = rows.findIndex((r) => r.project === project && r.id === id);
      return at >= 0 && rows.splice(at, 1).length === 1;
    },
  };
};
const finding = (keys: string[]) => ({ path: "a.js", title: "eval runs text", scan: { tool: "semgrep", rule: "no-eval", severity: "high", keys } }) as unknown as Finding & { scan: NonNullable<Finding["scan"]> };
const [A, B, C] = ["a", "b", "c"].map((k) => k.repeat(32)) as [string, string, string];
const make = (store = memory()) => ({ store, exceptions: new ScanExceptions(store, async (path) => (path.startsWith("/one") ? "github.com/o/one" : "github.com/o/two"), () => new Date("2026-12-29T12:00:00.000Z")) });

describe("ScanExceptions", () => {
  it("leaves out the keys of what a person accepted, in every checkout of that project and in no other", async () => {
    const { exceptions } = make();
    await exceptions.accept("/one/checkout", finding([A, B]), { kind: "accepted", reason: "  internal tool <b>only</b> " }, "t1");
    expect([...(await exceptions.keysAt("/one/other"))].sort()).toEqual([A, B]);
    expect((await exceptions.keysAt("/two")).size).toBe(0);
    const [row] = await exceptions.list("github.com/o/one");
    expect(row).toMatchObject({ kind: "accepted", tool: "semgrep", rule: "no-eval", path: "a.js", title: "eval runs text", taskId: "t1", at: "2026-12-29T12:00:00.000Z" });
    expect(row!.reason).not.toContain("<b>");
    expect(row).not.toHaveProperty("keys");
  });

  it("keeps a finding once, and again when it has a new advisory", async () => {
    const { store, exceptions } = make();
    for (const keys of [[A, B], [B], [A, C]]) await exceptions.accept("/one", finding(keys), { kind: "false_alarm", reason: "not reached" }, "t1");
    expect(store.rows.map((r) => r.keys)).toEqual([[A, C], [A, B]]);
  });
});
