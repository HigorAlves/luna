import BuddyEngine
import Charts
import LunaDesign
import LunaMachine
import SwiftUI

/// The Runs tab, as the study's `runsTab` draws it: what was spent, a bar a run in its stage's colour (a failed one faded, a red dot over
/// it) with the running total as a line and the ceiling as a dashed rule; then the runs as a table, a failed run with a red edge and its
/// error on a second line. The engines follow it in the workbench.
struct TicketRunsTab: View {
    let runs: [TicketRun]
    let ceiling: Double?
    /// The row the keys picked.
    let row: Int
    let width: CGFloat
    let onPick: (Int) -> Void

    var body: some View {
        if runs.isEmpty {
            TicketNote("Nothing ran yet.").padding(.bottom, 22)
        } else {
            spend
            table
        }
    }

    // MARK: Spend

    @ViewBuilder private var spend: some View {
        let points = Self.points(runs)
        if points.contains(where: { $0.cost > 0 }) {
            let total = points.last?.total ?? 0
            let stages = Self.stages(points)
            BenchSection(title: "Spend") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(Bench.money(total)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        Text(ceiling.map { "of the \(Bench.money($0)) ceiling · \(runs.count) runs" } ?? "\(runs.count) run\(runs.count == 1 ? "" : "s")")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    chart(points, stages: stages, total: total)
                    WrapLayout(spacing: 12) {
                        ForEach(stages, id: \.self) { BenchKey(color: Self.color($0), label: Self.stageName($0)) }
                        BenchKey(color: Color.primary.opacity(0.7), label: "spent so far", line: true)
                    }
                }
            }
        }
    }

    private func chart(_ points: [Point], stages: [String], total: Double) -> some View {
        Chart {
            ForEach(points, id: \.id) { p in
                BarMark(x: .value("Run", p.label), y: .value("Cost", p.cost), width: .ratio(0.86))
                    .foregroundStyle(by: .value("Stage", p.stage)).opacity(p.failed ? 0.5 : 1).cornerRadius(2.5)
                    .annotation(position: .top, spacing: 3) { if p.failed { Circle().fill(Bench.state(.error)).frame(width: 5, height: 5) } }
            }
            ForEach(points, id: \.id) { p in
                LineMark(x: .value("Run", p.label), y: .value("Spent", p.total), series: .value("Line", "spent"))
                    .foregroundStyle(Color.primary.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1.5)).interpolationMethod(.linear)
            }
            if let ceiling {
                RuleMark(y: .value("Ceiling", ceiling)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Bench.state(.error).opacity(0.8))
                    .annotation(position: .top, alignment: .trailing, spacing: 2) { Text("ceiling \(Bench.money(ceiling))").font(.system(size: 10.5)).foregroundStyle(.secondary) }
            }
        }
        .chartForegroundStyleScale(domain: stages, range: stages.map(Self.color))
        .chartLegend(.hidden)
        .chartYScale(domain: 0...max(ceiling ?? 0, total) * 1.12)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [total]) { _ in
                AxisValueLabel { Text(Bench.money(total)).font(.system(size: 10.5)).foregroundStyle(.secondary) }
            }
        }
        .chartPlotStyle { $0.overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) } }
        .frame(height: 130)
    }

    struct Point { let id: String; let label: String; let stage: String; let cost: Double; let total: Double; let failed: Bool }

    /// The runs in start order, each with the total so far; a run with no cost counts as nothing.
    nonisolated static func points(_ runs: [TicketRun]) -> [Point] {
        let ordered = runs.enumerated().sorted { a, b in
            let (x, y) = (MachineDate.read(a.element.startedAt) ?? .distantFuture, MachineDate.read(b.element.startedAt) ?? .distantFuture)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        var total = 0.0
        return ordered.enumerated().map { i, run in
            let cost = run.costUsd ?? 0
            total += cost
            return Point(id: run.id, label: "#\(i + 1)", stage: run.stage, cost: cost, total: total, failed: failed(run))
        }
    }

    nonisolated static func stages(_ points: [Point]) -> [String] {
        var out: [String] = []
        for p in points where !out.contains(p.stage) { out.append(p.stage) }
        return out
    }

    /// A run failed when its status says so, or its outcome is a failure or a stop.
    nonisolated static func failed(_ run: TicketRun) -> Bool {
        run.status == "failed" || ["fail", "failed", "escalated"].contains(run.outcome ?? "")
    }

    /// "implementing", "ci watch": the machine's stage of a run, in words.
    nonisolated static func stageName(_ stage: String) -> String { stage.replacingOccurrences(of: "_", with: " ") }

    /// The study's colour for a stage's runs (a categorical series); grey for a stage it doesn't name.
    static func color(_ stage: String) -> Color {
        switch stage {
        case "triage": Color(hex: "#8D9BFF")
        case "planning", "test_design": Color(hex: "#B888FA")
        case "implementing": Color(hex: "#50ABFB")
        case "verifying", "e2e": Color(hex: "#15B9CC")
        case "evidence", "shipping": Color(hex: "#14C37C")
        case "addressing": Color(hex: "#F38230")
        default: Color(hex: "#A0A5AC")
        }
    }

    // MARK: The table

    private enum Column {
        static let outcome: CGFloat = 92
        static let model: CGFloat = 96
        static let turns: CGFloat = 48
        static let tokens: CGFloat = 112
        static let time: CGFloat = 58
        static let cost: CGFloat = 62
    }

    private var table: some View {
        let failures = runs.count(where: Self.failed)
        return BenchSection(title: "Runs", count: "\(runs.count)") {
            if failures > 0 { Text("\(failures) failed").foregroundStyle(InspectorInk.removed) }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(Array(runs.enumerated()), id: \.element.id) { i, run in
                    Button { onPick(i) } label: { line(run, on: i == row) }.buttonStyle(.plain)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Stage").frame(maxWidth: .infinity, alignment: .leading)
            Text("Outcome").frame(width: Column.outcome, alignment: .leading)
            Text("Model").frame(width: Column.model, alignment: .leading)
            Text("Turns").frame(width: Column.turns, alignment: .trailing)
            Text("Tokens in / out").frame(width: Column.tokens, alignment: .trailing)
            Text("Time").frame(width: Column.time, alignment: .trailing)
            Text("Cost").frame(width: Column.cost, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary).lineLimit(1)
        .padding(.horizontal, 8).padding(.bottom, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    private func line(_ run: TicketRun, on: Bool) -> some View {
        let bad = Self.failed(run)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.color(run.stage)).frame(width: 8, height: 8)
                    Text("\(Text(Self.stageName(run.stage))) \(Text(verbatim: "#\(run.attempt)").foregroundStyle(.tertiary))").lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Self.outcome(run).frame(width: Column.outcome, alignment: .leading)
                Text(TaskRunWords.model(run.modelId) ?? run.engine ?? "").foregroundStyle(.secondary).lineLimit(1).frame(width: Column.model, alignment: .leading)
                Text(run.turns.map(String.init) ?? "").frame(width: Column.turns, alignment: .trailing)
                Text(run.tokens.map { "\(Bench.count(Double($0.input))) / \(Bench.count(Double($0.output)))" } ?? "").frame(width: Column.tokens, alignment: .trailing)
                Text(run.durationMs.map(TaskTimes.span) ?? TicketWhen.took(run.startedAt, run.endedAt) ?? "").frame(width: Column.time, alignment: .trailing)
                Text(run.costUsd.map(Bench.money) ?? "").frame(width: Column.cost, alignment: .trailing)
            }
            .font(.system(size: 12.5)).monospacedDigit().lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 6)
            if bad, let error = run.error, !error.isEmpty {
                Text(error).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(InspectorInk.removed).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24).padding(.trailing, 8).padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(on ? SettingsTheme.accentWash : .clear)
        .overlay(alignment: .leading) { if bad { Rectangle().fill(Bench.state(.error)).frame(width: 2) } }
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .contentShape(.rect)
    }

    /// pass, fail, stopped, sent back, running: the run's outcome as a pill in its state's colour.
    static func outcome(_ run: TicketRun) -> BenchChip {
        if run.status == "running" { return BenchChip(text: "running", tone: .working) }
        switch run.outcome {
        case "escalated"?: return BenchChip(text: "stopped", tone: .bad)
        case "sent_back"?: return BenchChip(text: "sent back", tone: .warn)
        case "needs_input"?: return BenchChip(text: "needs input", tone: .warn)
        case "fail"?, "failed"?: return BenchChip(text: "fail", tone: .bad)
        case "pass"?, "passed"?: return BenchChip(text: "pass", tone: .good)
        case let other?: return BenchChip(text: stageName(other), tone: .plain)
        case nil: return run.status == "failed" ? BenchChip(text: "fail", tone: .bad) : run.status == "passed" ? BenchChip(text: "pass", tone: .good) : BenchChip(text: stageName(run.status), tone: .plain)
        }
    }
}
