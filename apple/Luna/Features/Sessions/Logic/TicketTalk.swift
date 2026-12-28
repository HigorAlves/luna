import Foundation

/// Talking a ticket over in a session, pure: where it stands, the draft the composer opens on, and how that session
/// starts. A draft binds nothing (`StartWork`), and what is agreed on comes back as a card (`ChangeDesk`).
enum TicketTalk {
    /// Discuss, wherever it is.
    nonisolated static let symbol = "bubble.left.and.text.bubble.right"

    enum Moment: Equatable, Sendable {
        /// No work started: it may still change shape.
        case idea
        /// Triage read it, and it waits for you: its questions, or its plan.
        case triaged
        case working
        case over
    }

    nonisolated static func moment(_ task: BoardTask) -> Moment {
        switch BoardLogic.stage(of: task) {
        case .intake: .idea
        case .triage: task.machine?.waitingOnYou == true ? .triaged : .idea
        case .plan: .triaged
        case .build, .verify, .evidence, .ship: .working
        case .done: .over
        }
    }

    /// An issue that is not on the board has its status alone.
    nonisolated static func moment(_ issue: JiraIssue) -> Moment {
        switch issue.statusCategory {
        case .new, nil: .idea
        case .indeterminate: .working
        case .done: .over
        }
    }

    /// The words the composer opens on, yours to change and to send. `token` is the ticket's mention.
    nonisolated static func draft(_ token: String, _ moment: Moment) -> String {
        let it = SessionMentions.written(token)
        return switch moment {
        case .idea:
            "Let's discuss \(it) before any work starts on it. Read it and the code it touches. Then tell me what is not clear, what is missing, "
                + "and if it is too big for one ticket. When we agree on a change, propose it to me."
        case .triaged:
            "Let's discuss \(it) and what triage found. Read its triage record, its open questions and its plan. Then tell me what I must decide, "
                + "what you recommend, and why. When we agree, propose the answer or the change to me."
        case .working:
            "Where does \(it) stand? Tell me what is finished, what stops it, and what comes next. If something must change, propose it to me."
        case .over:
            "Let's look back at \(it). Tell me what was done, what was left out, and if it needs a follow-up ticket. If it does, propose it to me."
        }
    }

    // MARK: How it starts

    /// The agents that have the Harness's tools; another one can't propose anything.
    nonisolated static func agent(_ kind: AgentKind) -> AgentKind { [.claudeCode, .codex].contains(kind) ? kind : .claudeCode }

    /// The mode that changes no file without asking. Codex's Standard writes in the project unasked, so its is Read only.
    nonisolated static func askingMode(_ kind: AgentKind) -> String { kind == .codex ? "read-only" : "default" }

    /// The mode a new session starts on while the draft discusses a ticket; nil: the one it always starts on.
    nonisolated static func startMode(_ discussed: SessionMention?, draft: String, kind: AgentKind) -> String? {
        guard let discussed, SessionMentions.contains(discussed.token, in: draft) else { return nil }
        return askingMode(kind)
    }
}
