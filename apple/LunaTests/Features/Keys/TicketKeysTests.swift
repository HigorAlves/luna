import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The machine board's and the ticket page's keys, as the plan's table has them.
struct TicketKeysTests {
    private static func ticket(_ state: String, _ allowed: Set<String> = [], hold: String? = nil) -> BoardMachineFacts {
        let ids = ["start", "approve", "request_changes", "reject", "answer", "hold", "release", "abort", "resume", "rewatch", "raise", "merge", "unmerge", "archive", "delete",
                   "remove_worktree", "take_session", "end_session", "handoff"]
        return BoardMachineFacts(ticketId: "t", state: state, words: state, hold: hold, actions: ids.map { .init(id: $0, allowed: allowed.contains($0), reason: allowed.contains($0) ? nil : "not now") })
    }

    static let states: [TicketKeyFacts] = ["draft", "awaiting_setup", "awaiting_answers", "awaiting_approval", "awaiting_test_check", "awaiting_design", "awaiting_ship", "reviewing_memory",
                                           "escalated", "paused_rate_limit", "implementing", "pr_watch", "in_session", "closed"].flatMap { state in
        [true, false].flatMap { onBoard in
            [["start", "approve", "request_changes", "reject", "answer", "abort", "resume", "rewatch", "archive", "delete", "remove_worktree", "end_session", "handoff", "raise", "merge"], ["hold"], ["release", "unmerge"], []].map { allowed in
                TicketKeyFacts(ticket: ticket(state, Set(allowed), hold: allowed.isEmpty ? nil : "Paused"), onBoard: onBoard, gaps: allowed.count, hasRecord: true, hasPR: onBoard, hasIssue: true, hasJira: onBoard, hasRepo: false, hasRun: true)
            }
        }
    } + [TicketKeyFacts(ticket: ticket("awaiting_setup", ["approve", "request_changes"]), asksDedup: true), TicketKeyFacts(), TicketKeyFacts(ticket: ticket("draft", ["start"]), offline: "The machine isn't running")]

    private static let pages = states.flatMap { f in
        ["overview", "evidence"].map { TicketPageKeys.Facts(ticket: { var f = f; f.onBoard = false; return f }(), section: $0, hasRows: true, hasReferences: true, engines: true, merged: f.hasJira, hasEvidence: true) }
    }
    private static let boards = states.map { f in BoardKeySurface.Facts(ticket: { var f = f; f.onBoard = true; return f }(), isEmpty: f.ticket == nil, needsYou: f.gaps) }

    @Test func everyActionIsBoundAndNoStrokeMeansTwoThings() {
        #expect(KeyAudit.problems(TicketGateKeys.self, facts: Self.states) == [])
        #expect(KeyAudit.problems(TicketPageKeys.self, facts: Self.pages) == [])
        #expect(KeyAudit.problems(BoardKeySurface.self, facts: Self.boards) == [])
        #expect(KeyAudit.problems(BoardViewKeys.self, facts: [.init(), .init(machine: true, digest: true)]) == [])
    }

    private static func board(_ f: TicketKeyFacts) -> KeyTable {
        var f = f
        f.onBoard = true
        return KeyTable([BoardKeySurface.rows(.init(ticket: f, needsYou: 1), part: 0), TicketGateKeys.rows(f, part: 1), BoardViewKeys.rows(.init(machine: true, digest: true), part: 2), KeyShell.rows(.init(), part: 3)])
    }

    private static func page(_ f: TicketKeyFacts, section: String = "overview") -> KeyTable {
        var f = f
        f.onBoard = false
        return KeyTable([TicketPageKeys.rows(.init(ticket: f, section: section, hasRows: true, hasReferences: true, engines: true, hasEvidence: true), part: 0), TicketGateKeys.rows(f, part: 1), KeyShell.rows(.init(), part: 2)])
    }

    private func label(_ table: KeyTable, _ key: Character) -> String? {
        switch table.resolve(KeyInput(KeyStroke(key))) {
        case .run(let row): row.label
        case .off(let row, _): "off: " + row.label
        case .none, .inert: nil
        }
    }

    /// The glance beside the board: four keys, no digits and no movement; its gate is the page's, never the board's.
    @Test func theGlanceHasFourKeysAndTheGateOfThePage() {
        let facts = Self.states.map { f in var f = f; f.onBoard = false; return f }
        #expect(KeyAudit.problems(TicketGlanceKeys.self, facts: facts) == [])
        let gate = TicketKeyFacts(ticket: Self.ticket("awaiting_approval", ["approve", "request_changes", "reject"]), hasIssue: true)
        let table = TicketGlanceKeys.table(gate)
        #expect(label(table, "a") == "approve" && label(table, "c") == "comment" && label(table, "i") == "open the linked issue")
        #expect(table.resolve(KeyInput(KeyStroke("a"))) != .none)
        #expect(table.resolve(KeyInput(KeyStroke(.escape))) != .none)
        for key in "123456789hljk" { #expect(label(table, key) == nil, "\(key)") }
        #expect(TicketGlanceKeys.bindings.map(\.keys).sorted() == ["c", "enter", "esc", "i"])
        #expect(TicketGlanceKeys.route(.answer, live: false) == .page(.question))
        #expect(TicketGlanceKeys.route(.openGate, live: false) == .page(.review) && TicketGlanceKeys.route(.openExcuse, live: false) == .page(.review))
        #expect(TicketGlanceKeys.route(.run, live: false) == .page(.runs) && TicketGlanceKeys.route(.run, live: true) == .session)
        #expect(TicketGlanceKeys.route(.approve, live: false) == .verb)
    }

    /// A button says the first words of its key's label; offline, the buttons that would be on stay, off.
    @Test func theGlancesButtonsAreShortAndStayOfflineWithTheirReason() {
        let gate = TicketKeyFacts(ticket: Self.ticket("awaiting_approval", ["approve", "request_changes", "reject"]))
        let rows = TicketGlanceKeys.table(gate).rows.filter { $0.id.part == TicketGlanceKeys.gatePart && $0.group == .gate && $0.isOn }
        #expect(rows.map { TicketGlanceKeys.short($0) }.sorted() == ["Approve…", "Reject…", "Send back…"])
        var away = gate
        away.offline = "The Harness isn't running"
        let table = TicketGlanceKeys.table(away)
        #expect(table.rows.filter { $0.id.part == TicketGlanceKeys.gatePart }.allSatisfy { !$0.isOn })
        let kept = TicketGlanceKeys.wanted(gate)
        #expect(Set(rows.map(\.id)).isSubset(of: kept) && TicketGlanceKeys.wanted(away).isEmpty)
        let shown = TicketGateButtons.shown(table.rows, part: TicketGlanceKeys.gatePart, alsoOff: kept)
        #expect(Set(shown.map(\.id)) == Set(rows.map(\.id)) && shown.count == 3 && shown.allSatisfy { !$0.isOn && $0.reason == "The Harness isn't running" })
    }

    /// Intake's duplicate question is answered, never approved; on the board it opens the ticket as any gate.
    @Test func aDuplicateQuestionIsAnsweredNotApproved() {
        var f = TicketKeyFacts(ticket: Self.ticket("awaiting_setup", ["approve", "request_changes"]), asksDedup: true)
        #expect(label(Self.page(f), "a") == "say whether it's a duplicate" && label(Self.board(f), "a") == "open to approve")
        f.asksDedup = false
        #expect(label(Self.page(f), "a") == "approve")
    }

    /// Nothing is done with a stage's engine once each has started.
    @Test func theEngineKeyIsOffWhenEveryStageStarted() {
        #expect(EnginesPage.canPick([]) == false)
    }

    /// The plan's table, every key of it, on the surface in front.
    @Test func thePlansKeysAreAllThere() {
        let gate = TicketKeyFacts(ticket: Self.ticket("awaiting_approval", ["approve", "request_changes", "reject", "archive", "delete"]), gaps: 2, hasRecord: true, hasRepo: false)
        let board = Self.board(gate), page = Self.page(gate)
        for key in "anerNuATXwZCdJRoOft12345678!@vVFIDPB$KM/hjklG" { #expect(label(board, key) != nil, "board \(key)") }
        for pair in ["gg", "gs", "gr", "ga", "gt", "zc", "zo", "zz"] {
            #expect(board.resolve(KeyStroke(pair.first!), KeyInput(KeyStroke(pair.last!))) != .none, "\(pair)")
        }
        for key in "arNuATXwZCdRfSi123456789JEMUe" { #expect(label(page, key) != nil, "ticket \(key)") }
        let asked = TicketKeyFacts(ticket: Self.ticket("awaiting_answers", ["answer"]))
        #expect(label(Self.board(asked), "p") == "post the questions at the source" && label(Self.page(asked), "p") == "post the questions at the source")
        for key in "yn" { #expect(label(Self.page(gate, section: "evidence"), key) != nil) }
        #expect(label(page, "y") == nil, "only in Evidence")
    }

    /// Digits open the workbench's tabs that are there, h and l walk them round the end.
    @Test func digitsOpenOnlyTheTabsThatAreThere() {
        typealias Tab = TicketStory.Tab
        let tabs: [Tab] = [.overview, .plan, .runs]
        #expect(TicketPageKeys.tab(digit: 1, in: tabs) == .overview && TicketPageKeys.tab(digit: 3, in: tabs) == .runs)
        #expect(TicketPageKeys.tab(digit: 4, in: tabs) == nil && TicketPageKeys.tab(digit: 0, in: tabs) == nil && TicketPageKeys.tab(digit: 1, in: []) == nil)
        #expect(TicketPageKeys.step(1, from: .runs, in: tabs) == .overview && TicketPageKeys.step(-1, from: .overview, in: tabs) == .runs)
        #expect(TicketPageKeys.step(1, from: .changes, in: tabs) == .plan, "a tab the ticket has not is where the strip starts")
        #expect(TicketPageKeys.step(1, from: .overview, in: []) == nil)
    }

    /// j and k walk the story; space folds only where something folds; ↩ opens the item.
    @Test func theStoryKeysAreThere() {
        let page = Self.page(TicketKeyFacts(ticket: Self.ticket("implementing")))
        #expect(label(page, "j") == "next item" && label(page, "k") == "previous item" && label(page, "h") == "previous tab" && label(page, "l") == "next tab")
        var f = TicketPageKeys.Facts(ticket: TicketKeyFacts(ticket: Self.ticket("implementing")), hasRows: true)
        let rows = { TicketPageKeys.rows(f, part: 0) }
        #expect(rows().first { TicketPageKeys.action(of: $0.id) == .fold }?.isOn == false)
        f.foldable = true
        #expect(rows().first { TicketPageKeys.action(of: $0.id) == .fold }?.isOn == true && rows().first { TicketPageKeys.action(of: $0.id) == .open }?.isOn == true)
    }

    /// Scope beats view: J is Jira on the board and on the ticket page, which no longer moves by a line.
    @Test func aKeyIsItsSurfacesOwn() {
        let ship = TicketKeyFacts(ticket: Self.ticket("awaiting_ship", ["approve"]))
        #expect(label(Self.page(ship), "S") == "ship: approve it")
        #expect(label(Self.board(ship), "J") == "link a Jira issue" && label(Self.page(ship), "J") == "link a Jira issue")
        #expect(label(Self.board(ship), "a") == "open to approve" && label(Self.page(ship), "a") == "ship")
        #expect(label(Self.board(ship), "M") == "Compliance" && label(Self.page(ship), "M") == "off: close as a duplicate")
        #expect(label(Self.board(ship), "1") == "jump to that column" && label(Self.page(ship), "1") == "open that tab")
    }

    /// What ends, sends outside or deletes is answered by y alone.
    @Test func whatDestroysIsAnsweredByYAlone() {
        let risky: Set<TicketGateKeys.Action> = [.ship, .reject, .abort, .worktree, .delete, .unlinkJira, .endSession]
        #expect(Set(TicketGateKeys.bindings.filter { $0.risk == .destructive }.map(\.action)) == risky)
        #expect(TicketPageKeys.bindings.filter { $0.risk == .destructive }.map(\.action) == [.ship])
        // M only opens the palette on the ticket to name: the command it opens is the one that ends it, by y alone.
        #expect(PaletteCommand.duplicateOf("x").risk == .destructive)
    }

    @Test func awayTheKeysSayWhy() {
        let away = TicketKeyFacts(ticket: Self.ticket("draft", ["start", "delete"]), offline: "The machine isn't running")
        for key in "ad" {
            guard case .off(_, let why) = Self.board(away).resolve(KeyInput(KeyStroke(key))) else { Issue.record("\(key) is on"); continue }
            #expect(why == "The machine isn't running")
        }
        #expect(label(Self.board(away), "j") == "next ticket", "reading still works")
    }

    @Test func theMachinesReasonIsTheKeysReason() {
        guard case .off(_, let why) = Self.board(TicketKeyFacts(ticket: Self.ticket("implementing"))).resolve(KeyInput(KeyStroke("X"))) else { Issue.record("on"); return }
        #expect(why == "not now")
    }

    @MainActor @Test func returnOpensTheTicketAndIsOffWithNoTicket() {
        let on = BoardKeySurface.Facts(ticket: TicketKeyFacts(ticket: BoardMachineFacts(ticketId: "t", state: "draft", words: "d"), onBoard: true))
        for (facts, wanted) in [(on, true), (BoardKeySurface.Facts(), false)] {
            let rows = KeySource([.surface(BoardKeySurface.self, facts: { facts }, run: { _, _ in })]).table.rows
            let open = rows.first { BoardKeySurface.action(of: $0.id) == .open }
            #expect(open?.isOn == wanted && open?.keycap == "↩")
        }
    }

    @MainActor @Test func escClosesTheTicketAndTheTicketsOwnKeysBackOut() {
        let rows = KeySource([.surface(TicketPageKeys.self, facts: { TicketPageKeys.Facts() }, run: { _, _ in })]).table.rows
        #expect(rows.contains { TicketPageKeys.action(of: $0.id) == .close && $0.keycap == "esc" && $0.isOn })
    }
}
