import Testing
import Foundation
@testable import Luna

/// Display's Rows: each ticket is in one lane, the lanes sit under the eight stages.
struct BoardLanesTests {
    private let luna = BoardProject(name: "luna", hue: 1)
    private let site = BoardProject(name: "site", hue: 4)
    private var old: BoardProject { var p = BoardProject(name: "old", hue: 6); p.archived = true; return p }

    private func task(_ n: Int) -> BoardTask {
        BoardTask(number: n, title: "Task \(n)", columnId: BoardStage.intake.rawValue, order: Double(n))
    }

    private func board(_ projects: [BoardProject] = [], _ tasks: [BoardTask] = []) -> Board {
        var b = Board()
        b.projects = projects
        b.tasks = tasks
        return b
    }

    private func engines(_ n: Int, _ list: [String]?) -> BoardTask {
        var t = task(n)
        var f = BoardMachineFacts(ticketId: "t\(n)", state: "draft", words: "draft")
        f.engines = list
        t.machine = f
        return t
    }

    @Test func noRowsMakesNoLanes() {
        #expect(BoardLanes.lanes([task(1)], by: .none, board: board()) == nil)
    }

    @Test func projectLanesFollowTheBoardThenNoProject() {
        var a = task(1); a.projectId = site.id
        var b = task(2); b.projectId = luna.id
        let c = task(3)
        let lanes = BoardLanes.lanes([a, b, c], by: .project, board: board([luna, site, old]))
        #expect(lanes?.map(\.title) == ["luna", "site", "No project"], "the empty archived lane is left out")
        #expect(lanes?.map(\.id) == ["project-\(luna.id.uuidString)", "project-\(site.id.uuidString)", "project-none"])
        #expect(lanes?[0].lead == .project(hue: 1))
        #expect(lanes?[2].lead == BoardLanes.Lane.Lead.none)
    }

    @Test func anArchivedProjectKeepsItsTickets() {
        let o = old
        var a = task(1); a.projectId = o.id
        let lanes = BoardLanes.lanes([a], by: .project, board: board([luna, o]))
        #expect(lanes?.map(\.title) == ["old"])
        #expect(lanes?[0].lead == .project(hue: 6))
    }

    @Test func priorityLanesGoUrgentToNoneAndCountTriage() {
        var a = task(1); a.priority = .low
        var b = task(2); b.priority = .urgent
        var c = task(3)
        var f = BoardMachineFacts(ticketId: "t", state: "draft", words: "draft")
        f.triagePriority = "P1"
        c.machine = f
        let d = task(4)
        let lanes = BoardLanes.lanes([a, b, c, d], by: .priority, board: board())
        #expect(lanes?.map(\.title) == ["Urgent", "High", "Low", "No priority"])
        #expect(lanes?.map(\.id) == ["priority-urgent", "priority-high", "priority-low", "priority-none"])
        #expect(lanes?[1].tasks.map(\.number) == [3], "triage's P1 is High")
        #expect(lanes?[0].lead == .priority(.urgent))
    }

    @Test func engineLanesByNameThenNotChosen() {
        let lanes = BoardLanes.lanes([
            engines(1, nil), engines(2, ["Codex"]), engines(3, ["Claude Code", "Codex"]),
            engines(4, ["Claude Code"]), engines(5, []), task(6),
        ], by: .engine, board: board())
        #expect(lanes?.map(\.title) == ["Claude Code", "Claude Code + Codex", "Codex", "Not chosen yet"])
        #expect(lanes?.map(\.id) == ["engine-Claude Code", "engine-Claude Code + Codex", "engine-Codex", "engine-none"])
        #expect(lanes?[3].tasks.map(\.number) == [1, 5, 6])
        #expect(lanes?[0].lead == .engine)
    }

    @Test func engineWordsJoinOrAreNil() {
        #expect(BoardLanes.engine(engines(1, ["Claude Code", "Codex"])) == "Claude Code + Codex")
        #expect(BoardLanes.engine(engines(2, [])) == nil)
        #expect(BoardLanes.engine(engines(3, nil)) == nil)
        #expect(BoardLanes.engine(task(4)) == nil)
    }

    @Test func theOrderInALaneIsKeptAndOpenSkipsDone() {
        var a = task(1); a.projectId = luna.id
        var b = task(2); b.projectId = luna.id; b.completedAt = Date()
        var c = task(3); c.projectId = luna.id
        let lane = BoardLanes.lanes([c, b, a], by: .project, board: board([luna]))?.first
        #expect(lane?.tasks.map(\.number) == [3, 2, 1])
        #expect(lane?.open == 2)
    }
}
