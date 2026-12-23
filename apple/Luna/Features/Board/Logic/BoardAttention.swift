import Foundation

/// The study's "Needs a look" (`attnOf`): each fact once on a ticket. Pure.
enum BoardAttention {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case onYou, failing, stopped, held, over, ready          // this order is the strip's order

        enum Tone: Sendable { case warn, bad, good }

        var title: String {
            switch self {
            case .onYou: "On you"
            case .failing: "Failing"
            case .stopped: "Stopped"
            case .held: "Held"
            case .over: "Over the clock"
            case .ready: "Ready to merge"
            }
        }

        var tone: Tone {
            switch self {
            case .onYou: .warn
            case .ready: .good
            default: .bad
            }
        }
    }

    /// A done ticket, or one that is not the machine's, has none. A stop or a hold
    /// says itself, so it never also reads "On you".
    static func kinds(_ task: BoardTask) -> Set<Kind> {
        guard !task.isDone, let m = task.machine else { return [] }
        var out: Set<Kind> = []
        if m.waitingOnYou && !m.isStopped && m.hold == nil { out.insert(.onYou) }
        if task.checksFail { out.insert(.failing) }
        if m.isStopped { out.insert(.stopped) }
        if m.hold != nil { out.insert(.held) }
        if m.clocks.contains(where: { $0.overdue }) { out.insert(.over) }
        if task.readyToMerge { out.insert(.ready) }
        return out
    }

    struct Count: Equatable, Identifiable, Sendable {
        let kind: Kind
        let count: Int
        var id: Kind { kind }
    }

    /// The kinds with a count above zero, in `Kind`'s order. Done tickets are not counted.
    static func counts(_ tasks: [BoardTask]) -> [Count] {
        var n: [Kind: Int] = [:]
        for t in tasks { for k in kinds(t) { n[k, default: 0] += 1 } }
        return Kind.allCases.compactMap { k in n[k].map { Count(kind: k, count: $0) } }
    }
}
