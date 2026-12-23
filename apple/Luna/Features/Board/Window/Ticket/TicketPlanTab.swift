import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The Plan tab, as the study's `planTab` draws it: "Plan", the switch between the plan's versions, its state and its size; the risk
/// panel (the level, what to look at first, the scores); the steps one line each, a click opening its files and what done means; the
/// criteria with their scenarios, the one with none tinted; the code map in one line. The brief and the guardrails, the approval, the
/// triage record and the plan's history fold below. Read-only, from the plan gate the switch picks.
struct TicketPlanTab: View {
    let ticket: MachineTicket
    let detail: TicketDetail?
    /// The width inside the pane's padding: two columns from 880, the risk panel tight under 700.
    let width: CGFloat
    /// The version shown; nil is the newest.
    @State private var version: Int?
    @State private var openSteps: Set<Int> = []
    @State private var showFiles = false
    @State private var folds: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let versions = PlanPage.versions(detail)
        let shown = version.flatMap { $0 < versions.count ? $0 : nil }
        if let page = PlanPage(ticket, detail, version: shown) {
            VStack(alignment: .leading, spacing: 0) {
                head(page, versions: versions, shown: shown ?? versions.count)
                if let shown, versions.indices.contains(shown - 1) { versionNote(versions[shown - 1], number: shown) }
                if shown == nil, let line = TicketHints.commentsSince(page.commentsSince) {
                    Label(line, systemImage: "text.bubble").font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 14)
                }
                TicketPlanOutcome(page: page)
                risk(page)
                // One stack at every width: the steps, then the criteria they must meet, then the code they touch.
                steps(page)
                criteria(page)
                codeMap(page)
                folded(page)
            }
            .animation(Motion.select(reduceMotion), value: openSteps)
            .animation(Motion.select(reduceMotion), value: folds)
        }
    }

    // MARK: Head

    private func head(_ page: PlanPage, versions: [TicketApproval], shown: Int) -> some View {
        let lines = page.steps.compactMap(\.lines)
        return HStack(spacing: 10) {
            Text("Plan").font(.system(size: 15, weight: .semibold))
            if versions.count > 1 {
                TicketVersionSwitch(count: versions.count, shown: shown) { version = $0 == versions.count ? nil : $0 }
            } else {
                Text("v1").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Self.state(versions.indices.contains(shown - 1) ? versions[shown - 1] : nil, open: page.isOpen)
            Spacer(minLength: 8)
            Text(([page.steps.isEmpty ? nil : "\(page.steps.count) step\(page.steps.count == 1 ? "" : "s")", lines.isEmpty ? nil : "~\(lines.reduce(0, +)) lines"] as [String?]).compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.bottom, 14)
    }

    /// Waiting on you while its gate is open; else how the gate was answered.
    static func state(_ gate: TicketApproval?, open: Bool) -> BenchChip? {
        if open && gate?.decision == nil { return BenchChip(text: "Waiting on you", tone: .warn) }
        switch gate?.decision {
        case "approved"?: return BenchChip(text: "Approved", tone: .good)
        case "sent_back"?: return BenchChip(text: "Sent back", tone: .plain)
        case "rejected"?: return BenchChip(text: "Rejected", tone: .bad)
        case let other?: return BenchChip(text: other.replacingOccurrences(of: "_", with: " ").sentence, tone: .plain)
        case nil: return nil
        }
    }

    /// An earlier version: how it was answered, in the words of whoever answered.
    @ViewBuilder private func versionNote(_ gate: TicketApproval, number: Int) -> some View {
        if let decision = gate.decision {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 11)).foregroundStyle(.secondary)
                Text("\(Text("v\(number) was \(decision == "sent_back" ? "sent back" : decision.replacingOccurrences(of: "_", with: " ")).").fontWeight(.semibold).foregroundStyle(.primary))\(Text(gate.reason.map { " “\($0)”" } ?? ""))")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12.5)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WindowChrome.hairline))
            .padding(.bottom, 14)
        }
    }

    // MARK: Risk

    @ViewBuilder private func risk(_ page: PlanPage) -> some View {
        if page.riskLevel != nil || !page.flags.isEmpty || !page.riskScores.isEmpty {
            let tight = width < 700
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .center, spacing: 8) {
                        BenchEyebrow("Risk")
                        if let level = page.riskLevel {
                            VStack(alignment: .center, spacing: 6) {
                                Image(systemName: Self.riskSymbol(level)).font(.system(size: 46, weight: .medium))
                                    .symbolRenderingMode(.hierarchical).foregroundStyle(Self.riskInk(level))
                                    .accessibilityHidden(true)
                                Text(TicketPlanWords.risk(level).words).font(.system(size: 15, weight: .semibold))
                            }
                        }
                    }
                    .frame(width: 130, alignment: .center)
                    VStack(alignment: .leading, spacing: 5) {
                        if !page.flags.isEmpty {
                            BenchEyebrow("Look at first").padding(.bottom, 1)
                            ForEach(page.flags, id: \.self) { flag in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Image(systemName: "flag").font(.system(size: 10.5)).foregroundStyle(InspectorInk.approval)
                                    TicketInline(flag, size: 12.5)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !tight { scores(page).frame(width: 240) }
                }
                if tight, !page.riskScores.isEmpty { scores(page).frame(maxWidth: 320, alignment: .leading) }
            }
            .benchBox()
            .padding(.bottom, 20)
        }
    }

    /// The scores one under the other, so the bars line up and read as one scale.
    private func scores(_ page: PlanPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(page.riskScores, id: \.label) { score in
                let value = Double(score.value) ?? 0
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(score.label).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(score.value).fontWeight(.semibold).monospacedDigit()
                    }
                    .font(.system(size: 11.5))
                    BenchMeter(fraction: value / Self.scoreTop, color: value >= 2.5 ? Bench.state(.error) : value >= 2 ? Bench.state(.approval) : Bench.neutral, height: 4)
                }
            }
        }
    }

    /// The study's scale for a risk score.
    static let scoreTop = 3.0

    /// The shield says the level as well as its colour does: a check when low, a cross when high.
    nonisolated static func riskSymbol(_ level: String) -> String {
        switch level.lowercased() {
        case "low": "checkmark.shield.fill"
        case "high": "xmark.shield.fill"
        default: "exclamationmark.shield.fill"
        }
    }

    static func riskInk(_ level: String) -> Color {
        switch level.lowercased() {
        case "low": InspectorInk.added
        case "high": InspectorInk.removed
        default: InspectorInk.approval
        }
    }

    // MARK: Steps

    @ViewBuilder private func steps(_ page: PlanPage) -> some View {
        if !page.steps.isEmpty {
            BenchSection(title: "Steps", count: "\(page.steps.count)") {
                if let groups = page.groups { Text(TicketPlanWords.groups(count: groups.count, largest: groups.largest)) }
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(page.steps.enumerated()), id: \.offset) { i, step in stepRow(i, step) }
                }
            }
        }
    }

    private func stepRow(_ i: Int, _ step: PlanPage.Step) -> some View {
        let open = openSteps.contains(i)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open { openSteps.remove(i) } else { openSteps.insert(i) }
            } label: {
                HStack(spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 21, height: 21).overlay(Circle().strokeBorder(Bench.ring))
                    Text(MarkdownView.chips(MarkdownParser.inline(step.text), size: 13, tint: .primary)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    if let meta = Self.stepMeta(step) { Text(meta).font(.system(size: 11.5)).foregroundStyle(.tertiary).monospacedDigit().lineLimit(1).fixedSize() }
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.leading, 4).padding(.trailing, 8).padding(.vertical, 3)
                .frame(minHeight: 34)
                .contentShape(.rect)
            }
            .buttonStyle(BenchRowStyle())
            .help(open ? "Fold the step" : "Its files and what done means")
            if open {
                VStack(alignment: .leading, spacing: 5) {
                    let files = step.files + step.newFiles.map { "\($0) (new)" }
                    if !files.isEmpty {
                        WrapLayout(spacing: 6) {
                            ForEach(files, id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary) }
                        }
                    }
                    if !step.doneWhen.isEmpty {
                        Text("\(Text("Done when").fontWeight(.semibold).foregroundStyle(.primary)) \(step.doneWhen.joined(separator: "; "))").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !step.needs.isEmpty {
                        Text("Needs step\(step.needs.count == 1 ? "" : "s") " + step.needs.map(String.init).joined(separator: ", ")).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12.5))
                .padding(.leading, 40).padding(.trailing, 8).padding(.top, 2).padding(.bottom, 10)
            }
        }
    }

    /// "2 files · ~90 lines".
    nonisolated static func stepMeta(_ step: PlanPage.Step) -> String? {
        let files = step.files.count + step.newFiles.count
        let parts = [files > 0 ? "\(files) file\(files == 1 ? "" : "s")" : nil, step.lines.map { "~\($0) lines" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Criteria

    @ViewBuilder private func criteria(_ page: PlanPage) -> some View {
        if !page.criteria.isEmpty {
            let judged = !page.scenarios.isEmpty
            let gaps = page.criteria.count { $0.scenarios.isEmpty }
            BenchSection(title: "Criteria", count: "\(page.criteria.count)") {
                if judged {
                    if gaps > 0 { Text("\(gaps) \(gaps == 1 ? "has" : "have") no scenario").foregroundStyle(InspectorInk.approval) } else { Text("every one has a scenario") }
                }
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(page.criteria.enumerated()), id: \.element.id) { i, c in
                        criterion(c, judged: judged)
                            .overlay(alignment: .top) { if i > 0 { Rectangle().fill(WindowChrome.hairline).frame(height: 1) } }
                    }
                }
            }
        }
    }

    private func criterion(_ c: PlanPage.Criterion, judged: Bool) -> some View {
        let gap = judged && c.scenarios.isEmpty
        return HStack(alignment: .top, spacing: 8) {
            Text(c.id).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary).frame(width: 26, alignment: .leading).padding(.top, 1)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let ok = Self.verdict(c, detail?.tests) { TicketMark(ok: ok) }
                TicketInline(c.text, size: 13)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if gap {
                BenchChip(text: "No scenario", tone: .warn)
            } else if judged {
                WrapLayout(spacing: 4) {
                    ForEach(c.scenarios) { s in BenchTag(text: [s.kind, s.layer].compactMap { $0 }.joined(separator: " · ")).help(s.title) }
                }
                .frame(maxWidth: 230, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.leading, 4).padding(.trailing, 6).padding(.vertical, 7)
        .background(gap ? Bench.state(.approval).opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    /// What the criterion's tests say: a failing one fails it, all passing pass it, otherwise not yet; nil while none of them ran.
    static func verdict(_ c: PlanPage.Criterion, _ tests: TaskTests?) -> Bool?? {
        let mine = (tests?.cases ?? []).filter { $0.criterion == c.id || $0.criterion == c.text }
        guard mine.contains(where: { $0.verdict == .pass || $0.verdict == .fail }) else { return nil }
        if mine.contains(where: { $0.verdict == .fail }) { return .some(false) }
        if mine.allSatisfy({ $0.verdict == .pass }) { return .some(true) }
        return .some(nil)
    }

    // MARK: Code map

    @ViewBuilder private func codeMap(_ page: PlanPage) -> some View {
        BenchSection(title: "Code map") {
            if let map = page.codeMap {
                VStack(alignment: .leading, spacing: 8) {
                    // Out of the wrap layout: it places each item at its one-line width, and a long list of components would run off the pane.
                    if !map.components.isEmpty {
                        Text("\(Text("\(map.components.count)").fontWeight(.semibold).foregroundStyle(.primary)) component\(map.components.count == 1 ? "" : "s"): \(Text(map.components.joined(separator: ", ")).font(.system(size: 12, design: .monospaced)))")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    WrapLayout(spacing: 14) {
                        if !map.files.isEmpty { Text("\(Text("\(map.files.count)").fontWeight(.semibold).foregroundStyle(.primary)) file\(map.files.count == 1 ? "" : "s")") }
                        Text(map.owners.isEmpty ? "no owners found" : "owners " + map.owners.joined(separator: ", "))
                        if !map.files.isEmpty {
                            Button(showFiles ? "Hide the files" : "Show the files") { showFiles.toggle() }.buttonStyle(BenchButtonStyle())
                        }
                    }
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    if showFiles {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(map.byRole, id: \.role) { group in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(group.role.sentence).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                    ForEach(group.paths, id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle).help($0).textSelection(.enabled) }
                                }
                            }
                            if !map.entryPoints.isEmpty { Text("Entry: " + map.entryPoints.joined(separator: ", ")).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            if let confidence = map.confidence { Text("Confidence \(confidence)").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                        }
                    }
                    if let note = map.note { Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    if let behind = map.stale { Text(TicketPlanWords.stale(behind)).font(.system(size: 11.5)).foregroundStyle(InspectorInk.approval).fixedSize(horizontal: false, vertical: true) }
                }
            } else {
                TicketNote("No code map: " + (page.mapNote ?? "the plan was written without one"))
            }
        }
    }

    // MARK: Folded

    @ViewBuilder private func folded(_ page: PlanPage) -> some View {
        let brief = page.brief != nil || page.rollback != nil || !page.outOfScope.isEmpty || page.migration != nil || !page.assumptions.isEmpty
        if brief {
            fold("Brief", id: "brief") {
                VStack(alignment: .leading, spacing: 12) {
                    if let text = page.brief { TicketText(text) }
                    if let rollback = page.rollback { labelled("Rollback") { TicketText(rollback) } }
                    if !page.outOfScope.isEmpty { labelled("Out of scope") { TicketBullets(page.outOfScope) } }
                    if let migration = page.migration { labelled("Migration") { TicketText(migration) } }
                    if !page.assumptions.isEmpty { labelled("Assumptions") { TicketBullets(page.assumptions) } }
                }
            }
        }
        let approvers = page.approvers
        if page.lane != nil || approvers.rule != nil || !approvers.names.isEmpty || page.council != nil || !page.checks.isEmpty {
            fold("Approval", id: "approval") {
                VStack(alignment: .leading, spacing: 2) {
                    if let lane = page.lane { InspectorFactRow(label: "Lane") { Text([lane, page.laneNote].compactMap { $0 }.joined(separator: " · ")).fixedSize(horizontal: false, vertical: true) } }
                    if let rule = approvers.rule { InspectorFactRow(label: "Approval") { Text(rule).fixedSize(horizontal: false, vertical: true) } }
                    if !approvers.names.isEmpty { InspectorFactRow(label: "Approved by") { Text(approvers.names.joined(separator: ", ")) } }
                    if let council = page.council { InspectorFactRow(label: "Council") { Text(council.sentence) } }
                    ForEach(page.checks, id: \.name) { check in
                        InspectorFactRow(label: check.name.sentence + " check") {
                            Text(TicketPlanWords.verdict(check.verdict)).foregroundStyle(check.isFlagged ? InspectorInk.approval : .primary)
                        }
                    }
                }
            }
        }
        if let r = ticket.card.record {
            fold("Triage record", id: "triage") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TicketPlanWords.triageHead(r)).font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.bottom, 4)
                    if let summary = r.summary, !summary.isEmpty { Text(summary).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4) }
                    InspectorFactRow(label: "Kind") { Text(r.kind.sentence) }
                    if let type = r.typeOfWork { InspectorFactRow(label: "Type") { Text(type.sentence) } }
                    InspectorFactRow(label: "Size") { Text(r.size.uppercased()) }
                    if let priority = TicketPlanWords.priority(r) { InspectorFactRow(label: "Priority") { Text(priority).fixedSize(horizontal: false, vertical: true) } }
                    if let risk = r.riskPrelim { InspectorFactRow(label: "Risk") { Text(risk.sentence) } }
                }
            }
        }
        if !page.historyEntries.isEmpty {
            fold("History", id: "history", count: "\(page.historyEntries.count)") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(page.historyEntries.enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("v\(entry.plan)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).frame(width: 22, alignment: .leading)
                            Text(TicketPlanWords.when(entry.at) ?? "").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit().frame(width: 84, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text.sentence).font(.system(size: 12.5))
                                if let reason = entry.reason { Text(reason).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func fold<C: View>(_ title: String, id: String, count: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        let open = folds.contains(id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if open { folds.remove(id) } else { folds.insert(id) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).font(.system(size: TicketPageMetrics.sectionTitle, weight: .semibold))
                    if let count { Text(count).font(.system(size: TicketPageMetrics.sectionCount)).foregroundStyle(.tertiary) }
                    Spacer(minLength: 0)
                }
                .frame(height: 26).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(open ? "Fold it" : "Show it")
            if open { content().padding(.leading, 17) }
        }
        .padding(.bottom, 10)
    }

    private func labelled<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// The plan's versions as a small switch of our own (never a stock segmented Picker): the one shown raised, the rest quiet.
struct TicketVersionSwitch: View {
    let count: Int
    let shown: Int
    let onPick: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...max(1, count), id: \.self) { n in
                Button { onPick(n) } label: {
                    Text("v\(n)").font(.system(size: 11.5, weight: n == shown ? .semibold : .regular))
                        .foregroundStyle(n == shown ? Color.primary : Color.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 1)
                        .background(n == shown ? WindowChrome.raised : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay { if n == shown { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Bench.ring) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(n == count ? "The newest plan" : "Plan v\(n), as it was asked")
                .accessibilityAddTraits(n == shown ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Bench.hover, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(WindowChrome.hairline))
    }
}

/// A row that answers the pointer: the study's hover wash, 7 pt round.
struct BenchRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { BenchRow(configuration: configuration) }

    private struct BenchRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        var body: some View {
            configuration.label
                .background(hovered || configuration.isPressed ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .onHover { hovered = $0 }
        }
    }
}
