// The proof of a luna.yaml: every check it names, run once as a check container would run it, with its services beside it and its own
// egress list on top of the machine's. The setup stage proves the setup pack's proposal with it; `POST /repos/config/prove` proves the file a
// person (or the setup skill) wrote. What the egress proxy refused is collected by host, so the file can name the hosts a check needs.
// A draft (RFC 0019) is proven on a scope of its own: the policy of its text, the image and the container env of its commit, no project secret.
import type { ExecResult } from "@application/shared/ports/process.ts";
import type { SessionOptions } from "@application/shared/ports/sandbox.ts";
import { APP_ALIAS } from "@hardness/domain/e2e";
import { baseShaEnv, checkCommand, checkEnv } from "@hardness/domain/verify";
import { type LunaConfig, policyOf } from "@hardness/domain/projects";
import type { Policy } from "@hardness/domain/projects";
import type { AppDeps } from "@application/e2e/app-session.ts";
import type { EgressPolicy } from "@application/sandbox/egress-policy.ts";
import type { RepoImageSource } from "@application/sandbox/repo-image-source.ts";
import type { DraftImage, RepoImages } from "@application/sandbox/repo-images.ts";
import { boundSandbox, safe } from "@hardness/domain/shared";
import type { CheckSpec, MachinePolicy, ServiceSpec } from "@hardness/contracts";

/** The deps `openApp` starts the proof's app with: the file's bounded policy in place of the repo's, and the egress list of a check plus the file's bounded `sandbox.egress.allow`. */
export function proofAppDeps(base: AppDeps, file: LunaConfig, machinePolicy: MachinePolicy | undefined): AppDeps {
  const held = machinePolicy ? boundedProof(file, machinePolicy) : null;
  const policy = held ? held.policy : policyOf(file);
  const extra = held ? held.allow : (file.sandbox?.egress?.allow ?? []);
  const { egress } = base;
  return {
    ...base,
    policies: { for: async () => policy },
    ...(egress ? { egress: { for: async (request) => { const run = await egress.for(request); return { ...run, allow: [...new Set([...run.allow, ...extra])] }; } } } : {}),
  };
}

/** The policy a proof runs on: the file's own, its sandbox held within the machine's (cpu, memory, hosts), with the bounds attached so `sandboxSizeOf` sizes the proof's containers as it
 *  sizes a card's. The file may be a model's proposal; it widens nothing the owner's policy closed. `allow` is its bounded `sandbox.egress.allow`; `reasons` say what was dropped or capped. */
export function boundedProof(file: LunaConfig, machinePolicy: MachinePolicy): { policy: Policy; allow: string[]; reasons: string[] } {
  const base = policyOf(file);
  const { sandbox, bounds } = boundSandbox(base.factory.sandbox, machinePolicy);
  return { policy: { ...base, factory: { ...base.factory, sandbox }, bounds }, allow: sandbox.egress.allow, reasons: [...bounds.notes, ...bounds.egress, ...bounds.image] };
}

/** What every step of a draft's proof runs on, in place of the repository's stored settings and its default branch. A draft is untrusted: the
 *  rig gives its steps no project secret, the untrusted runtime, and a cache volume that only drafts of the repository mount (`DraftCache`). */
export interface ProofScope {
  /** The policy of the text under proof, its sandbox held within the machine's. */
  policy: Policy;
  /** The image of the devcontainer at the draft's commit, or of the text's own base. */
  image: string;
  /** The `containerEnv` of the devcontainer at the draft's commit. */
  containerEnv: Record<string, string>;
}

/** The scope of a draft. Its steps mount the volume of drafts (`DraftCache`). The split is also on whatever the machine's policy says
 *  (`cache.split_by_trust`): a step that asked for the repository's own volume would get the untrusted one, never the one that a trusted card reads. */
export function proofScope(file: LunaConfig, machinePolicy: MachinePolicy | undefined, image: Pick<ProofScope, "image" | "containerEnv">): ProofScope {
  const policy = machinePolicy ? boundedProof(file, machinePolicy).policy : policyOf(file);
  return { policy: policy.bounds ? { ...policy, bounds: { ...policy.bounds, splitCache: true } } : policy, image: image.image, containerEnv: image.containerEnv };
}

/** The cache volume of a repository's drafts, by checkout. It is neither the volume of the repository's cards nor the one of its untrusted tickets:
 *  a draft runs text that no person read, and what it writes in a cache is read by the next container that mounts the volume. */
export type DraftCache = (repoPath: string) => string;

/** What a draft's install and prepare steps read in place of the repository's own: the scope's policy, image and container env whatever repository is
 *  asked for, the egress list of that policy (none when the machine keeps no list), and the cache volume of drafts whatever trust a step names. */
export function scopedSteps(scope: ProofScope, egress: EgressPolicy | undefined, cache: DraftCache) {
  return {
    policies: { for: async (): Promise<Policy> => scope.policy },
    containerEnvOf: async (): Promise<Record<string, string>> => scope.containerEnv,
    repoImages: { ensure: async (): Promise<{ image: string }> => ({ image: scope.image }) },
    sandbox: { cacheVolumeFor: (repoPath: string): string => cache(repoPath) },
    ...(egress ? { egress } : {}),
  };
}

/** The deps `openApp` starts a draft's app with: the scope in place of the repository's settings and image, the draft's own install, the cache volume
 *  of drafts, and no store of secrets, so a start that names one cannot load it. */
export function scopedAppDeps(base: AppDeps, scope: ProofScope, steps: { egress?: EgressPolicy | undefined; install: AppDeps["install"]; cache: DraftCache }): AppDeps {
  const { secrets: _secrets, egress: _egress, ...rest } = base;
  return {
    ...rest,
    policies: { for: async () => scope.policy },
    imageFor: async () => scope.image,
    containerEnvOf: async () => scope.containerEnv,
    install: steps.install,
    sandbox: { ...base.sandbox, cacheVolumeFor: (repoPath) => steps.cache(repoPath) },
    ...(steps.egress ? { egress: steps.egress } : {}),
  };
}

/** What a draft reads of the repository: the devcontainer at its commit and that devcontainer's image. */
export interface DraftParts {
  source: Pick<RepoImageSource, "forCommit">;
  images: Pick<RepoImages, "ensureFrom">;
  /** Whether the machine knows the repository. A person approves an image only for a repository that it knows. Absent, every repository counts as known. */
  known?: (repoPath: string) => Promise<boolean>;
}

/** What a draft's checks ran in. A proof says it: a green proof on another image than the setup's is no proof of the setup. */
export interface ProofImage {
  /** Built from the devcontainer's Dockerfile, a base that the config or the devcontainer names, or the machine's own image. */
  kind: "dockerfile" | "base" | "machine";
  /** The same in a few words: "built from .devcontainer/Dockerfile", "the base python:3.11 (the devcontainer's image)", "the machine's image: no devcontainer applies at this commit". */
  from: string;
  /** What the machine does not apply of the devcontainer at the draft's commit, as that file's "not applied" lines. */
  notes: string[];
  /** What the image does not have of the config's `toolchains`. A ticket stops at its `toolchain` step for the same reason. */
  warnings: string[];
}

/** What a draft runs on, or why it does not run. */
export type DraftScope =
  /** `dockerfile` is the approved Dockerfile the image was built from, when it has one, and `dockerignore` its own ignore file, which the key covers; `notes` say what the machine does not apply of the devcontainer; `image` says what the checks run in. */
  | { ok: true; scope: ProofScope; bounds: string[]; notes: string[]; dockerfile: { path: string; key: string } | null; dockerignore?: string; image: ProofImage }
  /** The Dockerfile has no approval: nothing was built. */
  | { ok: false; why: "blocked"; dockerfile: { path: string; key: string }; dockerignore?: string }
  | { ok: false; why: "failed"; error: string };

/** The scope of a draft (RFC 0019): the image and the container env of the devcontainer at its commit, and the policy of the config under proof. The base is
 *  the config's own, held within the machine's policy. `ref` is what the person calls the draft: a branch, else its commit. */
export async function draftScopeOf(parts: DraftParts, draft: { repoPath: string; commit: string; ref?: string | undefined; config: LunaConfig; machinePolicy?: MachinePolicy | undefined; signal?: AbortSignal | undefined }): Promise<DraftScope> {
  const { repoPath, commit, config, machinePolicy, signal } = draft;
  const policy = machinePolicy ? boundedProof(config, machinePolicy).policy : policyOf(config);
  const from = await parts.source.forCommit(repoPath, commit, policy.factory.sandbox.image.base);
  const image = await parts.images.ensureFrom(repoPath, { base: from.base, dockerfile: from.dockerfile }, { ref: draft.ref ?? commit, toolchains: policy.toolchains, ...(signal ? { signal } : {}) });
  const ignored = from.dockerfile?.ignore !== undefined ? { dockerignore: from.dockerfile.ignore } : {};
  if (!image.ok && image.why === "dockerfile_pending") {
    // The approval is refused for a repository the machine does not know, and no list shows it: the draft would wait for nobody.
    if (parts.known && !(await parts.known(repoPath))) return { ok: false, why: "failed", error: `link the repository in Luna first (Machine → Projects): a person approves an image only for a repository that the machine knows. Then prove again: the Dockerfile ${image.dockerfile.path} needs that approval` };
    return { ok: false, why: "blocked", dockerfile: image.dockerfile, ...ignored };
  }
  if (!image.ok) return { ok: false, why: "failed", error: noImage(image) };
  // As `ensureFrom` chose: a named base wins over a Dockerfile, and with neither the machine's image runs.
  const words = (text: string): string => safe(text).slice(0, 255);
  const ran: Pick<ProofImage, "kind" | "from"> = from.base
    ? { kind: "base", from: `the base ${words(from.base)} (${from.origin === "devcontainer" ? "the devcontainer's image" : "sandbox.image.base of the config"})` }
    : from.dockerfile
      ? { kind: "dockerfile", from: `built from ${words(from.dockerfile.path)}` }
      : { kind: "machine", from: "the machine's image: no devcontainer applies at this commit" };
  return {
    ok: true,
    scope: proofScope(config, machinePolicy, { image: image.image, containerEnv: from.containerEnv }),
    bounds: from.bounds,
    notes: from.notes,
    dockerfile: from.dockerfile ? { path: from.dockerfile.path, key: from.dockerfile.key } : null,
    ...ignored,
    image: { ...ran, notes: from.notes, warnings: image.warnings ?? [] },
  };
}

/** Why a draft has no image to run on, for the person who reads it. */
function noImage(image: Exclude<DraftImage, { ok: true } | { why: "dockerfile_pending" }>): string {
  if (image.why === "base_pending") return `the draft's base image ${image.base} has no approval for this repository. A person approves a base once the repository's settings or its default branch name it. Before the merge, build from a Dockerfile in the devcontainer: a person approves its key`;
  if (image.why === "refused") return `the draft's image cannot run a stage: ${image.reason}`;
  return `the draft's image did not build: ${image.reason}`;
}

const MINUTE = 60_000;
/** The whole proof shares verifying's budget. */
export const PROOF_TIMEOUT_MS = 30 * MINUTE;
/** The name of the check a proof's `smoke` command runs as. */
export const SMOKE_CHECK = "agent smoke";
const SMOKE_TIMEOUT_MS = 2 * MINUTE;
const TAIL_LINES = 60;
const REFUSED_MAX = 30;

export interface ProofReport {
  name: string;
  cmd: string;
  ok: boolean;
  tail: string;
}

type ProofRun = (
  command: string,
  args: string[],
  options: { env?: NodeJS.ProcessEnv; cwd?: string; signal?: AbortSignal; timeoutMs?: number; services?: Record<string, ServiceSpec>; repoPath?: string; egressAllow?: readonly string[]; trust?: "trusted" | "untrusted" },
) => Promise<ExecResult & { blocked?: Array<{ host: string; port: number; reason: string }> }>;

/** Runs one check of a proof. An exec that can open a session (the docker one) starts one network, one proxy and one set of services for all of
 *  a proof's checks; any other runs each check with its own. */
export type ProofExec = ProofRun & { session?: (options: SessionOptions) => Promise<{ exec: ProofRun; close(): Promise<void> }> };

/** The app start (`verify.e2e.start`) proven: the app started from the file's command in its own container, with the file's services and
 *  egress list, and answered its ready path, exactly as the browser run starts it; then it was stopped. */
export interface AppProof {
  ok: boolean;
  /** How long it took to answer, or to fail. */
  seconds: number;
  /** Why it did not answer (it exited, it timed out, the seed failed, a secret is missing), when it did not. */
  reason?: string;
  /** The secrets the app start and its seed name, when a draft did not start the app for them: a draft holds no project secret. */
  needsSecrets?: string[];
  /** The app's last log lines, flattened, when it did not answer. */
  logTail?: string;
  /** What its proxy refused, as `host:port`. */
  refused: string[];
}

/** Where a proof runs: never in the person's own checkout, which a check's install would fill with another platform's binaries. */
export interface ProofRig {
  /** The repository's proof clone, made as a card's workspace is and kept between proofs, put at `commit` (the default branch's head when absent).
   *  One proof works in it at a time: the next waits for `close`, or until `signal` aborts. `draft` names the clone of drafts, so what a draft's
   *  commands leave in a folder is never what a proof of the stored settings runs on. */
  workspace(repoPath: string, at?: { commit?: string; draft?: boolean }, signal?: AbortSignal): Promise<{ path: string; /** The clone's HEAD: a proof has no card, so every check gets it as the commit its change starts from (`LUNA_BASE_SHA`). */ head?: string; close(): Promise<void> }>;
  /** Starts the app the file names in that clone and stops it once it answered. With a `scope`, on it and with no secret. */
  app(input: { repoPath: string; workspace: string; config: LunaConfig; signal: AbortSignal; scope?: ProofScope }): Promise<AppProof>;
  /** What runs a draft's checks: the install, the prepare lines and each check on the scope's policy, image and container env, with no project secret. */
  scoped?(scope: ProofScope): ProofExec;
}

export interface Proof {
  proof: ProofReport[];
  /** The app start, when the file names one and the proof had a rig to start it with; null when there is nothing to start. */
  app: AppProof | null;
  /** The whole run, for the transcript. */
  log: string;
  /** Hosts a check or the app tried to reach that no list names (`host:port`), first seen first: what `sandbox.egress.allow` may need. */
  refused: string[];
  /** What the machine's sandbox policy capped or dropped in the file's `sandbox` section, and what it refused of a draft's devcontainer, as sentences; empty when it held. */
  bounds?: string[];
}

const tailOf = (text: string): string => text.trimEnd().split("\n").slice(-TAIL_LINES).join("\n");

/** What a proof runs of a config: every check, or the ones `checks` names (in the config's order), then the `smoke` command as one more check, from
 *  the root, with two minutes. `app` says whether the app start is proven: with every check, and with a subset only when it names `luna-app`, the
 *  name the machine keeps for the app (no check has it). `unknown` lists the names the config does not have. */
export function proofChecksOf(config: LunaConfig, selection: { checks?: readonly string[] | undefined; smoke?: string | undefined }): { ok: true; checks: Array<{ check: CheckSpec; timeoutMs?: number }>; app: boolean } | { ok: false; unknown: string[] } {
  const all = config.checks ?? [];
  const starts = !!config.verify?.e2e?.start?.command;
  const unknown = (selection.checks ?? []).filter((name) => (name === APP_ALIAS ? !starts : !all.some((check) => check.name === name)));
  if (unknown.length > 0) return { ok: false, unknown };
  const chosen = selection.checks ? all.filter((check) => selection.checks!.includes(check.name)) : all;
  return { ok: true, checks: [...chosen.map((check) => ({ check })), ...(selection.smoke ? [{ check: { name: SMOKE_CHECK, run: selection.smoke }, timeoutMs: SMOKE_TIMEOUT_MS }] : [])], app: starts && (selection.checks?.includes(APP_ALIAS) ?? true) };
}

export interface ProveOptions {
  exec: ProofExec;
  repoPath: string;
  signal: AbortSignal;
  env?: NodeJS.ProcessEnv;
  stage: string;
  timeoutMs?: number;
  rig?: ProofRig;
  machinePolicy?: MachinePolicy;
  /** The commit the clone is put at; absent, the default branch's head. */
  commit?: string;
  /** A draft: every step runs on this scope, through the rig. Absent, the repository's stored settings and its default branch decide, as before. */
  scope?: ProofScope;
  /** The checks to run, by name; absent, every check and the app start. A list starts the app only when it names `luna-app`. */
  checks?: readonly string[];
  /** One more check, named `agent smoke`: the command an agent types for one test. */
  smoke?: string;
  /** More lines for the proof's `bounds`: what the machine's policy refused of a draft's devcontainer. */
  bounds?: readonly string[];
  /** Told of each check as it ends. */
  onReport?: (report: ProofReport) => void;
}

/** Proves `config` against `repoPath`: in the repository's proof clone when a rig is given (always, outside tests), every check once, then the app start
 *  (`proofChecksOf` says which checks, and whether the app). */
export async function proveConfig(config: LunaConfig, options: ProveOptions): Promise<Proof> {
  const proof: ProofReport[] = [];
  const log: string[] = [];
  const refused: string[] = [];
  const budget = options.timeoutMs ?? PROOF_TIMEOUT_MS;
  const { scope } = options;
  const selected = proofChecksOf(config, options);
  if (!selected.ok) throw new Error(`the config has no check named ${selected.unknown.join(", ")}`);
  // A draft runs on the stored settings by no path: without a rig that scopes its steps, it does not run.
  if (scope && !options.rig?.scoped) throw new Error("this machine cannot prove a draft: its proof rig runs no scope");
  const run: ProofExec = scope ? options.rig!.scoped!(scope) : options.exec;
  const trust = scope ? { trust: "untrusted" as const } : {};
  // The file may be a model's proposal: its egress list is held within the machine's policy before any check gets it.
  const held = options.machinePolicy ? boundedProof(config, options.machinePolicy) : null;
  const allow = held ? held.allow : (config.sandbox?.egress?.allow ?? []);
  const note = (host: string, port: number) => {
    const at = `${host}:${port}`;
    if (!refused.includes(at) && refused.length < REFUSED_MAX) refused.push(at);
  };
  const space = options.rig ? await options.rig.workspace(options.repoPath, { ...(options.commit ? { commit: options.commit } : {}), ...(scope ? { draft: true } : {}) }, options.signal) : null;
  // From here: the clone is shared, and the wait for another proof of it can be as long as that proof's whole budget.
  const deadline = Date.now() + budget;
  const cwd = space?.path ?? options.repoPath;
  let app: AppProof | null = null;
  let session: Awaited<ReturnType<NonNullable<ProofExec["session"]>>> | null = null;
  try {
    // One network, one proxy and one set of services for every check. When they do not start, each check says why, as when each started its own.
    let one: ProofRun = run;
    if (run.session && selected.checks.length > 0) {
      try {
        session = await run.session({ cwd, repoPath: options.repoPath, services: config.services ?? {}, ...(allow.length ? { egressAllow: allow } : {}), ...trust });
        one = session.exec;
      } catch (error) {
        one = async () => { throw error; };
      }
    }
    for (const { check, timeoutMs } of selected.checks) {
      const { name, cmd, argv } = checkCommand(check);
      const remaining = deadline - Date.now();
      let result: Awaited<ReturnType<ProofRun>>;
      try {
        result =
          remaining <= 0
            ? { code: 1, stdout: "", stderr: `skipped: the ${Math.round(budget / MINUTE)} minute proof budget ran out` }
            : await one(argv[0]!, argv.slice(1), {
                cwd,
                signal: options.signal,
                timeoutMs: Math.min(remaining, timeoutMs ?? remaining),
                env: checkEnv(process.env, { ...options.env, ...baseShaEnv(space?.head), HARDNESS_STAGE: options.stage }),
                services: config.services ?? {},
                repoPath: options.repoPath,
                ...(allow.length ? { egressAllow: allow } : {}),
                ...trust,
              });
      } catch (error) {
        // The install before a check (or a missing secret) is the check's failure, not the proof's: the rest still runs.
        result = { code: 1, stdout: "", stderr: error instanceof Error ? error.message : String(error) };
      }
      if (options.signal.aborted) break;
      const output = `${result.stdout}${result.stderr ? `\n${result.stderr}` : ""}`;
      log.push(`$ ${cmd}\n(exit ${result.code})\n${output}\n`);
      const report = { name, cmd, ok: result.code === 0, tail: tailOf(output) };
      proof.push(report);
      options.onReport?.(report);
      // Only a name no list holds is the file's to add; an address or a private one is never allowed by name.
      for (const row of ("blocked" in result ? result.blocked : undefined) ?? []) if (row.reason === "not_listed") note(row.host, row.port);
    }
    // The app starts its own network and services: the checks' go first.
    await session?.close().catch(() => {});
    session = null;
    if (space && options.rig && selected.app && config.verify?.e2e?.start?.command && !options.signal.aborted) {
      // A draft holds no project secret: an app start (or its seed) that names one is not started, and the proof says which.
      const e2e = scope?.policy.factory.verify.e2e;
      const needs = e2e ? [...new Set([...e2e.start.secrets, ...e2e.seed.secrets])] : [];
      app =
        needs.length > 0
          ? { ok: false, seconds: 0, reason: `a draft proof holds no project secret, and the app start names ${needs.join(", ")}: the app was not started`, needsSecrets: needs, refused: [] }
          : await options.rig.app({ repoPath: options.repoPath, workspace: space.path, config, signal: options.signal, ...(scope ? { scope } : {}) }).catch((error: unknown) => ({ ok: false, seconds: 0, reason: error instanceof Error ? error.message : String(error), refused: [] }));
      log.push(`$ app start: ${config.verify.e2e.start.command}\n(${app.ok ? `answered in ${app.seconds} s` : `did not answer: ${app.reason ?? "unknown"}`})\n${app.logTail ?? ""}\n`);
      for (const at of app.refused) {
        const colon = at.lastIndexOf(":");
        note(at.slice(0, colon), Number(at.slice(colon + 1)));
      }
    }
  } finally {
    await session?.close().catch(() => {});
    await space?.close().catch(() => {});
  }
  const bounds = [...(held ? held.reasons : []), ...(options.bounds ?? [])];
  return { proof, app, log: log.join("\n") || "no checks proposed\n", refused, ...(held || bounds.length > 0 ? { bounds } : {}) };
}

/** The refused hosts as the names `sandbox.egress.allow` takes: a 443 is the default and left off, any other port kept. */
export function allowEntriesOf(refused: readonly string[]): string[] {
  return [...new Set(refused.map((at) => (at.endsWith(":443") ? at.slice(0, -4) : at)))];
}
