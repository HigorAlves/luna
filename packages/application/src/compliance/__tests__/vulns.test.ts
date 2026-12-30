import { mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import type { ScanFinding, ScanTool, VulnTriageContext } from "@hardness/contracts";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { type CodeScanningAlert, type DependabotAlert, GitHubError } from "@application/shared/github.ts";
import { POLICY_PATH, Vulns } from "../vulns.ts";
import { WikiError } from "../wiki.ts";

let stateDir: string;
beforeEach(() => {
  stateDir = mkdtempSync(join(tmpdir(), "vulns-"));
});

const dependabot = (over: Partial<DependabotAlert> = {}): DependabotAlert => ({
  number: 7,
  package: "lodash",
  ecosystem: "npm",
  severity: "high",
  manifestPath: "pnpm-lock.yaml",
  vulnerableRange: ">= 4.0.0, < 4.17.21",
  patchedVersion: "4.17.21",
  ghsa: "GHSA-aaaa",
  cve: null,
  summary: "Prototype pollution",
  url: "https://github.com/acme/web/security/dependabot/7",
  createdAt: "2026-11-01T00:00:00Z",
  ...over,
});
const scanning = (over: Partial<CodeScanningAlert> = {}): CodeScanningAlert => ({
  number: 3,
  rule: "js/sql-injection",
  severity: "critical",
  tool: "CodeQL",
  path: "src/db.ts",
  cwe: [],
  url: "https://github.com/acme/web/security/code-scanning/3",
  createdAt: "2026-11-02T00:00:00Z",
  ...over,
});

const answer = (over: Record<string, unknown> = {}) => ({ deadline: "2026-12-01", needs_decision: false, title: "Bump lodash to 4.17.21", goal: "Close alert 7.", acceptance_criteria: ["The alert closes"], reason: "A patch bump.", ...over });

const ALL: ScanTool[] = ["gitleaks", "osv", "trivy", "semgrep"];
const vulnerable = (over: Partial<ScanFinding> = {}): ScanFinding => ({
  tool: "osv",
  rule: "GHSA-aaaa",
  path: "pnpm-lock.yaml",
  line: 1,
  severity: "high",
  title: "lodash 4.17.15 has a known vulnerability: GHSA-aaaa",
  detail: "Prototype pollution. Fixed in 4.17.21.",
  key: "1".repeat(32),
  cwe: [],
  url: "https://osv.dev/vulnerability/GHSA-aaaa",
  package: { name: "lodash", version: "4.17.15", ecosystem: "npm", ids: ["CVE-2021-1", "GHSA-aaaa"], fixed: ["4.17.21"] },
  ...over,
});
const inCode = (path: string, over: Partial<ScanFinding> = {}): ScanFinding => ({ tool: "semgrep", rule: "no-eval", path, line: 3, severity: "high", title: "eval runs text", detail: "eval runs text as code", key: "2".repeat(32), cwe: ["CWE-95"], url: null, ...over });

interface Fakes {
  /** What the daily scan answers: null when it is off. Absent: the machine has no daily scan. */
  daily?: { findings: ScanFinding[]; read: ScanTool[] } | null | Error;
  dependabot?: DependabotAlert[] | "unknown" | Error;
  scanning?: CodeScanningAlert[] | "unknown";
  policy?: string | Error | null;
  triage?: (context: VulnTriageContext) => Promise<unknown>;
  now?: string;
  repoPath?: string | null;
  /** The safety screen: a verdict for each text, by the text itself. */
  screen?: (text: { key: string; title: string; description: string }) => Promise<{ verdict: "safe" | "suspicious" | "unsafe" }>;
}
function build(fakes: Fakes = {}) {
  const state: { dependabot: DependabotAlert[] | "unknown" | Error; scanning: CodeScanningAlert[] | "unknown"; now: string; daily: Fakes["daily"] } = { daily: fakes.daily, dependabot: fakes.dependabot ?? [], scanning: fakes.scanning ?? [], now: fakes.now ?? "2026-11-16T10:00:00Z" };
  const github = {
    dependabotAlerts: vi.fn(async (_slug: string) => {
      if (state.dependabot instanceof Error) throw state.dependabot;
      return state.dependabot;
    }),
    codeScanningAlerts: vi.fn(async (_slug: string) => state.scanning),
  };
  const wiki = {
    readPages: vi.fn(async (_slug: string, prefix: string) => {
      if (fakes.policy instanceof Error) throw fakes.policy;
      return fakes.policy == null ? [] : [{ path: prefix, text: fakes.policy }];
    }),
  };
  const triage = vi.fn(fakes.triage ?? (async (_context: VulnTriageContext) => answer()));
  let made = 0;
  /** Where each card is; a card nobody touched is a draft, and null is a card that was deleted. */
  const cards = new Map<string, string | null>();
  const pipeline = {
    createTask: vi.fn(async (_input: unknown) => ({ id: `card-${++made}` })),
    record: vi.fn(async (_id: string, _kind: string, _payload: Record<string, unknown>) => {}),
    archive: vi.fn(async (id: string, _reason: string, _options?: unknown) => void cards.set(id, "archived")),
  };
  const log = vi.fn();
  const comment = vi.fn(async (_id: string, _body: string, _once: string) => {});
  const screen = vi.fn(fakes.screen ?? (async () => ({ verdict: "safe" as const })));
  const vulns = new Vulns({
    github: github as never,
    wiki,
    triage,
    pipeline: pipeline as never,
    stateOf: async (id) => (cards.has(id) ? (cards.get(id) as never) : "draft"),
    comment,
    repos: async () => ["acme/web"],
    repoPathOf: async () => (fakes.repoPath === undefined ? "/repos/web" : fakes.repoPath),
    stateDir,
    log,
    now: () => new Date(state.now),
    ...(fakes.screen ? { screen: screen } : {}),
    ...(fakes.daily === undefined
      ? {}
      : {
          dailyScan: async () => {
            if (state.daily instanceof Error) throw state.daily;
            return state.daily ?? null;
          },
        }),
  });
  return { vulns, github, wiki, triage, pipeline, log, state, screen, cards, comment };
}
const stateFile = () => JSON.parse(readFileSync(join(stateDir, "compliance", "vulns", "acme__web.json"), "utf8"));

describe("the vulnerability job", () => {
  it("turns a new alert into a card: the triage's title, goal and criteria, the alert as its source, the lane in its text", async () => {
    const { vulns, pipeline, triage, wiki } = build({ dependabot: [dependabot()], policy: "High: 14 days." });
    await vulns.tick();
    expect(wiki.readPages).toHaveBeenCalledWith("acme/web", POLICY_PATH);
    const context = triage.mock.calls[0]![0];
    expect(context).toMatchObject({ repo: "acme/web", today: "2026-11-16", policy: { path: POLICY_PATH, text: "High: 14 days." }, alert: { source: "dependabot", number: 7, severity: "high", package: "lodash", patchedVersion: "4.17.21", title: "Prototype pollution", rule: null } });
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
    expect(pipeline.createTask.mock.calls[0]![0]).toMatchObject({ noJiraDetection: true });
    const task = pipeline.createTask.mock.calls[0]![0] as { title: string; description: string; criteria: string[]; repoPath: string; source: unknown; hints: unknown; originMachine: string };
    expect(task).toMatchObject({ title: "Bump lodash to 4.17.21", criteria: ["The alert closes"], repoPath: "/repos/web", originMachine: "automation", hints: { kind: "security" } });
    expect(task.source).toMatchObject({ kind: "github_alert", repo: "acme/web", alert: 7, tool: "dependabot", url: "https://github.com/acme/web/security/dependabot/7" });
    expect(task.source).not.toHaveProperty("number");
    expect((task.source as { labels?: string[] }).labels ?? []).not.toContain("security");
    expect(task.description).toContain("Close alert 7.");
    expect(task.description).toContain("Lane: fast");
    expect(task.description).toContain("Deadline: 2026-12-01");
    expect(stateFile()).toEqual({ schema: 1, alerts: { "dependabot:7": { cardId: "card-1", deadline: "2026-12-01", lane: "fast", severity: "high", overdue: false } } });
  });

  it("takes the deadline from the policy's date when the model reads one, else the default; the model is not handed the default", async () => {
    const none = build({ dependabot: [dependabot()], triage: async () => answer({ deadline: "2027-06-01" }) });
    await none.vulns.tick();
    expect(none.triage.mock.calls[0]![0]).toMatchObject({ policy: null });
    expect(none.triage.mock.calls[0]![0]).not.toHaveProperty("defaultDeadline");
    expect((none.pipeline.createTask.mock.calls[0]![0] as { description: string }).description).toContain("Deadline: 2026-12-01");
    expect(stateFile().alerts["dependabot:7"].deadline).toBe("2026-12-01");
    stateDir = mkdtempSync(join(tmpdir(), "vulns-"));
    const silent = build({ dependabot: [dependabot()], policy: "Nothing on timing.", triage: async () => answer({ deadline: null }) });
    await silent.vulns.tick();
    expect(stateFile().alerts["dependabot:7"].deadline).toBe("2026-12-01");
  });

  it("sets the lane and the severity by code, never from the model", async () => {
    const { vulns, pipeline } = build({ dependabot: [dependabot({ severity: "medium", patchedVersion: "5.0.0" })], triage: async () => answer({ lane: "fast", severity: "critical" }) });
    await vulns.tick();
    expect(stateFile().alerts["dependabot:7"]).toMatchObject({ lane: "full", severity: "medium" });
    expect((pipeline.createTask.mock.calls[0]![0] as { description: string }).description).toContain("Severity: medium");
  });

  it("holds a lane when the model says the fix needs the person's decision", async () => {
    const { vulns, pipeline } = build({ dependabot: [dependabot()], triage: async () => answer({ needs_decision: true }) });
    await vulns.tick();
    expect(stateFile().alerts["dependabot:7"].lane).toBe("hold");
    expect((pipeline.createTask.mock.calls[0]![0] as { description: string }).description).toContain("advice: a person should decide first");
  });

  it("labels a card security only for a critical alert, so a routine bump is not triaged up to P0", async () => {
    const labelsFor = async (severity: string) => {
      stateDir = mkdtempSync(join(tmpdir(), "vulns-"));
      const { vulns, pipeline } = build({ dependabot: [dependabot({ severity: severity as "high" })], triage: async () => answer() });
      await vulns.tick();
      return (pipeline.createTask.mock.calls[0]![0] as { source: { labels?: string[] } }).source.labels ?? [];
    };
    expect(await labelsFor("critical")).toEqual(["security"]);
    for (const severity of ["high", "medium", "low"]) expect(await labelsFor(severity)).not.toContain("security");
  });

  it("reads code-scanning alerts too, and a hold card says the lane is advice and nothing holds it", async () => {
    const { vulns, pipeline, triage } = build({ scanning: [scanning()], triage: async () => answer({ title: "Fix SQL injection in db.ts" }) });
    await vulns.tick();
    expect(triage.mock.calls[0]![0].alert).toMatchObject({ source: "code_scanning", number: 3, rule: "js/sql-injection", tool: "CodeQL", path: "src/db.ts", title: "js/sql-injection", package: null });
    const task = pipeline.createTask.mock.calls[0]![0] as { description: string; source: unknown };
    expect(task.source).toMatchObject({ kind: "github_alert", tool: "code_scanning", alert: 3 });
    expect(task.description).toContain("Lane: hold");
    expect(task.description).toMatch(/the machine does not hold the card/i);
  });

  it("a wiki without the policy, or one that cannot be read, is a null policy: the triage still runs", async () => {
    for (const policy of [null, new WikiError("no wiki")]) {
      stateDir = mkdtempSync(join(tmpdir(), "vulns-"));
      const { vulns, triage } = build({ dependabot: [dependabot()], policy });
      await vulns.tick();
      expect(triage.mock.calls[0]![0].policy).toBeNull();
    }
  });

  it("makes no second card for an alert it has seen, and drops an alert that closed", async () => {
    const { vulns, pipeline, triage, state } = build({ dependabot: [dependabot(), dependabot({ number: 8 })] });
    await vulns.tick();
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(2);
    expect(triage).toHaveBeenCalledTimes(2);
    state.dependabot = [dependabot()];
    await vulns.tick();
    expect(Object.keys(stateFile().alerts)).toEqual(["dependabot:7"]);
  });

  describe("an alert that GitHub no longer shows as open", () => {
    const one = async () => {
      const b = build({ dependabot: [dependabot()] });
      await b.vulns.tick();
      return b;
    };

    it("archives its card when nobody has started it, and says why on the card's log", async () => {
      const { vulns, pipeline, comment, state } = await one();
      state.dependabot = [];
      await vulns.tick();
      expect(pipeline.archive.mock.calls).toEqual([["card-1", "alert_closed", { onlyFrom: new Set(["draft"]) }]]);
      expect(pipeline.record).toHaveBeenCalledWith("card-1", "compliance.alert_closed", { key: "dependabot:7", repo: "acme/web" });
      expect(comment).not.toHaveBeenCalled();
      expect(stateFile().alerts).toEqual({});
    });

    it("leaves a card that work has started on, and tells the person once", async () => {
      const { vulns, pipeline, comment, cards, state } = await one();
      cards.set("card-1", "implementing");
      state.dependabot = [];
      await vulns.tick();
      await vulns.tick();
      expect(pipeline.archive).not.toHaveBeenCalled();
      expect(comment).toHaveBeenCalledTimes(1);
      expect(comment).toHaveBeenCalledWith("card-1", expect.stringContaining("#7"), "alert-closed:acme/web:dependabot:7");
    });

    it("names a code-scanning alert as one", async () => {
      const b = build({ scanning: [scanning()] });
      await b.vulns.tick();
      b.cards.set("card-1", "awaiting_ship");
      b.state.scanning = [];
      await b.vulns.tick();
      expect(b.comment.mock.calls[0]![1]).toContain("Code-scanning alert #3");
    });

    it("touches nothing for a card that has ended or was deleted", async () => {
      for (const ended of ["closed", "archived", null]) {
        const { vulns, pipeline, comment, cards, state } = await one();
        cards.set("card-1", ended);
        state.dependabot = [];
        await vulns.tick();
        expect(pipeline.archive, String(ended)).not.toHaveBeenCalled();
        expect(comment, String(ended)).not.toHaveBeenCalled();
        expect(stateFile().alerts).toEqual({});
      }
    });

    it("keeps the alert for the next pass when its card cannot be archived", async () => {
      const { vulns, pipeline, log, state } = await one();
      pipeline.archive.mockRejectedValueOnce(new Error("the card just started"));
      state.dependabot = [];
      await vulns.tick();
      expect(Object.keys(stateFile().alerts)).toEqual(["dependabot:7"]);
      expect(log).toHaveBeenCalledWith(expect.stringContaining("the card just started"));
      await vulns.tick();
      expect(stateFile().alerts).toEqual({});
    });

    it("archives nothing when the alerts cannot be read: that is not the same as none open", async () => {
      const { vulns, pipeline, state } = await one();
      state.dependabot = "unknown";
      await vulns.tick();
      state.dependabot = new GitHubError("down");
      await vulns.tick();
      expect(pipeline.archive).not.toHaveBeenCalled();
    });
  });

  it("keeps an alert for the next tick when the triage fails or answers badly: no card", async () => {
    let calls = 0;
    const { vulns, pipeline, log } = build({ dependabot: [dependabot()], triage: async () => (++calls === 1 ? Promise.reject(new Error("model down")) : answer({ deadline: "16/12/2026" })) });
    await vulns.tick();
    await vulns.tick();
    expect(pipeline.createTask).not.toHaveBeenCalled();
    expect(log).toHaveBeenCalledTimes(2);
    expect(log.mock.calls[0]![0]).toContain("model down");
  });

  it("skips a repo whose alerts are unknown with one log line, and keeps its state", async () => {
    const { vulns, pipeline, log, state } = build({ dependabot: [dependabot()] });
    await vulns.tick();
    state.dependabot = "unknown";
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
    expect(log).toHaveBeenCalledTimes(1);
    expect(log.mock.calls[0]![0]).toContain("acme/web");
    expect(Object.keys(stateFile().alerts)).toEqual(["dependabot:7"]);
  });

  it("reads each source on its own: unreadable code scanning still makes the Dependabot cards and marks them overdue", async () => {
    const { vulns, pipeline, state, log } = build({ dependabot: [dependabot()], scanning: "unknown", policy: "High alerts: 19 days.", triage: async () => answer({ deadline: "2026-11-20" }) });
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
    expect(log.mock.calls.map((c) => c[0]).join("\n")).toContain("code-scanning");
    state.now = "2026-11-21T00:01:00Z";
    await vulns.tick();
    expect(pipeline.record).toHaveBeenCalledWith("card-1", "compliance.deadline", expect.objectContaining({ key: "dependabot:7" }));
  });

  it("keeps the state keys of an unreadable source, creates none for it, and still drops a closed alert of the readable one", async () => {
    const { vulns, pipeline, state } = build({ dependabot: [dependabot(), dependabot({ number: 8 })], scanning: [scanning()] });
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(3);
    state.scanning = "unknown";
    state.dependabot = [dependabot()];
    await vulns.tick();
    expect(Object.keys(stateFile().alerts).sort()).toEqual(["code_scanning:3", "dependabot:7"]);
    state.dependabot = "unknown";
    state.scanning = [scanning(), scanning({ number: 4 })];
    await vulns.tick();
    expect(Object.keys(stateFile().alerts).sort()).toEqual(["code_scanning:3", "code_scanning:4", "dependabot:7"]);
  });

  it("skips a repo the machine has no checkout of, and a failed GitHub read does not stop the other repos", async () => {
    const none = build({ dependabot: [dependabot()], repoPath: null });
    await none.vulns.tick();
    expect(none.pipeline.createTask).not.toHaveBeenCalled();
    const broken = build({ dependabot: new GitHubError("boom") });
    await broken.vulns.tick();
    expect(broken.log.mock.calls[0]![0]).toContain("boom");
  });

  it("marks an alert still open after its deadline overdue once, with an event on its card, and lists it", async () => {
    const { vulns, pipeline, state } = build({ dependabot: [dependabot()], policy: "High alerts: 19 days.", triage: async () => answer({ deadline: "2026-11-20" }) });
    await vulns.tick();
    expect((await vulns.list())[0]!.overdue).toBe(false);
    state.now = "2026-11-20T23:59:00Z";
    await vulns.tick();
    expect((await vulns.list())[0]!.overdue).toBe(false);
    state.now = "2026-11-21T00:01:00Z";
    await vulns.tick();
    await vulns.tick();
    expect(await vulns.list()).toEqual([{ repo: "acme/web", key: "dependabot:7", severity: "high", lane: "fast", deadline: "2026-11-20", cardId: "card-1", overdue: true }]);
    expect(pipeline.record).toHaveBeenCalledTimes(1);
    expect(pipeline.record).toHaveBeenCalledWith("card-1", "compliance.deadline", { key: "dependabot:7", deadline: "2026-11-20", repo: "acme/web" });
  });
});

describe("the vulnerability job and the safety screen", () => {
  const unsafe = async () => ({ verdict: "unsafe" as const });

  it("screens the alert's text and the triage answer's title and goal before it makes the card", async () => {
    const { vulns, pipeline, screen } = build({ dependabot: [dependabot()], screen: async () => ({ verdict: "safe" }) });
    await vulns.tick();
    expect(screen).toHaveBeenCalledTimes(2);
    expect(screen.mock.calls[0]![0].description).toContain("Prototype pollution");
    expect(screen.mock.calls[0]![0].description).toContain("lodash");
    expect(screen.mock.calls[1]![0]).toMatchObject({ title: "Bump lodash to 4.17.21", description: expect.stringContaining("Close alert 7.") });
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
  });

  it("holds an alert whose text the screen holds: no triage, no card, state held, the event compliance.vuln_held", async () => {
    const { vulns, pipeline, triage, log } = build({ dependabot: [dependabot()], screen: unsafe });
    await vulns.tick();
    expect(triage).not.toHaveBeenCalled();
    expect(pipeline.createTask).not.toHaveBeenCalled();
    expect(stateFile().alerts["dependabot:7"]).toMatchObject({ held: true, severity: "high", hash: expect.stringMatching(/^[0-9a-f]{64}$/) });
    expect(log).toHaveBeenCalledWith(expect.stringContaining("compliance.vuln_held"));
    expect(log.mock.calls.flat().join(" ")).not.toContain("Prototype pollution");
    expect(await vulns.list()).toEqual([expect.objectContaining({ key: "dependabot:7", state: "held", cardId: null, lane: "hold", overdue: false })]);
  });

  it("holds an alert whose triage answer the screen holds, and the screen cannot make a card of it later without a change", async () => {
    let calls = 0;
    const { vulns, pipeline, triage } = build({ dependabot: [dependabot()], screen: async () => ({ verdict: ++calls === 1 ? ("safe" as const) : ("suspicious" as const) }) });
    await vulns.tick();
    expect(triage).toHaveBeenCalledTimes(1);
    expect(pipeline.createTask).not.toHaveBeenCalled();
    expect(stateFile().alerts["dependabot:7"]).toMatchObject({ held: true });
    await vulns.tick();
    expect(triage).toHaveBeenCalledTimes(1);
  });

  it("screens a held alert again when its text changes, and makes the card when the new text is safe", async () => {
    const verdict = { current: "unsafe" as "safe" | "unsafe" };
    const { vulns, pipeline, state, screen } = build({ dependabot: [dependabot()], screen: async () => ({ verdict: verdict.current }) });
    await vulns.tick();
    await vulns.tick();
    expect(screen).toHaveBeenCalledTimes(1);
    verdict.current = "safe";
    // The same text is not read again.
    await vulns.tick();
    expect(pipeline.createTask).not.toHaveBeenCalled();
    state.dependabot = [dependabot({ summary: "Prototype pollution in merge" })];
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
    expect(stateFile().alerts["dependabot:7"]).toMatchObject({ cardId: "card-1" });
    expect(stateFile().alerts["dependabot:7"].held).toBeUndefined();
  });

  it("drops a held alert that closed, and fails closed when the screen throws", async () => {
    const { vulns, state, pipeline } = build({ dependabot: [dependabot()], screen: unsafe });
    await vulns.tick();
    state.dependabot = [];
    await vulns.tick();
    expect(stateFile().alerts).toEqual({});
    stateDir = mkdtempSync(join(tmpdir(), "vulns-"));
    const broken = build({ dependabot: [dependabot()], screen: async () => { throw new Error("no engine"); } });
    await broken.vulns.tick();
    expect(broken.pipeline.createTask).not.toHaveBeenCalled();
    expect(stateFile().alerts["dependabot:7"]).toMatchObject({ held: true });
    expect(pipeline.createTask).not.toHaveBeenCalled();
  });

  it("makes no overdue mark for a held alert: no card to write it on", async () => {
    const { vulns, pipeline, state } = build({ dependabot: [dependabot()], screen: unsafe });
    await vulns.tick();
    state.now = "2027-06-01T10:00:00Z";
    await vulns.tick();
    expect(pipeline.record).not.toHaveBeenCalled();
  });
});

describe("the findings of the daily scan", () => {
  type Made = { title: string; description: string; criteria: string[]; source: Record<string, unknown> };
  const made = (pipeline: { createTask: { mock: { calls: unknown[][] } } }): Made[] => pipeline.createTask.mock.calls.map((c) => c[0] as Made);
  const entries = () => Object.entries(stateFile().alerts as Record<string, Record<string, unknown>>);

  it("become cards as an alert does: the policy, the lane, the deadline from today, and the scan as the source", async () => {
    const { vulns, pipeline, triage } = build({ daily: { findings: [vulnerable()], read: ALL }, triage: async () => answer({ deadline: null }) });
    await vulns.tick();
    expect(triage.mock.calls[0]![0].alert).toMatchObject({ source: "luna_scan", number: null, createdAt: null, severity: "high", package: "lodash", manifestPath: "pnpm-lock.yaml", vulnerableRange: "= 4.17.15", patchedVersion: "4.17.21", ghsa: "GHSA-aaaa", cve: "CVE-2021-1", tool: "osv" });
    const [card] = made(pipeline);
    expect(card!.source).toEqual({ kind: "security_scan", repo: "acme/web", tool: "osv", rule: "GHSA-aaaa", path: "pnpm-lock.yaml", url: "https://github.com/acme/web/blob/HEAD/pnpm-lock.yaml#L1", labels: [] });
    expect(card!.description).toContain("Lane: fast");
    expect(card!.description).toContain("Deadline: 2026-12-16");
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
  });

  it("make one ticket, not two, with a Dependabot alert for the same CVE", async () => {
    const { vulns, pipeline } = build({ dependabot: [dependabot()], daily: { findings: [vulnerable()], read: ALL } });
    await vulns.tick();
    expect(made(pipeline).map((c) => c.source.kind)).toEqual(["github_alert"]);
  });

  it("make one ticket, not two, when Dependabot reports the CVE after the scan, also on a day with no scan", async () => {
    const { vulns, pipeline, state } = build({ daily: { findings: [vulnerable()], read: ALL } });
    await vulns.tick();
    state.dependabot = [dependabot()];
    await vulns.tick();
    state.daily = new Error("docker is not there");
    await vulns.tick();
    expect(made(pipeline).map((c) => c.source.kind)).toEqual(["security_scan"]);
    expect(pipeline.archive).not.toHaveBeenCalled();
  });

  it("make at most 10 cards a day, the most severe first, and the rest on the next days", async () => {
    const many = [...Array.from({ length: 12 }, (_, i) => inCode(`src/${i}.js`)), vulnerable({ severity: "critical" })];
    const { vulns, pipeline, state } = build({ daily: { findings: many, read: ALL } });
    await vulns.tick();
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(10);
    expect(made(pipeline)[0]!.source.tool).toBe("osv");
    state.now = "2026-11-17T10:00:00Z";
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(13);
  });

  it("say to revoke a key first, and never leave the card to the machine alone", async () => {
    const { vulns, pipeline } = build({ daily: { findings: [inCode("src/key.js", { tool: "gitleaks", rule: "github-pat", severity: "critical", title: "A secret: github-pat" })], read: ALL } });
    await vulns.tick();
    const [card] = made(pipeline);
    expect(card!.description.split("\n")[0]).toMatch(/^Revoke this key first/);
    expect(card!.criteria[0]).toBe("The key is revoked where it was made.");
    expect(card!.description).toContain("Lane: hold");
  });

  it("leave a guess at a secret to a person too, but not as P0", async () => {
    const { vulns, pipeline } = build({ daily: { findings: [inCode("src/key.js", { tool: "gitleaks", rule: "generic-api-key", severity: "high" })], read: ALL } });
    await vulns.tick();
    const [card] = made(pipeline);
    expect(card!.description).toContain("Lane: hold");
    expect(card!.source.labels).toEqual([]);
  });

  it("list the places of a rule in a file", async () => {
    const { vulns, pipeline } = build({ daily: { findings: [inCode("src/a.js"), inCode("src/a.js", { line: 90, key: "3".repeat(32) })], read: ALL } });
    await vulns.tick();
    expect(made(pipeline)).toHaveLength(1);
    expect(made(pipeline)[0]!.description).toContain("src/a.js, lines 3, 90");
  });

  it("close their card when the scan no longer reports them, and only for a tool that read the project", async () => {
    const { vulns, pipeline, state, cards, comment } = build({ daily: { findings: [vulnerable(), inCode("src/a.js")], read: ALL } });
    await vulns.tick();
    state.daily = { findings: [], read: ["semgrep"] };
    cards.set("card-2", "implementing");
    await vulns.tick();
    expect(pipeline.archive).not.toHaveBeenCalled();
    expect(comment.mock.calls.map((c) => c[0])).toEqual(["card-2"]);
    expect(comment.mock.calls[0]![1]).toMatch(/^The daily security scan no longer reports/);
    state.daily = null;
    await vulns.tick();
    expect(entries().map(([key]) => key.split(":")[1])).toEqual(["osv"]);
    state.daily = { findings: [], read: ALL };
    await vulns.tick();
    expect(pipeline.archive).toHaveBeenCalledTimes(1);
    expect(entries()).toEqual([]);
  });

  it("do not stop the alerts of GitHub when the scan fails", async () => {
    const { vulns, pipeline, log } = build({ dependabot: [dependabot()], daily: new Error("docker is not there") });
    await vulns.tick();
    expect(pipeline.createTask).toHaveBeenCalledTimes(1);
    expect(log.mock.calls.flat().join("\n")).toContain("docker is not there");
  });
});
