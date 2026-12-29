// The Playwright Test reporter of the QA image (RFC 0020). The e2e agent writes one spec for each scenario, `<n>-<slug>.spec.ts`; this code
// decides what the run leaves, so the packet has the same names on each run: `trace-<n>.zip`, `scenario-<n>-<slug>.png`, the videos joined in
// scenario order as `qa-recording.webm`, and `pw/results.json` with each scenario's status, its error and the second where it starts in the
// recording. The agent reads that file to write the manifest; it does not measure a video or copy a file itself. Playwright's own copies go.
import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";

export const QA_DIR = process.env.QA_DIR ?? "/out/files/qa";
const ERROR_MAX = 2000;
const ANSI = /\u001b\[[0-9;]*[A-Za-z]/g;

/** The number and the slug of a scenario's spec, from its file name; null for another name. The slug ends up in a file name, so it is checked by pattern. */
export function scenarioOf(file) {
  const m = /^([1-9]\d{0,2})-([a-z0-9][a-z0-9-]{0,59})\.spec\.[cm]?[jt]s$/.exec(basename(file));
  return m ? { n: Number(m[1]), slug: m[2] } : null;
}

/** Where each scenario starts in the joined recording: the sum of the lengths before it. */
export function chaptersOf(rows) {
  let start = 0;
  return rows.map(({ title, seconds }) => {
    const chapter = { title, start: Math.round(start * 100) / 100 };
    start += seconds;
    return chapter;
  });
}

export default class QaReporter {
  constructor({ dir = QA_DIR, run = spawnSync } = {}) {
    this.dir = dir;
    this.run = run;
    this.rows = [];
  }

  /** The `line` reporter beside this one prints the progress. */
  printsToStdio() {
    return false;
  }

  onTestEnd(test, result) {
    const id = scenarioOf(test.location.file);
    if (!id) return;
    const file = (name) => result.attachments.find((a) => a.name === name && a.path)?.path ?? null;
    const keep = (from, name) => {
      if (!from) return null;
      copyFileSync(from, join(this.dir, name));
      return name;
    };
    mkdirSync(this.dir, { recursive: true });
    const message = result.error?.message;
    this.rows.push({
      n: id.n,
      title: test.title,
      spec: basename(test.location.file),
      status: result.status,
      durationMs: result.duration,
      error: typeof message === "string" ? message.replace(ANSI, "").slice(0, ERROR_MAX) : null,
      screenshot: keep(file("screenshot"), `scenario-${id.n}-${id.slug}.png`),
      trace: keep(file("trace"), `trace-${id.n}.zip`),
      video: file("video"),
    });
  }

  /** The length of a video in seconds, as ffprobe reads it; null when it does not. */
  seconds(video) {
    const probe = this.run("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", video], { encoding: "utf8" });
    const seconds = probe.status === 0 ? Number(String(probe.stdout).trim()) : Number.NaN;
    return Number.isFinite(seconds) && seconds > 0 ? seconds : null;
  }

  onEnd() {
    const rows = this.rows.sort((a, b) => a.n - b.n);
    const lengths = rows.map((row) => (row.video ? this.seconds(row.video) : null));
    // One video with no length would shift every chapter after it: then there is no joined recording, and the agent says so in the manifest.
    let recording = null;
    if (rows.length > 0 && lengths.every((s) => s !== null)) {
      const list = join(this.dir, "pw", "results", "list.txt");
      mkdirSync(join(this.dir, "pw", "results"), { recursive: true });
      writeFileSync(list, rows.map((row) => `file '${row.video.replace(/'/g, "'\\''")}'\n`).join(""));
      const joined = this.run("ffmpeg", ["-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", list, "-c", "copy", join(this.dir, "qa-recording.webm")], { encoding: "utf8" });
      if (joined.status === 0) recording = "qa-recording.webm";
    }
    const chapters = recording ? chaptersOf(rows.map((row, i) => ({ title: row.title, seconds: lengths[i] }))) : [];
    const scenarios = rows.map(({ video: _video, ...row }, i) => ({ ...row, start: chapters[i]?.start ?? null }));
    mkdirSync(join(this.dir, "pw"), { recursive: true });
    writeFileSync(join(this.dir, "pw", "results.json"), `${JSON.stringify({ recording, scenarios }, null, 2)}\n`);
  }

  /** Playwright's own folder (the config's `outputDir`) holds each picture, video and trace a second time. Evidence reads every picture of the
   *  packet and publishes the first ones by name: those copies would take the places of the scenarios' own. Playwright writes there until `onEnd` is over. */
  onExit() {
    rmSync(join(this.dir, "pw", "results"), { recursive: true, force: true });
  }
}
