// Fills in what each row of a proposal would do, from the board, Jira and GitHub as they are now (RFC 0018). It writes nothing. A row that cannot stand
// says why, and the whole proposal is refused with every reason at once, so that whoever wrote it can write it again.
import { CHANGE_CREATES_MAX, type ChangeInput, type ChangeRef, type ChangeSetInput, type ChangeSource, type ChangeTarget, type PrDetail, columnOf, isTerminal } from "@hardness/contracts";
import { type ChangeGuard, type KeptChangeSet, type KeptRow, type PlaceOrigin, type PlaceType, boardDescription, changeProblems, isEpic, nameOf, placeNewIssue } from "@hardness/domain/changes";
import { jiraOf } from "@hardness/domain/jira";
import { cardOf, carriesSecret, isShipCommand, siteOfLink, trustOf } from "@hardness/domain/shared";
import { type TaskRow, TaskNotFoundError, changedText, planStepsOf, questionsViewOf } from "@hardness/domain/tasks";
import { NoPullError } from "@application/github/pulls.ts";
import type { JiraIssueAbout } from "@application/jira/jira-issues.ts";
import { issueDescription } from "@application/jira/jira-tasks.ts";
import { jiraRefused } from "@application/jira/jira-issues.ts";
import { refusedBeforeSending } from "@application/ops/send-once.ts";
import { Refusal } from "@application/tickets/refusal.ts";
import { heldBy } from "@application/tickets/sessions.ts";
import type { ChangeSetsOptions } from "./change-ports.ts";

/** Why a row cannot stand. */
class Problem extends Error {}

type RowOf<K extends ChangeInput["kind"]> = Extract<ChangeInput, { kind: K }>;
type Body<K extends KeptRow["kind"]> = Omit<Extract<KeptRow, { kind: K }>, "id" | "state" | "message" | "made" | "guard" | "done"> & { guard?: ChangeGuard; message?: string };
type AnyBody = { [K in KeptRow["kind"]]: Body<K> }[KeptRow["kind"]];

/** A target as found: the ticket, the issue, or both when they are linked. */
interface Found {
  ref: ChangeRef;
  task: TaskRow | null;
}
type Origin = { found: Found; about: JiraIssueAbout | null };

const squash = (text: string): string => text.replace(/\s+/g, " ").trim();
const same = (a: unknown, b: unknown): boolean => JSON.stringify(a) === JSON.stringify(b);
/** Every string of a value. */
const wordsOf = (value: unknown): string[] => (typeof value === "string" ? [value] : value !== null && typeof value === "object" ? Object.values(value).flatMap(wordsOf) : []);
const projectOf = (key: string): string => key.slice(0, key.lastIndexOf("-"));

export class Proposal {
  private readonly tasks = new Map<string, Promise<TaskRow>>();
  private readonly labels = new Map<string, Promise<string>>();
  private readonly issues = new Map<string, Promise<JiraIssueAbout>>();
  private readonly types = new Map<string, Promise<readonly PlaceType[]>>();
  private readonly writers = new Map<string, Promise<string>>();
  private readonly pulls = new Map<string, Promise<PrDetail>>();
  private origin: Origin | null = null;

  constructor(
    private readonly on: Pick<ChangeSetsOptions, "pipeline" | "jira" | "github" | "projectOf">,
    private readonly input: ChangeSetInput,
    private readonly from: ChangeSource,
  ) {}

  /** The rows as they are kept, or every reason why they cannot be. */
  async read(): Promise<{ rows: KeptRow[]; home: KeptChangeSet["home"] } | { problems: string[] }> {
    const problems: string[] = [];
    const attempt = async <T>(where: string, read: () => Promise<T>): Promise<T | null> => {
      try {
        return await read();
      } catch (error) {
        if (!(error instanceof Problem || error instanceof TaskNotFoundError || error instanceof NoPullError || jiraRefused(error) || refusedBeforeSending(error))) throw error;
        problems.push(`${where}${(error as Error).message}`);
        return null;
      }
    };
    const { input } = this;
    if ([input.title, input.why].some(carriesSecret)) problems.push("the title or the reason holds something that reads as a secret");
    const creates = input.rows.filter((row) => row.kind === "create").length;
    if (creates > CHANGE_CREATES_MAX) problems.push(`a set makes ${CHANGE_CREATES_MAX} new tickets at most, and this one makes ${creates}`);
    const home = await attempt("", async () => {
      if (input.of) this.origin = await this.originOf(input.of);
      return this.home();
    });
    // The rows are read against where the new tickets go: without it, each would only say the same thing again.
    if (home === null || problems.length > 0) return { problems };
    const rows: KeptRow[] = [];
    for (const [index, row] of input.rows.entries()) {
      const id = String(index + 1);
      const body = await attempt(`row ${id}: `, async () => {
        if (wordsOf(row).some(carriesSecret)) throw new Problem("it holds something that reads as a secret");
        return this.row(row);
      });
      if (body) rows.push({ id, state: "open", message: null, made: null, guard: {}, done: [], ...body } as KeptRow);
    }
    if (problems.length === 0) problems.push(...changeProblems(rows));
    return problems.length > 0 ? { problems } : { rows, home };
  }

  private row(row: ChangeInput): Promise<AnyBody> {
    switch (row.kind) {
      case "edit":
        return this.edit(row);
      case "create":
        return this.create(row);
      case "comment":
        return this.comment(row);
      case "move":
        return this.move(row);
      case "archive":
        return this.archive(row);
      case "hand_off":
        return this.handOff(row);
      case "pr_open":
        return this.pullOpen(row);
      case "pr_comment":
        return this.pullComment(row);
      case "pr_reply":
        return this.pullReply(row);
      default:
        return this.gate(row);
    }
  }

  private async edit(row: RowOf<"edit">): Promise<Body<"edit">> {
    const found = await this.find(row.on, { live: true });
    const { task, ref } = found;
    const { issue } = ref;
    if (task && isTerminal(task.state)) throw new Problem(`${nameOf(ref)} is over: it takes no edit`);
    if (!task && row.criteria !== undefined) throw new Problem(`${nameOf(ref)} is not on the board, which is where the criteria are: write them in the description`);
    if (!issue && (row.labels !== undefined || row.priority !== undefined)) throw new Problem(`${nameOf(ref)} has no Jira issue, so it has no labels and no priority to edit`);
    const text = issue ? await this.on.jira.text(issue.site, issue.key) : null;
    const fields: Body<"edit">["fields"] = [];
    const board: string[] = [];
    if (row.title !== undefined && ((text && text.summary !== row.title) || (task && task.title !== row.title))) {
      fields.push({ field: "title", before: text?.summary ?? task!.title, after: row.title });
      if (text && task && task.title !== text.summary) board.push("title");
    }
    if (row.description !== undefined && ((text && text.description !== row.description) || (task && task.description !== boardDescription(task.description, text?.description ?? null, row.description)))) {
      fields.push({ field: "description", before: text?.description ?? task!.description, after: row.description });
      if (text && task && task.description !== "" && !(text.description !== "" && task.description.startsWith(text.description))) board.push("description");
    }
    if (row.criteria !== undefined && !same(row.criteria, task!.criteria)) fields.push({ field: "criteria", before: task!.criteria, after: row.criteria });
    if (row.labels !== undefined && !same([...row.labels].sort(), [...text!.labels].sort())) fields.push({ field: "labels", before: text!.labels, after: row.labels });
    if (row.priority !== undefined && row.priority !== text!.priority) fields.push({ field: "priority", before: text!.priority, after: row.priority });
    if (fields.length === 0) throw new Problem("it changes nothing");
    const describes = text !== null && fields.some((f) => f.field === "description");
    return {
      kind: "edit",
      on: ref,
      fields,
      loses: describes ? text.loses : [],
      media: describes ? text.media : 0,
      guard: { ...(task ? { seq: Number(task.seq) } : {}), ...(text ? { version: text.version } : {}) },
      ...(board.length > 0 ? { message: `the ticket on the board has a ${board.join(" and a ")} of its own, which this replaces too` } : {}),
    };
  }

  private async create(row: RowOf<"create">): Promise<Body<"create">> {
    const { ref, title, description, criteria, after } = row;
    const said = { kind: "create" as const, ref, title, description, criteria, after };
    const place = this.input.place?.jira;
    const from = this.origin?.about ?? null;
    if (!from && !place) {
      if (row.issueType !== undefined || row.labels !== undefined || row.priority !== undefined || row.fields !== undefined) throw new Problem("it goes on the board alone, which has no issue type, labels, priority or fields of Jira: name a Jira project, or leave them out");
      return { ...said, issue: null, linkTo: null };
    }
    const site = from?.site ?? this.on.jira.siteNamed(place!.site);
    const project = from ? projectOf(from.key) : place!.project;
    const of: PlaceOrigin | null = from && { key: from.key, type: from.type, level: from.level, parent: from.parent };
    const placed = placeNewIssue({ types: await this.typesOf(site, project), of, type: row.issueType, parent: place?.parent });
    if ("problem" in placed) throw new Problem(placed.problem);
    const { type, parent, linkTo } = placed;
    const issue = { site, project, type, parent, labels: row.labels ?? [], priority: row.priority ?? null, fields: row.fields ?? {} };
    await this.on.jira.canCreate(newIssueOf({ title, description, criteria }, issue));
    return { ...said, issue, linkTo };
  }

  private async comment(row: RowOf<"comment">): Promise<Body<"comment">> {
    const { ref } = await this.find(row.on);
    if (row.listNew && !this.input.rows.some((other) => other.kind === "create")) throw new Problem("the set makes no new ticket to list");
    return { kind: "comment", on: ref, body: row.body, listNew: row.listNew };
  }

  private async move(row: RowOf<"move">): Promise<Body<"move">> {
    const { ref } = await this.find(row.on, { live: true });
    const { issue } = ref;
    if (!issue) throw new Problem(`${nameOf(ref)} has no Jira issue to move`);
    if (issue.status?.toLowerCase() === row.to.toLowerCase()) throw new Problem(`${issue.key} is at ${issue.status} already`);
    const to = await this.on.jira.canMove(issue.site, issue.key, { to: row.to, ...(row.fields ? { fields: row.fields } : {}) });
    const from = this.origin?.about;
    const broken = from?.key === issue.key && from.site === issue.site && this.input.rows.some((other) => other.kind === "create");
    if (broken && isEpic(from) && to.category === "done") throw new Problem(`${issue.key} is an epic: it stays open while its new tickets are built`);
    return { kind: "move", on: ref, from: issue.status, to: to.name, fields: row.fields ?? {} };
  }

  private async archive(row: RowOf<"archive">): Promise<Body<"archive">> {
    const { ref, task } = await this.find(row.on);
    if (!task) throw new Problem(`${nameOf(ref)} is not on the board, so there is nothing to archive`);
    if (isTerminal(task.state)) throw new Problem(`${nameOf(ref)} is over already`);
    if (task.state === "in_session") throw new Problem(`a session holds ${nameOf(ref)}: it ends first`);
    return { kind: "archive", on: ref, reason: row.reason, guard: { column: ref.ticket!.column } };
  }

  private async gate(row: RowOf<"answer" | "send_back" | "approve_plan">): Promise<Body<"answer"> | Body<"send_back"> | Body<"approve_plan">> {
    const { ref, task } = await this.find(row.on);
    const name = nameOf(ref);
    if (!task) throw new Problem(`${name} is not on the board, so it has no gate`);
    const approvals = await this.on.pipeline.approvals(task.id);
    const open = approvals.find((a) => a.decision === null);
    if (row.kind === "answer") {
      const asked = questionsViewOf(approvals, null).filter((q) => q.open);
      if (open?.kind !== "awaiting_answers" || asked.length === 0) throw new Problem(`${name} asks nothing now`);
      const known = (wanted: string) => asked.find((q) => q.id === wanted || squash(q.text).toLowerCase() === squash(wanted).toLowerCase());
      const given = new Map<string, string>();
      for (const { question, answer } of row.answers) {
        const q = known(question);
        if (!q) throw new Problem(`${name} does not ask "${question}"`);
        given.set(q.text, answer);
      }
      const missing = asked.filter((q) => !given.has(q.text));
      if (missing.length > 0) throw new Problem(`no answer to ${missing.map((q) => `"${q.text}"`).join(", ")}`);
      return { kind: "answer", on: ref, answers: asked.map((q) => ({ question: q.text, answer: given.get(q.text)! })), guard: { gate: open.id } };
    }
    if (open?.kind !== "awaiting_approval") throw new Problem(`${name} waits for no approval now`);
    const guard = { gate: open.id };
    if (row.kind === "send_back") return { kind: "send_back", on: ref, note: row.note, guard };
    const { brief, risk, outcome } = open.requested as { brief?: unknown; risk?: { level?: unknown } | null; outcome?: unknown };
    if (outcome !== undefined) throw new Problem(`${name} waits on something other than a plan: decide it on its page`);
    return { kind: "approve_plan", on: ref, plan: { brief: typeof brief === "string" ? brief : "", steps: planStepsOf(open.requested).length, risk: typeof risk?.level === "string" ? risk.level : null }, guard };
  }

  private async handOff({ branch, note }: RowOf<"hand_off">): Promise<Body<"hand_off">> {
    const held = this.from.kind === "session" ? await heldBy(this.on.pipeline, this.from.id) : null;
    if (!held) throw new Problem("this session holds no ticket to hand over");
    await this.on.pipeline.requireCheckout(held.id).catch((error: unknown) => {
      throw error instanceof Refusal ? new Problem(error.message) : error;
    });
    const { ref, task } = await this.find({ ticket: held.id });
    const { title, description, criteria, session, seq } = task!;
    if (!session) throw new Problem("this session holds no ticket to hand over");
    return { kind: "hand_off", on: ref, title, description, criteria, changed: changedText(task!), branch: branch ?? null, note: note ?? null, guard: { seq: Number(seq), session: session.sessionId } };
  }

  private async pullOpen({ repo, branch, title, body, ...row }: RowOf<"pr_open">): Promise<Body<"pr_open">> {
    const { github } = this.on;
    // First: a repository with no account is refused in the machine's own words.
    const as = await this.writer(repo);
    const [main, head, open] = await Promise.all([github.defaultBranch(repo), github.branchHead(repo, branch), github.lookup(repo, branch)]);
    if (main === null) throw new Problem(`the default branch of ${repo} could not be read`);
    if (branch.toLowerCase() === main.toLowerCase()) throw new Problem(`${branch} is the default branch of ${repo}: work on a branch of its own`);
    if (head === null) throw new Problem(`${repo} has no branch ${branch} on GitHub: push it first`);
    if (open) throw new Problem(`${branch} has an open pull request already: ${repo}#${open.number}`);
    const base = row.base ?? main;
    if (base === branch) throw new Problem(`${branch} cannot be opened into itself`);
    if (base !== main && (await github.branchHead(repo, base)) === null) throw new Problem(`${repo} has no branch ${base} on GitHub to open it into`);
    return { kind: "pr_open", repo, branch, base, title, body, as };
  }

  private async pullComment({ pr, body }: RowOf<"pr_comment">): Promise<Body<"pr_comment">> {
    if (isShipCommand(body)) throw new Problem("a comment that is only /ship is the release approval: the user writes it on GitHub");
    const { as, ref } = await this.pull(pr);
    return { kind: "pr_comment", pr: ref, body, as };
  }

  private async pullReply({ pr, thread: id, body }: RowOf<"pr_reply">): Promise<Body<"pr_reply">> {
    const { as, ref, detail } = await this.pull(pr);
    const thread = detail.threads.find((t) => t.id === id);
    if (!thread) throw new Problem(`${pr.repo}#${pr.number} has no review thread ${id}: pr_read names them`);
    const last = thread.comments.at(-1);
    return { kind: "pr_reply", pr: ref, thread: { id, path: thread.path, line: thread.line, last: last ? { author: last.author, body: last.body } : null }, body, as };
  }

  private async pull({ repo, number }: { repo: string; number: number }) {
    const as = await this.writer(repo);
    const detail = await kept(this.pulls, `${repo}#${number}`, () => this.on.github.detail(repo, number));
    return { as, detail, ref: { repo, number, title: detail.facts.title, url: detail.facts.url } };
  }

  /** The account that writes on a repository. */
  private writer(repo: string): Promise<string> {
    return kept(this.writers, repo, async () => (await this.on.github.viewer(repo)).login);
  }

  /** The ticket or the issue that the new tickets come from. */
  private async originOf(target: ChangeTarget): Promise<Origin> {
    const found = await this.find(target, { live: true });
    const { issue } = found.ref;
    if (issue && this.input.place?.jira) throw new Problem(`the new tickets go where ${issue.key} is: leave the Jira project out`);
    return { found, about: issue ? await this.about(issue.key, issue.site) : null };
  }

  /** Where the new tickets go on the board: beside the one they come from, else in the project that is named. */
  private async home(): Promise<KeptChangeSet["home"]> {
    const named = this.input.place?.project ?? null;
    const project = named === null ? null : await this.on.projectOf(named);
    if (named !== null && !project) throw new Problem(`there is no project ${named}`);
    const task = this.origin?.found.task ?? null;
    if (!task) return { repo: project?.repo ?? null, repoPath: null, project: named, untrusted: false };
    return { repo: task.repo ?? null, repoPath: task.repoPath, project: named ?? (await this.on.pipeline.glance(task.id)).plan.projectId, untrusted: trustOf(task) === "untrusted" };
  }

  private async find(target: ChangeTarget, { live = false }: { live?: boolean } = {}): Promise<Found> {
    if (target.issue) {
      const about = await this.about(target.issue.key, target.issue.site);
      const task = await this.on.pipeline.findByJiraKey(about.key, about.site);
      const holds = task !== null && !isTerminal(task.state) && issueOf(task) !== null;
      return { task: holds ? task : null, ref: { ticket: holds ? await this.ticket(task) : null, issue: shown(about) } };
    }
    const task = await this.task(target.ticket!);
    const link = issueOf(task);
    const ticket = await this.ticket(task);
    if (!link) return { task, ref: { ticket, issue: null } };
    const site = siteOfLink(link) ?? undefined;
    if (live) return { task, ref: { ticket, issue: shown(await this.about(link.key, site)) } };
    return { task, ref: { ticket, issue: { site: site ?? this.on.jira.siteNamed(), key: link.key, url: link.url, title: task.title, status: link.status ?? null } } };
  }

  private task(id: string): Promise<TaskRow> {
    return kept(this.tasks, id, () => this.on.pipeline.get(id));
  }

  private about(key: string, site: string | undefined): Promise<JiraIssueAbout> {
    const on = this.on.jira.siteNamed(site);
    return kept(this.issues, `${on}/${key}`, () => this.on.jira.about(key, on));
  }

  private typesOf(site: string, project: string): Promise<readonly PlaceType[]> {
    return kept(this.types, `${site}/${project}`, () => this.on.jira.issueTypes(site, project));
  }

  private async ticket(task: TaskRow): Promise<NonNullable<ChangeRef["ticket"]>> {
    const label = await kept(this.labels, task.id, async () => {
      const prefix = (await this.on.pipeline.glance(task.id)).refs.projectRef?.prefix;
      return prefix && task.number ? `${prefix}-${task.number}` : task.title;
    });
    return { id: task.id, label, title: task.title, column: columnOf(task.state, task.resumeTo, task.session) };
  }
}

/** The issue that is a ticket's own. The parts of a split share their parent's: what one part says of itself is not to be written there. */
export const issueOf = (task: TaskRow) => (cardOf(task).splitFrom ? null : jiraOf(task));

/** What Jira is asked for a new ticket. */
export function newIssueOf(ticket: { title: string; description: string; criteria: string[] }, issue: NonNullable<Extract<KeptRow, { kind: "create" }>["issue"]>) {
  const { site, project, type, parent, labels, priority, fields } = issue;
  return {
    site,
    project,
    issueType: type,
    summary: ticket.title,
    description: issueDescription(ticket),
    ...(parent ? { parent } : {}),
    ...(labels.length > 0 ? { labels } : {}),
    ...(priority ? { priority } : {}),
    ...(Object.keys(fields).length > 0 ? { fields } : {}),
  };
}

const shown = ({ site, key, url, title, status }: JiraIssueAbout): NonNullable<ChangeRef["issue"]> => ({ site, key, url, title, status });

function kept<T>(map: Map<string, Promise<T>>, key: string, read: () => Promise<T>): Promise<T> {
  const have = map.get(key);
  if (have) return have;
  const asked = read();
  map.set(key, asked);
  return asked;
}
