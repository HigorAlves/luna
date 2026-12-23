import SwiftUI
import BuddyEngine
import Charts
import LunaDesign

/// The study's Insights panel (`insights()`): the board's flow in a column beside it. Each part names the field it reads in a small
/// mono line, and a part the machine did not send is left out, never filled in.
struct BoardInsightsPanel: View {
    static let width: CGFloat = 300

    let insights: BoardInsights
    /// "every project", or the project's name.
    let scope: String
    /// A machine is behind the board; false is the App Store build and a Mac with none set up.
    let hasSource: Bool
    let reading: Bool
    let problem: String?
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            head
            Divider()
            if hasSource {
                ScrollView { sections.frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                connect
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(WindowChrome.hairline).frame(width: 1) }
    }

    // MARK: Head

    private var head: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.bar").font(.system(size: 13)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Insights").font(.system(size: 13, weight: .bold))
            Text("7 days · \(scope)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            CloseButton(action: onClose)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .accessibilityElement(children: .contain)
    }

    private struct CloseButton: View {
        let action: () -> Void
        @State private var hovered = false

        var body: some View {
            Button(action: action) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(hovered ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help("Close Insights")
            .accessibilityLabel("Close Insights")
        }
    }

    // MARK: No machine

    private var connect: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.bar").font(.system(size: 24)).foregroundStyle(.tertiary).accessibilityHidden(true)
            Text("Connect a Harness").font(.system(size: 13, weight: .semibold))
            Text("Insights reads the Luna machine's metrics. Without one there is nothing to count.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Parts

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(InspectorInk.approval).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(InspectorInk.approval.opacity(0.1), in: .rect(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 14).padding(.top, 12)
            } else if reading, !hasMetrics {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the machine").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.top, 12)
            }
            onBoard
            if !insights.closed.isEmpty || insights.mergesPerWeek != nil { closed }
            if insights.cycleMedianMs != nil || insights.cycleP90Ms != nil { cycle }
            if insights.firstPassBuild != nil || insights.firstPassVerify != nil { firstPass }
            if let spent = insights.spentTodayUsd { spend(spent) }
            if let busy = insights.slotsBusy, let max = insights.slotsMax { slots(busy: busy, max: max) }
            stateSince
        }
    }

    private var hasMetrics: Bool {
        insights.mergesPerWeek != nil || insights.cycleMedianMs != nil || insights.firstPassBuild != nil || insights.spentTodayUsd != nil
            || insights.slotsBusy != nil || !insights.closed.isEmpty
    }

    private func section<C: View>(_ title: String, trailing: String? = nil, source: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                BenchEyebrow(title)
                Spacer(minLength: 4)
                if let trailing { Text(trailing).font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary).monospacedDigit() }
            }
            .accessibilityAddTraits(.isHeader)
            content()
            if let source {
                Text(source).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    private func figure(_ value: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
            Text(words).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var onBoard: some View {
        let top = max(1, insights.onBoard.map(\.count).max() ?? 1)
        return section("On the board now", trailing: "\(insights.onBoard.reduce(0) { $0 + $1.count }) open", source: "GET /tasks · column, counted") {
            VStack(spacing: 5) {
                ForEach(insights.onBoard, id: \.stage) { row in
                    HStack(spacing: 8) {
                        Text(row.stage.name).font(.system(size: 11.5)).lineLimit(1).frame(width: 62, alignment: .leading)
                        BenchMeter(fraction: Double(row.count) / Double(top), height: 8)
                        Text("\(row.count)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.stage.name), \(row.count)")
                }
            }
        }
    }

    private var closed: some View {
        let days = insights.closed
        var source: [String] = []
        if !days.isEmpty { source.append("/metrics/series · days[].closed") }
        if insights.mergesPerWeek != nil { source.append("flow.mergesPerWeek") }
        return section("Closed per day", trailing: days.isEmpty ? nil : "\(days.count) days", source: source.joined(separator: " · ")) {
            if !days.isEmpty { closedChart(days) }
            HStack(alignment: .top, spacing: 10) {
                if !days.isEmpty { figure("\(insights.closedThisWeek)", "this week").frame(maxWidth: .infinity, alignment: .leading) }
                if let merges = insights.mergesPerWeek {
                    figure(merges.formatted(.number.precision(.fractionLength(0...1))), "merges a week").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The last seven days are the stronger bars.
    private func closedChart(_ days: [BoardInsights.Day]) -> some View {
        let recent = days.count - 7
        return Chart {
            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                BarMark(x: .value("Day", i), y: .value("Closed", day.closed), width: .ratio(0.8))
                    .foregroundStyle(ChartPalette.accent.opacity(i >= recent ? 0.65 : 0.3))
                    .cornerRadius(2)
            }
        }
        .chartYScale(domain: 0...Swift.max(1, days.map(\.closed).max() ?? 1))
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .frame(height: 56)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Closed per day, \(days.count) days: " + days.map { "\($0.closed)" }.joined(separator: ", "))
    }

    private var cycle: some View {
        section("Cycle time", source: "/metrics · cycleTimeMs.task") {
            HStack(alignment: .top, spacing: 10) {
                if let median = insights.cycleMedianMs { figure(BoardClocks.span(median / 1000), "median").frame(maxWidth: .infinity, alignment: .leading) }
                if let p90 = insights.cycleP90Ms { figure(BoardClocks.span(p90 / 1000), "p90").frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    private var firstPass: some View {
        section("First pass", trailing: "target \(BoardStageMenu.percent(BoardInsights.passTarget))", source: "/metrics · firstPassRate.implementing, .verifying") {
            HStack(alignment: .top, spacing: 10) {
                if let build = insights.firstPassBuild { pass("Build", build) }
                if let verify = insights.firstPassVerify { pass("Verify", verify) }
            }
        }
    }

    /// Met or short is a word and a symbol as well as a colour.
    private func pass(_ name: String, _ rate: Double) -> some View {
        let met = Int((rate * 100).rounded()) >= Int(BoardInsights.passTarget * 100)
        return VStack(alignment: .leading, spacing: 4) {
            figure(BoardStageMenu.percent(rate), name)
            Meter(value: rate, mark: BoardInsights.passTarget, ink: Bench.state(met ? .finished : .approval))
            Label(met ? "at target" : "below target", systemImage: met ? "checkmark" : "exclamationmark.triangle.fill")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) first pass \(BoardStageMenu.percent(rate)), \(met ? "at" : "below") the target")
    }

    private func spend(_ spent: Double) -> some View {
        section("Spend today", source: "/metrics · budget.spentTodayUsd" + (insights.dailyUsd != nil ? ", dailyUsd" : "")) {
            TicketBig(value: Bench.money(spent), words: insights.dailyUsd.map { "of \(Bench.money($0))" })
            if let daily = insights.dailyUsd, daily > 0 { Meter(value: spent / daily, mark: nil, ink: Bench.state(.working)) }
        }
    }

    private func slots(busy: Int, max: Int) -> some View {
        let waits = insights.waiting.map { " · \($0) wait\($0 == 1 ? "s" : "")" } ?? ""
        return section("Slots", source: "/metrics · queue.slots" + (insights.waiting != nil ? ", depth" : "")) {
            TicketBig(value: "\(busy)", words: "of \(max) busy\(waits)")
        }
    }

    private var stateSince: some View {
        Text("The oldest ticket in each stage needs \(Text("stateSince").font(.system(size: 11.5, design: .monospaced))) on the list.")
            .font(.system(size: 11.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .padding(.horizontal, 14).padding(.vertical, 12)
    }

    /// A bar from 0 to 1 on a track, with the target as a rule across it (the Floor's `OpsScoreBar`, which is not in every build).
    private struct Meter: View {
        let value: Double
        let mark: Double?
        let ink: Color

        var body: some View {
            Chart {
                BarMark(xStart: .value("From", 0.0), xEnd: .value("To", 1.0), y: .value("Row", "bar"), height: .ratio(0.5))
                    .foregroundStyle(ChartPalette.track)
                BarMark(xStart: .value("From", 0.0), xEnd: .value("Share", Swift.min(1.0, Swift.max(0.02, value))), y: .value("Row", "bar"), height: .ratio(0.5))
                    .foregroundStyle(ink)
                if let mark {
                    RuleMark(x: .value("Target", mark)).foregroundStyle(Color.primary.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            .chartXScale(domain: 0.0...1.0)
            .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            .frame(height: 14)
            .accessibilityHidden(true)
        }
    }
}
