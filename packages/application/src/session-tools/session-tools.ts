// The tools of the machine's MCP server at work (RFC 0018): what an agent asks is read from the board, GitHub, Jira and the backlog, and what it proposes
// becomes a card. A wrong name, a refusal and a failure are the tool's answer, in words that let the agent ask again.
// A token of the `setup` scope runs the setup tools and no other (RFC 0019).
import { randomBytes } from "node:crypto";

import { z } from "zod";

import { type AgentToken, ChangeSetInput, type ChangeSet, type ChangeTarget, type Task, isTerminal } from "@hardness/contracts";
import {
  CALLS_A_MINUTE, OUTSIDE_CALLS_A_MINUTE, TICKET_SECTIONS_DEFAULT, type TicketReads, type TicketSection, ToolRate, backlogRow, changesAnswer, cleanDeep, cleanLine, issueAnswer, issueNamed, issueRow, jiraOptionsAnswer, jiraProjectNamed, listText, pullAnswer, pullNamed,
  pullRow, pullWords, ticketAnswer, ticketName, ticketRow, untrusted, workStatus,
} from "@hardness/domain/session-tools";
import { siteOfLink } from "@hardness/domain/shared";
import { pullOf } from "@hardness/domain/tasks";
import { SiteRequiredError } from "@application/jira/jira.ts";
import { OwnTicket, heldTicket } from "./own-ticket.ts";
import type { SessionToolsOptions } from "./ports.ts";
import { SetupTools } from "./setup-tools.ts";
import { type ProposedRow, SESSION_TOOLS, type SessionToolName, type ToolArgs } from "./tool-list.ts";
import { Wrong } from "./wrong.ts";

export interface ToolAnswer {
  text: string;
  isError: boolean;
  /** The same answer as a few fixed words, for a client that reads no text. Only `repo_health` has one. */
  structured?: Record<string, string>;
}
/** What a tool gives back: its text, or its text with the fixed words beside it. */
type Told = string | { text: string; structured: Record<string, string> };
/** Who asks: the holder of the token, and what tells the machine that nobody waits for the answer any more. */
interface Call {
  caller: AgentToken;
  mark: string;
  signal: AbortSignal | undefined;
}
type Handlers = { [N in SessionToolName]: (args: ToolArgs<N>, call: Call) => Promise<Told> };

const WAIT_MS = 4 * 60_000;
/** The rows that one place gives to a search of them all. */
const FOUND_MAX = 15;
/** The proposals that `changes_status` tells of when none is named. */
const SETS_TOLD = 10;
/** The sections that are written without the ticket's detail. */
const HELD: ReadonlySet<TicketSection> = new Set(["text", "parts", "timeline", "comments", "diff"]);

const has = (words: string, ...texts: Array<string | null | undefined>): boolean => texts.some((text) => text?.toLowerCase().includes(words.toLowerCase()));
const said = (name: string): string => cleanLine(name, 80);
function pull(name: string): { repo: string; number: number } {
  const named = pullNamed(name);
  if (!named) throw new Wrong("Name a pull request on github.com: owner/name#42.");
  return named;
}
const sameName = (a: string | null | undefined, b: string): boolean => a?.toLowerCase() === b.toLowerCase();
const SETUP_TOOLS = Object.entries(SESSION_TOOLS).flatMap(([name, { setup }]) => (setup ? [name] : []));

export class SessionTools {
  private readonly rate = new ToolRate();
  private readonly now: () => Date;
  private readonly waitMs: number;
  private readonly own: OwnTicket;
  private readonly setup: SetupTools;
  /** What an MCP server lists. Those of a session's `own` ticket are for a caller that has a session. A token of the `setup` scope gets the `setup` ones alone. */
  readonly list = Object.entries(SESSION_TOOLS).map(([name, { description, input, readOnly, own, setup }]) => ({ name: name as SessionToolName, description, input, readOnly: readOnly ?? true, own: own ?? false, setup: setup ?? false }));

  constructor(private readonly on: SessionToolsOptions) {
    this.now = on.now ?? (() => new Date());
    this.waitMs = on.waitMs ?? WAIT_MS;
    this.own = new OwnTicket(on.own);
    this.setup = new SetupTools({ setup: on.setup, proofs: on.proofs, tickets: () => on.reads.tickets(), waitMs: this.waitMs });
  }

  async call(name: string, args: unknown, caller: AgentToken, signal?: AbortSignal): Promise<ToolAnswer> {
    const call: Call = { caller, mark: randomBytes(4).toString("hex"), signal };
    try {
      const told = await this.run(name, args, call);
      return typeof told === "string" ? { text: this.on.redact(told), isError: false } : { text: this.on.redact(told.text), isError: false, structured: told.structured };
    } catch (error) {
      if (error instanceof Wrong) return { text: this.on.redact(error.message), isError: true };
      if (!(error instanceof Error)) throw error;
      // It may quote an issue, a branch or a title.
      return { text: this.on.redact(`It did not work.\n\n${untrusted("the machine", error.message, call.mark)}`), isError: true };
    }
  }

  private run(name: string, given: unknown, call: Call): Promise<Told> {
    if (!Object.hasOwn(SESSION_TOOLS, name)) throw new Wrong(`There is no tool ${said(name)}.`);
    const known = name as SessionToolName;
    const { input, outside, setup } = SESSION_TOOLS[known] as { input: z.ZodObject; outside?: (args: unknown) => boolean; setup?: true };
    // The server lists a setup token these tools alone. This holds whatever a server lists.
    if (call.caller.scope !== "full" && !setup) throw new Wrong(`A setup token does not run ${known}. It runs ${SETUP_TOOLS.join(", ")}.`);
    const read = input.safeParse(given ?? {});
    if (!read.success) throw new Wrong(z.prettifyError(read.error));
    const reaches = outside?.(read.data) ?? false;
    if (!this.rate.take(call.caller.id, reaches, this.now().getTime())) throw new Wrong(`That is ${reaches ? `${OUTSIDE_CALLS_A_MINUTE} calls to Jira or GitHub` : `${CALLS_A_MINUTE} calls`} a minute at most: wait, and ask for less.`);
    return (this.handlers[known] as (args: unknown, call: Call) => Promise<Told>)(read.data, call);
  }

  private readonly handlers: Handlers = {
    luna_search: ({ query }, { mark }) => this.search(query, mark),
    ticket_list: async ({ project, column, query }, { mark }) => {
      const found = (await this.tasks()).filter((t) => (!project || sameName(t.projectRef?.name, project) || sameName(t.projectRef?.prefix, project)) && (!column || sameName(t.column, column)) && (!query || has(query, t.title)));
      return untrusted("the tickets", listText(found.map(ticketRow), "No ticket fits."), mark);
    },
    ticket_read: async ({ ticket, sections, file }, { mark }) => this.readTicket(await this.ticket(ticket), sections ?? TICKET_SECTIONS_DEFAULT, file, mark),
    work_status: async (_, { mark }) => {
      const { prs } = this.on.reads.pulls();
      const work = (await this.on.reads.tickets()).filter(({ task }) => task.state !== "draft" && !isTerminal(task.state));
      return workStatus(work.map(({ task, since }) => {
        const pr = pullOf(task, prs);
        return { task, since: since?.toISOString() ?? null, pr: pr ? pullWords(pr) : null };
      }), this.now(), mark);
    },
    pr_list: async ({ repo }, { mark }) => untrusted("GitHub", listText(this.pulls().filter((p) => !repo || sameName(p.repo, repo)).map(pullRow), "No open pull request fits."), mark),
    pr_read: async ({ pr, file }, { mark }) => {
      const { repo, number } = pull(pr);
      const [detail, patch] = await Promise.all([this.on.reads.pull(repo, number), file ? this.on.reads.patch(repo, number, file) : null]);
      return pullAnswer(detail, patch, mark);
    },
    jira_search: async ({ query, site }, { mark }) => untrusted("Jira", listText((await this.on.reads.jiraSearch(query, site)).map(issueRow), "No issue fits."), mark),
    jira_read: async ({ issue }, { mark }) => {
      const { site, key } = await this.issue(issue);
      return issueAnswer(await this.on.reads.jira.detail(site, key), mark);
    },
    jira_options: (args, { mark }) => this.options(args, mark),
    backlog_list: async ({ query }, { mark }) => untrusted("the backlog", listText((await this.on.reads.backlog()).filter((b) => !query || has(query, b.title, b.text)).map(backlogRow), "No candidate fits."), mark),
    task_read: async (_, { caller, mark }) => this.readTicket(await this.held(caller), ["text", "triage", "comments"], undefined, mark),
    task_comment: async (args, { caller }) => this.own.comment(await this.held(caller), args),
    task_status: async (args, { caller }) => this.own.status(await this.held(caller), args),
    task_check: async (args, { caller }) => {
      const held = await this.held(caller);
      return this.own.check({ ...held, subtasks: await this.on.reads.subtasks(held.id) }, args);
    },
    task_update: async (args, { caller }) => this.own.update(await this.held(caller), args),
    repo_health: async (args, { mark }) => {
      const { text, structured } = await this.setup.health(args, mark);
      return { text, structured: { ...structured } };
    },
    config_check: async (args) => this.setup.check(args),
    config_prove: (args, { mark, signal }) => this.setup.prove(args, mark, signal),
    changes_propose: (args, call) => this.propose(args, call),
    changes_status: async ({ id }, { caller, mark }) => {
      const mine = sourceOf(caller).id;
      if (id === undefined) return (await this.on.changes.list({ session: mine, state: "all" })).slice(0, SETS_TOLD).map((set) => changesAnswer(set, mark)).join("\n\n") || "You made no proposal.";
      const set = await this.on.changes.get(id);
      if (set?.from.id !== mine) throw new Wrong(`You made no proposal ${id}.`);
      return changesAnswer(set, mark);
    },
  };

  /** The last changed first. */
  private async tasks(): Promise<Task[]> {
    return (await this.on.reads.tickets()).map(({ task }) => task).sort((a, b) => Date.parse(b.updatedAt) - Date.parse(a.updatedAt));
  }

  private async held(caller: AgentToken) {
    return heldTicket((await this.on.reads.tickets()).map(({ task }) => task), caller);
  }

  private pulls() {
    const { prs, error } = this.on.reads.pulls();
    if (prs.length === 0 && error !== null) throw new Error(`GitHub was not read: ${error}`);
    return prs;
  }

  /** Each place that answers. One that does not is named, and hides none of the others. */
  private async search(words: string, mark: string): Promise<string> {
    const { reads } = this.on;
    const places: Array<[string, string, () => Promise<string[]>]> = [
      ["the tickets", "ticket", async () => (await this.tasks()).filter((t) => has(words, t.title, t.description, t.identifier, t.jira?.key)).map(ticketRow)],
      ["GitHub", "pull request", async () => this.pulls().filter((p) => has(words, p.title, p.headRef, `${p.repo}#${p.number}`)).map(pullRow)],
      ["Jira", "jira", async () => (await reads.jiraSearch(words)).map(issueRow)],
      ["the backlog", "backlog", async () => (await reads.backlog()).filter((b) => has(words, b.title, b.text)).map(backlogRow)],
    ];
    const away: string[] = [];
    const found = await Promise.all(places.map(async ([place, kind, read]) => {
      try {
        return (await read()).slice(0, FOUND_MAX).map((row) => `${kind} · ${row}`);
      } catch {
        away.push(place);
        return [];
      }
    }));
    return untrusted("several places", listText(found.flat(), "Nothing fits."), mark) + (away.length > 0 ? `\n\nNot searched: ${away.join(", ")}.` : "");
  }

  /** Those that a name fits: a number, an id, or the issue they hold. The open ones, when there are some. */
  private async named(name: string): Promise<Task[]> {
    const issue = issueNamed(name);
    const fits = (await this.tasks()).filter((t) => (!issue?.site && (t.id === name.trim().toLowerCase() || sameName(t.identifier, name.trim()))) || (issue !== null && t.jira?.key === issue.key && (!issue.site || siteOfLink(t.jira) === issue.site)));
    const open = fits.filter((t) => !isTerminal(t.state));
    return open.length > 0 ? open : fits;
  }

  private one(name: string, found: readonly Task[]): Task | null {
    if (found.length > 1) throw new Wrong(`${said(name)} is ${found.length} tickets: use an id. ${found.map((t) => `${ticketName(t)} is ${t.id}`).join(", ")}.`);
    return found[0] ?? null;
  }

  private async ticket(name: string): Promise<Task> {
    const found = this.one(name, await this.named(name));
    if (!found) throw new Wrong(`No ticket is called ${said(name)}.${issueNamed(name) ? " jira_read reads an issue that is not on the board." : ""}`);
    return found;
  }

  private async readTicket(task: Task, asked: readonly TicketSection[], file: string | undefined, mark: string): Promise<string> {
    const { reads } = this.on;
    const sections = file !== undefined && !asked.includes("diff") ? [...asked, "diff" as const] : asked;
    const out: TicketReads = { task };
    const problems: string[] = [];
    const read = async <K extends keyof TicketReads>(part: K, wanted: boolean, ask: () => Promise<TicketReads[K]>): Promise<void> => {
      if (!wanted) return;
      try {
        out[part] = await ask();
      } catch (error) {
        problems.push(error instanceof Error ? error.message : String(error));
      }
    };
    await Promise.all([
      read("detail", sections.some((s) => !HELD.has(s)), () => reads.detail(task.id)),
      read("comments", sections.includes("comments"), () => reads.comments(task.id)),
      read("subtasks", sections.includes("text"), () => reads.subtasks(task.id)),
      read("timeline", sections.includes("timeline"), () => reads.timeline(task.id)),
      read("pr", sections.includes("pr"), () => reads.livePr(task.id)),
      read("diff", sections.includes("diff"), () => reads.diff(task.id, file)),
      read("related", sections.includes("parts"), () => this.tasks()),
    ]);
    return ticketAnswer({ ...out, problems }, sections, mark);
  }

  /** An issue with its site. A bare key is never guessed at when several sites may have it. */
  private async issue(name: string): Promise<{ site: string; key: string }> {
    const named = issueNamed(name);
    if (!named) throw new Wrong("Name an issue: acme.atlassian.net/PLAT-12.");
    const { jira, jiraSearch } = this.on.reads;
    try {
      return { site: jira.siteNamed(named.site), key: named.key };
    } catch (error) {
      if (!(error instanceof SiteRequiredError)) throw error;
    }
    const sites = [...new Set((await jiraSearch(named.key)).flatMap((hit) => (hit.key === named.key && hit.site ? [hit.site] : [])))].sort();
    if (sites.length === 0) throw new Wrong(`No site has ${named.key}.`);
    if (sites.length > 1) throw new Wrong(`${named.key} is on ${sites.join(" and on ")}: name the site.`);
    return { site: sites[0]!, key: named.key };
  }

  private async options({ project, issue, issueType }: ToolArgs<"jira_options">, mark: string): Promise<string> {
    const { jira } = this.on.reads;
    if (!project && !issue) {
      const { projects } = await jira.projects();
      return untrusted("Jira", listText(projects.map((p) => `${p.site}/${p.key} · ${cleanLine(p.name, 100)}`), "It has no project."), mark);
    }
    const about = issue ? await this.issue(issue) : null;
    const named = project ? jiraProjectNamed(project) : { site: about!.site, project: about!.key.slice(0, about!.key.lastIndexOf("-")) };
    if (!named) throw new Wrong("Name a Jira project by its key: PLAT, or acme.atlassian.net/PLAT.");
    const site = jira.siteNamed(named.site);
    const [types, epics] = await Promise.all([jira.issueTypes(site, named.project), jira.epics(site, named.project)]);
    const type = issueType ? types.find((t) => sameName(t.name, issueType)) : undefined;
    if (issueType && !type) throw new Wrong(`${named.project} has no issue type ${said(issueType)}: it has ${types.map((t) => cleanLine(t.name, 60)).join(", ") || "none"}.`);
    const [fields, to] = await Promise.all([type ? jira.createFields(site, named.project, type.id) : null, about ? jira.transitions(about.site, about.key) : null]);
    return jiraOptionsAnswer({ site, project: named.project, types, epics, form: type && fields ? { type: type.name, fields } : undefined, moves: about && to ? { key: about.key, to } : undefined }, mark);
  }

  /** What a row is about: a ticket of the board, else an issue, which the change sets look for in Jira. */
  private async target(name: string): Promise<ChangeTarget> {
    const issue = issueNamed(name);
    // An issue that is named whole is that issue: the change sets find the ticket that holds it.
    if (issue?.site) return { issue: { site: issue.site, key: issue.key } };
    const found = this.one(name, await this.named(name));
    if (found) return { ticket: found.id };
    if (issue) return { issue: { key: issue.key } };
    throw new Wrong(`No ticket is called ${said(name)}: use LUNA-14, a ticket's id, or a Jira issue (acme.atlassian.net/PLAT-12).`);
  }

  private async placeOf({ project, jira, parent }: NonNullable<ToolArgs<"changes_propose">["place"]>): Promise<ChangeSetInput["place"]> {
    const named = jira ? jiraProjectNamed(jira) : null;
    if (jira && !named) throw new Wrong("place.jira is a Jira project's key: PLAT, or acme.atlassian.net/PLAT.");
    if (parent && !named) throw new Wrong("place.parent is an epic of a Jira project: name the project in place.jira.");
    const epic = parent ? issueNamed(parent) : null;
    if (parent && !epic) throw new Wrong("place.parent is an epic's key: PLAT-9.");
    const projects = project ? await this.on.reads.projects() : [];
    const home = project ? projects.find((p) => p.id === project || sameName(p.name, project) || sameName(p.prefix, project)) : undefined;
    if (project && !home) throw new Wrong(`The board has no project ${said(project)}: it has ${projects.map((p) => cleanLine(p.name, 60)).join(", ") || "none"}.`);
    return { ...(named ? { jira: { ...named, ...(epic ? { parent: epic.key } : {}) } } : {}), ...(home ? { project: home.id } : {}) };
  }

  private async propose(args: ToolArgs<"changes_propose">, { caller, mark, signal }: Call): Promise<string> {
    // A person reads it on a card: it holds nothing that they would not see.
    const { title, why, of, place, rows, replaces } = cleanDeep(args) as ToolArgs<"changes_propose">;
    const row = async ({ on, pr, repo, ...rest }: ProposedRow) => ({
      ...rest,
      ...(rest.title === undefined ? {} : { title: cleanLine(rest.title) }),
      ...(on === undefined ? {} : { on: await this.target(on) }),
      ...(pr === undefined ? {} : { pr: pull(pr) }),
      ...(repo === undefined ? {} : { repo: repo.replace(/^(?:https?:\/\/)?github\.com\//i, "") }),
    });
    const input = {
      title: cleanLine(title), why, rows: await Promise.all(rows.map(row)),
      ...(of === undefined ? {} : { of: await this.target(of) }), ...(place === undefined ? {} : { place: await this.placeOf(place) }), ...(replaces === undefined ? {} : { replaces }),
    };
    const read = ChangeSetInput.safeParse(input);
    if (!read.success) throw new Wrong(z.prettifyError(read.error));
    const set = await this.answered(await this.on.changes.propose(read.data, sourceOf(caller)), signal);
    const waits = set.state === "open" || set.state === "applying";
    return changesAnswer(set, mark) + (waits ? "\n\nThe user has not answered yet. Do not wait for it: go on, or end your turn. changes_status says what became of it." : "");
  }

  /** The set once the person did something with it; as it is, when the time is over or when nobody listens any more. */
  private answered(set: ChangeSet, signal?: AbortSignal): Promise<ChangeSet> {
    const notes = (of: ChangeSet): string => JSON.stringify(of.rows.map((row) => row.message));
    // An apply that found a row out of date sends nothing, and leaves the card open with the reason on the row.
    const isAnswer = (now: ChangeSet): boolean => (now.state === "open" ? notes(now) !== notes(set) : now.state !== "applying");
    return new Promise((resolve) => {
      let last = set;
      const quit = (): void => {
        stop();
        clearTimeout(timer);
        signal?.removeEventListener("abort", quit);
        resolve(last);
      };
      const look = async (): Promise<void> => {
        last = (await this.on.changes.get(set.id).catch(() => null)) ?? last;
        if (isAnswer(last)) quit();
      };
      const stop = this.on.onChange((id) => void (id === set.id && look()));
      const timer = setTimeout(quit, this.waitMs);
      signal?.addEventListener("abort", quit, { once: true });
      if (signal?.aborted) quit();
      // It may have been answered before anybody listened.
      else void look();
    });
  }
}

/** An agent that Luna runs is its session; one in a terminal is its token. */
const sourceOf = ({ id, label, session }: AgentToken) => (session === null ? ({ kind: "terminal", id, label } as const) : ({ kind: "session", id: session, label } as const));
