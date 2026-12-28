// Jira follows the board. On each pipeline event, for a task linked to an issue whose repo's
// luna.yaml declares what that task state means in Jira, the machine moves the issue: it reads
// the transitions available now, performs the one whose target status matches the declared
// name (case does not matter), with the declared fields filled in and held to the screen the
// transition opens. Every read and write goes to the site of the ticket's link; a link whose site
// has no credential is left alone, never sent to another. Already there: nothing. No
// way there from where the issue is: a `jira.blocked` event and a mark on the link, never a
// retry loop and never a fake status. Comments go out at the moments ThreadReplies already
// writes about (`milestones`), at every gate too (`gates`), or never (`none`). Reactions for
// one task run one after another, in the order the events came: two quick transitions read
// Jira in turn, so the later one lands last. A stepping stone the task has already left is
// skipped when the newer status is reachable directly. A reaction ends when the tickets area goes
// off, the loop is stopped or its site's credential changes: it sends nothing more, and marks
// nothing. What it has sent by then is recorded, so nothing sends it twice. Nothing here ever throws into the
// pipeline; a failure is a warning and, where it fits, a blocked mark.
import { type JiraLink, type TaskState, isTerminal } from "@hardness/contracts";

import { safe } from "@hardness/domain/shared";
import { type ScreenFields, screenFields } from "@hardness/domain/jira";
import { evidenceWords, gateAsk, jiraOf, jiraWords } from "@hardness/domain/jira";
import { siteOfLink } from "@hardness/domain/shared";
import { type UmbrellaPart, type UmbrellaState, archivedNotice, umbrellaState } from "@hardness/domain/pipeline";
import { cardOf } from "@hardness/domain/shared";
import { carriesSecret, isMachineNotice, postable } from "@hardness/domain/shared";
import type { JiraPolicy, Policy } from "@hardness/domain/projects";
import type { EventRow, StageRunRow, TaskRow } from "@hardness/domain/tasks";
import { Fence, type Pass, isFenced } from "@application/ops/fence.ts";
import { type Jira, type JiraTransition, jiraWhy, messageOf } from "./jira.ts";
import type { JiraSites } from "./jira-sites.ts";
import { joinedPass } from "./joined-pass.ts";
import type { EvidenceFile } from "@application/evidence/evidence-files.ts";
import { ShippedEvent, isShippedKind } from "@application/ship/ship-loop.ts";
import { needsYou } from "@application/github/thread-replies.ts";

export interface JiraSyncOptions {
  pipeline: {
    get(id: string): Promise<TaskRow>;
    events(id: string): Promise<EventRow[]>;
    stageRuns(id: string): Promise<StageRunRow[]>;
    record(id: string, kind: string, payload: Record<string, unknown>): Promise<void>;
    setJira(id: string, link: JiraLink | null): Promise<TaskRow>;
    policyFor(repoPath: string | null): Promise<Policy>;
  };
  sites: JiraSites;
  /** Whether automatic writes about tickets are on (`settings/tickets.enabled`), read at each event: false, it is ignored. */
  enabled: () => boolean;
  /** Told about a task whose link was written, so whose `seq` moved. */
  publish?: (task: TaskRow) => void;
  /** The files of a task's published evidence, for the ticket; absent, a comment has none. */
  evidenceOf?: (task: TaskRow) => Promise<EvidenceFile[]>;
  /** Where the board is reached, for `{board_url}` in declared fields; null leaves it empty. */
  boardUrl?: string | null;
  now?: () => Date;
}

/** At most this many files of evidence on one comment. */
const EVIDENCE_MAX = 20;

/** The task state whose declared Jira status stands for where a split ticket is, as a whole. */
const UMBRELLA_STATE: Record<UmbrellaState, TaskState> = { in_progress: "implementing", in_review: "awaiting_ship", done: "closed", blocked: "escalated" };

const same = (a: string | null | undefined, b: string) => (a ?? "").trim().toLowerCase() === b.trim().toLowerCase();

export class JiraSync {
  private readonly pending = new Set<Promise<void>>();
  /** The tail of each task's chain of reactions; the next one waits for it. */
  private readonly chains = new Map<string, Promise<void>>();
  private readonly now: () => Date;
  readonly fence = new Fence();

  constructor(private readonly options: JiraSyncOptions) {
    this.now = options.now ?? (() => new Date());
  }

  /** Reacts to one pipeline event. Never throws; failures are logged. Resolves once done. */
  handle(event: EventRow): Promise<void> {
    // A person's tap does not ask for the area's switch, and its stop does not end it: it ends with its site's credential alone.
    const tapped = (event.kind === "task.reply" || event.kind === "task.questions") && event.payload.by === "person";
    if (!tapped && !this.options.enabled()) return Promise.resolve();
    const pass = tapped ? joinedPass([]) : this.pass();
    return this.enqueue(event.taskId, () => this.react(event, pass));
  }

  /** Reacts again from the next event on; a reaction from before does not go on. */
  start(): void {
    this.fence.renew();
  }

  /** Ends every reaction under way and in line. The area's switch says whether there are more. */
  stop(): void {
    this.fence.renew();
  }

  /** Resolves once no reaction is under way. */
  settled(): Promise<void> {
    return this.idle();
  }

  private pass(): Pass {
    return joinedPass([this.fence.pass()], () => this.options.enabled());
  }

  /** Tries again the declared transition a task's link is marked blocked on (JiraWatch calls this
   *  while the issue answers): the issue may have been moved by hand to where a route exists, or
   *  be there already. Still no way there: the mark stays as it is, with no new event. A mark
   *  for a state the task has left is cleared. Never throws. */
  retry(task: TaskRow): Promise<void> {
    if (!this.options.enabled()) return Promise.resolve();
    const loop = this.pass();
    return this.enqueue(task.id, async () => {
      loop.check();
      const fresh = await this.options.pipeline.get(task.id);
      const link = jiraOf(fresh);
      if (!link?.blocked) return;
      const umbrella = await this.umbrellaOf(fresh);
      if (umbrella) return this.enqueue(umbrella.origin.id, () => this.reactAsPart(null, fresh, umbrella, loop));
      const site = this.options.sites.forLink(link);
      const policy = (await this.options.pipeline.policyFor(fresh.repoPath)).jira;
      if (!policy || !site) return;
      const pass = site.pass([loop]);
      const jira = pass.guard(site.jira);
      const wanted = policy.on[fresh.state];
      if (!wanted) return this.setLink(fresh, { ...link, blocked: null }, pass);
      const issue = await jira.issue(link.key);
      if (!same(issue.status, wanted)) {
        const match = (await jira.transitions(link.key, { fields: true })).find((t) => same(t.to.name, wanted));
        // Still no way there, or still a field nobody declared: the mark stays as it is.
        if (!match || Object.keys((await this.fields(fresh, policy.fields[fresh.state], match)).problems).length > 0) return;
      }
      await this.move(fresh, link, jira, policy, fresh.state, wanted, pass);
    });
  }

  /** Runs `fn` after everything already queued for the task, so reactions never interleave. */
  private enqueue(taskId: string, fn: () => Promise<void>): Promise<void> {
    const previous = this.chains.get(taskId) ?? Promise.resolve();
    const run = previous.then(fn).catch((error: unknown) => {
      if (!isFenced(error)) console.warn(`jira sync for task ${taskId} failed: ${jiraWhy(error)}`);
    });
    this.chains.set(taskId, run);
    this.pending.add(run);
    void run.finally(() => {
      this.pending.delete(run);
      if (this.chains.get(taskId) === run) this.chains.delete(taskId);
    });
    return run;
  }

  /** Resolves once every reaction in flight has finished (tests). */
  async idle(): Promise<void> {
    while (this.pending.size > 0) await Promise.all([...this.pending]);
  }

  private async react(event: EventRow, loop: Pass): Promise<void> {
    if (event.kind !== "transition" && event.kind !== "stage.finished" && event.kind !== "sla.reminder" && event.kind !== "task.reply" && event.kind !== "task.questions" && event.kind !== "card.rerouted" && !isShippedKind(event.kind)) return;
    loop.check();
    const task = await this.options.pipeline.get(event.taskId);
    // A part of a split ticket shares its origin's issue: it speaks on it in the origin's chain, so two parts never race on one issue.
    const umbrella = await this.umbrellaOf(task);
    if (umbrella) return this.enqueue(umbrella.origin.id, () => this.reactAsPart(event, task, umbrella, loop));
    const link = jiraOf(task);
    if (!link) return;
    const site = this.options.sites.forLink(link);
    const policy = (await this.options.pipeline.policyFor(task.repoPath)).jira;
    if (!policy || !site) return;
    const pass = site.pass([loop]);
    const jira = pass.guard(site.jira);

    if (isShippedKind(event.kind)) {
      // Once per task: the record, not memory, says whether the summary was posted.
      const parsed = ShippedEvent.safeParse(event.payload);
      if (!parsed.success || policy.comments === "none") return;
      const events = await this.options.pipeline.events(task.id);
      if (events.some((e) => e.kind === "jira.commented" && e.payload.kind === "shipped")) return;
      if (await this.comment(jira, link, [jiraWords.merged(parsed.data), ...(await this.evidence(jira, link, task))].join("\n"))) await this.options.pipeline.record(task.id, "jira.commented", { kind: "shipped", number: parsed.data.number });
      return;
    }

    if (event.kind === "task.reply" || event.kind === "task.questions") {
      // Flattened like every outward text, and only onto the ticket the card came from (`jiraOf(task)` is its own link).
      const raw = typeof event.payload.body === "string" ? event.payload.body : "";
      const body = isMachineNotice(event.payload) ? raw.trim() : postable(raw);
      const refused = event.payload.secret === true || carriesSecret(raw);
      // Onto the issue the card came from: its source's key, never a manual link that names another one.
      const from = task.source?.kind === "jira" ? this.options.sites.forSource(task.source) : null;
      if (policy.comments !== "none" && task.source?.kind === "jira" && from && body && !refused && (await this.comment(from.pass([loop]).guard(from.jira), { key: task.source.key }, body))) {
        await this.options.pipeline.record(task.id, "jira.commented", { kind: "reply" });
      }
      return;
    }

    if (event.kind === "card.rerouted") {
      // Once per move: the record, not memory, says whether it was said, so a restart does not repeat it.
      const slug = typeof event.payload.slug === "string" ? event.payload.slug : null;
      if (!slug || policy.comments === "none") return;
      const events = await this.options.pipeline.events(task.id);
      if (events.some((e) => e.kind === "jira.commented" && e.payload.kind === "rerouted" && e.payload.to === slug)) return;
      if (await this.comment(jira, link, `Moved to ${slug}: out of scope for its first repository.`)) await this.options.pipeline.record(task.id, "jira.commented", { kind: "rerouted", to: slug });
      return;
    }

    if (event.kind === "sla.reminder") {
      // One line per gate entry (the tick records one); only for a repo that asked for gate comments.
      if (policy.comments === "gates" && (await this.comment(jira, link, jiraWords.reminder(String(event.payload.gate), task.stateSince ?? task.createdAt)))) {
        await this.options.pipeline.record(task.id, "jira.commented", { kind: "reminder", gate: event.payload.gate });
      }
      return;
    }

    if (event.kind === "stage.finished") {
      const detail = event.payload.detail as { prUrl?: unknown } | undefined;
      const url = typeof detail?.prUrl === "string" ? detail.prUrl : null;
      if (!url || policy.comments === "none") return;
      // The record, not memory, says whether this url was announced: a restart does not repeat it.
      const events = await this.options.pipeline.events(task.id);
      if (events.some((e) => e.kind === "jira.commented" && e.payload.url === url)) return;
      if (await this.comment(jira, link, jiraWords.prOpened(url))) await this.options.pipeline.record(task.id, "jira.commented", { url });
      return;
    }

    // A change set (RFC 0018) wrote to the issue what a person agreed on: its own comment and its own move.
    if (event.payload.quiet === true) return;
    const to = event.payload.to as TaskState;
    const from = event.payload.from as TaskState;
    if (policy.comments !== "none") {
      // An intake import was already told "Picked up" by JiraIntake when the ticket was made.
      // The record says what was sent, so the feed can word it: only an answered comment is recorded.
      const said = async (text: string, payload: Record<string, unknown>) => {
        if (await this.comment(jira, link, text)) await this.options.pipeline.record(task.id, "jira.commented", payload);
      };
      if (from === "draft" && event.payload.event === "start" && task.source?.kind !== "jira") await said(jiraWords.pickedUp, { kind: "picked_up" });
      else if (to === "closed") await said(await this.closing(task, jira, link), { kind: "closed" });
      else if (to === "archived") await said(archivedNotice(event.payload.archiveReason), { kind: "archived", reason: event.payload.archiveReason ?? null });
      else if (policy.comments === "gates" && needsYou(to, from, event.payload.gate === true)) {
        if (to === "escalated") {
          const reason = event.payload.reason ? safe(String(event.payload.reason)) : null;
          await said(jiraWords.escalated(reason), { kind: "escalated", ...(reason ? { reason } : {}) });
        } else {
          await said(jiraWords.needsYou(to), { kind: "needs_you", ask: gateAsk(to) });
        }
      }
    }
    const wanted = policy.on[to];
    // The issue of a split ticket follows its parts (reactAsPart): the origin's own end as `split` moves nothing.
    if (to === "archived" && event.payload.archiveReason === "split" && (cardOf(task).splitInto ?? []).length > 0) return;
    if (wanted) await this.move(task, link, jira, policy, to, wanted, pass);
  }

  /** The card with a Jira link that a part was split from, the first of them when a part was split again, and all the parts that carry its
   *  work now; null for any other card. */
  private async umbrellaOf(task: TaskRow): Promise<{ origin: TaskRow; parts: TaskRow[] } | null> {
    const get = (id: string) => this.options.pipeline.get(id).catch(() => null);
    let origin: TaskRow | null = null;
    // Bounded: a chain of splits is as deep as `size.depth`, and a loop in it must not hang the sync.
    for (let from = cardOf(task).splitFrom, hops = 0; from && hops < 10; from = cardOf(origin).splitFrom, hops++) {
      const above = await get(from);
      if (!above) break;
      origin = above;
    }
    if (!origin || !jiraOf(origin)) return null;
    const partsOf = async (card: TaskRow, depth: number): Promise<TaskRow[]> => {
      const rows = (await Promise.all((cardOf(card).splitInto ?? []).map(get))).filter((p): p is TaskRow => p !== null);
      return (await Promise.all(rows.map((p) => (depth < 10 && (cardOf(p).splitInto ?? []).length > 0 ? partsOf(p, depth + 1) : [p])))).flat();
    };
    return { origin, parts: await partsOf(origin, 0) };
  }

  /** A part's event, on its origin's issue: its PR and its merge as comments naming its repository (its number, in a split inside one), and the issue moved by where all the parts are.
   *  With no event, the move alone is tried again. */
  private async reactAsPart(event: EventRow | null, part: TaskRow, umbrella: { origin: TaskRow; parts: TaskRow[] }, loop: Pass): Promise<void> {
    const { pipeline } = this.options;
    const origin = await pipeline.get(umbrella.origin.id);
    const link = jiraOf(origin);
    if (!link) return;
    const site = this.options.sites.forLink(link);
    const policy = (await pipeline.policyFor(origin.repoPath)).jira;
    if (!policy || !site) return;
    const pass = site.pass([loop]);
    const jira = pass.guard(site.jira);
    const n = cardOf(part).splitPart;
    const across = new Set(umbrella.parts.map((p) => p.repoPath)).size > 1;
    const where = across || !n ? `in ${part.repo ?? part.repoPath ?? "another repository"}` : `for part ${n.n} of ${n.of}`;

    if (event?.kind === "stage.finished") {
      const detail = event.payload.detail as { prUrl?: unknown } | undefined;
      const url = typeof detail?.prUrl === "string" ? detail.prUrl : null;
      if (!url || policy.comments === "none") return;
      if ((await pipeline.events(origin.id)).some((e) => e.kind === "jira.commented" && e.payload.url === url)) return;
      if (await this.comment(jira, link, jiraWords.prOpened(url, where))) await pipeline.record(origin.id, "jira.commented", { url, part: part.id });
      return;
    }
    if (event && isShippedKind(event.kind)) {
      const parsed = ShippedEvent.safeParse(event.payload);
      if (!parsed.success || policy.comments === "none") return;
      if ((await pipeline.events(origin.id)).some((e) => e.kind === "jira.commented" && e.payload.kind === "shipped" && e.payload.part === part.id)) return;
      if (await this.comment(jira, link, [jiraWords.merged(parsed.data, where), ...(await this.evidence(jira, link, part))].join("\n"))) await pipeline.record(origin.id, "jira.commented", { kind: "shipped", part: part.id, number: parsed.data.number });
      return;
    }
    if (event && event.kind !== "transition") return;
    const facts: UmbrellaPart[] = await Promise.all(
      umbrella.parts.map(async (p) => {
        const fresh = await pipeline.get(p.id);
        const merged = fresh.state === "closed" || fresh.state === "reviewing_memory";
        const opened = (await pipeline.events(p.id)).some((e) => e.kind === "stage.pr.opened");
        return { state: fresh.state, pr: merged ? "merged" : opened ? "open" : "none", waiting: fresh.state === "escalated" || (fresh.state.startsWith("awaiting_") && fresh.state !== "awaiting_ship") };
      }),
    );
    const whole = umbrellaState(facts);
    if (!whole) return;
    const state = UMBRELLA_STATE[whole];
    const wanted = policy.on[state];
    if (wanted) await this.move(origin, link, jira, policy, state, wanted, pass, false);
    else if (link.blocked) await this.setLink(origin, { ...link, blocked: null }, pass);
    await this.tellParts(origin.id, umbrella.parts);
  }

  /** The origin's link, on its parts' own. The status, so the watch does not read the machine's move as a person's; and a refused move on the first
   *  part still open, because the origin has ended: the inbox shows no ended ticket and the watch reads none. */
  private async tellParts(originId: string, parts: TaskRow[]): Promise<void> {
    const { pipeline } = this.options;
    const link = jiraOf(await pipeline.get(originId));
    if (!link) return;
    const rows = await Promise.all(parts.map((p) => pipeline.get(p.id)));
    const open = rows.find((p) => !isTerminal(p.state));
    for (const row of rows) await this.setLink(row, { ...link, blocked: row === open ? link.blocked : null });
  }

  /** Moves the issue to `wanted`, or marks the link blocked saying why. */
  /** `followLatest` false: the move stands for the parts of a split, not for the task's own state, so a newer state of the task does not skip it. */
  private async move(task: TaskRow, link: JiraLink, jira: Jira, policy: JiraPolicy, state: TaskState, wanted: string, pass: Pass, followLatest = true): Promise<void> {
    const { pipeline } = this.options;
    let current: string | null = link.status;
    try {
      current = (await jira.issue(link.key)).status;
      if (same(current, wanted)) {
        if (link.blocked || !same(link.status, wanted)) await this.setLink(task, { ...link, status: current, syncedAt: this.now().toISOString(), blocked: null }, pass);
        return;
      }
      const transitions = await jira.transitions(link.key, { fields: true });
      const match = transitions.find((t) => same(t.to.name, wanted));
      if (!match) return this.blocked(task, link, wanted, current, pass, `no transition to "${wanted}" from "${current ?? "unknown"}"`);
      // The task may have moved on while this reaction waited its turn: when its state now wants
      // another status that the issue can reach directly, this one is a stepping stone nobody needs.
      const latest = await pipeline.get(task.id);
      const newer = policy.on[latest.state];
      if (followLatest && latest.state !== state && newer && !same(newer, wanted) && transitions.some((t) => same(t.to.name, newer))) return;
      const { values, problems } = await this.fields(task, policy.fields[state], match);
      const asked = Object.values(problems);
      if (asked.length > 0) return this.blocked(task, link, wanted, current, pass, asked.join("; "));
      const names = Object.keys(values);
      await jira.transition(link.key, match.id, names.length > 0 ? values : undefined);
      // The move is made: it is kept even when the pass has ended since. The link is stored before the event is recorded, so whoever reacts to the event reads what it says.
      await this.setLink(task, { ...link, status: match.to.name, syncedAt: this.now().toISOString(), blocked: null });
      await pipeline.record(task.id, "jira.transitioned", { from: current, to: match.to.name, by: "machine", ...(names.length > 0 ? { fields: names } : {}) });
    } catch (error) {
      // Stopped, not refused: the link is not marked blocked for it.
      if (isFenced(error)) throw error;
      await this.blocked(task, link, wanted, current, pass, messageOf(error));
    }
  }

  private async blocked(task: TaskRow, link: JiraLink, wanted: string, current: string | null, pass: Pass, why: string): Promise<void> {
    const at = this.now().toISOString();
    // The same refusal again is no news: the mark and its time stay, and no event says it twice.
    const held = jiraOf(await pass.guard(this.options.pipeline).get(task.id))?.blocked;
    if (held && held.wanted === wanted && held.current === current && held.why === why) return;
    await this.setLink(task, { ...link, status: current ?? link.status, blocked: { wanted, current, why, at } }, pass);
    await this.options.pipeline.record(task.id, "jira.blocked", { wanted, current, why });
  }

  /** Writes the link over the task's own, unless it was changed to another issue meanwhile, and publishes the task when that moved its `seq`. With no
   *  pass it is of something that was sent already, and is kept whatever ended since. */
  private async setLink(task: TaskRow, link: JiraLink, pass?: Pass): Promise<void> {
    const pipeline = pass ? pass.guard(this.options.pipeline) : this.options.pipeline;
    const before = await pipeline.get(task.id);
    const now = jiraOf(before);
    if (!now || now.key !== link.key || siteOfLink(now) !== siteOfLink(link)) return;
    const after = await pipeline.setJira(task.id, { ...link, linkedAt: now.linkedAt, timeZone: now.timeZone });
    if (Number(after.seq) !== Number(before.seq)) this.options.publish?.(after);
  }

  /** The declared fields for a state with their placeholders filled, held to the transition's screen: what to send, and what stands in the way. */
  private async fields(task: TaskRow, declared: Record<string, string> | undefined, transition: JiraTransition): Promise<ScreenFields> {
    const screen = transition.fields ?? [];
    if (!declared || Object.keys(declared).length === 0) return screenFields(screen, {}, { offScreen: "pass" });
    const values: Record<string, string> = {
      "{pr_url}": (await this.prUrl(task.id)) ?? "",
      "{task_id}": task.id,
      "{branch}": task.branch ?? "",
      "{board_url}": this.options.boardUrl ?? "",
    };
    const filled = Object.fromEntries(Object.entries(declared).map(([field, template]) => [field, Object.entries(values).reduce((text, [key, value]) => text.split(key).join(value), template)]));
    return screenFields(screen, filled, { offScreen: "pass" });
  }

  /** The PR the task opened, from the latest stage that reported one. */
  private async prUrl(taskId: string): Promise<string | null> {
    const events = await this.options.pipeline.events(taskId);
    const finished = events.findLast((e) => e.kind === "stage.finished" && typeof (e.payload.detail as { prUrl?: unknown } | undefined)?.prUrl === "string");
    return finished ? ((finished.payload.detail as { prUrl: string }).prUrl ?? null) : null;
  }

  /** The closing comment: the PR, the criteria with verifying's verdicts, and the evidence when no merge comment had it. */
  private async closing(task: TaskRow, jira: Jira, link: JiraLink): Promise<string> {
    const lines: string[] = [jiraWords.done];
    const prUrl = await this.prUrl(task.id);
    if (prUrl) lines.push("", `PR: ${prUrl}`);
    if (task.criteria.length > 0) lines.push("", "Acceptance criteria:", ...task.criteria.map((c) => `- ${c}`));
    const runs = await this.options.pipeline.stageRuns(task.id);
    const verifying = runs.findLast((r) => r.stage === "verifying" && r.cases && r.cases.length > 0);
    if (verifying?.cases) {
      const passed = verifying.cases.filter((c) => c.ok).length;
      lines.push("", `Tests: ${passed} of ${verifying.cases.length} scenarios passed`, ...verifying.cases.map((c) => `- ${c.ok ? "pass" : "fail"}: ${c.title}`));
    }
    const told = (await this.options.pipeline.events(task.id)).some((e) => e.kind === "jira.commented" && e.payload.kind === "shipped");
    if (!told) lines.push(...(await this.evidence(jira, link, task)));
    return lines.join("\n");
  }

  /** The task's evidence as lines of a comment: each file is attached to the ticket; one that Jira did not take, or that the machine has no copy of, is a
   *  link to GitHub. A comment never waits on it: what cannot be read is left out. */
  private async evidence(jira: Jira, link: { key: string }, task: TaskRow): Promise<string[]> {
    const files = (await this.options.evidenceOf?.(task).catch((error: unknown) => void console.warn(`jira: the evidence of task ${task.id} could not be read: ${messageOf(error)}`))) ?? [];
    const shown: Parameters<typeof evidenceWords>[0][number][] = [];
    for (const { label, url, file } of files.slice(0, EVIDENCE_MAX)) {
      try {
        if (!file) throw new Error("no copy of it to send");
        const at = await jira.attach(link.key, { name: file.name, contentType: file.contentType, data: await file.read() });
        shown.push({ label, url: at.url, attached: true });
      } catch (error) {
        if (isFenced(error)) throw error;
        console.warn(`jira: evidence for ${link.key} stays a link to GitHub: ${jiraWhy(error)}`);
        shown.push({ label, url, attached: false });
      }
    }
    return evidenceWords(shown, files.length - shown.length);
  }

  /** Posts a comment; false (and a warning) when Jira refused. */
  private async comment(jira: Jira, link: { key: string }, text: string): Promise<boolean> {
    try {
      await jira.comment(link.key, text);
      return true;
    } catch (error) {
      if (isFenced(error)) throw error;
      console.warn(`jira comment on ${link.key} failed: ${jiraWhy(error)}`);
      return false;
    }
  }
}
