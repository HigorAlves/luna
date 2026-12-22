import BuddyEngine
import Charts
import LunaDesign
import LunaMachine
import SwiftUI

/// The workbench's Overview: four tiles from `TicketWorkbench.overview` (one is left out when the data has none), each a button to the
/// tab that holds its detail, and the stage-by-stage gantt. Marks take the state colours; text takes `InspectorInk`.
struct TicketOverview: View {
    let overview: TicketWorkbench.Overview
    let onOpen: (TicketWorkbench.Tab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let tiles = Self.tiles(overview)
            if !tiles.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(tiles, id: \.self) { tile in tileView(tile) }
                }
            }
            if !overview.gantt.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Stage by stage").font(.system(size: 13, weight: .semibold))
                    TicketGantt(bars: overview.gantt)
                }
            }
        }
    }

    enum Tile: Hashable { case time, spend, quality, state }

    nonisolated static func tiles(_ o: TicketWorkbench.Overview) -> [Tile] {
        [o.time != nil ? .time : nil, o.spend != nil ? .spend : nil, o.quality != nil ? .quality : nil, o.state != nil ? .state : nil].compactMap { $0 }
    }

    @ViewBuilder private func tileView(_ tile: Tile) -> some View {
        switch tile {
        case .time: if let time = overview.time { TicketTimeTile(time: time) { onOpen(.runs) } }
        case .spend: if let spend = overview.spend { TicketSpendTile(spend: spend) { onOpen(.runs) } }
        case .quality: if let quality = overview.quality { TicketQualityTile(quality: quality) { onOpen(.tests) } }
        case .state: if let state = overview.state { TicketStateTile(state: state, onOpen: onOpen) }
        }
    }
}

/// A rounded, hairlined tile: an eyebrow, a big line, then its chart.
struct TicketTile<Content: View>: View {
    let eyebrow: String
    let headline: String
    var note: String?
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(eyebrow.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(.secondary)
                Text(headline).font(.system(size: 17, weight: .bold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let note { Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                content().padding(.top, 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
            .background(hovered ? WindowChrome.raised.opacity(0.7) : WindowChrome.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WindowChrome.hairline))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: - Time

struct TicketTimeTile: View {
    let time: TicketWorkbench.Time
    let action: () -> Void

    var body: some View {
        let parts = Self.parts(time)
        TicketTile(eyebrow: "Time", headline: Self.headline(time), note: Self.note(time), action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Chart(parts, id: \.name) { part in
                    BarMark(x: .value("Time", part.ms), y: .value("", "time")).foregroundStyle(by: .value("Part", part.name))
                }
                .chartForegroundStyleScale(domain: parts.map(\.name), range: parts.map(\.color))
                .chartLegend(.hidden).chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(height: 14)
                .clipShape(Capsule())
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(parts, id: \.name) { part in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 8, height: 8)
                            Text(part.name).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Text(TaskTimes.span(part.ms)).font(.system(size: 11.5)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    struct Part { let name: String; let ms: Int; let color: Color }

    nonisolated static func headline(_ time: TicketWorkbench.Time) -> String {
        time.onYouShare.map { "\(Int(($0 * 100).rounded())) % waited on you" } ?? TaskTimes.span(time.wallMs)
    }

    nonisolated static func note(_ time: TicketWorkbench.Time) -> String { "\(TaskTimes.span(time.wallMs)) from intake" }

    static func parts(_ time: TicketWorkbench.Time) -> [Part] {
        [Part(name: "Agents working", ms: time.agentsMs, color: Color(hex: BotState.working.hex)),
         Part(name: "Waiting on you", ms: time.onYouMs, color: Color(hex: BotState.approval.hex)),
         Part(name: "Waiting to start", ms: time.waitingForStartMs, color: ChartPalette.other)].filter { $0.ms > 0 }
    }
}

// MARK: - Spend

struct TicketSpendTile: View {
    let spend: TicketWorkbench.Spend
    let action: () -> Void

    var body: some View {
        TicketTile(eyebrow: "Spend", headline: Self.headline(spend), note: spend.share.map { "\(Int(($0 * 100).rounded())) % of the ceiling" }, action: action) {
            Chart {
                ForEach(Array(spend.cumulative.enumerated()), id: \.offset) { i, value in
                    AreaMark(x: .value("Run", i), y: .value("Cost", value)).foregroundStyle(Color(hex: BotState.working.hex).opacity(0.15))
                    LineMark(x: .value("Run", i), y: .value("Cost", value)).foregroundStyle(Color(hex: BotState.working.hex)).interpolationMethod(.linear)
                    PointMark(x: .value("Run", i), y: .value("Cost", value)).foregroundStyle(Color(hex: BotState.working.hex)).symbolSize(18)
                }
                if let ceiling = spend.ceilingUsd {
                    RuleMark(y: .value("Ceiling", ceiling)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Color(hex: BotState.approval.hex))
                }
            }
            .chartYScale(domain: 0...max(spend.ceilingUsd ?? 0, spend.totalUsd) * 1.15)
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height: 64)
        }
    }

    nonisolated static func headline(_ spend: TicketWorkbench.Spend) -> String {
        spend.ceilingUsd.map { "\(money(spend.totalUsd)) of \(money($0))" } ?? money(spend.totalUsd)
    }

    nonisolated static func money(_ usd: Double) -> String {
        usd == usd.rounded() ? "$\(Int(usd))" : "$" + String(format: "%.2f", usd)
    }
}

// MARK: - Quality

struct TicketQualityTile: View {
    let quality: TicketWorkbench.Quality
    let action: () -> Void

    var body: some View {
        let slices = Self.slices(quality)
        TicketTile(eyebrow: "Quality", headline: "\(quality.passed) of \(quality.passed + quality.failed + quality.pending) passed", action: action) {
            HStack(spacing: 14) {
                Chart(slices, id: \.name) { slice in
                    SectorMark(angle: .value("Cases", slice.count), innerRadius: .ratio(0.64), angularInset: 1).foregroundStyle(slice.color)
                }
                .frame(width: 66, height: 66)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(slices, id: \.name) { slice in
                        HStack(spacing: 6) {
                            Circle().fill(slice.color).frame(width: 7, height: 7)
                            Text("\(slice.count) \(slice.name.lowercased())").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }
                    if let coverage = quality.coveragePercent { Text("Coverage \(Int(coverage.rounded())) %").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                    if let score = quality.mutationScore { Text("Mutation \(Int(score.rounded()))" + (quality.mutationMin.map { " (needs \(Int($0.rounded())))" } ?? "")).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
            }
        }
    }

    struct Slice { let name: String; let count: Int; let color: Color }

    static func slices(_ q: TicketWorkbench.Quality) -> [Slice] {
        [Slice(name: "Passed", count: q.passed, color: Color(hex: BotState.finished.hex)), Slice(name: "Failed", count: q.failed, color: Color(hex: BotState.error.hex)),
         Slice(name: "Pending", count: q.pending, color: ChartPalette.other)].filter { $0.count > 0 }
    }
}

// MARK: - The state tile

struct TicketStateTile: View {
    let state: TicketWorkbench.StateTile
    let onOpen: (TicketWorkbench.Tab) -> Void

    var body: some View {
        switch state {
        case .checks(let passed, let total, let failed):
            TicketTile(eyebrow: "Checks", headline: "\(passed) of \(total) passed", note: failed.isEmpty ? nil : "Failing: " + failed.joined(separator: ", "), action: { onOpen(.pr) }) {
                TicketSegments(segments: Self.checks(passed: passed, total: total, failed: failed.count))
            }
        case .gauges(let gauges):
            TicketTile(eyebrow: "Budget", headline: gauges.first.map { Self.gauge($0) } ?? "Working", action: { onOpen(.runs) }) {
                VStack(spacing: 6) {
                    ForEach(gauges, id: \.name) { gauge in
                        if let limit = gauge.limit, limit > 0 {
                            Gauge(value: min(gauge.used, limit), in: 0...limit) { Text(gauge.name) } currentValueLabel: { Text(Self.gauge(gauge)) }
                                .gaugeStyle(.accessoryLinearCapacity).tint(Color(hex: BotState.working.hex)).font(.system(size: 11))
                        } else {
                            HStack { Text(gauge.name); Spacer(); Text(Self.number(gauge.used)).monospacedDigit() }.font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        case .criteria(let covered, let total):
            TicketTile(eyebrow: "Criteria", headline: "\(covered) of \(total) have a scenario", action: { onOpen(.plan) }) {
                TicketSegments(segments: [.init(name: "With a scenario", count: covered, color: Color(hex: BotState.finished.hex)),
                                          .init(name: "None yet", count: total - covered, color: Color(hex: BotState.approval.hex))])
            }
        case .retries(let stage, let runs, let failed):
            TicketTile(eyebrow: "Retries", headline: "\(TicketWords.state(stage).sentence) ran \(runs) \(runs == 1 ? "time" : "times")", note: failed > 0 ? "\(failed) failed" : nil, action: { onOpen(.runs) }) {
                TicketSegments(segments: [.init(name: "Failed", count: failed, color: Color(hex: BotState.error.hex)), .init(name: "Other", count: runs - failed, color: ChartPalette.other)])
            }
        }
    }

    nonisolated static func checks(passed: Int, total: Int, failed: Int) -> [TicketSegments.Segment] {
        [.init(name: "Passed", count: passed, color: Color(hex: BotState.finished.hex)), .init(name: "Failed", count: failed, color: Color(hex: BotState.error.hex)),
         .init(name: "Running", count: max(0, total - passed - failed), color: Color(hex: BotState.working.hex))]
    }

    nonisolated static func gauge(_ g: TicketWorkbench.Gauge) -> String {
        g.limit.map { "\(number(g.used)) of \(number($0))" } ?? number(g.used)
    }

    nonisolated static func number(_ n: Double) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", n / 1_000_000) : n >= 1000 ? "\(Int((n / 1000).rounded()))k" : n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", n)
    }
}

/// One horizontal bar split in parts, with a label under it; a part of none is left out.
struct TicketSegments: View {
    struct Segment { let name: String; let count: Int; let color: Color }
    let segments: [Segment]

    var body: some View {
        let shown = segments.filter { $0.count > 0 }
        VStack(alignment: .leading, spacing: 6) {
            Chart(shown, id: \.name) { segment in
                BarMark(x: .value("Count", segment.count), y: .value("", "all")).foregroundStyle(segment.color)
            }
            .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 12).clipShape(Capsule())
            HStack(spacing: 10) {
                ForEach(shown, id: \.name) { segment in
                    HStack(spacing: 4) {
                        Circle().fill(segment.color).frame(width: 7, height: 7)
                        Text("\(segment.count) \(segment.name.lowercased())").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - The gantt

/// Each stage pass as a bar on one time line, in order: waiting on you over it in amber, the current one in the working blue, and a
/// dashed mark where a pass went over its limit.
struct TicketGantt: View {
    let bars: [TicketWorkbench.Bar]

    var body: some View {
        let rows = Self.rows(bars)
        let total = rows.last?.end ?? 1
        HStack(alignment: .top, spacing: 8) {
            // Each name has its row's height, so the names and the bands of the chart cannot drift apart.
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(rows, id: \.id) { row in Text(row.label).font(.system(size: 11)).lineLimit(1).frame(height: Self.rowHeight) }
            }
            .fixedSize()
            chart(rows, total: total)
        }
    }

    static let rowHeight: CGFloat = 26

    private func chart(_ rows: [Row], total: Int) -> some View {
        Chart {
            ForEach(rows, id: \.id) { row in
                BarMark(xStart: .value("Start", row.start), xEnd: .value("End", row.end), y: .value("Stage", row.id), height: .fixed(14))
                    .foregroundStyle(row.current ? Color(hex: BotState.working.hex) : Color.primary.opacity(0.3)).cornerRadius(3)
                    .annotation(position: .trailing, spacing: 4) { Text(TaskTimes.span(row.durationMs)).font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit() }
                if row.waited > 0 {
                    BarMark(xStart: .value("Start", row.start), xEnd: .value("Waited", row.start + row.waited), y: .value("Stage", row.id), height: .fixed(14))
                        .foregroundStyle(Color(hex: BotState.approval.hex)).cornerRadius(3)
                }
                if let limit = row.limit, row.over {
                    RuleMark(x: .value("Limit", row.start + limit), yStart: .value("Stage", row.id), yEnd: .value("Stage", row.id))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [2, 2])).foregroundStyle(Color(hex: BotState.error.hex))
                }
            }
        }
        .chartYScale(domain: rows.map(\.id))
        // Room after the last bar for its duration.
        .chartXScale(domain: 0...Int(Double(total) * 1.16))
        .chartYAxis(.hidden)
        .chartXAxis(.hidden)
        .chartPlotStyle { $0.frame(height: CGFloat(rows.count) * Self.rowHeight) }
        .frame(height: CGFloat(rows.count) * Self.rowHeight)
    }

    struct Row { let id: String; let label: String; let start: Int; let end: Int; let durationMs: Int; let waited: Int; let limit: Int?; let over: Bool; let current: Bool }

    /// The bars one after the other. A pass too short to see keeps a floor of width, and says its real time after it.
    nonisolated static func rows(_ bars: [TicketWorkbench.Bar]) -> [Row] {
        let wall = max(1, bars.reduce(0) { $0 + $1.durationMs })
        var at = 0
        return bars.map { bar in
            let length = max(bar.durationMs, wall / 50)
            defer { at += length }
            let label = bar.pass.map { "\(bar.stage) · pass \($0)" } ?? bar.stage
            return Row(id: bar.id, label: label, start: at, end: at + length, durationMs: bar.durationMs, waited: min(bar.waitingOnYouMs, length), limit: bar.limitMs,
                       over: bar.limitMs.map { bar.durationMs > $0 } ?? false, current: bar.current)
        }
    }
}
