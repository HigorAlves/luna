import Foundation

/// The window's Inbox: one set of keys over every kind. The ticket's own (`TicketGateKeys` with `inInbox`) are under it. Its u and A are
/// reached through x here (`x u`, `x A`). Snooze asks for when. Approve together asks with the list. Only y answers a question.
enum InboxListKeys: KeySurface {
    enum Action: CaseIterable, Hashable, Sendable {
        case open, first, deny, session, option, done, snooze, wake, undo, together, excuse, skipRules
        case up, down, top, bottom, previousView, nextView, view, find, filter, markSeen, close
    }

    struct Facts: Hashable, Sendable {
        /// What is picked.
        enum Pick: Hashable, Sendable { case none, local, ticket, machine, marked }

        var pick = Pick.none
        /// The first verb's words ("allow once", "review in Git"). Nil: no first verb, and a ticket's a is its own.
        var first: String? = nil
        /// Why the first verb is off.
        var firstOff: String? = nil
        /// The picked one is a command to allow.
        var approval = false
        /// The picked question's slots (1 to 4). 0 when it is not a question that is answered here.
        var options = 0
        /// The picked one is held back (Snoozed).
        var snoozed = false
        var hasRows = false
        /// How many gates one yes answers.
        var together = 0
        /// Why nothing can be changed on the machine now.
        var offline: String? = nil
        var canUndo = false
        var inFeed = false
        var hasUnseen = false
        /// The picked ticket waits at the plan's gate (`excuse`), or at the rules' review (`skipRules`).
        var excuses = false
        var skipsRules = false
    }

    static let scope = KeyScope.inbox

    /// The views 1 to 9 jump to, in the sidebar's order.
    static let views: [InboxView] = InboxView.digits

    private static let none = "nothing is picked"

    private static let moves: @Sendable (Facts) -> KeyAvailability = { $0.hasRows ? .on : .off("nothing waits here") }

    static let bindings: [KeyBinding<Action, Facts>] = [
        .init(.open, "enter", "open it where it is acted on", .item, weight: 88, symbol: "arrow.up.forward", word: "open") { f in
            f.pick == .none ? .off(none) : .on
        },
        .init(.first, "a", "the item's first verb", .item, weight: 90, risk: .confirm, symbol: "checkmark.seal", word: "first verb") { f in
            guard f.pick != .none, f.pick != .ticket, f.first != nil else { return .hidden }
            return f.firstOff.map(KeyAvailability.off) ?? .on
        },
        .init(.deny, "r", "deny, with a note", .item, weight: 85, risk: .confirm, symbol: "xmark.shield", word: "deny") { f in
            f.approval ? .on : .hidden
        },
        .init(.session, "f", "open the session", .item, weight: 41, symbol: "terminal", word: "session") { f in
            f.pick == .local ? .on : .hidden
        },
        .init(.option, "1-4", "pick an option", .item, weight: 60, symbol: "list.number", word: "option") { f in
            f.options > 0 ? .on : .hidden
        },
        .init(.done, "e", "done, until it changes", .item, weight: 50, symbol: "checkmark", word: "done") { f in
            if f.inFeed { return .hidden }
            switch f.pick {
            case .none: return .off(none)
            case .local: return .off("a request is answered, not put off")
            case .ticket, .machine, .marked: return f.offline.map(KeyAvailability.off) ?? .on
            }
        },
        .init(.snooze, "s", "snooze: 1 h, 3 h, tomorrow or Monday", .item, weight: 55, risk: .confirm, symbol: "moon.zzz", word: "snooze") { f in
            switch f.pick {
            case .none: return .off(none)
            case .local: return .on
            case .ticket, .machine, .marked: return f.offline.map(KeyAvailability.off) ?? .on
            }
        },
        // Not x w: the ticket's w removes its worktree.
        .init(.wake, "x n", "wake it now", .item, symbol: "bell") { f in f.snoozed ? .on : .hidden },
        .init(.undo, "cmd+z", "take back the last done or snooze", .item, weight: 45, symbol: "arrow.uturn.backward", word: "undo") { f in
            f.canUndo ? .on : .off("nothing was just done")
        },
        .init(.together, "A", "approve together…", .gate, weight: 70, risk: .confirm, symbol: "checkmark.seal.fill", word: "together") { f in
            f.offline.map(KeyAvailability.off) ?? (f.together > 0 ? .on : .off("nothing here is approved with others"))
        },
        .init(.excuse, "x u", "approve, excusing criteria", .gate, risk: .confirm, symbol: "checklist.unchecked") { f in
            f.excuses ? .on : .hidden
        },
        .init(.skipRules, "x A", "approve, skip the rules", .gate, risk: .confirm, symbol: "brain") { f in
            f.skipsRules ? .on : .hidden
        },
        .init(.up, "k / up", "up", .move, weight: 30, word: "up", when: moves),
        .init(.down, "j / down", "down", .move, weight: 31, word: "down", when: moves),
        .init(.top, "gg", "first item", .move, weight: 8, word: "first", when: moves),
        .init(.bottom, "G", "last item", .move, weight: 8, word: "last", when: moves),
        .init(.previousView, "h / left", "previous view", .move, weight: 28, word: "previous"),
        .init(.nextView, "l / right", "next view", .move, weight: 29, word: "next"),
        .init(.view, "1-9", "that view, in the sidebar's order", .move, weight: 40, word: "view") { f in
            f.options > 0 ? .hidden : .on
        },
        .init(.find, "/", "find in the Inbox", .filter, weight: 52, word: "find"),
        .init(.filter, "F", "filter: late, P0 and P1, a project", .filter, weight: 54, word: "filter"),
        .init(.markSeen, "e", "mark all seen", .app, weight: 45, word: "mark seen") { f in
            guard f.inFeed else { return .hidden }
            return f.hasUnseen ? .on : .off("nothing new")
        },
        .init(.close, "esc", "let go of it", .app, word: "let go"),
    ]

    /// The rows with the hidden ones left out. A surface in front owns each key it binds, hidden or not (`KeyTable`), so the hidden a, r and
    /// f of this surface would take the ticket's own. The view hands these to the key source.
    static func live(_ facts: Facts, part: Int = 0) -> [KeyRow] {
        rows(facts, part: part).filter { $0.availability != .hidden }
    }

    static func keys(_ action: Action) -> String { bindings.first { $0.action == action }.map { KeySequence.keycap($0.keys) } ?? "" }
}

/// An item as it was when it was asked about.
struct InboxTarget: KeyTarget {
    let key: String
    let name: String
    let rev: Int
    static let many = "items"
}
