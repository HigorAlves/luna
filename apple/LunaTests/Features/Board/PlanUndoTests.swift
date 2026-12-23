import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaDesign

/// Every plan change keeps one Undo, with the words its toast says.
@MainActor
struct PlanUndoTests {
    private func make() -> BoardStore {
        BoardStore(folders: ProjectFolders(defaults: nil), now: { Date(timeIntervalSince1970: 1_760_000_000) })
    }

    @Test func aDropMakesOneUndoWithItsWords() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-09", estimate: 25)
        store.planChange([t.id], words: "Moved A to 10 Oct") { store.schedule(t.id, on: "2025-10-10") }
        #expect(store.task(t.id)?.day == "2025-10-10")
        #expect(store.planUndo?.words == "Moved A to 10 Oct" && store.planUndoCount == 1)
        #expect(store.planUndo?.tasks[t.id]?.day == "2025-10-09")
    }

    @Test func aMoveMakesOneUndo() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-09")
        store.planChange([t.id], words: "Moved A") { store.moveOn(t.id, to: "2025-10-10") }
        #expect(store.planUndo?.words == "Moved A" && store.planUndoCount == 1)
        #expect(store.undoPlanChange() && store.task(t.id)?.day == "2025-10-09")
    }

    @Test func anEstimateMakesOneUndo() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-09", estimate: 25)
        store.planChange([t.id], words: "Estimated A") { store.setEstimates([.init(taskId: t.id, minutes: 90, label: "deep")]) }
        #expect(store.task(t.id)?.estimateMinutes == 90 && store.task(t.id)?.labels == [])
        #expect(store.planUndo?.words == "Estimated A")
        #expect(store.undoPlanChange() && store.task(t.id)?.estimateMinutes == 25)
    }

    @Test func aSecondChangeReplacesTheFirst() {
        let store = make()
        let a = store.addTask(title: "A", day: "2025-10-09"), b = store.addTask(title: "B", day: "2025-10-09")
        store.planChange([a.id], words: "one") { store.schedule(a.id, on: "2025-10-10") }
        store.planChange([b.id], words: "two") { store.schedule(b.id, on: "2025-10-10") }
        #expect(store.planUndo?.words == "two" && store.planUndoCount == 2)
        #expect(store.undoPlanChange())
        #expect(store.task(b.id)?.day == "2025-10-09" && store.task(a.id)?.day == "2025-10-10", "only the last change goes back")
    }

    @Test func undoPutsTheFieldsBackAndIsFalseTheSecondTime() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-09")
        store.planChange([t.id], words: "Moved") { store.schedule(t.id, on: "2025-10-12") }
        #expect(store.undoPlanChange() && store.task(t.id)?.day == "2025-10-09")
        #expect(store.planUndo == nil)
        #expect(!store.undoPlanChange())
    }

    @Test func keepAllWithBlocksTakesTheBlocksBackToo() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-01")
        store.planChange([t.id], words: "Kept the plan") {
            store.applyDayPlan([.init(taskId: t.id, title: "A", start: 540, minutes: 45)], on: "2025-10-09")
        }
        store.notePlanBlocks(store.keepFocusBlocks([.init(start: 780, minutes: 30, taskId: t.id)], on: "2025-10-09"))
        #expect(store.board.focusBlocks.count == 1)
        #expect(store.undoPlanChange())
        #expect(store.board.focusBlocks.isEmpty && store.task(t.id)?.day == "2025-10-01" && store.task(t.id)?.startMinute == nil)
    }

    @Test func keepingOnlyFocusBlocksIsStillOneUndo() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-09")
        store.planChange([], words: "Kept 1 time") {}
        store.notePlanBlocks(store.keepFocusBlocks([.init(start: 780, minutes: 30, taskId: t.id)], on: "2025-10-09"))
        #expect(store.planUndo?.words == "Kept 1 time")
        #expect(store.undoPlanChange())
        #expect(store.board.focusBlocks.isEmpty)
    }

    @Test func dismissingKeepsTheChange() {
        let store = make()
        let t = store.addTask(title: "A", day: "2025-10-09")
        store.planChange([t.id], words: "Moved") { store.schedule(t.id, on: "2025-10-12") }
        store.dismissPlanUndo()
        #expect(store.planUndo == nil && store.task(t.id)?.day == "2025-10-12")
    }
}
