#if !APPSTORE
import Foundation
import LunaMachine
import Observation

// MARK: - MachineChangesDomain
// What sessions propose for tickets, as the machine keeps it (RFC 0018), and each session's limited token for the
// machine's own MCP server. Reads the sets that wait once the stream is ready, then the one that a `changes.changed`
// names; `ChangeDesk` draws them. An apply and a dismiss go only from a click. Off, or with a machine that doesn't
// serve it, nothing is asked and a session has Luna's own tools.

@MainActor
@Observable
final class MachineChangesDomain: MachineDomainStore<ChangeSet>, ChangeSource {
    /// Those that wait, and those applied until they are put away; the oldest first.
    private(set) var sets: [ChangeSet] = []
    /// Sets this build couldn't read: said, never guessed.
    private(set) var unreadable = 0

    @ObservationIgnored private let desk: @MainActor () -> ChangeDesk?
    @ObservationIgnored private let isOn: @MainActor () -> Bool
    @ObservationIgnored private var serves = false
    /// Its server has the tools for the ticket that a session holds.
    @ObservationIgnored private var servesOwn = false
    /// Which to read again: these, and the whole list. One read at a time; what comes meanwhile is one more.
    @ObservationIgnored private var wanted: Set<String> = []
    @ObservationIgnored private var wantsAll = false
    @ObservationIgnored private var isReading = false
    /// Bumped by what was kept from an answer: a list asked before it is older.
    @ObservationIgnored private var kept = 0

    /// Each session's, the last made at the end: a run still going has one before it.
    @ObservationIgnored private var tokens: [UUID: [AgentToken]] = [:]
    @ObservationIgnored private var making: [UUID: (id: Int, task: Task<AgentToken?, Never>)] = [:]
    @ObservationIgnored private var makings = 0

    /// How long a token lives, and how much of it a run has at least.
    nonisolated static let hours = 72
    nonisolated static let leftAtLeast: TimeInterval = 24 * 3600
    /// The machine's own limit.
    nonisolated static let labelAtMost = 100

    init(link: MachineLink, now: @escaping () -> Date = { Date() },
         desk: @escaping @MainActor () -> ChangeDesk? = { HookServer.isTestHost ? nil : .shared },
         isOn: @escaping @MainActor () -> Bool = { SessionToolDesk.isOn() }) {
        self.desk = desk
        self.isOn = isOn
        super.init(link: link, now: now)
    }

    var refusal: String? {
        switch status {
        case .live: nil
        case .off: "Luna isn't connected to the Harness."
        case .connecting: "Luna is reading the Harness."
        case .down(let why): why
        }
    }

    // MARK: A person's clicks

    func applyChanges(_ id: String, hash: String, rows: [String]) async throws -> ChangeSet? {
        try await answered(id) { try await $0.applyChanges(id, hash: hash, rows: rows) }
    }

    func dismissChanges(_ id: String) async throws -> ChangeSet? {
        try await answered(id) { try await $0.dismissChanges(id) }
    }

    /// Keeps what came back: the set, or the one a refusal carries.
    private func answered(_ id: String, _ request: (MachineClient) async throws -> ChangeSet) async throws -> ChangeSet? {
        do {
            guard let now = try await ask(request) else { return nil }
            keep(now)
            return now
        } catch {
            if let current = (error as? MachineError)?.current(as: ChangeSet.self) { keep(current) } else { reread(id) }
            throw error
        }
    }

    func putAway(_ id: String) {
        kept += 1
        sets.removeAll { $0.id == id }
    }

    // MARK: Reading

    override func read(_ listed: MachineClient.TaskList?) async throws {
        guard isOn() else { return }
        do {
            let area = try await ask { try await $0.capabilities() }?.area("agentMcp")
            serves = area?.enabled == true
            servesOwn = area?.ownTicket == true
        } catch let error as MachineError where error.isUnsupported { serves = false }
        guard serves else { return }
        await forgetDeadTokens()
        try await readAll()
    }

    /// What waits. One held that isn't in the list any more was decided, here or elsewhere: it is read on its own, once.
    private func readAll() async throws {
        for _ in 0..<3 {
            let asked = kept
            guard let read = try await ask({ try await $0.changes() }) else { return }
            var next = read.sets
            for set in sets where !next.contains(where: { $0.id == set.id }) {
                guard set.waits else { next.append(set); continue }
                do {
                    guard let now = try await ask({ try await $0.change(set.id) }) else { return }
                    if Self.shows(now) { next.append(now) }
                } catch let error as MachineError where Self.isGone(error) {}
            }
            guard asked == kept else { continue }
            show(next)
            if unreadable != read.unreadable { unreadable = read.unreadable }
            return
        }
    }

    private func readOne(_ id: String) async throws {
        do {
            guard let now = try await ask({ try await $0.change(id) }) else { return }
            keep(now)
        } catch let error as MachineError where Self.isGone(error) { putAway(id) }
    }

    private nonisolated static func isGone(_ error: MachineError) -> Bool {
        if case .api(404, _, _, _) = error { true } else { false }
    }

    private func keep(_ set: ChangeSet) {
        kept += 1
        show(sets.filter { $0.id != set.id } + (Self.shows(set) ? [set] : []))
    }

    private func show(_ all: [ChangeSet]) {
        let next = all.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        if next != sets { sets = next }
    }

    /// One a person put away, or that another took the place of, is gone.
    private nonisolated static func shows(_ set: ChangeSet) -> Bool { set.state != .dismissed && set.state != .replaced }

    override func heard(_ message: StreamMessage) {
        super.heard(message)
        guard case .changed(let change) = message, change.area == .changes, serves else { return }
        reread(change.id)
    }

    /// Reads that one again; nil, the machine's word on whether it serves them, and the list.
    func reread(_ id: String?) {
        guard isOn(), status == .live else { return }
        if let id { wanted.insert(id) } else { wantsAll = true }
        guard !isReading else { return }
        isReading = true
        Task {
            while status == .live, wantsAll || !wanted.isEmpty {
                if wantsAll {
                    wantsAll = false
                    wanted = []
                    try? await read(nil)
                } else {
                    try? await readOne(wanted.removeFirst())
                }
            }
            isReading = false
        }
    }

    override func statusChanged(_ now: MachineConnection.Status) {
        super.statusChanged(now)
        if now != .off { desk()?.take(self) }
    }

    override func forget() {
        super.forget()
        if !sets.isEmpty { sets = [] }
        if unreadable != 0 { unreadable = 0 }
        serves = false
        wanted = []
        wantsAll = false
        // Another machine's: they open nothing here, and end on their own there.
        tokens = [:]
        making = [:]
        if let desk = desk(), desk.source === self { desk.take(nil) }
    }

    // MARK: The sessions' tokens

    /// The machine's MCP server for a session's next run, with a token that outlives it; nil when there is none to give,
    /// and the run starts with Luna's own tools.
    func tools(session: UUID, label: String) async -> HarnessTools? {
        guard isOn(), serves, status == .live, let url = link.client.agentMcpURL, let token = await token(session, label) else { return nil }
        return HarnessTools(url: url.absoluteString, token: token.token, ownTicket: servesOwn)
    }

    private func token(_ session: UUID, _ label: String) async -> AgentToken? {
        if let held = tokens[session]?.last, held.expiresAt.timeIntervalSince(now()) >= Self.leftAtLeast { return held }
        if let making = making[session] { return await making.task.value }
        makings += 1
        let id = makings
        let task = Task { await make(id, session, label) }
        making[session] = (id, task)
        return await task.value
    }

    private func make(_ id: Int, _ session: UUID, _ label: String) async -> AgentToken? {
        let client = link.client
        var made: AgentToken?
        let kept = try? await ask {
            made = try await $0.makeAgentToken(label: String(label.prefix(Self.labelAtMost)), session: session.uuidString.lowercased(), hours: Self.hours)
            return made
        }
        // Closed, off or another machine while it was made: nobody holds it, so it opens nothing.
        guard making[session]?.id == id, isOn(), let token = kept ?? nil else {
            if making[session]?.id == id { making[session] = nil }
            if let made { revoke([made], on: client) }
            return nil
        }
        making[session] = nil
        tokens[session, default: []].append(token)
        return token
    }

    func ended(session: UUID) {
        making[session] = nil
        revoke(tokens.removeValue(forKey: session) ?? [], on: link.client)
    }

    func endAll() {
        for session in Set(tokens.keys).union(making.keys) { ended(session: session) }
        if !sets.isEmpty { sets = [] }
        serves = false
    }

    /// Best effort: one the machine doesn't hear of ends on its own.
    private func revoke(_ all: [AgentToken], on client: MachineClient) {
        guard !all.isEmpty else { return }
        Task { for token in all { try? await client.revokeAgentToken(token.id) } }
    }

    /// One that a person revoked, or that a machine started anew never made, is made again at the next run.
    private func forgetDeadTokens() async {
        guard !tokens.isEmpty, let listed = try? await ask({ try await $0.agentTokens() }) else { return }
        let alive = Set(listed.map(\.id))
        tokens = tokens.mapValues { $0.filter { alive.contains($0.id) } }.filter { !$0.value.isEmpty }
    }
}
#endif
