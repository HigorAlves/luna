// What the inbox runs for an item that is not a ticket's: a draft posted or kept back, an image approved, an MCP login started.
// The inbox calls the services through this port. It never imports one.
import type { InboxHint } from "@hardness/contracts";
import type { InboxFacts } from "@hardness/domain/inbox";

/** What runs an item's hint, each through the service's own path (bootstrap builds it from the other areas). One that is absent is a part that is off. */
export interface InboxHints {
  approveTicketDraft?(ticket: string, draft: string, hash: string): Promise<void>;
  ignoreTicketDraft?(ticket: string, draft: string): Promise<void>;
  approveComplianceDraft?(id: string, hash: string): Promise<void>;
  ignoreComplianceDraft?(id: string, hash: string): Promise<void>;
  /** `repo` as `BaseFacts.repo` names it; `ref` the reference the person saw. */
  approveBase?(repo: string, ref: string): Promise<void>;
  /** The page to open; null when the server is signed in already. */
  mcpLogin?(server: string): Promise<{ url: string | null }>;
}

export type HintTarget =
  | { kind: "ticket_draft"; ticket: string; draft: string; hash: string }
  | { kind: "compliance_draft"; id: string; hash: string }
  | { kind: "base"; repo: string; ref: string }
  | { kind: "mcp"; server: string };

/** 400 `not_allowed`: the item has no such action, or it is a ticket's (its own routes answer it). */
export class HintNotAllowedError extends Error {}
/** 503 `hint_off`: the part that runs it is off on this machine. */
export class HintOffError extends Error {}
/** 502 `hint_failed`: the service refused it; its message is kept. */
export class HintFailedError extends Error {}

const after = (key: string, prefix: string): string | null => (key.startsWith(prefix) ? key.slice(prefix.length) : null);

/** What an item's key names, from the facts the inbox holds; null for a ticket's item, a PR, a budget, a Jira one. Pure. */
export function hintTarget(key: string, facts: InboxFacts): HintTarget | null {
  const ticketDraft = after(key, "ticket_draft:");
  if (ticketDraft !== null) {
    const d = facts.ticketDrafts.find((x) => x.id === ticketDraft);
    return d ? { kind: "ticket_draft", ticket: d.ticket, draft: d.id, hash: d.hash } : null;
  }
  const complianceDraft = after(key, "compliance_draft:");
  if (complianceDraft !== null) {
    const d = facts.complianceDrafts.find((x) => x.id === complianceDraft);
    return d ? { kind: "compliance_draft", id: d.id, hash: d.hash } : null;
  }
  const base = after(key, "base:");
  if (base !== null) {
    // The kind is the last part: a repo never holds a colon.
    const b = facts.bases.find((x) => `${x.repo}:${x.kind}` === base);
    return b ? { kind: "base", repo: b.repo, ref: b.ref } : null;
  }
  const server = after(key, "mcp:");
  if (server !== null) return facts.mcp.some((m) => m.server === server) ? { kind: "mcp", server } : null;
  return null;
}

const NO_URL = { url: null };

/** Runs `action` on `target`. `login` only on `mcp`; `ignore` only on a draft; `approve` on a draft or a base. */
export async function runHint(hints: InboxHints, target: HintTarget, action: InboxHint): Promise<{ url: string | null }> {
  const run = await pick(hints, target, action);
  try {
    return await run();
  } catch (error) {
    throw new HintFailedError(error instanceof Error ? error.message : String(error), { cause: error });
  }
}

// Checks the action first and the part second, so a wrong action never reads as "off".
async function pick(hints: InboxHints, target: HintTarget, action: InboxHint): Promise<() => Promise<{ url: string | null }>> {
  const off = (): never => {
    throw new HintOffError(`${target.kind} ${action} is off on this machine`);
  };
  const done = (call: Promise<void>) => call.then(() => NO_URL);
  switch (target.kind) {
    case "ticket_draft": {
      const t = target;
      if (action === "approve") return hints.approveTicketDraft ? () => done(hints.approveTicketDraft!(t.ticket, t.draft, t.hash)) : off();
      if (action === "ignore") return hints.ignoreTicketDraft ? () => done(hints.ignoreTicketDraft!(t.ticket, t.draft)) : off();
      break;
    }
    case "compliance_draft": {
      const t = target;
      if (action === "approve") return hints.approveComplianceDraft ? () => done(hints.approveComplianceDraft!(t.id, t.hash)) : off();
      if (action === "ignore") return hints.ignoreComplianceDraft ? () => done(hints.ignoreComplianceDraft!(t.id, t.hash)) : off();
      break;
    }
    case "base": {
      const t = target;
      if (action === "approve") return hints.approveBase ? () => done(hints.approveBase!(t.repo, t.ref)) : off();
      break;
    }
    case "mcp": {
      const t = target;
      if (action === "login") return hints.mcpLogin ? async () => ({ url: (await hints.mcpLogin!(t.server)).url }) : off();
      break;
    }
  }
  throw new HintNotAllowedError(`${target.kind} has no ${action} action`);
}
