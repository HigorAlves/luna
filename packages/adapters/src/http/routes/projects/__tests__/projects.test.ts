// The projects routes as the app mounts them, every answer held to the document.
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { afterEach, describe, expect, it } from "vitest";

import { memorySendOnce } from "@hardness/application/ops";
import { ProjectDirectory } from "@hardness/application/projects";
import { Planner } from "@hardness/application/tickets";
import { ProjectSettings, memoryProjectSettings } from "@hardness/application/projects";
import { Projects } from "@hardness/application/projects";
import { areaApp } from "@hardness/testing/area-app";
import { FakePlannerStore } from "@hardness/testing/planner-fakes";
import { projectsErrors, projectsRoutes } from "../projects.routes.ts";
import { diskGit } from "@hardness/testing/disk-git";

const EXCEPTION = { id: "0c2f7a52-7a1b-4c55-9b3e-3f1d2a6b8c90", kind: "accepted" as const, reason: "an internal tool", tool: "semgrep" as const, rule: "no-eval", path: "a.js", title: "eval runs text", taskId: null, at: "2026-12-29T12:00:00.000Z" };

const dirs: string[] = [];
afterEach(() => {
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

function app(clone?: (repo: string) => Promise<void>) {
  const dir = mkdtempSync(join(tmpdir(), "projects-http-"));
  dirs.push(dir);
  writeFileSync(join(dir, "luna.yaml"), "policy: { qa: none }\n");
  const paths: Record<string, string> = { "github.com/acme/app": dir };
  const settings = new ProjectSettings({ git: diskGit, store: memoryProjectSettings(), addressOf: async (path) => (path === dir ? "github.com/acme/app" : null), warn: () => {} });
  const secrets = new Map<string, string>();
  const sent: unknown[] = [];
  const exceptions = [EXCEPTION];
  const planner = new Planner(new FakePlannerStore());
  const projects = new Projects({
    planner,
    directory: new ProjectDirectory(planner),
    settings,
    machinePolicy: null,
    checkouts: async () => [{ repo: "github.com/acme/app", path: dir }],
    checkoutOf: async (repo) => paths[repo] ?? null,
    ...(clone ? { clone } : {}),
    remembered: async () => [],
    secrets: { names: async () => [...secrets.keys()], put: async (_k, name, value) => void secrets.set(name, value), remove: async (_k, name) => void secrets.delete(name) },
    scanExceptions: { list: async (key) => (key === "github.com/acme/app" ? exceptions : []), remove: async (_key, id) => exceptions.splice(0, exceptions[0]?.id === id ? 1 : 0).length === 1 },
    tell: (message) => void sent.push(message),
  });
  return { ...areaApp({ routes: projectsRoutes(projects, memorySendOnce()), onError: projectsErrors }), dir, secrets, sent };
}

describe("the projects routes", () => {
  it("list the projects, with no host path in any answer", async () => {
    const a = app();
    const listed = await a.get("/projects");
    expect(listed).toMatchObject({ status: 200, body: { projects: [{ repo: "github.com/acme/app", slug: "acme/app", settings: { source: "imported", rev: 1 } }] } });
    const id = listed.body.projects[0].id as string;
    expect((await a.get(`/projects/${id}`)).status).toBe(200);
    const settings = await a.get(`/projects/${id}/settings`);
    expect(settings).toMatchObject({ status: 200, body: { rev: 1, source: "imported", values: { policy: { qa: "none" } } } });
    expect(JSON.stringify([listed.body, settings.body])).not.toContain(a.dir);
  });

  it("make a project for owner/name, and want an Idempotency-Key", async () => {
    const a = app();
    expect((await a.send("POST", "/projects", { repo: "acme/new" })).status).toBe(428);
    expect(await a.send("POST", "/projects", { repo: "acme/new" }, { "idempotency-key": "k1" })).toMatchObject({ status: 201, body: { repo: "github.com/acme/new", problems: [{ code: "no_checkout" }] } });
    expect((await a.send("POST", "/projects", { repo: "not a repo" }, { "idempotency-key": "k2" })).status).toBe(400);
  });

  it("replay a POST under its Idempotency-Key: a retry is not a second clone, and another body under the key is refused", async () => {
    const cloned: string[] = [];
    const a = app(async (repo) => void cloned.push(repo));
    const first = await a.send("POST", "/projects", { repo: "acme/new", clone: true }, { "idempotency-key": "k1" });
    const again = await a.send("POST", "/projects", { repo: "acme/new", clone: true }, { "idempotency-key": "k1" });
    expect([first.status, again.status]).toEqual([201, 201]);
    expect(again.body).toEqual(first.body);
    expect(cloned).toEqual(["github.com/acme/new"]);
    expect((await a.send("POST", "/projects", { repo: "acme/other", clone: true }, { "idempotency-key": "k1" })).status).toBe(409);
  });

  it("free the key of a POST that was refused before it did anything", async () => {
    const a = app();
    expect((await a.send("POST", "/projects", { repo: "acme/.." }, { "idempotency-key": "k9" })).status).toBe(400);
    expect((await a.send("POST", "/projects", { repo: "acme/fine" }, { "idempotency-key": "k9" })).status).toBe(201);
  });

  it("patch the settings at their rev: 428 without it, 409 stale_rev with current, 422 invalid with every issue", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    expect((await a.send("PATCH", `/projects/${id}/settings`, { policy: { qa: "web" } })).status).toBe(428);
    expect(await a.send("PATCH", `/projects/${id}/settings`, { policy: { qa: "web" } }, { "if-match": "1" })).toMatchObject({ status: 200, body: { rev: 2, source: "person", values: { policy: { qa: "web" } } } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { policy: { qa: "none" } }, { "if-match": "1" })).toMatchObject({ status: 409, body: { error: "stale_rev", current: { rev: 2 } } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { policy: { qa: "sometimes" }, nope: true }, { "if-match": "2" })).toMatchObject({ status: 422, body: { error: "invalid", issues: [{ path: ["policy", "qa"] }, { path: ["nope"], message: "not a settings key" }] } });
    expect(a.sent).toContainEqual({ type: "project.changed", id });
  });

  it("take the spec healer's rounds for one project (`verify.e2e.heal_rounds`): saved and in force, and a bad value is an issue", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    expect((await a.get(`/projects/${id}/settings`)).body.effective.verify.e2e.heal_rounds).toBe(2);
    const saved = await a.send("PATCH", `/projects/${id}/settings`, { verify: { e2e: { heal_rounds: 0 } } }, { "if-match": "1" });
    expect(saved).toMatchObject({ status: 200, body: { rev: 2, values: { verify: { e2e: { heal_rounds: 0 } } }, effective: { verify: { e2e: { heal_rounds: 0 } } } } });
    expect((await a.get(`/projects/${id}/settings`)).body.effective.verify.e2e).toMatchObject({ heal_rounds: 0, start: { port: 3000 } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { verify: { e2e: { heal_rounds: 6 } } }, { "if-match": "2" })).toMatchObject({ status: 422, body: { error: "invalid", issues: [{ path: ["verify", "e2e", "heal_rounds"] }] } });
    expect(await a.send("POST", `/projects/${id}/settings/check`, { values: { verify: { e2e: { heal_rounds: 1.5 } } } })).toMatchObject({ status: 200, body: { ok: false, issues: [{ path: ["verify", "e2e", "heal_rounds"] }] } });
    expect(await a.send("POST", `/projects/${id}/settings/check`, { values: { verify: { e2e: { heal_rounds: 5 } } } })).toMatchObject({ status: 200, body: { ok: true } });
  });

  it("take the security scan's settings for one project (`security`): saved and in force, and a bad value is an issue", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    expect((await a.get(`/projects/${id}/settings`)).body.effective.security).toEqual({ scan: "block", block_severity: "high", tools: ["gitleaks", "osv", "trivy", "semgrep"], daily_scan: "on" });
    const saved = await a.send("PATCH", `/projects/${id}/settings`, { security: { scan: "notes", tools: ["gitleaks", "osv"] } }, { "if-match": "1" });
    expect(saved).toMatchObject({ status: 200, body: { rev: 2, values: { security: { scan: "notes" } }, effective: { security: { scan: "notes", block_severity: "high", tools: ["gitleaks", "osv"], daily_scan: "on" } } } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { security: { tools: ["snyk"] } }, { "if-match": "2" })).toMatchObject({ status: 422, body: { error: "invalid", issues: [{ path: ["security", "tools", "0"] }] } });
  });

  it("take the Swagger page of one project's app (`verify.e2e.api.docs`): a path of the app, saved and in force, never another host's address", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    expect((await a.get(`/projects/${id}/settings`)).body.effective.verify.e2e.api).toEqual({ docs: null });
    const saved = await a.send("PATCH", `/projects/${id}/settings`, { verify: { e2e: { api: { docs: "/docs" } } } }, { "if-match": "1" });
    expect(saved).toMatchObject({ status: 200, body: { rev: 2, values: { verify: { e2e: { api: { docs: "/docs" } } } }, effective: { verify: { e2e: { api: { docs: "/docs" }, heal_rounds: 2 } } } } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { verify: { e2e: { api: { docs: "//example.com/docs" } } } }, { "if-match": "2" })).toMatchObject({ status: 422, body: { error: "invalid", issues: [{ path: ["verify", "e2e", "api", "docs"] }] } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { verify: { e2e: { api: { docs: "/\\example.com/docs" } } } }, { "if-match": "2" })).toMatchObject({ status: 422, body: { error: "invalid", issues: [{ path: ["verify", "e2e", "api", "docs"] }] } });
    expect(await a.send("POST", `/projects/${id}/settings/check`, { values: { verify: { e2e: { api: { docs: "docs" } } } } })).toMatchObject({ status: 200, body: { ok: false, issues: [{ path: ["verify", "e2e", "api", "docs"] }] } });
    expect(await a.send("PATCH", `/projects/${id}/settings`, { verify: { e2e: { api: { docs: null } } } }, { "if-match": "2" })).toMatchObject({ status: 200, body: { effective: { verify: { e2e: { api: { docs: null } } } } } });
  });

  it("check, import and reset; import says no_file when the checkout has none", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    expect(await a.send("POST", `/projects/${id}/settings/check`, { values: { policy: { qa: "nope" } } })).toMatchObject({ status: 200, body: { ok: false, issues: [{ path: ["policy", "qa"] }] } });
    expect(await a.send("POST", `/projects/${id}/settings/reset`)).toMatchObject({ status: 200, body: { values: {}, rev: 2 } });
    expect(await a.send("POST", `/projects/${id}/settings/import`)).toMatchObject({ status: 200, body: { source: "imported", values: { policy: { qa: "none" } } } });
    rmSync(join(a.dir, "luna.yaml"));
    expect(await a.send("POST", `/projects/${id}/settings/import`)).toMatchObject({ status: 404, body: { error: "no_file" } });
  });

  it("take a secret write-only, and never answer its value", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    const value = ["tok", "en-", "0123456789"].join("");
    expect((await a.send("PUT", `/projects/${id}/secrets/NPM_TOKEN`, { value })).status).toBe(204);
    expect(a.secrets.get("NPM_TOKEN")).toBe(value);
    const settings = await a.get(`/projects/${id}/settings`);
    expect(settings.body.secrets).toEqual([{ name: "NPM_TOKEN", set: true }]);
    expect(JSON.stringify(settings.body)).not.toContain(value);
    expect((await a.send("PUT", `/projects/${id}/secrets/NPM_TOKEN`, { value: "short" })).status).toBe(400);
    expect((await a.send("DELETE", `/projects/${id}/secrets/NPM_TOKEN`)).status).toBe(204);
    expect((await a.get(`/projects/${id}/settings`)).body.secrets).toEqual([]);
    expect((await a.get("/projects/11111111-1111-4111-8111-111111111111")).status).toBe(404);
  });

  it("list what a person accepted of the security scan, and take one away", async () => {
    const a = app();
    const id = (await a.get("/projects")).body.projects[0].id as string;
    expect(await a.get(`/projects/${id}/scan/exceptions`)).toMatchObject({ status: 200, body: { exceptions: [EXCEPTION] } });
    expect((await a.send("DELETE", `/projects/${id}/scan/exceptions/not-an-id`)).status).toBe(400);
    for (let i = 0; i < 2; i++) expect((await a.send("DELETE", `/projects/${id}/scan/exceptions/${EXCEPTION.id}`)).status).toBe(204);
    expect((await a.get(`/projects/${id}/scan/exceptions`)).body).toEqual({ exceptions: [] });
    expect(a.sent.filter((m) => (m as { type: string }).type === "project.changed")).toHaveLength(1);
    expect((await a.get("/projects/11111111-1111-4111-8111-111111111111/scan/exceptions")).status).toBe(404);
  });

  it("edit the project's fields at its rev, 409 stale_rev with current", async () => {
    const a = app();
    const p = (await a.get("/projects")).body.projects[0];
    expect((await a.send("PATCH", `/projects/${p.id}`, { name: "App" })).status).toBe(428);
    expect(await a.send("PATCH", `/projects/${p.id}`, { name: "App", client: { mode: "plan" } }, { "if-match": String(p.rev) })).toMatchObject({ status: 200, body: { name: "App", client: { mode: "plan" } } });
    expect(await a.send("PATCH", `/projects/${p.id}`, { name: "Again" }, { "if-match": String(p.rev) })).toMatchObject({ status: 409, body: { error: "stale_rev", current: { name: "App" } } });
  });
});
