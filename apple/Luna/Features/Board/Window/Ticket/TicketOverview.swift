import AppKit
import BuddyEngine
import Charts
import LunaDesign
import LunaMachine
import SwiftUI

/// The workbench's Overview (the study's `overviewTab`): Time and Spend as two big tiles, then up to four small ones in one row (the
/// tests, the plan's risk, the change's size, and what matters now: the stage's own tile, else the pull request, else the evidence),
/// each a button to the tab that holds its detail; then where the time went, stage by stage. Marks take the state colours; text takes
/// `InspectorInk`.
struct TicketOverview: View {
    let overview: TicketWorkbench.Overview
    let ticket: MachineTicket
    let detail: TicketDetail?
    /// The pull request's facts: the live read's, else the detail's.
    let pr: TaskPr?
    /// The change as read for the Changes tab: the small tile's lines and files.
    let diff: TicketDiff?
    let onOpen: (TicketWorkbench.Tab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let risk = PlanPage(ticket, detail)?.riskLevel
            let changes = diff.flatMap { $0.files.isEmpty ? nil : $0 }
            let evidence = ticket.card.evidence.flatMap { $0.scenarios.isEmpty ? nil : $0 }
            let big = Self.tiles(overview)
            let small = Self.small(quality: overview.quality != nil, state: overview.state != nil, risk: risk != nil, changes: changes != nil, pr: pr != nil, evidence: evidence != nil)
            if !big.isEmpty {
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        tileView(big[0])
                        if big.count > 1 { tileView(big[1]) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
                .padding(.bottom, small.isEmpty ? 22 : 12)
            }
            if !small.isEmpty {
                // Equal widths, and one height: the row's tallest.
                HStack(alignment: .top, spacing: 12) {
                    ForEach(small, id: \.self) { smallView($0, risk: risk, changes: changes, evidence: evidence).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 22)
            }
            if !overview.byStage.isEmpty {
                BenchSection(title: "Where the time went, stage by stage") { TicketStageTimes(stages: overview.byStage) }
            }
        }
    }

    enum Tile: Hashable { case time, spend }
    enum Small: Hashable { case tests, risk, changes, now, pr, evidence }

    nonisolated static func tiles(_ o: TicketWorkbench.Overview) -> [Tile] {
        [o.time != nil ? .time : nil, o.spend != nil ? .spend : nil].compactMap { $0 }
    }

    /// The small row, at most four: the tests, the risk, the change, then what matters now (the stage's own tile, else the pull
    /// request), then the evidence when a place is left.
    nonisolated static func small(quality: Bool, state: Bool, risk: Bool, changes: Bool, pr: Bool, evidence: Bool) -> [Small] {
        let now: Small? = state ? .now : pr ? .pr : nil
        return Array([quality ? .tests : nil, risk ? .risk : nil, changes ? .changes : nil, now, evidence ? .evidence : nil].compactMap { $0 }.prefix(4))
    }

    @ViewBuilder private func tileView(_ tile: Tile) -> some View {
        switch tile {
        case .time: if let time = overview.time { TicketTimeTile(time: time, stages: overview.byStage, done: ticket.isEnded || ticket.state == "done") { onOpen(.runs) } }
        case .spend: if let spend = overview.spend { TicketSpendTile(spend: spend, runs: detail?.runs.count ?? spend.cumulative.count) { onOpen(.runs) } }
        }
    }

    @ViewBuilder private func smallView(_ tile: Small, risk: String?, changes: TicketDiff?, evidence: TicketEvidence?) -> some View {
        switch tile {
        case .tests: if let quality = overview.quality { TicketQualityTile(quality: quality, working: ticket.isUnderWay) { onOpen(.tests) } }
        case .risk: if let risk { TicketRiskTile(level: risk) { onOpen(.plan) } }
        case .changes: if let changes { TicketChangesTile(diff: changes) { onOpen(.changes) } }
        case .now: if let state = overview.state { TicketStateTile(state: state, ticket: ticket, detail: detail, pr: pr, onOpen: onOpen) }
        case .pr: if let pr { TicketPullTile(pr: pr) { onOpen(.pr) } }
        case .evidence: if let evidence { TicketScenariosTile(evidence: evidence) { onOpen(.evidence) } }
        }
    }
}

/// A rounded, hairlined tile (the study's `.tile`): an eyebrow, the tab it opens at the right, then its body.
struct TicketTile<Content: View>: View {
    let eyebrow: String
    let opens: TicketWorkbench.Tab
    /// A small tile: the chevron alone at the right, the tab's name on hover.
    var compact = false
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    BenchEyebrow(eyebrow)
                    Spacer(minLength: 6)
                    HStack(spacing: 4) {
                        if !compact { Text(TicketWorkbenchView.name(opens)) }
                        Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 11.5)).foregroundStyle(hovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                }
                .padding(.bottom, 6)
                content()
            }
            .padding(EdgeInsets(top: 10, leading: 13, bottom: 12, trailing: 13))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(WindowChrome.raised, in: RoundedRectangle(cornerRadius: TicketPageMetrics.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: TicketPageMetrics.cardRadius, style: .continuous).strokeBorder(hovered ? Color.primary.opacity(0.26) : Bench.ring))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Opens \(TicketWorkbenchView.name(opens))")
    }
}

/// A tile's big figure in 19 and its few words after it in 12 (the study's `.tbig`).
struct TicketBig: View {
    let value: String
    var words: String?

    var body: some View {
        Text("\(Text(value).font(.system(size: 19, weight: .semibold)))\(Text(words.map { "  " + $0 } ?? "").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary))")
            .monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Time

struct TicketTimeTile: View {
    let time: TicketWorkbench.Time
    let stages: [TicketWorkbench.StageTime]
    let done: Bool
    let action: () -> Void

    var body: some View {
        let parts = Self.parts(time)
        TicketTile(eyebrow: "Time", opens: .runs, action: action) {
            TicketBig(value: TaskTimes.span(time.wallMs), words: done ? "from intake to done" : "so far")
            BenchStack(parts: parts.map { .init(value: Double($0.ms), color: $0.color) }, height: 12, radius: 3).padding(.top, 8)
            HStack(spacing: 10) {
                ForEach(parts, id: \.name) { BenchKey(color: $0.color, label: $0.name, value: TaskTimes.span($0.ms)) }
            }
            .padding(.top, 6)
            if let longest = Self.longest(stages) {
                Group {
                    if let held = Self.held(stages) {
                        Text("Longest stage: \(Text(longest.stage).fontWeight(.semibold).foregroundStyle(.primary)), \(TaskTimes.span(longest.totalMs)). It waited on you most in \(Text(held.stage).fontWeight(.semibold).foregroundStyle(.primary)), \(TaskTimes.span(held.onYouMs)).")
                    } else {
                        Text("Longest stage: \(Text(longest.stage).fontWeight(.semibold).foregroundStyle(.primary)), \(TaskTimes.span(longest.totalMs)).")
                    }
                }
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
        }
    }

    struct Part { let name: String; let ms: Int; let color: Color }

    static func parts(_ time: TicketWorkbench.Time) -> [Part] {
        [Part(name: "Agents", ms: time.agentsMs, color: Bench.state(.working)),
         Part(name: "On you", ms: time.onYouMs, color: Bench.state(.approval)),
         Part(name: "To start", ms: time.waitingForStartMs, color: ChartPalette.other)].filter { $0.ms > 0 }
    }

    nonisolated static func longest(_ stages: [TicketWorkbench.StageTime]) -> TicketWorkbench.StageTime? { stages.max { $0.totalMs < $1.totalMs } }
    nonisolated static func held(_ stages: [TicketWorkbench.StageTime]) -> TicketWorkbench.StageTime? { stages.filter { $0.onYouMs > 0 }.max { $0.onYouMs < $1.onYouMs } }
}

// MARK: - The half tiles

/// The plan's risk as the Plan tab's shield: its icon and colour by level, the word under it.
struct TicketRiskTile: View {
    let level: String
    let action: () -> Void

    var body: some View {
        TicketTile(eyebrow: "Risk", opens: .plan, compact: true, action: action) {
            VStack(spacing: 6) {
                Image(systemName: TicketPlanTab.riskSymbol(level)).font(.system(size: 36, weight: .medium))
                    .symbolRenderingMode(.hierarchical).foregroundStyle(TicketPlanTab.riskInk(level))
                    .accessibilityHidden(true)
                Text(TicketPlanWords.risk(level).words).font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The change's size: lines added and removed, a bar of the two, the files.
struct TicketChangesTile: View {
    let diff: TicketDiff
    let action: () -> Void

    var body: some View {
        TicketTile(eyebrow: "Changes", opens: .changes, compact: true, action: action) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("+\(diff.added)").foregroundStyle(InspectorInk.added)
                    Text("−\(diff.removed)").foregroundStyle(InspectorInk.removed)
                }
                .font(.system(size: 19, weight: .semibold)).monospacedDigit()
                BenchStack(parts: [.init(value: Double(diff.added), color: Bench.state(.finished)), .init(value: Double(diff.removed), color: Bench.state(.error))], height: 6, radius: 3)
                    .frame(maxWidth: 140)
                Text("\(diff.files.count) file\(diff.files.count == 1 ? "" : "s")" + (diff.truncated == true ? ", list cut" : ""))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The pull request when no stage tile speaks for it: its number and state, its checks, the review.
struct TicketPullTile: View {
    let pr: TaskPr
    let action: () -> Void

    var body: some View {
        TicketTile(eyebrow: "Pull request", opens: .pr, compact: true, action: action) {
            TicketBig(value: "#\(pr.number)", words: pr.draft == true ? "draft" : pr.state.flatMap { $0 == .unknown ? nil : $0.rawValue })
            if let checks = pr.checks, checks.total > 0 {
                BenchStack(parts: TicketStateTile.checks(passed: checks.passed, total: checks.total, failed: checks.failed.count), height: 6, radius: 3).padding(.top, 8)
                Text("checks \(checks.passed) of \(checks.total)").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().padding(.top, 4)
            }
            if let chip = TicketStateTile.review(pr.reviewDecision) { chip.padding(.top, 6) }
        }
    }
}

/// The evidence's scenarios: how many passed, as a meter.
struct TicketScenariosTile: View {
    let evidence: TicketEvidence
    let action: () -> Void

    var body: some View {
        let passed = evidence.scenarios.count { $0.result == "pass" }, total = evidence.scenarios.count
        TicketTile(eyebrow: "Evidence", opens: .evidence, compact: true, action: action) {
            TicketBig(value: "\(passed) of \(total)", words: "scenarios passed")
            BenchMeter(fraction: Double(passed) / Double(max(1, total)), color: passed == total ? Bench.state(.finished) : Bench.state(.error), height: 6).padding(.top, 8)
        }
    }
}

// MARK: - Spend

struct TicketSpendTile: View {
    let spend: TicketWorkbench.Spend
    let runs: Int
    let action: () -> Void

    var body: some View {
        TicketTile(eyebrow: "Spend", opens: .runs, action: action) {
            TicketBig(value: Bench.money(spend.totalUsd), words: spend.ceilingUsd.map { "of the \(Bench.money($0)) ceiling · \(runs) runs" } ?? "\(runs) run\(runs == 1 ? "" : "s")")
            Chart {
                ForEach(Array(spend.cumulative.enumerated()), id: \.offset) { i, value in
                    AreaMark(x: .value("Run", i), y: .value("Cost", value)).foregroundStyle(Bench.state(.working).opacity(0.13))
                    LineMark(x: .value("Run", i), y: .value("Cost", value)).foregroundStyle(Bench.state(.working)).lineStyle(StrokeStyle(lineWidth: 1.7)).interpolationMethod(.linear)
                }
                if let last = spend.cumulative.last {
                    PointMark(x: .value("Run", spend.cumulative.count - 1), y: .value("Cost", last)).foregroundStyle(Bench.state(.working)).symbolSize(28)
                }
                if let ceiling = spend.ceilingUsd {
                    RuleMark(y: .value("Ceiling", ceiling)).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3])).foregroundStyle(Bench.state(.error))
                }
            }
            .chartYScale(domain: 0...max(spend.ceilingUsd ?? 0, spend.totalUsd) * 1.1)
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height: 66).padding(.top, 8)
            HStack(spacing: 10) {
                BenchKey(color: Bench.state(.working), label: "spent, run by run", line: true)
                if spend.ceilingUsd != nil { BenchKey(color: Bench.state(.error), label: "ceiling", line: true) }
            }
            .padding(.top, 6)
        }
    }
}

// MARK: - Quality

struct TicketQualityTile: View {
    let quality: TicketWorkbench.Quality
    var working = false
    let action: () -> Void

    var body: some View {
        let total = quality.passed + quality.failed + quality.pending
        TicketTile(eyebrow: "Tests", opens: .tests, compact: true, action: action) {
            BenchDonut(parts: Self.parts(passed: quality.passed, failed: quality.failed, pending: quality.pending, working: working), size: 56, thickness: 7, center: "\(total)")
            VStack(alignment: .leading, spacing: 2) {
                if let coverage = quality.coveragePercent {
                    Text("\(Text("\(Int(coverage.rounded())) %").fontWeight(.semibold).foregroundStyle(.primary)) of new lines covered")
                }
                if let score = quality.mutationScore {
                    Text("mutation \(Self.plain(score))" + (quality.mutationMin.map { " of min \(Self.plain($0))" } ?? ""))
                }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    static func parts(passed: Int, failed: Int, pending: Int, working: Bool) -> [BenchDonut.Part] {
        [.init(label: "Passed", value: passed, color: Bench.state(.finished)), .init(label: working ? "Red" : "Failed", value: failed, color: Bench.state(.error)),
         .init(label: "Pending", value: pending, color: ChartPalette.other)]
    }

    /// "0.82", "71.5": the machine's own number, never more than two decimals.
    nonisolated static func plain(_ n: Double) -> String {
        n.formatted(FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US")))
    }
}

// MARK: - The state tile

struct TicketStateTile: View {
    let state: TicketWorkbench.StateTile
    let ticket: MachineTicket
    let detail: TicketDetail?
    let pr: TaskPr?
    let onOpen: (TicketWorkbench.Tab) -> Void

    var body: some View {
        switch state {
        case .checks(let passed, let total, let failed):
            TicketTile(eyebrow: "Checks", opens: .pr, compact: true, action: { onOpen(.pr) }) {
                TicketBig(value: "\(passed) of \(total)", words: "passed" + (pr?.state == .merged ? " · merged" : ""))
                BenchStack(parts: Self.checks(passed: passed, total: total, failed: failed.count), height: 6, radius: 3).padding(.vertical, 8)
                    .help(failed.isEmpty ? "" : "Failing: " + failed.joined(separator: ", "))
                if let chip = Self.review(pr?.reviewDecision) { chip }
                if let line = Self.threads(pr) { Text(line).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
            }
        case .gauges(let gauges):
            TicketTile(eyebrow: "Progress", opens: .runs, compact: true, action: { onOpen(.runs) }) {
                VStack(alignment: .leading, spacing: 9) {
                    let all = gauges.map { Optional($0) } + (detail?.progress.map { $0.scenarios.isEmpty ? [] : [nil] } ?? [])
                    ForEach(Array(all.enumerated()), id: \.offset) { _, gauge in cell(gauge) }
                }
                .padding(.top, 2)
            }
        case .criteria(let covered, let total):
            TicketTile(eyebrow: "Criteria", opens: .plan, compact: true, action: { onOpen(.plan) }) {
                TicketBig(value: "\(covered) of \(total)", words: "have a scenario")
                BenchMeter(fraction: Double(covered) / Double(max(1, total)), color: covered == total ? Bench.state(.finished) : Bench.state(.approval), height: 6).padding(.top, 8)
            }
        case .retries:
            let runs = detail?.runs ?? []
            let bad = runs.count(where: TicketRunsTab.failed)
            TicketTile(eyebrow: "Retries", opens: .runs, compact: true, action: { onOpen(.runs) }) {
                TicketBig(value: "\(runs.count) runs", words: "\(bad) failed or stopped")
                BenchStack(parts: [.init(value: Double(runs.count - bad), color: Bench.neutral), .init(value: Double(bad), color: Bench.state(.error))], height: 6, radius: 3).padding(.top, 8)
            }
        }
    }

    /// A budget's gauge, or the scenarios' (nil): green and red so far.
    @ViewBuilder private func cell(_ gauge: TicketWorkbench.Gauge?) -> some View {
        if let gauge {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(gauge.name)
                    Spacer(minLength: 4)
                    Text(Self.number(gauge.used)).monospacedDigit()
                    if let limit = gauge.limit { Text("of \(Self.number(limit))").foregroundStyle(.tertiary).monospacedDigit() }
                }
                .font(.system(size: 11.5))
                if let limit = gauge.limit, limit > 0 {
                    let f = gauge.used / limit
                    BenchMeter(fraction: f, color: f >= 1 ? Bench.state(.error) : f >= 0.8 ? Bench.state(.approval) : Bench.state(.working), height: 6)
                }
            }
        } else if let progress = detail?.progress {
            let red = progress.scenarios.count { $0.state == "red" }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("Scenarios")
                    Spacer(minLength: 4)
                    Text("\(progress.green) green · \(red) red").monospacedDigit()
                }
                .font(.system(size: 11.5))
                BenchStack(parts: [.init(value: Double(progress.green), color: Bench.state(.finished)), .init(value: Double(red), color: Bench.state(.error))], height: 6, radius: 3)
            }
        }
    }

    nonisolated static func checks(passed: Int, total: Int, failed: Int) -> [BenchStack.Part] {
        [.init(value: Double(passed), color: Color(hex: BotState.finished.hex)), .init(value: Double(max(0, total - passed - failed)), color: Color(hex: BotState.working.hex).opacity(0.55)),
         .init(value: Double(failed), color: Color(hex: BotState.error.hex))]
    }

    static func review(_ decision: TaskPr.ReviewDecision?) -> BenchChip? {
        switch decision {
        case .approved?: BenchChip(text: "Approved", tone: .good)
        case .changesRequested?: BenchChip(text: "Changes asked", tone: .warn)
        case .reviewRequired?: BenchChip(text: "Review required", tone: .plain)
        default: nil
        }
    }

    /// "0 threads open · 1 fix round".
    nonisolated static func threads(_ pr: TaskPr?) -> String? {
        let parts = [pr?.unresolvedThreads.map { "\($0) thread\($0 == 1 ? "" : "s") open" }, pr?.fixRounds.map { "\($0) fix round\($0 == 1 ? "" : "s")" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    nonisolated static func number(_ n: Double) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", n / 1_000_000) : n >= 1000 ? "\(Int((n / 1000).rounded()))k" : n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", n)
    }
}

/// Horizontal bars with a label column and the value after each bar (the study's `barsH`).
struct BenchBars: View {
    struct Row { let label: String; let value: Double; let color: Color; let text: String; var note: String? = nil }
    let rows: [Row]
    var label: CGFloat = 88
    var max: Double? = nil
    var rowHeight: CGFloat = 21
    var bar: CGFloat = 11

    var body: some View {
        let top = Swift.max(max ?? rows.map(\.value).max() ?? 1, .ulpOfOne)
        GeometryReader { g in
            let room = Swift.max(0, g.size.width - label - 110)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        Text(row.label).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).frame(width: label, alignment: .leading)
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(row.color).frame(width: Swift.max(2, room * row.value / top), height: bar)
                        Text("\(Text(row.text).fontWeight(.medium))\(Text(row.note.map { " " + $0 } ?? "").foregroundStyle(.secondary))").font(.system(size: 11.5)).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .frame(height: rowHeight)
                }
            }
        }
        .frame(height: CGFloat(rows.count) * rowHeight)
    }
}

// MARK: - Where the time went

/// One row a stage, from one left edge on one scale (the longest stage is the full width): the time in the stage in grey, or blue for the
/// stage it is in now, then the part that waited on you in amber; the total after the bar, in red with a mark when a pass went over its
/// limit. A stage under a minute is a 2 pt tick.
struct TicketStageTimes: View {
    let stages: [TicketWorkbench.StageTime]
    static let gap: CGFloat = 2
    static let barHeight: CGFloat = 14
    /// A stage narrower than this keeps its words for the "Also" line and its hover.
    static let labelled: CGFloat = 46
    @State private var lineWidth: CGFloat = 0

    var body: some View {
        let widths = Self.widths(stages.map(\.totalMs), room: lineWidth - Self.gap * CGFloat(max(0, stages.count - 1)))
        let unlabelled = stages.indices.filter { widths[$0] < Self.labelled }.map { stages[$0] }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(Array(stages.enumerated()), id: \.element.id) { i, stage in segment(stage, width: widths[i]) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lineWidth = $0 }
            WrapLayout(spacing: 10) {
                // The stages too narrow for their words get a key with their colour, so every part of the bar is named.
                if lineWidth > 0 { ForEach(unlabelled) { BenchKey(color: Self.color($0.stage), label: $0.stage, value: TaskTimes.span($0.totalMs)) } }
                BenchKey(color: Bench.state(.approval), label: "waiting on you")
                if stages.contains(where: \.current) {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).strokeBorder(Color.primary, lineWidth: 1.5).frame(width: 9, height: 9)
                        Text("now").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11.5))
                }
            }
        }
    }

    /// One stage on the line: its part of the bar (waiting on you at its end), its name and time under it when they fit.
    private func segment(_ stage: TicketWorkbench.StageTime, width: CGFloat) -> some View {
        let you = stage.totalMs < 60_000 ? 0 : width * CGFloat(stage.onYouMs) / CGFloat(max(1, stage.totalMs))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                Rectangle().fill(Self.color(stage.stage)).frame(width: max(0, width - you))
                if you > 0 { Rectangle().fill(Bench.state(.approval)).frame(width: you) }
            }
            .frame(width: width, height: Self.barHeight)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay { if stage.current { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.primary, lineWidth: 1.5) } }
            if width >= Self.labelled {
                VStack(alignment: .leading, spacing: 1) {
                    Text(stage.stage).font(.system(size: 12)).lineLimit(1)
                    HStack(spacing: 3) {
                        Text(TaskTimes.span(stage.totalMs) + (stage.passes > 1 ? " · \(stage.passes) passes" : "")).lineLimit(1)
                            .foregroundStyle(stage.over ? AnyShapeStyle(InspectorInk.removed) : AnyShapeStyle(.secondary))
                        if stage.over { Image(systemName: "exclamationmark").font(.system(size: 9, weight: .bold)).foregroundStyle(InspectorInk.removed) }
                    }
                    .font(.system(size: 11)).monospacedDigit()
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(.rect)
        .help(Self.help(stage))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.help(stage))
    }

    /// A colour a stage keeps on the line, light and dark.
    static func color(_ stage: String) -> Color {
        let (light, dark) = hexes(stage)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(Color(hex: dark)) : NSColor(Color(hex: light)) })
    }

    /// Categorical, one for each stage, never amber (waiting on you) or red (over a limit).
    nonisolated static func hexes(_ stage: String) -> (light: String, dark: String) {
        switch stage {
        case "Intake": ("#8f8b84", "#7a7770")
        case "Triage": ("#7b66c9", "#8f7ad8")
        case "Plan": ("#3f74d9", "#5b8def")
        case "Build": ("#1f9aab", "#3fb6c6")
        case "Verify": ("#2f9a66", "#4cb782")
        case "Evidence": ("#bb5598", "#d36fb0")
        case "Ship": ("#5a5fc9", "#7c80e6")
        case "Done": ("#a8a59e", "#5c5a55")
        default: ("#b4b2ab", "#5c5a55")
        }
    }

    /// Each stage's width on one line of `room` points: by its time, but never under `least`, so a short stage still shows.
    nonisolated static func widths(_ ms: [Int], room: CGFloat, least: CGFloat = 6) -> [CGFloat] {
        guard !ms.isEmpty, room > 0 else { return ms.map { _ in 0 } }
        let total = CGFloat(max(1, ms.reduce(0, +)))
        let shares = ms.map { room * CGFloat(max(0, $0)) / total }
        let small = Set(shares.indices.filter { shares[$0] < least })
        guard !small.isEmpty, CGFloat(small.count) * least < room else { return shares }
        let rest = room - CGFloat(small.count) * least, big = shares.indices.filter { !small.contains($0) }.reduce(0) { $0 + shares[$1] }
        return shares.indices.map { small.contains($0) ? least : big > 0 ? shares[$0] / big * rest : 0 }
    }

    /// "Verify: 4 passes, 12h 36m, 2h of it waiting on you; a pass went over its limit".
    nonisolated static func help(_ s: TicketWorkbench.StageTime) -> String {
        var line = "\(s.stage): " + (s.passes > 1 ? "\(s.passes) passes, " : "") + TaskTimes.span(s.totalMs)
        if s.onYouMs > 0 { line += ", \(TaskTimes.span(s.onYouMs)) of it waiting on you" }
        if s.current { line += ", now" }
        if s.over { line += "; a pass went over its limit" }
        return line
    }
}
