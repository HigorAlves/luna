import Foundation

// MARK: - JiraStory
// What a row says of its ticket: the run's dot, why the row needs you, the
// words of the run. Pure: the board's ticket goes in, a fact comes out.

/// A ticket's run, as its dot says it: an agent works, it waits on you, nothing runs, it stopped, it is done.
enum JiraRun: String, Sendable { case work, wait, idle, stop, done }

/// Why a row is in Needs you.
enum JiraNeed: Equatable, Sendable { case refused, waiting, triage }

/// A row's last failed read for Import, said where Import was pressed.
struct JiraFailure: Equatable, Sendable {
    let id: String
    let words: String
}

/// The ticket's next move in Jira, one sentence: "When the PR merges, Luna moves it to Done."
struct JiraNextMove: Equatable, Sendable {
    let text: String
    let strong: String?
}

/// What a row's story is worked out from, beside the row.
struct JiraStoryFacts: Sendable {
    var board: Board
    var projects: [UUID: JiraProjectSettings] = [:]
    var sites: [JiraSiteFacts] = []
    var seenAt: Date? = nil
    var now: Date
    var calendar: Calendar = .current
    /// Where each site's due day ends; the account's zone, else this Mac's.
    var zones: [String: TimeZone] = [:]
    var timeZone: TimeZone = .current
    /// The issue being read for Import, and the last read that failed.
    var importing: String? = nil
    var importFailure: JiraFailure? = nil
    /// The board's tickets by id, made once.
    let tickets: [UUID: BoardTask]

    init(board: Board, projects: [UUID: JiraProjectSettings] = [:], sites: [JiraSiteFacts] = [], seenAt: Date? = nil, now: Date,
         calendar: Calendar = .current, zones: [String: TimeZone] = [:], timeZone: TimeZone = .current,
         importing: String? = nil, importFailure: JiraFailure? = nil) {
        self.board = board; self.projects = projects; self.sites = sites; self.seenAt = seenAt; self.now = now
        self.calendar = calendar; self.zones = zones; self.timeZone = timeZone
        self.importing = importing; self.importFailure = importFailure
        tickets = Dictionary(board.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The ticket that carries the row's issue.
    func ticket(of row: JiraIssueItem) -> BoardTask? {
        (row.ticket?.id ?? row.issue.ticketId).flatMap { tickets[$0] }
    }

    /// The ticket's project's Jira, else the project set up for the issue's key on its site, else the default.
    func settings(of row: JiraIssueItem) -> JiraProjectSettings {
        if let id = ticket(of: row)?.projectId, let s = projects[id] { return s }
        let issue = row.issue
        let byKey = projects.values.filter { $0.isLinked && $0.projectKey == issue.projectKey && ($0.site == nil || issue.site == nil || $0.site == issue.site) }
        return byKey.first ?? JiraProjectSettings()
    }
}

enum JiraStory {
    /// done: the ticket is done. stop: the machine stopped it. wait: it needs you, or it sits in Intake.
    /// work: the machine runs it or queued it. idle: else. Nil with no ticket.
    nonisolated static func run(of ticket: BoardTask?) -> JiraRun? {
        guard let ticket else { return nil }
        if ticket.isDone { return .done }
        if ticket.machine?.isStopped == true { return .stop }
        if BoardCardState.needs(ticket) != nil || BoardLogic.stage(of: ticket) == .intake { return .wait }
        if let m = ticket.machine, m.running || m.queued { return .work }
        return .idle
    }

    /// What the run does, in a few words: the dot's caption.
    nonisolated static func runWords(of ticket: BoardTask) -> String {
        if ticket.isDone { return "Done" }
        if let m = ticket.machine, m.isStopped {
            return ["Stopped", m.reason].compactMap { $0 }.joined(separator: ": ")
        }
        if let needs = BoardCardState.needs(ticket) {
            return "Waiting on you: " + (needs.text.first.map { $0.lowercased() } ?? "") + needs.text.dropFirst()
        }
        if BoardLogic.stage(of: ticket) == .intake { return "In Intake: triage it on the board" }
        if let m = ticket.machine {
            if m.running { return "An agent is " + m.words }
            if m.queued { return "Waits for a free slot" }
            return (m.words.first.map { $0.uppercased() } ?? "") + m.words.dropFirst()
        }
        return "Idle"
    }

    /// refused: the open ticket's link, or the row's ticket facts, has `blocked`. waiting: the ticket needs you.
    /// triage: the open ticket is in Intake. Nil else, and for a done ticket.
    nonisolated static func need(_ row: JiraIssueItem, ticket: BoardTask?) -> JiraNeed? {
        if ticket?.isDone == true { return nil }
        if ticket?.jira?.blocked != nil || row.issue.ticketFacts?.blocked != nil { return .refused }
        guard let ticket else { return nil }
        if BoardCardState.needs(ticket) != nil { return .waiting }
        if BoardLogic.stage(of: ticket) == .intake { return .triage }
        return nil
    }
}

// MARK: - A row's story

/// A row's second line: one sentence made of parts, so VoiceOver reads it as one.
struct JiraLine: Equatable, Sendable {
    enum Tone: Sendable { case plain, warn, bad, stale }
    var text: String
    /// A part of `text` in bold.
    var strong: String? = nil
    /// "10:14", "yesterday", "Mon", "Oct 12".
    var at: String? = nil
    var tone: Tone = .plain
}

/// The button on a row's second line.
enum JiraRowAction: Equatable, Sendable { case move, openTicket, importIssue }

/// One row's story.
struct JiraRowStory: Equatable, Sendable {
    var run: JiraRun?
    var runWords: String?
    var need: JiraNeed?
    var line: JiraLine
    var action: JiraRowAction?
    /// A dot: it changed since you looked.
    var changed: Bool
    /// Import is reading it now.
    var importing: Bool
}

extension JiraStory {
    /// A quiet row says how long it was quiet after this many days.
    private nonisolated static let quietAfter: TimeInterval = 7 * 86_400

    nonisolated static func story(_ row: JiraIssueItem, _ facts: JiraStoryFacts) -> JiraRowStory {
        let ticket = facts.ticket(of: row)
        let need = need(row, ticket: ticket)
        return JiraRowStory(run: run(of: ticket), runWords: ticket.map { runWords(of: $0) }, need: need,
                            line: line(row, ticket: ticket, facts: facts), action: action(row, need: need),
                            changed: changed(row.issue, seenAt: facts.seenAt, now: facts.now),
                            importing: facts.importing == row.id)
    }

    nonisolated static func line(_ row: JiraIssueItem, ticket: BoardTask?, facts: JiraStoryFacts) -> JiraLine {
        let issue = row.issue
        let calendar = facts.calendar
        func at(_ date: Date?) -> String? { date.map { JiraStory.at($0, now: facts.now, calendar: calendar) } }

        if let failure = facts.importFailure, failure.id == row.id {
            return JiraLine(text: "Couldn't read it for Import: " + failure.words, tone: .bad)
        }
        // A failed site's issues show as they were read: nothing newer is true.
        // The machine's `problem` is a whole sentence that names the site, so the words come from its code.
        if let site = facts.sites.first(where: { $0.site == issue.site }),
           let words = JiraHealth.failureWords(site, now: facts.now, calendar: calendar) {
            let tag = JiraMachineWords.tag(site.site, among: facts.sites.map(\.site))
            let read = site.readAt.map { ": as read " + clock($0, calendar) } ?? ""
            return JiraLine(text: "\(tag) \(words)\(read)", tone: .stale)
        }
        let done = ticket?.isDone == true || (ticket == nil && issue.statusCategory == .done)
        if done {
            if let e = issue.lastEvent { return JiraLine(text: e.text, strong: e.strong, at: at(e.at), tone: tone(e.tone)) }
            return JiraLine(text: "Done in Jira", at: at(issue.updated.flatMap(JiraLink.date)))
        }
        if need(row, ticket: ticket) == .refused {
            if let e = issue.lastEvent, e.kind == .moveRefused {
                return JiraLine(text: e.text, strong: e.strong, at: at(e.at), tone: .warn)
            }
            if let b = ticket?.jira?.blocked ?? issue.ticketFacts?.blocked {
                return JiraLine(text: "Luna couldn't move it to \(b.wanted): \(b.why)", strong: b.wanted, at: at(b.date), tone: .warn)
            }
        }
        if let ticket, let needs = BoardCardState.needs(ticket, now: facts.now) {
            return JiraLine(text: needs.text, tone: needs.tone == .bad ? .bad : needs.tone == .warn ? .warn : .plain)
        }
        if let ticket, BoardLogic.stage(of: ticket) == .intake {
            return JiraLine(text: "Intake took it in: triage it on the board", tone: .warn)
        }

        var newest: JiraLine?
        var newestAt: Date?
        func offer(_ date: Date?, _ line: JiraLine) {
            guard let date, newestAt.map({ date > $0 }) ?? true else { return }
            newestAt = date
            newest = line
        }
        if let e = issue.lastEvent { offer(e.at, JiraLine(text: e.text, strong: e.strong, at: at(e.at), tone: tone(e.tone))) }
        if let last = issue.commentFacts?.last, !last.mine {
            offer(last.at, JiraLine(text: "\(last.author) commented", at: at(last.at)))
        }
        if let updated = issue.updated.flatMap(JiraLink.date) {
            offer(updated, JiraLine(text: "Updated in Jira", at: at(updated)))
        }
        guard let newest, let newestAt else { return JiraLine(text: "No change in Jira") }
        if facts.now.timeIntervalSince(newestAt) <= quietAfter { return newest }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: newestAt), to: calendar.startOfDay(for: facts.now)).day ?? 0
        return JiraLine(text: "No change in Jira for \(days) days")
    }

    nonisolated static func action(_ row: JiraIssueItem, need: JiraNeed?) -> JiraRowAction? {
        switch need {
        case .refused: .move
        case .waiting, .triage: .openTicket
        case nil:
            row.ticket == nil && row.issue.ticketId == nil && row.issue.statusCategory != .done ? .importIssue : nil
        }
    }

    nonisolated static func changed(_ issue: JiraIssue, seenAt: Date?, now: Date) -> Bool {
        let since = seenAt ?? now.addingTimeInterval(-86_400)
        if let e = issue.lastEvent, e.by != .person, e.at > since { return true }
        if let last = issue.commentFacts?.last, !last.mine, last.at > since { return true }
        return false
    }

    nonisolated static func nextMove(stage: BoardStage, run: JiraRun?, refused: Bool, issueStatus: String?, settings: JiraProjectSettings) -> JiraNextMove? {
        guard settings.isLinked else { return nil }
        if refused { return JiraNextMove(text: "When you move it, Luna checks again at the next stage.", strong: nil) }
        guard run != .done, stage != .done else { return nil }
        func differs(_ status: String) -> Bool { issueStatus.map { $0.caseInsensitiveCompare(status) != .orderedSame } ?? true }
        func move(_ when: String, _ status: String) -> JiraNextMove { JiraNextMove(text: "\(when), Luna moves it to \(status).", strong: status) }

        let current = JiraStage(stage)
        if run == .stop || run == .wait, let own = settings.status(for: current), differs(own) {
            return move(run == .stop ? "When it runs again" : "When you answer", own)
        }
        guard let at = JiraInbox.steps.firstIndex(of: current) ?? (stage == .intake ? -1 : nil) else { return nil }
        for next in JiraInbox.steps.dropFirst(at + 1) {
            guard let status = settings.status(for: next), differs(status) else { continue }
            return move(when(next), status)
        }
        return nil
    }

    nonisolated static func commentsLine(_ settings: JiraProjectSettings) -> String? {
        guard settings.isLinked else { return nil }
        switch settings.comments {
        case "gates": return "Luna comments at milestones and at every gate."
        case "none": return "Luna doesn't comment on it."
        default: return "Luna comments at milestones: picked up, PR opened, shipped."
        }
    }

    nonisolated static func branchLine(ticket: BoardTask?, issue: JiraIssue, settings: JiraProjectSettings) -> String? {
        if let made = ticket?.branch, !made.isEmpty { return "Linked for good: the branch \(made) uses its key" }
        guard settings.isLinked, let named = JiraInbox.branch(ticket: ticket, issue: issue, settings: settings) else { return nil }
        return "Branch \(named) · Jira lists the PR under the issue. The link stays while the branch uses its key."
    }

    nonisolated static func at(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0: f.dateFormat = "HH:mm"
        case 1: return "yesterday"
        case 2...6: f.dateFormat = "EEE"
        default: f.dateFormat = "MMM d"
        }
        return f.string(from: date)
    }

    private nonisolated static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    private nonisolated static func tone(_ tone: JiraTone) -> JiraLine.Tone {
        switch tone {
        case .plain: .plain
        case .warn: .warn
        case .bad: .bad
        }
    }

    private nonisolated static func when(_ stage: JiraStage) -> String {
        switch stage {
        case .triage: "When Triage starts"
        case .approved: "When the plan is ready"
        case .build: "When the build starts"
        case .verify: "When Verify starts"
        case .evidence: "When Evidence starts"
        case .ship: "When the PR opens"
        case .done: "When the PR merges"
        default: "Later"
        }
    }
}
