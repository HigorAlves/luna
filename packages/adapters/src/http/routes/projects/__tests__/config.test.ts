import { TestPipeline } from "@hardness/testing/pipeline";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { previewOn } from "@hardness/testing/policies";

import { ConfigProofs, ProjectSettings } from "@hardness/application/projects";
import { diskGit } from "@hardness/testing/disk-git";
import { Pipeline } from "@hardness/application/pipeline";
import { StubStages } from "@hardness/application/pipeline";
import { createApp } from "../../../app.ts";
import { Bus } from "../../../bus.ts";

// No test here reads a table: the data source is never used.
const db = {} as never;

const post = (body: unknown) => ({ method: "POST", body: JSON.stringify(body), headers: { "content-type": "application/json" } }) as const;

describe("the setup skill's luna.yaml routes", () => {
  const pipeline = () => new TestPipeline(db, new StubStages().runnerFor, { inline: true, policies: previewOn, hasConfig: () => true });

  it("POST /repos/config/check reads the text it is given: problems, warnings and unknown keys", async () => {
    const app = createApp({ db, pipeline: pipeline(), bus: new Bus() });
    const good = await app.request("/repos/config/check", post({ text: "checks:\n  - { name: unit, run: pnpm test, timeout: 5 }\n" }));
    expect(good.status).toBe(200);
    expect(await good.json()).toEqual({ ok: true, problems: [], warnings: [], unknownKeys: ["checks[0].timeout"] });
    const bad = await app.request("/repos/config/check", post({ text: "policy:\n  qa: sometimes\n" }));
    expect(await bad.json()).toMatchObject({ ok: false, problems: [expect.stringContaining("policy.qa")] });
    expect((await app.request("/repos/config/check", post({}))).status).toBe(400);
  });

  it("POST /repos/config/prove starts a job read by id, and answers 503 with no sandbox", async () => {
    const repo = mkdtempSync(join(tmpdir(), "repo-"));
    writeFileSync(join(repo, "luna.yaml"), "checks:\n  - { name: unit, run: pnpm test }\n");
    const rig = { workspace: async (path: string) => ({ path, close: async () => {} }), app: async () => ({ ok: true, seconds: 1, refused: [] }) };
    const configProofs = new ConfigProofs({ exec: async () => ({ code: 0, stdout: "ok", stderr: "" }), rig, gitIdentity: async () => null, settings: new ProjectSettings({ git: diskGit }) });
    const app = createApp({ db, pipeline: pipeline(), bus: new Bus(), configProofs });
    const started = await app.request("/repos/config/prove", post({ repoPath: repo }));
    expect(started.status).toBe(202);
    const { id } = (await started.json()) as { id: string };
    let job: Record<string, unknown> = {};
    for (let i = 0; i < 100 && job.state !== "done"; i++) {
      job = (await (await app.request(`/repos/config/prove/${id}`)).json()) as Record<string, unknown>;
      await new Promise((r) => setTimeout(r, 5));
    }
    expect(job).toMatchObject({ state: "done", proof: { proof: [{ name: "unit", ok: true }] } });
    expect((await app.request("/repos/config/prove/nope")).status).toBe(404);
    expect((await app.request("/repos/config/prove", post({ repoPath: "relative" }))).status).toBe(400);
    const off = createApp({ db, pipeline: pipeline(), bus: new Bus() });
    expect((await off.request("/repos/config/prove", post({ repoPath: repo }))).status).toBe(503);
  });

  it("POST /repos/config/prove takes a draft: a ref, the text under proof, the checks to run and a smoke command", async () => {
    const repo = mkdtempSync(join(tmpdir(), "repo-"));
    const sha = "d".repeat(40);
    const rig = { workspace: async (path: string) => ({ path, close: async () => {} }), app: async () => ({ ok: true, seconds: 1, refused: [] }), scoped: () => async () => ({ code: 0, stdout: "ok", stderr: "" }) };
    const draft = {
      git: { commitOf: async (_repo: string, ref: string) => (ref === "luna/setup" ? sha : null), defaultBranchCommit: async () => null, blobAt: async () => ({ kind: "absent" as const }) },
      source: { forCommit: async () => ({ base: null, origin: null, containerEnv: {}, notes: [], bounds: [], dockerfile: null }) },
      images: { ensureFrom: async () => ({ ok: true as const, image: "draft:1" }) },
    };
    const configProofs = new ConfigProofs({ exec: async () => ({ code: 0, stdout: "ok", stderr: "" }), rig, gitIdentity: async () => null, settings: new ProjectSettings({ git: diskGit }), draft });
    const app = createApp({ db, pipeline: pipeline(), bus: new Bus(), configProofs });
    const text = "checks:\n  - { name: unit, run: pnpm test }\n  - { name: lint, run: pnpm lint }\n";
    const started = await app.request("/repos/config/prove", post({ repoPath: repo, ref: "luna/setup", text, checks: ["lint"], smoke: "npx vitest run a.test.ts" }));
    expect(started.status).toBe(202);
    const first = (await started.json()) as { id: string };
    expect(first).toMatchObject({ draft: true, ref: "luna/setup", commit: sha });
    let job: Record<string, unknown> = {};
    for (let i = 0; i < 100 && job.state !== "done"; i++) {
      job = (await (await app.request(`/repos/config/prove/${first.id}`)).json()) as Record<string, unknown>;
      await new Promise((r) => setTimeout(r, 5));
    }
    expect(job).toMatchObject({ state: "done", draft: true, proof: { proof: [{ name: "lint", ok: true }, { name: "agent smoke", cmd: "npx vitest run a.test.ts", ok: true }] } });
    // The job says where its config came from and what its checks ran in: this commit has no devcontainer, so the machine's image ran.
    expect(job).toMatchObject({ configFrom: "text", image: { kind: "machine", from: "the machine's image: no devcontainer applies at this commit", notes: [], warnings: [] } });
    // A smoke command alone is a draft too, and one beside a check of its name is the caller's to fix.
    const smoke = await app.request("/repos/config/prove", post({ repoPath: repo, ref: "luna/setup", text: `${text}  - { name: agent smoke, run: pnpm smoke }\n`, smoke: "npx vitest run a.test.ts" }));
    expect(smoke.status).toBe(400);
    expect(await smoke.json()).toMatchObject({ error: "invalid_request", message: expect.stringContaining('a check named "agent smoke"') });
    // A check the config does not name and a ref the checkout does not have are the caller's to fix: 400, and nothing starts.
    const unknown = await app.request("/repos/config/prove", post({ repoPath: repo, ref: "luna/setup", text, checks: ["e2e"] }));
    expect(unknown.status).toBe(400);
    expect(await unknown.json()).toMatchObject({ error: "invalid_request", message: expect.stringContaining("no check named e2e") });
    expect((await app.request("/repos/config/prove", post({ repoPath: repo, ref: "no/such", text }))).status).toBe(400);
    expect((await app.request("/repos/config/prove", post({ repoPath: repo, checks: "lint" }))).status).toBe(400);
  });

  it("POST /repos/config/prove answers 409 with the job that runs when another proof is asked for the same repository", async () => {
    const repo = mkdtempSync(join(tmpdir(), "repo-"));
    writeFileSync(join(repo, "luna.yaml"), "checks:\n  - { name: unit, run: pnpm test }\n  - { name: lint, run: pnpm lint }\n");
    const rig = { workspace: async (path: string) => ({ path, close: async () => {} }), app: async () => ({ ok: true, seconds: 1, refused: [] }) };
    let end: () => void = () => {};
    const configProofs = new ConfigProofs({ exec: () => new Promise((resolve) => (end = () => resolve({ code: 0, stdout: "ok", stderr: "" }))), rig, gitIdentity: async () => null, settings: new ProjectSettings({ git: diskGit }) });
    const app = createApp({ db, pipeline: pipeline(), bus: new Bus(), configProofs });
    const first = (await (await app.request("/repos/config/prove", post({ repoPath: repo, checks: ["unit"] }))).json()) as { id: string };
    const same = await app.request("/repos/config/prove", post({ repoPath: repo, checks: ["unit"] }));
    expect([same.status, ((await same.json()) as { id: string }).id]).toEqual([202, first.id]);
    const other = await app.request("/repos/config/prove", post({ repoPath: repo }));
    expect(other.status).toBe(409);
    expect(await other.json()).toMatchObject({ error: "proof_running", job: first.id });
    end();
  });
});
