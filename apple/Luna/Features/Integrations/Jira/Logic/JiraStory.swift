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
