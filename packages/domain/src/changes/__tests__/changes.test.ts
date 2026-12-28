import { describe, expect, it } from "vitest";

import { type KeptRow, asTicked, boardDescription, changeHash, changeProblems, interrupted, phasesOf, rowName, settledState, tickProblems } from "../changes.ts";

const ref = (id: string | null, key: string | null = null) => ({
  ticket: id ? { id, label: "LUNA-41", title: "Export", column: "Triage" } : null,
  issue: key ? { site: "acme.atlassian.net", key, url: `https://acme.atlassian.net/browse/${key}`, title: "Export", status: "To Do" } : null,
});
const kept = { state: "open" as const, message: null, made: null, done: [], guard: {} };
const create = (id: string, name: string, after: string[] = []): KeptRow => ({ ...kept, id, kind: "create", ref: name, title: name, description: "", criteria: [], issue: null, after, linkTo: null });
const comment = (id: string, on = ref("t1", "PLAT-1")): KeptRow => ({ ...kept, id, kind: "comment", on, body: "Not needed", listNew: false });
const edit = (id: string, on = ref("t1", "PLAT-1"), field: "title" | "labels" = "title"): KeptRow => ({ ...kept, id, kind: "edit", on, fields: [{ field, before: "a", after: "b" }], loses: [], media: 0 });
const move = (id: string, on = ref("t1", "PLAT-1")): KeptRow => ({ ...kept, id, kind: "move", on, from: "To Do", to: "Closed", fields: {} });
const archive = (id: string, reason: "not_needed" | "split" = "not_needed", on = ref("t1")): KeptRow => ({ ...kept, id, kind: "archive", on, reason });
const plan = (id: string, on = ref("t1")): KeptRow => ({ ...kept, id, kind: "approve_plan", on, plan: { brief: "", steps: 1, risk: "low" } });
const sendBack = (id: string, on = ref("t1")): KeptRow => ({ ...kept, id, kind: "send_back", on, note: "smaller" });
const handOff = (id: string, on = ref("t1", "PLAT-1")): KeptRow => ({ ...kept, id, kind: "hand_off", on, title: "Export", description: "", criteria: [], changed: [], branch: null, note: null });
const pull = { repo: "acme/app", number: 42, title: "Export", url: "https://github.com/acme/app/pull/42" };
const prOpen = (id: string, branch = "feat/csv", repo = "acme/app"): KeptRow => ({ ...kept, id, kind: "pr_open", repo, branch, base: "main", title: "Export", body: "", as: "ana" });
const prComment = (id: string): KeptRow => ({ ...kept, id, kind: "pr_comment", pr: pull, body: "Done", as: "ana" });
const prReply = (id: string): KeptRow => ({ ...kept, id, kind: "pr_reply", pr: pull, thread: { id: "T1", path: "a.ts", line: 3, last: null }, body: "Done", as: "ana" });

describe("changeHash", () => {
  const set = { title: "Split it", why: "Too big", rows: [comment("1"), archive("2")] };

  it("names what the card says, whatever became of the rows since", () => {
    const later = { ...set, rows: set.rows.map((row) => ({ ...row, state: "failed" as const, message: "no", done: ["jira" as const], guard: { seq: 9 } })) };
    expect(changeHash(later)).toBe(changeHash(set));
  });

  it("changes with a word of any row", () => {
    expect(changeHash({ ...set, rows: [{ ...comment("1"), body: "Needed" } as KeptRow, archive("2")] })).not.toBe(changeHash(set));
    expect(changeHash({ ...set, why: "Too small" })).not.toBe(changeHash(set));
  });
});

describe("phasesOf", () => {
  it("runs edits, new tickets, comments, moves, the archive and then the gate's answer", () => {
    const rows = [plan("1", ref("t2")), archive("2"), move("3"), comment("4"), create("5", "a"), edit("6")];
    expect(phasesOf(rows).map((phase) => phase.map((row) => row.id))).toEqual([["6"], ["5"], ["4"], ["3"], ["2"], ["1"]]);
  });

  it("opens a pull request before what is said, and hands the ticket over last", () => {
    const rows = [handOff("1"), prReply("2"), prComment("3"), comment("4"), prOpen("5"), create("6", "a")];
    expect(phasesOf(rows).map((phase) => phase.map((row) => row.id))).toEqual([["6"], ["5"], ["2", "3", "4"], ["1"]]);
  });

  it("makes a new ticket after the ones it waits for, whatever their order", () => {
    const rows = [create("1", "c", ["b"]), create("2", "b", ["a"]), create("3", "a")];
    expect(phasesOf(rows)[0]!.map((row) => row.id)).toEqual(["3", "2", "1"]);
  });
});

describe("changeProblems", () => {
  it("finds none in a breakdown, nor in an end of a ticket that is not needed", () => {
    expect(changeProblems([create("1", "a"), create("2", "b", ["a"]), comment("3"), move("4"), archive("5", "split")])).toEqual([]);
    expect(changeProblems([comment("1"), move("2"), archive("3")])).toEqual([]);
  });

  it("refuses the approval of a plan with a new text for its ticket: the plan was made for the old one", () => {
    expect(changeProblems([edit("1"), plan("2")])).toEqual(["row 2: LUNA-41 gets a new text in this set, so its plan cannot be approved with it. Send the plan back instead."]);
    // Labels are no part of what the plan was made from.
    expect(changeProblems([edit("1", ref("t1", "PLAT-1"), "labels"), plan("2")])).toEqual([]);
  });

  it("refuses two rows that say the same thing of one ticket, or a gate's answer for a ticket that ends", () => {
    expect(changeProblems([edit("1"), edit("2")])).toEqual(["row 2: LUNA-41 has another edit in this set"]);
    expect(changeProblems([move("1"), move("2")])).toEqual(["row 2: LUNA-41 has another move in this set"]);
    expect(changeProblems([plan("1"), sendBack("2")])).toEqual(["row 2: LUNA-41 has another answer to its gate in this set"]);
    expect(changeProblems([sendBack("1"), archive("2")])).toEqual(["row 1: LUNA-41 is archived in this set, so its gate needs no answer"]);
    // An issue that no ticket holds goes by its key.
    expect(changeProblems([move("1", ref(null, "PLAT-9")), move("2", ref(null, "PLAT-9"))])).toEqual(["row 2: PLAT-9 has another move in this set"]);
  });

  it("refuses a hand-off with a new text for its ticket: the user hands over what the row shows", () => {
    expect(changeProblems([edit("1"), handOff("2")])).toEqual(["row 2: LUNA-41 gets a new text in this set, so it cannot be handed over with it. Propose the hand-off once the edit is applied."]);
    expect(changeProblems([edit("1", ref("t1", "PLAT-1"), "labels"), comment("2"), prComment("3"), handOff("4")])).toEqual([]);
    expect(changeProblems([handOff("1"), handOff("2")])).toEqual(["row 2: LUNA-41 has another hand-off in this set"]);
  });

  it("refuses a second pull request of one branch, and takes several comments on one", () => {
    expect(changeProblems([prOpen("1"), prOpen("2", "feat/csv", "Acme/App")])).toEqual(["row 2: feat/csv of Acme/App has another pull request in this set"]);
    expect(changeProblems([prOpen("1"), prOpen("2", "feat/pdf"), prComment("3"), prComment("4"), prReply("5")])).toEqual([]);
  });

  it("refuses a ticket archived as split with nothing it is split into", () => {
    expect(changeProblems([archive("1", "split")])).toEqual(["row 1: LUNA-41 is archived as split, and the set makes no new ticket"]);
  });

  it("refuses new tickets that wait for one that is not there, for each other, or that share a name", () => {
    expect(changeProblems([create("1", "a", ["z"])])).toEqual(["row 1: it waits for z, which is no new ticket of this set"]);
    expect(changeProblems([create("1", "a", ["b"]), create("2", "b", ["a"])])).toEqual(["the new tickets wait for each other: a, b"]);
    expect(changeProblems([create("1", "a"), create("2", "a")])).toEqual(["row 2: another new ticket is called a"]);
  });
});

describe("settledState", () => {
  const as = (...states: KeptRow["state"][]) => states.map((state, i) => ({ ...comment(String(i)), state }));

  it("is over once each row went through, was unticked, or has an outcome nobody can know", () => {
    expect(settledState(as("applied", "skipped"))).toBe("applied");
    expect(settledState(as("applied", "unknown"))).toBe("applied");
  });

  it("still waits while a row failed or was held back by one", () => {
    expect(settledState(as("applied", "failed", "held"))).toBe("partial");
  });
});

describe("asTicked", () => {
  it("skips what is not ticked, and changes nothing that the card says", () => {
    const rows = [create("1", "csv"), create("2", "pdf", ["csv"]), create("3", "ui", ["csv", "pdf"]), comment("4")];
    const ticked = asTicked(rows, new Set(["1", "3"]));
    expect(ticked.map((row) => row.state)).toEqual(["held", "skipped", "held", "skipped"]);
    expect(changeHash({ title: "", why: "", rows: ticked })).toBe(changeHash({ title: "", why: "", rows }));
  });

  it("leaves what is over as it is on another try, and forgets why a ticked row failed", () => {
    const made: KeptRow = { ...create("1", "csv"), state: "applied" };
    const failed: KeptRow = { ...create("2", "pdf", ["csv"]), state: "failed", message: "no", done: ["jira"] };
    const lost: KeptRow = { ...comment("3"), state: "unknown", message: "it may have been made" };
    expect(asTicked([made, failed, lost], new Set(["1", "2", "3"]))).toEqual([made, { ...failed, state: "held", message: null }, lost]);
  });
});

describe("tickProblems", () => {
  it("does not end a ticket as split when none of its new tickets is ticked or made", () => {
    const rows = [create("1", "csv"), archive("2", "split")];
    expect(tickProblems(asTicked(rows, new Set(["1", "2"])))).toEqual([]);
    expect(tickProblems(asTicked(rows, new Set(["2"])))).toEqual(["row 2: LUNA-41 is archived as split, and no new ticket is ticked"]);
    expect(tickProblems(asTicked([{ ...create("1", "csv"), state: "applied" }, archive("2", "split")], new Set(["2"])))).toEqual([]);
    expect(tickProblems(asTicked([archive("2")], new Set(["2"])))).toEqual([]);
  });
});

describe("boardDescription", () => {
  it("keeps what the ticket holds after its issue's description", () => {
    expect(boardDescription("Old text\n\n## Steps\n\nOpen it", "Old text", "New text")).toBe("New text\n\n## Steps\n\nOpen it");
  });

  it("is the new text alone when the ticket no longer starts with the issue's description, or has no issue", () => {
    expect(boardDescription("Written on the board", "Old text", "New text")).toBe("New text");
    expect(boardDescription("Written on the board", null, "New text")).toBe("New text");
    expect(boardDescription("Written on the board", "", "New text")).toBe("New text");
  });
});

describe("rowName", () => {
  it("is the ticket, the issue, the new ticket, the branch or the pull request that a row is about", () => {
    expect([comment("1"), move("2", ref(null, "PLAT-9")), create("3", "csv"), prOpen("4"), prComment("5"), prReply("6")].map(rowName)).toEqual(["LUNA-41", "PLAT-9", "csv", "feat/csv of acme/app", "acme/app#42", "acme/app#42"]);
  });
});

describe("interrupted", () => {
  it("never has a comment or a new issue sent again when nobody knows that it was made", () => {
    const issue = { site: "acme.atlassian.net", project: "PLAT", type: "Story", parent: null, labels: [], priority: null, fields: {} };
    const sending = (row: KeptRow): KeptRow => ({ ...row, state: "sending" });
    expect(interrupted(sending(comment("1")))).toBe("unknown");
    expect(interrupted(sending(comment("1", ref("t1"))))).toBe("failed");
    expect(interrupted(sending({ ...create("2", "csv"), issue } as KeptRow))).toBe("unknown");
    expect(interrupted(sending({ ...create("2", "csv"), issue, done: ["jira"] } as KeptRow))).toBe("failed");
    expect(interrupted(sending(create("2", "csv")))).toBe("failed");
    expect(interrupted(sending(edit("3")))).toBe("failed");
    expect(interrupted(sending(move("4")))).toBe("failed");
    expect(interrupted(sending(prComment("5")))).toBe("unknown");
    expect(interrupted(sending(prReply("5")))).toBe("unknown");
    // GitHub answers the pull request that is open already, and a ticket is handed over once.
    expect(interrupted(sending(prOpen("6")))).toBe("failed");
    expect(interrupted(sending(handOff("7")))).toBe("failed");
  });
});
