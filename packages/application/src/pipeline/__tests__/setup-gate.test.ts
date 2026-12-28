// The setup gate's approvals (RFC 0019). A gate that waits for its Dockerfile takes the approval of that file and proves the same proposal. The
// final approval saves the settings, then pushes the proposal's branch and opens its draft pull request. A setup ticket closes when the pull
// request opens: a try that failed leaves it at the gate, and a repository that cannot have a pull request closes with none.
import { TestPipeline } from "@hardness/testing/pipeline";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { DataSource } from "typeorm";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

import type { TaskState } from "@hardness/contracts";
import { freshTestDatabase } from "@hardness/testing/database";
import { previewOn } from "@hardness/testing/policies";
import { diskGit } from "@hardness/testing/disk-git";
import { ProjectSettings } from "@application/projects/project-settings.ts";
import { type PipelineOptions, SetupImageError } from "../pipeline.ts";
import type { SetupPr, SetupTarget } from "../setup-branch.ts";
import { StubStages } from "../stages/stubs.ts";

let db: DataSource;
const stubs = new StubStages();
let pipeline: TestPipeline | undefined;

beforeAll(async () => {
  db = await freshTestDatabase();
});
afterAll(async () => {
  await db.destroy();
});
beforeEach(async () => {
  await pipeline?.shutdown();
  await db.query("truncate tasks cascade");
  stubs.reset();
});

const COMMIT = "c".repeat(40);
const KEY = `dockerfile=sha256:${"e".repeat(64)}`;
const CONFIG = "checks:\n  - name: unit\n    run: pytest\n";
const devcontainer = { dir: ".devcontainer", json: '{ "build": { "dockerfile": "Dockerfile", "context": ".." } }', dockerfile: "FROM python:3.12.8-bookworm\n" };
const proposal = { summary: "a Python service", notes: ["the tests need no service"], config: CONFIG, devcontainer: { ...devcontainer, key: KEY }, branch: "luna/setup-0a1b2c3d", commit: COMMIT, note: "The proposal is on the branch luna/setup-0a1b2c3d of your repository (commit ccccccc). Nothing is pushed before you approve" };
const blocked = { ...proposal, blocked: { path: ".devcontainer/Dockerfile", key: KEY }, proof: [], note: "the Dockerfile .devcontainer/Dockerfile has no approval yet" };
const proven = { ...proposal, proof: [{ name: "unit", cmd: "pytest", ok: true, tail: "3 passed" }, { name: "lint", cmd: "ruff check", ok: false, tail: "E501" }], app: { ok: true, seconds: 9, refused: [] } };
const PR = { url: "https://github.com/acme/shop/pull/12", number: 12 };

/** `pr` answers every try; `prs` answers the tries in order, and the last one answers the rest. `dir` and `settings` are those of an earlier world: the machine started again, and its database kept the settings. */
function world(over: { approve?: { ok: true } | { ok: false; reason: string }; pr?: SetupPr; prs?: Array<SetupPr | Promise<SetupPr>>; prOpen?: boolean; dir?: string; settings?: ProjectSettings } = {}) {
  const dir = over.dir ?? mkdtempSync(join(tmpdir(), "setup-gate-"));
  const settings = over.settings ?? new ProjectSettings({ git: diskGit, warn: () => {} });
  const approved: Array<[string, string, string]> = [];
  const opened: Array<SetupTarget & { title: string; body: string }> = [];
  const comments: Array<[string, string]> = [];
  const setup: NonNullable<PipelineOptions["setup"]> = {
    approveImage: async (repoPath, commit, key) => (approved.push([repoPath, commit, key]), over.approve ?? { ok: true }),
    openPr: async (target) => {
      opened.push({ ...target, files: [...target.files] });
      return over.prs?.[Math.min(opened.length, over.prs.length) - 1] ?? over.pr ?? { kind: "opened", ...PR, branch: "luna/setup-0a1b2c3d" };
    },
    prOpen: async () => over.prOpen ?? true,
  };
  const p = new TestPipeline(db, stubs.runnerFor, { inline: true, policies: previewOn, settings, setup, comment: async (_task, text, once) => void comments.push([once, text]) });
  pipeline = p;
  const stagesRun = async (id: string): Promise<TaskState[]> => (await p.stageRuns(id)).map((run) => run.stage);
  const saved = async () => (await settings.forCheckout(dir)).row;
  return { dir, p, approved, opened, comments, stagesRun, saved, settings };
}

describe("a setup gate that waits for its Dockerfile", () => {
  it("takes the approval of the file, proves the same proposal and comes back to the gate; nothing is saved or pushed yet", async () => {
    const { dir, p, approved, opened, stagesRun, saved } = world();
    stubs.plan("setup", { outcome: "pass", detail: blocked }, { outcome: "pass", detail: proven });
    const task = await p.setupRepo(dir);
    expect(task.state).toBe("awaiting_setup");

    const again = await p.decide(task.id, "approved");
    expect(approved).toEqual([[dir, COMMIT, KEY]]);
    expect(again.state).toBe("awaiting_setup");
    expect(await stagesRun(task.id)).toEqual(["setup", "setup"]);
    expect(await saved()).toBeNull();
    expect(opened).toEqual([]);
    const gates = await p.approvals(task.id);
    expect(gates.map((gate) => [gate.decision, "blocked" in gate.requested, (gate.requested.proof as unknown[]).length])).toEqual([["approved", true, 0], [null, false, 2]]);
    expect((await p.events(task.id)).find((event) => event.kind === "setup.image_approved")?.payload).toEqual({ path: ".devcontainer/Dockerfile", key: KEY });
    // The stage that ran again was given the approved gate: it proves that proposal, and the pack does not run (setup.test.ts).
    expect((await p.events(task.id)).filter((event) => event.kind === "transition").map((event) => [event.payload.from, event.payload.to])).toContainEqual(["awaiting_setup", "setup"]);
  });

  it("stays at the gate, and runs nothing, when the file is not approved", async () => {
    const { dir, p, stagesRun } = world({ approve: { ok: false, reason: "that is not the Dockerfile in the repository's devcontainer.json on the default branch now, or of a draft that waits" } });
    stubs.plan("setup", { outcome: "pass", detail: blocked });
    const task = await p.setupRepo(dir);
    await expect(p.decide(task.id, "approved")).rejects.toThrow(SetupImageError);
    await expect(p.decide(task.id, "approved")).rejects.toThrow(/that is not the Dockerfile/);
    expect((await p.get(task.id)).state).toBe("awaiting_setup");
    expect(await stagesRun(task.id)).toEqual(["setup"]);
    expect((await p.approvals(task.id)).map((gate) => gate.decision)).toEqual([null]);
  });

  it("runs the pack again when it is sent back with a note, as any setup gate", async () => {
    const { dir, p, approved, stagesRun } = world();
    stubs.plan("setup", { outcome: "pass", detail: blocked }, { outcome: "pass", detail: blocked });
    const task = await p.setupRepo(dir);
    const back = await p.decide(task.id, "sent_back", "use a Debian base");
    expect(back.state).toBe("awaiting_setup");
    expect(approved).toEqual([]);
    expect(await stagesRun(task.id)).toEqual(["setup", "setup"]);
    expect((await p.approvals(task.id)).map((gate) => [gate.decision, gate.reason])).toEqual([["sent_back", "use a Debian base"], [null, null]]);
  });
});

describe("the final approval of a setup gate", () => {
  it("saves the settings, opens the draft pull request with luna.yaml and the devcontainer, and closes a setup ticket with the link", async () => {
    const { dir, p, approved, opened, comments, saved } = world();
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await p.setupRepo(dir);
    const closed = await p.decide(task.id, "approved");
    expect(closed.state).toBe("closed");
    expect(comments.map(([, text]) => text)).toEqual([expect.stringContaining(`The setup's pull request is open: ${PR.url}`)]);
    expect(approved, "a gate that is not blocked approves no image").toEqual([]);
    expect(await saved()).toMatchObject({ source: "setup", values: { checks: [{ name: "unit", run: "pytest" }] } });
    expect(opened).toHaveLength(1);
    expect(opened[0]).toMatchObject({ repoPath: dir, taskId: task.id, title: "chore: set Luna up on this repository" });
    expect(opened[0]!.files).toEqual([
      { path: "luna.yaml", text: CONFIG },
      { path: ".devcontainer/devcontainer.json", text: devcontainer.json },
      { path: ".devcontainer/Dockerfile", text: devcontainer.dockerfile },
    ]);
    // The body says what was proven, in the machine's words around the proposal's own.
    expect(opened[0]!.body).toContain("a Python service");
    expect(opened[0]!.body).toMatch(/passed: unit[\s\S]*failed: lint[\s\S]*the app started and answered in 9 s/);
    expect(opened[0]!.body).toContain("`.devcontainer/Dockerfile`");
    const gate = (await p.approvals(task.id)).at(-1)!;
    expect(gate).toMatchObject({ decision: "approved", requested: { config: CONFIG, pr: PR, note: proven.note } });
    expect(gate.requested).not.toHaveProperty("kind");
    const kinds = (await p.events(task.id)).map((event) => event.kind);
    expect(kinds.indexOf("config.written")).toBeLessThan(kinds.indexOf("setup.pr_opened"));
    expect((await p.events(task.id)).find((event) => event.kind === "setup.pr_opened")?.payload).toEqual({ ...PR, branch: "luna/setup-0a1b2c3d" });
  });

  it("opens the pull request with luna.yaml alone for a proposal with no devcontainer, and a feature ticket goes on to triage", async () => {
    const { dir, p, opened, stagesRun } = world();
    stubs.plan("setup", { outcome: "pass", detail: { summary: "s", notes: [], config: CONFIG, proof: [] } });
    const task = await p.createTask({ title: "Login page", repoPath: dir });
    expect((await p.start(task.id)).state).toBe("awaiting_setup");
    const moved = await p.decide(task.id, "approved");
    expect(moved.state).toBe("awaiting_approval");
    expect(await stagesRun(task.id)).toEqual(["setup", "triage", "test_design"]);
    expect(opened.map((target) => target.files)).toEqual([[{ path: "luna.yaml", text: CONFIG }]]);
    expect((await p.approvals(task.id)).find((gate) => gate.kind === "awaiting_setup")?.requested.pr).toEqual(PR);
  });

  const failure: SetupPr = { kind: "failed", branch: "luna/setup-0a1b2c3d", reason: "the branch was not pushed: git push failed: denied", byHand: "the branch luna/setup-0a1b2c3d is in your repository: run `git push -u origin luna/setup-0a1b2c3d` in your checkout" };
  const kindsOf = async (p: TestPipeline, id: string) => (await p.events(id)).map((event) => event.kind);

  it("keeps a setup ticket at its gate when the push or GitHub fails, with the reason and the way by hand, and a second approval tries again", async () => {
    const { dir, p, opened, comments, saved } = world({ prs: [failure, { kind: "opened", ...PR, branch: "luna/setup-0a1b2c3d" }] });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await p.setupRepo(dir);
    const stays = await p.decide(task.id, "approved");
    // The decision of record: a setup ticket closes when the pull request opens. It did not open, so the gate is still the open one.
    expect(stays.state).toBe("awaiting_setup");
    expect(await saved()).toMatchObject({ source: "setup" });
    const gate = (await p.approvals(task.id)).at(-1)!;
    expect(gate.decision).toBeNull();
    expect(gate.requested).not.toHaveProperty("pr");
    expect(gate.requested).toMatchObject({ config: CONFIG, proof: proven.proof });
    expect(String(gate.requested.note)).toMatch(/settings are saved[\s\S]*the branch was not pushed: git push failed: denied[\s\S]*Approve the setup again[\s\S]*git push -u origin luna\/setup-0a1b2c3d/);
    expect((await p.events(task.id)).find((event) => event.kind === "setup.pr_failed")?.payload).toEqual({ error: failure.reason, byHand: failure.byHand, branch: "luna/setup-0a1b2c3d" });
    expect(comments).toHaveLength(1);
    expect(comments[0]![1]).toBe(gate.requested.note);

    // The settings are saved already, so the second approval only opens the pull request: now the ticket closes, with the link.
    const closed = await p.decide(task.id, "approved");
    expect(closed.state).toBe("closed");
    expect(opened).toHaveLength(2);
    expect(opened[1]!.files).toEqual(opened[0]!.files);
    expect((await p.approvals(task.id)).map((a) => [a.decision, a.requested.pr])).toEqual([["approved", PR]]);
    expect((await kindsOf(p, task.id)).filter((kind) => kind === "config.written" || kind.startsWith("setup.pr_"))).toEqual(["config.written", "setup.pr_failed", "setup.pr_opened"]);
    // Each try has its own comment: the failure, then the link. The gate's note no longer says that the pull request did not open.
    expect(comments.map(([once]) => once)).toEqual([`setup-pr:${gate.id}:1`, `setup-pr:${gate.id}`]);
    expect(comments[1]![1]).toContain(PR.url);
    expect((await p.approvals(task.id)).at(-1)!.requested.note).toBe(comments[1]![1]);
  });

  it("keeps an edit of the settings that a person made between a try that failed and the next approval", async () => {
    const { dir, p, settings, saved } = world({ prs: [failure, { kind: "opened", ...PR, branch: "luna/setup-0a1b2c3d" }] });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await p.setupRepo(dir);
    await p.decide(task.id, "approved");
    await settings.save(await settings.keyOf(dir), { checks: [{ name: "unit", run: "pytest -x" }] }, "person");
    expect((await p.decide(task.id, "approved")).state).toBe("closed");
    expect(await saved()).toMatchObject({ source: "person", values: { checks: [{ name: "unit", run: "pytest -x" }] } });
  });

  it("keeps a setup ticket at its gate when the step that opens the pull request throws, and every failed try says so", async () => {
    const { dir } = world();
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const comments: string[] = [];
    const broken = new TestPipeline(db, stubs.runnerFor, { inline: true, policies: previewOn, settings: new ProjectSettings({ git: diskGit, warn: () => {} }), comment: async (_task, _text, once) => void comments.push(once), setup: { approveImage: async () => ({ ok: true }), openPr: async () => { throw new Error("ENOSPC"); }, prOpen: async () => true } });
    pipeline = broken;
    const task = await broken.setupRepo(dir);
    expect((await broken.decide(task.id, "approved")).state).toBe("awaiting_setup");
    expect((await broken.decide(task.id, "approved")).state).toBe("awaiting_setup");
    expect((await broken.events(task.id)).filter((event) => event.kind === "setup.pr_failed").map((event) => event.payload.error)).toEqual(["ENOSPC", "ENOSPC"]);
    expect(new Set(comments).size).toBe(2);
    // The gate can still be sent back: the pack runs again.
    stubs.plan("setup", { outcome: "pass", detail: proven });
    expect((await broken.decide(task.id, "sent_back", "use another branch")).state).toBe("awaiting_setup");
    expect((await broken.approvals(task.id)).map((gate) => gate.decision)).toEqual(["sent_back", null]);
  });

  it("leaves a ticket that a person approves again when the machine stops between the pull request and the close", async () => {
    // The first machine opens the pull request and stops before it closes the ticket: its approval never ends.
    const first = world({ prs: [new Promise<SetupPr>(() => {})] });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await first.p.setupRepo(first.dir);
    void first.p.decide(task.id, "approved").catch(() => {});
    await vi.waitFor(() => expect(first.opened).toHaveLength(1));
    expect(await first.saved()).toMatchObject({ source: "setup" });

    // The machine starts again: the ticket waits at the same gate, undecided.
    await first.p.shutdown();
    const again = world({ dir: first.dir, settings: first.settings });
    expect((await again.p.get(task.id)).state).toBe("awaiting_setup");
    expect((await again.p.approvals(task.id)).map((gate) => gate.decision)).toEqual([null]);
    // The same approval again: the open pull request is found, and the ticket closes with its link.
    expect((await again.p.decide(task.id, "approved")).state).toBe("closed");
    expect(again.opened).toHaveLength(1);
    expect((await again.p.approvals(task.id)).at(-1)).toMatchObject({ decision: "approved", requested: { pr: PR } });
    expect(await again.saved()).toMatchObject({ source: "setup", values: { checks: [{ name: "unit", run: "pytest" }] } });
  });

  it("opens one pull request when a second approval comes while the first one pushes", async () => {
    let open!: (pr: SetupPr) => void;
    const { dir, p, opened } = world({ prs: [new Promise<SetupPr>((resolve) => (open = resolve))] });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await p.setupRepo(dir);
    const both = [p.decide(task.id, "approved"), p.decide(task.id, "approved")];
    await vi.waitFor(() => expect(opened).toHaveLength(1));
    open({ kind: "opened", ...PR, branch: "luna/setup-0a1b2c3d" });
    const ends = await Promise.allSettled(both);
    // One request closes the gate. The other finds it closed, as two approvals of any gate do.
    expect(ends.filter((end) => end.status === "fulfilled")).toHaveLength(1);
    expect(opened).toHaveLength(1);
    expect((await p.get(task.id)).state).toBe("closed");
    expect((await p.events(task.id)).filter((event) => event.kind === "setup.pr_opened")).toHaveLength(1);
  });

  it("lets a feature ticket go on to triage when the pull request fails: the failure is a comment and an event", async () => {
    const { dir, p, comments, saved, stagesRun } = world({ pr: failure });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await p.createTask({ title: "Login page", repoPath: dir });
    expect((await p.start(task.id)).state).toBe("awaiting_setup");
    expect((await p.decide(task.id, "approved")).state).toBe("awaiting_approval");
    expect(await stagesRun(task.id)).toEqual(["setup", "triage", "test_design"]);
    expect(await saved()).toMatchObject({ source: "setup" });
    expect((await p.events(task.id)).find((event) => event.kind === "setup.pr_failed")?.payload).toEqual({ error: failure.reason, byHand: failure.byHand, branch: "luna/setup-0a1b2c3d" });
    expect(comments).toHaveLength(1);
    expect(comments[0]![1]).toMatch(/settings are saved[\s\S]*the branch was not pushed: git push failed: denied[\s\S]*git push -u origin luna\/setup-0a1b2c3d/);
    // Nobody approves a feature ticket's setup gate again: the words do not ask for it.
    expect(comments[0]![1]).not.toMatch(/Approve the setup again/);
    const gate = (await p.approvals(task.id)).find((a) => a.kind === "awaiting_setup")!;
    expect(gate).toMatchObject({ decision: "approved", requested: { note: proven.note } });
    expect(gate.requested).not.toHaveProperty("pr");
  });

  it("closes a setup ticket with no pull request when the repository cannot have one, and says why on the ticket", async () => {
    // No GitHub remote, or no GitHub account of the machine's for it: no later try opens one, so the ticket does not wait for it.
    const none: SetupPr = { kind: "unavailable", branch: "luna/setup-0a1b2c3d", reason: "the repository's origin is not a repository on GitHub", byHand: "the branch luna/setup-0a1b2c3d is in your repository with the files: merge it, or push it where the repository lives" };
    const { dir, p, comments, saved } = world({ pr: none });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await p.setupRepo(dir);
    expect((await p.decide(task.id, "approved")).state).toBe("closed");
    expect(await saved()).toMatchObject({ source: "setup" });
    const events = await p.events(task.id);
    expect(events.find((event) => event.kind === "setup.pr_skipped")?.payload).toEqual({ reason: none.reason, byHand: none.byHand, branch: "luna/setup-0a1b2c3d" });
    expect(events.map((event) => event.kind)).not.toContain("setup.pr_failed");
    expect(comments).toHaveLength(1);
    expect(comments[0]![1]).toMatch(/settings are saved[\s\S]*no pull request: the repository's origin is not a repository on GitHub[\s\S]*the branch luna\/setup-0a1b2c3d is in your repository/);
    expect((await p.approvals(task.id)).at(-1)).toMatchObject({ decision: "approved" });
    expect((await p.approvals(task.id)).at(-1)!.requested).not.toHaveProperty("pr");
    expect(await p.setupPrOf(dir)).toBeNull();

    // A feature ticket goes on the same way.
    const feature = world({ pr: none });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const card = await feature.p.createTask({ title: "Login page", repoPath: feature.dir });
    await feature.p.start(card.id);
    expect((await feature.p.decide(card.id, "approved")).state).toBe("awaiting_approval");
    expect((await feature.p.events(card.id)).map((event) => event.kind)).toContain("setup.pr_skipped");
  });

  it("closes a setup ticket when the default branch holds the files already: there is nothing to propose", async () => {
    const same = world({ pr: { kind: "nothing", branch: "luna/setup-0a1b2c3d" } });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const second = await same.p.setupRepo(same.dir);
    expect((await same.p.decide(second.id, "approved")).state).toBe("closed");
    expect((await same.p.events(second.id)).map((event) => event.kind)).toContain("setup.pr_skipped");
    expect(same.comments).toEqual([]);
  });

  it("opens no pull request for a config card: its approval saves settings only", async () => {
    const dir = mkdtempSync(join(tmpdir(), "setup-gate-config-"));
    const { writeFileSync } = await import("node:fs");
    writeFileSync(join(dir, "luna.yaml"), "engines:\n  plan: claude:opus\n");
    const openPr = vi.fn();
    const p = new TestPipeline(db, stubs.runnerFor, { inline: true, policies: previewOn, settings: new ProjectSettings({ git: diskGit }), setup: { approveImage: async () => ({ ok: true }), openPr, prOpen: async () => true } });
    pipeline = p;
    const card = { engine: "codex:sol" as const, effort: "high" as const, n: 5, quality: 0.8, costPerCase: 1, at: "2026-11-01" };
    const task = await p.proposeConfig(dir, [{ pack: "plan", engine: { from: "claude:opus", to: "codex:sol" }, effort: null, why: "w", evidence: { current: { ...card, engine: "claude:opus" }, next: card, signals: { runs: 12, escalations: 4, costUsd: 1 } } } as never]);
    expect((await p.decide(task.id, "approved")).state).toBe("closed");
    expect(openPr).not.toHaveBeenCalled();
  });
});

describe("the repository's open setup pull request", () => {
  it("is the last one the machine opened for the repository, while GitHub says it is open", async () => {
    const open = world();
    stubs.plan("setup", { outcome: "pass", detail: proven });
    const task = await open.p.setupRepo(open.dir);
    expect(await open.p.setupPrOf(open.dir)).toBeNull();
    await open.p.decide(task.id, "approved");
    expect(await open.p.setupPrOf(open.dir)).toEqual(PR);
    expect(await open.p.setupPrOf(join(open.dir, "other"))).toBeNull();

    const merged = world({ prOpen: false });
    stubs.plan("setup", { outcome: "pass", detail: proven });
    await merged.p.decide((await merged.p.setupRepo(merged.dir)).id, "approved");
    expect(await merged.p.setupPrOf(merged.dir)).toBeNull();
  });
});
