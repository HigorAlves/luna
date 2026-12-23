import Testing
import Foundation
@testable import Luna

/// The study's "Needs a look": each fact once on a ticket, its counts,
/// the look as a filter token, and every hidden card's reason.
struct BoardAttentionTests {
    private func task(_ n: Int, state: String = "building", _ edit: (inout BoardMachineFacts) -> Void = { _ in }) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: BoardStage.build.rawValue, order: Double(n))
        var m = BoardMachineFacts(ticketId: "t\(n)", state: state, words: state)
        edit(&m)
        t.machine = m
        return t
    }

    private func pr(_ checks: BoardPullRequest.Checks) -> BoardPullRequest {
        BoardPullRequest(number: 1, url: URL(string: "https://example.com/pull/1")!, state: .open, checks: checks, additions: 1, deletions: 1)
    }

    private func done(_ t: BoardTask) -> BoardTask { var d = t; d.completedAt = Date(); return d }

    // MARK: - kinds

    @Test func aPlanGateIsOnYou() {
        #expect(BoardAttention.kinds(task(1, state: "awaiting_approval") { $0.waitingOnYou = true }) == [.onYou])
    }

    @Test func aStopSaysItselfNotOnYou() {
        #expect(BoardAttention.kinds(task(1, state: "escalated") { $0.waitingOnYou = true }) == [.stopped])
    }

    @Test func aHoldSaysItselfNotOnYou() {
        #expect(BoardAttention.kinds(task(1) { $0.waitingOnYou = true; $0.hold = "Paused: $8.40 of its $8.00" }) == [.held])
    }

    @Test func aFailedCheckOrAFailingPullRequestFails() {
        #expect(BoardAttention.kinds(task(1) { $0.failedCheck = "lint" }) == [.failing])
        var t = task(2)
        t.pullRequest = pr(.failing)
        #expect(BoardAttention.kinds(t) == [.failing])
    }

    @Test func aWatchThatSaysReadyIsReadyToMerge() {
        #expect(BoardAttention.kinds(task(1, state: "pr_watch") { $0.shipWait = .init(ready: true, why: "") }) == [.ready])
    }

    @Test func anOverdueClockIsOver() {
        let late = BoardMachineFacts.Clock(kind: .gate, since: Date(), limit: 60, warn: true, overdue: true)
        #expect(BoardAttention.kinds(task(1) { $0.clocks = [late] }).contains(.over))
        let fine = BoardMachineFacts.Clock(kind: .gate, since: Date(), limit: 60, warn: false, overdue: false)
        #expect(BoardAttention.kinds(task(2) { $0.clocks = [fine] }).isEmpty)
    }

    @Test func doneOrNotTheMachinesHasNone() {
        #expect(BoardAttention.kinds(done(task(1, state: "awaiting_approval") { $0.waitingOnYou = true })).isEmpty)
        #expect(BoardAttention.kinds(BoardTask(number: 2, title: "Plain", columnId: BoardStage.intake.rawValue, order: 2)).isEmpty)
    }

    // MARK: - counts

    @Test func countsKeepKindOrderAndLeaveZerosOut() {
        let tasks = [
            task(1, state: "pr_watch") { $0.shipWait = .init(ready: true, why: "") },
            task(2, state: "awaiting_approval") { $0.waitingOnYou = true },
            task(3, state: "awaiting_approval") { $0.waitingOnYou = true },
            done(task(4, state: "awaiting_approval") { $0.waitingOnYou = true }),
        ]
        #expect(BoardAttention.counts(tasks) == [.init(kind: .onYou, count: 2), .init(kind: .ready, count: 1)])
        #expect(BoardAttention.counts([]).isEmpty)
    }

    @Test func titlesAndTones() {
        #expect(BoardAttention.Kind.over.title == "Over the clock")
        #expect(BoardAttention.Kind.onYou.tone == .warn)
        #expect(BoardAttention.Kind.ready.tone == .good)
        #expect(BoardAttention.Kind.failing.tone == .bad)
    }

    // MARK: - the look as a token

    @Test func aLookIsATokenThatNarrows() throws {
        let a = task(1) { $0.failedCheck = "lint" }, b = task(2)
        var board = Board(); board.tasks = [a, b]
        var f = BoardLogic.Filter()
        #expect(BoardLogic.filtered([a, b], board: board, filter: f).count == 2)
        f.look = .failing
        #expect(BoardLogic.filtered([a, b], board: board, filter: f).map(\.number) == [1])
        #expect(f.activeCount == 1)
        #expect(!f.isEmpty)
        #expect(f.unlooked.look == nil)
        #expect(f.cleared.look == nil)
        f.query = "x"
        #expect(f.unlooked.query == "x")

        let ok = try JSONDecoder().decode(BoardLogic.Filter.self, from: Data(#"{"look":"failing"}"#.utf8))
        #expect(ok.look == .failing)
        let unknown = try JSONDecoder().decode(BoardLogic.Filter.self, from: Data(#"{"look":"nope"}"#.utf8))
        #expect(unknown.look == nil)
        let old = try JSONDecoder().decode(BoardLogic.Filter.self, from: Data(#"{"query":"q"}"#.utf8))
        #expect(old.look == nil && old.query == "q")
        let round = try JSONDecoder().decode(BoardLogic.Filter.self, from: JSONEncoder().encode(ok))
        #expect(round == ok)
    }

    // MARK: - open, summary, hidden

    private let quarry = BoardProject(name: "quarry", hue: 0)

    private func boardWithPaused() -> Board {
        var paused = quarry; paused.paused = true
        var a = BoardTask(number: 1, title: "A", columnId: BoardStage.build.rawValue, order: 1); a.projectId = paused.id
        var b = BoardTask(number: 2, title: "B", columnId: BoardStage.build.rawValue, order: 2); b.projectId = paused.id
        let c = BoardTask(number: 3, title: "C", columnId: BoardStage.build.rawValue, order: 3)
        var d = BoardTask(number: 4, title: "D", columnId: BoardStage.done.rawValue, order: 4); d.completedAt = Date()
        var board = Board()
        board.projects = [paused]
        board.tasks = [a, b, c, d]
        return board
    }

    @Test func openLeavesOutPausedAndDone() {
        let board = boardWithPaused()
        #expect(BoardLogic.open(board, filter: .init()).map(\.number) == [3])
        var f = BoardLogic.Filter(); f.projects = [quarry.id]
        #expect(BoardLogic.open(board, filter: f).map(\.number) == [1, 2, 3])
    }

    @Test func summaryLeavesZerosOut() {
        #expect(BoardLogic.summary(open: 18, working: 4, onYou: 2) == "18 open · 4 working · 2 on you")
        #expect(BoardLogic.summary(open: 3, working: 0, onYou: 0) == "3 open")
        #expect(BoardLogic.summary(open: 0, working: 0, onYou: 0) == "0 open")
    }

    @Test func aPausedProjectIsSaidUntilPicked() {
        let board = boardWithPaused()
        let hidden = BoardLogic.hidden(board, filter: .init(), shownOpen: 1)
        #expect(hidden == [.paused(names: ["quarry"], open: 2)])
        #expect(BoardLogic.words(hidden[0]) == "quarry is paused: its 2 open tickets are left out")
        #expect(BoardLogic.words(.paused(names: ["quarry"], open: 1)) == "quarry is paused: its 1 open ticket is left out")
        var f = BoardLogic.Filter(); f.projects = [quarry.id]
        #expect(BoardLogic.hidden(board, filter: f, shownOpen: 3).isEmpty)
    }

    /// Ten paused projects take one line, not ten.
    @Test func manyPausedProjectsAreOneReason() {
        var board = Board()
        let names = (1...10).map { "repo-\($0)" }
        for (i, name) in names.enumerated() {
            var p = BoardProject(name: name, hue: 0); p.paused = true
            board.projects.append(p)
            var t = BoardTask(number: i + 1, title: "T\(i)", columnId: BoardStage.intake.rawValue, order: Double(i))
            t.projectId = p.id
            board.tasks.append(t)
        }
        let hidden = BoardLogic.hidden(board, filter: .init(), shownOpen: 0)
        #expect(hidden == [.paused(names: names, open: 10)])
        #expect(BoardLogic.words(hidden[0]) == "10 projects are paused: their 10 open tickets are left out")
        #expect(BoardLogic.words(.paused(names: ["quarry", "relay"], open: 14)) == "quarry and relay are paused: their 14 open tickets are left out")
    }

    @Test func aNarrowedFilterSaysHowManyShow() {
        var board = boardWithPaused()
        board.projects[0].paused = false
        let hidden = BoardLogic.hidden(board, filter: .init(), shownOpen: 1)
        #expect(hidden == [.narrowed(shown: 1, of: 3)])
        #expect(BoardLogic.words(hidden[0]) == "Showing 1 of 3 open")
        #expect(BoardLogic.hidden(board, filter: .init(), shownOpen: 3).isEmpty)
    }

    @Test func anArchivedPausedProjectIsNotSaid() {
        var board = boardWithPaused()
        board.projects[0].archived = true
        #expect(BoardLogic.hidden(board, filter: .init(), shownOpen: 1).isEmpty)
    }

    // MARK: - isReading

    @Test func readingMeansSetUpNeverReadAndEmpty() {
        var board = Board()
        #expect(!BoardLogic.isReading(board), "no machine")
        board.machine = BoardMachineState(setUp: true, readAt: nil)
        #expect(BoardLogic.isReading(board))
        board.machine?.readAt = Date()
        #expect(!BoardLogic.isReading(board))
        board.machine?.readAt = nil
        board.tasks = [BoardTask(number: 1, title: "A", columnId: BoardStage.intake.rawValue, order: 1)]
        #expect(!BoardLogic.isReading(board))
        board.tasks = []
        board.machine?.setUp = false
        #expect(!BoardLogic.isReading(board))
    }
}
