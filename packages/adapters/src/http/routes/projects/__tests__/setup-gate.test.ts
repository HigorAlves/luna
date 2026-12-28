// The setup gate over HTTP (RFC 0019): `POST /repos/setup` opens it, `POST /tasks/:id/decision` answers it. A gate that waits for its Dockerfile
// takes the approval of that file; the final approval leaves the pull request's link on the gate.
import { TestPipeline } from "@hardness/testing/pipeline";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";

import { StubStages } from "@hardness/application/pipeline";
import { ProjectSettings } from "@hardness/application/projects";
import { freshTestDatabase } from "@hardness/testing/database";
import { diskGit } from "@hardness/testing/disk-git";
import { previewOn } from "@hardness/testing/policies";
import { createApp } from "../../../app.ts";
import { Bus } from "../../../bus.ts";

let db: DataSource;
beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await db.query("truncate tasks cascade");
});

const post = (body: unknown) => ({ method: "POST", body: JSON.stringify(body), headers: { "content-type": "application/json" } }) as const;
const KEY = `dockerfile=sha256:${"e".repeat(64)}`;
const devcontainer = { dir: ".devcontainer", json: '{ "build": { "dockerfile": "Dockerfile", "context": ".." } }', dockerfile: "FROM python:3.12.8-bookworm\n", key: KEY };
const proposal = { summary: "a Python service", notes: [], config: "checks:\n  - name: unit\n    run: pytest\n", devcontainer, branch: "luna/setup-0a1b2c3d", commit: "c".repeat(40) };
const blocked = { ...proposal, blocked: { path: ".devcontainer/Dockerfile", key: KEY }, proof: [] };
const proven = { ...proposal, proof: [{ name: "unit", cmd: "pytest", ok: true, tail: "" }] };

describe("the setup gate over HTTP", () => {
  function world(approve: { ok: true } | { ok: false; reason: string }) {
    const stubs = new StubStages();
    const pipeline = new TestPipeline(db, stubs.runnerFor, {
      inline: true,
      policies: previewOn,
      settings: new ProjectSettings({ git: diskGit, warn: () => {} }),
      setup: { approveImage: async () => approve, openPr: async () => ({ kind: "opened", url: "https://github.com/acme/shop/pull/12", number: 12, branch: "luna/setup-0a1b2c3d" }), prOpen: async () => true },
    });
    return { stubs, app: createApp({ db, pipeline, bus: new Bus() }), dir: mkdtempSync(join(tmpdir(), "setup-gate-http-")) };
  }
  type Task = { id: string; state: string; gate?: { requested: Record<string, unknown> } };

  it("comes back to the gate with the proof after the Dockerfile's approval, then closes with the pull request's link", async () => {
    const { stubs, app, dir } = world({ ok: true });
    stubs.plan("setup", { outcome: "pass", detail: blocked }, { outcome: "pass", detail: proven });
    const made = (await (await app.request("/repos/setup", post({ repoPath: dir }))).json()) as Task;
    expect(made).toMatchObject({ state: "awaiting_setup", gate: { requested: { blocked: { path: ".devcontainer/Dockerfile", key: KEY }, devcontainer, proof: [] } } });
    expect(made.gate!.requested).not.toHaveProperty("kind");

    const again = (await (await app.request(`/tasks/${made.id}/decision`, post({ decision: "approved" }))).json()) as Task;
    expect(again).toMatchObject({ state: "awaiting_setup", gate: { requested: { config: proposal.config, proof: [{ name: "unit", ok: true }] } } });
    expect(again.gate!.requested).not.toHaveProperty("blocked");

    const closed = await app.request(`/tasks/${made.id}/decision`, post({ decision: "approved" }));
    expect(closed.status).toBe(200);
    expect(await closed.json()).toMatchObject({ state: "closed" });
    const detail = (await (await app.request(`/tasks/${made.id}`)).json()) as { approvals: Array<{ decision: string | null; requested: Record<string, unknown> }> };
    expect(detail.approvals.at(-1)).toMatchObject({ decision: "approved", requested: { pr: { url: "https://github.com/acme/shop/pull/12", number: 12 } } });
  });

  it("answers 409 image_not_approved when the machine refuses the Dockerfile, and the ticket stays at the gate", async () => {
    const { stubs, app, dir } = world({ ok: false, reason: "that is not the Dockerfile of a draft that waits" });
    stubs.plan("setup", { outcome: "pass", detail: blocked });
    const made = (await (await app.request("/repos/setup", post({ repoPath: dir }))).json()) as Task;
    const res = await app.request(`/tasks/${made.id}/decision`, post({ decision: "approved" }));
    expect(res.status).toBe(409);
    expect(await res.json()).toMatchObject({ error: "image_not_approved", message: expect.stringContaining("that is not the Dockerfile of a draft that waits") });
    expect(await (await app.request(`/tasks/${made.id}`)).json()).toMatchObject({ task: { state: "awaiting_setup" } });
  });
});
