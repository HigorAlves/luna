import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The Tests tab, as the study's `testsTab` draws it: a box with the cases as a ring (passed, failed, pending) beside the coverage of the
/// new lines and the mutation score; then every case failing first, each with its layer and its criterion; then the coverage file by file.
/// Before any verdict, the plan's cases, all pending.
struct TicketTestsTab: View {
    let tests: TaskTests?
    /// The plan's cases grouped by criterion, with verifying's verdicts.
    let cases: TestsPage?
    /// Build runs: a red test is the plan's, not a failure.
    let working: Bool
    let two: Bool

    var body: some View {
        let rows = Self.rows(tests: tests, page: cases)
        if let tests, tests.totals.passed + tests.totals.failed + tests.totals.pending > 0 {
            summary(tests)
            // Two columns only with coverage beside the cases: an empty right column would leave the cases half the pane.
            if two, tests.coverage?.files.isEmpty == false {
                BenchColumns(two: true) {
                    casesSection(rows, total: tests.totals.passed + tests.totals.failed + tests.totals.pending)
                } right: {
                    coverage(tests)
                }
            } else {
                casesSection(rows, total: tests.totals.passed + tests.totals.failed + tests.totals.pending)
                coverage(tests)
            }
        } else if !rows.isEmpty {
            casesSection(rows, total: rows.count)
        } else {
            TicketNote("No tests yet: Build writes them from the criteria's scenarios.").padding(.bottom, 22)
        }
    }

    // MARK: The box

    private func summary(_ tests: TaskTests) -> some View {
        let t = tests.totals, total = t.passed + t.failed + t.pending
        return HStack(alignment: .center, spacing: 22) {
            BenchDonut(parts: TicketQualityTile.parts(passed: t.passed, failed: t.failed, pending: t.pending, working: working),
                       size: 92, thickness: 11, center: "\(t.passed)/\(total)")
            VStack(alignment: .leading, spacing: 12) {
                if let c = tests.coverage, c.added > 0 {
                    gauge("New lines covered", value: "\(c.covered)", of: "\(c.added)", fraction: Double(c.covered) / Double(c.added),
                          color: Double(c.covered) / Double(c.added) >= 0.9 ? Bench.state(.finished) : Bench.state(.approval))
                }
                if let m = tests.mutation {
                    let top = m.score <= 1 && (m.min ?? 0) <= 1 ? 1.0 : 100.0
                    VStack(alignment: .leading, spacing: 3) {
                        gauge("Mutation score", value: TicketQualityTile.plain(m.score), of: TicketQualityTile.plain(top), fraction: m.score / top,
                              color: m.min.map { m.score >= $0 } ?? true ? Bench.state(.working) : Bench.state(.error))
                        if let min = m.min {
                            Text("minimum \(TicketQualityTile.plain(min)) · \(m.score >= min ? "passes" : "fails")").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
                        }
                    }
                }
                if (tests.coverage?.added ?? 0) == 0, tests.mutation == nil {
                    Text("The checks reported no coverage and no mutation score for this run.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .benchBox()
        .padding(.bottom, 20)
    }

    private func gauge(_ label: String, value: String, of: String, fraction: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label)
                Spacer(minLength: 4)
                Text("\(Text(value)) \(Text("of \(of)").foregroundStyle(.tertiary))").monospacedDigit()
            }
            .font(.system(size: 11.5))
            BenchMeter(fraction: fraction, color: color, height: 6)
        }
    }

    // MARK: Cases

    struct Row: Equatable { let title: String; let layer: String?; let criterion: String?; let verdict: TaskTests.Verdict }

    /// The plan's cases with their criteria when the plan has them, else the verdicts as the tests say them; failing first, then passed,
    /// then pending.
    nonisolated static func rows(tests: TaskTests?, page: TestsPage?) -> [Row] {
        let rows: [Row] = if let page, !page.cases.isEmpty {
            page.groups.flatMap { g in g.cases.map { Row(title: $0.title, layer: $0.layer, criterion: g.criterionId, verdict: $0.verdict) } }
        } else {
            (tests?.cases ?? []).map { Row(title: $0.title, layer: $0.layer, criterion: nil, verdict: $0.verdict) }
        }
        func rank(_ v: TaskTests.Verdict) -> Int { v == .fail ? 0 : v == .pass ? 1 : 2 }
        return rows.enumerated().sorted { a, b in rank(a.element.verdict) != rank(b.element.verdict) ? rank(a.element.verdict) < rank(b.element.verdict) : a.offset < b.offset }.map(\.element)
    }

    private func casesSection(_ rows: [Row], total: Int) -> some View {
        BenchSection(title: "Cases", count: "\(total)") {
            Text(rows.contains { $0.verdict == .pass || $0.verdict == .fail } ? "failing first" : "none run yet")
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in line(row) }
                let passedShown = rows.count { $0.verdict == .pass }
                if let more = tests.map({ $0.totals.passed - passedShown }), more > 0, rows.count < total {
                    Text("\(more) more passed").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 31).padding(.top, 6)
                }
            }
        }
    }

    private func line(_ row: Row) -> some View {
        HStack(spacing: 9) {
            Self.glyph(row.verdict).frame(width: 16)
            Text(row.title).font(.system(size: 12, design: .monospaced)).foregroundStyle(row.verdict == .pass || row.verdict == .fail ? Color.primary : Color.secondary)
                .lineLimit(1).truncationMode(.tail)
                .help(row.title)
            Spacer(minLength: 8)
            if let layer = row.layer { BenchTag(text: layer) }
            if let criterion = row.criterion {
                Text(criterion).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).frame(width: 30, alignment: .trailing)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .frame(minHeight: 29)
    }

    @ViewBuilder static func glyph(_ verdict: TaskTests.Verdict) -> some View {
        switch verdict {
        case .pass: Image(systemName: "checkmark.circle").font(.system(size: 12.5)).foregroundStyle(InspectorInk.added).accessibilityLabel("Passed")
        case .fail: Image(systemName: "xmark.circle").font(.system(size: 12.5)).foregroundStyle(InspectorInk.removed).accessibilityLabel("Failed")
        default: Image(systemName: "circle.dashed").font(.system(size: 12.5)).foregroundStyle(.tertiary).accessibilityLabel("Not run")
        }
    }

    // MARK: Coverage

    @ViewBuilder private func coverage(_ tests: TaskTests) -> some View {
        if let c = tests.coverage, !c.files.isEmpty {
            BenchSection(title: "Coverage of new lines") {
                Text("\(c.covered) of \(c.added)")
            } content: {
                BenchBars(rows: c.files.map { f in
                    let pct = f.added > 0 ? Double(f.covered) / Double(f.added) * 100 : 0
                    return BenchBars.Row(label: (f.path as NSString).lastPathComponent, value: pct, color: pct >= 90 ? Bench.state(.finished) : Bench.state(.approval),
                                         text: "\(Int(pct.rounded())) %", note: "\(f.covered) of \(f.added)")
                }, label: 130, max: 100, rowHeight: 22, bar: 12)
                .frame(maxWidth: 520, alignment: .leading)
            }
        }
    }
}
