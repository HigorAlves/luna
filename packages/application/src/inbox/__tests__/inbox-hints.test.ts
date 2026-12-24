import { describe, expect, it, vi } from "vitest";

import { type InboxFacts, noFacts } from "@hardness/domain/inbox";
import { HintFailedError, HintNotAllowedError, HintOffError, type InboxHints, hintTarget, runHint } from "../inbox-hints.ts";

const facts: InboxFacts = {
  ...noFacts(),
  ticketDrafts: [{ ticket: "ACME-7", id: "td1", kind: "triage_note", status: "waiting", title: "Fix the gate", since: null, hash: "h-td1" }],
  complianceDrafts: [{ id: "cd1", kind: "policy", status: "edited", title: "Retention", summary: "", since: "2026-01-01T00:00:00.000Z", hash: "h-cd1" }],
  bases: [
    { repo: "acme/widgets", kind: "base", ref: "node:22" },
    { repo: "acme/widgets", kind: "dockerfile", ref: "sha-1" },
  ],
  mcp: [{ server: "calendar", loggedIn: false }],
};

describe("hintTarget", () => {
  it("names the target of each key from the facts", () => {
    expect(hintTarget("ticket_draft:td1", facts)).toEqual({ kind: "ticket_draft", ticket: "ACME-7", draft: "td1", hash: "h-td1" });
    expect(hintTarget("compliance_draft:cd1", facts)).toEqual({ kind: "compliance_draft", id: "cd1", hash: "h-cd1" });
    expect(hintTarget("base:acme/widgets:base", facts)).toEqual({ kind: "base", repo: "acme/widgets", ref: "node:22" });
    expect(hintTarget("base:acme/widgets:dockerfile", facts)).toEqual({ kind: "base", repo: "acme/widgets", ref: "sha-1" });
    expect(hintTarget("mcp:calendar", facts)).toEqual({ kind: "mcp", server: "calendar" });
  });

  it("gives null for a key that is not a hint's, or whose fact is gone", () => {
    for (const key of ["ticket:ACME-7", "pr:acme/widgets#4", "budget:t1", "jira:t1", "ticket_draft:gone", "compliance_draft:gone", "base:acme/other:base", "mcp:unknown", "nonsense"]) {
      expect(hintTarget(key, facts)).toBeNull();
    }
  });
});

const spies = () => ({
  approveTicketDraft: vi.fn().mockResolvedValue(undefined),
  ignoreTicketDraft: vi.fn().mockResolvedValue(undefined),
  approveComplianceDraft: vi.fn().mockResolvedValue(undefined),
  ignoreComplianceDraft: vi.fn().mockResolvedValue(undefined),
  approveBase: vi.fn().mockResolvedValue(undefined),
  mcpLogin: vi.fn().mockResolvedValue({ url: "https://login.example/start" }),
});

const ticketDraft = { kind: "ticket_draft", ticket: "ACME-7", draft: "td1", hash: "h-td1" } as const;
const complianceDraft = { kind: "compliance_draft", id: "cd1", hash: "h-cd1" } as const;
const base = { kind: "base", repo: "acme/widgets", ref: "node:22" } as const;
const mcp = { kind: "mcp", server: "calendar" } as const;

describe("runHint", () => {
  it("approves and ignores a draft with its hash", async () => {
    const hints = spies();
    expect(await runHint(hints, ticketDraft, "approve")).toEqual({ url: null });
    expect(hints.approveTicketDraft).toHaveBeenCalledWith("ACME-7", "td1", "h-td1");
    await runHint(hints, ticketDraft, "ignore");
    expect(hints.ignoreTicketDraft).toHaveBeenCalledWith("ACME-7", "td1");
    await runHint(hints, complianceDraft, "approve");
    expect(hints.approveComplianceDraft).toHaveBeenCalledWith("cd1", "h-cd1");
    await runHint(hints, complianceDraft, "ignore");
    expect(hints.ignoreComplianceDraft).toHaveBeenCalledWith("cd1", "h-cd1");
  });

  it("approves a base with the reference the person saw", async () => {
    const hints = spies();
    await runHint(hints, base, "approve");
    expect(hints.approveBase).toHaveBeenCalledWith("acme/widgets", "node:22");
  });

  it("answers the url of a login, and null when the server is signed in", async () => {
    const hints = spies();
    expect(await runHint(hints, mcp, "login")).toEqual({ url: "https://login.example/start" });
    hints.mcpLogin.mockResolvedValue({ url: null });
    expect(await runHint(hints, mcp, "login")).toEqual({ url: null });
  });

  it("refuses an action the target has not", async () => {
    const hints = spies();
    await expect(runHint(hints, ticketDraft, "login")).rejects.toBeInstanceOf(HintNotAllowedError);
    await expect(runHint(hints, base, "ignore")).rejects.toBeInstanceOf(HintNotAllowedError);
    await expect(runHint(hints, base, "login")).rejects.toBeInstanceOf(HintNotAllowedError);
    await expect(runHint(hints, mcp, "approve")).rejects.toBeInstanceOf(HintNotAllowedError);
    await expect(runHint(hints, mcp, "ignore")).rejects.toBeInstanceOf(HintNotAllowedError);
    expect(hints.mcpLogin).not.toHaveBeenCalled();
  });

  it("says the part is off when its hint is absent", async () => {
    const none: InboxHints = {};
    await expect(runHint(none, ticketDraft, "approve")).rejects.toBeInstanceOf(HintOffError);
    await expect(runHint(none, complianceDraft, "ignore")).rejects.toBeInstanceOf(HintOffError);
    await expect(runHint(none, base, "approve")).rejects.toBeInstanceOf(HintOffError);
    await expect(runHint(none, mcp, "login")).rejects.toBeInstanceOf(HintOffError);
  });

  it("keeps the words of a service that throws", async () => {
    const hints = spies();
    hints.approveBase.mockRejectedValue(new Error("registry refused"));
    const err = await runHint(hints, base, "approve").catch((e: unknown) => e);
    expect(err).toBeInstanceOf(HintFailedError);
    expect((err as Error).message).toBe("registry refused");
  });
});
