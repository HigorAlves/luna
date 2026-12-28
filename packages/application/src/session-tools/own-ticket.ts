// What a session does to the ticket that it holds (RFC 0018): it says where its work stands, and it edits the ticket's own text as its own edit.
// Which ticket that is, the machine's record says and never the session. Nothing here approves, moves or ends a ticket.
import { randomUUID } from "node:crypto";

import type { AgentToken, SessionAgent, SessionStatus, Task, TaskSession } from "@hardness/contracts";
import { cleanDeep, cleanLine } from "@hardness/domain/session-tools";
import { carriesSecret } from "@hardness/domain/shared";
import type { Pipeline } from "@application/pipeline/pipeline.ts";
import type { Planner } from "@application/tickets/planner.ts";
import type { Sessions } from "@application/tickets/sessions.ts";
import type { ToolArgs } from "./tool-list.ts";
import { Wrong } from "./wrong.ts";

export interface OwnTicketPort {
  pipeline: Pick<Pipeline, "noteSessionEdit" | "update">;
  planner: Pick<Planner, "comment" | "editSubtask">;
  sessions: Pick<Sessions, "report">;
}
/** A ticket with the session that holds it. */
export type Held = Task & { session: TaskSession };

const NAME: Record<SessionAgent, string> = { "claude-code": "Claude Code", codex: "Codex", apple: "Apple Intelligence" };
type State = ToolArgs<"task_status">["state"];
const LABEL: Record<State, string> = { working: "Working", waitingOnYou: "Waiting on you", blocked: "Blocked", done: "Done", failed: "Failed" };
const STATUS: Record<State, SessionStatus> = { working: "working", waitingOnYou: "waiting", blocked: "waiting", done: "done", failed: "failed" };

/** The ticket that the caller's session holds. A terminal's token is of no session. */
export function heldTicket(tasks: readonly Task[], { session }: AgentToken): Held {
  const found = session === null ? undefined : tasks.find((task): task is Held => task.state === "in_session" && task.session?.sessionId.toLowerCase() === session.toLowerCase());
  if (!found) throw new Wrong("This session holds no ticket. ticket_read reads any ticket, and changes_propose proposes a change to it.");
  return found;
}

/** What the agent wrote, as a person can see it. */
function written<T>(args: T): T {
  if (carriesSecret(JSON.stringify(args))) throw new Wrong("It holds something that reads as a secret: leave it out.");
  return cleanDeep(args) as T;
}

export class OwnTicket {
  constructor(private readonly on: OwnTicketPort) {}

  async comment(held: Held, args: ToolArgs<"task_comment">): Promise<string> {
    const { body } = written(args);
    await this.say(held, body, "summary");
    return "Posted on the ticket.";
  }

  async status({ id, session }: Held, args: ToolArgs<"task_status">): Promise<string> {
    const { state, reason, phase } = written(args);
    const line = `${LABEL[state]}${phase ? ` · ${cleanLine(phase)}` : ""}${reason ? `: ${cleanLine(reason)}` : ""}`;
    await this.on.sessions.report(id, { sessionId: session.sessionId, reportKey: randomUUID(), stage: "Build", status: STATUS[state], summary: line });
    await this.say({ id, session }, line, "status");
    return "The ticket shows it.";
  }

  async check({ id, session, subtasks }: Held & { subtasks: ReadonlyArray<{ id: string; seq: number }> }, { index, done = true }: ToolArgs<"task_check">): Promise<string> {
    const step = subtasks[index];
    if (!step) throw new Wrong(`The ticket has ${subtasks.length} subtasks, numbered from 0: task_read shows them.`);
    await this.on.pipeline.noteSessionEdit(id, ["subtasks"], session.sessionId);
    await this.on.planner.editSubtask(id, step.id, { done }, step.seq);
    return done ? "Ticked." : "Unticked.";
  }

  async update({ id, seq, session, ...ticket }: Held, args: ToolArgs<"task_update">): Promise<string> {
    const given = written(args);
    const wanted = { ...(given.title === undefined ? {} : { title: cleanLine(given.title) }), ...(given.description === undefined ? {} : { description: given.description }), ...(given.criteria === undefined ? {} : { criteria: given.criteria.map((one) => cleanLine(one)) }) };
    const named = Object.entries(wanted) as Array<[keyof typeof wanted, unknown]>;
    if (named.length === 0) throw new Wrong("Nothing to change: give a title, a description or criteria.");
    const patch = Object.fromEntries(named.filter(([field, text]) => JSON.stringify(text) !== JSON.stringify(ticket[field])));
    const fields = Object.keys(patch);
    if (fields.length === 0) return "It says that already.";
    // Marked first, as every edit of a session: one that is refused after leaves the ticket to a person, which is the safe side.
    await this.on.pipeline.noteSessionEdit(id, fields, session.sessionId);
    await this.on.pipeline.update(id, patch, Number(seq), session.sessionId);
    return "Changed.";
  }

  private async say({ id, session }: Pick<Held, "id" | "session">, body: string, kind: "summary" | "status"): Promise<void> {
    const comment = { body, author: "session", name: NAME[session.agent], kind };
    await this.on.planner.comment(id, comment, { key: randomUUID(), sent: comment });
  }
}
