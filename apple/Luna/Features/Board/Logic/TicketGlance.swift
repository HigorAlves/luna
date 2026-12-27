import Foundation
import LunaMachine

/// What the ticket sidebar says of a ticket, in words: one card, the stage strip, the rows that are true, the properties and the
/// activity. Pure; a line nothing supports is left out, never made up.
struct TicketGlance: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case plain, good, warn, bad }
    /// The colour of the card's glyph and eyebrow (`StateInk`'s names).
    enum Ink: Equatable, Sendable { case working, approval, question, error, finished, ratelimit, idle }

    struct Chip: Equatable, Sendable {
        var text: String
        var tone: Tone
    }

    struct Clock: Equatable, Sendable {
        var text: String
        var tone: Tone
    }

    struct Card: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case unmade, hold, stopped, rateLimit
            case planApproval, questions, duplicate, setup, designSignOff, testApproval, shipDecision, reviewToPost, memoryRules
            case session, watching, queued, working, done, draft
            /// A state none of the others says anything of.
            case resting
        }
        var kind: Kind
        var ink: Ink
        var symbol: String
        var eyebrow: String
        var headline: String
        var body: String?
        var second: String?
        /// A question's recommended answer.
        var suggestion: String?
        /// What needs a look and does not wait on you: never the ring.
        var chips: [Chip] = []
        /// The view says it as "for 18m", "since 14m", "3h ago".
        var since: Date?
        /// The gate's clock while it waits on you.
        var clock: Clock?
        /// The amber ring: only when the ticket waits on you.
        var waits = false
        var opensPage: TicketSection?
        var linkTitle: String?
    }

    struct Row: Identifiable, Equatable, Sendable {
        /// The order they show in.
        enum Kind: Int, Equatable, Sendable, CaseIterable { case pullRequest, criteria, evidence, changes, plan, subtasks, stack, parts, spent, clock, jira }
        let kind: Kind
        let label: String
        let value: String
        var detail: String?
        var tone = Tone.plain
        var meter: Double?
        var meterTone: Tone?
        /// Where its chevron opens the page; nil for Jira (Luna's Jira) and for the parent ticket of a stack.
        let section: TicketSection?
        var id: Kind { kind }
    }

    enum Property: Equatable, Sendable { case priority, estimate, due, planned, labels, kindType, engine, branch }

    var card: Card
    var stages: [TaskJourney.Step]
    var stageLine: String?
    var stack: TicketStack?
    var rows: [Row]
    var shown: [Property]
    /// The empty ones a person may set.
    var add: [Property]
    /// Triage's open suggestion, while it waits to be taken.
    var suggestedEstimate: String?
    var suggestedLabels: [String] = []
    /// Why nothing can be changed now; the card keeps its kind.
    var offline: String?

    nonisolated static func make(ticket: MachineTicket, detail: TicketDetail?, task: BoardTask, journey: TaskTimeline?, pull: GitPull?,
                                 tickets: [String: MachineTicket], offline: String?, now: Date) -> TicketGlance {
        let detail = detail.flatMap { $0.task.id == ticket.id ? $0 : nil }
        let facts = PullFacts.of(pull, detail, ticket)
        let card = card(ticket, detail, task, journey, facts, tickets, now)
        let stages = TaskJourney.steps(journey, column: ticket.column)
        let suggestion = ticket.card.record?.suggestion.flatMap { $0.isOpen ? $0 : nil }
        var glance = TicketGlance(card: card, stages: stages, stageLine: stageLine(ticket, card, stages, now), stack: TicketStack.of(ticket, in: tickets),
                                  rows: rows(ticket, detail, journey, facts, tickets, task, now), shown: [], add: [], offline: offline)
        (glance.shown, glance.add) = properties(ticket, detail, task)
        glance.suggestedEstimate = suggestion.flatMap { $0.pending.contains(.estimateMinutes) ? $0.estimateMinutes.map { BoardLogic.duration(minutes: $0) } : nil }
        glance.suggestedLabels = suggestion.flatMap { $0.pending.contains(.labels) ? $0.labels : nil } ?? []
        return glance
    }

    /// What Activity shows: every entry of every stage but the waiting bands, newest first.
    nonisolated static func entries(_ timeline: TaskTimeline) -> [TaskTimeline.Entry] {
        timeline.stages.flatMap(\.entries).filter { $0.kind != .waitingOnYou && $0.kind != .waitingForStart }.sorted { $0.at > $1.at }
    }

    nonisolated static func activity(_ journey: TaskTimeline?, limit: Int = 4) -> [TaskTimeline.Entry] {
        journey.map { Array(entries($0).prefix(limit)) } ?? []
    }

    /// The card's time: "for 18m" while it runs, "since 14m" while it stays, "3h ago" once it happened.
    nonisolated static func when(_ card: Card, now: Date) -> String? {
        guard let since = card.since else { return nil }
        let span = TaskTimes.span(Int(max(0, now.timeIntervalSince(since)) * 1000))
        switch card.kind {
        case .working, .queued: return "for \(span)"
        case .stopped, .done, .unmade: return "\(span) ago"
        default: return "since \(span)"
        }
    }

    /// The card's offline line: what Luna cannot do, and when it last read.
    nonisolated static func offlineLine(_ why: String, reachable: Bool, readAt: Date?, now: Date) -> String {
        guard !reachable else { return why }
        return "Can't reach the Harness" + (readAt.map { " · last read \(BoardLogic.ago($0, now: now))" } ?? "")
    }

    // MARK: - The pull request, from whichever read has it

    private struct PullFacts {
        enum Checks { case passing, failing, pending, none }
        enum Review { case approved, changes, none }
        var number: Int
        var merged = false
        var base: String?
        var checks = Checks.none
        var passed = 0
        var total = 0
        var failed: [String] = []
        var running: [String] = []
        var review = Review.none
        var conflicts = false
        var threads = 0

        static func of(_ pull: GitPull?, _ detail: TicketDetail?, _ ticket: MachineTicket) -> PullFacts? {
            var out: PullFacts
            if let pull {
                let p = pull.pr, c = pull.checks
                out = PullFacts(number: p.number, base: p.base.isEmpty ? nil : p.base, checks: c.state == .success ? .passing : c.state == .failure ? .failing : c.state == .pending ? .pending : .none,
                                passed: c.passed, total: c.total, failed: c.failed.map(\.name), running: c.all.filter { $0.verdict == .pending }.map(\.name),
                                review: p.review == .approved ? .approved : p.review == .changesRequested ? .changes : .none, conflicts: p.hasConflicts || p.mergeState == .dirty, threads: p.unresolvedThreads)
            } else if let pr = detail?.pr {
                out = PullFacts(number: pr.number, merged: pr.state == .merged, base: pr.baseRef, checks: pr.checks.map { $0.state == .passing ? .passing : $0.state == .failing ? .failing : $0.state == .pending ? .pending : .none } ?? .none,
                                passed: pr.checks?.passed ?? 0, total: pr.checks?.total ?? 0, failed: pr.checks?.failed ?? [],
                                review: pr.reviewDecision == .approved ? .approved : pr.reviewDecision == .changesRequested ? .changes : .none, conflicts: pr.mergeable == .conflicting, threads: pr.unresolvedThreads ?? 0)
            } else if let pr = detail?.ship?.pr {
                out = PullFacts(number: pr.number)
            } else if let pr = ticket.session?.pr {
                let c = ticket.session?.checks
                out = PullFacts(number: pr.number, merged: pr.state == "merged", checks: c.map { $0.state == "passing" ? .passing : $0.state == "failing" ? .failing : $0.state == "pending" ? .pending : .none } ?? .none,
                                passed: c?.passed ?? 0, total: c?.total ?? 0)
            } else { return nil }
            if detail?.pr?.state == .merged { out.merged = true }
            return out
        }
    }

    // MARK: - The card

    private nonisolated static func card(_ ticket: MachineTicket, _ detail: TicketDetail?, _ task: BoardTask, _ journey: TaskTimeline?, _ facts: PullFacts?,
                                         _ tickets: [String: MachineTicket], _ now: Date) -> Card {
        let updated = ticket.updatedAt.flatMap(TaskTimes.date)
        let gateClock = BoardClocks.cardClock(task, now: now).map { Clock(text: BoardClocks.text($0), tone: $0.tone == .over ? .bad : $0.tone == .warn ? .warn : .plain) }
        if let why = task.machine?.unmade {
            return Card(kind: .unmade, ink: .error, symbol: "exclamationmark.triangle", eyebrow: "Not made", headline: "The Harness didn't make it", body: why)
        }
        if let hold = ticket.hold, !ticket.isEnded {
            return Card(kind: .hold, ink: .ratelimit, symbol: "pause.circle", eyebrow: hold.kind == "budget" ? "Budget spent" : "Paused", headline: task.machine?.hold ?? "Paused",
                        since: updated, waits: ticket.waitingOnYou)
        }
        if ticket.state == "paused_rate_limit" {
            let page = StoppedPage(ticket, detail)
            return Card(kind: .rateLimit, ink: .ratelimit, symbol: "hourglass", eyebrow: "Paused", headline: page.head, second: page.resumesAt.map { "Resumes at \($0)" }, since: updated, waits: ticket.waitingOnYou)
        }
        if ticket.isStopped {
            let page = StoppedPage(ticket, detail)
            let second = [page.how, page.resumesAt.map { "Retry goes back to \($0)" }].compactMap { $0 }.joined(separator: " · ")
            return Card(kind: .stopped, ink: .error, symbol: "exclamationmark.triangle", eyebrow: "Stopped", headline: stoppedHeadline(page.head), body: page.sentence ?? page.summary,
                        second: second.isEmpty ? nil : second, since: updated, clock: gateClock, waits: true)
        }
        if let question = TicketWords.question(ticket, detail), let gate = gate(ticket) {
            var card = Card(kind: gate.kind, ink: gate.ink, symbol: gate.ink == .question ? "questionmark.circle" : "hourglass", eyebrow: gate.eyebrow, headline: question, clock: gateClock, waits: true)
            switch gate.kind {
            case .planApproval:
                let page = PlanPage(ticket, detail)
                card.body = page?.brief
                card.second = page.flatMap(planLine)
                (card.opensPage, card.linkTitle) = (.review, "Review the plan")
            case .questions:
                let questions = QuestionPage(ticket, detail).questions
                card.body = questions.first?.text
                card.suggestion = questions.first?.recommended
                if questions.count > 1 { card.second = "+\(questions.count - 1) more question\(questions.count == 2 ? "" : "s")" }
                if questions.count > 1 { (card.opensPage, card.linkTitle) = (.question, "Answer all") }
            case .reviewToPost:
                (card.opensPage, card.linkTitle) = (.result, "Read the review")
            case .designSignOff:
                let design = detail.flatMap(DesignPage.init)
                if (design.map { ($0.frames.flatMap(\.findings) + $0.other).contains { $0.settled == nil } } ?? false) { (card.opensPage, card.linkTitle) = (.design, "Review design") }
            default: break
            }
            return card
        }
        if let session = ticket.session, !ticket.isEnded {
            let asks = ticket.waitingOnYou || session.status == .waiting
            return Card(kind: .session, ink: asks ? .approval : .working, symbol: "terminal", eyebrow: "In a session", headline: "\(TaskRunWords.agentName(session.agent)) holds it",
                        body: session.summary, since: session.reportedAt.flatMap(TaskTimes.date), waits: ticket.waitingOnYou)
        }
        let wait = TaskRunWords.shipWait(ticket)
        if !ticket.waitingOnYou, ["pr_watch", "ci_watch"].contains(ticket.state) || (ticket.state == "awaiting_ship" && wait != nil) {
            var chips: [Chip] = []
            if facts?.review == .changes { chips.append(Chip(text: "Changes asked", tone: .warn)) }
            if facts?.checks == .failing || ticket.failedCheck != nil { chips.append(Chip(text: "Checks failing", tone: .bad)) }
            if facts?.conflicts == true { chips.append(Chip(text: "Conflicts", tone: .bad)) }
            let review = facts.flatMap { $0.review == .changes ? "A reviewer asked for changes" : $0.review == .approved ? "Approved" : nil }
            let second = [review, facts.flatMap { $0.threads > 0 ? threadsOpen($0.threads) : nil }].compactMap { $0 }.joined(separator: " · ")
            return Card(kind: .watching, ink: wait?.ready == true ? .finished : .working, symbol: "eye", eyebrow: ticket.state == "ci_watch" ? "Watching checks" : "Watching the PR",
                        headline: wait.map { $0.ready ? "Ready to merge" : $0.why } ?? (ticket.state == "ci_watch" ? "Waiting for the checks" : "Waiting on GitHub"),
                        second: second.isEmpty ? nil : second, chips: chips, since: wait.flatMap { TaskTimes.date($0.at) })
        }
        if ticket.queued, !ticket.running {
            let last = journey?.stages.flatMap(\.entries).max { $0.at < $1.at }
            return Card(kind: .queued, ink: .idle, symbol: "clock", eyebrow: "Queued", headline: "Waits for a free slot", second: last?.queuePosition.map { "\(ordinal($0)) in line" }, since: last?.queuePosition == nil ? nil : last.flatMap { TaskTimes.date($0.at) })
        }
        if ticket.isUnderWay {
            let run = detail?.running
            let who = TaskRunWords.engineName(run?.engine) ?? ticket.session.map { TaskRunWords.agentName($0.agent) }
            let second = [who, TaskRunWords.model(run?.modelId)].compactMap { $0 }.joined(separator: " · ")
            return Card(kind: .working, ink: .working, symbol: "circle.dotted", eyebrow: "Working · \(ticket.column.rawValue)",
                        headline: TaskRunWords.activity(ticket)?.label ?? TaskRunWords.card(ticket, detail, now: now)?.lead ?? TicketWords.state(ticket.state).sentence,
                        second: second.isEmpty ? nil : second, since: ticket.runningSince.flatMap(TaskTimes.date))
        }
        if ticket.isEnded || ticket.state == "done" { return done(ticket, journey, facts, tickets) }
        if ticket.state == "draft" {
            return Card(kind: .draft, ink: .idle, symbol: "circle", eyebrow: "Not started", headline: "Start it when it is ready", body: ticket.description.flatMap { $0.isEmpty ? nil : $0 },
                        since: ticket.createdAt.flatMap(TaskTimes.date))
        }
        return Card(kind: .resting, ink: .idle, symbol: "circle", eyebrow: ticket.column.rawValue, headline: TicketWords.state(ticket.state).sentence, waits: ticket.waitingOnYou)
    }

    /// The card's eyebrow already says "Stopped": the headline starts at the reason.
    nonisolated static func stoppedHeadline(_ head: String) -> String {
        for prefix in ["Stopped · ", "Stopped: "] where head.hasPrefix(prefix) {
            let rest = String(head.dropFirst(prefix.count))
            return rest.prefix(1).uppercased() + rest.dropFirst()
        }
        return head
    }

    private nonisolated static func gate(_ ticket: MachineTicket) -> (kind: Card.Kind, ink: Ink, eyebrow: String)? {
        switch ticket.state {
        case "awaiting_approval": (.planApproval, .approval, TicketWords.approvalEyebrow(ticket))
        case "awaiting_test_check": (.testApproval, .approval, "Test approval")
        case "awaiting_design": (.designSignOff, .approval, TicketWords.approvalEyebrow(ticket))
        case "awaiting_setup": ticket.asksDedup ? (.duplicate, .question, "Duplicate?") : (.setup, .question, "Setup")
        case "awaiting_answers": (.questions, .question, "Questions")
        case "awaiting_ship": TicketWords.postsReview(ticket) ? (.reviewToPost, .approval, TicketWords.approvalEyebrow(ticket)) : (.shipDecision, .approval, TicketWords.approvalEyebrow(ticket))
        case "reviewing_memory": (.memoryRules, .approval, "Memory rules")
        default: nil
        }
    }

    /// "5 steps · risk medium · 1 criterion has no scenario".
    private nonisolated static func planLine(_ page: PlanPage) -> String? {
        var parts: [String] = []
        if !page.steps.isEmpty { parts.append("\(page.steps.count) step\(page.steps.count == 1 ? "" : "s")") }
        if let level = page.riskLevel { parts.append("risk \(level)") }
        if !page.gaps.isEmpty { parts.append(page.gaps.count == 1 ? "1 criterion has no scenario" : "\(page.gaps.count) criteria have no scenario") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private nonisolated static func done(_ ticket: MachineTicket, _ journey: TaskTimeline?, _ facts: PullFacts?, _ tickets: [String: MachineTicket]) -> Card {
        var card = Card(kind: .done, ink: .finished, symbol: "checkmark.circle", eyebrow: "Closed", headline: ticket.reason ?? "Closed", since: ticket.card.completedAt.flatMap(TaskTimes.date))
        if facts?.merged == true {
            card.eyebrow = "Merged"
            card.headline = "Merged as #\(facts?.number ?? 0)" + (facts?.base.map { " into \($0)" } ?? "")
        } else if ticket.state == "archived" {
            card.ink = .idle
            if ticket.card.archiveReason == "cancelled" {
                card.eyebrow = "Cancelled"
                card.headline = "Moved to Done before it started"
            } else if ticket.card.archiveReason == "split" {
                let parts = ticket.card.splitInto.count
                card.eyebrow = "Split"
                card.headline = parts > 0 ? "Split into \(parts) tickets" : "Split into smaller tickets"
            } else {
                card.eyebrow = "Archived"
                card.headline = ticket.card.mergedInto.map { "Duplicate of " + (tickets[$0]?.identifier ?? String($0.prefix(8))) }
                    ?? TicketWords.archiveReasons.first { $0.id == ticket.card.archiveReason }?.title ?? "Archived"
            }
        }
        if let totals = journey?.totals, totals.wallMs > 0 {
            card.second = "Took \(TaskTimes.span(totals.wallMs))" + (totals.onYouMs > 0 ? " · \(TaskTimes.span(totals.onYouMs)) of it waiting on you" : "")
        }
        return card
    }

    private nonisolated static func ordinal(_ n: Int) -> String {
        let suffix = (11...13).contains(n % 100) ? "th" : ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]
        return "\(n)\(suffix)"
    }

    private nonisolated static func threadsOpen(_ n: Int) -> String { "\(n) thread\(n == 1 ? "" : "s") open" }

    // MARK: - The strip

    private nonisolated static func stageLine(_ ticket: MachineTicket, _ card: Card, _ stages: [TaskJourney.Step], _ now: Date) -> String? {
        let stage = ticket.column.rawValue
        func ago(_ date: Date?) -> String? { date.map { TaskTimes.span(Int(max(0, now.timeIntervalSince($0)) * 1000)) + " ago" } }
        let passes = stages.first { $0.state == .now }?.passes ?? 0
        let back = passes > 1 ? (passes == 2 ? "went back once" : "went back \(passes - 1) times") : nil
        if ticket.isEnded { return ago(card.since ?? ticket.updatedAt.flatMap(TaskTimes.date)).map { "Done · \(["split", nil].contains(ticket.card.archiveReason) ? card.eyebrow.lowercased() : "archived") \($0)" } }
        if ticket.isStopped { return [stage, back, ago(card.since).map { "stopped \($0)" }].compactMap { $0 }.joined(separator: " · ") }
        if ticket.waitingOnYou {
            let since = ticket.card.clocks?.gate?.since.flatMap { TaskTimes.hour($0) }.map { " since \($0)" } ?? ""
            return [stage, back, "waiting on you" + since].compactMap { $0 }.joined(separator: " · ")
        }
        if card.kind == .watching { return "\(stage) · " + (ticket.state == "ci_watch" ? "watching the checks" : "watching the pull request") }
        if ticket.column == .build, let phase = ticket.buildPhase { return "Build · \(phase.n) of \(phase.of) · \(phase.name)" }
        return nil
    }

    // MARK: - The rows

    private nonisolated static func rows(_ ticket: MachineTicket, _ detail: TicketDetail?, _ journey: TaskTimeline?, _ facts: PullFacts?, _ tickets: [String: MachineTicket],
                                         _ task: BoardTask, _ now: Date) -> [Row] {
        let rail = TicketSection.rail(ticket, detail)
        // A row opens the first section its page has, else Detail: never a tab the page lacks.
        func open(_ wanted: TicketSection...) -> TicketSection { wanted.first(where: rail.contains) ?? .detail }
        var out: [Row] = []

        if let p = facts {
            var parts: [String] = []
            if p.threads > 0 { parts.append(threadsOpen(p.threads)) }
            if let name = p.failed.first { parts.append("\(name) failed") } else if let name = p.running.first { parts.append("\(name) is running") }
            if p.conflicts { parts.append("conflicts with \(p.base ?? "its base")") }
            let tone: Tone = p.merged ? .good : p.checks == .failing || p.conflicts ? .bad : p.checks == .pending || p.review == .changes || p.threads > 0 ? .warn : p.checks == .passing && p.review == .approved ? .good : .plain
            let value = p.merged ? "#\(p.number) · merged" : p.total > 0 ? "#\(p.number) · \(p.passed) of \(p.total) checks" : "#\(p.number)"
            out.append(Row(kind: .pullRequest, label: "Pull request", value: value, detail: p.merged || parts.isEmpty ? nil : parts.joined(separator: " · "), tone: tone, section: open(.pr)))
        }

        if ticket.atPlanGate, let page = PlanPage(ticket, detail), !page.criteria.isEmpty {
            let gaps = page.gaps.count
            out.append(Row(kind: .criteria, label: "Criteria", value: "\(page.criteria.count)" + (gaps > 0 ? " · \(gaps) \(gaps == 1 ? "has" : "have") no scenario" : ""), tone: gaps > 0 ? .warn : .plain, section: open(.review)))
        } else {
            let status = detail?.criteriaStatus ?? []
            let total = status.isEmpty ? ticket.criteriaTotal : status.count
            let done = status.isEmpty ? ticket.criteriaDone : status.count { $0.verdict == .pass }
            let failing = status.count { $0.verdict == .fail }
            if total > 0 {
                let tone: Tone = failing > 0 ? .bad : done == total ? .good : .plain
                out.append(Row(kind: .criteria, label: "Criteria", value: "\(done) of \(total)" + (failing > 0 ? " · \(failing) failing" : ""), tone: tone,
                               meter: Double(done) / Double(total), meterTone: tone == .plain ? nil : tone, section: open(.tests)))
            }
        }

        // A case not run is not a failure: "ran" is what passed or failed, and the total is every case.
        let totals = detail?.tests?.totals
        let passed = totals?.passed ?? ticket.card.tests?.passed ?? 0
        let failed = totals?.failed ?? 0
        let pending = totals?.pending ?? 0
        let all = totals.map { $0.passed + $0.failed + $0.pending } ?? ticket.card.tests?.total ?? 0
        let ran = totals == nil ? all : passed + failed
        let captures = ticket.evidenceSummary?.count ?? 0
        if ran > 0 || captures > 0 {
            let tests = ran > 0 ? "\(passed) of \(all) passed" + (pending > 0 ? " · \(pending) not run" : "") : nil
            let value = [tests, captures > 0 ? "\(captures) capture\(captures == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: " · ")
            out.append(Row(kind: .evidence, label: "Evidence", value: value, tone: failed > 0 ? .bad : ran > 0 && pending == 0 && passed == all ? .good : .plain, section: open(.evidence, .tests)))
        }

        if let diff = ticket.card.diff { out.append(Row(kind: .changes, label: "Changes", value: "+\(diff.added) −\(diff.removed)", section: .diff)) }

        if !ticket.atPlanGate, let plan = detail?.plan {
            let state = plan.state == .approved ? "approved" : plan.state == .sentBack ? "sent back" : "waiting"
            out.append(Row(kind: .plan, label: "Plan", value: "v\(plan.version) · \(plan.steps.count) step\(plan.steps.count == 1 ? "" : "s") · \(state)",
                           tone: plan.state == .approved ? .good : plan.state == .sentBack ? .warn : .plain, section: open(.plan)))
        }

        if ticket.subtaskCount > 0 {
            out.append(Row(kind: .subtasks, label: "Subtasks", value: "\(ticket.subtasksDone) of \(ticket.subtaskCount)", tone: ticket.subtasksDone == ticket.subtaskCount ? .good : .plain, section: .detail))
        }

        if let stack = TicketStack.of(ticket, in: tickets) {
            let names = stack.chain.map { $0 == ticket.id ? "this" : tickets[$0]?.identifier ?? String($0.prefix(8)) }
            out.append(Row(kind: .stack, label: "Stack", value: names.joined(separator: " → "), detail: stack.pending ? "rebase pending" : nil, tone: stack.pending ? .warn : .plain, section: nil))
        }

        if !ticket.card.splitInto.isEmpty {
            let merged = ticket.card.splitInto.count { tickets[$0]?.state == "closed" }
            out.append(Row(kind: .parts, label: "Parts", value: "\(ticket.card.splitInto.count) parts · \(merged) merged", section: .detail))
        } else if let part = ticket.card.splitPart {
            let waits = Set((ticket.dependsOn + ticket.card.dependsOn).compactMap { tickets[$0]?.card.splitPart?.n }).sorted()
            out.append(Row(kind: .parts, label: "Parts", value: "Part \(part.n) of \(part.of)" + (waits.isEmpty ? "" : " · waits for part " + waits.map(String.init).joined(separator: ", ")),
                           tone: waits.isEmpty ? .plain : .warn, section: .detail))
        }

        let spent = detail?.spentUsd ?? ticket.spentUsd ?? ticket.session?.costUsd
        if let spent, spent > 0, let words = TaskRunWords.spend(spent, ticket.ceilingUsd) {
            let runs = detail?.runs.count ?? 0
            let share = ticket.ceilingUsd.flatMap { $0 > 0 ? spent / $0 : nil }
            out.append(Row(kind: .spent, label: "Spent", value: words + (runs > 0 ? " · \(runs) run\(runs == 1 ? "" : "s")" : ""),
                           tone: ticket.hold != nil ? .bad : (share ?? 0) >= 0.8 ? .warn : .plain, meter: share, section: open(.engines, .runs)))
        }

        let late = TaskClocks.lines(ticket, stage: ticket.column.rawValue, now: now).filter { $0.label != "Waiting on you" && $0.tone != .plain }
        if let line = late.first(where: { $0.tone == .over }) ?? late.first {
            out.append(Row(kind: .clock, label: "Clock", value: "\(line.label) \(line.value)", tone: line.tone == .over ? .bad : .warn, section: .timeline))
        }

        if let jira = ticket.card.jira {
            out.append(Row(kind: .jira, label: "Jira", value: [jira.key, jira.status].compactMap { $0 }.joined(separator: " · "), tone: jira.blocked == nil ? .plain : .warn, section: nil))
        }
        return out.sorted { $0.kind.rawValue < $1.kind.rawValue }
    }

    // MARK: - The properties

    private nonisolated static func properties(_ ticket: MachineTicket, _ detail: TicketDetail?, _ task: BoardTask) -> (shown: [Property], add: [Property]) {
        let has: [(Property, Bool)] = [(.estimate, task.estimateMinutes != nil), (.due, task.dueAt != nil), (.planned, task.day != nil),
                                       (.labels, !ticket.labelRefs.isEmpty || !task.labels.isEmpty)]
        let picked = !(detail?.runs.isEmpty ?? true) || detail?.engines.contains { $0.ranOn != nil } == true || !ticket.card.engines.isEmpty
        var shown: [Property] = [.priority] + has.filter(\.1).map(\.0)
        if task.kind != .task || ticket.card.record != nil { shown.append(.kindType) }
        if picked { shown.append(.engine) }
        if task.branch != nil { shown.append(.branch) }
        return (shown, has.filter { !$0.1 }.map(\.0))
    }
}
