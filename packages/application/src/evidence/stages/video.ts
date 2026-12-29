// The video pipeline inside Evidence: a script and timeline from the director, the voice and the
// cards as jobs in the runner-video image, the recorder driving the approved steps, a compose and a
// measure job, and a cold critic; one fix round is allowed, and a film that still does not pass
// degrades the pack to captures. Containers run through `runVideoTool` (no network, no credential);
// model work is sub-runs of packs with derived run ids, as the plan stage does. Nothing a container or
// a model wrote is trusted as a path: every file read back is a regular file under the sub-run's own
// folder or the job dir (realpath, size cap), and the verdict is recomputed from the report's checks.
import { cp, mkdir, opendir, realpath, rename, rm, stat, writeFile } from "node:fs/promises";
import { join, relative, sep } from "node:path";

import { type DecisionOverrides, type EvidencePack, type FactoryConfig, PACKS, QA_SPECS_MAX, QaSpec, type QaTarget, type TestCase, type TriageRecord, type VideoContext, type VideoFixCard, VideoQaAnswer, STAGE_FILE } from "@hardness/contracts";
import { z } from "zod";

import { safe as safeLine } from "@hardness/domain/shared";

import { type ChecklistItem, Timeline, checkTimeline, checklistRows, checklistSeconds, withChecklist, withoutChecklist } from "@hardness/domain/shared";
import type { SandboxResult, SandboxRun, SandboxSize } from "@application/shared/ports/sandbox.ts";
import { type Trust, trustOf } from "@hardness/domain/shared";
import type { FsPort } from "@application/shared/ports/fs.ts";
import type { TruthSink } from "@application/agents/decision-truth.ts";
import { judgePrivacy, privacyTexts } from "../frame-privacy.ts";
import type { Decide } from "@application/verify/stages/check-decide.ts";
import { type VideoTool, readFrames, runVideoTool } from "../video-jobs.ts";
import { screenFindings, showsKnownSecret } from "@hardness/domain/evidence";
import type { StageContext, StageResult } from "@application/shared/ports.ts";
import type { AgentExtra } from "@application/build/stages/pack-runner.ts";
import type { OpenAppResult } from "@application/e2e/app-session.ts";

/** The most entries read of the folder of the kept specs. */
const SPEC_NAMES_MAX = 1000;
/** Left in the job folder when a recording showed a secret of the app: a later round has no value to look for, so it must not use that recording again. */
const SECRET_SHOWN = "recording-shows-secret";
type VideoPack = "video_script" | "recording" | "video_qa" | "video_fix";
type Media = EvidencePack["media"][number];
type PackVideo = NonNullable<EvidencePack["video"]>;

export interface VideoPipelineDeps {
  fs: Pick<FsPort, "copyRegularFile" | "readRegularFile">;
  sandbox: (run: SandboxRun) => Promise<SandboxResult>;
  image: string;
  stateDir: string;
  runPack: (pack: VideoPack, context: StageContext, extra: AgentExtra) => Promise<StageResult>;
  /** The task worktree's head and a hard reset to a commit: a video sub-run that moved the branch is undone on the spot. Tests inject fakes. */
  git: { head: (worktreePath: string) => Promise<string>; reset: (worktreePath: string, ref: string) => Promise<void> };
  log?: (line: string) => void;
  /** The repository's `evidence` section of luna.yaml (`policies.for(repo).factory.evidence`): the voice and the language. Absent, the defaults. */
  config?: (repoPath: string | null) => Promise<FactoryConfig["evidence"]>;
  /** The late-bound decision runner (read at call time) and the repository's bars: frame_privacy judges the on-screen text no pattern decided. */
  decide?: () => Decide | null;
  /** Where frame_privacy's later fact is written; absent, nothing is learned. */
  truth?: TruthSink | null;
  overrides?: (repoPath: string | null) => Promise<Record<string, DecisionOverrides>>;
  /** The size of each tool container from the repo's bounded sandbox policy for the card's trust: ffmpeg reads recordings of an untrusted card's app. Absent, docker's defaults. */
  limitsOf?: (repoPath: string | null, trust: Trust) => Promise<SandboxSize>;
}

export interface VideoInput {
  scenarios: TestCase[];
  record: TriageRecord | null;
  pack: { summary: string; howToVerify: string; risk: VideoContext["pack"]["risk"]; commitSha?: string };
  /** The browser run's packet dir (`files/qa`): steps.jsonl and the manifest's chapters. */
  e2eDir: string | undefined;
  target: QaTarget | null;
  /** Starts the repository's app from the card's head for a recording (RFC 0020: `verify.e2e.start`), with its services and its seed. With it the film needs no QA target: the recorder joins the app's network, and the app is closed after each recording. */
  app?: (signal?: AbortSignal) => Promise<OpenAppResult>;
  /** Every scenario of the ticket with its recorded result: the film's last scene, which the machine writes and never a model. */
  checklist?: ChecklistItem[];
  /** A person's send-back note as cards; with `previousJobDir` the pipeline starts at video_fix. */
  fixCards: VideoFixCard[];
  /** The earlier film's job dir: its script, narration and recording are reused. */
  previousJobDir?: string | null;
}

export type VideoOutcome =
  | { ok: true; video: PackVideo; media: Media[]; jobDir: string; usage: { turns: number; costUsd: number }; /** Something the pack should say (the on-screen text was not judged). */ note?: string }
  | { ok: false; reason: string; degrade: "captures"; video?: PackVideo; rateLimited?: boolean; usage: { turns: number; costUsd: number } };

export type VideoPipeline = (context: StageContext, input: VideoInput) => Promise<VideoOutcome>;

const MINUTE = 60_000;
// The smoke's twenty-second film took eleven minutes cold on a laptop CPU (kokoro and whisper, 240 card frames):
// a two-minute film with several cards needs room, and a job that hangs is still cut off well inside the stage's hour.
const TOOL_TIMEOUT: Record<VideoTool, number> = { narrate: 30 * MINUTE, cards: 30 * MINUTE, compose: 10 * MINUTE, measure: 20 * MINUTE, frames: 15 * MINUTE };
const SMALL = 2 * 1024 * 1024;
const NARRATION_MAX = 20 * 1024 * 1024;
const RECORDING_MAX = 4 * 1024 ** 3;
const STEPS_CAP = 400;
const TRANSCRIPT_CAP = 20_000;
const SHIP_SCORE = 8;
/** A `ship` the critic is less sure of than this counts as one more pass. */
const CONFIDENCE_MIN = 0.5;

const Marks = z.object({ marks: z.array(z.object({ scene: z.string(), t: z.number().finite().min(0) })) });
const Narration = z.object({ scenes: z.array(z.object({ id: z.string(), durationS: z.number().finite().min(0) })) });
const Report = z.object({ checks: z.array(z.object({ level: z.enum(["FAIL", "WARN"]), check: z.string(), detail: z.string() })) }).passthrough();

/** A regular file at `rel` under `root`, no larger than `max`; null otherwise. No link is followed anywhere on the way, even one that points inside the folder:
 *  the path that resolves must be the path that was asked for. The reads and copies that follow go through `bounded.ts`. */
async function trusted(root: string, rel: string, max: number): Promise<string | null> {
  try {
    const base = await realpath(root);
    const asked = join(base, rel);
    const real = await realpath(join(root, rel));
    if (real !== asked) return null;
    const info = await stat(real);
    return info.isFile() && info.size <= max ? real : null;
  } catch {
    return null;
  }
}

async function readJsonFrom(fs: Pick<FsPort, "readRegularFile">, root: string, rel: string, max: number): Promise<unknown | null> {
  const path = await trusted(root, rel, max);
  if (!path) return null;
  try {
    return JSON.parse(await fs.readRegularFile(path, max));
  } catch {
    return null;
  }
}

/** The voice the narrate job is told: a name of the shape `af_heart`, or none. */
const VOICE = /^[a-z]{2}_[a-z0-9]{1,30}$/;
/** The languages the image's speech models speak: English only. */
const LANGUAGES = new Set(["en", "en-us", "en-gb"]);

export function videoPipeline(deps: VideoPipelineDeps): VideoPipeline {
  const log = deps.log ?? ((line: string) => console.warn(line));
  const readJson = (root: string, rel: string, max: number) => readJsonFrom(deps.fs, root, rel, max);
  const readRegularFile = (path: string, max: number) => deps.fs.readRegularFile(path, max);
  const copyRegularFile = (from: string, to: string) => deps.fs.copyRegularFile(from, to);
  return async (context, input) => {
    const spent = { turns: 0, costUsd: 0 };
    const jobDir = join(deps.stateDir, "runs", `${context.runId}-video`);
    const note = (text: string) => void context.note?.(`video: ${text}`).catch(() => {});
    const fail = (reason: string, extra: { video?: PackVideo; rateLimited?: boolean } = {}): VideoOutcome => {
      note(`degraded to captures: ${reason}`);
      log(`video pipeline: ${reason}`);
      return { ok: false, reason, degrade: "captures", usage: { ...spent }, ...extra };
    };
    const sub = (suffix: string, engine?: StageContext["engine"], signal?: AbortSignal): StageContext => ({ ...context, runId: `${context.runId}-${suffix}`, started: undefined, resume: undefined, engine, ...(signal ? { signal } : {}) });
    const subFiles = (runId: string) => join(deps.stateDir, "runs", runId, "files", "video");
    const git = deps.git;
    /** The values that the machine gave the apps of this film: looked for on its frames and in its narration, never written anywhere. */
    const appSecrets: Record<string, string> = {};
    const worktree = context.task.worktreePath ?? null;
    const run = async (pack: VideoPack, suffix: string, extra: AgentExtra, engine?: StageContext["engine"], signal?: AbortSignal) => {
      const subContext = sub(suffix, engine, signal);
      const before = worktree ? (await git.head(worktree)).trim() : null;
      let result = await deps.runPack(pack, subContext, extra);
      spent.turns += result.usage?.turns ?? 0;
      spent.costUsd += result.usage?.costUsd ?? 0;
      if (worktree && before !== null) {
        // These runs come after Verify: nothing they commit may reach the branch. The recorder also leaves its
        // demo spec in the worktree, so its run always ends in a reset to the head it found.
        const after = (await git.head(worktree)).trim();
        if (pack === "recording" || after !== before) await git.reset(worktree, before);
        if (after !== before) {
          result = { outcome: "fail", detail: { error: `the ${pack} run changed the branch's history (${before.slice(0, 7)} → ${after.slice(0, 7)}); the worktree was reset to ${before.slice(0, 7)}` } };
        }
      }
      return { result, dir: subFiles(subContext.runId) };
    };
    const tool = async (name: VideoTool, args: string[], signal: AbortSignal = context.signal) => {
      note(`${name}`);
      const limits = await deps.limitsOf?.(context.task.repoPath ?? null, trustOf(context.task));
      const done = await runVideoTool(deps.sandbox, { image: deps.image, id: context.task.id, jobDir, tool: name, args, timeoutMs: TOOL_TIMEOUT[name], signal, ...(limits ? { limits } : {}) });
      return done.ok ? null : `the ${name} job ${done.timedOut ? "timed out" : done.aborted ? "was aborted" : `failed (exit ${done.exitCode})`}`;
    };
    const why = (result: StageResult) => String(result.detail?.reason ?? result.detail?.error ?? result.detail?.summary ?? result.outcome);

    // The voice and the language, from the repository's luna.yaml. The voice becomes one argv element of the narrate job, so only its shape is let through.
    const evidenceConfig = await deps.config?.(context.task.repoPath ?? null).catch(() => null);
    const language = evidenceConfig?.tts.language?.trim().toLowerCase() ?? null;
    if (language !== null && !LANGUAGES.has(language)) return fail(`the video image speaks English only; evidence.tts.language is "${safeLine(evidenceConfig!.tts.language!)}"`);
    let voice: string | null = null;
    const wanted = evidenceConfig?.tts.voice ?? null;
    if (wanted !== null && VOICE.test(wanted)) voice = wanted;
    else if (wanted !== null) note("evidence.tts.voice is not a voice name (like af_heart): ignored, the default voice is used");
    if (voice === null && language === "en-gb") voice = "bf_emma";

    const budgetS = evidenceConfig?.video_budget_s ?? 240;
    const regenerate = evidenceConfig?.regenerate ?? 1;

    // What the browser run left: replayable steps and the chapters.
    const steps: string[] = [];
    let chapters: VideoContext["chapters"] = [];
    if (input.e2eDir) {
      const stepsPath = await trusted(input.e2eDir, "steps.jsonl", SMALL * 10);
      if (stepsPath) steps.push(...(await readRegularFile(stepsPath, SMALL * 10)).split("\n").filter((l) => l.trim() !== "").slice(0, STEPS_CAP));
      const manifest = (await readJson(input.e2eDir, STAGE_FILE.qaManifest, SMALL * 10)) as { video?: { chapters?: { title?: unknown; start?: unknown }[] } } | null;
      const raw = Array.isArray(manifest?.video?.chapters) ? manifest!.video!.chapters! : ((await readJson(input.e2eDir, "chapters.json", SMALL)) as { title?: unknown; start?: unknown }[] | null) ?? [];
      chapters = (Array.isArray(raw) ? raw : []).flatMap((c) => (typeof c?.title === "string" && typeof c.start === "number" ? [{ title: c.title, start: c.start }] : []));
    }
    const base = (over: Partial<VideoContext> = {}): VideoContext => ({
      scenarios: input.scenarios,
      record: input.record,
      pack: input.pack,
      steps,
      chapters,
      target: input.target,
      narration: null,
      timeline: null,
      report: null,
      transcript: null,
      sheets: [],
      fixCards: [],
      budgetS,
      ...over,
    });
    /** The specs that the browser run kept (RFC 0020), from the files that the machine ingested of it: the names of the regular files that are the image's, and their folder. */
    const keptSpecs = async (): Promise<{ dir: string; names: string[] } | null> => {
      if (!input.e2eDir) return null;
      const dir = join(input.e2eDir, "pw");
      const names: string[] = [];
      try {
        if (!(await realpath(dir)).startsWith(`${await realpath(input.e2eDir)}${sep}`)) return null;
        const handle = await opendir(dir);
        try {
          let seen = 0;
          for await (const entry of handle) {
            if (entry.isFile() && QaSpec.shape.name.safeParse(entry.name).success) names.push(entry.name);
            if (++seen >= SPEC_NAMES_MAX) break;
          }
        } finally {
          await handle.close().catch(() => {});
        }
      } catch {
        return null;
      }
      names.sort((a, b) => Number.parseInt(a, 10) - Number.parseInt(b, 10));
      return names.length > 0 ? { dir, names: names.slice(0, QA_SPECS_MAX) } : null;
    };
    const titles = input.scenarios.map((s) => s.title);
    const checklist = input.checklist ?? [];
    const rows = checklistRows(budgetS);
    // At least one second: a budget that has no room for a film fails on the film's own rules, not on a limit below zero.
    const writerS = Math.max(1, Math.floor(budgetS - checklistSeconds(Math.min(checklist.length, rows))));

    await mkdir(jobDir, { recursive: true });
    let reuse = false;
    if (input.previousJobDir) {
      const runs = await realpath(join(deps.stateDir, "runs")).catch(() => null);
      const prev = await realpath(input.previousJobDir).catch(() => null);
      if (runs && prev && !relative(runs, prev).startsWith("..") && (await trusted(prev, "timeline.json", SMALL))) {
        await cp(prev, jobDir, { recursive: true, filter: (src) => src !== join(prev, "runs") });
        reuse = true;
      }
    }

    const scriptRound = async (pack: "video_script" | "video_fix", suffix: string, cards: VideoFixCard[], previous: unknown): Promise<{ timeline: Timeline } | { error: string; rateLimited?: boolean; problems?: string[] }> => {
      // The writer has the film's budget less the checklist that the machine puts after it, and never sees the one of an earlier round: it is not the writer's to correct.
      const earlier = Timeline.safeParse(previous);
      const { result, dir } = await run(pack, suffix, { video: base({ fixCards: cards, timeline: earlier.success ? withoutChecklist(earlier.data) : previous, budgetS: writerS }) });
      if (result.rateLimited) return { error: `${pack} hit a usage limit`, rateLimited: true };
      if (result.outcome !== "pass") return { error: `${pack} ${result.outcome === "escalated" ? "escalated" : "did not finish"}: ${why(result)}` };
      const answer = result.detail?.answer as { timeline?: unknown } | undefined;
      const parsed = Timeline.safeParse((await readJson(dir, "timeline.json", SMALL)) ?? answer?.timeline);
      if (!parsed.success) return { error: `${pack} left no valid timeline: ${parsed.error.issues.slice(0, 3).map((i) => `${i.path.join(".")}: ${i.message}`).join("; ")}` };
      const checked = checkTimeline(parsed.data, { scenarios: titles, maxS: writerS });
      if (checked.errors.length > 0) return { error: `the timeline breaks its rules: ${checked.errors.join("; ")}`, problems: checked.errors };
      const film = withChecklist(parsed.data, checklist, rows);
      await writeFile(join(jobDir, "timeline.json"), JSON.stringify(film, null, 2));
      // The director has no file tool: the script rides in its answer (a file left by an older image is still read).
      const script = await trusted(dir, "script.md", SMALL);
      const text = script ? await readRegularFile(script, SMALL) : typeof (answer as { script?: unknown } | undefined)?.script === "string" ? ((answer as { script: string }).script).slice(0, SMALL) : null;
      if (text !== null) await writeFile(join(jobDir, "script.md"), text);
      return { timeline: film };
    };
    /** Script (or fix) with one more try when the timeline breaks the rules; the second error list rides as cards. */
    const scripted = async (pack: "video_script" | "video_fix", cards: VideoFixCard[], previous: unknown, tag: string) => {
      note(`${pack}`);
      let attempt = await scriptRound(pack, tag, cards, previous);
      if ("error" in attempt && attempt.problems) {
        const asCards = attempt.problems.map((text): VideoFixCard => ({ t: null, scene: null, element: null, text, priority: "P0" }));
        attempt = await scriptRound(pack, `${tag}-2`, [...cards, ...asCards], previous);
      }
      return attempt;
    };

    const narrationOf = async () => {
      const parsed = Narration.safeParse(await readJson(jobDir, "narration/narration.json", NARRATION_MAX));
      return parsed.success ? parsed.data.scenes.map((s) => ({ id: s.id, durationS: s.durationS })) : null;
    };

    /** The voice and the recording at the same time (D6), then compose and measure. A lane that fails aborts the other; the film degrades with the failing lane's reason. Returns an error, or null. */
    const render = async (timeline: Timeline, recordAgain: boolean, tag: string): Promise<{ error: string; rateLimited?: boolean } | null> => {
      // Both lanes answer to one controller, which the stage's own signal also trips.
      const lanes = new AbortController();
      const relay = () => lanes.abort();
      if (context.signal.aborted) lanes.abort();
      else context.signal.addEventListener("abort", relay, { once: true });
      let first: { error: string; rateLimited?: boolean } | null = null;
      const lane = async (work: () => Promise<{ error: string; rateLimited?: boolean } | null>) => {
        const failed = await work().catch((e): { error: string } => ({ error: e instanceof Error ? e.message : String(e) }));
        if (failed && !first) {
          first = failed;
          lanes.abort();
        }
      };
      const voiceArgs = voice === null ? [] : ["--voice", voice];
      // The recorder gets a copy of the timeline, made before the lanes start: `narrate` rewrites the job's own in place.
      const recIn = join(jobDir, "rec-in");
      const narrationLane = async () => {
        let error = await tool("narrate", ["--timeline", "/work/timeline.json", "--out", "/work/narration", ...voiceArgs], lanes.signal);
        if (error) return { error };
        error = await tool("cards", ["--timeline", "/work/timeline.json", "--narration", "/work/narration/narration.json", "--out", "/work/cards"], lanes.signal);
        if (error) return { error };
        return (await narrationOf()) ? null : { error: "the narration job left no narration.json" };
      };
      const recordingLane = async () => {
        note("recording");
        // The machine's own app for this recording: a fresh one each time, as each browser run gets, and closed whatever the recorder does.
        const notStarted = (reason: unknown) => ({ error: `the app did not start for the film: ${safeLine(String(reason ?? "no reason given")).slice(0, 300)}` });
        let opened: OpenAppResult | null = null;
        try {
          opened = input.app ? await input.app(lanes.signal) : null;
        } catch (error) {
          return notStarted(error instanceof Error ? error.message : error);
        }
        if (opened && !opened.ok) return notStarted(opened.detail.reason ?? opened.detail.escalation);
        try {
          // The app can take minutes to start: the voice may have failed since, and then nobody waits for a recording.
          if (lanes.signal.aborted) return { error: "the recording was aborted" };
          if (opened) Object.assign(appSecrets, opened.redactValues);
          return await record(opened);
        } finally {
          await opened?.close().catch(() => {});
        }
      };
      const record = async (opened: Extract<OpenAppResult, { ok: true }> | null) => {
        const specs = await keptSpecs();
        const on = opened ? { alsoJoin: [opened.network], noProxy: opened.aliases, redactValues: opened.redactValues } : {};
        const told = base({ narration: null, timeline, ...(opened ? { target: { ...opened.target, credential: null } } : {}), ...(specs ? { specs: specs.names } : {}) });
        // No narration for the recorder: it paces by the timeline, which is all it is given.
        // The specs go under /evidence: a stage may read only its roots, and that is the one for evidence the machine mounts.
        const { result, dir } = await run("recording", `record${tag}`, { ...on, video: told, mounts: [{ host: recIn, container: "/video-job", readOnly: true }, ...(specs ? [{ host: specs.dir, container: "/evidence/qa-specs", readOnly: true }] : [])] }, undefined, lanes.signal);
        if (result.rateLimited) return { error: "recording hit a usage limit", rateLimited: true };
        const answer = result.detail?.answer as { kind?: string } | undefined;
        if (result.outcome !== "pass" || answer?.kind === "escalated") return { error: `the recording ${result.outcome === "pass" ? "escalated" : result.outcome}: ${why(result)}` };
        const timing = Marks.safeParse(await readJson(dir, "timing.json", SMALL));
        if (!timing.success) return { error: "the recorder left no usable timing.json" };
        const missing = timeline.scenes.filter((s) => s.kind === "demo" && !timing.data.marks.some((m) => m.scene === s.id)).map((s) => s.id);
        if (missing.length > 0) return { error: `the recorder marked no start for scene(s): ${missing.join(", ")}` };
        const recording = await trusted(dir, "recording.webm", RECORDING_MAX);
        if (!recording) return { error: "the recorder left no recording.webm" };
        await copyRegularFile(recording, join(jobDir, "recording.webm"));
        await rm(join(jobDir, SECRET_SHOWN), { force: true });
        // compose reads the recording by its path in the container, which is ours, not the recorder's.
        await writeFile(join(jobDir, "timing.json"), JSON.stringify({ marks: timing.data.marks, videoPath: "/work/recording.webm" }, null, 2));
        return null;
      };
      try {
        if (recordAgain) {
          await mkdir(recIn, { recursive: true });
          await copyRegularFile(join(jobDir, "timeline.json"), join(recIn, "timeline.json"));
        }
        await Promise.all([lane(narrationLane), ...(recordAgain ? [lane(recordingLane)] : [])]);
      } finally {
        context.signal.removeEventListener("abort", relay);
      }
      if (first) return first;
      let error = await tool("compose", ["--job", "/work", "--max-s", String(budgetS)]);
      if (error) return { error };
      error = await tool("measure", ["--video", "/work/walkthrough.mp4", "--timeline", "/work/timeline.json", "--out", "/work/qa", "--max-s", String(budgetS)]);
      if (error) return { error };
      // The text on screen is read after measure. A tool that fails here (an image from before the frames tool) is "could not run", not a broken film.
      await tool("frames", ["--video", "/work/walkthrough.mp4", "--out", "/work/qa"]);
      return null;
    };

    interface Judged {
      shipped: boolean;
      answer: VideoQaAnswer | null;
      measured: VideoFixCard[];
      report: unknown;
      error?: string;
      rateLimited?: boolean;
    }
    let hitKinds: string[] = [];
    let privacyNote: string | null = null;
    const judge = async (timeline: Timeline, tag: string): Promise<Judged> => {
      hitKinds = [];
      privacyNote = null;
      const reportRaw = await readJson(jobDir, "qa/report.json", SMALL * 10);
      const report = Report.safeParse(reportRaw);
      if (!report.success) return { shipped: false, answer: null, measured: [], report: null, error: "the measure job left no usable report.json" };
      const measured = report.data.checks.filter((c) => c.level === "FAIL").map((c): VideoFixCard => ({ t: null, scene: null, element: null, text: `measured ${c.check}: ${c.detail}`, priority: "P0" }));
      // The budget is the host's to hold, whatever the image's own check said.
      const film = (await readJson(jobDir, "meta.json", SMALL)) as { durationS?: unknown } | null;
      if (typeof film?.durationS === "number" && film.durationS > budgetS && !measured.some((m) => m.text.startsWith("measured duration"))) {
        measured.push({ t: null, scene: null, element: null, text: `measured duration: the film runs ${film.durationS}s, over the ${budgetS}s budget`, priority: "P0" });
      }
      const transcriptPath = await trusted(jobDir, "qa/transcript.txt", SMALL);
      const transcript = transcriptPath ? (await readRegularFile(transcriptPath, SMALL)).slice(0, TRANSCRIPT_CAP) : null;
      // What is on screen and in the narration is checked for what must not be shown. A hit is a measured P0 card (its kind and time, never its text).
      const read = await readFrames(deps.fs, jobDir);
      if (!read) return { shipped: false, answer: null, measured, report: reportRaw, error: "the frame check could not run" };
      // A text the tool cut for size was not read whole: the film is not shippable (the kinds it did find are cards below, but never alone enough).
      if (read.some((f) => f.truncated)) return { shipped: false, answer: null, measured, report: reportRaw, error: "the frame check could not read all the text of a frame" };
      const hits = screenFindings([...read.map((f) => ({ ...(f.t !== undefined ? { t: f.t } : {}), ...(f.file !== undefined ? { file: f.file } : {}), text: f.text, ...(f.kinds ? { kinds: f.kinds } : {}) })), ...(transcript !== null ? [{ file: "transcript", text: transcript }] : [])]);
      for (const hit of hits) measured.push({ t: null, scene: null, element: null, text: hit.place === "transcript" ? `a ${hit.kind} is in the narration: do not say it` : `a ${hit.kind} is on screen at ${hit.place}: do not show it`, priority: "P0" });
      hitKinds = [...new Set(hits.map((h) => h.kind))];
      const shown = [...read.filter((f) => showsKnownSecret(f.text, appSecrets)).map((f) => (f.t !== undefined ? `on screen at ${f.t}s` : "on a card")), ...(transcript !== null && showsKnownSecret(transcript, appSecrets) ? ["in the narration"] : [])];
      if (shown.length > 0) {
        await writeFile(join(jobDir, SECRET_SHOWN), "");
        for (const place of new Set(shown)) measured.push({ t: null, scene: null, element: null, text: `a secret of the app is ${place}: do not show it`, priority: "P0" });
        hitKinds.push("a secret of the app");
      }
      // What no pattern decides: asked once per film, only when the patterns found nothing.
      if (hits.length === 0 && shown.length === 0) {
        const repo = context.task.repoPath ?? null;
        const judgedText = await judgePrivacy(deps.decide?.() ?? null, (await deps.overrides?.(repo).catch(() => ({}))) ?? {}, privacyTexts(read), repo, { truth: deps.truth, taskId: context.task.id });
        if (judgedText === "exposed") {
          measured.push({ t: null, scene: null, element: null, text: "the on-screen text may show a credential or personal data: do not show it", priority: "P0" });
          hitKinds = ["credential or personal data"];
        } else if (judgedText === "not_judged") privacyNote = "the on-screen text was not judged";
      }
      const sheets: string[] = [];
      for (const name of ["beats_sheet.jpg", "hook_sheet.jpg", "phone_sheet.jpg"]) if (await trusted(jobDir, `qa/${name}`, 50 * 1024 * 1024)) sheets.push(`/evidence/qa/${name}`);
      // The critic reads the timeline beside the job's other files, at /evidence/timeline.json.
      const extra = (): AgentExtra => ({ video: base({ report: reportRaw, transcript, sheets, timeline, narration: null }), mounts: [{ host: jobDir, container: "/evidence", readOnly: true }] });
      note("video_qa");
      let { result } = await run("video_qa", `critic${tag}`, extra());
      if (result.rateLimited) {
        const fallback = PACKS.video_qa.engines.fallback?.[0];
        if (fallback) ({ result } = await run("video_qa", `critic${tag}-fb`, extra(), fallback));
      }
      if (result.rateLimited) return { shipped: false, answer: null, measured, report: reportRaw, error: "video_qa hit a usage limit", rateLimited: true };
      if (result.outcome !== "pass") return { shipped: false, answer: null, measured, report: reportRaw, error: `video_qa ${result.outcome}: ${why(result)}` };
      const answer = VideoQaAnswer.safeParse(result.detail?.answer);
      if (!answer.success) return { shipped: false, answer: null, measured, report: reportRaw, error: "video_qa gave no usable answer" };
      const a = answer.data;
      const shipped = a.verdict === "ship" && (a.confidence ?? 1) >= CONFIDENCE_MIN && Object.values(a.scores).every((s) => s >= SHIP_SCORE) && !a.defects.some((d) => d.priority === "P0") && measured.length === 0;
      return { shipped, answer: a, measured, report: reportRaw };
    };
    /** The last scene is the machine's: no writer can correct it. */
    const onLastScene = (defect: { scene: string | null }) => defect.scene === timeline.scenes.at(-1)?.id;
    const cardsOf = (j: Judged): VideoFixCard[] => [
      ...(j.answer?.defects.filter((d) => d.priority !== "P2" && !onLastScene(d)).map((d): VideoFixCard => ({ t: d.t, scene: d.scene, element: d.element, text: `${d.symptom}: ${d.fix}`, priority: d.priority })) ?? []),
      ...(j.answer && j.answer.verdict === "ship" && (j.answer.confidence ?? 1) < CONFIDENCE_MIN
        ? [{ t: null, scene: j.answer.weakestScene, element: null, text: `the critic was not sure (confidence ${j.answer.confidence}): check the weakest scene again`, priority: "P1" } as VideoFixCard]
        : []),
      ...j.measured,
    ];

    // ---- the run
    let timeline: Timeline;
    let fixes = 0;
    let recordNext = true;
    if (reuse) {
      const previous = Timeline.safeParse(await readJson(jobDir, "timeline.json", SMALL));
      if (!previous.success) return fail("the earlier film's timeline cannot be read");
      const fixed = await scripted("video_fix", input.fixCards, previous.data, "fix");
      if ("error" in fixed) return fail(fixed.error, { rateLimited: fixed.rateLimited });
      timeline = fixed.timeline;
      fixes = 1;
      recordNext = demoChanged(previous.data, timeline) || (await stat(join(jobDir, SECRET_SHOWN)).then(() => true, () => false));
    } else {
      const first = await scripted("video_script", input.fixCards, null, "script");
      if ("error" in first) return fail(first.error, { rateLimited: first.rateLimited });
      timeline = first.timeline;
    }

    /** A person may see such a film although its critic would still improve it. No measurement failed, nothing on it must be hidden, and no defect is serious. */
    const publishable = (j: Judged) => j.answer !== null && j.measured.length === 0 && !j.answer.defects.some((d) => d.priority === "P0");
    /** The best round that could be published, with its files beside the job: the round after it can come out worse, or not at all. */
    const keptDir = `${jobDir}-kept`;
    let kept: { judged: Judged; rounds: number; timeline: Timeline; privacyNote: string | null } | null = null;
    /** Whether the kept round is the better film: by the critic's mean score, then by its count of defects. */
    const keptIsBetter = (j: Judged): boolean => {
      if (!kept) return false;
      const mean = (x: Judged) => { const all = Object.values(x.answer!.scores); return all.reduce((a, b) => a + b, 0) / all.length; };
      const gap = mean(kept.judged) - mean(j);
      return gap !== 0 ? gap > 0 : kept.judged.answer!.defects.length < j.answer!.defects.length;
    };
    let rounds = 0;
    /** Ends the film for `reason`. A round that was kept goes out in its place, after a usage limit too: a retry of the stage would spend all of it again for a film that we have. */
    const stop = async (reason: string, extra: { video?: PackVideo; rateLimited?: boolean } = {}): Promise<VideoOutcome> => {
      if (!kept || context.signal.aborted) return fail(reason, extra);
      // The worse round goes aside first: a rename that fails must not leave the job with no film at all.
      const worse = `${jobDir}-worse`;
      await rename(jobDir, worse);
      await rename(keptDir, jobDir);
      await rm(worse, { recursive: true, force: true });
      timeline = kept.timeline;
      privacyNote = kept.privacyNote;
      note(`the round before is kept: ${reason}`);
      return finish(kept.judged, kept.rounds, "one_more_pass");
    };

    let judged: Judged;
    const film = async (): Promise<VideoOutcome> => {
      for (;;) {
        const rendered = await render(timeline, recordNext, fixes > 0 ? `-${fixes + 1}` : "");
        if (rendered) return stop(rendered.error, { rateLimited: rendered.rateLimited });
        judged = await judge(timeline, fixes > 0 ? `-${fixes + 1}` : "");
        rounds++;
        if (judged.error && !judged.answer) return stop(judged.error, { rateLimited: judged.rateLimited });
        if (judged.shipped) return finish(judged, rounds, "ship");
        if (fixes >= regenerate) {
          if (publishable(judged)) return keptIsBetter(judged) ? stop("the critic liked it better") : finish(judged, rounds, "one_more_pass");
          const weakest = judged.answer?.weakestScene ?? "unknown";
          return stop(`the critic did not pass the ${fixes === 1 ? "second" : `last (${rounds})`} round: ${weakest}${hitKinds.length > 0 ? `; still on screen: ${hitKinds.join(", ")}` : ""}`, { video: await packVideo(judged, rounds, "degraded") });
        }
        const machines = judged.answer?.defects.find((d) => d.priority !== "P2" && onLastScene(d));
        if (machines && cardsOf(judged).length === 0) {
          if (publishable(judged)) return finish(judged, rounds, "one_more_pass");
          return stop(`the critic did not pass the machine's own last scene: ${safeLine(machines.symptom).slice(0, 200)}`, { video: await packVideo(judged, rounds, "degraded") });
        }
        if (publishable(judged) && !keptIsBetter(judged)) {
          await rm(keptDir, { recursive: true, force: true });
          await cp(jobDir, keptDir, { recursive: true });
          kept = { judged, rounds, timeline, privacyNote };
        }
        const fixed = await scripted("video_fix", [...input.fixCards, ...cardsOf(judged)], timeline, fixes === 0 ? "fix" : `fix${fixes + 1}`);
        if ("error" in fixed) return stop(fixed.error, { rateLimited: fixed.rateLimited });
        recordNext = demoChanged(timeline, fixed.timeline);
        timeline = fixed.timeline;
        fixes++;
      }
    };
    try {
      return await film();
    } finally {
      await rm(keptDir, { recursive: true, force: true }).catch(() => {});
    }

    async function finish(j: Judged, count: number, verdict: "ship" | "one_more_pass"): Promise<VideoOutcome> {
      const video = await packVideo(j, count, verdict);
      const media: Media[] = [];
      for (const [rel, kind, label] of [
        ["walkthrough.mp4", "video", "walkthrough.mp4"],
        ["cover.jpg", "cover", "cover.jpg"],
        ["captions.srt", "captions", "captions.srt"],
        ["captions.vtt", "captions", "captions.vtt"],
        ["chapters.json", "report", "chapters.json"],
        ["qa/transcript.txt", "report", "transcript.txt"],
        ["meta.json", "report", "meta.json"],
        ["qa/beats_sheet.jpg", "screenshot", "beats_sheet.jpg"],
      ] as const) {
        const path = await trusted(jobDir, rel, RECORDING_MAX);
        if (path) media.push({ kind, label, url: path });
      }
      note(`ready after ${count} round${count === 1 ? "" : "s"}${verdict === "ship" ? "" : ", with points that the critic would still improve"}`);
      return { ok: true, video, media, jobDir, usage: { ...spent }, ...(privacyNote ? { note: privacyNote } : {}) };
    }

    async function packVideo(j: Judged, count: number, verdict: "ship" | "one_more_pass" | "degraded"): Promise<PackVideo> {
      const meta = (await readJson(jobDir, "meta.json", SMALL)) as { durationS?: unknown } | null;
      const transcriptPath = await trusted(jobDir, "qa/transcript.txt", SMALL);
      return {
        file: "walkthrough.mp4",
        durationS: typeof meta?.durationS === "number" ? meta.durationS : timeline.meta.dur,
        verdict,
        scores: j.answer?.scores ?? {},
        defects: (j.answer?.defects ?? []).map((d) => ({ priority: d.priority, t: d.t, scene: d.scene, element: d.element, symptom: d.symptom, fix: d.fix })),
        rounds: count,
        ...(j.answer?.confidence !== undefined ? { confidence: j.answer.confidence } : {}),
        ...(transcriptPath ? { transcript: (await readRegularFile(transcriptPath, SMALL)).slice(0, 4000) } : {}),
      };
    }
  };
}

/** Whether a fix changed what the recording shows: a demo scene added, dropped or re-worded. */
function demoChanged(before: Timeline, after: Timeline): boolean {
  const key = (t: Timeline) => JSON.stringify(t.scenes.filter((s) => s.kind === "demo").map((s) => [s.id, s.title, s.text]));
  return key(before) !== key(after);
}
