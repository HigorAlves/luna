import { describe, expect, it } from "vitest";

import { changeScan } from "../change-scan.ts";
import { HEAD, START, contextOf, found, scanDeps } from "./fixtures.ts";

const OWN = "c".repeat(40);

describe("changeScan", () => {
  it("reads the ticket's own change, from its start to its head", async () => {
    const deps = scanDeps([found()]);
    expect(await changeScan(deps, contextOf({ firstInputCommit: OWN }))).toMatchObject({ head: HEAD, base: OWN, serious: [{ severity: "security" }] });
    expect(deps.asked[0]).toMatchObject({ source: { workspace: "/w/card" }, head: HEAD, base: OWN });
  });

  it("reads only what the ticket adds to a PR that was there before it", async () => {
    const deps = scanDeps([]);
    await changeScan(deps, contextOf({ changeStart: OWN }, "address"));
    await changeScan(deps, contextOf({}, "address"), { before: OWN });
    expect(deps.asked.map((a) => a.base)).toEqual([OWN, OWN]);
  });

  it("asks nothing when the project's scan is off, or when there is no change", async () => {
    const off = scanDeps([found()], { scan: "off" });
    expect(await changeScan(off, contextOf())).toBeNull();
    const same = scanDeps([found()]);
    same.head.now = START;
    expect(await changeScan(same, contextOf())).toBeNull();
    expect([...off.asked, ...same.asked]).toEqual([]);
  });

  it("leaves out what a person accepted", async () => {
    const deps = { ...scanDeps([found()]), accepted: async () => new Set(["1".repeat(32)]) };
    expect(await changeScan(deps, contextOf())).toMatchObject({ serious: [], accepted: 1 });
  });
});
