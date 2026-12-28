// What the setup tools answer (RFC 0019): a repository as the machine sees it, the check of a luna.yaml's text, and a proof's job.
// Each answer is a list of parts in the machine's own words. A name, a path or a command of the repository's config is one line, cut. What a
// command printed, what a build said, a note that quotes a file and the reason of a stop are between marks, as data. Pure.
import type { RepoHealth } from "@hardness/contracts";

import type { ConfigCheck } from "@domain/projects/luna-config.ts";
import { cleanBlock, cleanLine, cutText, untrusted } from "./tool-text.ts";

/** The end of one check's output that an answer holds. */
const TAIL_MAX = 3_000;
const NAME = 120;
const LINE = 300;

const joined = (parts: ReadonlyArray<string | false | null | undefined>, by = "\n\n"): string => parts.filter(Boolean).join(by);
const bullets = (items: readonly string[], indent = ""): string => items.map((item) => `${indent}- ${cleanLine(item, 400)}`).join("\n");
/** A field with its items under it, one line each; `none` for an empty one. */
const field = (name: string, items: readonly string[]): string => (items.length === 0 ? `  ${name}: none` : `  ${name}:\n${bullets(items, "  ")}`);
/** The end of a text: where a failed command says why. */
const endOf = (text: string, max = TAIL_MAX): string => {
  const all = [...cleanBlock(text).trimEnd()];
  return all.length <= max ? all.join("") : `…${all.slice(-max).join("")}`;
};
/** The first characters of a commit id, as a person reads one; null for anything that is no commit id. */
const shortCommit = (commit: string | null | undefined, length = 7): string | null => (commit && /^[0-9a-f]{7,64}$/.test(commit) ? commit.slice(0, length) : null);
/** A word of the machine's own (a step, a source, a key of the settings), held to what such a word is written with. */
const plainWord = (word: string | null | undefined): string | null => (word && /^[a-z][a-z0-9_-]{0,39}$/.test(word) ? word : null);

/** The three lines of a check. `ignored` is how a repository's own file names its unknown keys: on one line. */
function checkLines({ problems, warnings, unknownKeys }: ConfigCheck, ignored = false): string {
  const unknown = ignored ? `  unknown keys, which the machine ignores: ${unknownKeys.map((key) => cleanLine(key, NAME)).join(", ") || "none"}` : field("unknown keys", unknownKeys);
  return [field("problems", problems), field("warnings", warnings), unknown].join("\n");
}

/** The check of a file that the repository wrote. A problem and an unknown key quote the file's own words, so the lines that hold one are between marks. */
function fileCheckLines(check: ConfigCheck, source: string, mark: string, ignored = false): string {
  const lines = checkLines(check, ignored);
  return check.problems.length + check.warnings.length + check.unknownKeys.length === 0 ? lines : untrusted(source, lines, mark);
}

// MARK: a repository's health

export interface MachineFacts {
  /** What keeps the machine from working, in its own words; empty when it is healthy. */
  problems: readonly string[];
  /** It has a sandbox to prove checks in. */
  sandbox: boolean;
  /** Its stages are real. */
  agents: boolean;
  /** The machine's own image, which a repository with none of its own runs on. */
  image: string;
  /** Where it looks for checkouts. */
  reposDir: string | null;
}

/** `luna.yaml` on the default branch: whether it is there, how the machine reads it, and how it stands against the stored settings. */
export type ConfigFileState =
  | { is: "absent" }
  | { is: "same"; check: ConfigCheck }
  /** The top-level keys whose values differ. */
  | { is: "differs"; keys: readonly string[]; check: ConfigCheck }
  /** The machine holds no settings of the repository. */
  | { is: "no_settings"; check: ConfigCheck }
  /** The machine cannot read it as a config, so it is compared with nothing. */
  | { is: "unreadable"; check: ConfigCheck }
  /** Over the size the machine reads, or no regular file. */
  | { is: "other" }
  | { is: "no_branch" }
  | { is: "not_read" };

/** The last time a ticket of the repository stopped for an environment reason. */
export interface EnvStop {
  /** The ticket, as the machine names it. */
  ticket: string;
  step: string | null;
  at: string | null;
  reason: string;
  tail: string;
}

export interface RepoHealthFacts {
  machine: MachineFacts;
  /** `owner/name`; null for a checkout with no GitHub remote. */
  slug: string | null;
  path: string;
  /** The default branch; null when the checkout has none. */
  branch: string | null;
  project: { name: string; prefix: string | null; active: boolean } | null;
  settings: { source: string; rev: number; importedAt: string | null } | null;
  file: ConfigFileState;
  /** The repository's row of `GET /repos`; null when it was not read. */
  health: RepoHealth | null;
  stop: EnvStop | null;
  /** What was not read, and why. */
  problems: readonly string[];
}

function machineLines({ problems, sandbox, agents }: MachineFacts): string {
  return [`Luna machine: ${problems.length === 0 ? "healthy" : "has problems"}`, `  sandbox: ${sandbox ? "on" : "off"}`, `  agents: ${agents ? "on" : "off"}`, ...(problems.length > 0 ? ["  problems:", bullets(problems, "  ")] : [])].join("\n");
}

const SETTINGS_WORDS: Record<string, string> = { imported: "imported from luna.yaml", setup: "from the setup", person: "edited by a person" };
/** The same, in the one line that a client shows alone. */
const SETTINGS_SHORT: Record<string, string> = { imported: "settings imported", setup: "settings from setup", person: "settings edited" };
/** The first line of an answer is a row in a client's list: no longer than this. */
const ROW_MAX = 160;
const FILE_WORDS: Record<ConfigFileState["is"], string> = {
  absent: "absent",
  same: "present, the same as the settings",
  differs: "present, differs from the settings",
  no_settings: "present, and the machine holds no settings",
  unreadable: "present, and the machine cannot read it",
  other: "present, and over 256 KB or no regular file",
  no_branch: "unknown (the checkout has no origin/HEAD, main or master)",
  not_read: "not read",
};
const IMPORT = "  A person imports the file in Luna (Machine → Projects). No tool imports it.";

function fileLines(file: ConfigFileState, mark: string): string {
  const keys = file.is === "differs" ? file.keys.filter((key) => plainWord(key) !== null) : [];
  return [
    `luna.yaml on the default branch: ${FILE_WORDS[file.is]}`,
    keys.length > 0 && `  differs in: ${keys.join(", ")}`,
    "check" in file && `  check: ${file.check.ok ? "ok" : "not ok"}\n${fileCheckLines(file.check, "luna.yaml on the default branch", mark, true)}`,
    (file.is === "differs" || file.is === "no_settings") && IMPORT,
  ].filter(Boolean).join("\n");
}

/** A repository as the machine sees it. The first line says it in a few words of the machine's own, with no mark in it: a client shows that line alone. */
export function repoHealthAnswer({ machine, slug, path, branch, project, settings, file, health, stop, problems }: RepoHealthFacts, mark: string): string {
  const name = slug ?? cleanLine(path.split("/").filter(Boolean).at(-1) ?? path, NAME);
  const image = health?.image;
  const dockerfile = image?.pendingDockerfile;
  const own = image ? image.inUse !== machine.image : false;
  const base = image?.base != null ? cleanLine(image.base, LINE) : null;
  const pending = [
    image?.pendingBase != null && `base ${cleanLine(image.pendingBase, LINE)} awaits approval`,
    dockerfile && `Dockerfile ${cleanLine(dockerfile.path, LINE)}${dockerfile.ref ? ` of the draft ${cleanLine(dockerfile.ref, NAME)}${shortCommit(dockerfile.commit) ? ` at ${shortCommit(dockerfile.commit)}` : ""}` : ""} ${dockerfile.changed ? "changed since approval" : "awaits approval"}`,
  ].filter((line): line is string => typeof line === "string");
  const step = plainWord(stop?.step);
  const waiting = [...pending.map((line) => `${line[0]!.toUpperCase()}${line.slice(1)}.`), ...(stop ? [`Ticket ${stop.ticket} stopped for an environment reason${step ? `, at the step \`${step}\`` : ""}.`] : [])];
  const row = [
    project ? "linked" : "not linked",
    settings ? `${SETTINGS_SHORT[settings.source] ?? "settings saved"} (rev ${settings.rev})` : "no settings",
    !image ? "image not read" : image.lastFailure !== null ? "image build failed" : own ? "its own image" : "the machine's image",
    joined([image?.pendingBase != null && "a base waits for approval", dockerfile && "a Dockerfile waits for approval", stop && `${stop.ticket} stopped on the environment`], ", ") || "nothing waits",
    machine.problems.length > 0 && "the machine has problems",
    !machine.sandbox && "no sandbox",
  ];
  const activity = health?.activity;
  const notes = health?.notes ?? [];
  const bounds = health?.bounds ?? [];
  return joined([
    cutText(`${cleanLine(name, 80)}: ${joined(row, ", ")}`, ROW_MAX),
    machineLines(machine),
    [`Repository: ${name}`, "  seen by the machine: yes", `  path: ${cleanLine(path, 400)}`, `  default branch: ${branch === null ? "none" : cleanLine(branch, NAME)}`].join("\n"),
    project
      ? [`Project: linked`, `  name: ${cleanLine(project.name, 80)}${project.prefix ? ` (${cleanLine(project.prefix, 20)})` : ""}`, `  active: ${project.active ? "yes" : "no"}`].join("\n")
      : "Project: not linked\n  A person links it in Luna (Machine → Projects). A proof needs no project.",
    [`Settings: ${settings ? (SETTINGS_WORDS[settings.source] ?? "saved") : "none"}`, `  source: ${plainWord(settings?.source) ?? "none"}`, `  rev: ${settings?.rev ?? 0}`, `  importedAt: ${settings?.importedAt ?? "never"}`].join("\n"),
    fileLines(file, mark),
    image
      ? [
          "Image",
          `  in use: ${own ? cleanLine(image.inUse, 200) : "the machine's image"}`,
          `  of this repository: ${own ? `${base ? `the base ${base}` : "the devcontainer's Dockerfile"}, built ${image.builtAt ?? "at a time that was not kept"}` : base ? `the base ${base}, not built` : "none (the settings name no base, and no devcontainer image is built)"}`,
          `  pending approval: ${pending.join("; ") || "nothing"}`,
          dockerfile && `    key: ${cleanLine(dockerfile.key, NAME)}`,
          `  last failure: ${image.lastFailure === null ? "none" : "below"}`,
          image.lastFailure !== null && untrusted("the image build", cleanLine(image.lastFailure, 1_000), mark),
        ].filter(Boolean).join("\n")
      : "Image: not read",
    joined([`Notes: ${notes.length === 0 ? "none" : notes.length}`, notes.length > 0 && untrusted("the notes", bullets(notes), mark), `Bounds: ${bounds.length === 0 ? "none" : bounds.length}`, bounds.length > 0 && untrusted("the bounds", bullets(bounds), mark)], "\n"),
    waiting.length === 0 ? "Waiting on a person: nothing" : `Waiting on a person\n${waiting.map((line) => `  - ${line}`).join("\n")}`,
    activity && [`Activity: ${activity.status}`, `  queued tickets: ${activity.queued}`, `  runs in 7 days: ${activity.week.runs}`].join("\n"),
    stop
      ? [
          "Last environment stop",
          `  ticket: ${stop.ticket}`,
          `  step: ${step ?? "not named"}`,
          `  at: ${stop.at ?? "not kept"}`,
          "  reason:",
          untrusted("the stop", joined([stop.step !== null && step === null && `step: ${cleanLine(stop.step, 60)}`, stop.reason && cleanLine(stop.reason, 1_000), stop.tail && endOf(stop.tail, 1_500)], "\n") || "It gave no reason.", mark),
        ].join("\n")
      : "Last environment stop: none",
    problems.length > 0 && `Not read: ${problems.length}\n${untrusted("the machine", bullets(problems), mark)}`,
  ]);
}

/** The answer when the machine sees no repository by the name it was asked: its own health, and where it looks. The first line is the row, as above. */
export function repoUnseenAnswer({ machine, asked }: { machine: MachineFacts; asked: string }): string {
  const name = cleanLine(asked, 90);
  const where = machine.reposDir === null ? "its repositories folder" : cleanLine(machine.reposDir, LINE);
  return joined([
    `${name}: the machine does not see ${asked.trim().startsWith("/") ? "a repository at this path" : "this repository"}`,
    machineLines(machine),
    [`Repository: ${name}`, "  seen by the machine: no", `  The machine sees a GitHub checkout under ${where}, a checkout that its map names, and the checkout of an open ticket.`, "  It has no project, no settings and no image of this one."].join("\n"),
  ]);
}

/** `repo_health` in two words, for a client that reads no text (the plugin's mod reads exactly these names). */
export interface RepoHealthState {
  /** `problems`: the machine reports problems, or it has no sandbox. */
  machine: "ok" | "problems";
  /** `unseen`: the machine sees no repository there. `attention`: an image waits for approval, an image build failed, or a ticket stopped on the environment. */
  repository: "ok" | "attention" | "unseen";
}

/** The state of an answer of `repo_health`. `repo` is null when the machine does not see the repository. */
export function repoHealthState(machine: MachineFacts, repo: Pick<RepoHealthFacts, "health" | "stop"> | null): RepoHealthState {
  const image = repo?.health?.image;
  const waits = image ? image.pendingBase != null || image.pendingDockerfile !== undefined || image.lastFailure !== null : false;
  return { machine: machine.problems.length > 0 || !machine.sandbox ? "problems" : "ok", repository: repo === null ? "unseen" : waits || repo.stop !== null ? "attention" : "ok" };
}

/** The top-level keys whose values differ between two sets of settings. The order of an object's fields is nobody's change. */
export function differingKeys(stored: Record<string, unknown>, file: Record<string, unknown>): string[] {
  const stable = (value: unknown): unknown => {
    if (Array.isArray(value)) return value.map(stable);
    if (value !== null && typeof value === "object") return Object.fromEntries(Object.entries(value).filter(([, item]) => item !== undefined).sort(([a], [b]) => (a < b ? -1 : 1)).map(([key, item]) => [key, stable(item)]));
    return value;
  };
  const text = (value: unknown): string => JSON.stringify(stable(value)) ?? "";
  return [...new Set([...Object.keys(stored), ...Object.keys(file)])].filter((key) => text(stored[key]) !== text(file[key])).sort();
}

/** What a gate's payload says of a stop for an environment reason: its step, its reason and the end of its output. Null for any other stop. */
export function envStopOf(requested: Record<string, unknown>): Pick<EnvStop, "step" | "reason" | "tail"> | null {
  const decided = (requested.escalationDecision as { reason?: unknown } | null | undefined)?.reason;
  if (requested.envBroken !== true && requested.escalation !== "env_broken" && decided !== "env_broken") return null;
  const text = (value: unknown): string => (typeof value === "string" ? value : "");
  return { step: text(requested.step) || null, reason: text(requested.reason), tail: text(requested.logTail) || text(requested.failing) || text(requested.outputTail) };
}

// MARK: the check of a text

/** The check of a luna.yaml's text. What it lists is of the text that the caller sent. */
export function configCheckAnswer(check: ConfigCheck): string {
  return `Check of the luna.yaml text: ${check.ok ? "ok" : "not ok"}\n${checkLines(check)}\n\nThe machine reads the text as it is written. Nothing was saved.`;
}

// MARK: a proof's job

export interface ProofReportFacts {
  name: string;
  cmd: string;
  ok: boolean;
  tail: string;
}
export interface AppProofFacts {
  ok: boolean;
  seconds: number;
  reason?: string;
  needsSecrets?: readonly string[];
  logTail?: string;
  refused: readonly string[];
}
/** What a draft ran in: the kind of image, in a few words, with what the machine did not apply of the devcontainer and what the image lacks of the config's toolchains. */
export interface ProofImageFacts {
  kind: "dockerfile" | "base" | "machine";
  from: string;
  notes: readonly string[];
  warnings: readonly string[];
}
interface ProofHead {
  id: string;
  draft: boolean;
  ref?: string;
  commit?: string;
  /** Where the config under proof came from. Only `text` is the caller's own: a file and the settings hold what the repository wrote. */
  configFrom?: "text" | "file" | "settings";
  image?: ProofImageFacts;
}
/** A proof's job as the tools read it: `ProofJob` of the proofs on demand fits it. */
export type ProofFacts =
  | (ProofHead & { state: "running"; reports: readonly ProofReportFacts[] })
  | (ProofHead & { state: "blocked"; dockerfile: { path: string; key: string } })
  | (ProofHead & { state: "done"; check: ConfigCheck; proof: { proof: readonly ProofReportFacts[]; app: AppProofFacts | null; refused: readonly string[]; bounds?: readonly string[] | undefined } | null; suggestedAllow: readonly string[] })
  | (ProofHead & { state: "failed"; error: string });

const ENDED = "The job ended. There is nothing more to wait for.";

/** One row for each check. A failed one from `tailsFrom` on has the end of its output under it, between marks: it is what the repository's command printed. */
function reportRows(reports: readonly ProofReportFacts[], mark: string, tailsFrom = 0): string {
  return reports
    .map(({ name, cmd, ok, tail }, at) => {
      const row = `  ${ok ? "pass" : "FAIL"}  ${cleanLine(name, NAME)} · ${cleanLine(cmd, LINE)}`;
      return ok || at < tailsFrom || !tail.trim() ? row : `${row}\n${untrusted(`the output of ${cleanLine(name, 80)}`, endOf(tail), mark)}`;
    })
    .join("\n");
}

function appLines(app: AppProofFacts | null, mark: string): string {
  if (app === null) return "App start: not started. The config names no verify.e2e.start, or `checks` did not name luna-app.";
  if (app.ok) return `App start: answered its ready path in ${app.seconds} s`;
  const needs = app.needsSecrets ?? [];
  if (needs.length > 0) return `App start: not started: a draft holds no secret, and the start names ${needs.map((name) => cleanLine(name, NAME)).join(", ")}`;
  return joined([`App start: did not answer: ${cleanLine(app.reason ?? "it gave no reason", LINE)}`, app.logTail?.trim() && untrusted("the app's log", endOf(app.logTail, 1_500), mark)], "\n");
}

const CONFIG_FROM: Record<NonNullable<ProofHead["configFrom"]>, string> = { text: "the text of the request", file: "luna.yaml at the commit", settings: "the settings in the machine" };

/** What a draft ran in. A green proof on an image that the setup did not mean is no proof of the setup, so the image comes before the checks. */
function imageLines({ kind, from, notes, warnings }: ProofImageFacts, mark: string): string {
  return joined(
    [
      `Image: ${cleanLine(from, LINE)}`,
      kind === "machine" && "  The checks did not run in an image of this repository.",
      notes.length > 0 && `  not applied of the devcontainer: ${notes.length}\n${untrusted("the devcontainer", bullets(notes), mark)}`,
      warnings.length > 0 && `  toolchains that the image does not have as the config names them: ${warnings.length}\n${untrusted("the toolchain check", bullets(warnings), mark)}`,
    ],
    "\n",
  );
}

/** A proof's job as it is now. `seen` is the number of check results that the caller has already: a running job gives the output of the failed checks after them. */
export function proofAnswer(job: ProofFacts, mark: string, seen?: number): string {
  const commit = shortCommit(job.commit, 12);
  const head = [`Proof ${job.id}: ${job.state}`, `  draft: ${job.draft ? "yes" : "no"}`, job.ref !== undefined && `  ref: ${cleanLine(job.ref, NAME)}`, commit && `  commit: ${commit}`, job.configFrom && `  config: ${CONFIG_FROM[job.configFrom]}`].filter(Boolean).join("\n");
  const image = job.image && imageLines(job.image, mark);
  if (job.state === "running") {
    const { reports } = job;
    const from = Math.min(Math.max(seen ?? 0, 0), reports.length);
    return joined([
      head,
      image,
      joined([`Checks that ended so far: ${reports.length}`, seen !== undefined && `  new since your last call: ${reports.length - from}`, reports.length > 0 && reportRows(reports, mark, from)], "\n"),
      `The proof still runs. ${reports.length === 0 ? "It builds the image and installs before the first check, which can take many minutes. " : ""}Call config_prove with job "${job.id}" and seen ${reports.length} to wait for the next check.`,
    ]);
  }
  if (job.state === "blocked") {
    return joined([
      head,
      `The Dockerfile of this draft has no approval. Nothing was built, and no check ran.\n  path: ${cleanLine(job.dockerfile.path, LINE)}\n  key: ${cleanLine(job.dockerfile.key, NAME)}`,
      "A person approves it in Luna (Machine → Repos, or the Inbox). No tool approves an image.\nAfter the approval, start the proof again.\nIf Luna shows no Dockerfile to approve, start the proof again: a restart of the machine forgets a Dockerfile that waits.",
      ENDED,
    ]);
  }
  if (job.state === "failed") return joined([head, untrusted("the machine", cutText(job.error, 2_000), mark), ENDED]);
  const { check, proof, suggestedAllow } = job;
  // Only the text of the request is the caller's own words. A file at the commit and the stored settings are the repository's.
  const config = `Config check: ${check.ok ? "ok" : "not ok"}\n${job.configFrom === "text" ? checkLines(check) : fileCheckLines(check, "the repository's config", mark)}`;
  if (proof === null) return joined([head, config, "Checks: none ran. The machine runs no config that it cannot read.", ENDED]);
  const failed = proof.proof.filter((report) => !report.ok).length;
  const bounds = proof.bounds ?? [];
  const hosts = (list: readonly string[]): string => list.map((host) => cleanLine(host, 200)).join(", ") || "none";
  return joined([
    head,
    image,
    config,
    joined([`Checks: ${proof.proof.length === 0 ? "none ran" : failed === 0 ? "all passed" : `${proof.proof.length - failed} passed, ${failed} failed`}`, proof.proof.length > 0 && reportRows(proof.proof, mark)], "\n"),
    appLines(proof.app, mark),
    [`Refused hosts: ${hosts(proof.refused)}`, `Suggested allow entries: ${hosts(suggestedAllow)}`, bounds.length === 0 ? "Bounds: none" : `Bounds:\n${bullets(bounds)}`].join("\n"),
    ENDED,
  ]);
}
