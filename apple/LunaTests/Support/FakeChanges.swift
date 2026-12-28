import Foundation
import LunaMachine
import Observation
@testable import Luna

/// What stands for the machine.
@MainActor
@Observable
final class FakeChanges: ChangeSource {
    var sets: [ChangeSet] = []
    var refusal: String?
    @ObservationIgnored var applied: [(id: String, hash: String, rows: [String])] = []
    @ObservationIgnored var dismissed: [String] = []
    @ObservationIgnored var ends: [UUID] = []
    @ObservationIgnored var endedAll = 0
    @ObservationIgnored var asked: [(UUID, String)] = []
    /// What an apply comes to; nil: Luna stopped meanwhile.
    @ObservationIgnored var answer: @MainActor (String) async throws -> ChangeSet? = { _ in nil }

    func applyChanges(_ id: String, hash: String, rows: [String]) async throws -> ChangeSet? {
        applied.append((id, hash, rows))
        let now = try await answer(id)
        if let now { sets = sets.map { $0.id == id ? now : $0 } }
        return now
    }
    func dismissChanges(_ id: String) async throws -> ChangeSet? {
        dismissed.append(id)
        guard let set = sets.first(where: { $0.id == id }) else { return nil }
        sets.removeAll { $0.id == id }
        return ChangeJSON.read(ChangeJSON.set(id, session: ChangeDesk.owner(set), state: "dismissed"))
    }
    func putAway(_ id: String) { sets.removeAll { $0.id == id } }
    func reread(_ id: String?) {}
    func tools(session: UUID, label: String) async -> HarnessTools? { asked.append((session, label)); return HarnessTools(url: "u", token: "t") }
    func ended(session: UUID) { ends.append(session) }
    func endAll() { endedAll += 1; sets = [] }
}
