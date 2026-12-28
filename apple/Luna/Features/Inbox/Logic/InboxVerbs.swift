import Foundation
import LunaMachine

// MARK: - InboxVerbs
// Each kind's verbs, pure: the row's first verb, what each verb does, why one is
// off, the panel's foot, Snooze's times and Approve together's list. The words
// are the study's table "Each kind: its words and its verbs".

/// What can be done to an item.
enum InboxVerb: String, CaseIterable, Sendable {
    // A request of this Mac, through `InboxDeck`.
    case answer, allowOnce, alwaysAllow, deny, openSession, reply, stepDone, notNow, askWhere, stopTurn, keepWaiting
    // A ticket's, through `TicketVerbs`.
    case approve, ship, retry, resume, answerQuestions, sendBack, reject, archive, openRun, abort, raise, hold, openTicket
    // A pull request.
    case reviewInGit, handToHarness, fixCI
    // What a session proposes, and the machine's drafts, images and logins.
    case readProposal, ignoreProposal, readDraft, approveDraft, ignoreDraft, approveImage, logIn
    // Marks: the store's.
    case snooze, done, wake, undo
    case open

    var title: String {
        switch self {
        case .answer, .answerQuestions: "Answer"
        case .allowOnce: "Allow once"
        case .alwaysAllow: "Always allow"
        case .deny: "Deny…"
        case .openSession: "Open the session"
        case .reply: "Reply…"
        case .stepDone, .done: "Done"
        case .notNow: "Not now"
        case .askWhere: "Ask where it is"
        case .stopTurn: "Stop the turn"
        case .keepWaiting: "Keep waiting"
        case .approve: "Approve"
        case .ship: "Ship…"
        case .retry: "Retry…"
        case .resume: "Resume"
        case .sendBack: "Send back…"
        case .reject: "Reject…"
        case .archive: "Archive…"
        case .openRun: "Open the run"
        case .abort: "Abort…"
        case .raise: "Raise…"
        case .hold: "Turn off"
        case .openTicket: "Open the ticket"
        case .reviewInGit: "Review in Git"
        case .handToHarness: "Hand to the Harness"
        case .fixCI: "Fix CI"
        case .readProposal, .readDraft: "Read"
        case .ignoreProposal, .ignoreDraft: "Ignore…"
        case .approveDraft, .approveImage: "Approve…"
        case .logIn: "Log in"
        case .snooze: "Snooze…"
        case .wake: "Wake now"
        case .undo: "Undo"
        case .open: "Open"
        }
    }

    /// The key in the window; nil for the rest.
    var key: String? {
        switch self {
        case .answer, .open: "↩"
        case .approve, .ship, .retry, .resume, .answerQuestions, .allowOnce: "a"
        case .sendBack, .deny: "r"
        case .reject: "N"
        case .archive: "Z"
        case .openRun, .openSession: "f"
        case .abort: "X"
        case .reviewInGit: "↩"
        case .handToHarness: "v"
        case .fixCI: "c"
        case .snooze: "s"
        case .done: "e"
        case .undo: "⌘Z"
        default: nil
        }
    }

    /// The ticket's key it is; nil for the rest.
    var gate: TicketGateKeys.Action? {
        switch self {
        case .approve: .approve
        case .ship: .ship
        case .retry: .retry
        case .resume: .resume
        case .answerQuestions: .answer
        case .sendBack: .sendBack
        case .reject: .reject
        case .archive: .archive
        case .openRun: .run
        case .abort: .abort
        case .raise: .raise
        case .hold: .hold
        default: nil
        }
    }

    /// The machine's action id it needs allowed; nil for the rest.
    var action: String? {
        switch self {
        case .approve, .ship, .retry, .approveDraft, .approveImage: "approve"
        case .resume: "resume"
        case .sendBack: "request_changes"
        case .reject: "reject"
        case .archive: "archive"
        case .answerQuestions: "answer"
        case .abort: "abort"
        case .raise: "raise"
        case .hold: "hold"
        case .ignoreDraft: "ignore"
        case .logIn: "login"
        default: nil
        }
    }

    var isMark: Bool {
        switch self {
        case .snooze, .done, .wake, .undo: true
        default: false
        }
    }
}

/// What the verbs need to know beyond the item.
struct InboxVerbFacts {
    /// Why nothing reaches the Harness now.
    var offline: String? = nil
    /// Each machine action that is off, with why.
    var offs: [String: String] = [:]
    /// "Claude Code", "Codex".
    var agent: String? = nil
    /// "about 45 m".
    var estimate: String? = nil
    /// The Harness's sentence for an action, said before it is done ("This approves the Dockerfile … and proves the setup.").
    var confirms: [String: String] = [:]
    /// Git's pull request, for the agents' verbs; nil when Git does not hold it.
    var pull: GitPull? = nil
    var directBuild = true
    /// A proposal's tickets.
    var proposalCount: Int? = nil
    /// The session is one that Luna runs: Open the session goes to Sessions.
    var runByLuna = false
}

struct InboxVerbLine: Identifiable, Equatable, Sendable {
    let verb: InboxVerb
    /// "Approve", "Create 3".
    let title: String
    /// "it moves on to Build with the plan as written · about 45 m".
    let does: String
    let key: String?
    var off: String? = nil
    var primary = false
    var id: InboxVerb { verb }
}

struct InboxSnoozeRow: Identifiable, Equatable, Sendable {
    let id: String
    /// "In an hour", "In 3 hours", "Tomorrow", "Monday".
    let title: String
    /// "11:40", "Thu 09:00".
    let time: String
    let until: Date
}

enum InboxVerbs {
    // MARK: - The verbs of an item

    /// The row's button: the study's "a" column; nil for none.
    nonisolated static func first(_ item: InboxItem, _ facts: InboxVerbFacts) -> InboxVerb? {
        verbs(item, facts).first
    }

    /// The decision box's verbs, the first primary, each with what it does.
    nonisolated static func lines(_ item: InboxItem, _ facts: InboxVerbFacts) -> [InboxVerbLine] {
        verbs(item, facts).enumerated().map { index, verb in
            InboxVerbLine(verb: verb, title: title(verb, facts), does: does(verb, item, facts), key: verb.key,
                          off: off(verb, item, facts), primary: index == 0)
        }
    }

    /// Why a verb can't run now; nil when it can.
    nonisolated static func off(_ verb: InboxVerb, _ item: InboxItem, _ facts: InboxVerbFacts) -> String? {
        guard reachesHarness(verb, item) else { return nil }
        if let offline = facts.offline { return offline }
        return verb.action.flatMap { facts.offs[$0] }
    }

    /// The panel's foot. More… x is the view's.
    nonisolated static func foot(_ item: InboxItem) -> [InboxVerb] {
        if item.snoozedUntil != nil || item.doneAt != nil { return [.open] }
        return item.isLocal ? [.snooze] : [.snooze, .done]
    }

    /// The verbs in order, by the item's state, else by its kind.
    private nonisolated static func verbs(_ item: InboxItem, _ facts: InboxVerbFacts) -> [InboxVerb] {
        if item.snoozedUntil != nil { return [.wake, .snooze, .open] }
        if item.doneAt != nil { return [.undo, .open] }
        switch item.kind {
        case .question:
            return item.entry?.question?.answerable == true ? [.answer, .openSession] : [.openSession]
        case .approval: return [.allowOnce, .alwaysAllow, .deny, .openSession]
        case .waiting: return [.reply, .openSession]
        case .step: return [.stepDone, .notNow, .openSession]
        case .plan, .check, .design, .setup, .memory:
            var out: [InboxVerb] = [.approve, .sendBack]
            if rejectIsOn(item, facts) { out.append(.reject) }
            if item.machine?.gate?.autoAt != nil { out.append(.hold) }
            return out
        case .ship: return [.ship, .sendBack]
        case .answers: return [.answerQuestions, .openTicket]
        case .proposal: return [.readProposal, .ignoreProposal]
        case .draft: return [.readDraft, .approveDraft, .ignoreDraft]
        case .failed: return [.retry, .sendBack, .archive]
        case .pr: return [.reviewInGit] + (agentVerb(item, facts).map { [$0] } ?? [])
        case .quiet: return [.openRun, .abort]
        case .paused: return [.resume, .openTicket]
        case .session: return [.askWhere, .stopTurn, .keepWaiting]
        case .base: return [.approveImage]
        case .mcp: return [.logIn]
        case .budget: return [.raise, .openTicket]
        case .jira, .other: return [.openTicket]
        }
    }

    /// Reject shows only when the machine allows it for this item.
    private nonisolated static func rejectIsOn(_ item: InboxItem, _ facts: InboxVerbFacts) -> Bool {
        guard facts.offs["reject"] == nil else { return false }
        guard let machine = item.machine else { return true }
        return machine.action("reject")?.allowed == true
    }

    /// A pull request's agent verb: only when `GitInbox.blocker` says nothing stands in the way.
    private nonisolated static func agentVerb(_ item: InboxItem, _ facts: InboxVerbFacts) -> InboxVerb? {
        if let pull = facts.pull {
            let action: GitAction
            let verb: InboxVerb
            switch pull.split {
            case .reviewRequested: (action, verb) = (.review, .handToHarness)
            case .ciFailed: (action, verb) = (.fixCI, .fixCI)
            default: return nil
            }
            return GitInbox.blocker(pull, action, directBuild: facts.directBuild) == nil ? verb : nil
        }
        guard let entry = item.entry, entry.agentReady else { return nil }
        switch entry.kind {
        case .review: return .handToHarness
        case .checks: return .fixCI
        default: return nil
        }
    }

    /// Whether the verb is sent to the Harness; a request of this Mac never is.
    private nonisolated static func reachesHarness(_ verb: InboxVerb, _ item: InboxItem) -> Bool {
        switch verb {
        case .answer, .allowOnce, .alwaysAllow, .deny, .openSession, .reply, .stepDone, .notNow, .askWhere, .stopTurn, .keepWaiting,
             .readProposal, .openRun, .openTicket, .reviewInGit, .open:
            false
        case .snooze, .done, .wake, .undo, .ignoreProposal:
            item.machine != nil
        default:
            true
        }
    }

    private nonisolated static func title(_ verb: InboxVerb, _ facts: InboxVerbFacts) -> String {
        return verb.title
    }

    /// The Harness's sentence as a line: "this approves the Dockerfile … and proves the setup".
    private nonisolated static func said(_ sentence: String) -> String {
        var line = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasSuffix(".") { line.removeLast() }
        return line.prefix(1).lowercased() + line.dropFirst()
    }

    /// What Approve asks of an image: a draft's Dockerfile is named by its branch.
    nonisolated static func imageQuestion(_ item: MachineInbox.Item) -> String {
        if let ref = item.draftRef { return "Approve the Dockerfile of \(OpsText.ref(ref)) of \(item.title)?" }
        return "Approve the image for \(item.title)?"
    }

    // MARK: - What each does

    private nonisolated static func does(_ verb: InboxVerb, _ item: InboxItem, _ facts: InboxVerbFacts) -> String {
        let agent = facts.agent ?? "the agent"
        switch verb {
        case .answer: return "sends your pick to the session; it goes on at once"
        case .openSession: return facts.runByLuna ? "the session, in Sessions" : "the terminal, to answer there"
        case .allowOnce: return "it runs; \(agent) asks again next time"
        case .alwaysAllow: return "it runs, and the agent can stop asking for it"
        case .deny: return "\(agent) gets your note and tries another way"
        case .reply: return "the session gets your words and goes on"
        case .stepDone: return "the session is told the step is done"
        case .notNow: return "it stays as it is; nothing is sent"
        case .askWhere: return "the session says where it is"
        case .stopTurn: return "the session's turn stops"
        case .keepWaiting: return "the session goes on waiting; the notice goes away"
        case .approve:
            switch item.kind {
            case .check: return "it moves on to Build"
            case .design: return "it moves on to Build with this design"
            case .setup:
                // A setup gate first takes the approval of a Dockerfile that waits, then of the setup (RFC 0019). Only the
                // Harness knows which this one is: its sentence says it.
                return facts.confirms["approve"].map(said) ?? "the settings are saved and a pull request opens; a Dockerfile that waits is approved and proven first"
            case .memory: return "the rules are kept"
            default:
                let base = "it moves on to Build with the plan as written"
                return facts.estimate.map { "\(base) · \($0)" } ?? base
            }
        case .ship: return "the Harness merges the pull request"
        case .sendBack: return item.kind == .failed ? "back to Plan, with your note" : "the Harness changes it with your note, and asks again"
        case .reject: return "the ticket ends, with your comment"
        case .retry:
            let stage = item.machine?.lastRun?.stage ?? ""
            let name = stage.isEmpty ? "The stage" : stage.prefix(1).uppercased() + stage.dropFirst()
            return "\(name) runs again, with your note"
        case .archive: return "the ticket ends, with a reason"
        case .resume: return "it goes on from where the limit stopped it"
        case .answerQuestions: return "your answers go to the planner"
        case .reviewInGit: return "its files and threads, in the window"
        case .handToHarness: return "it reviews; you read its review first"
        case .fixCI: return "the Harness repairs the red run"
        case .readProposal: return "the card, written whole"
        case .ignoreProposal: return item.machine == nil ? "the session is told no" : "the agent is told no"
        case .readDraft: return "the draft, in Harness mode"
        case .approveDraft: return "it is posted where it goes"
        case .ignoreDraft: return "it is kept and never posted"
        case .approveImage:
            // The approval is the file's hash: the merge needs no second one.
            if item.machine?.draftRef != nil { return "the draft proof can build it; the same file needs no second approval after the merge" }
            return "the Harness builds the image; the runs that wait start"
        case .logIn: return "the login, in your browser"
        case .raise: return "held work starts again under the limit you set"
        case .openRun: return "the session or the log of the run"
        case .abort: return "the running stage stops"
        case .hold: return "the Harness waits for you"
        case .openTicket: return "the ticket's page, in the window"
        case .snooze: return "it comes back at the time you pick, or earlier when it changes"
        case .done: return "it leaves the list until it changes; nothing is sent"
        case .wake: return "it comes back to Needs you now"
        case .undo: return "it comes back to Needs you"
        case .open: return "where it is acted on"
        }
    }

    // MARK: - Snooze

    /// `ChatItems.snoozeOptions`' four, with their times.
    nonisolated static func snoozeRows(now: Date, calendar: Calendar = .current) -> [InboxSnoozeRow] {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        let titles = ["In an hour", "In 3 hours", "Tomorrow", "Monday"]
        return ChatItems.snoozeOptions(now: now, calendar: calendar).enumerated().map { index, o in
            f.dateFormat = calendar.isDate(o.until, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
            return InboxSnoozeRow(id: o.label, title: titles.indices.contains(index) ? titles[index] : o.label, time: f.string(from: o.until), until: o.until)
        }
    }

    // MARK: - Approve together

    /// The gates one yes answers together. A ship is left out: shipping always asks on its own.
    nonisolated static func together(_ items: [InboxItem]) -> [InboxItem] {
        items.filter { item in
            item.group == .approve && item.kind != .ship && item.snoozedUntil == nil && item.doneAt == nil
                && item.machine?.gate?.together == true && item.machine?.action("approve")?.allowed == true
        }
    }

    /// One fact per gate, then one per ship that waits. `labels` is by item id.
    nonisolated static func togetherFacts(_ gates: [InboxItem], all: [InboxItem], labels: [String: String]) -> [KeyPrompt.Fact] {
        func label(_ item: InboxItem) -> String { labels[item.id] ?? item.machine?.title ?? item.id }
        func what(_ kind: InboxKind) -> String {
            switch kind {
            case .check: "the test check"
            case .design: "the design"
            case .setup: "the setup"
            case .memory: "the rules"
            default: "the plan"
            }
        }
        func result(_ kind: InboxKind) -> String {
            switch kind {
            case .check: "Moves on to Build"
            case .design: "Moves on to Build with this design"
            case .setup: "Starts with this setup"
            case .memory: "The rules are kept"
            default: "Moves on to Build with the plan as written"
            }
        }
        let ids = Set(gates.map(\.id))
        let ships = all.filter { $0.kind == .ship && !ids.contains($0.id) }
        return gates.map { KeyPrompt.Fact(label: "\(label($0)) · \(what($0.kind))", value: result($0.kind)) }
            + ships.map { KeyPrompt.Fact(label: label($0), value: "Ships one at a time: shipping always asks on its own.") }
    }
}
