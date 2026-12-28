import Foundation
import LunaMachine

// MARK: - InboxStory
// What a row and the decision box say, pure: the item and the facts beside it go in,
// the line, the timer, the button's style, the box, the tabs and the band's line come out.

/// Who asks, as a row and the panel draw it.
enum InboxWho: Equatable, Sendable { case agent(AgentKind), person(String), luna }

/// What the board holds of a ticket, as the row's words need it.
struct InboxTicketFacts: Equatable, Sendable {
    /// "LUNA-41"; the title in quotes for a ticket with no number.
    var label: String
    var title: String
    var steps: Int? = nil
    /// "M".
    var size: String? = nil
    var estimateMinutes: Int? = nil
    var criteriaDone: Int? = nil
    var criteriaTotal: Int? = nil
    /// Questions its agent asked in this stage.
    var questions = 0
    /// "Build".
    var stage: String? = nil
    var branch: String? = nil
    var pr: BoardPullRequest? = nil
}

struct InboxStoryFacts {
    var now: Date
    /// By the ticket's id.
    var tickets: [UUID: InboxTicketFacts] = [:]
    /// Git's pull requests by `GitPull.id` ("owner/name#7"), and Git's facts for their line.
    var pulls: [String: GitPull] = [:]
    var git: GitStoryFacts? = nil
}

struct InboxLine: Equatable, Sendable {
    enum Tone: Sendable { case plain, warn, bad, good }
    var text: String
    /// A part of `text` in bold.
    var strong: String? = nil
    var tone: Tone = .plain
}

struct InboxTimer: Equatable, Sendable {
    enum Glyph: Sendable { case clock, moon, check }
    let glyph: Glyph
    /// "auto-approves in 12 m", "retries in 12 m · try 2 of 3", "wakes Monday 09:00", "done 40 m ago".
    let text: String
}

enum InboxButtonStyle: Sendable { case primary, tinted, hover }

struct InboxRowStory: Equatable, Sendable {
    /// "LUNA-41", "pandacode #212", "feat/warm-mcp", "Proposal".
    var label: String
    var title: String
    var line: InboxLine
    var timer: InboxTimer?
    /// Git's tag of the Harness's task on a pull request: "Fixing CI".
    var tag: String?
    /// The item's first verb (`InboxVerbs.first`); slice 15 sets it.
    var button: InboxVerb?
    var style: InboxButtonStyle
    var who: InboxWho?
    /// "40 m", "1 d".
    var age: String
    var late: Bool
}

/// The side panel's decision box: its head and its sentence.
struct InboxBox: Equatable, Sendable {
    enum Tone: Sendable { case accent, question, warn, bad, idle }
    let tone: Tone
    let symbol: String
    /// "The plan is ready", "Claude Code asks", "Tests failed 3 times".
    let title: String
    /// "waiting 40 m", "4 m ago", "2 h · late".
    let right: String
    /// "Approve it, and the Harness builds it on feat/draft-per-session."
    var sentence: String? = nil
    /// A command ("$ pnpm install --frozen-lockfile"), or what a run said, in mono.
    var mono: String? = nil
    /// "Bash · in luna-notch".
    var monoNote: String? = nil
    /// "Approves itself at 10:52, in 12 m".
    var auto: String? = nil
}

/// The side panel's tabs.
enum InboxTab: String, CaseIterable, Sendable {
    case context, session, plan, said, details, activity, threads, change

    var label: String {
        switch self {
        case .context: "Context"
        case .session: "Session"
        case .plan: "Plan"
        case .said: "What it said"
        case .details: "Details"
        case .activity: "Activity"
        case .threads: "Threads"
        case .change: "The change"
        }
    }
}

/// Where the Harness stands, as the list says it. (Declared here; the store works it out.)
enum InboxHarness: Equatable, Sendable { case notSetUp, reading, offline(String), live }

enum InboxStory {
    // MARK: - Row

    /// `button` is nil here; the store sets it from `InboxVerbs.first`.
    nonisolated static func story(_ item: InboxItem, _ facts: InboxStoryFacts, calendar: Calendar = .current) -> InboxRowStory {
        let pull = pull(item, facts)
        return InboxRowStory(label: label(item, facts), title: title(item, facts), line: line(item, facts),
                             timer: timer(item, now: facts.now, calendar: calendar), tag: pull.flatMap(tag), button: nil,
                             style: style(item), who: who(item), age: age(item, facts.now), late: item.overdue)
    }

    nonisolated static func style(_ item: InboxItem) -> InboxButtonStyle {
        if item.snoozedUntil != nil || item.doneAt != nil { return .hover }
        switch item.kind {
        case .question, .approval: return .primary
        case .quiet, .paused, .session, .mcp, .budget, .jira: return .hover
        default: return .tinted
        }
    }

    nonisolated static func who(_ item: InboxItem) -> InboxWho? {
        let e = item.entry
        switch item.kind {
        case .question, .approval: return .agent(e?.asker?.agent ?? .claudeCode)
        case .pr:
            guard let author = e?.pr?.author ?? item.machine?.who?.login else { return nil }
            return .person(author)
        case .proposal:
            guard let who = e?.proposal?.who else { return nil }
            return AgentKind.allCases.first { who.hasPrefix($0.displayName) }.map(InboxWho.agent)
        default: return nil
        }
    }

    private nonisolated static func tag(_ pull: GitPull) -> String? {
        if case .harness(let words, _) = GitStory.tag(pull) { return words }
        return nil
    }

    private nonisolated static func pull(_ item: InboxItem, _ facts: InboxStoryFacts) -> GitPull? {
        guard item.kind == .pr else { return nil }
        let id = item.entry?.pr?.id ?? item.machine?.pr.map { "\($0.repo)#\($0.number)" }
        return id.flatMap { facts.pulls[$0] }
    }

    private nonisolated static func ticket(_ item: InboxItem, _ facts: InboxStoryFacts) -> InboxTicketFacts? {
        item.taskId.flatMap { facts.tickets[$0] }
    }

    private nonisolated static func age(_ item: InboxItem, _ now: Date) -> String {
        item.since == .distantPast ? "" : InboxQueue.age(item.since, now: now)
    }

    private nonisolated static func label(_ item: InboxItem, _ facts: InboxStoryFacts) -> String {
        let e = item.entry, m = item.machine
        switch item.kind {
        case .proposal, .draft: return "Proposal"
        case .pr:
            if let pr = e?.pr { return "\(GitInbox.shortName(pr.repository)) #\(pr.number)" }
            if let p = m?.pr { return "\(GitInbox.shortName(p.repo)) #\(p.number)" }
        case .base:
            if let repo = m?.ref?.repo { return GitInbox.shortName(repo) }
        default: break
        }
        if let t = ticket(item, facts) { return t.label }
        if let d = e?.ticket?.display, !d.isEmpty { return d }
        if let l = m?.ref?.label, !l.isEmpty { return l }
        if let e { return InboxQueue.who(e) }
        return m?.title ?? ""
    }

    private nonisolated static func title(_ item: InboxItem, _ facts: InboxStoryFacts) -> String {
        if let t = ticket(item, facts) { return t.title }
        if let e = item.entry { return InboxQueue.title(e) }
        return item.machine?.title ?? ""
    }

    // MARK: - Line

    private nonisolated static func sentence(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), let first = s.first else { return nil }
        return first.uppercased() + s.dropFirst()
    }

    private nonisolated static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    private nonisolated static func join(_ strong: String, _ rest: [String?]) -> String {
        ([strong] + rest.compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
    }

    private nonisolated static func agentName(_ item: InboxItem) -> String {
        (item.entry?.asker?.agent ?? .claudeCode).displayName
    }

    /// The Harness's word for a stage: Verify runs the tests.
    private nonisolated static func stageWord(_ stage: String?) -> String? {
        guard let stage, !stage.isEmpty else { return nil }
        return stage.lowercased() == "verify" ? "Tests" : sentence(stage)
    }

    /// The first failing check of the ticket's pull request.
    private nonisolated static func failedCheck(_ m: MachineInbox.Item?) -> String? {
        m?.pr?.checks?.failed.first
    }

    private nonisolated static func firstLines(_ summary: String?, _ n: Int) -> [String] {
        let lines = (summary ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Array(lines.prefix(n))
    }

    nonisolated static func line(_ item: InboxItem, _ facts: InboxStoryFacts) -> InboxLine {
        if item.doneAt != nil { return InboxLine(text: "Marked done · nothing was sent") }
        let e = item.entry, m = item.machine, t = ticket(item, facts)
        let why = m?.why.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        func bold(_ strong: String, _ rest: [String?] = [], tone: InboxLine.Tone = .plain) -> InboxLine {
            InboxLine(text: join(strong, rest), strong: strong, tone: tone)
        }
        let ago = age(item, facts.now)
        switch item.kind {
        case .question:
            let name = agentName(item)
            if let q = e?.question, !q.answerable { return bold("\(name) asks in its terminal", ["answer it there"]) }
            let n = e?.question?.options.count ?? 0
            return bold("\(name) asks", [n > 0 ? plural(n, "option") : nil, "its session waits"])
        case .approval:
            let verb = switch e?.approval.map({ Inbox.ApprovalAsk(tool: $0.tool) }) ?? .command {
            case .command: "wants to run a command"
            case .files: "wants to change files"
            case .tool(let name): "wants to use \(name)"
            }
            let project = e?.asker?.project ?? item.project?.name
            return bold("\(agentName(item)) \(verb)", [project.map { "in \($0)" }])
        case .waiting:
            let reason = why ?? e?.item?.text.components(separatedBy: ": ").dropFirst().joined(separator: ": ").nilIfEmpty
            return bold("The session waits on you", [reason])
        case .step:
            guard let step = e?.step else { return bold("A step waits for you") }
            let strong = "\(step.who) asks you to"
            return InboxLine(text: "\(strong) \(step.title)", strong: strong)
        case .plan:
            return bold("The plan is ready", [t?.steps.map { plural($0, "step") }, t?.size.map { "size \($0)" }])
        case .check:
            var criteria: String?
            if let done = t?.criteriaDone, let total = t?.criteriaTotal {
                criteria = total == 1 ? "\(done) of 1 criterion has a test" : "\(done) of \(total) criteria have a test"
            }
            return bold("The test check is ready", [criteria])
        case .design: return bold("The design is ready", ["sign it off"])
        case .setup: return bold("The setup waits for you", [why])
        case .memory: return bold("The rules it learned are ready", ["keep them or not"])
        case .ship:
            var pr: String?
            if let p = m?.pr {
                let green = p.checks.flatMap { $0.total > 0 ? "\($0.passed) of \($0.total) green" : nil }
                pr = join("\(GitInbox.shortName(p.repo)) #\(p.number)", [green])
            } else if let p = t?.pr {
                let name = [item.project?.name, "#\(p.number)"].compactMap { $0 }.joined(separator: " ")
                pr = join(name, [p.checks == .passing ? "checks passing" : nil])
            }
            return bold("Ready to ship", [pr ?? why], tone: .good)
        case .answers:
            let n = t?.questions ?? 0
            return bold(n > 0 ? "\(plural(n, "question")) before the plan" : "Questions before the plan", ["the planner asks"])
        case .proposal:
            if let m { return bold("\(m.ref?.label.nilIfEmpty ?? "An agent in a terminal") sent a proposal", [why]) }
            return bold("\(e?.proposal?.who ?? "A session") sent a proposal", ["from a session"])
        case .draft:
            return bold(sentence(why) ?? "A draft waits for you", ["nothing leaves before you approve"])
        case .failed:
            let tries = m?.tries ?? 0
            let strong = (stageWord(m?.lastRun?.stage) ?? "The run") + " failed" + (tries >= 2 ? " \(tries) times" : "")
            let said = failedCheck(m) ?? firstLines(m?.lastRun?.summary, 1).first
            return bold(strong, [said, "the Harness stopped"], tone: .bad)
        case .pr:
            if let p = pull(item, facts), let git = facts.git {
                let g = GitStory.line(p, git)
                let tone: InboxLine.Tone = switch g.tone {
                case .plain: .plain
                case .warn: .warn
                case .bad: .bad
                case .good: .good
                }
                return InboxLine(text: g.text, strong: g.strong, tone: tone)
            }
            let fallback: String = switch e?.kind {
            case .review: "Review requested"
            case .checks: "CI failed"
            default: "Pull request"
            }
            let reason = why ?? fallback
            return bold(reason, [ago.isEmpty ? nil : "asked \(ago) ago"])
        case .quiet:
            let stage = t?.stage ?? e?.ticket?.stage.nilIfEmpty ?? sentence(m?.lastRun?.stage)
            return InboxLine(text: join("Nothing heard for \(ago)", [stage.map { "in \($0)" }]))
        case .paused: return bold("Paused at the usage limit", [why])
        case .session: return bold("\(e?.quiet?.who ?? "A session") has gone quiet", [ago])
        case .base:
            let repo = m?.ref?.repo.map(GitInbox.shortName) ?? item.project?.name
            // A draft holds no run back: only its own proof waits.
            if let ref = m?.draftRef { return bold("The Dockerfile of \(OpsText.ref(ref)) waits for approval", ["its draft proof waits for it"]) }
            return bold(sentence(why) ?? "The sandbox image changed", [repo.map { "runs on \($0) wait for it" }])
        case .mcp: return bold("Not logged in", ["sessions that use it can't call it"], tone: .warn)
        case .budget: return bold("The budget is spent", [why], tone: .warn)
        case .jira: return bold("Jira refused the move", [why], tone: .warn)
        case .other: return InboxLine(text: why ?? m?.title ?? "Waits for you")
        }
    }

    // MARK: - Timer

    private nonisolated static func clock(_ date: Date, _ format: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f.string(from: date)
    }

    /// "at 18:00" today, "Monday 09:00" later.
    private nonisolated static func when(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "at " + clock(date, "HH:mm", calendar) : clock(date, "EEEE HH:mm", calendar)
    }

    nonisolated static func timer(_ item: InboxItem, now: Date, calendar: Calendar = .current) -> InboxTimer? {
        if let done = item.doneAt { return InboxTimer(glyph: .check, text: "done \(InboxQueue.age(done, now: now)) ago") }
        if let until = item.snoozedUntil, until > now { return InboxTimer(glyph: .moon, text: "wakes " + when(until, now: now, calendar)) }
        guard let gate = item.machine?.gate, let at = gate.autoAt, at > now else { return nil }
        let left = Inbox.span(at.timeIntervalSince(now))
        if item.kind == .failed, gate.autoAction == .retry {
            var text = "retries in \(left)"
            if let n = gate.autoAttempt, let of = gate.autoOf { text += " · try \(n) of \(of)" }
            return InboxTimer(glyph: .clock, text: text)
        }
        return InboxTimer(glyph: .clock, text: item.group == .approve ? "auto-approves in \(left)" : "the Harness answers in \(left)")
    }

    // MARK: - Box

    nonisolated static func box(_ item: InboxItem, _ facts: InboxStoryFacts, calendar: Calendar = .current) -> InboxBox {
        let now = facts.now, e = item.entry, m = item.machine, t = ticket(item, facts)
        let row = line(item, facts)
        let ago = age(item, now)
        let late = item.overdue ? " · late" : ""
        if let done = item.doneAt {
            return InboxBox(tone: .idle, symbol: "checkmark", title: "Done \(InboxQueue.age(done, now: now)) ago",
                            right: calendar.isDate(done, inSameDayAs: now) ? "today" : "earlier", sentence: "Marked done: nothing was sent.")
        }
        if let until = item.snoozedUntil, until > now {
            return InboxBox(tone: .idle, symbol: "moon", title: "Snoozed: wakes " + when(until, now: now, calendar),
                            right: "or earlier, when it changes", sentence: row.text)
        }
        let strong = row.strong ?? item.kind.label
        let server = (m?.ref?.label).flatMap { sentence($0) } ?? sentence(m?.title) ?? "The"
        switch item.kind {
        case .question:
            return InboxBox(tone: .question, symbol: "bubble.left", title: "\(agentName(item)) asks", right: ago.isEmpty ? "" : "\(ago) ago",
                            sentence: e?.question?.question)
        case .approval:
            let a = e?.approval
            let command = a.map { Inbox.ApprovalAsk(tool: $0.tool) } ?? .command
            let project = e?.asker?.project ?? item.project?.name
            let isCommand = command == .command
            return InboxBox(tone: .warn, symbol: "shield", title: strong, right: ago.isEmpty ? "" : "\(ago) ago",
                            mono: a.map { isCommand ? "$ \($0.command)" : $0.command },
                            monoNote: [a?.tool, project.map { "in \($0)" }].compactMap { $0 }.joined(separator: " · "))
        case .plan, .check, .design, .setup, .memory, .ship:
            let words: String = switch item.kind {
            case .plan: t?.branch.map { "Approve it, and the Harness builds it on \($0)." } ?? "Approve it, and the Harness builds it."
            case .check: "Approve it, and the Harness goes on with the test check as written."
            case .design: "Sign it off, and the Harness goes on with the design as written."
            case .setup: "Approve it, and the Harness sets up the sandbox as written."
            case .memory: "Keep the rules, and the Harness uses them from now on."
            default: "Ship it, and the Harness merges the change."
            }
            var auto: String?
            if let at = m?.gate?.autoAt, at > now {
                auto = "Approves itself at \(clock(at, "HH:mm", calendar)), in \(Inbox.span(at.timeIntervalSince(now)))"
            }
            return InboxBox(tone: .accent, symbol: "checkmark.seal", title: strong, right: ago.isEmpty ? "" : "waiting \(ago)\(late)",
                            sentence: words, auto: auto)
        case .failed:
            let tries = m?.tries ?? 0
            let stage = t?.stage ?? sentence(m?.lastRun?.stage)
            let said = ([failedCheck(m)].compactMap { $0 } + firstLines(m?.lastRun?.summary, 4)).joined(separator: "\n")
            let sentenceText = "The Harness stopped" + (tries >= 2 ? " after \(tries) tries" : "") + (stage.map { " in \($0)" } ?? "") + "."
            return InboxBox(tone: .bad, symbol: "exclamationmark.triangle", title: strong, right: ago + late,
                            sentence: sentenceText, mono: said.isEmpty ? nil : said)
        case .pr:
            return InboxBox(tone: .warn, symbol: item.kind.symbol, title: strong, right: ago)
        case .base:
            let repo = m?.ref?.repo.map(GitInbox.shortName) ?? item.project?.name ?? "The repository"
            var why = m?.why.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if why.lowercased().hasPrefix("the ") { why = String(why.dropFirst(4)) }
            if let ref = m?.draftRef {
                return InboxBox(tone: .accent, symbol: "server.rack", title: "A draft's Dockerfile waits for approval", right: ago,
                                sentence: "\(repo) has a Dockerfile on \(OpsText.ref(ref)) that nobody approved. Its draft proof builds nothing until you approve it. Tickets on \(repo) keep the image they have.")
            }
            return InboxBox(tone: .accent, symbol: "server.rack", title: "The sandbox image changed", right: ago,
                            sentence: "\(repo)'s \(why). Runs on \(repo) wait until you approve the new image.")
        case .mcp:
            return InboxBox(tone: .warn, symbol: "key", title: "The \(server) MCP server needs a login", right: ago,
                            sentence: "Sessions that use \(server) can't call it until you log in.")
        default:
            return InboxBox(tone: .accent, symbol: item.kind.symbol, title: strong, right: ago, sentence: row.text)
        }
    }

    // MARK: - Tabs

    nonisolated static func tabs(_ item: InboxItem) -> [InboxTab] {
        switch item.kind {
        case .question, .approval: [.context, .session]
        case .plan, .check, .design, .setup, .memory, .ship: [.plan, .details, .activity]
        case .failed: [.said, .details, .activity]
        case .pr: [.activity, .threads]
        case .base: [.change, .details]
        default: [.details, .activity]
        }
    }

    // MARK: - Band

    nonisolated static func band(view: InboxView, shown: Int, late: Int, oldest: Date?, unseen: Int, seenAt: Date?, snoozed: [InboxItem],
                                 done: Int, harness: InboxHarness, now: Date, calendar: Calendar = .current) -> String {
        switch harness {
        case .reading: return "Reading the Harness…"
        case .offline: return "Harness offline · this Mac's questions only"
        case .notSetUp: return "No Harness · this Mac's questions only"
        case .live: break
        }
        func parts(_ p: [String?]) -> String { p.compactMap { $0 }.joined(separator: " · ") }
        switch view {
        case .needsYou:
            if shown == 0 { return "Nothing needs you" }
            return parts(["\(shown) need\(shown == 1 ? "s" : "") you", late > 0 ? "\(late) late" : nil,
                          oldest.map { "the oldest waits \(InboxQueue.age($0, now: now))" }])
        case .changed:
            let since = seenAt.map { "since you looked at " + clock($0, calendar.isDate($0, inSameDayAs: now) ? "HH:mm" : "EEEE HH:mm", calendar) }
                ?? "in the last day"
            return unseen > 0 ? "\(unseen) \(since)" : "Nothing new \(since)"
        case .snoozed:
            guard !snoozed.isEmpty else { return "Nothing snoozed" }
            let next = snoozed.compactMap(\.snoozedUntil).filter { $0 > now }.min()
            return parts(["\(snoozed.count) snoozed", next.map { "the next wakes " + when($0, now: now, calendar) }])
        case .done:
            return parts([done > 0 ? "\(done) done" : nil, "each comes back when it changes"])
        case .group(let g):
            return parts([shown > 0 ? "\(shown)" : nil, g.why ?? "the oldest first"])
        case .project:
            return parts([shown > 0 ? "\(shown)" : nil, "the oldest first"])
        }
    }

    /// Inbox zero: "4 done today · 2 snoozed, the next wakes at 18:00".
    nonisolated static func zeroLine(doneToday: Int, snoozed: [InboxItem], now: Date, calendar: Calendar = .current) -> String {
        var out: [String] = []
        if doneToday > 0 { out.append("\(doneToday) done today") }
        if !snoozed.isEmpty {
            var s = "\(snoozed.count) snoozed"
            if let next = snoozed.compactMap(\.snoozedUntil).filter({ $0 > now }).min() { s += ", the next wakes " + when(next, now: now, calendar) }
            out.append(s)
        }
        return out.isEmpty ? "Nothing done or snoozed yet" : out.joined(separator: " · ")
    }
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
