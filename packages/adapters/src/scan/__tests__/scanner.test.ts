import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import type { SandboxRun } from "@hardness/application/shared";
import { dockerScanner } from "../scanner.ts";

const git = (cwd: string, ...args: string[]): string => execFileSync("git", ["-C", cwd, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", ...args], { encoding: "utf8" }).trim();

function setup(answer: (run: SandboxRun) => { exitCode?: number; report?: unknown } = () => ({})) {
  const dir = realpathSync(mkdtempSync(join(tmpdir(), "scanner-")));
  const repo = join(dir, "repo");
  mkdirSync(repo);
  git(repo, "init", "-q", "-b", "main");
  writeFileSync(join(repo, "a.txt"), "one\n");
  git(repo, "add", "-A");
  git(repo, "commit", "-qm", "one");
  // As a card's repository: bare, and it borrows the person's objects.
  const card = join(dir, "card.git");
  execFileSync("git", ["init", "-q", "--bare", card]);
  writeFileSync(join(card, "objects", "info", "alternates"), `${join(repo, ".git", "objects")}\n`);
  const head = git(repo, "rev-parse", "HEAD");
  const runs: SandboxRun[] = [];
  const seen: string[] = [];
  const stateDir = join(dir, "state");
  const scanner = dockerScanner({
    stateDir,
    image: "scan:1",
    imageId: async () => "sha256:1",
    objects: async () => join(card, "objects"),
    sandbox: async (run) => {
      runs.push(run);
      seen.push(execFileSync("git", [`--git-dir=${run.worktree}`, "show", `${run.input.head as string}:a.txt`], { encoding: "utf8" }));
      const { exitCode = 0, report = { schema: 1, head: run.input.head, base: run.input.base ?? null, tools: { osv: { state: "ran" } }, findings: [] } } = answer(run);
      mkdirSync(join(run.runDir, "out"), { recursive: true });
      writeFileSync(join(run.runDir, "out", "report.json"), JSON.stringify(report));
      return { exitCode, timedOut: false, aborted: false, transcriptPath: "" };
    },
  });
  return { scanner, runs, seen, head, repo, card, stateDir };
}
const job = (head: string, over = {}) => ({ source: { workspace: "/w/card" }, head, base: null, tools: ["osv" as const], db: "/state/scan-db/1", ...over });

describe("dockerScanner", () => {
  it("scans with no network, no credential and every mount read-only, over a repository that only borrows objects", async () => {
    const { scanner, runs, seen, head, repo, card } = setup();
    expect((await scanner.scan(job(head))).tools).toEqual({ osv: { state: "ran" } });
    expect(seen).toEqual(["one\n"]);
    expect(runs[0]).toMatchObject({ image: "scan:1", networkNone: true, writable: false, gitDir: null, credential: { env: {}, mounts: [] } });
    const objects = [join(card, "objects"), join(repo, ".git", "objects")];
    expect(runs[0]!.mounts).toEqual([{ host: "/state/scan-db/1", container: "/db", readOnly: true }, ...objects.map((o) => ({ host: o, container: o, readOnly: true }))]);
  });

  it("leaves nothing of a scan behind, whatever its end", async () => {
    const { scanner, runs, head } = setup(() => ({ exitCode: 1 }));
    await expect(scanner.scan(job(head))).rejects.toThrow("the scan ended with 1");
    expect(existsSync(runs[0]!.runDir)).toBe(false);
  });

  it("refuses a report of another change, and one that is not a report", async () => {
    const other = setup(() => ({ report: { schema: 1, head: "b".repeat(40), base: null, tools: {}, findings: [] } }));
    await expect(other.scanner.scan(job(other.head))).rejects.toThrow("another change");
    const none = setup(() => ({ report: { findings: "x" } }));
    await expect(none.scanner.scan(job(none.head))).rejects.toThrow();
  });

  it("keeps one key for the findings' names, that only the person can read", async () => {
    const { scanner, runs, head, stateDir } = setup();
    await scanner.scan(job(head));
    await scanner.scan(job(head));
    expect(runs[0]!.input.salt).toBe(runs[1]!.input.salt);
    expect(readFileSync(join(stateDir, "scan-salt"), "utf8")).toBe(runs[0]!.input.salt);
    expect(statSync(join(stateDir, "scan-salt")).mode & 0o777).toBe(0o600);
    expect(await scanner.version()).not.toContain(runs[0]!.input.salt as string);
  });

  it("says how to get the image when it is not there", async () => {
    const scanner = dockerScanner({ stateDir: mkdtempSync(join(tmpdir(), "scanner-")), image: "scan:1", imageId: async () => Promise.reject(new Error("no such image")), sandbox: async () => Promise.reject(new Error("not called")) });
    await expect(scanner.version()).rejects.toThrow("the scan image scan:1 is not on this machine: run pnpm images");
  });
});
