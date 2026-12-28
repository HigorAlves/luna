#if !APPSTORE
import Foundation
import LunaMachine
import Observation

/// Settings → Harness → Terminals at work: the limited tokens of the agents in your terminals, on the machine. Each
/// request goes from the pane's showing or a click. A new token is held here while its steps show, and nowhere else.
@MainActor
@Observable
final class TerminalDesk {
    /// The machine serves its own MCP server, and the session tools are on.
    private(set) var serves = false
    /// A terminal's alone: a session's token is its session's (`MachineChangesDomain`).
    private(set) var entries: [AgentTokenEntry] = []
    private(set) var made: AgentToken?
    private(set) var problem: String?
    /// A click's request is out; the pane's own read is not one.
    private(set) var isBusy = false

    @ObservationIgnored private let client: @MainActor () -> MachineClient
    @ObservationIgnored private let isOn: @MainActor () -> Bool
    /// Bumped as the machine becomes another: an answer of the one before is dropped.
    @ObservationIgnored private var era = 0

    init(client: @escaping @MainActor () -> MachineClient, isOn: @escaping @MainActor () -> Bool = { SessionToolDesk.isOn() }) {
        self.client = client
        self.isOn = isOn
    }

    /// What there is to run while a new token shows.
    var steps: [TerminalSteps.Step] {
        guard let made, let url = client().agentMcpURL else { return [] }
        return TerminalSteps.steps(url: url.absoluteString, token: made.token)
    }

    func load() async {
        guard isOn() else { return forget() }
        await ask(clicked: false) { client in
            let serves = try await client.capabilities().area("agentMcp")?.enabled == true
            return (serves, serves ? try await client.agentTokens() : [])
        } keep: { (read: (serves: Bool, entries: [AgentTokenEntry])) in
            serves = read.serves
            entries = read.entries.filter { $0.session == nil }
        }
    }

    func make(_ name: String) async {
        guard isOn(), serves, !isBusy else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = String((name.isEmpty ? "Terminal" : name).prefix(MachineChangesDomain.labelAtMost))
        guard await ask({ try await $0.makeAgentToken(label: label) }, keep: { made = $0 }) else { return }
        await load()
    }

    func revoke(_ id: String) async {
        guard !isBusy else { return }
        guard await ask({ try await $0.revokeAgentToken(id) }, keep: { if made?.id == id { made = nil } }) else { return }
        await load()
    }

    /// Done: the token is yours now, and Luna forgets it.
    func putAway() { made = nil }

    func forget() {
        era += 1
        serves = false
        entries = []
        made = nil
        problem = nil
        isBusy = false
    }

    /// One request; false when it failed, which is said, or when the machine it went to is not this one any more.
    @discardableResult
    private func ask<T: Sendable>(clicked: Bool = true, _ request: @MainActor (MachineClient) async throws -> T, keep: (T) -> Void) async -> Bool {
        let asked = era
        if clicked { isBusy = true }
        do {
            let read = try await request(client())
            guard asked == era else { return false }
            if clicked { isBusy = false }
            problem = nil
            keep(read)
            return true
        } catch {
            guard asked == era else { return false }
            if clicked { isBusy = false }
            // The pane closed mid-read: nothing went wrong.
            if !Task.isCancelled { problem = MachineBacking.words(error) }
            return false
        }
    }
}
#endif
