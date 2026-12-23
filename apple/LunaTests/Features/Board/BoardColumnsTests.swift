import Testing
import Foundation
@testable import Luna

/// Which stages fold, how wide the open ones are, what a drop says.
struct BoardColumnsTests {
    @Test func theWidthIsAnEqualShareBetweenTheLeastAndTheMost() {
        #expect(BoardColumns.width(available: 1220, open: 6, rails: 2, size: .standard) == 178, "the study at 1440 pt with the 220 pt sidebar")
        #expect(BoardColumns.width(available: 1220, open: 1, rails: 7, size: .standard) == 360)
        #expect(BoardColumns.width(available: 900, open: 8, rails: 0, size: .detailed) == 228)
        #expect(BoardColumns.width(available: 900, open: 8, rails: 0, size: .compact) == 168)
        #expect(BoardColumns.width(available: 900, open: 0, rails: 8, size: .standard) == BoardColumns.minWidth(.standard))
    }

    @Test func aStageFoldsByTheStudysRules() {
        func folded(_ count: Int, collapsed: Set<BoardStage> = [], opened: Set<BoardStage> = [],
                    empty: BoardViewOptions.EmptyStages = .fold, reading: Bool = false) -> Bool {
            BoardColumns.folded(.build, count: count, collapsed: collapsed, opened: opened, empty: empty, reading: reading)
        }
        #expect(folded(0))
        #expect(!folded(0, empty: .show))
        #expect(!folded(0, reading: true))
        #expect(!folded(0, opened: [.build]), "opened beats empty")
        #expect(folded(3, collapsed: [.build]), "collapsed beats count")
        #expect(BoardColumns.folded(.done, count: 4, collapsed: [.done], opened: [], empty: .fold, reading: false))
        #expect(!BoardColumns.folded(.done, count: 4, collapsed: [], opened: [.done], empty: .fold, reading: false))
    }

    private func draft(_ moves: [BoardMachineFacts.Move]) -> BoardTask {
        var t = BoardTask(number: 1, title: "Task", columnId: BoardStage.intake.rawValue, order: 1)
        var f = BoardMachineFacts(ticketId: "t", state: "draft", words: "draft")
        f.moves = moves
        t.machine = f
        return t
    }

    @Test func aDropSaysWhatItWillDo() {
        var board = Board()
        board.machine = BoardMachineState()
        let t = draft([.init(to: .triage, allowed: true),
                       .init(to: .done, allowed: true, confirm: "This cancels the ticket."),
                       .init(to: .build, allowed: false, reason: "Moves happen in Intake only. A stage is running.")])
        #expect(BoardColumns.drop(t, on: .triage, in: board) == .init(kind: .takes, words: "Start it"))
        #expect(BoardColumns.drop(t, on: .done, in: board) == .init(kind: .asks, words: "Cancel it · asks first"))
        #expect(BoardColumns.drop(t, on: .build, in: board) == .init(kind: .refuses, words: "Moves happen in Intake only. A stage is running."))
        #expect(BoardColumns.drop(t, on: .intake, in: board) == nil)
        board.machine = BoardMachineState(readOnly: "The Luna machine isn't running.")
        #expect(BoardColumns.drop(t, on: .triage, in: board) == .init(kind: .refuses, words: "The Luna machine isn't running."))
    }

    @Test func anotherMoveTakesOrAsksInItsOwnWords() {
        var board = Board()
        board.machine = BoardMachineState()
        let t = draft([.init(to: .plan, allowed: true), .init(to: .ship, allowed: true, confirm: "Sure?")])
        #expect(BoardColumns.drop(t, on: .plan, in: board) == .init(kind: .takes, words: "Move it here"))
        #expect(BoardColumns.drop(t, on: .ship, in: board) == .init(kind: .asks, words: "Move it · asks first"))
    }
}
