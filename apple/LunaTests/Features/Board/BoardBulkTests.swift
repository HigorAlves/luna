import Foundation
import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// The bulk bar offers only what the machine allows for every selected card; the store's verbs are one change each.
@MainActor
struct BoardBulkTests {
    private func draft(_ n: Int, start: Bool = true, toDone: Bool = true) -> BoardTask {
        var t = BoardTask(number: n, title: "Task \(n)", columnId: BoardStage.intake.rawValue, order: Double(n))
        var m = BoardMachineFacts(ticketId: "t\(n)", state: "draft", words: "draft")
        m.actions = [.init(id: "start", allowed: start, reason: start ? nil : "It has started.")]
        m.moves = [.init(to: .done, allowed: toDone, reason: toDone ? nil : "It can't end now.", confirm: toDone ? "This cancels the ticket." : nil)]
        t.machine = m
        return t
    }

    private func running(_ n: Int) -> BoardTask {
        var t = draft(n, start: false, toDone: false)
        t.columnId = BoardStage.build.rawValue
        t.machine?.state = "building"
        t.machine?.words = "building"
        return t
    }

    private func board(_ tasks: [BoardTask], readOnly: String? = nil) -> Board {
        var b = Board()
        b.tasks = tasks
        b.machine = BoardMachineState(readOnly: readOnly)
        return b
    }

    private func make() -> BoardStore { BoardStore(folders: ProjectFolders(defaults: nil)) }

    // MARK: - verbs

    @Test func threeDraftsOfferEveryVerb() {
        let tasks = (1...3).map { draft($0) }
        #expect(BoardBulk.verbs(tasks, board: board(tasks)) == [.start, .priority, .labels, .cancel])
    }

    @Test func aRunningTicketAmongThemTakesStartAway() {
        let tasks = [draft(1), draft(2), running(3)]
        #expect(BoardBulk.verbs(tasks, board: board(tasks)) == [.priority, .labels], "a running ticket cannot start, and the machine refuses its end")
    }

    @Test func aTicketThatCannotEndTakesCancelAway() {
        let tasks = [draft(1), draft(2, toDone: false)]
        #expect(BoardBulk.verbs(tasks, board: board(tasks)) == [.start, .priority, .labels])
    }

    @Test func readOnlyAndEmptyOfferNothing() {
        let tasks = [draft(1)]
        #expect(BoardBulk.verbs(tasks, board: board(tasks, readOnly: "The Harness isn't running.")).isEmpty)
        #expect(BoardBulk.verbs([], board: board([])).isEmpty)
    }

    @Test func aDoneTicketOffersNothing() {
        var done = draft(1)
        done.completedAt = Date()
        #expect(BoardBulk.verbs([done], board: board([done])).isEmpty)
        #expect(BoardBulk.verbs([draft(2), done], board: board([draft(2), done])).isEmpty)
    }

    @Test func aCardTheMachineDoesNotHaveOffersNothing() {
        let plain = BoardTask(number: 1, title: "Plain", columnId: BoardStage.intake.rawValue, order: 1)
        #expect(BoardBulk.verbs([plain], board: board([plain])).isEmpty)
    }

    // MARK: - title

    @Test func theTitleSaysDraftsOnlyForDrafts() {
        #expect(BoardBulk.title((1...3).map { draft($0) }) == "3 drafts selected")
        #expect(BoardBulk.title([draft(1)]) == "1 draft selected")
        #expect(BoardBulk.title([draft(1), draft(2), running(3)]) == "3 selected")
        #expect(BoardBulk.title([]) == "0 selected")
    }

    // MARK: - the store's verbs

    @Test func aPriorityIsOneChangeForEveryCard() {
        let store = make()
        let a = store.addTask(title: "A"), b = store.addTask(title: "B"), c = store.addTask(title: "C")
        store.setPriority(.urgent, of: [a.id, b.id])
        #expect(store.task(a.id)?.priority == .urgent && store.task(b.id)?.priority == .urgent)
        #expect(store.task(c.id)?.priority == BoardPriority.none)
    }

    @Test func aLabelGoesOnAndOffEveryCardAndANewNameIsMadeFirst() {
        let store = make()
        let a = store.addTask(title: "A", labels: ["old"]), b = store.addTask(title: "B")
        store.setLabel("fresh", on: true, of: [a.id, b.id])
        #expect(store.board.labels.map(\.name) == ["fresh"])
        #expect(store.task(a.id)?.labels == ["old", "fresh"] && store.task(b.id)?.labels == ["fresh"])
        store.setLabel("FRESH", on: true, of: [a.id])
        #expect(store.task(a.id)?.labels == ["old", "fresh"], "a name that differs in case is the same label")
        store.setLabel("fresh", on: false, of: [a.id, b.id])
        #expect(store.task(a.id)?.labels == ["old"] && store.task(b.id)?.labels.isEmpty == true)
        #expect(store.board.labels.map(\.name) == ["fresh"], "taking it off does not delete the label")
    }

    @Test func saveToViewKeepsTheOptionsOnTheBoardOrOnTheSavedView() {
        let store = make()
        store.saveView(named: "Hooks", filter: BoardLogic.Filter())
        var options = BoardViewOptions()
        options.layout = .list
        store.saveViewOptions(options, to: "Hooks")
        #expect(store.board.savedViews[0].options == options && store.board.view.layout == .board)
        var other = BoardViewOptions()
        other.groupBy = .project
        store.saveViewOptions(other, to: nil)
        #expect(store.board.view == other && store.board.savedViews[0].options == options)
        store.saveViewOptions(options, to: "Not saved")
        #expect(store.board.view == options, "a name with no saved view is a built-in one: the board's")
    }

    @Test func noMachineMeansEveryBatchVerbIsRefused() {
        let store = make()
        let a = store.addTask(title: "A")
        #expect(!store.placeAll([a.id], to: .triage) && store.refusal?.why == "Connect a Harness to use the board.")
        store.startAll([a.id])
        #expect(store.refusal?.why == "Connect a Harness to use the board.")
    }
}
