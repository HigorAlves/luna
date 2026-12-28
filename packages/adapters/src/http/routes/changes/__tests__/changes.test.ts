// The change sets as the app meets them: read, apply, put away. The use cases are the real ones over a store in memory; there is no Jira and no database.
import { beforeEach, describe, expect, it } from "vitest";
import { ZodError } from "zod";

import type { ChangeSet } from "@hardness/contracts";
import { ChangeSets, type ChangeSetsOptions } from "@hardness/application/changes";
import { JiraRateLimitError } from "@hardness/application/jira";
import { type KeptChangeSet, type KeptRow, changeHash } from "@hardness/domain/changes";
import { memoryChangeSetStore } from "@hardness/testing/memory-change-set-store";
import { responseConformance, violations } from "../../../openapi/conformance.ts";
import { createOpenApiRouter } from "../../../openapi/router.ts";
import { BadRequest, fail } from "../../kit.ts";
import { changesRoutes } from "../changes.routes.ts";

const ID = "00000000-0000-4000-8000-000000000001";
const TICKET = "00000000-0000-4000-8000-0000000000aa";
const row = (id: string, body: string): KeptRow => ({ id, state: "open", message: null, made: null, guard: {}, done: [], kind: "comment", on: { ticket: { id: TICKET, label: "LUNA-1", title: "Export", column: "triage" }, issue: null }, body, listNew: false });

let store: ReturnType<typeof memoryChangeSetStore>;
let page: string[];
let jira: Partial<ChangeSetsOptions["jira"]>;
const kept = (rows: KeptRow[], over: Partial<KeptChangeSet> = {}): KeptChangeSet => ({
  id: ID, title: "Not needed", why: "Superseded", from: { kind: "terminal", id: "t1", label: "Codex" }, state: "open", hash: changeHash({ title: "Not needed", why: "Superseded", rows }),
  createdAt: "2026-12-01T12:00:00.000Z", decidedAt: null, replaces: null, rows, home: { repo: null, repoPath: "/r/app", project: null, untrusted: false }, ...over,
});

function wire() {
  const pipeline = { get: async (id: string) => ({ id, state: "triage" }) } as unknown as ChangeSetsOptions["pipeline"];
  const changes = new ChangeSets({ store, pipeline, jira: jira as ChangeSetsOptions["jira"], sessions: {} as ChangeSetsOptions["sessions"], github: {} as ChangeSetsOptions["github"], comment: async (_id, text) => void page.push(text), projectOf: async () => null });
  const app = createOpenApiRouter();
  app.use(responseConformance(app, (violation) => void violations.push(violation)));
  app.onError((error, c) => (error instanceof ZodError || error instanceof BadRequest ? fail(c, 400, "invalid_request", error.message) : fail(c, 500, "internal", error.message)));
  app.route("/", changesRoutes({ changes }));
  const send = async (method: string, path: string, body?: unknown) => {
    const response = await app.request(path, { method, ...(body !== undefined ? { headers: { "content-type": "application/json" }, body: JSON.stringify(body) } : {}) });
    return { status: response.status, body: (await response.json()) as Record<string, unknown> };
  };
  return { get: (path: string) => send("GET", path), post: (path: string, body?: unknown) => send("POST", path, body) };
}

beforeEach(() => {
  store = memoryChangeSetStore();
  page = [];
  jira = {};
});

describe("the change sets over HTTP", () => {
  it("lists what waits, or everything of a session, and reads one; what the machine keeps for itself is in neither", async () => {
    await store.add(kept([row("1", "one")]), 3);
    await store.add(kept([row("1", "two")], { id: ID.replace(/1$/, "2"), state: "dismissed", from: { kind: "session", id: "s1", label: "Export" } }), 3);
    const { get } = wire();
    expect(await get("/changes")).toMatchObject({ status: 200, body: { sets: [{ id: ID, state: "open", rows: [{ id: "1", kind: "comment", body: "one" }] }] } });
    expect((await get("/changes?session=s1")).body.sets).toEqual([]);
    expect((await get("/changes?session=s1&state=all")).body.sets).toHaveLength(1);
    const one = await get(`/changes/${ID}`);
    expect(one.status).toBe(200);
    expect(JSON.stringify(one.body)).not.toMatch(/guard|"home"|"done"|\/r\/app/);
    expect(await get("/changes?state=nope")).toMatchObject({ status: 400, body: { error: "invalid_request" } });
    expect(await get(`/changes/${ID.replace(/1$/, "9")}`)).toMatchObject({ status: 404, body: { error: "not_found" } });
    expect(await get("/changes/not-an-id")).toMatchObject({ status: 404, body: { error: "not_found" } });
  });

  it("applies the ticked rows of the card that was shown, once", async () => {
    const set = kept([row("1", "one"), row("2", "two")]);
    await store.add(set, 3);
    const { post } = wire();
    expect(await post(`/changes/${ID}/apply`, { hash: "other", rows: ["1"] })).toMatchObject({ status: 409, body: { error: "changes_moved", current: { id: ID } } });
    expect(await post(`/changes/${ID}/apply`, { hash: set.hash, rows: ["9"] })).toMatchObject({ status: 400, body: { error: "unknown_row" } });
    expect(await post(`/changes/${ID}/apply`, { hash: set.hash, rows: [] })).toMatchObject({ status: 400, body: { error: "invalid_request" } });
    expect(page).toEqual([]);
    for (let i = 0; i < 2; i++) {
      const applied = await post(`/changes/${ID}/apply`, { hash: set.hash, rows: ["2"] });
      expect(applied).toMatchObject({ status: 200, body: { state: "applied" } });
      expect((applied.body as unknown as ChangeSet).rows.map((r) => r.state)).toEqual(["skipped", "applied"]);
    }
    expect(page).toEqual(["two"]);
  });

  it("puts one away", async () => {
    const set = kept([row("1", "one")]);
    await store.add(set, 3);
    const { post } = wire();
    expect(await post(`/changes/${ID}/dismiss`)).toMatchObject({ status: 200, body: { state: "dismissed", rows: [{ state: "skipped" }] } });
    expect(await post(`/changes/${ID}/apply`, { hash: set.hash, rows: ["1"] })).toMatchObject({ status: 409, body: { error: "changes_closed" } });
    expect(await post(`/changes/${ID.replace(/1$/, "9")}/dismiss`)).toMatchObject({ status: 404 });
  });

  it("answers Jira's own trouble as the Jira routes do, and the card still waits", async () => {
    const move: KeptRow = { id: "1", state: "open", message: null, made: null, guard: {}, done: [], kind: "move", on: { ticket: null, issue: { site: "acme.atlassian.net", key: "PLAT-1", url: "https://acme.atlassian.net/browse/PLAT-1", title: "Export", status: "To Do" } }, from: "To Do", to: "Closed", fields: {} };
    const set = kept([move]);
    await store.add(set, 3);
    jira = { about: async () => Promise.reject(new JiraRateLimitError("slow down")) };
    const { get, post } = wire();
    expect(await post(`/changes/${ID}/apply`, { hash: set.hash, rows: ["1"] })).toMatchObject({ status: 429, body: { error: "jira_rate_limited" } });
    expect((await get(`/changes/${ID}`)).body).toMatchObject({ state: "open", rows: [{ state: "open", message: null }] });
  });
});
