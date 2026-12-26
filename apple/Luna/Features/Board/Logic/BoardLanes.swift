import Foundation

/// Display's Rows: lanes under the eight stages. Each ticket is in one lane, so a card has one geometry id. Pure.
enum BoardLanes {
    struct Lane: Equatable, Identifiable, Sendable {
        enum Lead: Equatable, Sendable { case project(hue: Int), priority(BoardPriority), engine, none }
        /// "project-<uuid>", "project-none", "priority-<raw>", "engine-<name>", "engine-none".
        let id: String
        /// The project's name or "No project"; the priority's label ("No priority"); the engine's words or "Not chosen yet".
        let title: String
        let lead: Lead
        /// In the order given.
        let tasks: [BoardTask]
        var open: Int { tasks.filter { !$0.isDone }.count }
    }

    /// Nil for `.none`. Empty lanes are left out.
    /// Project: in `board.projects` order, then "No project". Priority: `BoardPriority.menuOrder` by `effectivePriority`.
    /// Engine: by name, then "Not chosen yet".
    static func lanes(_ tasks: [BoardTask], by rows: BoardViewOptions.Rows, board: Board) -> [Lane]? {
        let all: [Lane]
        switch rows {
        case .none:
            return nil
        case .project:
            // Archived projects stay in `board.projects`, so their tickets keep a lane.
            let named = board.projects.map { p in
                Lane(id: "project-\(p.id.uuidString)", title: p.name, lead: .project(hue: p.hue),
                     tasks: tasks.filter { $0.projectId == p.id })
            }
            let known = Set(board.projects.map(\.id))
            let loose = Lane(id: "project-none", title: "No project", lead: .none,
                             tasks: tasks.filter { $0.projectId.map { !known.contains($0) } ?? true })
            all = named + [loose]
        case .priority:
            all = BoardPriority.menuOrder.map { p in
                Lane(id: "priority-\(p.rawValue)", title: p.label, lead: .priority(p),
                     tasks: tasks.filter { $0.effectivePriority == p })
            }
        case .engine:
            let names = Set(tasks.compactMap(engine)).sorted()
            let named = names.map { name in
                Lane(id: "engine-\(name)", title: name, lead: .engine, tasks: tasks.filter { engine($0) == name })
            }
            let none = Lane(id: "engine-none", title: "Not chosen yet", lead: .engine, tasks: tasks.filter { engine($0) == nil })
            all = named + [none]
        }
        return all.filter { !$0.tasks.isEmpty }
    }

    /// The engine words of a lane and a chip: `machine.engines` joined by " + "; nil when it chose none.
    static func engine(_ task: BoardTask) -> String? {
        guard let list = task.machine?.engines, !list.isEmpty else { return nil }
        return list.joined(separator: " + ")
    }
}
