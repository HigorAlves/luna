import CoreGraphics

/// The board's columns as drawn: which stages fold to a rail, how wide the open ones are,
/// and what a drop on each would do, said before the drop. Pure.
enum BoardColumns {
    static let rail: CGFloat = 32
    static let gap: CGFloat = 8
    /// The board's padding on each side.
    static let inset: CGFloat = 14
    static let maxWidth: CGFloat = 360

    /// Compact 168, Standard 176, Detailed 228.
    static func minWidth(_ size: BoardViewOptions.CardSize) -> CGFloat {
        switch size {
        case .compact: 168
        case .standard: 176
        case .detailed: 228
        }
    }

    struct Column: Equatable, Identifiable, Sendable {
        let stage: BoardStage
        let count: Int
        let folded: Bool
        var id: BoardStage { stage }
    }

    /// The study's `columnsNew`: a stage you opened stays open; a stage you folded stays folded
    /// (Done is in `collapsed` by default); else an empty stage folds when Display says Fold.
    /// While the board is being read, nothing folds by itself.
    static func folded(_ stage: BoardStage, count: Int, collapsed: Set<BoardStage>, opened: Set<BoardStage>,
                       empty: BoardViewOptions.EmptyStages, reading: Bool) -> Bool {
        if opened.contains(stage) { return false }
        if collapsed.contains(stage) { return true }
        return !reading && empty == .fold && count == 0
    }

    /// The study's `template`: an equal share of the room for each open stage, between the size's least and 360 pt.
    /// Below the least, the board scrolls sideways.
    static func width(available: CGFloat, open: Int, rails: Int, size: BoardViewOptions.CardSize) -> CGFloat {
        guard open > 0 else { return minWidth(size) }
        let gaps = CGFloat(max(0, open + rails - 1)) * gap
        let room = available - 2 * inset - CGFloat(rails) * rail - gaps
        let share = (room / CGFloat(max(open, 1))).rounded(.down)
        return max(minWidth(size), min(maxWidth, share))
    }

    /// What a drop of the card on a stage does. Nil for its own stage.
    struct Drop: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case takes, asks, refuses }
        let kind: Kind
        /// takes: "Start it" (Intake to Triage), else "Move it here".
        /// asks (the move has a `confirm`): "Cancel it · asks first" for Done, else "Move it · asks first".
        /// refuses: `BoardLogic.moveRefusal`'s words.
        let words: String
    }

    static func drop(_ task: BoardTask, on stage: BoardStage, in board: Board) -> Drop? {
        let from = BoardLogic.stage(of: task)
        guard from != stage else { return nil }
        if let why = BoardLogic.moveRefusal(task, to: stage, in: board) { return Drop(kind: .refuses, words: why) }
        if task.machine?.moves.first(where: { $0.to == stage })?.confirm != nil {
            return Drop(kind: .asks, words: stage == .done ? "Cancel it · asks first" : "Move it · asks first")
        }
        return Drop(kind: .takes, words: from == .intake && stage == .triage ? "Start it" : "Move it here")
    }
}
