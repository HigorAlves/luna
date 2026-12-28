import { beforeEach, describe, expect, it } from "vitest";

import { memoryAgentTokenStore } from "@hardness/testing/memory-agent-token-store";
import { AgentTokens } from "../agent-tokens.ts";

let now: Date;
let store: ReturnType<typeof memoryAgentTokenStore>;
let tokens: AgentTokens;
const later = (hours: number) => (now = new Date(now.getTime() + hours * 3_600_000));

beforeEach(() => {
  now = new Date("2026-12-27T12:00:00.000Z");
  store = memoryAgentTokenStore();
  tokens = new AgentTokens({ store, now: () => now });
});

describe("the tokens of agents", () => {
  it("shows the value once, and keeps only its digest", async () => {
    const made = await tokens.make({ label: "Codex" });
    expect(made.token).toMatch(/^luna_agent_[\w-]{43}$/);
    expect((await tokens.make({ label: "Codex" })).token).not.toBe(made.token);
    expect(JSON.stringify(store.rows())).not.toContain(made.token);
    expect(JSON.stringify(await tokens.list())).not.toContain(made.token);
    expect(await tokens.holder(made.token)).toMatchObject({ id: made.id, label: "Codex", session: null });
  });

  it("opens every tool when nobody says, and the setup tools alone when it is asked to", async () => {
    const [full, setup] = [await tokens.make({ label: "Codex" }), await tokens.make({ label: "Luna mod for Claude Code", scope: "setup" })];
    expect([full.scope, setup.scope]).toEqual(["full", "setup"]);
    expect(await tokens.holder(setup.token)).toMatchObject({ scope: "setup", session: null });
    expect((await tokens.list()).map((t) => t.scope).sort()).toEqual(["full", "setup"]);
    // A setup token is a terminal's: it lives as long as one.
    later(89 * 24);
    expect(await tokens.holder(setup.token)).not.toBeNull();
  });

  it("makes no setup token for a session", async () => {
    await expect(tokens.make({ label: "Export", session: "s1", scope: "setup" })).rejects.toMatchObject({ status: 400, code: "invalid_request" });
    expect(store.rows()).toEqual([]);
  });

  it("lives for a day for a session, for 90 days for a terminal, or for as long as it was asked", async () => {
    const [session, terminal, hour] = [await tokens.make({ label: "Export", session: "s1" }), await tokens.make({ label: "Codex" }), await tokens.make({ label: "Short", hours: 1 })];
    later(1);
    expect(await tokens.holder(hour.token)).toBeNull();
    later(22);
    expect(await tokens.holder(session.token)).toMatchObject({ session: "s1" });
    later(1);
    expect(await tokens.holder(session.token)).toBeNull();
    expect(await tokens.holder(terminal.token)).not.toBeNull();
    expect((await tokens.list()).map((t) => t.label)).toEqual(["Codex"]);
    later(90 * 24);
    expect(await tokens.holder(terminal.token)).toBeNull();
  });

  it("ends when it is revoked", async () => {
    const made = await tokens.make({ label: "Codex" });
    await tokens.revoke(made.id);
    expect(await tokens.holder(made.token)).toBeNull();
    expect(await tokens.list()).toEqual([]);
    await expect(tokens.revoke(made.id)).rejects.toMatchObject({ status: 404 });
  });

  it("opens nothing for a value that nobody made", async () => {
    await tokens.make({ label: "Codex" });
    for (const value of ["", "luna_agent_", "luna_agent_nope", store.rows()[0]!.hash]) expect(await tokens.holder(value)).toBeNull();
  });

  it("notes when it was last used, and not at every call", async () => {
    const made = await tokens.make({ label: "Codex" });
    expect((await tokens.list())[0]!.lastUsedAt).toBeNull();
    await tokens.holder(made.token);
    const first = (await tokens.list())[0]!.lastUsedAt;
    expect(first).toBe(now.toISOString());
    now = new Date(now.getTime() + 30_000);
    await tokens.holder(made.token);
    expect((await tokens.list())[0]!.lastUsedAt).toBe(first);
    now = new Date(now.getTime() + 30_000);
    await tokens.holder(made.token);
    expect((await tokens.list())[0]!.lastUsedAt).toBe(now.toISOString());
  });
});
