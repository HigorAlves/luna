// The setup stage: the setup pack reads the repo checkout and proposes its luna.yaml and its devcontainer (RFC 0019). The machine commits the
// proposal on a branch of its own, proves that commit as a draft (every proposed check once, with the proposed services beside it, in the
// image of the devcontainer at that commit) and hands the texts and the proof to the awaiting_setup gate. Every proposal is a draft, with a
// devcontainer or with luna.yaml alone: a model wrote its text, so it never runs on the repository's stored settings and never loads a secret.
// Nothing builds before a person approves the Dockerfile's exact hash: a proposal whose Dockerfile has none reaches the gate unproven, and the
// approval of that gate runs this stage again on the same proposal, without the pack. The final approval saves the settings and opens the pull
// request (`setup-branch.ts`).
import { mkdir, writeFile } from "node:fs/promises";
import { join } from "node:path";

import { type MachinePolicy, SetupDevcontainer } from "@hardness/contracts";

import type { GitPort } from "@application/shared/ports/git.ts";
import { safe } from "@hardness/domain/shared";
import { type LunaConfig, renderLunaConfig, validateLunaConfig } from "@hardness/domain/projects";
import { setupDevcontainerProblem, setupDockerfileMismatch } from "@hardness/domain/sandbox";
import type { ApprovalRow } from "@hardness/domain/tasks";
import { type DraftParts, type Proof, type ProofExec, type ProofRig, allowEntriesOf, draftScopeOf, proveConfig } from "@application/projects/config-proof.ts";
import { valuesOfText } from "@application/projects/project-settings.ts";
import type { StageContext, StageResult, StageRunner } from "@application/shared/ports.ts";
import { noIdentityDetail } from "@application/verify/env-broken.ts";
import { type SetupCommit, type SetupTarget, setupFiles } from "../setup-branch.ts";

export { PROOF_TIMEOUT_MS, type ProofReport } from "@application/projects/config-proof.ts";

export interface SetupDeps {
  /** Runs the setup pack over the checkout. */
  runPack: (context: StageContext) => Promise<StageResult>;
  /** Where the proof runs (the repository's proof clone of drafts), what runs a draft's checks and how the app start is proven. */
  rig?: ProofRig;
  /** The owner's sandbox policy: the proposal's egress list is held within it. */
  machinePolicy?: MachinePolicy;
  stateDir: string;
  /** The git port: the identity the proof runs under, and the commit is made as. */
  git: Pick<GitPort, "gitIdentity">;
  /** What every proposal is proven with: its commit on the machine's own branch (`commitSetup`), and the image of the devcontainer at that commit. */
  draft: DraftParts & { commit: (target: SetupTarget) => Promise<Pick<SetupCommit, "branch" | "commit" | "shown">> };
}

/** A proposal runs as a draft only: `proveConfig` takes this for the proof of stored settings, which the stage never asks for. */
const noStoredRun: ProofExec = async () => {
  throw new Error("a setup's proposal runs as a draft only: never on the repository's stored settings");
};

/** What the stage proves: the pack's answer, or the proposal of the gate that waited for its Dockerfile. */
interface Proposal {
  summary: string;
  /** The pack's own notes: the machine adds its own after the proof. */
  notes: string[];
  config: LunaConfig;
  /** The config as the gate shows it and the approval saves it. */
  text: string;
  devcontainer: SetupDevcontainer | null;
}

const isRecord = (value: unknown): value is Record<string, unknown> => value !== null && typeof value === "object" && !Array.isArray(value);
const strings = (value: unknown): string[] => (Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : []);

const answerOf = (detail: Record<string, unknown> | undefined): Record<string, unknown> | undefined => {
  const answer = detail?.answer;
  return answer && typeof answer === "object" ? (answer as Record<string, unknown>) : undefined;
};

/** The payload of the setup gate that waited for its Dockerfile, once a person approved that gate; null for any other last answer (a gate sent back
 *  runs the pack again with the person's note). The context gate and the dedup gate are `awaiting_setup` too, and carry no config. */
function approvedWhileBlocked(approvals: readonly ApprovalRow[]): Record<string, unknown> | null {
  const last = approvals.filter((gate) => gate.kind === "awaiting_setup" && typeof gate.requested.config === "string").at(-1);
  return last?.decision === "approved" && isRecord(last.requested.blocked) ? last.requested : null;
}

/** The devcontainer of a proposal as the answer's schema has it; throws naming what is wrong. */
function devcontainerOf(proposed: unknown): SetupDevcontainer | null {
  if (proposed === undefined || proposed === null) return null;
  const parsed = SetupDevcontainer.safeParse(isRecord(proposed) ? { dir: proposed.dir, json: proposed.json, dockerfile: proposed.dockerfile, ...(proposed.dockerignore !== undefined ? { dockerignore: proposed.dockerignore } : {}) } : proposed);
  if (!parsed.success) throw new Error(parsed.error.issues.map((issue) => `${issue.path.join(".") || "devcontainer"}: ${issue.message}`).join("; "));
  const problem = setupDevcontainerProblem(parsed.data);
  if (problem) throw new Error(problem);
  return parsed.data;
}

export function setupRunner(deps: SetupDeps): StageRunner {
  const resolveIdentity = deps.git.gitIdentity;
  return async (context) => {
    const { task, signal } = context;
    if (!task.repoPath) return { outcome: "fail", detail: { error: "the task has no repoPath; setup reads a repo checkout" } };
    const repoPath = task.repoPath;
    // Every proposal is committed as the person, and a check that commits would fail as nobody. With no identity git cannot make the commit: the
    // stage stops before the pack runs.
    const identity = await resolveIdentity(repoPath);
    if (!identity) return { outcome: "escalated", detail: noIdentityDetail(repoPath) };
    const identityEnv = { GIT_AUTHOR_NAME: identity.name, GIT_AUTHOR_EMAIL: identity.email, GIT_COMMITTER_NAME: identity.name, GIT_COMMITTER_EMAIL: identity.email };
    // The gate waited for its Dockerfile and a person approved it: the proposal that they read is proven now. The pack does not run again.
    const waited = approvedWhileBlocked(context.approvals);
    const pack: StageResult = waited ? { outcome: "pass" } : await deps.runPack(context);
    if (pack.outcome !== "pass") return pack;
    const answer = waited ?? answerOf(pack.detail);
    if (!waited && answer?.kind === "escalated") return pack;
    const failed = (error: string): StageResult => ({ ...pack, outcome: "fail", detail: { ...pack.detail, error } });

    let proposal: Proposal;
    try {
      const config = waited ? validateLunaConfig(valuesOfText(String(waited.config))) : validateLunaConfig(answer?.config ?? {});
      proposal = { summary: typeof answer?.summary === "string" ? answer.summary : "", notes: strings(answer?.notes), config, text: waited ? String(waited.config) : renderLunaConfig(config), devcontainer: null };
    } catch (error) {
      return failed(`the proposal is not a luna.yaml the machine can read: ${error instanceof Error ? error.message : String(error)}`);
    }
    try {
      proposal.devcontainer = devcontainerOf(answer?.devcontainer);
    } catch (error) {
      return failed(`the proposal's devcontainer is not one the machine can build: ${error instanceof Error ? error.message : String(error)}`);
    }
    const { config, text } = proposal;
    let { devcontainer } = proposal;

    // What every state of the gate shows: the texts a person reads, and approves.
    const shown = (at: { branch: string; commit: string; key?: string }) => ({
      summary: proposal.summary,
      config: text,
      // The base image is singled out of the long proposal: it runs the stage's process, so approving this setup does not approve it.
      ...(config.sandbox?.image?.base ? { sandboxBase: `sandbox.image.base: ${safe(config.sandbox.image.base).slice(0, 255)} (this setup sets it; approving the setup does not approve the base, which a person approves from the repository's row on the Floor)` } : {}),
      ...(devcontainer ? { devcontainer: { ...devcontainer, ...(at.key ? { key: at.key } : {}) } } : {}),
      branch: at.branch,
      commit: at.commit,
    });

    // The draft: the commit that holds the proposal's files, `luna.yaml` alone when it brings no devcontainer.
    let made: Pick<SetupCommit, "branch" | "commit" | "shown">;
    try {
      made = await deps.draft.commit({ repoPath, taskId: task.id, files: setupFiles(text, devcontainer) });
    } catch (error) {
      return failed(`the proposal was not committed on the machine's branch: ${error instanceof Error ? error.message : String(error)}`);
    }
    // A draft is read from the repository's own objects: a commit that is not there cannot be proven.
    if (!made.shown.ok) return failed(`the proposal's commit could not be shown in the repository, so it cannot be proven: ${made.shown.note}`);
    const { branch, commit } = made;
    // Said in the gate's `note`, never in `notes`: the notes go into the pull request's body, where this is not news.
    const where = `The proposal is on the branch ${branch} of your repository (commit ${commit.slice(0, 7)}). Nothing is pushed before you approve`;
    const scope = await draftScopeOf(deps.draft, { repoPath, commit, ref: branch, config, machinePolicy: deps.machinePolicy, signal });
    if (signal.aborted) return { outcome: "fail", detail: { error: "aborted" } };
    // The gate shows the proposal's Dockerfile, and its approval approves a key. Both must be of the file that the machine would build at the commit:
    // a repository with a devcontainer that the machine reads first would have a person approve, and the machine build, a file the gate did not show.
    const built = scope.ok || scope.why === "blocked" ? scope : null;
    // An ignore file that the repository has beside the proposal's Dockerfile decides what the build sees, and the key covers it: the gate shows it too.
    if (devcontainer && devcontainer.dockerignore === undefined && built?.dockerignore !== undefined) devcontainer = { ...devcontainer, dockerignore: built.dockerignore };
    const other = devcontainer && built?.dockerfile ? setupDockerfileMismatch(devcontainer, built.dockerfile) : null;
    if (other) return failed(`the proposal's devcontainer is not the one the machine would use: ${other}`);
    if (!scope.ok && scope.why === "blocked") {
      const { path, key } = scope.dockerfile;
      // The file is the repository's own, and this gate does not show it: the gate does not wait for it, so its approval approves no file.
      if (!devcontainer) {
        const note = `the repository's own Dockerfile ${path} has no approval yet, so nothing was built and no check ran. The proposal brings no Dockerfile, so approving this gate does not approve that file: a person approves it from the repository's row on the Floor. Then send the setup back, and it is proven. ${where}`;
        return { ...pack, outcome: "pass", detail: { ...shown({ branch, commit }), notes: proposal.notes, proof: [], note } };
      }
      const note = `the Dockerfile ${path} has no approval yet, so nothing was built and no check ran. Approving this gate approves that file (${key.slice("dockerfile=".length, "dockerfile=sha256:".length + 12)}) and runs the proof. ${where}`;
      return { ...pack, outcome: "pass", detail: { ...shown({ key, branch, commit }), notes: proposal.notes, blocked: { path, key }, proof: [], note } };
    }
    if (!scope.ok) {
      return { ...pack, outcome: "pass", detail: { ...shown({ branch, commit }), notes: proposal.notes, proof: [], note: `${safe(scope.error).slice(0, 1500)}. Nothing was proven. Send the setup back with a note to correct it. ${where}` } };
    }
    // The machine's policy, a base that the config names, or a devcontainer that the machine reads first can keep the proposed Dockerfile out: the proof
    // then says which image it ran in.
    const unbuilt = devcontainer && !scope.dockerfile ? [`the machine did not build the proposed Dockerfile, so the proof did not run in the proposed image. It ran in ${safe(scope.image.from).slice(0, 400)}`] : [];
    const draftNotes = [...unbuilt, ...scope.image.warnings.map((line) => safe(line).slice(0, 400)), ...scope.notes.map((line) => `the devcontainer: ${safe(line).slice(0, 400)}`)];
    const key = devcontainer ? scope.dockerfile?.key : undefined;
    // The proof: every proposed check, once, as a check container would run it, on the draft's own scope.
    const proven: Proof = await proveConfig(config, { exec: noStoredRun, repoPath, signal, env: identityEnv, stage: "setup", ...(deps.rig ? { rig: deps.rig } : {}), ...(deps.machinePolicy ? { machinePolicy: deps.machinePolicy } : {}), commit, scope: scope.scope, bounds: scope.bounds });
    if (signal.aborted) return { outcome: "fail", detail: { error: "aborted" } };
    const { proof, refused } = proven;
    const runDir = join(deps.stateDir, "runs", context.runId);
    await mkdir(runDir, { recursive: true });
    const transcriptPath = join(runDir, "checks.log");
    await writeFile(transcriptPath, proven.log);
    // A check that reached for a host no list names: the proposal does not add it (approving a setup must not widen the sandbox unseen),
    // the gate names it, with the entry to add.
    const egressNotes = refused.length > 0 ? [`the checks tried to reach hosts the sandbox refused: ${refused.join(", ")}; if a check needs them, add to sandbox.egress.allow: ${allowEntriesOf(refused).join(", ")}`] : [];

    return {
      ...pack,
      outcome: "pass",
      detail: {
        ...shown({ branch, commit, ...(key ? { key } : {}) }),
        notes: [
          ...proposal.notes,
          ...draftNotes,
          ...(proven.app ? [proven.app.ok ? `the app started from verify.e2e.start and answered in ${proven.app.seconds} s` : `the app did not start from verify.e2e.start: ${safe(proven.app.reason ?? "unknown").slice(0, 300)}`] : []),
          ...egressNotes,
          ...(proven.bounds ?? []).map((line) => `the machine's sandbox policy: ${safe(line).slice(0, 300)}`),
        ],
        ...(refused.length > 0 ? { egressRefused: refused } : {}),
        proof,
        ...(proven.app ? { app: proven.app } : {}),
        note: where,
      },
      run: { ...pack.run, transcriptPath },
    };
  };
}
