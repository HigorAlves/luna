// The tools that set a repository up (RFC 0019): how the machine sees one repository, the check of a luna.yaml's text, and a proof in the sandbox.
// They read, and a proof runs the repository's commands in the sandbox. Nothing here links a project, imports a file or approves an image: a person does.
// They act only on a checkout that the machine knows as its own: a path that it does not know is answered in words, and nothing runs there.
import { resolve } from "node:path";

import type { Task } from "@hardness/contracts";
import { PolicyParseError, checkLunaConfigText } from "@hardness/domain/projects";
import { type ConfigFileState, type EnvStop, type RepoHealthState, cleanLine, configCheckAnswer, differingKeys, envStopOf, proofAnswer, repoHealthAnswer, repoHealthState, repoUnseenAnswer, ticketName, untrusted } from "@hardness/domain/session-tools";
import { ConfigProofBusyError, ConfigProofError, ConfigProofLimitError } from "@application/projects/config-proofs.ts";
import { checkedValues, valuesOfText } from "@application/projects/project-settings.ts";
import type { SessionToolsOptions, SetupReads } from "./ports.ts";
import type { ToolArgs } from "./tool-list.ts";
import { Wrong } from "./wrong.ts";

type Settings = Awaited<ReturnType<SetupReads["settings"]>>;
type ConfigFile = Awaited<ReturnType<SetupReads["configFile"]>>;

const NO_SANDBOX = "This machine has no sandbox to prove in: its agents are off, or it has no Docker. repo_health says what the machine lacks.";
/** The proofs that run at one time through the tools. A proof holds containers, a clone and run slots for as long as a check suite takes. */
const PROOFS_AT_ONCE = 2;

/** `luna.yaml` on the default branch: how the machine reads it, and how it stands against the stored settings. Both are read as the machine reads
 *  settings, so a default that it fills in is no difference. */
function fileState({ branch, file }: ConfigFile, settings: Settings): ConfigFileState {
  if (branch === null) return { is: "no_branch" };
  if (file.kind === "absent") return { is: "absent" };
  if (file.kind === "other") return { is: "other" };
  const check = checkLunaConfigText(file.text);
  let written: Record<string, unknown>;
  try {
    written = valuesOfText(file.text);
  } catch (error) {
    // The check lists every problem. A rule that only the settings hold is its one problem.
    return { is: "unreadable", check: check.ok ? { ...check, ok: false, problems: [error instanceof Error ? error.message : String(error)] } : check };
  }
  if (!settings) return { is: "no_settings", check };
  let stored = settings.values;
  try {
    stored = checkedValues(stored);
  } catch (error) {
    // Settings that do not read any more are compared as they are kept.
    if (!(error instanceof PolicyParseError)) throw error;
  }
  const keys = differingKeys(stored, written);
  return keys.length === 0 ? { is: "same", check } : { is: "differs", keys, check };
}

/** The stop of the repository's tickets that began last, among those that wait at a gate for an environment reason. */
function lastEnvStop(tickets: ReadonlyArray<{ task: Task; since: Date | null }>, path: string): EnvStop | null {
  const at = ({ task, since }: { task: Task; since: Date | null }): number => since?.getTime() ?? Date.parse(task.updatedAt);
  const stops = tickets.flatMap((ticket) => {
    const { task } = ticket;
    const stop = task.gate && task.repoPath && resolve(task.repoPath) === path ? envStopOf(task.gate.requested) : null;
    return stop ? [{ ...stop, ticket: ticketName(task), at: ticket.since?.toISOString() ?? null, when: at(ticket) }] : [];
  });
  const [last] = stops.sort((a, b) => b.when - a.when);
  if (!last) return null;
  const { when: _when, ...stop } = last;
  return stop;
}

export class SetupTools {
  constructor(private readonly on: Pick<SessionToolsOptions, "setup" | "proofs"> & { tickets: SessionToolsOptions["reads"]["tickets"]; waitMs: number }) {}

  /** The answer's text, and its state in two words for a client that reads no text. */
  async health({ repo }: ToolArgs<"repo_health">, mark: string): Promise<{ text: string; structured: RepoHealthState }> {
    const { setup } = this.on;
    const [about, found] = await Promise.all([setup.machine(), setup.checkout(repo)]).catch((error: unknown) => {
      // The first line of an answer is what a client shows: it says why there is no more.
      throw new Wrong(`The machine could not look the repository up: ${cleanLine(error instanceof Error ? error.message : String(error), 120)}`);
    });
    const machine = { ...about, sandbox: this.on.proofs !== undefined };
    if (!found) return { text: repoUnseenAnswer({ machine, asked: repo }), structured: repoHealthState(machine, null) };
    const { path, slug } = found;
    // One part that cannot be read hides none of the others.
    const problems: string[] = [];
    const read = async <T>(part: string, ask: () => Promise<T>): Promise<T | null> => {
      try {
        return await ask();
      } catch (error) {
        problems.push(`${part}: ${error instanceof Error ? error.message : String(error)}`);
        return null;
      }
    };
    const [health, project, settings, config, tickets] = await Promise.all([
      read("the image", () => setup.health(path)),
      read("the project", () => setup.project(path)),
      read("the settings", () => setup.settings(path)),
      read("luna.yaml", () => setup.configFile(path)),
      read("the tickets", () => this.on.tickets()),
    ]);
    const stop = tickets && lastEnvStop(tickets, resolve(path));
    const text = repoHealthAnswer(
      {
        machine, slug, path, health, project, problems, stop,
        branch: config?.branch ?? null,
        settings: settings && { source: settings.source, rev: settings.rev, importedAt: settings.importedAt },
        file: config ? fileState(config, settings) : { is: "not_read" },
      },
      mark,
    );
    return { text, structured: repoHealthState(machine, { health, stop }) };
  }

  check({ text }: ToolArgs<"config_check">): string {
    return configCheckAnswer(checkLunaConfigText(text));
  }

  async prove({ repo, job, seen, ...asked }: ToolArgs<"config_prove">, mark: string, signal: AbortSignal | undefined): Promise<string> {
    const { proofs } = this.on;
    if (!proofs) throw new Wrong(NO_SANDBOX);
    if (job !== undefined) {
      if (repo !== undefined || Object.values(asked).some((value) => value !== undefined)) throw new Wrong("Give `job` with `seen` alone, to wait on a proof. To start one, give `repo` and no `job`.");
      const now = await proofs.changed(job, { ...(seen === undefined ? {} : { seen }), ...(signal ? { signal } : {}), waitMs: this.on.waitMs });
      if (!now) throw new Wrong(`The machine has no proof ${cleanLine(job, 80)}. A restart forgets them: start the proof again.`);
      return proofAnswer(now, mark, seen);
    }
    if (repo === undefined) throw new Wrong("Name the repository in `repo` to start a proof, or a proof's `job` to wait on it.");
    if (seen !== undefined) throw new Wrong("`seen` goes with `job`.");
    // The approval of a draft's Dockerfile is kept by the checkout's path: a name is that path first.
    // A proof reads the folder's config as the repository's settings and runs host git in it, where the folder's own git config is in force.
    // So it starts only in a checkout that the machine knows as its own, never in any folder that a caller names.
    const found = await this.on.setup.checkout(repo);
    if (!found) throw new Wrong(`The machine does not see this repository: ${cleanLine(repo, 200)}. repo_health says where the machine looks. A proof runs only in a checkout that the machine knows.`);
    const request = { repoPath: found.path, ...(asked.ref === undefined ? {} : { ref: asked.ref }), ...(asked.text === undefined ? {} : { text: asked.text }), ...(asked.checks === undefined ? {} : { checks: asked.checks }), ...(asked.smoke === undefined ? {} : { smoke: asked.smoke }) };
    try {
      return proofAnswer(await proofs.start(request, { running: PROOFS_AT_ONCE }), mark);
    } catch (error) {
      if (error instanceof ConfigProofLimitError) throw new Wrong(`${error.jobs.length} proofs run on this machine now: ${error.jobs.map((job) => `job ${job.id}`).join(", ")}. No more than ${PROOFS_AT_ONCE} run at one time. Wait for one of them with config_prove and its job, then start this one.`);
      if (error instanceof ConfigProofBusyError) throw new Wrong(`Another proof runs for this repository: job ${error.job.id}. One proof runs for a repository at a time. Wait for it with config_prove and job "${error.job.id}", then start this one.`);
      // What the machine refuses names the ref, or the checks of the repository's own file.
      if (error instanceof ConfigProofError) throw new Wrong(`The proof did not start.\n\n${untrusted("the machine", error.message, mark)}`);
      throw error;
    }
  }
}
