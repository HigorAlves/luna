import Foundation
import Testing
@testable import LunaMachine

/// A ticket's stack parent on the wire, and the stack read from the tickets the machine sent.
struct TicketStackTests {
    private func ticket(_ id: String, base parent: String? = nil, branch: String = "luna/58-audit", pending: Bool = false) -> MachineTicket {
        var changes: [String: WireValue] = ["id": .string(id)]
        if let parent {
            var base: [String: WireValue] = ["card": .string(parent), "branch": .string(branch)]
            if pending { base["pending"] = true }
            changes["base"] = .object(base)
        }
        return TicketFixture.ticket(changes)
    }

    private func book(_ tickets: MachineTicket...) -> [String: MachineTicket] { Dictionary(uniqueKeysWithValues: tickets.map { ($0.id, $0) }) }

    @Test func aBaseIsDecoded() {
        let t = ticket("t-59", base: "t-58", pending: true)
        #expect(t.card.base == TicketCard.Base(card: "t-58", branch: "luna/58-audit", pending: true))
    }

    @Test func aBaseWithoutPendingIsNotPending() {
        #expect(ticket("t-59", base: "t-58").card.base?.pending == false)
    }

    @Test func noBaseIsNil() {
        #expect(ticket("t-58").card.base == nil)
    }

    @Test func aMalformedBaseLeavesTheTicketReadable() {
        let t = TicketFixture.ticket(["id": "t-59", "base": ["branch": "luna/58-audit"]])
        #expect(t.card.base == nil && t.id == "t-59")
        let text = TicketFixture.ticket(["id": "t-60", "base": "t-58"])
        #expect(text.card.base == nil && text.title == "Resume sessions")
    }

    @Test func anUnstackedTicketWithNoChildrenHasNoStack() {
        let a = ticket("t-58")
        #expect(TicketStack.of(a, in: book(a)) == nil)
    }

    @Test func aChainOfThreeGivesEachItsPlace() throws {
        let a = ticket("t-58"), b = ticket("t-59", base: "t-58"), c = ticket("t-60", base: "t-59")
        let all = book(a, b, c)
        for (t, place) in [(a, 1), (b, 2), (c, 3)] {
            let stack = try #require(TicketStack.of(t, in: all))
            #expect(stack.chain == ["t-58", "t-59", "t-60"])
            #expect(stack.place == place && stack.count == 3)
        }
    }

    @Test func theParentAndTheChildrenAreFound() throws {
        let a = ticket("t-58"), b = ticket("t-59", base: "t-58", pending: true), c = ticket("t-60", base: "t-58")
        let root = try #require(TicketStack.of(a, in: book(a, b, c)))
        #expect(root.parent == nil && root.parentID == nil)
        #expect(root.children.map(\.id) == ["t-59", "t-60"])
        #expect(root.pending == false)
        let child = try #require(TicketStack.of(b, in: book(a, b, c)))
        #expect(child.parent?.id == "t-58" && child.parentID == "t-58" && child.children.isEmpty)
        #expect(child.pending, "pending is this ticket's own base")
    }

    @Test func aParentThatIsNotLoadedKeepsItsId() throws {
        let b = ticket("t-59", base: "t-58")
        let stack = try #require(TicketStack.of(b, in: book(b)))
        #expect(stack.parent == nil && stack.parentID == "t-58")
        #expect(stack.chain == ["t-58", "t-59"] && stack.place == 2 && stack.count == 2)
    }

    @Test func aCycleEnds() throws {
        let a = ticket("t-58", base: "t-59"), b = ticket("t-59", base: "t-58")
        let stack = try #require(TicketStack.of(a, in: book(a, b)))
        #expect(stack.count == 2 && Set(stack.chain) == ["t-58", "t-59"])
        let own = ticket("t-61", base: "t-61")
        #expect(TicketStack.of(own, in: book(own))?.chain == ["t-61"])
    }
}
