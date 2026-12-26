import Foundation

/// The ticket page's workbench (the right pane): its tabs, the one that opens first, and the Overview's tiles and gantt.
/// Pure: it reads a ticket, its detail and its timeline. A tile with no data is nil, never made up.
/// Question, Design, Result and Stopped are not tabs. Each is the gate's own content inside the tab it belongs to (`special`).
public struct TicketWorkbench: Equatable, Sendable {
    public typealias Tab = TicketStory.Tab

    public struct TabItem: Equatable, Sendable {
        public let tab: Tab
        /// Runs, files, cases or artifacts; nil where the data gives none.
        public let count: Int?
    }

    /// A state's own view. It shows inside `specialTab`.
    public enum Special: Equatable, Sendable { case question, design, result, stopped }

    public struct Time: Equatable, Sendable {
        public let agentsMs: Int
        public let onYouMs: Int
        public let waitingForStartMs: Int
        public let wallMs: Int
        /// onYou of the wall clock; nil while the wall clock is zero.
        public let onYouShare: Double?
    }

    public struct Spend: Equatable, Sendable {
        /// The running total after each run that has a cost, by start.
        public let cumulative: [Double]
        public let totalUsd: Double
        public let ceilingUsd: Double?
        /// total of the ceiling; nil with no ceiling.
        public let share: Double?
    }

    public struct Quality: Equatable, Sendable {
        public let passed: Int
        public let failed: Int
        public let pending: Int
        /// Percent of the added lines that tests cover; nil with no coverage.
        public let coveragePercent: Double?
        public let mutationScore: Double?
        public let mutationMin: Double?
    }

    public struct Gauge: Equatable, Sendable {
        public let name: String
        public let used: Double
        public let limit: Double?
    }

    public enum StateTile: Equatable, Sendable {
        case checks(passed: Int, total: Int, failed: [String])
        case gauges([Gauge])
        case criteria(covered: Int, total: Int)
        case retries(stage: String, runs: Int, failed: Int)
    }

    public struct Bar: Equatable, Sendable, Identifiable {
        public let id: String
        public let stage: String
        /// Set when the stage was entered more than once: 1, 2, ...
        public let pass: Int?
        public let durationMs: Int
        public let waitingOnYouMs: Int
        public let limitMs: Int?
        public let current: Bool
    }

    /// One stage's time over all its passes, for "where the time went".
    public struct StageTime: Equatable, Sendable, Identifiable {
        /// The machine's name: Intake, Triage, Plan, Build, Verify, Evidence, Ship, Done.
        public let stage: String
        /// How many times the ticket entered it.
        public let passes: Int
        /// The passes' durations added up.
        public let totalMs: Int
        /// The part of `totalMs` that waited on you.
        public let onYouMs: Int
        /// The ticket is in it now.
        public let current: Bool
        /// A pass went over its own limit: a limit is per pass, so the sum is never held against it.
        public let over: Bool
        public var id: String { stage }
    }

    public struct Overview: Equatable, Sendable {
        public let time: Time?
        public let spend: Spend?
        public let quality: Quality?
        public let state: StateTile?
        public let gantt: [Bar]
        /// One row a stage, in journey order; a stage never reached, or one that took no time and is not now (Done at the end), is left out.
        public let byStage: [StageTime]
    }

    public let tabs: [TabItem]
    public let special: Special?
    /// The tab that holds the special view; it is always in `tabs`.
    public let specialTab: Tab?
    public let overview: Overview

    /// `diffFiles` is the changed files, when the page has loaded the diff.
    public init(_ ticket: MachineTicket, _ detail: TicketDetail?, timeline: TaskTimeline? = nil, diffFiles: Int? = nil) {
        let detail = detail.flatMap { $0.task.id == ticket.id ? $0 : nil }
        let hasPr = detail.map { $0.pr != nil || $0.ship?.pr != nil } ?? false || ticket.session?.pr != nil
        let special: Special? = ticket.isStopped ? .stopped : ticket.state == "awaiting_design" ? .design : ticket.asksQuestion ? .question : ticket.isResult ? .result : nil
        let host: Tab? = switch special {
        case .stopped: .runs
        case .design: .evidence
        case .result: hasPr ? .pr : .overview
        case .question: .overview
        case nil: nil
        }

        var present: [Tab: Int?] = [.overview: nil]
        if ticket.atPlanGate || detail?.plan != nil || detail?.latest("awaiting_approval") != nil { present[.plan] = .some(nil) }
        if diffFiles != nil || ticket.card.diff != nil || ticket.card.branch != nil || ticket.session?.branch != nil || detail?.pr?.headRef != nil { present[.changes] = .some(diffFiles) }
        if let cases = detail?.tests?.cases, !cases.isEmpty {
            present[.tests] = .some(cases.count)
        } else if !ticket.atPlanGate, PlanPage.hasCases(detail) {
            present[.tests] = .some(nil)
        }
        if let artifacts = detail?.artifacts, !artifacts.isEmpty {
            present[.evidence] = .some(artifacts.count)
        } else if ticket.card.evidence != nil {
            present[.evidence] = .some(nil)
        }
        if hasPr { present[.pr] = .some(nil) }
        if let runs = detail?.runs, !runs.isEmpty { present[.runs] = .some(runs.count) }
        if let host, present[host] == nil { present[host] = .some(nil) }

        let order: [Tab] = [.overview, .plan, .changes, .tests, .evidence, .pr, .runs]
        tabs = order.compactMap { tab in present[tab].map { TabItem(tab: tab, count: $0) } }
        self.special = special
        specialTab = host
        overview = Self.overview(ticket, detail, timeline)
    }

    /// What the page opens on; Overview when the wanted tab is missing.
    public static func opening(_ ticket: MachineTicket, _ detail: TicketDetail?, timeline: TaskTimeline? = nil, diffFiles: Int? = nil) -> Tab {
        let bench = TicketWorkbench(ticket, detail, timeline: timeline, diffFiles: diffFiles)
        let wanted: Tab = switch ticket.state {
        case "closed", "archived", "done": .overview
        case _ where ticket.isStopped: .runs
        case "awaiting_approval": .plan
        case "awaiting_test_check": .tests
        case "awaiting_design": .evidence
        case _ where ticket.asksQuestion: .overview
        case _ where ticket.isResult || ticket.state == "ci_watch": .pr
        default: .overview
        }
        return bench.tabs.contains { $0.tab == wanted } ? wanted : .overview
    }

    /// The tab that shows what a section of the page's tab strip showed; a section with no tab of its own is Overview.
    public static func tab(for section: TicketSection) -> Tab {
        switch section {
        case .review, .plan: .plan
        case .diff: .changes
        case .tests: .tests
        case .evidence, .design: .evidence
        case .pr, .result: .pr
        case .runs, .stopped: .runs
        case .detail, .activity, .timeline, .engines, .question: .overview
        }
    }

    // MARK: Overview

    private static func overview(_ ticket: MachineTicket, _ detail: TicketDetail?, _ timeline: TaskTimeline?) -> Overview {
        Overview(time: time(timeline), spend: spend(ticket, detail), quality: quality(detail), state: stateTile(ticket, detail), gantt: gantt(timeline),
                 byStage: byStage(timeline))
    }

    /// The journey's order; a stage the machine names that is not in it comes after, as first met.
    static let journey = ["Intake", "Triage", "Plan", "Build", "Verify", "Evidence", "Ship", "Done"]

    private static func byStage(_ timeline: TaskTimeline?) -> [StageTime] {
        guard let stages = timeline?.stages, !stages.isEmpty else { return [] }
        var names: [String] = []
        for stage in stages where !names.contains(stage.stage) { names.append(stage.stage) }
        let ordered = names.sorted { a, b in (journey.firstIndex(of: a) ?? journey.count, names.firstIndex(of: a) ?? 0) < (journey.firstIndex(of: b) ?? journey.count, names.firstIndex(of: b) ?? 0) }
        return ordered.compactMap { name in
            let passes = stages.filter { $0.stage == name }
            let total = passes.reduce(0) { $0 + $1.durationMs }, current = passes.contains { $0.current }
            guard total > 0 || current else { return nil }
            return StageTime(stage: name, passes: passes.count, totalMs: total, onYouMs: passes.reduce(0) { $0 + $1.waitingOnYouMs }, current: current,
                             over: passes.contains { pass in pass.limitMs.map { pass.durationMs > $0 } ?? false })
        }
    }

    private static func time(_ timeline: TaskTimeline?) -> Time? {
        guard let t = timeline?.totals else { return nil }
        return Time(agentsMs: t.agentsMs, onYouMs: t.onYouMs, waitingForStartMs: t.waitingForStartMs, wallMs: t.wallMs,
                    onYouShare: t.wallMs > 0 ? Double(t.onYouMs) / Double(t.wallMs) : nil)
    }

    private static func spend(_ ticket: MachineTicket, _ detail: TicketDetail?) -> Spend? {
        let costed = (detail?.runs ?? []).enumerated().filter { $0.element.costUsd != nil }
            .sorted { a, b in
                let (x, y) = (date(a.element.startedAt), date(b.element.startedAt))
                return x != y ? x < y : a.offset < b.offset
            }
        guard !costed.isEmpty else { return nil }
        var total = 0.0
        let cumulative = costed.map { total += $0.element.costUsd ?? 0; return total }
        let ceiling = ticket.ceilingUsd
        return Spend(cumulative: cumulative, totalUsd: total, ceilingUsd: ceiling, share: ceiling.flatMap { $0 > 0 ? total / $0 : nil })
    }

    private static func quality(_ detail: TicketDetail?) -> Quality? {
        guard let tests = detail?.tests else { return nil }
        let coverage = tests.coverage.flatMap { $0.added > 0 ? Double($0.covered) / Double($0.added) * 100 : nil }
        return Quality(passed: tests.totals.passed, failed: tests.totals.failed, pending: tests.totals.pending, coveragePercent: coverage,
                       mutationScore: tests.mutation?.score, mutationMin: tests.mutation?.min)
    }

    private static func stateTile(_ ticket: MachineTicket, _ detail: TicketDetail?) -> StateTile? {
        if ticket.isStopped { return retries(detail) }
        if ticket.atPlanGate {
            guard let page = PlanPage(ticket, detail), !page.criteria.isEmpty else { return nil }
            return .criteria(covered: page.criteria.count { !$0.scenarios.isEmpty }, total: page.criteria.count)
        }
        if ticket.isResult || ticket.state == "ci_watch", let checks = detail?.pr?.checks, checks.total > 0 {
            return .checks(passed: checks.passed, total: checks.total, failed: checks.failed)
        }
        if ticket.isUnderWay, let budget = detail?.progress?.budget {
            var gauges = [Gauge(name: "Iterations", used: budget.iterations, limit: budget.limits?.max_iterations)]
            if let tokens = budget.tokens { gauges.append(Gauge(name: "Tokens", used: tokens, limit: budget.limits?.max_tokens)) }
            gauges.append(Gauge(name: "Minutes", used: budget.minutes, limit: budget.limits?.max_minutes))
            return .gauges(gauges)
        }
        return nil
    }

    /// The runs of the stage that ran last; a run failed when its status or its outcome says so.
    private static func retries(_ detail: TicketDetail?) -> StateTile? {
        let runs = (detail?.runs ?? []).enumerated().sorted { a, b in
            let (x, y) = (date(a.element.startedAt), date(b.element.startedAt))
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        guard let last = runs.last else { return nil }
        let same = runs.filter { $0.stage == last.stage }
        return .retries(stage: last.stage, runs: same.count, failed: same.count { $0.status == "failed" || $0.outcome == "failed" })
    }

    private static func gantt(_ timeline: TaskTimeline?) -> [Bar] {
        guard let stages = timeline?.stages else { return [] }
        let totals = Dictionary(stages.map { ($0.stage, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        return stages.map { stage in
            seen[stage.stage, default: 0] += 1
            return Bar(id: stage.id, stage: stage.stage, pass: totals[stage.stage, default: 1] > 1 ? seen[stage.stage] : nil, durationMs: stage.durationMs,
                       waitingOnYouMs: stage.waitingOnYouMs, limitMs: stage.limitMs, current: stage.current)
        }
    }

    private static func date(_ text: String?) -> Date { MachineDate.read(text) ?? .distantFuture }
}

extension TicketStory.Tab {
    /// The section that picks it. Review stands in for Plan at the plan's gate.
    public func section(atPlanGate: Bool) -> TicketSection {
        switch self {
        case .overview: .detail
        case .plan: atPlanGate ? .review : .plan
        case .changes: .diff
        case .tests: .tests
        case .evidence: .evidence
        case .pr: .pr
        case .runs: .runs
        }
    }
}
