import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The window's Inbox keys on the registry: one set over every kind, the ticket's under it.
struct InboxListKeysTests {
    private static let yes = BoardMachineFacts.Action(id: "approve", allowed: true)
    private static let sendsBack = BoardMachineFacts.Action(id: "request_changes", allowed: true)

    private static func ticket(_ state: String, gaps: Int = 0) -> TicketKeyFacts {
        TicketKeyFacts(ticket: BoardMachineFacts(ticketId: "t", state: state, words: state, actions: [yes, sendsBack]), gaps: gaps, hasRun: true, inInbox: true)
    }

    private static let facts: [InboxListKeys.Facts] = {
        var out: [InboxListKeys.Facts] = []
        for pick in [InboxListKeys.Facts.Pick.none, .local, .ticket, .machine, .marked] {
            for inFeed in [false, true] {
                for offline in [nil, "the machine is away"] as [String?] {
                    for options in [0, 3] {
                        out.append(.init(pick: pick, first: pick == .none ? nil : "allow once", firstOff: offline, approval: pick == .local, options: options,
                                         snoozed: pick == .marked, hasRows: pick != .none, together: options, offline: offline, canUndo: inFeed,
                                         inFeed: inFeed, hasUnseen: offline == nil))
                    }
                }
            }
        }
        // Together and skip the rules share x A: they are never on for one pick.
        out.append(.init(pick: .ticket, hasRows: true, excuses: true))
        out.append(.init(pick: .ticket, hasRows: true, skipsRules: true))
        return out
    }()

    @Test func theTableHolds() {
        #expect(KeyAudit.problems(InboxListKeys.self, facts: Self.facts) == [])
        #expect(KeyAudit.problems(TicketGateKeys.self, facts: TicketKeysTests.states.map { var f = $0; f.inInbox = true; return f }) == [])
        for f in Self.facts {
            #expect(KeyAudit.problems(composed: [InboxListKeys.live(f), TicketGateKeys.rows(Self.ticket("awaiting_approval"), part: 1), KeyShell.rows(.init(), part: 2)]) == [])
        }
    }

    private func table(_ f: InboxListKeys.Facts, _ t: TicketKeyFacts? = nil) -> KeyTable {
        var parts = [InboxListKeys.live(f)]
        if let t { parts.append(TicketGateKeys.rows(t, part: 1)) }
        parts.append(KeyShell.rows(.init(), part: 2))
        return KeyTable(parts)
    }

    private func press(_ key: String, _ f: InboxListKeys.Facts, _ t: TicketKeyFacts? = nil) -> KeyMatch {
        table(f, t).resolve(KeyInput(KeySequence.parse(key)!.first!.stroke))
    }

    private func label(_ key: String, _ f: InboxListKeys.Facts, _ t: TicketKeyFacts? = nil) -> String? {
        if case .run(let row) = press(key, f, t) { row.label } else { nil }
    }

    private func why(_ key: String, _ f: InboxListKeys.Facts, _ t: TicketKeyFacts? = nil) -> String? {
        if case .off(_, let why) = press(key, f, t) { why } else { nil }
    }

    @Test func aIsTheFirstVerbForARequestAndTheTicketsOwnForATicket() {
        let local = InboxListKeys.Facts(pick: .local, first: "allow once", hasRows: true)
        #expect(label("a", local) == "the item's first verb")
        #expect(why("a", .init(pick: .local, first: "allow once", firstOff: "gone", hasRows: true)) == "gone")
        let t = Self.ticket("awaiting_approval")
        #expect(label("a", .init(pick: .ticket, hasRows: true), t) == "approve")
    }

    @Test func rIsDenyOnlyOnACommandToAllow() {
        #expect(label("r", .init(pick: .local, first: "allow once", approval: true, hasRows: true)) == "deny, with a note")
        #expect(press("r", .init(pick: .local, first: "answer", hasRows: true)) == .none)
        #expect(label("r", .init(pick: .ticket, hasRows: true), Self.ticket("awaiting_approval")) == "send back, with a note")
    }

    @Test func uAndAOfTheTicketAreInTheMenuOnly() {
        let t = Self.ticket("awaiting_approval", gaps: 1)
        let f = InboxListKeys.Facts(pick: .ticket, hasRows: true, excuses: true)
        #expect(press("u", f, t) == .none)
        #expect(table(f, t).menuRow(for: KeyStroke("u"))?.label == "approve, excusing criteria")
        var memory = Self.ticket("reviewing_memory")
        memory.inInbox = true
        let m = InboxListKeys.Facts(pick: .ticket, hasRows: true, skipsRules: true)
        #expect(table(m, memory).menuRow(for: KeyStroke("A"))?.label == "approve, skip the rules")
        memory.inInbox = false
        #expect(TicketGateKeys.rows(memory).contains { $0.label == "approve, skip the rules" && $0.isOn })
    }

    @Test func aCapitalAIsApproveTogether() {
        let f = InboxListKeys.Facts(pick: .ticket, hasRows: true, together: 3)
        #expect(label("A", f, Self.ticket("reviewing_memory")) == "approve together…")
        #expect(why("A", .init(pick: .machine, hasRows: true)) == "nothing here is approved with others")
        #expect(why("A", .init(pick: .machine, hasRows: true, together: 2, offline: "away")) == "away")
    }

    @Test func theDigitsAreTheViewsUnlessAQuestionTakesThem() {
        #expect(InboxListKeys.views.first == .needsYou && InboxListKeys.views.last == .group(.pulls))
        let f = InboxListKeys.Facts(pick: .machine, hasRows: true)
        #expect(label("1", f) == "that view, in the sidebar's order" && label("9", f) == "that view, in the sidebar's order")
        let q = InboxListKeys.Facts(pick: .local, first: "answer", options: 3, hasRows: true)
        #expect(label("1", q) == "pick an option" && label("4", q) == "pick an option")
        #expect(press("9", q) == .none || label("9", q) == nil)
    }

    @Test func eIsDoneInAListAndMarkSeenInWhatChanged() {
        #expect(label("e", .init(pick: .machine, hasRows: true)) == "done, until it changes")
        #expect(why("e", .init(pick: .local, hasRows: true)) == "a request is answered, not put off")
        #expect(why("e", .init(pick: .none)) == "nothing is picked")
        #expect(why("e", .init(pick: .none, inFeed: true)) == "nothing new")
        #expect(label("e", .init(pick: .none, inFeed: true, hasUnseen: true)) == "mark all seen")
    }

    @Test func undoWakeAndTheKeysThatAreGone() {
        #expect(why("cmd+z", .init()) == "nothing was just done")
        #expect(label("cmd+z", .init(canUndo: true)) == "take back the last done or snooze")
        let snoozed = InboxListKeys.Facts(pick: .marked, snoozed: true, hasRows: true)
        #expect(table(snoozed).menuRow(for: KeyStroke("n"))?.label == "wake it now")
        #expect(table(.init(pick: .machine, hasRows: true)).menuRow(for: KeyStroke("n")) == nil)
        for gone in ["S", "m"] { #expect(press(gone, .init(pick: .machine, hasRows: true)) == .none, "\(gone)") }
    }
}
