import Foundation
import LunaMachine

/// What of the machine's board is Luna's alone, stored on the machine and never read by it (projects
/// contract, Addendum 1 revised): `settings/planner`'s `client` (Due dates, Templates, Suggestions, the
/// board's view, the folded columns) and a project's `client` (what a session Luna starts runs with, a
/// built-in or plugin recipe). Each is sent whole: the machine keeps it as it came. Pure.
enum MachineBoardClient {
    struct Planner: Equatable {
        var dueDates: Bool?
        var templates: Bool?
        var aiSuggestions: Bool?
        var view: BoardViewOptions?
        var collapsed: Set<String>?
        var opened: Set<String>?
        var todayView: TodayViewOptions?
        var planSkippedOn: String?
        var shutDownSkippedOn: String?
    }

    static func planner(settings: BoardSettings, view: BoardViewOptions, collapsed: Set<String>, opened: Set<String> = [], today: TodayViewOptions = .init()) -> WireValue {
        var o: [String: WireValue] = ["dueDates": .bool(settings.dueDates), "templates": .bool(settings.templates), "aiSuggestions": .bool(settings.aiSuggestions),
                                      "collapsed": .array(collapsed.sorted().map(WireValue.string)), "opened": .array(opened.sorted().map(WireValue.string))]
        o["boardView"] = try? WireValue(encoding: view)
        o["todayView"] = try? WireValue(encoding: today)
        o["planSkippedOn"] = settings.planSkippedOn.map(WireValue.string)
        o["shutDownSkippedOn"] = settings.shutDownSkippedOn.map(WireValue.string)
        return .object(o)
    }

    /// `settings/planner`'s values' `client`, as far as it can be read.
    static func read(planner values: WireValue?) -> Planner {
        guard case .object(let all)? = values, case .object(let o)? = all["client"] else { return Planner() }
        let collapsed: Set<String>? = if case .array(let a)? = o["collapsed"] { Set(a.compactMap(\.string)) } else { nil }
        let opened: Set<String>? = if case .array(let a)? = o["opened"] { Set(a.compactMap(\.string)) } else { nil }
        return Planner(dueDates: o["dueDates"]?.bool, templates: o["templates"]?.bool, aiSuggestions: o["aiSuggestions"]?.bool,
                       view: o["boardView"].flatMap { try? $0.decoded(as: BoardViewOptions.self) }, collapsed: collapsed, opened: opened,
                       todayView: o["todayView"].flatMap { try? $0.decoded(as: TodayViewOptions.self) },
                       planSkippedOn: o["planSkippedOn"]?.string, shutDownSkippedOn: o["shutDownSkippedOn"]?.string)
    }

    /// A board's own client, as it would be sent.
    static func planner(_ board: Board) -> WireValue {
        planner(settings: board.settings, view: board.view, collapsed: Set(board.collapsed.map(\.rawValue)), opened: Set(board.opened.map(\.rawValue)), today: board.todayView)
    }

    static func project(_ p: BoardProject) -> WireValue {
        var o: [String: WireValue] = ["maxRuns": .int(p.maxRuns), "worktree": .string(p.runWorktree.rawValue)]
        o["engine"] = p.engine.map { .string($0.rawValue) }
        o["model"] = p.model.map(WireValue.string)
        o["mode"] = p.mode.map(WireValue.string)
        o["effort"] = p.effort.map(WireValue.string)
        // A recipe the machine keeps is the project's recipeId; any other is Luna's.
        if UUID(uuidString: MachineBoardChanges.recipeId(p.harnessId)) == nil { o["recipe"] = .string(p.harnessId) }
        return .object(o)
    }

    /// Lays a project's client over it; false when it has none (this Mac's own copy then applies).
    @discardableResult
    static func read(project client: [String: WireValue]?, into p: inout BoardProject) -> Bool {
        guard let o = client else { return false }
        p.engine = o["engine"]?.string.flatMap(HarnessChoice.init(rawValue:))
        p.model = o["model"]?.string
        p.mode = o["mode"]?.string
        p.effort = o["effort"]?.string
        p.maxRuns = o["maxRuns"]?.int ?? p.maxRuns
        p.runWorktree = o["worktree"]?.string.flatMap(RunWorktree.init(rawValue:)) ?? p.runWorktree
        if let recipe = o["recipe"]?.string { p.harnessId = recipe }
        return true
    }
}
