import { describe, expect, it } from "vitest";

import type { GitPort, PushRemote } from "@application/shared/ports/git.ts";
import { holdsSecret, withPushGate } from "../push-gate.ts";
import { HEAD, START, found, scanDeps, secretAt } from "./fixtures.ts";

const to = { args: ["-c", "x=y"], slug: "o/r" };
const port = (answer: PushRemote): Pick<GitPort, "pushRemote"> => ({ pushRemote: async () => answer });
const gate = (deps: ReturnType<typeof scanDeps>, over = {}) => withPushGate(port(to), { ...deps, projectAt: async () => "/repo", headCommit: async () => HEAD, pushedBase: async () => START, ...over });
const run = async () => ({ code: 0, stdout: "", stderr: "" });

describe("withPushGate", () => {
  it("refuses a push of a change that holds a secret, and says where, never the value", async () => {
    const deps = scanDeps([secretAt(true), found()]);
    const answer = await gate(deps).pushRemote(run, "/w/card");
    expect(answer).toEqual({ secret: true, refused: expect.stringMatching(/^the change holds a secret: src\/key\.js:3 \(github-pat\)\. Take it out/) });
    expect(holdsSecret((answer as { refused: string }).refused)).toBe(true);
    expect(deps.asked).toEqual([expect.objectContaining({ base: START, head: HEAD, tools: ["gitleaks"] })]);
  });

  it("refuses a secret that a later commit took out: a push sends every commit", async () => {
    expect(await gate(scanDeps([secretAt(false)])).pushRemote(run, "/w/card")).toHaveProperty("secret", true);
  });

  it("lets any other finding go: Verify answers for it", async () => {
    expect(await gate(scanDeps([found()])).pushRemote(run, "/w/card")).toEqual(to);
  });

  it("does not ask for a folder that is no ticket's, a project that only wants notes, or a branch the remote has", async () => {
    const [none, notes, same] = [scanDeps([secretAt(true)]), scanDeps([secretAt(true)], { scan: "notes" }), scanDeps([secretAt(true)])];
    expect(await gate(none, { projectAt: async () => null }).pushRemote(run, "/x")).toEqual(to);
    expect(await gate(notes).pushRemote(run, "/x")).toEqual(to);
    expect(await gate(same, { pushedBase: async () => HEAD }).pushRemote(run, "/x")).toEqual(to);
    expect([...none.asked, ...notes.asked, ...same.asked]).toEqual([]);
  });

  it("keeps the port's own refusal, and a scan that breaks does not stop a push", async () => {
    const refused = withPushGate(port({ refused: "no origin" }), { ...scanDeps([secretAt(true)]), projectAt: async () => "/repo", headCommit: async () => HEAD, pushedBase: async () => START });
    expect(await refused.pushRemote(run, "/w/card")).toEqual({ refused: "no origin" });
    expect(await gate(scanDeps([]), { pushedBase: async () => Promise.reject(new Error("git")) }).pushRemote(run, "/w/card")).toEqual(to);
  });
});
