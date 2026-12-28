import Foundation
import LunaMachine
import Observation

/// Where sets of changes come from: the machine, which keeps them (`MachineChangesDomain`).
@MainActor
protocol ChangeSource: AnyObject {
    /// Those that wait, and those applied until they are put away.
    var sets: [ChangeSet] { get }
    /// Why it can't be asked now; nil when it can.
    var refusal: String? { get }
    /// Both nil when Luna stopped before the answer.
    func applyChanges(_ id: String, hash: String, rows: [String]) async throws -> ChangeSet?
    func dismissChanges(_ id: String) async throws -> ChangeSet?
    func putAway(_ id: String)
    /// Reads one again; nil, all of them.
    func reread(_ id: String?)
    /// The machine's MCP server for a session's next run.
    func tools(session: UUID, label: String) async -> HarnessTools?
    func ended(session: UUID)
    func endAll()
}

/// What sessions propose for tickets on the machine's own MCP server, waiting on you (Labs: Session tools). The machine
/// holds each set and applies it; here is the consent: only your click on the card (`apply`) asks for it, once, with
/// the hash of what the card drew. A session's cards go with it; a terminal's wait in the Inbox.
@MainActor
@Observable
final class ChangeDesk {
    static let shared = ChangeDesk(watches: true)

    private(set) var source: (any ChangeSource)?
    /// Why the last click sent nothing, by set.
    private(set) var refusals: [String: String] = [:]
    /// A click of yours is on its way.
    private(set) var busy: Set<String> = []

    @ObservationIgnored private let isOn: () -> Bool
    /// Read at use: the store takes this desk at its own making.
    @ObservationIgnored private let store: () -> AgentSessionStore
    @ObservationIgnored private let flags: FeatureFlags
    @ObservationIgnored private let named: (@MainActor (UUID) -> AgentSession?)?
    @ObservationIgnored private let turn: @MainActor (UUID) -> Int?
    @ObservationIgnored private let tell: @MainActor (UUID, String) -> Void
    @ObservationIgnored private let say: @MainActor (String) -> Void
    /// A session's ticket went back to the machine's stages.
    @ObservationIgnored private let handedOver: @MainActor (_ ticket: UUID, _ session: UUID) -> Void
    @ObservationIgnored private let now: () -> Date
    /// When each card came on screen.
    @ObservationIgnored private var drawn: [String: Date] = [:]
    /// Whether the store's closed sessions and the flag are heard, once there is a source: not by a test's own.
    @ObservationIgnored private var watches: Bool

    /// No card takes a click before it could be read: one that was applied leaves its place to the next, under the pointer.
    nonisolated static let readFor: TimeInterval = 1
    nonisolated static let unread = "It just came. Read it, then press again."
    nonisolated static let moved = "It changed since you read this. Read it again."

    init(watches: Bool = false, isOn: @escaping () -> Bool = { SessionToolDesk.isOn() }, store: @escaping @autoclosure () -> AgentSessionStore = .shared,
         flags: FeatureFlags = .shared, session: (@MainActor (UUID) -> AgentSession?)? = nil,
         turn: @escaping @MainActor (UUID) -> Int? = ProposalDesk.turn,
         tell: @escaping @MainActor (UUID, String) -> Void = ProposalDesk.send,
         say: @escaping @MainActor (String) -> Void = ProposalDesk.say, runs: @escaping @autoclosure () -> RunController = .shared,
         handedOver: (@MainActor (_ ticket: UUID, _ session: UUID) -> Void)? = nil, now: @escaping () -> Date = Date.init) {
        self.watches = watches
        self.isOn = isOn
        self.store = store
        self.flags = flags
        named = session
        self.turn = turn
        self.tell = tell
        self.say = say
        self.handedOver = handedOver ?? { runs().handedOver($0, from: $1) }
        self.now = now
    }

    func take(_ source: (any ChangeSource)?) {
        guard self.source !== source else { return }
        self.source = source
        watch()
    }

    private func session(_ id: UUID) -> AgentSession? { if let named { named(id) } else { store().sessions.first { $0.id == id } } }

    // MARK: What shows

    private var sets: [ChangeSet] { isOn() ? source?.sets ?? [] : [] }

    /// A session's cards: what waits, and what was applied until you put it away.
    func cards(of session: UUID) -> [ChangeSet] { sets.filter { Self.owner($0) == session } }

    /// The sessions' that wait on you, for the Inbox; a terminal's are the machine's own items there.
    var waiting: [ChangeSet] {
        sets.filter { set in [.open, .partial].contains(set.state) && Self.owner(set).flatMap(session) != nil }
    }

    /// A terminal's, by its Inbox item's key.
    func set(inbox key: String) -> ChangeSet? {
        sets.first { "changes:\($0.id)" == key && Self.owner($0) == nil }
    }

    func isApplying(_ set: ChangeSet) -> Bool { set.state == .applying || busy.contains(set.id) }

    /// The session of this Luna that proposed it.
    nonisolated static func owner(_ set: ChangeSet) -> UUID? { set.from.kind == .session ? UUID(uuidString: set.from.id) : nil }

    // MARK: Your clicks

    /// The card came on screen, or came back.
    func shown(_ id: String) { drawn[id] = now() }

    func isReady(_ id: String) -> Bool { drawn[id].map { now().timeIntervalSince($0) >= Self.readFor } ?? false }

    /// Your click: asks the machine to apply the ticked rows of the set exactly as it was drawn.
    func apply(_ id: String, shown: ChangeSet, rows: Set<String>) async {
        guard isOn(), let source, let set = source.sets.first(where: { $0.id == id }), !isApplying(set) else { return }
        let sent = set.rows.map(\.id).filter(set.tickable.intersection(rows).contains)
        guard !sent.isEmpty else { return }
        guard isReady(id) else { return refusals[id] = Self.unread }
        guard set.hash == shown.hash else { return refusals[id] = Self.moved }
        if let blocked = ChangeWords.blocked(set, ticked: Set(sent)) { return refusals[id] = blocked }
        if let refusal = source.refusal { return refusals[id] = refusal }
        refusals[id] = nil
        busy.insert(id)
        defer { busy.subtract([id]) }
        let call = call(for: set)
        do {
            guard let now = try await source.applyChanges(id, hash: set.hash, rows: sent) else { return }
            if let session = Self.owner(now) { for ticket in Self.handedOver(now) { handedOver(ticket, session) } }
            told(now, call)
        } catch {
            // Out of date: the rows say why, and the session can propose it anew.
            if let error = error as? MachineError, case .api(_, "changes_stale", _, _) = error, let now = source.sets.first(where: { $0.id == id }), ChangeWords.isStale(now) {
                if Self.owner(now) != nil { told(now, call) }
                return
            }
            refusals[id] = Self.words(error)
        }
    }

    /// Not now, or Leave it there.
    func dismiss(_ id: String) async {
        guard isOn(), let source, let set = source.sets.first(where: { $0.id == id }), !isApplying(set) else { return }
        if let refusal = source.refusal { return refusals[id] = refusal }
        refusals[id] = nil
        busy.insert(id)
        defer { busy.subtract([id]) }
        let call = call(for: set)
        do {
            guard let now = try await source.dismissChanges(id) else { return }
            putAway(id)
            if Self.owner(now) != nil { told(now, call) }
        } catch { refusals[id] = Self.words(error) }
    }

    /// One that is over, off the thread.
    func putAway(_ id: String) {
        source?.putAway(id)
        refusals[id] = nil
        drawn[id] = nil
    }

    private static func handedOver(_ set: ChangeSet) -> [UUID] {
        set.rows.compactMap { row in
            guard row.state == .applied, case .handOff(let on, _) = row.what else { return nil }
            return on.ticket.flatMap { UUID(uuidString: $0.id) }
        }
    }

    private static func words(_ error: any Error) -> String { (error as? MachineError)?.message ?? error.localizedDescription }

    // MARK: What the session hears

    /// The turn in which the session's own call waits for this set; nil when none does.
    private func call(for set: ChangeSet) -> Int? {
        guard let id = Self.owner(set), let session = session(id), session.isBusy else { return nil }
        let title = Self.plain(set.title)
        guard session.messages.contains(where: { $0.tool.map { $0.isChangesProposal && !$0.finished && Self.plain($0.detail) == title } ?? false }) else { return nil }
        return turn(id)
    }

    /// Its own call answers it. With none, or a turn that ended meanwhile, the session is told; a terminal's is said to you.
    private func told(_ set: ChangeSet, _ call: Int?) {
        guard let id = Self.owner(set) else { return say(ChangeWords.said(set)) }
        guard let session = session(id) else {
            // It closed while this was on its way: nobody can carry on what is left.
            say(ChangeWords.said(set))
            if let source { Task { await drop([set], of: source) } }
            return
        }
        if let call, session.isBusy, turn(id) == call { return }
        tell(id, ChangeWords.told(set))
    }

    private nonisolated static func plain(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: A run's tools

    /// The machine's MCP server for a session's next run; none for a side question, which proposes nothing.
    func tools(for id: UUID) async -> HarnessTools? {
        guard isOn(), let source, let session = session(id), session.sideOf == nil else { return nil }
        return await source.tools(session: id, label: "\(session.kind.displayName) in \(session.title)")
    }

    // MARK: Its session, the flag

    /// The session closed: what it proposed goes, and its token.
    func closed(session: UUID) {
        guard let source else { return }
        source.ended(session: session)
        let open = source.sets.filter { Self.owner($0) == session && !isApplying($0) }
        Task { await drop(open, of: source) }
    }

    /// The tools were turned off: no session's proposal stays open. A terminal's are its own.
    func closeAll() {
        guard let source else { return }
        let open = source.sets.filter { set in Self.owner(set).flatMap(session) != nil && !isApplying(set) }
        Task {
            await drop(open, of: source)
            source.endAll()
        }
    }

    private func drop(_ sets: [ChangeSet], of source: any ChangeSource) async {
        for set in sets {
            if [.open, .partial].contains(set.state) { _ = try? await source.dismissChanges(set.id) }
            source.putAway(set.id)
            refusals[set.id] = nil
            drawn[set.id] = nil
        }
    }

    private func watch() {
        guard watches else { return }
        watches = false
        store().watch(status: { _, _ in }, closed: { [weak self] s in self?.closed(session: s.id) })
        flags.onChange(of: .sessionsPro) { [weak self] on in
            if on { self?.source?.reread(nil) } else { self?.closeAll() }
        }
    }
}
