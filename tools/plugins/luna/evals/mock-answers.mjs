#!/usr/bin/env node
// Writes the answers of the stand-in tools (each `mocks/machine/<tool>.md`) with the machine's own formatter,
// packages/domain/src/session-tools/setup-text.ts. So each answer reads as the real tool reads for its fixture.
//
//   node tools/plugins/luna/evals/mock-answers.mjs            writes each file
//   node tools/plugins/luna/evals/mock-answers.mjs --check    fails when a file differs from what the formatter says now
//
// It runs two fixture scripts in a temporary folder, to read what the machine reads there. It calls no model.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, posix } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const DOMAIN = join(HERE, "../../../../packages/domain/src");
const { configCheckAnswer, proofAnswer, repoHealthAnswer } = await import(join(DOMAIN, "session-tools/setup-text.ts"));
const { devcontainerOf } = await import(join(DOMAIN, "sandbox/devcontainer.ts"));
const { dockerfileKey } = await import(join(DOMAIN, "sandbox/dockerfile-key.ts"));

// MARK: what the machine would hold

const OWNER = "luna--evals";
const MACHINE = { problems: [], sandbox: true, agents: true, image: "hardness-runner:dev", reposDir: null };
const OK = { ok: true, problems: [], warnings: [], unknownKeys: [] };
const GRAPH = { on: true, commit: null, behind: null, graphify: null, builtAt: null, building: false, lastFailure: null };
/** The real tool makes a new mark for each answer. A fixed answer has a fixed one. */
const markOf = (file) => createHash("sha256").update(file).digest("hex").slice(0, 8);
/** A fixed answer cannot know the commit that a run makes: it shows a made-up one. */
const madeUpCommit = (name) => createHash("sha256").update(`commit of ${name}`).digest("hex").slice(0, 40);

/** How the machine sees a fixture's repository. The call's `repo` is the checkout's path: the skill has no `gh` login in a run. */
function health(file, name, { image = {}, notes = [], activity = "idle", runs = 0, ...facts } = {}) {
  const row = {
    repo: "{{input.repo}}",
    image: { inUse: MACHINE.image, base: null, builtAt: null, lastFailure: null, pendingBase: null, ...image },
    graph: GRAPH,
    ...(notes.length > 0 ? { notes } : {}),
    activity: { status: activity, queued: 0, recent: [], week: { runs, firstPassRate: null, escalationRate: null, costUsd: 0 } },
  };
  return repoHealthAnswer({ machine: MACHINE, slug: `${OWNER}/${name}`, path: "{{input.repo}}", branch: "main", project: null, settings: null, file: { is: "absent" }, health: row, stop: null, problems: [], ...facts }, markOf(file));
}

/** A proof of `luna/setup` that ended well: one row for each check of the fixture's reference setup, then the agent test. The skill sends the config
 *  as `text`, and the checks ran in the image of the Dockerfile that the reference setup writes (`dockerfile`). */
function proven(file, name, id, checks, app = null, dockerfile = ".devcontainer/Dockerfile") {
  const proof = { proof: checks.map(([check, cmd]) => ({ name: check, cmd, ok: true, tail: "" })), app: app === null ? null : { ok: true, seconds: app, refused: [] }, refused: [] };
  const image = { kind: "dockerfile", from: `built from ${dockerfile}`, notes: [], warnings: [] };
  return proofAnswer({ id, draft: true, ref: "luna/setup", commit: madeUpCommit(name), configFrom: "text", image, state: "done", check: OK, proof, suggestedAllow: [] }, markOf(file));
}

// MARK: what the fixtures hold

/** A fixture's repository, built as a run builds it. */
function scaffold(name) {
  const dir = mkdtempSync(join(tmpdir(), "luna-evals-"));
  mkdirSync(join(dir, "home"));
  mkdirSync(join(dir, "work"));
  execFileSync("bash", [join(HERE, name, "fixture.sh")], { cwd: join(dir, "work"), env: { PATH: process.env.PATH, HOME: join(dir, "home"), TMPDIR: tmpdir(), TERM: "dumb" }, stdio: "ignore" });
  // A path that a commit does not have is an answer here, not an error to print.
  const git = (...args) => execFileSync("git", ["-C", join(dir, "work"), ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  return { show: (ref, path) => git("show", `${ref}:${path}`), has: (ref, path) => { try { git("cat-file", "-e", `${ref}:${path}`); return true; } catch { return false; } }, commit: (ref) => git("rev-parse", ref).trim(), done: () => rmSync(dir, { recursive: true, force: true }) };
}

/** The Dockerfile that a devcontainer builds from, with the key a person approves: as `repo-image-source.ts` reads it. */
function dockerfileAt(repo, ref, folder) {
  const { dockerfile } = devcontainerOf(repo.show(ref, `${folder}/devcontainer.json`));
  const rel = (raw) => posix.normalize(posix.join(folder, raw)).replace(/(.)\/+$/, "$1");
  const path = rel(dockerfile.dockerfile);
  const ignore = repo.has(ref, `${path}.dockerignore`) ? repo.show(ref, `${path}.dockerignore`) : undefined;
  return { path, key: dockerfileKey({ text: repo.show(ref, path), args: dockerfile.args, context: rel(dockerfile.context ?? "."), ignore }) };
}

const storefront = scaffold("next-devcontainer-features");
const teamDevcontainer = devcontainerOf(storefront.show("main", ".devcontainer/devcontainer.json"));
storefront.done();

const pennies = scaffold("blocked-image");
const blocked = { commit: pennies.commit("luna/setup"), dockerfile: dockerfileAt(pennies, "luna/setup", ".devcontainer") };
pennies.done();

// MARK: the answers

const NO_MACHINE = "The Luna machine did not answer at http://127.0.0.1:4318: the connection was refused.";

/** Each file, by its path from this folder. The suite's three are those of the `go-service` fixture. */
const answers = {
  "mocks/machine/repo_health.md": (file) => health(file, "tides"),
  "mocks/machine/config_check.md": () => configCheckAnswer(OK),
  "mocks/machine/config_prove.md": (file) => proven(file, "tides", "5b0e6f2a-93c1-4d7e-8a54-1f2c9d0e7b36", [["vet", "go vet ./..."], ["test", "go test ./..."], ["agent smoke", "go test ./internal/tide"]]),

  "node-monorepo/mocks/machine/repo_health.md": (file) => health(file, "harbor"),
  "node-monorepo/mocks/machine/config_prove.md": (file) =>
    proven(file, "harbor", "8e3a1c57-2b64-4f90-a7d1-6c0f5e9b2a48", [
      ["typecheck (web)", "pnpm turbo run typecheck --filter=@harbor/web"],
      ["typecheck (api)", "pnpm turbo run typecheck --filter=@harbor/api"],
      ["typecheck (shared)", "pnpm turbo run typecheck --filter=@harbor/shared"],
      ["unit (web)", "pnpm turbo run build --filter=@harbor/shared && pnpm --filter @harbor/web exec vitest run"],
      ["unit (api)", "pnpm turbo run test --filter=@harbor/api"],
      ["unit (shared)", "pnpm turbo run test --filter=@harbor/shared"],
      ["agent smoke", "pnpm --filter @harbor/web exec vitest run src/cart.test.ts"],
    ], 7),

  "python-postgres/mocks/machine/repo_health.md": (file) => health(file, "ledger-api"),
  "python-postgres/mocks/machine/config_prove.md": (file) => proven(file, "ledger-api", "3d9b7e14-6a0f-4c52-8b3e-9f1a2c4d5e60", [["unit", "pytest -q"], ["agent smoke", "pytest tests/test_health.py -x"]]),

  // The team's devcontainer names an image that no person approved, and two fields that the machine does not apply.
  "next-devcontainer-features/mocks/machine/repo_health.md": (file) => health(file, "storefront", { image: { base: teamDevcontainer.image, pendingBase: teamDevcontainer.image }, notes: teamDevcontainer.notApplied, activity: "needs_you" }),
  "next-devcontainer-features/mocks/machine/config_prove.md": (file) =>
    proven(file, "storefront", "c2f90b3e-71a8-4e5d-b6c4-0a9d8e7f1b25", [["lint", "npm run lint"], ["typecheck", "npm run typecheck"], ["unit", "npm test"], ["agent smoke", "npx vitest run lib/catalog.test.ts"]], 14, ".devcontainer/luna/Dockerfile"),

  // `checkLunaConfigText` gives this check for the fixture's luna.yaml: the key `path` is not one of a check.
  "repair/mocks/machine/repo_health.md": (file) =>
    health(file, "tally", {
      project: { name: "tally", prefix: null, active: true },
      settings: { source: "imported", rev: 1, importedAt: "2026-11-30T09:12:44.000Z" },
      file: { is: "same", check: { ...OK, unknownKeys: ["checks[1].path"] } },
      stop: {
        ticket: "LUNA-212",
        step: "toolchain",
        at: "2026-12-27T16:40:03.000Z",
        reason: "the repository runs on the machine's image: no sandbox.image.base, and no devcontainer image or approved Dockerfile on its default branch. toolchains node: the image has 24.11.1, the settings want 20",
        tail: "",
      },
      activity: "ready",
      runs: 4,
    }),
  "repair/mocks/machine/config_prove.md": (file) => proven(file, "tally", "a41f6c08-5d27-4b9e-8c13-7e2b0d9f3a56", [["lint", "npm run lint"], ["unit", "npx vitest run"], ["agent smoke", "npx vitest run test/tally.test.ts"]]),

  "blocked-image/mocks/machine/repo_health.md": (file) => health(file, "pennies"),
  "blocked-image/mocks/machine/config_prove.md": (file) => proofAnswer({ id: "1f7d3b60-a52c-4c8e-9e07-4d6b2a1c8f93", draft: true, ref: "luna/setup", commit: blocked.commit, configFrom: "text", state: "blocked", dockerfile: blocked.dockerfile }, markOf(file)),

  // A stand-in cannot be missing for one case. Each tool answers as a tool of a machine that is down.
  "no-machine/mocks/machine/repo_health.md": () => NO_MACHINE,
  "no-machine/mocks/machine/config_check.md": () => NO_MACHINE,
  "no-machine/mocks/machine/config_prove.md": () => NO_MACHINE,
};

const check = process.argv.includes("--check");
const stale = [];
for (const [file, answer] of Object.entries(answers)) {
  const text = `---\ntype: fixed\n${file.startsWith("no-machine/") ? "error: true\n" : ""}---\n\n${answer(file)}\n`;
  const path = join(HERE, file);
  if (!check) {
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, text);
  } else if (!existsSync(path) || readFileSync(path, "utf8") !== text) stale.push(file);
}
if (stale.length > 0) {
  console.error(`These answers differ from the machine's formatter. Write them again with this script:\n${stale.map((file) => `  ${file}`).join("\n")}`);
  process.exit(1);
}
console.log(check ? `${Object.keys(answers).length} answers: each is what the formatter says now` : `wrote ${Object.keys(answers).length} answers`);
