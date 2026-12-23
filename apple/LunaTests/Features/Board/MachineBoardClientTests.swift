import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// What of the board is Luna's alone, kept on the machine where it never reads it: `settings/planner`'s
/// `client` (what shows, the board's view, the folded columns) and a project's `client` (what a session
/// started from Luna runs with, a built-in recipe).
struct MachineBoardClientTests {
    @Test func thePlannersClientRoundTrips() throws {
        var s = BoardSettings()
        s.dueDates = false
        s.aiSuggestions = false
        var view = BoardViewOptions()
        view.layout = .list
        let value = MachineBoardClient.planner(settings: s, view: view, collapsed: ["done", "ship"])
        guard case .object(let o) = value else { Issue.record("an object"); return }
        #expect(o["dueDates"] == false && o["templates"] == true && o["aiSuggestions"] == false && o["collapsed"] == ["done", "ship"])
        let read = MachineBoardClient.read(planner: ["client": value])
        #expect(read.dueDates == false && read.templates == true && read.view?.layout == .list && read.collapsed == ["done", "ship"])
        let none = MachineBoardClient.read(planner: ["timeZone": "UTC"])
        #expect(none.dueDates == nil && none.view == nil && none.collapsed == nil, "a machine with no client says nothing")
    }

    @Test func thePlannersClientCarriesTheOpenedStages() throws {
        let value = MachineBoardClient.planner(settings: BoardSettings(), view: BoardViewOptions(), collapsed: ["done"], opened: ["verify", "intake"])
        guard case .object(let o) = value else { Issue.record("an object"); return }
        #expect(o["opened"] == ["intake", "verify"], "sorted")
        #expect(MachineBoardClient.read(planner: ["client": value]).opened == ["intake", "verify"])
        #expect(MachineBoardClient.read(planner: ["client": ["collapsed": ["done"]]]).opened == nil, "a client without the key reads nil")
        var board = Board()
        board.opened = [.verify]
        #expect(MachineBoardClient.planner(board) == MachineBoardClient.planner(settings: board.settings, view: board.view, collapsed: [BoardStage.done.rawValue], opened: ["verify"]))
    }

    @Test func thePlannersClientCarriesTodayAndTheSkips() throws {
        var s = BoardSettings()
        s.planSkippedOn = "2026-12-23"
        s.shutDownSkippedOn = "2026-12-22"
        var today = TodayViewOptions()
        today.hours = .fit
        today.weekends = .hide
        let value = MachineBoardClient.planner(settings: s, view: BoardViewOptions(), collapsed: [], today: today)
        let read = MachineBoardClient.read(planner: ["client": value])
        #expect(read.todayView == today && read.planSkippedOn == "2026-12-23" && read.shutDownSkippedOn == "2026-12-22")
        let none = MachineBoardClient.read(planner: ["client": ["collapsed": ["done"]]])
        #expect(none.todayView == nil && none.planSkippedOn == nil && none.shutDownSkippedOn == nil, "a client without the keys reads nil")
        guard case .object(let o) = MachineBoardClient.planner(settings: BoardSettings(), view: BoardViewOptions(), collapsed: []) else { Issue.record("an object"); return }
        #expect(o["planSkippedOn"] == nil && o["shutDownSkippedOn"] == nil && o["todayView"] != nil, "no skip is sent when there is none")
        var board = Board()
        board.todayView = today
        board.settings.planSkippedOn = "2026-12-23"
        let source = { () -> MachineBoardMap.Source in var x = MachineBoardMap.Source(); x.settings = ["client": MachineBoardClient.planner(board)]; return x }()
        let back = MachineBoardMap.board(source)
        #expect(back.todayView == today && back.settings.planSkippedOn == "2026-12-23")
    }

    @Test func theBoardReadsItAndAChangeSendsItWhole() throws {
        var source = MachineBoardMap.Source()
        source.settings = ["workdayMinutes": 300, "client": ["dueDates": false, "collapsed": ["done", "verify"]]]
        let board = MachineBoardMap.board(source)
        #expect(board.settings.dueDates == false && board.settings.workdayMinutes == 300)
        #expect(board.collapsed == [.done, .verify])
        var after = board
        after.settings.templates = false
        var ids = MachineBoardChanges.Ids(labels: [:])
        let changes = MachineBoardChanges.between(board, after, ids: &ids)
        let sent = changes.compactMap { if case .settings(let v) = $0 { v } else { nil } }
        #expect(sent.count == 1 && sent.first?.keys.sorted() == ["client"], "the planner's own keys untouched")
        guard case .object(let client)? = sent.first?["client"] else { Issue.record("client sent"); return }
        #expect(client["templates"] == false && client["dueDates"] == false && client["collapsed"] == ["done", "verify"], "whole: the rest kept")
    }

    @Test func aProjectsSessionChoicesAndABuiltInRecipeAreItsClient() throws {
        var p = BoardProject(id: UUID(), name: "app", prefix: "APP", hue: 2)
        p.engine = .codex
        p.model = "gpt-5"
        p.effort = "high"
        p.maxRuns = 3
        p.runWorktree = .always
        p.harnessId = HarnessRecipe.claudeCodeId
        let value = MachineBoardClient.project(p)
        guard case .object(let o) = value else { Issue.record("an object"); return }
        #expect(o["engine"] == .string(HarnessChoice.codex.rawValue) && o["maxRuns"] == 3 && o["worktree"] == "always" && o["recipe"] == .string(HarnessRecipe.claudeCodeId))
        var back = BoardProject(id: p.id, name: "app", prefix: "APP", hue: 2)
        #expect(MachineBoardClient.read(project: o, into: &back))
        #expect(back.engine == .codex && back.model == "gpt-5" && back.effort == "high" && back.maxRuns == 3 && back.runWorktree == .always)
        var plain = BoardProject(id: p.id, name: "app", prefix: "APP", hue: 2)
        #expect(!MachineBoardClient.read(project: nil, into: &plain) && plain.maxRuns == 2)
        // A machine recipe is its recipeId, never the client's.
        p.harnessId = "user.0b7e2c9d-6a4f-4e1b-8c3a-55aa77bb9902"
        guard case .object(let o2) = MachineBoardClient.project(p) else { return }
        #expect(o2["recipe"] == nil)
    }

    @Test func focusBlocksAreThePlannersOnceTheMachineKeepsThem() throws {
        var source = MachineBoardMap.Source()
        let block = UUID()
        source.local.focusBlocks = [BoardFocusBlock(day: "2026-12-01", startMinute: 600, minutes: 60)]
        #expect(MachineBoardMap.board(source).focusBlocks.map(\.startMinute) == [600], "a machine that keeps none: this Mac's")
        try source.planner.adopt(.focusBlock, items: [["id": .string(block.uuidString.lowercased()), "seq": 3, "day": "2026-12-02", "startMinute": 540, "minutes": 90, "taskId": nil]], askedAt: 0)
        let board = MachineBoardMap.board(source)
        #expect(board.focusBlocks.map(\.id) == [block] && board.focusBlocks.first?.minutes == 90)
        var after = board
        after.focusBlocks.append(BoardFocusBlock(day: "2026-12-02", startMinute: 720, minutes: 30))
        var ids = MachineBoardChanges.Ids(labels: [:], focusBlocks: true)
        let made = MachineBoardChanges.between(board, after, ids: &ids).filter { if case .make(.focusBlock, _, _) = $0 { true } else { false } }
        #expect(made.count == 1)
        var local = MachineBoardChanges.Ids(labels: [:])
        #expect(MachineBoardChanges.between(board, after, ids: &local).isEmpty, "not kept there: nothing goes")
    }
}
