import Foundation

/// The bulk bar: only the verbs that the machine allows for every selected card. Pure.
enum BoardBulk {
    enum Verb: String, CaseIterable, Equatable, Sendable { case start, priority, labels, cancel }

    /// [] when empty or read-only. start: every card's `start` action is allowed.
    /// priority, labels: every card is the machine's and not done.
    /// cancel: every card is not done and BoardLogic.moveRefusal(_, to: .done, in:) == nil.
    nonisolated static func verbs(_ tasks: [BoardTask], board: Board) -> [Verb] {
        guard !tasks.isEmpty, board.machine?.readOnly == nil else { return [] }
        var out: [Verb] = []
        if tasks.allSatisfy({ !$0.isDone && $0.machine?.action("start")?.allowed == true }) { out.append(.start) }
        if tasks.allSatisfy({ $0.machine != nil && !$0.isDone }) { out += [.priority, .labels] }
        if tasks.allSatisfy({ !$0.isDone && BoardLogic.moveRefusal($0, to: .done, in: board) == nil }) { out.append(.cancel) }
        return out
    }

    /// "3 drafts selected" when every card is a draft (state "draft"), else "3 selected".
    nonisolated static func title(_ tasks: [BoardTask]) -> String {
        let drafts = !tasks.isEmpty && tasks.allSatisfy { $0.machine?.state == "draft" }
        guard drafts else { return "\(tasks.count) selected" }
        return "\(tasks.count) \(tasks.count == 1 ? "draft" : "drafts") selected"
    }
}
