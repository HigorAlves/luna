import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, beforeEach, describe, expect, it } from "vitest";

import QaReporter, { chaptersOf, scenarioOf } from "./qa-reporter.mjs";

const root = mkdtempSync(join(tmpdir(), "qa-reporter-"));
afterAll(() => rmSync(root, { recursive: true, force: true }));
let dir = "";
let n = 0;
beforeEach(() => {
  dir = join(root, String(++n));
  mkdirSync(join(dir, "pw", "results"), { recursive: true });
});

/** A finished test as Playwright hands it to a reporter, with its files on disk. */
function finished(file: string, title: string, status: string, has: string[] = ["video", "trace", "screenshot"], error?: string) {
  const attachments = has.map((name) => {
    const path = join(dir, "pw", "results", `${file}-${name}`);
    writeFileSync(path, name);
    return { name, path, contentType: "x" };
  });
  return [{ title, location: { file: join(dir, "pw", file), line: 2, column: 5 } }, { status, duration: 1500, attachments, ...(error ? { error: { message: error } } : {}) }] as const;
}

/** ffprobe answers each video's length, ffmpeg writes the joined file: both are recorded. */
function tools(seconds: Record<string, string>, fail = false) {
  const calls: string[][] = [];
  /** The list of videos that each ffmpeg call read: the file is gone when the run ends. */
  const lists: string[] = [];
  const run = (cmd: string, args: string[]) => {
    calls.push([cmd, ...args]);
    if (cmd === "ffprobe") return { status: 0, stdout: seconds[args.at(-1)!.split("/").at(-1)!] ?? "" };
    lists.push(readFileSync(args[args.indexOf("-i") + 1]!, "utf8"));
    if (!fail) writeFileSync(args.at(-1)!, "joined");
    return { status: fail ? 1 : 0, stdout: "" };
  };
  return { calls, lists, run };
}

const results = () => JSON.parse(readFileSync(join(dir, "pw", "results.json"), "utf8"));

describe("the names of a scenario's spec", () => {
  it("reads the number and the slug from the file name", () => {
    expect(scenarioOf("/out/files/qa/pw/2-a-coupon-lowers-the-total.spec.ts")).toEqual({ n: 2, slug: "a-coupon-lowers-the-total" });
    expect(scenarioOf("12-x.spec.mjs")).toEqual({ n: 12, slug: "x" });
  });

  it("answers null for a file that is not named so, and for a slug that could leave the folder", () => {
    for (const file of ["coupon.spec.ts", "1-.spec.ts", "0-x.spec.ts", "1-a b.spec.ts", "1-..%2fx.spec.ts", "1-x.test.ts"]) expect(scenarioOf(file), file).toBeNull();
  });
});

describe("the chapters of the joined recording", () => {
  it("start each scenario at the sum of the lengths before it", () => {
    expect(chaptersOf([{ title: "A", seconds: 2.5 }, { title: "B", seconds: 4 }, { title: "C", seconds: 1 }])).toEqual([{ title: "A", start: 0 }, { title: "B", start: 2.5 }, { title: "C", start: 6.5 }]);
  });
});

describe("the reporter of the QA image", () => {
  it("copies each scenario's trace and screenshot under the names of the packet, joins the videos in scenario order and writes what happened", () => {
    const { calls, lists, run } = tools({ "1-first.spec.ts-video": "2.5\n", "2-second.spec.ts-video": "4.04\n" });
    const reporter = new QaReporter({ dir, run });
    reporter.onTestEnd(...finished("2-second.spec.ts", "The second scenario", "failed", undefined, "\u001b[31mexpect(locator).toHaveText\u001b[39m failed"));
    reporter.onTestEnd(...finished("1-first.spec.ts", "The first scenario", "passed"));
    reporter.onEnd();
    expect(readFileSync(join(dir, "trace-1.zip"), "utf8")).toBe("trace");
    expect(readFileSync(join(dir, "scenario-2-second.png"), "utf8")).toBe("screenshot");
    expect(lists).toEqual([`file '${join(dir, "pw", "results", "1-first.spec.ts-video")}'\nfile '${join(dir, "pw", "results", "2-second.spec.ts-video")}'\n`]);
    expect(calls.at(-1)).toEqual(["ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", join(dir, "pw", "results", "list.txt"), "-c", "copy", join(dir, "qa-recording.webm")]);
    expect(results()).toEqual({
      recording: "qa-recording.webm",
      scenarios: [
        { n: 1, title: "The first scenario", spec: "1-first.spec.ts", status: "passed", durationMs: 1500, error: null, screenshot: "scenario-1-first.png", trace: "trace-1.zip", start: 0 },
        { n: 2, title: "The second scenario", spec: "2-second.spec.ts", status: "failed", durationMs: 1500, error: "expect(locator).toHaveText failed", screenshot: "scenario-2-second.png", trace: "trace-2.zip", start: 2.5 },
      ],
    });
  });

  it("leaves none of Playwright's own files in the packet: Evidence would publish each picture twice", () => {
    const reporter = new QaReporter({ dir, ...tools({ "1-first.spec.ts-video": "2\n" }) });
    reporter.onTestEnd(...finished("1-first.spec.ts", "The first scenario", "passed"));
    reporter.onEnd();
    expect(existsSync(join(dir, "pw", "results"))).toBe(true);
    reporter.onExit();
    expect(existsSync(join(dir, "pw", "results"))).toBe(false);
    expect(readdirSync(join(dir, "pw"))).toEqual(["results.json"]);
    expect(readdirSync(dir).sort()).toEqual(["pw", "qa-recording.webm", "scenario-1-first.png", "trace-1.zip"]);
  });

  it("runs the specs that it can name, and no other: the config's pattern is the reporter's", () => {
    const pattern = /testMatch: (\/.+\/),\n/.exec(readFileSync(join(import.meta.dirname, "qa-playwright.config.mjs"), "utf8"))![1]!;
    const runs = new RegExp(pattern.slice(1, -1));
    for (const file of ["1-x.spec.ts", "12-a-b.spec.mjs", "999-x.spec.ts", "0-x.spec.ts", "1--x.spec.ts", "1000-x.spec.ts", `1-${"a".repeat(61)}.spec.ts`, "coupon.spec.ts", "x1-a.spec.ts"]) {
      expect(runs.test(`/out/files/qa/pw/${file}`), file).toBe(scenarioOf(file) !== null);
    }
  });

  it("writes no recording and no chapter start when a video is missing or its length cannot be read", () => {
    const missing = new QaReporter({ dir, ...tools({}) });
    missing.onTestEnd(...finished("1-first.spec.ts", "The first scenario", "passed", ["trace"]));
    missing.onEnd();
    expect(results()).toMatchObject({ recording: null, scenarios: [{ n: 1, screenshot: null, trace: "trace-1.zip", start: null }] });
    expect(existsSync(join(dir, "qa-recording.webm"))).toBe(false);
  });

  it("writes no recording when ffmpeg fails", () => {
    const reporter = new QaReporter({ dir, run: tools({ "1-first.spec.ts-video": "2\n" }, true).run });
    reporter.onTestEnd(...finished("1-first.spec.ts", "The first scenario", "passed"));
    reporter.onEnd();
    expect(results()).toMatchObject({ recording: null, scenarios: [{ start: null }] });
  });

  it("leaves a test in a file with another name out of the packet, and caps a long error", () => {
    const reporter = new QaReporter({ dir, ...tools({ "1-first.spec.ts-video": "1\n" }) });
    reporter.onTestEnd(...finished("helper.spec.ts", "Not a scenario", "passed"));
    reporter.onTestEnd(...finished("1-first.spec.ts", "The first scenario", "timedOut", undefined, "x".repeat(5000)));
    reporter.onEnd();
    expect(results().scenarios).toHaveLength(1);
    expect(results().scenarios[0].error).toHaveLength(2000);
  });
});
