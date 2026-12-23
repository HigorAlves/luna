import Foundation

/// The review page's keys, as data. Merge and Close ask, and only y answers.
enum PullReviewKeys: KeySurface {
    enum Action: CaseIterable, Hashable, Sendable {
        case back, nextFile, previousFile, nextPull, previousPull, lineUp, lineDown, viewed, comment, reply, merge, close, open, menu, split
    }

    struct Facts: Hashable, Sendable {
        /// Why each action is off on the one under review; nil when none is.
        var off: [GitAction: String]? = [:]
        var files = 0
        var hasLine = false
        var lineHasThread = false
        /// Why nothing can be posted now.
        var commentOff: String? = nil
        var hasNext = true
        var hasPrevious = true
    }

    static let scope = KeyScope.pulls

    private static let none = "no pull request is under review"

    private static func on(_ action: GitAction) -> @Sendable (Facts) -> KeyAvailability {
        { f in
            guard let off = f.off else { return .off(none) }
            return off[action].map(KeyAvailability.off) ?? .on
        }
    }

    private static let hasFiles: @Sendable (Facts) -> KeyAvailability = { $0.files > 0 ? .on : .off("the pull request has no files") }

    private static let picked: @Sendable (Facts) -> KeyAvailability = { $0.off == nil ? .off(none) : .on }

    static let bindings: [KeyBinding<Action, Facts>] = [
        .init(.back, "esc", "back to the list", .app, weight: 100, word: "back"),
        .init(.nextFile, "]", "next file", .move, weight: 40, word: "next file", when: hasFiles),
        .init(.previousFile, "[", "previous file", .move, weight: 39, word: "previous file", when: hasFiles),
        .init(.nextPull, "j", "next pull request", .move, weight: 30, word: "next") { $0.hasNext ? .on : .off("this is the last pull request") },
        .init(.previousPull, "k", "previous pull request", .move, weight: 29, word: "previous") { $0.hasPrevious ? .on : .off("this is the first pull request") },
        .init(.lineDown, "down", "next line", .move, weight: 25, word: "line down", when: hasFiles),
        .init(.lineUp, "up", "previous line", .move, weight: 24, word: "line up", when: hasFiles),
        .init(.viewed, "v", "mark the file viewed", .item, weight: 85, symbol: "checkmark.circle", word: "viewed") { f in
            f.off == nil ? .off(none) : f.files > 0 ? .on : .off("the pull request has no files")
        },
        .init(.comment, "c", "comment on the line", .item, weight: 84, symbol: "text.bubble", word: "comment") { f in
            if f.off == nil { return .off(none) }
            if let why = f.commentOff { return .off(why) }
            return f.hasLine ? .on : .off("no line is picked")
        },
        .init(.reply, "enter", "reply to the thread on the line", .item, weight: 83, symbol: "arrowshape.turn.up.left", word: "reply") { f in
            if f.off == nil { return .off(none) }
            if let why = f.commentOff { return .off(why) }
            return f.hasLine && f.lineHasThread ? .on : .off("no thread is on this line")
        },
        .init(.merge, "m", "merge, delete the branch", .item, weight: 90, risk: .destructive, symbol: GitAction.merge.symbol, word: "merge", when: on(.merge)),
        .init(.close, "X", "close without merging", .item, weight: 60, risk: .destructive, symbol: GitAction.close.symbol, word: "close", when: on(.close)),
        .init(.open, "o", "open on GitHub", .item, weight: 70, symbol: GitAction.openOnGitHub.symbol, word: "open", when: on(.openOnGitHub)),
        .init(.menu, "x", "the Git menu", .item, weight: 72, symbol: "ellipsis.circle", word: "menu", when: picked),
        .init(.split, "1-9", "that group, leaving the review", .move, weight: 10, word: "group"),
    ]

    /// What a key does to the pull request under review; nil for the ones that don't act on it.
    static func action(_ action: Action) -> GitAction? {
        switch action {
        case .merge: .merge
        case .close: .close
        case .open: .openOnGitHub
        default: nil
        }
    }
}
