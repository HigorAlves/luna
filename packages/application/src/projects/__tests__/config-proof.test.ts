// The proof of one config: the checks it runs, the session they share, and the scope a draft runs on (RFC 0019).
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it, vi } from "vitest";

import { MachinePolicySchema } from "@hardness/contracts";

import { validateLunaConfig } from "@hardness/domain/projects";
import { sandboxSizeOf } from "@hardness/domain/shared";
import { sandboxPort } from "@hardness/testing/adapters/docker";
import type { SandboxExec } from "@application/shared/ports/sandbox.ts";
import { ensureInstalled } from "@application/sandbox/install.ts";
import { ensurePrepared } from "@application/sandbox/prepare.ts";
import { type AppProof, type ProofExec, type ProofReport, type ProofRig, type ProofScope, SMOKE_CHECK, proofChecksOf, proofScope, proveConfig, scopedAppDeps, scopedSteps } from "../config-proof.ts";

const ok = { code: 0, stdout: "ok", stderr: "" };
const never = new AbortController().signal;

/** A rig that records what it is asked: the clone, the app, and the exec of a scope. */
function recordingRig(app: AppProof = { ok: true, seconds: 1, refused: [] }) {
  const asked: { workspace: unknown[]; app: unknown[]; scoped: ProofScope[] } = { workspace: [], app: [], scoped: [] };
  const scopedExec = vi.fn<ProofExec>(async () => ok);
  const rig: ProofRig = {
    workspace: async (_repoPath, at) => (asked.workspace.push(at), { path: "/clone", head: "c".repeat(40), close: async () => {} }),
    app: async (input) => (asked.app.push(input), app),
    scoped: (scope) => (asked.scoped.push(scope), scopedExec),
  };
  return { rig, asked, scopedExec };
}

/** An exec that can open a session, with what each did, in order. */
function sessionExec(over: { open?: () => Promise<void>; run?: (args: string[]) => Awaited<ReturnType<ProofExec>> } = {}) {
  const order: string[] = [];
  const plain = vi.fn(async () => ok);
  const opened: unknown[] = [];
  const inSession = vi.fn(async (_command: string, args: string[], _options: unknown) => (order.push(`check ${args.at(-1)}`), over.run?.(args) ?? ok));
  const exec: ProofExec = Object.assign(plain, {
    session: async (options: unknown) => {
      opened.push(options);
      await over.open?.();
      order.push("open");
      return { exec: inSession, close: async () => void order.push("close") };
    },
  });
  return { exec, plain, inSession, opened, order };
}

describe("the budget of a proof", () => {
  it("starts when the clone is the proof's: the wait for another proof of the repository takes nothing from it", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      const { rig } = recordingRig();
      const clone = rig.workspace;
      // The proof before it held the clone for its whole budget.
      rig.workspace = async (...at) => (vi.setSystemTime(Date.now() + 30 * 60_000), clone(...at));
      const exec = vi.fn<ProofExec>(async () => ok);
      const proven = await proveConfig(validateLunaConfig({ checks: [{ name: "unit", run: "pnpm test" }] }), { exec, rig, repoPath: "/r", signal: never, stage: "setup" });
      expect(proven.proof).toEqual([{ name: "unit", cmd: "pnpm test", ok: true, tail: "ok" }]);
      expect(exec.mock.calls[0]![2].timeoutMs).toBe(30 * 60_000);
    } finally {
      vi.useRealTimers();
    }
  });
});

describe("a proof's checks share one session", () => {
  const file = validateLunaConfig({ checks: [{ name: "unit", run: "pnpm test" }, { name: "lint", run: "pnpm lint" }], services: { db: { image: "postgres:16" } }, sandbox: { egress: { allow: ["index.crates.io"] } }, verify: { e2e: { start: { command: "pnpm dev" } } } });

  it("opens one network and one set of services for every check, and closes them before the app starts", async () => {
    const { exec, plain, inSession, opened, order } = sessionExec();
    const { rig } = recordingRig();
    const app = rig.app;
    rig.app = async (input) => (order.push("app"), app(input));
    const proven = await proveConfig(file, { exec, rig, repoPath: "/r", signal: never, stage: "setup" });
    expect(proven.proof.map((r) => [r.name, r.ok])).toEqual([["unit", true], ["lint", true]]);
    expect(opened).toEqual([{ cwd: "/clone", repoPath: "/r", services: { db: { image: "postgres:16" } }, egressAllow: ["index.crates.io"] }]);
    expect(order).toEqual(["open", "check pnpm test", "check pnpm lint", "close", "app"]);
    expect(plain).not.toHaveBeenCalled();
    expect(inSession.mock.calls[0]![2]).toMatchObject({ cwd: "/clone", repoPath: "/r", env: expect.objectContaining({ HARDNESS_STAGE: "setup" }) });
  });

  it("says, for each check, why the services did not start, and still closes nothing it did not open", async () => {
    const { exec, inSession, order } = sessionExec({ open: async () => { throw new Error("service db did not become ready"); } });
    const proven = await proveConfig({ ...file, verify: undefined }, { exec, repoPath: "/r", signal: never, stage: "setup" });
    expect(proven.proof).toEqual([expect.objectContaining({ name: "unit", ok: false, tail: expect.stringContaining("did not become ready") }), expect.objectContaining({ name: "lint", ok: false })]);
    expect(inSession).not.toHaveBeenCalled();
    expect(order).toEqual([]);
  });

  it("collects what the session's proxy refused, check by check", async () => {
    const { exec } = sessionExec({ run: (args) => (args.at(-1) === "pnpm lint" ? { ...ok, code: 1, blocked: [{ host: "fonts.gstatic.com", port: 443, reason: "not_listed" }] } : ok) });
    const proven = await proveConfig({ ...file, verify: undefined }, { exec, repoPath: "/r", signal: never, stage: "setup" });
    expect(proven.refused).toEqual(["fonts.gstatic.com:443"]);
  });

  it("opens no session for a proof that runs no check", async () => {
    const { exec, opened } = sessionExec();
    await proveConfig(file, { exec, repoPath: "/r", signal: never, stage: "setup", checks: [] });
    expect(opened).toEqual([]);
  });
});

describe("the checks a proof runs", () => {
  const file = validateLunaConfig({ checks: [{ name: "unit (web)", run: "pnpm test", cwd: "web" }, { name: "lint", run: "pnpm lint" }, { name: "types", run: "pnpm tsc" }] });

  it("are every check of the config, or the ones named, in the config's order", () => {
    const all = proofChecksOf(file, {});
    expect(all.ok && all.checks.map((c) => c.check.name)).toEqual(["unit (web)", "lint", "types"]);
    const some = proofChecksOf(file, { checks: ["types", "unit (web)"] });
    expect(some.ok && some.checks.map((c) => c.check.name)).toEqual(["unit (web)", "types"]);
    const none = proofChecksOf(file, { checks: [] });
    expect(none.ok && none.checks).toEqual([]);
  });

  it("names every check the config does not have", () => {
    expect(proofChecksOf(file, { checks: ["lint", "e2e", "unit"] })).toEqual({ ok: false, unknown: ["e2e", "unit"] });
  });

  it("start the app with every check, and with a subset only when the subset names luna-app", async () => {
    const withApp = validateLunaConfig({ ...file, verify: { e2e: { start: { command: "pnpm dev" } } } });
    const started = async (checks?: string[]) => {
      const { rig, asked } = recordingRig();
      const exec = vi.fn<ProofExec>(async () => ok);
      const proven = await proveConfig(withApp, { exec, rig, repoPath: "/r", signal: never, stage: "setup", ...(checks ? { checks } : {}) });
      return { ran: proven.proof.map((r) => r.name), app: proven.app, asked: asked.app.length };
    };
    expect(await started()).toEqual({ ran: ["unit (web)", "lint", "types"], app: { ok: true, seconds: 1, refused: [] }, asked: 1 });
    expect(await started(["lint"])).toEqual({ ran: ["lint"], app: null, asked: 0 });
    expect(await started(["lint", "luna-app"])).toEqual({ ran: ["lint"], app: { ok: true, seconds: 1, refused: [] }, asked: 1 });
    expect(await started(["luna-app"])).toEqual({ ran: [], app: { ok: true, seconds: 1, refused: [] }, asked: 1 });
    expect(await started([])).toEqual({ ran: [], app: null, asked: 0 });
  });

  it("knows luna-app only in a config that names an app start", () => {
    expect(proofChecksOf(file, { checks: ["lint", "luna-app"] })).toEqual({ ok: false, unknown: ["luna-app"] });
    expect(proofChecksOf(file, {})).toMatchObject({ ok: true, app: false });
    const withApp = validateLunaConfig({ ...file, verify: { e2e: { start: { command: "pnpm dev" } } } });
    expect(proofChecksOf(withApp, {})).toMatchObject({ ok: true, app: true });
    expect(proofChecksOf(withApp, { checks: ["lint"] })).toMatchObject({ ok: true, app: false });
    const named = proofChecksOf(withApp, { checks: ["luna-app", "lint"] });
    expect(named.ok && [named.app, named.checks.map((c) => c.check.name)]).toEqual([true, ["lint"]]);
  });

  it("add the smoke command as one more check: from the root, as typed, two minutes at most", async () => {
    const withSmoke = proofChecksOf(file, { checks: ["lint"], smoke: "npx vitest run a.test.ts" });
    expect(withSmoke.ok && withSmoke.checks.map((c) => [c.check.name, c.check.run, c.check.cwd, c.timeoutMs])).toEqual([["lint", "pnpm lint", undefined, undefined], [SMOKE_CHECK, "npx vitest run a.test.ts", undefined, 120_000]]);
    const exec = vi.fn<ProofExec>(async () => ok);
    const proven = await proveConfig(file, { exec, repoPath: "/r", signal: never, stage: "setup", checks: ["lint"], smoke: "npx vitest run a.test.ts" });
    expect(proven.proof.map((r) => [r.name, r.cmd])).toEqual([["lint", "pnpm lint"], ["agent smoke", "npx vitest run a.test.ts"]]);
    expect(exec.mock.calls[1]![1]).toEqual(["-c", "npx vitest run a.test.ts"]);
    expect(exec.mock.calls[1]![2].timeoutMs).toBeLessThanOrEqual(120_000);
    expect(exec.mock.calls[0]![2].timeoutMs).toBeGreaterThan(120_000);
  });

  it("refuses a name the config does not have before anything runs", async () => {
    const exec = vi.fn<ProofExec>(async () => ok);
    const { rig, asked } = recordingRig();
    await expect(proveConfig(file, { exec, rig, repoPath: "/r", signal: never, stage: "setup", checks: ["nope"] })).rejects.toThrow("nope");
    expect(asked.workspace).toEqual([]);
    expect(exec).not.toHaveBeenCalled();
  });

  it("tells of each check as it ends", async () => {
    const seen: ProofReport[][] = [];
    const reports: ProofReport[] = [];
    await proveConfig(file, { exec: async () => ok, repoPath: "/r", signal: never, stage: "setup", onReport: (report) => (reports.push(report), void seen.push([...reports])) });
    expect(seen.map((list) => list.map((r) => r.name))).toEqual([["unit (web)"], ["unit (web)", "lint"], ["unit (web)", "lint", "types"]]);
  });
});

describe("the clone a proof runs in", () => {
  const file = validateLunaConfig({ checks: [{ name: "unit", run: "pnpm test" }] });

  it("is put at the commit the proof names, and at the default branch's head when it names none", async () => {
    const { rig, asked } = recordingRig();
    await proveConfig(file, { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup", commit: "d".repeat(40) });
    await proveConfig(file, { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup" });
    expect(asked.workspace).toEqual([{ commit: "d".repeat(40) }, {}]);
  });
});

describe("proofScope: what every step of a draft runs on", () => {
  it("is the text's own policy held within the machine's, with a cache that is never the trusted one", () => {
    const file = validateLunaConfig({ sandbox: { cpu: 128, memory_gb: 6, install: { run: "off" }, prepare: ["pnpm build:libs"] } });
    const scope = proofScope(file, MachinePolicySchema.parse({ limits: { max_cpu: 4 }, cache: { split_by_trust: false }, runtime: { untrusted: "runsc" } }), { image: "draft:1", containerEnv: { CI: "1" } });
    expect(scope).toMatchObject({ image: "draft:1", containerEnv: { CI: "1" }, policy: { factory: { sandbox: { cpu: 4, memory_gb: 6, install: { run: "off" }, prepare: ["pnpm build:libs"] } } } });
    // The machine shares one cache between trusts here, and a draft still gets the untrusted volume: what it writes is never what a card reads.
    expect(sandboxSizeOf(scope.policy, "untrusted")).toMatchObject({ cpu: 4, cacheTrust: "untrusted", runtime: "runsc" });
  });

  it("is the text's own policy as it is when the machine has no policy", () => {
    const scope = proofScope(validateLunaConfig({ sandbox: { cpu: 3 } }), undefined, { image: "draft:1", containerEnv: {} });
    expect(sandboxSizeOf(scope.policy, "untrusted")).toMatchObject({ cpu: 3, cacheTrust: "untrusted" });
  });
});

describe("a draft's proof", () => {
  const scopeOf = (raw: Record<string, unknown>): ProofScope => proofScope(validateLunaConfig(raw), undefined, { image: "draft:1", containerEnv: { CI: "1" } });

  it("runs every check through the rig's exec of its scope, as untrusted, in the clone of drafts", async () => {
    const raw = { checks: [{ name: "unit", run: "pnpm test" }], services: { db: { image: "postgres:16" } } };
    const scope = scopeOf(raw);
    const stored = vi.fn<ProofExec>(async () => ok);
    const { rig, asked, scopedExec } = recordingRig();
    const proven = await proveConfig(validateLunaConfig(raw), { exec: stored, rig, repoPath: "/r", signal: never, stage: "setup", commit: "d".repeat(40), scope });
    expect(proven.proof).toEqual([expect.objectContaining({ name: "unit", ok: true })]);
    expect(stored, "the exec of the stored settings never runs a draft's check").not.toHaveBeenCalled();
    expect(asked.scoped).toEqual([scope]);
    expect(asked.workspace).toEqual([{ commit: "d".repeat(40), draft: true }]);
    expect(scopedExec.mock.calls[0]![2]).toMatchObject({ cwd: "/clone", repoPath: "/r", trust: "untrusted", services: { db: { image: "postgres:16" } } });
  });

  it("opens its session as untrusted too", async () => {
    const raw = { checks: [{ name: "unit", run: "pnpm test" }] };
    const { exec, opened } = sessionExec();
    const { rig } = recordingRig();
    rig.scoped = () => exec;
    await proveConfig(validateLunaConfig(raw), { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup", scope: scopeOf(raw) });
    expect(opened).toEqual([{ cwd: "/clone", repoPath: "/r", services: {}, trust: "untrusted" }]);
  });

  it("does not start the app when the text names a secret, and says which: a draft holds no project secret", async () => {
    const raw = { verify: { e2e: { start: { command: "pnpm dev", secrets: ["STRIPE_KEY"] }, seed: { command: "pnpm seed", secrets: ["DB_URL", "STRIPE_KEY"] } } } };
    const { rig, asked } = recordingRig();
    const proven = await proveConfig(validateLunaConfig(raw), { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup", scope: scopeOf(raw) });
    expect(proven.app).toEqual({ ok: false, seconds: 0, reason: expect.stringContaining("STRIPE_KEY, DB_URL"), needsSecrets: ["STRIPE_KEY", "DB_URL"], refused: [] });
    expect(asked.app).toEqual([]);
  });

  it("starts the app on its scope when the text names no secret", async () => {
    const raw = { verify: { e2e: { start: { command: "pnpm dev" } } } };
    const scope = scopeOf(raw);
    const { rig, asked } = recordingRig({ ok: true, seconds: 3, refused: [] });
    const proven = await proveConfig(validateLunaConfig(raw), { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup", scope });
    expect(proven.app).toEqual({ ok: true, seconds: 3, refused: [] });
    expect(asked.app).toEqual([expect.objectContaining({ repoPath: "/r", workspace: "/clone", scope })]);
  });

  it("starts the app of the stored settings with its secrets, as before: no scope, no refusal", async () => {
    const raw = { verify: { e2e: { start: { command: "pnpm dev", secrets: ["STRIPE_KEY"] } } } };
    const { rig, asked } = recordingRig();
    const proven = await proveConfig(validateLunaConfig(raw), { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup" });
    expect(proven.app).toEqual({ ok: true, seconds: 1, refused: [] });
    expect(asked.app[0]).not.toHaveProperty("scope");
  });

  it("is refused by a rig that cannot run a scope: a draft never runs on the stored settings", async () => {
    const raw = { checks: [{ name: "unit", run: "pnpm test" }] };
    const stored = vi.fn<ProofExec>(async () => ok);
    const rig: ProofRig = { workspace: async () => ({ path: "/clone", close: async () => {} }), app: async () => ({ ok: true, seconds: 0, refused: [] }) };
    await expect(proveConfig(validateLunaConfig(raw), { exec: stored, rig, repoPath: "/r", signal: never, stage: "setup", scope: scopeOf(raw) })).rejects.toThrow(/draft/);
    expect(stored).not.toHaveBeenCalled();
  });

  it("adds what the machine's policy refused of the draft's devcontainer to the proof's bounds", async () => {
    const raw = { checks: [{ name: "unit", run: "pnpm test" }] };
    const { rig } = recordingRig();
    const proven = await proveConfig(validateLunaConfig(raw), { exec: async () => ok, rig, repoPath: "/r", signal: never, stage: "setup", scope: scopeOf(raw), bounds: ["devcontainer.json image refused"] });
    expect(proven.bounds).toEqual(["devcontainer.json image refused"]);
  });
});

describe("the steps of a draft, on its scope", () => {
  const raw = { sandbox: { cpu: 3, memory_gb: 5, prepare: ["pnpm build:libs"], install: { scripts: "on" } }, services: { db: { image: "postgres:16" } }, verify: { e2e: { start: { command: "pnpm dev" } } } };
  const scope = proofScope(validateLunaConfig(raw), MachinePolicySchema.parse({ cache: { split_by_trust: false } }), { image: "draft:1", containerEnv: { CI: "1" } });
  const draftEgress = { for: async () => ({ allow: ["draft.example.com:443"], allowPrivate: [], proxyImage: "machine:dev" }) };
  /** The repository's own deps: each would give the stored settings, the default branch's image and its env. */
  const stored = {
    policies: { for: async () => { throw new Error("a draft does not read the stored settings"); } },
    containerEnvOf: async () => { throw new Error("a draft does not read the default branch's container env"); },
    repoImages: { ensure: async () => { throw new Error("a draft does not run on the default branch's image"); } },
    egress: { for: async () => { throw new Error("a draft does not get the stored settings' egress list"); } },
  };
  const stateDir = mkdtempSync(join(tmpdir(), "scoped-steps-"));
  const input = { taskId: "_checks", repoPath: "/user/repo", workspace: "/ws/repo/luna-proof-draft", commit: "d".repeat(40), trust: "untrusted" as const };

  /** The volume of the repository's drafts, as the machine names it: by the checkout, whatever trust a step asks for. */
  const draftCache = (repoPath: string): string => `draft-cache-of-${repoPath}`;

  it("installs and prepares with the scope's image, policy, container env and egress list, on the cache of drafts", async () => {
    const runs: SandboxExec[] = [];
    const base = {
      ...stored, stateDir, sandbox: sandboxPort, imageId: async (image: string) => `id-${image}`, lockfilesAt: async () => ({ "pnpm-lock.yaml": "blob1" }),
      exec: async (run: SandboxExec) => (runs.push(run), { code: 0, stdout: "", stderr: "" }),
      yarnBerry: async () => false, hasNodeModules: async () => false, configChanged: async () => [], removeNested: () => [], dirtyFiles: async () => [], restoreFiles: async () => {},
    };
    const steps = scopedSteps(scope, draftEgress, draftCache);
    expect(await ensureInstalled({ ...base, ...steps }, input)).toMatchObject({ ok: true, ran: [expect.stringContaining("pnpm install --frozen-lockfile")] });
    expect(await ensurePrepared({ ...base, ...steps }, input)).toMatchObject({ ok: true, ran: ["pnpm build:libs"] });
    expect(runs).toHaveLength(2);
    for (const run of runs) {
      // Neither the volume of the repository's cards nor the one that the tickets of outside authors mount (`hardness-cache-repo-untrusted`).
      expect(run).toMatchObject({ image: "draft:1", limits: { cpu: 3, memoryGb: 5, cacheTrust: "untrusted" }, cacheVolume: "draft-cache-of-/user/repo", egress: { allow: ["draft.example.com:443"] } });
      expect(run.env).toMatchObject({ CI: "1" });
      expect(run).not.toHaveProperty("secrets");
    }
  });

  it("gives every step the cache of drafts, whatever trust the step names", () => {
    const { sandbox } = scopedSteps(scope, undefined, draftCache);
    expect([sandbox.cacheVolumeFor("/user/repo"), (sandbox.cacheVolumeFor as (repo: string, trust?: string) => string)("/user/repo", "trusted")]).toEqual(["draft-cache-of-/user/repo", "draft-cache-of-/user/repo"]);
  });

  it("keeps no egress list when the machine has none (MACHINE_EGRESS=off)", () => {
    expect(scopedSteps(scope, undefined, draftCache)).not.toHaveProperty("egress");
  });

  it("starts the app with the scope's policy, image and env, the draft's own install, and no store of secrets", async () => {
    const install = async () => ({ ok: true as const, ran: [], notes: [], blocked: [] });
    const base = { ...stored, imageFor: stored.repoImages.ensure, install: async () => { throw new Error("a draft does not install with the stored settings"); }, secrets: { load: async () => { throw new Error("a draft loads no secret"); }, folder: () => "x" }, sandbox: sandboxPort };
    const deps = scopedAppDeps(base as never, scope, { egress: draftEgress, install, cache: draftCache });
    expect(deps.secrets).toBeUndefined();
    // The app and its deploy step mount the cache of drafts, and keep the rest of the sandbox port.
    expect([deps.sandbox.cacheVolumeFor("/user/repo", "trusted"), deps.sandbox.cacheVolumeFor("/user/repo", "untrusted")]).toEqual(["draft-cache-of-/user/repo", "draft-cache-of-/user/repo"]);
    expect(deps.sandbox.hostUser).toBe(sandboxPort.hostUser);
    expect(await deps.policies.for("/user/repo")).toBe(scope.policy);
    expect(await deps.imageFor("/user/repo", "proof-1")).toBe("draft:1");
    expect(await deps.containerEnvOf!("/user/repo")).toEqual({ CI: "1" });
    expect(deps.install).toBe(install);
    expect(deps.egress).toBe(draftEgress);
    expect(scopedAppDeps(base as never, scope, { install, cache: draftCache })).not.toHaveProperty("egress");
  });
});
