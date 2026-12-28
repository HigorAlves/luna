// Proofs on demand (`POST /repos/config/prove`): a config is checked, then every check it names runs once in the sandbox, as the setup stage
// proves a proposal. With no ref, no text and no smoke command, the config is the repository's settings in the machine (never its luna.yaml), on
// the default branch. With one of them it is a draft (RFC 0019): the text of the request, else `luna.yaml` at the commit, else the settings, proven
// at that commit on the config's own policy and the commit's own devcontainer, with no project secret. A proof can take as long as a check suite,
// longer than an HTTP request should stay open, so it is a job: started, then read by id. Jobs live in memory; a restart forgets them, and the caller starts again.
import { randomUUID } from "node:crypto";
import { stat } from "node:fs/promises";
import { isAbsolute, resolve } from "node:path";

import type { LunaConfig, MachinePolicy } from "@hardness/contracts";

import type { GitPort } from "@application/shared/ports/git.ts";
import { APP_ALIAS } from "@hardness/domain/e2e";
import { CONFIG_FILE, type ConfigCheck, PolicyParseError, checkLunaConfigText, renderLunaConfig, validateLunaConfig } from "@hardness/domain/projects";
import { ProjectSettings, valuesOfText } from "./project-settings.ts";
import { type DraftParts, type Proof, type ProofExec, type ProofImage, type ProofReport, type ProofRig, type ProofScope, SMOKE_CHECK, allowEntriesOf, draftScopeOf, proofChecksOf, proveConfig } from "./config-proof.ts";

const JOBS_KEPT = 20;
/** As the machine reads the file anywhere. */
const CONFIG_MAX_BYTES = 256 * 1024;
/** How long `changed` waits when its caller names no time. */
const CHANGE_WAIT_MS = 4 * 60_000;

/** What a proof is asked for. `ref` (a branch or a commit of the checkout), `text` (the config under proof) and `smoke` (a command) are the
 *  caller's own words: each makes the proof a draft, which runs with no project secret, away from the clone and the cache of the trusted proof. */
export interface ProofRequest {
  repoPath: string;
  ref?: string | undefined;
  text?: string | undefined;
  /** The checks to run, by name; absent, every check and the app start. `luna-app` in the list names the app start. */
  checks?: string[] | undefined;
  /** One more check, named `agent smoke`: the command an agent types for one test. */
  smoke?: string | undefined;
}

interface JobFacts {
  id: string;
  repoPath: string;
  startedAt: string;
  /** A proof of a commit, a text or a command the caller named, not of the stored settings on the default branch. */
  draft: boolean;
  /** The ref the request named. */
  ref?: string;
  /** The commit a draft is proven at. */
  commit?: string;
  /** Where the config under proof came from: the `text` of the request, `luna.yaml` at the draft's commit (`file`), or the settings in the machine. */
  configFrom: "text" | "file" | "settings";
  /** What a draft's checks run in, once its image is ready: a draft that names no image of its own runs in the machine's, and says so. */
  image?: ProofImage;
}

export type ProofJob =
  | (JobFacts & { state: "running"; /** The checks that ended so far. */ reports: ProofReport[] })
  /** The draft's Dockerfile has no approval: nothing was built and no check ran. The caller starts the proof again after the approval. */
  | (JobFacts & { state: "blocked"; finishedAt: string; dockerfile: { path: string; key: string } })
  | (JobFacts & { state: "done"; finishedAt: string; check: ConfigCheck; proof: Proof | null; suggestedAllow: string[] })
  | (JobFacts & { state: "failed"; finishedAt: string; error: string });

type Settings = Pick<ProjectSettings, "forCheckout" | "importProblem" | "legacyOnly">;
/** What a request resolves to before anything runs: the config to prove, or how the job ends without a proof. */
type Planned = { config: LunaConfig; check: ConfigCheck } | { ended: { state: "done"; check: ConfigCheck; proof: null; suggestedAllow: string[] } | { state: "failed"; error: string } };
type Plan = Planned & { from: JobFacts["configFrom"] };

export class ConfigProofs {
  private readonly jobs = new Map<string, ProofJob>();
  /** What tells one request from another, by job: the commit, the text and the checks asked for. */
  private readonly asked = new Map<string, string>();
  private readonly waiters = new Map<string, Set<() => void>>();

  constructor(
    private readonly deps: {
      exec: ProofExec;
      /** Where the proof runs and how the app start is proven: the repository's proof clone, never the checkout. */
      rig: ProofRig;
      gitIdentity: (repoPath: string) => Promise<{ name: string; email: string } | null>;
      /** The owner's sandbox policy: the file's egress list is held within it. */
      machinePolicy?: MachinePolicy;
      /** Where the repository's settings are; absent, a store of its own (the checkout's luna.yaml imported once). */
      settings?: Settings;
      /** What a draft reads: the commit its ref names, `luna.yaml` at it, the devcontainer at it and that devcontainer's image. Absent, a draft is refused. */
      draft?: DraftParts & { git: Pick<GitPort, "commitOf" | "defaultBranchCommit" | "blobAt"> };
      /** Told when a job is blocked: a draft's Dockerfile waits for a person on the repository's row. */
      onBlocked?: () => void;
      now?: () => Date;
    },
  ) {
    this.settings = deps.settings ?? new ProjectSettings();
  }

  private readonly settings: Settings;

  /**
   * Starts a proof. A path that is not an absolute directory, a ref the checkout does not have and a check the config does not name are refused at
   * once (`ConfigProofError`). One proof runs for a repository at a time: the same request (repository, commit, text and checks) reads the running
   * job, and any other is refused with it (`ConfigProofBusyError`). With `limits.running`, no more proofs than that run at one time on the machine:
   * the next one is refused with those that run (`ConfigProofLimitError`).
   */
  async start(request: ProofRequest, limits: { running?: number } = {}): Promise<ProofJob> {
    const { ref, text } = request;
    if (!isAbsolute(request.repoPath)) throw new ConfigProofError("repoPath must be an absolute path to the repository checkout");
    // One spelling of the path: an approval and a draft that waits are kept by it.
    const repoPath = resolve(request.repoPath);
    const info = await stat(repoPath).catch(() => null);
    if (!info?.isDirectory()) throw new ConfigProofError(`${repoPath} is not a directory the machine can see (in compose, repositories live under LUNA_REPOS_DIR, ~/Developer by default)`);
    // A command of the caller's runs like a text of the caller's: never with the trusted executor, in the trusted clone, where the app start loads the project's secrets.
    const draft = ref !== undefined || text !== undefined || request.smoke !== undefined;
    const commit = draft ? await this.commitOf(repoPath, ref) : undefined;
    const { from, ...plan } = await this.plan(repoPath, commit, text);
    if ("config" in plan) {
      const selected = proofChecksOf(plan.config, request);
      if (!selected.ok) throw new ConfigProofError(`the config has no check named ${selected.unknown.join(", ")} (it has: ${checkNamesOf(plan.config).join(", ") || "none"})`);
      // Two rows of one name: nobody could tell the config's check from the command of the request.
      if (request.smoke !== undefined && (plan.config.checks ?? []).some((check) => check.name === SMOKE_CHECK)) throw new ConfigProofError(`the config has a check named "${SMOKE_CHECK}", the name that the \`smoke\` command runs as: rename that check, or leave \`smoke\` out`);
    }
    const asks = JSON.stringify([commit ?? null, text ?? null, request.checks ?? null, request.smoke ?? null]);
    // From here to `keep` nothing waits, so two requests never both find the repository free.
    const all = [...this.jobs.values()].filter((j) => j.state === "running");
    const running = all.find((j) => j.repoPath === repoPath);
    if (running && this.asked.get(running.id) === asks) return running;
    if (running) throw new ConfigProofBusyError(running);
    const facts: JobFacts = { id: randomUUID(), repoPath, startedAt: this.now().toISOString(), draft, ...(ref !== undefined ? { ref } : {}), ...(commit ? { commit } : {}), configFrom: from };
    if ("ended" in plan) return this.keep({ ...facts, finishedAt: this.now().toISOString(), ...plan.ended });
    if (limits.running !== undefined && all.length >= limits.running) throw new ConfigProofLimitError(all);
    const job = this.keep({ ...facts, state: "running", reports: [] });
    this.asked.set(job.id, asks);
    void this.run(facts, plan, request).then(
      (done) => this.keep(done),
      (error: unknown) => this.keep({ ...facts, state: "failed", finishedAt: this.now().toISOString(), error: error instanceof Error ? error.message : String(error) }),
    );
    return job;
  }

  get(id: string): ProofJob | null {
    return this.jobs.get(id) ?? null;
  }

  /**
   * The job once it changed: a check ended, or the job did. Answers at once for a job that is not running, and for one that holds more reports than
   * the `seen` its caller read. Else it waits for the next change, `waitMs` at most (four minutes when absent), and answers the job as it is then;
   * the same when `signal` aborts. Null for an id the machine does not have.
   */
  changed(id: string, options: { seen?: number; signal?: AbortSignal; waitMs?: number } = {}): Promise<ProofJob | null> {
    const job = this.jobs.get(id);
    if (!job) return Promise.resolve(null);
    if (job.state !== "running" || (options.seen !== undefined && job.reports.length > options.seen) || options.signal?.aborted) return Promise.resolve(job);
    return new Promise((resolve) => {
      const waiting = this.waiters.get(id) ?? new Set();
      this.waiters.set(id, waiting);
      const answer = () => {
        clearTimeout(timer);
        options.signal?.removeEventListener("abort", answer);
        waiting.delete(answer);
        if (waiting.size === 0 && this.waiters.get(id) === waiting) this.waiters.delete(id);
        resolve(this.jobs.get(id) ?? job);
      };
      const timer = setTimeout(answer, options.waitMs ?? CHANGE_WAIT_MS);
      // A waiting caller does not keep the machine from stopping.
      timer.unref?.();
      options.signal?.addEventListener("abort", answer, { once: true });
      waiting.add(answer);
    });
  }

  /** The commit a draft is proven at: what its ref names in the checkout, else the default branch's. */
  private async commitOf(repoPath: string, ref: string | undefined): Promise<string> {
    const git = this.deps.draft?.git;
    if (!git) throw new ConfigProofError("this machine cannot prove a draft: it builds no repository image (agents are off, or there is no sandbox)");
    if (ref !== undefined) {
      const commit = await git.commitOf(repoPath, ref);
      if (!commit) throw new ConfigProofError(`${ref} is not a branch or a commit of ${repoPath}`);
      return commit;
    }
    const head = await git.defaultBranchCommit(repoPath);
    if (!head) throw new ConfigProofError(`${repoPath} has no default branch (origin/HEAD, main or master): name the ref to prove the text at`);
    return head.commit;
  }

  /** The config of a request: its text, else `luna.yaml` at a draft's commit, else the repository's settings in the machine. */
  private async plan(repoPath: string, commit: string | undefined, text: string | undefined): Promise<Plan> {
    if (text !== undefined) return { ...planOfText(text), from: "text" };
    if (commit) {
      const file = await this.deps.draft!.git.blobAt(repoPath, commit, CONFIG_FILE, CONFIG_MAX_BYTES);
      if (file.kind === "file") return { ...planOfText(file.text), from: "file" };
      if (file.kind !== "absent") return { from: "file", ended: { state: "failed", error: `${CONFIG_FILE} at ${commit.slice(0, 7)} is not a regular file of at most 256 KB` } };
    }
    return { ...(await this.planOfSettings(repoPath)), from: "settings" };
  }

  private async planOfSettings(repoPath: string): Promise<Planned> {
    const { row } = await this.settings.forCheckout(repoPath);
    // A file that did not load was not imported: it is not run, and the check says why, as before.
    const problem = row ? null : await this.settings.importProblem(repoPath);
    if (problem) return { ended: { state: "done", check: { ok: false, problems: [problem], warnings: [], unknownKeys: [] }, proof: null, suggestedAllow: [] } };
    if (!row || (await this.settings.legacyOnly(repoPath))) return { ended: { state: "failed", error: "this repository has no settings in the machine yet (set them in Luna, or approve its setup), then prove them" } };
    const check = checkLunaConfigText(renderLunaConfig(row.values as LunaConfig));
    // Settings the machine cannot read any more are not run: the check says why.
    if (!check.ok) return { ended: { state: "done", check, proof: null, suggestedAllow: [] } };
    return { config: validateLunaConfig(row.values), check };
  }

  private async run(started: JobFacts, plan: { config: LunaConfig; check: ConfigCheck }, request: ProofRequest): Promise<ProofJob> {
    const { config, check } = plan;
    let facts = started;
    const finished = () => this.now().toISOString();
    const identity = await this.deps.gitIdentity(facts.repoPath).catch(() => null);
    const env = identity ? { GIT_AUTHOR_NAME: identity.name, GIT_AUTHOR_EMAIL: identity.email, GIT_COMMITTER_NAME: identity.name, GIT_COMMITTER_EMAIL: identity.email } : {};
    let scope: ProofScope | undefined;
    let bounds: string[] = [];
    if (facts.draft) {
      // The image and the container env of the draft's own commit; the base is the text's own, held within the machine's policy.
      const drafted = await draftScopeOf(this.deps.draft!, { repoPath: facts.repoPath, commit: facts.commit!, ref: facts.ref, config, machinePolicy: this.deps.machinePolicy });
      if (!drafted.ok && drafted.why === "blocked") {
        this.deps.onBlocked?.();
        return { ...facts, state: "blocked", finishedAt: finished(), dockerfile: drafted.dockerfile };
      }
      if (!drafted.ok) return { ...facts, state: "failed", finishedAt: finished(), error: drafted.error };
      scope = drafted.scope;
      bounds = drafted.bounds;
      // From here the job says what its checks run in: a green proof on an image that the setup did not mean is read as what it is.
      facts = { ...facts, image: drafted.image };
    }
    const reports: ProofReport[] = [];
    const proof = await proveConfig(config, {
      exec: this.deps.exec,
      rig: this.deps.rig,
      repoPath: facts.repoPath,
      signal: new AbortController().signal,
      env,
      stage: "setup",
      ...(this.deps.machinePolicy ? { machinePolicy: this.deps.machinePolicy } : {}),
      ...(facts.commit ? { commit: facts.commit } : {}),
      ...(scope ? { scope, bounds } : {}),
      ...(request.checks ? { checks: request.checks } : {}),
      ...(request.smoke ? { smoke: request.smoke } : {}),
      onReport: (report) => {
        reports.push(report);
        this.keep({ ...facts, state: "running", reports: [...reports] });
      },
    });
    return { ...facts, state: "done", finishedAt: finished(), check, proof, suggestedAllow: allowEntriesOf(proof.refused) };
  }

  /** Keeps the job as it is now, and wakes whoever waits for its next change. Of the jobs past the number kept, the oldest that ended go. A job that
   *  runs is never forgotten: its repository would look free, and a second proof would start in its clone. */
  private keep<J extends ProofJob>(job: J): J {
    this.jobs.set(job.id, job);
    if (job.state !== "running") this.asked.delete(job.id);
    for (const [id, old] of this.jobs) {
      if (this.jobs.size <= JOBS_KEPT) break;
      if (old.state === "running" || id === job.id) continue;
      this.jobs.delete(id);
      this.asked.delete(id);
    }
    for (const wake of [...(this.waiters.get(job.id) ?? [])]) wake();
    return job;
  }

  private now(): Date {
    return this.deps.now?.() ?? new Date();
  }
}

/** What `checks` may name of a config: its checks, and `luna-app` when it names an app start. */
const checkNamesOf = (config: LunaConfig): string[] => [...(config.checks ?? []).map((check) => check.name), ...(config.verify?.e2e?.start?.command ? [APP_ALIAS] : [])];

/** A config's text as a plan: checked as `POST /repos/config/check` checks it, and not run when it does not load. */
function planOfText(text: string): Planned {
  const check = checkLunaConfigText(text);
  if (!check.ok) return { ended: { state: "done", check, proof: null, suggestedAllow: [] } };
  try {
    return { config: validateLunaConfig(valuesOfText(text)), check };
  } catch (error) {
    if (!(error instanceof PolicyParseError)) throw error;
    // A rule past the schema (an engine its pack does not allow): the check's own list did not hold it.
    return { ended: { state: "done", check: { ...check, ok: false, problems: [error.message] }, proof: null, suggestedAllow: [] } };
  }
}

export class ConfigProofError extends Error {}

/** As many proofs run on the machine as the caller's limit allows. `jobs` are those that run. */
export class ConfigProofLimitError extends Error {
  constructor(readonly jobs: ProofJob[]) {
    super(`${jobs.length} proofs run on this machine now (jobs ${jobs.map((job) => job.id).join(", ")}): start this one when one of them ends`);
    this.name = "ConfigProofLimitError";
  }
}

/** Another proof runs for the repository: one runs at a time. `job` is the one that runs. */
export class ConfigProofBusyError extends Error {
  constructor(readonly job: ProofJob) {
    super(`another proof runs for this repository (job ${job.id}): read it, or start this one when it ends`);
    this.name = "ConfigProofBusyError";
  }
}
