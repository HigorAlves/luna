import Foundation
import LunaMachine
import Observation

/// The Inbox from the Luna machine, in both builds:
/// what the window's Inbox, the notch's, the counts and Up next draw while it
/// is on. `MachineInboxDomain` is the source; none, and everything here is as
/// it always was. Only what the machine reads comes from it: the tickets once
/// it keeps the board and the pull requests once it reads GitHub. What this Mac still reads itself it still derives itself, and
/// never both. Held requests of this Mac's sessions are always local.
@MainActor
protocol InboxMachineSource: AnyObject {
    /// Everything that waits, as the machine lists it, the marks on their way on top.
    var items: [MachineInbox.Item] { get }
    var digest: MachineDigest? { get }
    /// Why nothing can be changed now; nil while it is live.
    var refusal: String? { get }
    /// When it was last read; nil before.
    var readAt: Date? { get }
    /// Whether the machine makes notices; nil before it said.
    var makesNotices: Bool? { get }

    /// Nil when it went through, else why not. `rev` is what it stood at when it is no longer listed (an undo).
    func mark(_ key: String, _ mark: InboxMark, rev: Int?) async -> String?
    /// What its last mark left it at.
    func rev(of key: String) -> Int?
    func approveAll(_ gates: InboxApproveAll) async throws -> [InboxApproved.Result]
    func digestSeen() async -> String?
    func refresh()

    /// The Harness can't be reached: nothing of it is shown or counted.
    var isDown: Bool { get }
    /// What a person snoozed that still stands (`GET /inbox?state=snoozed`), soonest to wake first.
    var snoozed: [MachineInbox.Item] { get }
    /// What a person marked done that still stands (`GET /inbox?state=done`), newest first.
    var done: [MachineInbox.Item] { get }
    /// The machine answered `?state=`.
    var keepsMarks: Bool { get }
    /// The notices of the last 7 days, newest first, 200 at most, with their words.
    var feed: [MachineNotice] { get }
    /// The machine answered `GET /notices?since=`.
    var keepsFeed: Bool { get }
    /// Where the person last looked: the digest's `since`.
    var feedSeenAt: Date? { get }
    /// Moves the seen mark to `at` (`POST /digest/seen`), then reads the digest; nil when it went through.
    func seenUpTo(_ at: Date) async -> String?
    /// `POST /inbox/{key}/act`: the page a login opens, or why not.
    func act(_ key: String, _ hint: InboxHint, episode: String) async -> (url: URL?, why: String?)
}

extension InboxMachineSource {
    var isDown: Bool { false }
    var snoozed: [MachineInbox.Item] { [] }
    var done: [MachineInbox.Item] { [] }
    var keepsMarks: Bool { false }
    var feed: [MachineNotice] { [] }
    var keepsFeed: Bool { false }
    var feedSeenAt: Date? { nil }
    func seenUpTo(_ at: Date) async -> String? { InboxMachine.notTheHarness }
    func act(_ key: String, _ hint: InboxHint, episode: String) async -> (url: URL?, why: String?) { (nil, InboxMachine.notTheHarness) }
}

@MainActor
@Observable
final class InboxMachine {
    static let shared = InboxMachine()

    /// What the machine reads in place of this Mac.
    struct Reads: Equatable, Sendable {
        var tickets = false, github = false
        /// What agents propose in a terminal: drawn by the session tools, so only with them on.
        var changes = false

        func has(_ kind: MachineInbox.Kind) -> Bool {
            switch kind {
            case .ticket, .budget, .jira: tickets
            case .pr: github
            case .changes: changes
            case .ticketDraft, .complianceDraft, .base, .mcp, .unknown: true
            }
        }

        func has(_ notice: MachineNotice) -> Bool {
            switch notice.ref.entity {
            case "pr": github
            default: tickets
            }
        }
    }

    private(set) var source: (any InboxMachineSource)?
    /// What its last approve-all answered, row by row; until it is closed.
    private(set) var results: [Result] = []

    /// The last one marked done, while it can be taken back.
    private(set) var lastDone: Done?
    /// Who reads what; the tests and the snapshots hand in their own.
    @ObservationIgnored var readsNow: @MainActor () -> Reads

    init(reads: @escaping @MainActor () -> Reads = InboxMachine.liveReads) { readsNow = reads }

    var reads: Reads { readsNow() }
    var isOn: Bool { source != nil }

    func take(_ source: (any InboxMachineSource)?) {
        if self.source !== source { self.source = source; results = []; lastDone = nil }
    }

    nonisolated static let notTheHarness = "The Inbox isn't the Harness's."

    /// What waits, of what the machine reads; nil while the machine has no say here. Empty while the Harness is down.
    var items: [MachineInbox.Item]? {
        guard let source else { return nil }
        if source.isDown { return [] }
        let reads = self.reads
        return source.items.filter { reads.has($0.kind) }
    }

    /// The Harness is on and can't be reached.
    var isDown: Bool { source?.isDown == true }

    /// What a person snoozed, of what the machine reads, soonest to wake first.
    var snoozed: [MachineInbox.Item] {
        guard let source, !source.isDown else { return [] }
        let reads = self.reads
        return source.snoozed.filter { reads.has($0.kind) }
    }

    /// What a person marked done, of what the machine reads, newest first.
    var done: [MachineInbox.Item] {
        guard let source, !source.isDown else { return [] }
        let reads = self.reads
        return source.done.filter { reads.has($0.kind) }
    }

    /// False from an older machine: Snoozed and Done are then empty for want of a list, not because nothing is marked.
    var keepsMarks: Bool { source?.keepsMarks == true }

    /// What changed in the last 7 days, newest first, of what the machine reads.
    var feed: [MachineNotice] {
        guard let source, !source.isDown else { return [] }
        let reads = self.reads
        return source.feed.filter { reads.has($0) }
    }

    var keepsFeed: Bool { source?.keepsFeed == true }
    var feedSeenAt: Date? { source?.feedSeenAt }

    /// Whether the machine has told it makes no notices: what Luna reads of it is then said as before.
    var makesNoNotices: Bool { source?.makesNotices == false }

    // MARK: The digest

    /// What the notch says of it: never before it was looked at once, whose whole history it would be.
    var digestLine: String? {
        guard reads.tickets, let digest = source?.digest, digest.sinceAt != nil, let line = digest.line else { return nil }
        return line
    }

    /// Home's one line: the machine's, then what this Mac noted of its own.
    nonisolated static func away(machine: String?, local: String?) -> String? {
        guard let machine else { return local }
        return awayHead + [machine, local.map(short)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Everything in it was looked at; nil when it went through, else why not.
    @discardableResult
    func digestSeen() async -> String? { await source?.digestSeen() }

    /// Everything up to `at` was looked at; nil when it went through, else why not.
    func seenUpTo(_ at: Date) async -> String? {
        guard let source else { return Self.notTheHarness }
        return await source.seenUpTo(at)
    }

    nonisolated static let awayHead = "While you were away: "
    /// Home's card has half the room: the line without its head.
    nonisolated static func short(_ line: String) -> String { line.hasPrefix(awayHead) ? String(line.dropFirst(awayHead.count)) : line }

    // MARK: What you do

    /// Nil when it went through, else why not.
    func mark(_ key: String, _ mark: InboxMark) async -> String? {
        guard let source else { return Self.notTheHarness }
        if let why = source.refusal { return why }
        return await source.mark(key, mark, rev: nil)
    }

    /// A mark on an item that is not listed now (a snoozed or a done one): made on its own rev.
    func mark(_ item: MachineInbox.Item, _ mark: InboxMark) async -> String? {
        guard let source else { return Self.notTheHarness }
        if let why = source.refusal { return why }
        return await source.mark(item.key, mark, rev: item.rev)
    }

    /// Runs the item's hint; the page a login opens, or why not.
    func act(_ item: MachineInbox.Item, _ hint: InboxHint) async -> (url: URL?, why: String?) {
        guard let source else { return (nil, Self.notTheHarness) }
        if let why = source.refusal { return (nil, why) }
        return await source.act(item.key, hint, episode: item.episode ?? "")
    }

    struct Done: Identifiable, Equatable {
        let id = UUID()
        let key: String
        let name: String
        let rev: Int
    }

    /// Done, and taken back for a moment.
    func done(_ item: MachineInbox.Item, name: String) async -> String? {
        if let why = await mark(item.key, .done(true)) { return why }
        lastDone = source?.rev(of: item.key).map { Done(key: item.key, name: name, rev: $0) }
        return nil
    }

    func undoDone() async -> String? {
        guard let source, let last = lastDone else { return nil }
        lastDone = nil
        if let why = source.refusal { return why }
        return await source.mark(last.key, .done(false), rev: last.rev)
    }

    func forgetDone(_ id: UUID) { if lastDone?.id == id { lastDone = nil } }

    /// A ticket's row of an approve-all, as it is shown.
    struct Result: Identifiable, Equatable {
        let id: String
        let name: String
        /// Nil: approved.
        let why: String?
    }

    func approveAll(_ gates: [GateTarget], split: MachineInbox.Split = .approve) async {
        guard let source else { return }
        let names = Dictionary(gates.map { ($0.ticket.id, $0.name) }) { a, _ in a }
        let body = InboxApproveAll(split: split, gates: gates.map { .init(taskId: $0.ticket.id, gate: $0.gate) })
        do {
            let answered = try await source.approveAll(body)
            results = Self.results(gates, answered)
        } catch is CancellationError {
        } catch {
            let why = MachineBacking.words(error)
            results = gates.map { Result(id: $0.ticket.id, name: names[$0.ticket.id] ?? $0.name, why: why) }
        }
        source.refresh()
    }

    /// Every gate asked has a row: one the machine didn't answer for says so.
    nonisolated static func results(_ gates: [GateTarget], _ answered: [InboxApproved.Result]) -> [Result] {
        gates.map { gate in
            let row = answered.first { $0.taskId == gate.ticket.id }
            let why = row.map { $0.ok ? nil : $0.message ?? $0.error ?? "The Harness didn't say why." } ?? "The Harness didn't answer for it."
            return Result(id: gate.ticket.id, name: gate.name, why: why)
        }
    }

    func closeResults() { results = [] }
    /// The snapshots' and the tests'.
    func show(_ results: [Result]) { self.results = results }
}

// MARK: - Where an item is acted on, pure

extension InboxMachine {
    /// Where `o`, ↩ and Open take an item.
    enum Place: Equatable, Sendable {
        case ticket(UUID)
        case pull(URL)
        case machine(MachineView)
        case machineSettings
        /// The Inbox's own side panel on that item: it holds the card.
        case proposal(String)
        case nowhere
    }

    nonisolated static func place(_ item: MachineInbox.Item) -> Place {
        switch item.kind {
        case .pr:
            // GitHub Enterprise opens on its own host.
            if let url = item.ref?.url.flatMap(URL.init(string:)), url.scheme == "https", url.host() != nil { return .pull(url) }
            return pullURL(item.key).map(Place.pull) ?? .nowhere
        case .ticketDraft: return .machine(.tickets)
        case .complianceDraft: return .machine(.compliance)
        case .base: return .machine(.repos)
        case .mcp: return .machineSettings
        case .changes: return .proposal(item.key)
        case .ticket, .budget, .jira, .unknown: return item.taskId.flatMap(UUID.init(uuidString:)).map(Place.ticket) ?? .nowhere
        }
    }

    /// `pr:<owner>/<name>#<n>`, on github.com; nil for anything else. Each part is one a repository can have.
    nonisolated static func pullURL(_ key: String) -> URL? {
        guard key.hasPrefix("pr:"), let hash = key.lastIndex(of: "#"), let n = Int(key[key.index(after: hash)...]), n > 0 else { return nil }
        let parts = key[key.index(key.startIndex, offsetBy: 3)..<hash].split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let repo = parts.count == 3 && parts[0] == "github.com" ? Array(parts.dropFirst()) : parts
        let fine = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard repo.count == 2, repo.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy(fine.contains) }) else { return nil }
        return URL(string: "https://github.com/\(repo[0])/\(repo[1])/pull/\(n)")
    }

    /// A pull request's id as Git names it ("acme/app#7") from its key (`pr:github.com/acme/app#7`).
    nonisolated static func pullID(_ key: String) -> String? {
        guard key.hasPrefix("pr:") else { return nil }
        let id = String(key.dropFirst(3))
        return id.hasPrefix("github.com/") ? String(id.dropFirst("github.com/".count)) : id
    }

    /// The gates one yes answers together: the approve split's, each as it is shown.
    nonisolated static func together(_ items: [MachineInbox.Item], name: (MachineInbox.Item) -> String) -> [GateTarget] {
        items.compactMap { item in
            guard item.split == .approve, item.kind == .ticket, let id = item.taskId, let gate = item.gate, gate.together, item.action("approve")?.allowed != false else { return nil }
            return GateTarget(ticket: TicketTarget(id: id, name: name(item), seq: 0), gate: gate.id, kind: "together")
        }
    }

    /// The oldest, as Home's Up next says it: "LUNA-48", "approve plan", since when; its ticket, where it opens.
    struct Next: Equatable, Sendable {
        var name: String
        var why: String
        var since: Date?
        var ticket: UUID?
    }

    nonisolated static func next(_ item: MachineInbox.Item, board: Board) -> Next {
        let id: UUID? = if case .ticket(let id) = place(item) { id } else { nil }
        return Next(name: name(item, board: board) ?? item.title, why: item.why, since: item.since, ticket: id)
    }

    /// Its ticket's name on the board: "LUNA-48"; nil for an item of no ticket the board has.
    nonisolated static func name(_ item: MachineInbox.Item, board: Board) -> String? {
        guard let id = item.taskId.flatMap(UUID.init(uuidString:)), let t = board.tasks.first(where: { $0.id == id }) else { return nil }
        return board.displayId(of: t) ?? "“\(t.title)”"
    }
}

extension Inbox {
    /// What this Mac holds for you on the machine's board: a held request, or a session of its that waits.
    nonisolated static func asks(board: Board, facts: Facts, now: Date = Date()) -> [Item] {
        sorted(board.tasks.filter { !$0.isDone }.compactMap { item(for: $0, board: board, facts: facts, now: now) }, board: board)
    }
}
