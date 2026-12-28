import Foundation

/// The machine's board as a whole: that it is the machine's, and whether
/// anything can be changed on it now.
struct BoardMachineState: Codable, Equatable, Sendable {
    /// A machine is set up (its token is kept here); false: every screen of the board says "Connect a Harness".
    var setUp = true
    /// Why nothing can be changed: the machine is down, or this is what was last read. Nil while it is live.
    var readOnly: String? = nil
    /// When it was last read.
    var readAt: Date? = nil
    /// The machine's own failure to read the board, in its words: set only while it is down, never while it is
    /// reading (`HarnessUnavailable`'s "couldn't read").
    var failure: String? = nil
}

/// What the machine says of a ticket: where it is, what it waits for, and what
/// may be done, each with why not. Its words are shown, never guessed.
struct BoardMachineFacts: Codable, Equatable, Sendable {
    struct Move: Codable, Equatable, Sendable {
        var to: BoardStage
        var allowed: Bool
        var reason: String? = nil
        var confirm: String? = nil
    }

    struct Action: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var allowed: Bool
        var reason: String? = nil
        var confirm: String? = nil
        /// Ask for a note first: a send-back's.
        var needsReason = false
    }

    /// One of the machine's clocks (SLA): since when it counts and its target; amber from `warn`.
    struct Clock: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case gate, stage, cycle, due }
        var kind: Kind
        var since: Date?
        var limit: TimeInterval
        var warn: Bool
        var overdue: Bool
    }

    /// The session that holds it.
    struct Session: Codable, Equatable, Sendable {
        var id: String
        /// "Claude Code", "Codex".
        var agent: String
        var status: String? = nil
        var summary: String? = nil
    }

    var ticketId: String
    var state: String
    /// "building", "triaging": the state as a person reads it.
    var words: String
    var waitingOnYou = false
    var running = false
    var queued = false
    /// What the open gate asks, and since when it waits.
    var question: String? = nil
    var gate: String? = nil
    var since: Date? = nil
    /// Why it stopped, in the machine's words.
    var reason: String? = nil
    /// You made it here and the machine didn't answer: why. It is shown, kept, and made again from your click.
    var unmade: String? = nil
    /// "Paused: $8.40 of its $8.00".
    var hold: String? = nil
    var spentUsd: Double? = nil
    var session: Session? = nil
    /// How it was made, when that was on this Mac.
    var made: TaskSource? = nil
    var moves: [Move] = []
    var actions: [Action] = []
    var clocks: [Clock] = []
    /// Why it was archived: "cancelled" is a draft that was moved to Done, "split" a ticket that became smaller ones.
    var archiveReason: String? = nil
    /// A change of yours is on its way.
    var isPending = false
    /// What you wrote that the machine's own value stands in the way of, by field.
    var conflicts: [Conflict] = []
    /// "LUNA-14", as the machine names it: nil without a project or a number.
    var identifier: String? = nil
    var project: Project? = nil
    var labels: [Label] = []
    var comments = 0
    var subtasks = 0
    var subtasksDone = 0
    /// The criteria that passed, of all of them.
    var criteriaDone = 0
    var criteriaTotal = 0
    /// The slice Build is on, of the plan's steps.
    var phase: Phase? = nil
    /// What its running stage does now ("Rebasing onto main"), and since when; nil while nothing runs.
    var activity: Activity? = nil
    /// What its Ship watch waits for: ready for you to merge, or the blockers; nil outside a running watch.
    var shipWait: ShipWait? = nil
    /// The latest Evidence Pack: how many media it holds and whether you rated it.
    var evidence: Evidence? = nil
    /// The pack's first media for the card's thumbnails, by the machine's href.
    var thumbs: [Thumb] = []
    /// The first check that failed on its pull request, by name.
    var failedCheck: String? = nil
    /// Triage's suggestion while some of it waits to be taken: the card's quiet chip.
    var suggestion: String? = nil
    /// Triage's priority, "P0" to "P3": read for display and ordering while no manual one is set, never sent back.
    var triagePriority: String? = nil
    /// Wall time of its stage runs so far (`workedMs`).
    var workedMs: Double? = nil
    /// The branch's diff against its base after the last writable run (`diff`).
    var diff: Diff? = nil
    /// Verifying's latest results (`tests`).
    var tests: Tests? = nil
    /// All its retries so far (`retries.total`).
    var retries: Int? = nil
    /// The tickets it waits for, by the machine's id (`dependsOn`). Nil when none.
    var dependsOn: [String]? = nil
    /// A split ticket's part (`splitPart`).
    var part: Part? = nil
    /// The engines its packs run on, in words, each once, sorted ("Claude Code", "Codex"). Nil: it chose none, so luna.yaml's apply.
    var engines: [String]? = nil
    /// Intake's size of the issue it came from, XS to XL (`classification.sizeBucket`).
    var size: String? = nil

    struct Project: Codable, Equatable, Sendable { var name: String; var prefix: String; var hue: Int }
    struct Label: Codable, Equatable, Sendable { var name: String; var hue: Int }
    struct Phase: Codable, Equatable, Sendable { var n: Int; var of: Int; var name: String }
    struct Activity: Codable, Equatable, Sendable { var label: String; var at: Date? }
    struct ShipWait: Codable, Equatable, Sendable { var ready: Bool; var why: String }
    struct Evidence: Codable, Equatable, Sendable { var count: Int; var seen: Bool }
    struct Thumb: Codable, Equatable, Sendable, Hashable { var href: String; var kind: String; var label: String }
    struct Diff: Codable, Equatable, Sendable { var added: Int; var removed: Int }
    struct Tests: Codable, Equatable, Sendable { var passed: Int; var total: Int }
    struct Part: Codable, Equatable, Sendable { var n: Int; var of: Int }

    /// Your text, as you wrote it, to send again or let go.
    struct Conflict: Codable, Equatable, Sendable, Identifiable {
        var id: String
        /// "title", "description": the field as the machine names it.
        var field: String
        var text: String
    }

    func action(_ id: String) -> Action? { actions.first { $0.id == id } }
    var isEnded: Bool { ["closed", "archived"].contains(state) }
    /// What an ended card says where the others have a check mark.
    var endedWord: String? { archiveReason == "cancelled" ? "Cancelled" : archiveReason == "split" ? "Split" : nil }
    /// The plan waits on your approval: "Ready for approval" on the card.
    var atPlanGate: Bool { state == "awaiting_approval" }
    var isStopped: Bool { ["escalated", "failed", "aborted", "paused_rate_limit"].contains(state) }
}

extension BoardStage: Codable {}

extension BoardTask {
    /// Its pull request's checks fail, as the machine or the PR says. Never for a done ticket.
    var checksFail: Bool { !isDone && (pullRequest?.checks == .failing || machine?.failedCheck != nil) }

    /// Ready, and only a person merges it now: a Ship watch that only watches and says ready,
    /// or a passing PR at the ship gate or in its watch.
    var readyToMerge: Bool {
        guard !isDone, let m = machine else { return false }
        return (m.shipWait?.ready == true && m.activity == nil)
            || (pullRequest?.checks == .passing && ["awaiting_ship", "pr_watch"].contains(m.state))
    }
}
