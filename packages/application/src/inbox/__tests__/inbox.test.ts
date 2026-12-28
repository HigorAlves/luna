// The inbox as it runs: read on pokes and by the minute, marks, notices once across restarts, and approving several gates that may move under it. Fakes only.
import type { InboxSettings, Notice } from "@hardness/contracts";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { StaleGateError } from "@application/pipeline/pipeline.ts";
import { memoryInboxStore } from "@hardness/testing/memory-inbox-store";
import { pr, ticket } from "@hardness/testing/inbox-facts";
import type { EndedTicket, InboxFacts, NoticeSubject } from "@hardness/domain/inbox";
import { HintFailedError, HintNotAllowedError, HintOffError, type InboxHints } from "../inbox-hints.ts";
import { Inbox, type InboxReader, NoInboxItemError, StaleInboxItemError, StaleInboxRevError } from "../inbox.ts";

const T0 = new Date("2026-10-28T10:00:00Z");
const TASK = "0d3b8a4e-6f61-4f0e-9d8d-0c9d1b3f0001";
const OTHER = "0d3b8a4e-6f61-4f0e-9d8d-0c9d1b3f0002";
const gateTicket = (id = TASK, gate = "g1") => ticket(id, "awaiting_approval", { waiting: true, gate: { id: gate, state: "awaiting_approval", requested: {} } });

interface WorldOptions {
  store?: ReturnType<typeof memoryInboxStore>;
  settings?: InboxSettings;
  decide?: (id: string, gate: string) => Promise<void>;
  hints?: InboxHints;
  noticeSubjects?: (refs: ReadonlyArray<Notice["ref"]>) => Promise<Map<string, NoticeSubject>>;
}

function world(options: WorldOptions = {}) {
  const facts: Partial<InboxFacts> & { prsReady?: boolean; moves?: Array<{ taskId: string; eventId: string }>; ended?: EndedTicket[]; signature?: string } = {};
  const reads: string[] = [];
  const broken = new Set<string>();
  const clock = { at: T0.getTime() };
  const read = async <T>(name: string, value: T): Promise<T> => {
    reads.push(name);
    if (broken.has(name)) throw new Error(`${name} is down`);
    return value;
  };
  const reader: InboxReader = {
    // Every reading differs unless a test says what the rows are.
    ticketsSignature: async () => broken.has("signature") ? Promise.reject(new Error("down")) : facts.signature ?? String(reads.length + Math.random()),
    tickets: () => read("tickets", { tickets: facts.tickets ?? [], moves: facts.moves ?? [], ended: facts.ended ?? [] }),
    prs: () => read("prs", facts.prsReady === false ? null : (facts.prs ?? [])),
    drafts: () => read("drafts", { ticketDrafts: facts.ticketDrafts ?? [], complianceDrafts: facts.complianceDrafts ?? [] }),
    bases: () => read("bases", facts.bases ?? []),
    mcp: () => read("mcp", facts.mcp ?? []),
    changes: () => read("changes", facts.changes ?? []),
  };
  const store = options.store ?? memoryInboxStore();
  const said: string[] = [];
  const warned: string[] = [];
  const decided: string[] = [];
  const inbox = new Inbox({
    reader,
    store,
    news: { inbox: () => said.push("inbox"), notices: () => said.push("notices") },
    lastSeq: async () => 42,
    digestTickets: async () => (facts.tickets ?? []).map((t) => t.task),
    decide: async (id, gate) => {
      await options.decide?.(id, gate);
      decided.push(`${id} ${gate}`);
    },
    settings: async () => options.settings ?? { muted: [] },
    ...(options.hints ? { hints: options.hints } : {}),
    ...(options.noticeSubjects ? { noticeSubjects: options.noticeSubjects } : {}),
    now: () => new Date(clock.at),
    pokeMs: 50,
    warn: (line) => warned.push(line),
  });
  /** A machine that has run before, with nothing waiting: what comes next is news. */
  const started = async () => {
    await inbox.start();
    return inbox;
  };
  const kinds = async () => (await store.notices(null, 100)).map((n: Notice) => `${n.kind} ${n.ref.id}`).sort();
  return { inbox, facts, reads, broken, clock, store, said, warned, decided, kinds, started };
}

beforeEach(() => void vi.useFakeTimers());
afterEach(() => void vi.useRealTimers());

describe("GET /inbox", () => {
  it("answers the items with their counts and the cursor, a split or all of them", async () => {
    const w = world();
    w.facts.tickets = [gateTicket(), ticket(OTHER, "escalated")];
    w.facts.prs = [pr("review_requested")];
    const all = await w.inbox.view();
    expect(all.items.map((i) => i.key)).toEqual([`task:${TASK}`, `task:${OTHER}`, "pr:acme/app#12"]);
    expect(all.seq).toBe(42);
    expect(all.counts).toMatchObject({ all: 3, approve: 1, failed: 1 });
    expect(all.items[0]).toMatchObject({ rev: 0, seenAt: null, snoozedUntil: null, doneAt: null });
    expect(all.items[0], "the episode is what a hint is acted on").toHaveProperty("episode", "approve|g1");
    expect((await w.inbox.view("failed")).items.map((i) => i.taskId)).toEqual([OTHER]);
    expect((await w.inbox.view("failed")).counts.all, "the counts are of everything").toBe(3);
  });

  it("is read when asked while nothing keeps it read, and not again while something does", async () => {
    const w = world();
    await w.inbox.view();
    w.facts.tickets = [gateTicket()];
    expect((await w.inbox.view()).items).toHaveLength(1);
    await w.inbox.start();
    w.reads.length = 0;
    await w.inbox.view();
    expect(w.reads).toEqual([]);
    w.inbox.poke({ type: "task.updated" });
    await w.inbox.view();
    expect(w.reads, "a poke that has not run yet is taken first").toEqual(["tickets"]);
    await w.inbox.stop();
  });

  it("one source that fails keeps what it last said, and says so once", async () => {
    const w = world();
    w.facts.tickets = [gateTicket()];
    w.facts.prs = [pr("ci_failed")];
    await w.inbox.view();
    w.broken.add("prs");
    w.facts.tickets = [];
    for (let i = 0; i < 3; i++) expect((await w.inbox.view()).items.map((item) => item.key)).toEqual(["pr:acme/app#12"]);
    expect(w.warned).toEqual(["inbox: prs could not be read: prs is down"]);
    w.broken.clear();
    await w.inbox.view();
    w.broken.add("prs");
    await w.inbox.view();
    expect(w.warned, "failing again is news again").toHaveLength(2);
  });

  it("gives an item with no time of its own the one it was first seen at, over restarts too", async () => {
    const w = world();
    w.facts.mcp = [{ server: "figma", loggedIn: false }];
    expect((await w.inbox.view()).items[0]!.since).toBe(T0.toISOString());
    const next = world({ store: w.store });
    next.facts.mcp = w.facts.mcp;
    next.clock.at += 3_600_000;
    expect((await next.inbox.view()).items[0]!.since).toBe(T0.toISOString());
  });
});

describe("pokes and the minute", () => {
  it("a burst is read once, and only the part that changed; the list says it changed only when it did", async () => {
    const w = world();
    await w.inbox.start();
    w.said.length = 0;
    w.reads.length = 0;
    w.facts.tickets = [gateTicket()];
    for (let i = 0; i < 5; i++) w.inbox.poke({ type: "task.updated" });
    w.inbox.poke({ type: "github.prs" });
    w.inbox.poke({ type: "ping" });
    w.inbox.poke({ type: "inbox.changed" });
    await vi.advanceTimersByTimeAsync(60);
    expect(w.reads.sort()).toEqual(["prs", "tickets"]);
    expect(w.said).toEqual(["inbox", "notices"]);
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect(w.said, "nothing in it moved").toEqual(["inbox", "notices"]);
    await w.inbox.stop();
  });

  it("by the minute everything is read again: silence, a base and a draft have no message of their own", async () => {
    const w = world();
    w.facts.tickets = [ticket(TASK, "implementing", { running: true, updated: T0.toISOString() })];
    await w.inbox.start();
    expect((await w.inbox.view()).items).toEqual([]);
    w.reads.length = 0;
    w.said.length = 0;
    w.clock.at += 21 * 60_000;
    await vi.advanceTimersByTimeAsync(60_060);
    expect(w.reads.sort()).toEqual(["bases", "changes", "drafts", "mcp", "prs", "tickets"]);
    expect(w.said).toEqual(["inbox"]);
    expect((await w.inbox.view()).items[0]).toMatchObject({ split: "stale" });
    await w.inbox.stop();
    w.reads.length = 0;
    await vi.advanceTimersByTimeAsync(120_000);
    expect(w.reads, "stopped").toEqual([]);
    await w.inbox.start();
    expect(w.reads, "and started again").not.toEqual([]);
    await w.inbox.stop();
  });

  it("a snooze that ends brings the item back by the minute", async () => {
    const w = world();
    w.facts.tickets = [gateTicket()];
    await w.inbox.start();
    await w.inbox.patch(`task:${TASK}`, { snoozedUntil: new Date(T0.getTime() + 30_000).toISOString() }, 0);
    expect((await w.inbox.view()).items).toEqual([]);
    w.said.length = 0;
    w.clock.at += 60_000;
    await vi.advanceTimersByTimeAsync(60_060);
    expect(w.said).toContain("inbox");
    expect((await w.inbox.view()).items).toHaveLength(1);
    await w.inbox.stop();
  });
});

describe("PATCH /inbox/{key}", () => {
  const key = `task:${TASK}`;

  it("marks on the rev it was made on, says the conflict with the item as it is, and tells the clients", async () => {
    const w = world();
    w.facts.tickets = [gateTicket()];
    const seen = await w.inbox.patch(key, { seen: true }, 0);
    expect(seen).toMatchObject({ rev: 1, seenAt: T0.toISOString(), doneAt: null });
    expect(w.said).toContain("inbox");
    await expect(w.inbox.patch(key, { done: true }, 0)).rejects.toThrow(StaleInboxRevError);
    await expect(w.inbox.patch(key, { done: true }, 0)).rejects.toMatchObject({ current: { key, rev: 1 } });
    const done = await w.inbox.patch(key, { done: true }, 1);
    expect(done).toMatchObject({ rev: 2, seenAt: T0.toISOString(), doneAt: T0.toISOString() });
    expect((await w.inbox.view()).items).toEqual([]);
    expect(await w.inbox.patch(key, { done: false }, 2), "undone, though it is not in the list").toMatchObject({ rev: 3, doneAt: null });
    expect((await w.inbox.view()).items).toHaveLength(1);
  });

  it("a key nothing waits under is not there", async () => {
    await expect(world().inbox.patch("task:nope", { seen: true }, 0)).rejects.toThrow(NoInboxItemError);
  });

  it("a mark holds for the gate it was made at: the next one is back, unseen, on the same rev", async () => {
    const w = world();
    w.facts.tickets = [gateTicket(TASK, "g1")];
    await w.inbox.patch(key, { done: true, seen: true }, 0);
    w.facts.tickets = [gateTicket(TASK, "g2")];
    expect((await w.inbox.view()).items[0]).toMatchObject({ rev: 1, doneAt: null, seenAt: null });
    expect(await w.inbox.patch(key, { seen: true }, 1), "the old done does not come along").toMatchObject({ rev: 2, doneAt: null });
  });
});

describe("notices", () => {
  it("are made once, and not again by a restart that finds things as they were", async () => {
    const w = world();
    const things = { tickets: [gateTicket()], prs: [pr("ci_failed"), pr("review_requested", { number: 14 })] };
    await w.started();
    Object.assign(w.facts, things);
    w.inbox.poke({ type: "settings.changed" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await w.kinds()).toEqual([`needs_you ${TASK}`, "pr acme/app#12", "pr acme/app#14"]);
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    await w.inbox.stop();

    const next = world({ store: w.store });
    Object.assign(next.facts, things);
    next.clock.at += 60_000;
    await next.inbox.start();
    expect(await next.kinds(), "the restart said nothing").toHaveLength(3);
    next.facts.tickets = [gateTicket(TASK, "g2")];
    next.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await next.kinds()).toEqual([`needs_you ${TASK}`, `needs_you ${TASK}`, "pr acme/app#12", "pr acme/app#14"]);
    await next.inbox.stop();
  });

  it("a machine whose open conditions were lost still says a ticket's moment once", async () => {
    const w = world();
    await w.started();
    w.facts.tickets = [gateTicket()];
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    w.store.rows.conditions.clear();
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await w.kinds()).toEqual([`needs_you ${TASK}`]);
    await w.inbox.stop();
  });

  it("before the first poll of the PRs after a restart none of them has gone", async () => {
    const w = world();
    await w.started();
    w.facts.prs = [pr("ci_failed")];
    w.inbox.poke({ type: "github.prs" });
    await vi.advanceTimersByTimeAsync(60);
    await w.inbox.stop();
    const next = world({ store: w.store });
    next.facts.prsReady = false;
    next.clock.at += 60_000;
    await next.inbox.start();
    next.facts.prsReady = true;
    next.facts.prs = [pr("ci_failed")];
    next.inbox.poke({ type: "github.prs" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await next.kinds()).toEqual(["pr acme/app#12"]);
    await next.inbox.stop();
  });

  it("an issue moved in Jira is one notice for each move", async () => {
    const w = world();
    w.facts.tickets = [gateTicket()];
    await w.started();
    w.facts.moves = [{ taskId: TASK, eventId: "7" }, { taskId: TASK, eventId: "8" }];
    for (let i = 0; i < 2; i++) {
      w.inbox.poke({ type: "task.event", event: { taskId: TASK, kind: "jira.moved" } });
      await vi.advanceTimersByTimeAsync(60);
    }
    expect(await w.kinds()).toEqual([`jira_moved ${TASK}`, `jira_moved ${TASK}`]);
    await w.inbox.stop();
  });

  it("a reading nobody runs for (GET while the area is off) makes none, and spoils none for later", async () => {
    const w = world();
    await w.started();
    await w.inbox.stop();
    w.facts.tickets = [gateTicket()];
    await w.inbox.view();
    expect(await w.kinds()).toEqual([]);
    await w.inbox.start();
    expect(await w.kinds()).toEqual([`needs_you ${TASK}`]);
    await w.inbox.stop();
  });

  it("a muted kind is not made", async () => {
    const w = world({ settings: { muted: ["needs_you"] } });
    await w.started();
    w.facts.tickets = [gateTicket(), ticket(OTHER, "escalated")];
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await w.kinds()).toEqual([`escalated ${OTHER}`]);
    await w.inbox.stop();
  });

  it("hold ids and a kind, never a title or a text", async () => {
    const w = world();
    await w.started();
    w.facts.prs = [pr("ci_failed")];
    w.inbox.poke({ type: "github.prs" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await w.kinds()).toHaveLength(1);
    expect(JSON.stringify(w.store.rows)).not.toMatch(/rollback|checkout|marta|payments/);
    await w.inbox.stop();
  });
});

describe("the very first start", () => {
  const waiting = { tickets: [gateTicket(), ticket(OTHER, "escalated")], prs: [pr("ci_failed")], moves: [{ taskId: TASK, eventId: "7" }] };
  const poke = async (w: ReturnType<typeof world>, type: string) => {
    w.inbox.poke({ type });
    await vi.advanceTimersByTimeAsync(60);
  };

  it("takes what already waits as said, and what comes after as news", async () => {
    const w = world();
    Object.assign(w.facts, waiting);
    await w.inbox.start();
    expect(await w.kinds()).toEqual([]);
    expect((await w.inbox.view()).items, "it waits in the list all the same").toHaveLength(3);
    w.facts.tickets = [gateTicket(TASK, "g2"), ticket(OTHER, "escalated")];
    w.facts.prs = [pr("ci_failed"), pr("review_requested", { number: 13 })];
    w.facts.moves = [...waiting.moves, { taskId: TASK, eventId: "8" }];
    await poke(w, "settings.changed");
    expect(await w.kinds()).toEqual([`jira_moved ${TASK}`, `needs_you ${TASK}`, "pr acme/app#13"].sort());
    await w.inbox.stop();
  });

  it("is each part's own: the PRs are first read after their first poll", async () => {
    const w = world();
    Object.assign(w.facts, waiting, { prsReady: false });
    await w.inbox.start();
    w.facts.prsReady = true;
    await poke(w, "github.prs");
    expect(await w.kinds(), "the first poll is the state it starts from").toEqual([]);
    w.facts.prs = [pr("ci_failed"), pr("ready_to_merge", { number: 13 })];
    await poke(w, "github.prs");
    expect(await w.kinds()).toEqual(["pr acme/app#13"]);
    await w.inbox.stop();
  });

  it("is once: a restart before any notice was made is not another", async () => {
    const w = world();
    await w.inbox.start();
    await w.inbox.stop();
    const next = world({ store: w.store });
    Object.assign(next.facts, waiting);
    await next.inbox.start();
    expect(await next.kinds(), "they came while it was down").toHaveLength(4);
    await next.inbox.stop();
  });

  it("a part that failed at first starts when it is first read", async () => {
    const w = world();
    Object.assign(w.facts, waiting);
    w.broken.add("tickets");
    await w.inbox.start();
    w.broken.clear();
    await poke(w, "settings.changed");
    expect(await w.kinds()).toEqual([]);
    await w.inbox.stop();
  });
});

describe("the proposals of a terminal", () => {
  it("are read again when one changed, and nothing else is", async () => {
    const w = world();
    await w.inbox.start();
    w.reads.length = 0;
    w.facts.changes = [{ id: "a", title: "Split the export", from: { kind: "terminal", id: "t1", label: "Codex" }, state: "open", hash: "h1", createdAt: T0.toISOString(), rows: [] }];
    w.inbox.poke({ type: "changes.changed" });
    expect((await w.inbox.view("review")).items.map((i) => i.key)).toEqual(["changes:a"]);
    expect(w.reads).toEqual(["changes"]);
    expect(await w.kinds(), "it is not said out loud").toEqual([]);
    await w.inbox.stop();
  });
});

describe("what a poke costs", () => {
  it("rows that did not change are not read again; the minute and a start always read", async () => {
    const w = world();
    w.facts.signature = "1";
    await w.started();
    w.reads.length = 0;
    for (const type of ["task.updated", "task.updated"]) {
      w.inbox.poke({ type });
      await vi.advanceTimersByTimeAsync(60);
    }
    w.inbox.poke({ type: "task.event", event: { taskId: TASK, kind: "stage.note", at: T0.toISOString() } });
    await vi.advanceTimersByTimeAsync(60);
    await w.inbox.view();
    expect(w.reads).toEqual([]);
    w.facts.signature = "2";
    w.facts.tickets = [gateTicket()];
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect(w.reads).toEqual(["tickets"]);
    expect((await w.inbox.view()).items).toHaveLength(1);
    w.reads.length = 0;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(w.reads).toContain("tickets");
    await w.inbox.stop();
  });

  it("a Jira move and a budget's hold are events alone: they are read though no row changed", async () => {
    const w = world();
    w.facts.signature = "1";
    await w.started();
    for (const kind of ["jira.moved", "budget.held"]) {
      w.reads.length = 0;
      w.inbox.poke({ type: "task.event", event: { taskId: TASK, kind } });
      await vi.advanceTimersByTimeAsync(60);
      expect(w.reads, kind).toEqual(["tickets"]);
    }
    await w.inbox.stop();
  });

  it("an event says a ticket is alive with nothing read: it does not read as stale, and one that did comes back", async () => {
    const w = world();
    w.facts.signature = "1";
    const silent = (id: string, minutes: number) => ticket(id, "implementing", { running: true, updated: new Date(T0.getTime() - minutes * 60_000).toISOString() });
    w.facts.tickets = [silent(TASK, 19), silent(OTHER, 30)];
    await w.started();
    expect((await w.inbox.view()).items.map((i) => i.taskId)).toEqual([OTHER]);
    w.reads.length = 0;
    w.clock.at += 2 * 60_000;
    const at = new Date(w.clock.at).toISOString();
    for (const taskId of [TASK, OTHER]) w.inbox.poke({ type: "task.event", event: { taskId, kind: "stage.note", at } });
    await vi.advanceTimersByTimeAsync(60);
    expect((await w.inbox.view()).items).toEqual([]);
    expect(w.reads, "not one ticket was read").toEqual([]);
    await w.inbox.stop();
  });

  it("a signature that cannot be read spares nothing and stops nothing", async () => {
    const w = world();
    w.facts.signature = "1";
    await w.started();
    w.broken.add("signature");
    w.reads.length = 0;
    w.inbox.poke({ type: "task.updated" });
    w.inbox.poke({ type: "github.prs" });
    await vi.advanceTimersByTimeAsync(60);
    expect(w.reads.sort()).toEqual(["prs", "tickets"]);
    await w.inbox.stop();
  });

  it("a reading that failed is tried again though the rows are the same", async () => {
    const w = world();
    w.facts.signature = "1";
    await w.started();
    w.facts.signature = "2";
    w.broken.add("tickets");
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    w.broken.clear();
    w.facts.tickets = [gateTicket()];
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect((await w.inbox.view()).items).toHaveLength(1);
    await w.inbox.stop();
  });
});

describe("approving several", () => {
  it("answers each gate that is still the one named, a plain yes, in the split; the others say why", async () => {
    const reply = ticket("0d3b8a4e-6f61-4f0e-9d8d-0c9d1b3f0003", "awaiting_approval", { waiting: true, gate: { id: "g3", state: "awaiting_approval", requested: { outcome: "conversation" } } });
    const w = world();
    w.facts.tickets = [gateTicket(TASK, "g1"), gateTicket(OTHER, "g2-new"), reply];
    const results = await w.inbox.approveAll("approve", [{ taskId: TASK, gate: "g1" }, { taskId: OTHER, gate: "g2" }, { taskId: reply.task.id, gate: "g3" }, { taskId: "0d3b8a4e-6f61-4f0e-9d8d-0c9d1b3f0009", gate: "x" }]);
    expect(results.map((r) => [r.taskId.slice(-1), r.ok, r.error])).toEqual([["1", true, undefined], ["2", false, "stale_gate"], ["3", false, "not_together"], ["9", false, "not_in_split"]]);
    expect(results.filter((r) => !r.ok).every((r) => (r.message ?? "") !== "")).toBe(true);
    expect(w.decided).toEqual([`${TASK} g1`]);
  });

  it("a gate that changes while the ones before it are answered is refused by the machine's own check, and the rest go on", async () => {
    const w = world({
      decide: async (id) => {
        if (id === TASK) throw new StaleGateError(id, true);
      },
    });
    w.facts.tickets = [gateTicket(TASK, "g1"), gateTicket(OTHER, "g2")];
    const results = await w.inbox.approveAll("approve", [{ taskId: TASK, gate: "g1" }, { taskId: OTHER, gate: "g2" }]);
    expect(results.map((r) => [r.ok, r.error])).toEqual([[false, "stale_gate"], [true, undefined]]);
  });

  it("an error nobody named is the row's own, not the request's", async () => {
    const w = world({ decide: () => Promise.reject(new Error("boom")) });
    w.facts.tickets = [gateTicket()];
    expect(await w.inbox.approveAll("approve", [{ taskId: TASK, gate: "g1" }])).toEqual([{ taskId: TASK, ok: false, error: "failed", message: "boom" }]);
  });

  it("the same ticket twice is answered once", async () => {
    const w = world();
    w.facts.tickets = [gateTicket()];
    const results = await w.inbox.approveAll("approve", [{ taskId: TASK, gate: "g1" }, { taskId: TASK, gate: "g1" }]);
    expect(results.map((r) => r.error)).toEqual([undefined, "stale_gate"]);
    expect(w.decided).toHaveLength(1);
  });
});

describe("the digest", () => {
  it("is since the moment asked for, else since it was last seen, else everything", async () => {
    const w = world();
    w.facts.tickets = [ticket("a", "closed", { updated: "2026-10-28T08:00:00Z" }), ticket("b", "escalated", { updated: "2026-10-28T09:30:00Z" })];
    expect(await w.inbox.digest(null)).toEqual({ since: null, groups: [{ group: "escalated", taskIds: ["b"] }, { group: "closed", taskIds: ["a"] }] });
    await w.inbox.digestSeen(new Date("2026-10-28T09:00:00Z"));
    expect(await w.inbox.digest(null)).toEqual({ since: "2026-10-28T09:00:00.000Z", groups: [{ group: "escalated", taskIds: ["b"] }] });
    expect((await w.inbox.digest(new Date("2026-10-28T07:00:00Z"))).groups).toHaveLength(2);
  });

  it("cannot be seen in the future: what changes next would be lost", async () => {
    const w = world();
    await w.inbox.digestSeen(new Date("2030-01-01T00:00:00Z"));
    expect((await w.inbox.digest(null)).since).toBe(T0.toISOString());
  });
});

describe("GET /inbox?state=", () => {
  const key = `task:${TASK}`;
  const week = (days: number) => new Date(T0.getTime() + days * 86_400_000).toISOString();

  it("lists what is snoozed, soonest to wake first, and not what is done", async () => {
    const w = world();
    w.facts.tickets = [gateTicket(), gateTicket(OTHER, "g2"), ticket("c", "awaiting_approval", { waiting: true, gate: { id: "g3", state: "awaiting_approval", requested: {} } })];
    await w.inbox.patch(key, { snoozedUntil: week(3) }, 0);
    await w.inbox.patch(`task:${OTHER}`, { snoozedUntil: week(1) }, 0);
    await w.inbox.patch("task:c", { done: true }, 0);
    const view = await w.inbox.view(undefined, "snoozed");
    expect(view.items.map((i) => i.key)).toEqual([`task:${OTHER}`, key]);
    expect(view).toMatchObject({ state: "snoozed", seq: 42 });
    expect(view.counts, "the counts stay the needs list's").toMatchObject({ all: 0 });
  });

  it("lists what is done, newest first; a snooze that ended is in neither list", async () => {
    const w = world();
    w.facts.tickets = [gateTicket(), gateTicket(OTHER, "g2"), ticket("c", "awaiting_approval", { waiting: true, gate: { id: "g3", state: "awaiting_approval", requested: {} } })];
    await w.inbox.patch(key, { done: true }, 0);
    w.clock.at += 60_000;
    await w.inbox.patch(`task:${OTHER}`, { done: true }, 0);
    await w.inbox.patch("task:c", { snoozedUntil: new Date(T0.getTime() + 90_000).toISOString() }, 0);
    expect((await w.inbox.view(undefined, "done")).items.map((i) => i.key)).toEqual([`task:${OTHER}`, key]);
    w.clock.at += 120_000;
    expect((await w.inbox.view(undefined, "snoozed")).items).toEqual([]);
    expect((await w.inbox.view(undefined, "done")).items).toHaveLength(2);
    expect((await w.inbox.view(undefined, "needs")).items.map((i) => i.key)).toEqual(["task:c"]);
  });

  it("leaves out an item whose mark was made at another episode", async () => {
    const w = world();
    w.facts.tickets = [gateTicket()];
    await w.inbox.patch(key, { done: true }, 0);
    w.facts.tickets = [gateTicket(TASK, "g2")];
    expect((await w.inbox.view(undefined, "done")).items).toEqual([]);
    expect((await w.inbox.view(undefined, "snoozed")).items).toEqual([]);
    expect((await w.inbox.view()).items).toHaveLength(1);
  });

  it("keeps a split filter, and answers `needs` when no state is asked", async () => {
    const w = world();
    w.facts.tickets = [gateTicket(), ticket(OTHER, "escalated")];
    await w.inbox.patch(key, { done: true }, 0);
    await w.inbox.patch(`task:${OTHER}`, { done: true }, 0);
    expect((await w.inbox.view("failed", "done")).items.map((i) => i.key)).toEqual([`task:${OTHER}`]);
    expect((await w.inbox.view()).state).toBe("needs");
  });
});

describe("POST /inbox/{key}/act", () => {
  const draft = { ticket: "LUNA-41", id: "d1", kind: "plan", status: "waiting", title: "Plan", summary: "", since: T0.toISOString(), hash: "h1" };
  const calls: string[] = [];
  const hints: InboxHints = {
    approveTicketDraft: async (ticketId, id, hash) => void calls.push(`approve ${ticketId} ${id} ${hash}`),
    mcpLogin: async (server) => ({ url: `https://login.example/${server}` }),
  };
  beforeEach(() => void (calls.length = 0));

  it("runs a draft's approve with its hash, reads the drafts again and answers the item as it stands", async () => {
    const w = world({ hints: { approveTicketDraft: async (...args) => (await hints.approveTicketDraft!(...args), void (w.facts.ticketDrafts = [{ ...draft, status: "posted" }])) } });
    w.facts.ticketDrafts = [draft];
    await w.started();
    w.reads.length = 0;
    const acted = await w.inbox.act("ticket_draft:d1", "approve", "h1");
    expect(calls).toEqual(["approve LUNA-41 d1 h1"]);
    expect(acted).toEqual({ item: null, url: null });
    expect(w.reads, "only the source the target came from").toEqual(["drafts"]);
    await w.inbox.stop();
  });

  it("answers the page a login opens", async () => {
    const w = world({ hints });
    w.facts.mcp = [{ server: "figma", loggedIn: false }];
    const acted = await w.inbox.act("mcp:figma", "login", "logged out");
    expect(acted.url).toBe("https://login.example/figma");
    expect(acted.item).toMatchObject({ key: "mcp:figma" });
  });

  it("refuses an episode that moved, with the item as it is, and sends nothing", async () => {
    const w = world({ hints });
    w.facts.ticketDrafts = [draft];
    const error = await w.inbox.act("ticket_draft:d1", "approve", "old").catch((e: unknown) => e);
    expect(error).toBeInstanceOf(StaleInboxItemError);
    expect(error).toMatchObject({ current: { key: "ticket_draft:d1", episode: "h1" } });
    expect(calls).toEqual([]);
  });

  it("refuses an action the item has, a ticket's item, and a key that is not listed", async () => {
    const w = world({ hints });
    w.facts.mcp = [{ server: "figma", loggedIn: false }];
    w.facts.tickets = [gateTicket()];
    await expect(w.inbox.act("mcp:figma", "approve", "logged out")).rejects.toThrow(HintNotAllowedError);
    await expect(w.inbox.act(`task:${TASK}`, "approve", "approve|g1")).rejects.toThrow(HintNotAllowedError);
    await expect(w.inbox.act("mcp:nope", "login", "x")).rejects.toThrow(NoInboxItemError);
  });

  it("acts on an item that is marked done or snoozed: it is listed whatever its marks", async () => {
    const w = world({ hints });
    w.facts.mcp = [{ server: "figma", loggedIn: false }];
    await w.inbox.patch("mcp:figma", { done: true }, 0);
    expect((await w.inbox.act("mcp:figma", "login", "logged out")).url).toBe("https://login.example/figma");
  });

  it("says a hint that is absent is off, and keeps the service's message when it fails", async () => {
    const off = world({ hints: {} });
    off.facts.mcp = [{ server: "figma", loggedIn: false }];
    await expect(off.inbox.act("mcp:figma", "login", "logged out")).rejects.toThrow(HintOffError);
    const none = world();
    none.facts.mcp = [{ server: "figma", loggedIn: false }];
    await expect(none.inbox.act("mcp:figma", "login", "logged out")).rejects.toThrow(HintOffError);
    const broken = world({ hints: { mcpLogin: async () => Promise.reject(new Error("server refused")) } });
    broken.facts.mcp = [{ server: "figma", loggedIn: false }];
    await expect(broken.inbox.act("mcp:figma", "login", "logged out")).rejects.toThrow(HintFailedError);
    await expect(broken.inbox.act("mcp:figma", "login", "logged out")).rejects.toThrow("server refused");
  });
});

describe("notices in words", () => {
  const subject = (title: string): NoticeSubject => ({ task: { id: TASK, title, identifier: "LUNA-41", state: "awaiting_approval", resumeTo: null, reason: null, lastRun: null, jira: null, failedCheck: null, archiveReason: null }, pr: null });

  async function made(options: WorldOptions) {
    const w = world(options);
    await w.started();
    w.facts.tickets = [gateTicket()];
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    return w;
  }

  it("carry the machine's words when noticeSubjects is given, asked once for the page", async () => {
    const asked: Array<ReadonlyArray<Notice["ref"]>> = [];
    const w = await made({ noticeSubjects: async (refs) => (asked.push(refs), new Map([[`task:${TASK}`, subject("Export CSV")]])) });
    const [notice] = await w.inbox.notices(null, 50);
    expect(notice).toMatchObject({ kind: "needs_you", title: "The plan for LUNA-41 is ready", key: "LUNA-41", tone: "plain", actor: null });
    expect(asked).toEqual([[{ entity: "task", id: TASK }]]);
  });

  it("carry null words when what they are about is gone", async () => {
    const w = await made({ noticeSubjects: async () => new Map() });
    expect((await w.inbox.notices(null, 50))[0]).toMatchObject({ kind: "needs_you", title: null, key: null, line: null, tone: null, actor: null });
  });

  it("carry no words without noticeSubjects", async () => {
    const w = await made({});
    const [notice] = await w.inbox.notices(null, 50);
    expect(notice).toBeDefined();
    expect(notice).not.toHaveProperty("title");
  });

  it("are made of the tickets that ended", async () => {
    const w = world();
    await w.started();
    w.facts.ended = [{ id: TASK, state: "closed", at: "2026-10-28T09:00:00.000Z" }];
    w.inbox.poke({ type: "task.updated" });
    await vi.advanceTimersByTimeAsync(60);
    expect(await w.kinds()).toEqual([`closed ${TASK}`]);
    await w.inbox.stop();
  });
});
