import Foundation

/// The stack a ticket is in: the tickets built one on another, read from `TicketCard.base`.
public struct TicketStack: Equatable, Sendable {
    /// The parent when it is loaded.
    public let parent: MachineTicket?
    /// The parent's id, also when the parent is not loaded.
    public let parentID: String?
    /// The tickets stacked directly on this one, by id.
    public let children: [MachineTicket]
    /// The ids from the root to the leaf. A parent that is not loaded is the root.
    public let chain: [String]
    /// This ticket's place in the chain, from 1.
    public let place: Int
    public var count: Int { chain.count }
    /// This ticket's own base is still to be rebased onto its parent.
    public let pending: Bool

    /// Nil when the ticket has no parent and no children.
    public static func of(_ ticket: MachineTicket, in tickets: [String: MachineTicket]) -> TicketStack? {
        let parentID = ticket.card.base?.card
        let children = tickets.values.filter { $0.card.base?.card == ticket.id && $0.id != ticket.id }.sorted { $0.id < $1.id }
        guard parentID != nil || !children.isEmpty else { return nil }

        // Each walk keeps the ids it saw, so a cycle ends it.
        var seen: Set<String> = [ticket.id]
        var up: [String] = []
        var next = parentID
        while let id = next, seen.insert(id).inserted {
            up.append(id)
            next = tickets[id]?.card.base?.card
        }
        var down: [String] = []
        var below = children
        while below.count == 1, let only = below.first, seen.insert(only.id).inserted {
            down.append(only.id)
            below = tickets.values.filter { $0.card.base?.card == only.id }
        }
        let chain = up.reversed() + [ticket.id] + down
        return TicketStack(parent: parentID.flatMap { tickets[$0] }, parentID: parentID, children: children, chain: chain, place: up.count + 1, pending: ticket.card.base?.pending ?? false)
    }
}
