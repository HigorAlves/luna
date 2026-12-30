import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The page's right pane, as the study draws it (`docs/design/plan/ticket-page.html`): the properties row, an underline tab bar over what
/// the ticket has (`TicketWorkbench`), each tab with its glyph and what it holds ("Plan v2", "Tests 85 of 85", "Pull request #1010"), and
/// the tab's own view. Changes fills the pane; the other tabs scroll inside 20 pt of padding.
struct TicketWorkbenchView: View {
    let workspace: TicketWorkspace
    let ticket: MachineTicket
    let task: BoardTask
    let store: BoardStore
    let glance: TicketGlance
    let bench: TicketWorkbench
    let selected: TicketWorkbench.Tab
    let canAct: Bool
    let onPick: (TicketWorkbench.Tab) -> Void
    /// Set when the pane is a sheet: the close button.
    var onClose: (() -> Void)?
    let onAsk: (KeyPrompt?) -> Void
    let onOpenArtifact: (TicketArtifact) -> Void
    let onOpenReference: (TicketReference) -> Void
    /// Counts up when the E key asks for the engines: the Runs tab scrolls to them.
    var enginesJump = 0
    var propertiesOpen = false
    /// Counts up when something asks for the ticket's own text (Read all, e, the sidebar's Subtasks row): Overview scrolls to it.
    var bodyJump = 0
    var editRequest = 0
    var pendingEdit: Binding<Bool>?
    @State private var paneWidth: CGFloat = 777
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            TicketPropertiesRow(glance: glance, task: task, ticket: ticket, workspace: workspace, store: store, offline: canAct ? nil : "offline", onOpen: onOpenReference, startsOpen: propertiesOpen)
            tabBar
            if selected == .changes {
                TicketChangesTab(diff: workspace.diff, patch: workspace.patch, file: workspace.file, note: note, wide: contentWidth > 820) { workspace.show(file: $0) }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) { content }
                            .padding(.horizontal, TicketPageMetrics.workbenchPadding)
                            .padding(.top, TicketPageMetrics.workbenchPaddingTop).padding(.bottom, 28)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .clipped()
                    .task(id: bodyJump) { await jump(proxy, to: Self.ticketId, if: bodyJump > 0) }
                    .task(id: workspace.picked) { await jump(proxy, to: Self.ticketId, if: workspace.picked == .detail) }
                    .task(id: enginesJump) { await jump(proxy, to: Self.enginesId, if: enginesJump > 0) }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
        // The pull request's tab is read when it shows, whatever opened it.
        .task(id: selected) { if selected == .pr, workspace.pr == nil, workspace.picked == nil { workspace.loadPR() } }
    }

    /// The width inside the tab's padding: the study's `cw`, which picks one column or two.
    private var contentWidth: CGFloat { paneWidth - 2 * TicketPageMetrics.workbenchPadding }
    private var twoColumns: Bool { contentWidth >= 880 }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(bench.tabs, id: \.tab) { item in
                        Button { onPick(item.tab) } label: { BenchTabLabel(tab: item.tab, badge: badge(item), on: item.tab == selected, underline: underline) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .animation(Motion.select(reduceMotion), value: selected)
            }
            if let onClose { InspectorIconButton(symbol: "xmark", help: "Close the workbench (esc)", action: onClose).padding(.trailing, 14) }
        }
        .frame(height: TicketPageMetrics.tabBarHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    nonisolated static func name(_ tab: TicketWorkbench.Tab) -> String {
        switch tab {
        case .overview: "Overview"
        case .plan: "Plan"
        case .changes: "Changes"
        case .tests: "Tests"
        case .evidence: "Evidence"
        case .pr: "Pull request"
        case .runs: "Runs"
        }
    }

    nonisolated static func symbol(_ tab: TicketWorkbench.Tab) -> String {
        switch tab {
        case .overview: "square.grid.2x2"
        case .plan: "doc.text"
        case .changes: "plusminus"
        case .tests: "checklist"
        case .evidence: "photo.on.rectangle"
        case .pr: "arrow.triangle.pull"
        case .runs: "chart.bar"
        }
    }

    /// What a tab holds, beside its name: the plan's version, the files, "9 of 14" or "1 failing", the media, the pull request's number, the runs.
    enum Badge: Equatable { case count(String), failing(Int) }

    private func badge(_ item: TicketWorkbench.TabItem) -> Badge? {
        Self.badge(item, ticket: ticket, detail: workspace.detail, number: workspace.pr?.pr?.number)
    }

    nonisolated static func badge(_ item: TicketWorkbench.TabItem, ticket: MachineTicket, detail: TicketDetail?, number: Int?) -> Badge? {
        switch item.tab {
        case .overview: return nil
        case .plan:
            let versions = PlanPage.versions(detail).count
            return versions > 0 ? .count("v\(versions)") : detail?.plan.map { .count("v\($0.version)") }
        case .tests:
            if let t = detail?.tests?.totals, t.passed + t.failed + t.pending > 0 {
                // While Build runs, a red test is the plan's, not a failure.
                return t.failed > 0 && !ticket.isUnderWay ? .failing(t.failed) : .count("\(t.passed) of \(t.passed + t.failed + t.pending)")
            }
            return item.count.map { .count("\($0)") }
        case .pr:
            return (number ?? detail?.pr?.number ?? detail?.ship?.pr?.number ?? ticket.session?.pr?.number).map { .count("#\($0)") }
        case .changes, .evidence, .runs:
            return item.count.map { .count("\($0)") }
        }
    }

    // MARK: A tab

    /// Reading, or why it couldn't be read.
    private var note: String? {
        if workspace.detail == nil, workspace.problem == nil, selected != .overview { return "Reading…" }
        if let problem = workspace.problem, workspace.detail == nil { return problem }
        return nil
    }

    @ViewBuilder private var content: some View {
        if let note { TicketNote(note).padding(.bottom, 14) }
        switch selected {
        case .overview: overview
        case .plan:
            if PlanPage(ticket, workspace.detail) != nil { TicketPlanTab(ticket: ticket, detail: workspace.detail, width: contentWidth) }
            else { TicketNote("No plan yet: triage and the planner write one once the ticket starts.") }
        case .changes: EmptyView()
        case .tests: TicketTestsTab(tests: workspace.detail?.tests, cases: TestsPage(ticket, workspace.detail), working: ticket.isUnderWay, two: twoColumns)
        case .evidence:
            if bench.special == .design, let page = workspace.detail.flatMap(DesignPage.init) {
                TicketDesignView(page: page, row: workspace.row, canWaive: canAct) { f, kind in onAsk(workspace.verbs.waive(ticket, f, kind)) }.padding(.bottom, 22)
            }
            TicketEvidenceTab(workspace: workspace, evidence: ticket.card.evidence, artifacts: workspace.detail?.artifacts ?? [], width: contentWidth, canRate: canAct && ticket.card.evidence != nil,
                              onRate: { $0 ? workspace.verbs.rate(ticket, useful: true) : onAsk(workspace.verbs.notUseful(ticket)) }, onOpen: onOpenArtifact)
        case .pr:
            if bench.special == .result { scan }
            TicketPullRequestTab(workspace: workspace, ticket: ticket, special: bench.special == .result, canAct: canAct, width: contentWidth, onAsk: onAsk,
                                 onEvidence: { onPick(.evidence) }, onThumb: onOpenArtifact) { openURL($0) }
        case .runs:
            if bench.special == .stopped { TicketStoppedView(page: StoppedPage(ticket, workspace.detail), card: false).padding(.bottom, 22); scan }
            TicketRunsTab(runs: workspace.detail?.runs ?? [], ceiling: ticket.ceilingUsd, row: workspace.row, width: contentWidth) { workspace.row = $0 }
            enginesSection
        }
    }

    @ViewBuilder private var scan: some View {
        if let page = ScanPage(ticket, workspace.detail) {
            TicketScanView(page: page, canAccept: canAct) { f, kind in onAsk(workspace.verbs.acceptScan(ticket, f, kind)) }.padding(.bottom, 22)
        }
    }

    nonisolated static let enginesId = "engines"
    nonisolated static let ticketId = "ticket"

    private func jump(_ proxy: ScrollViewProxy, to id: String, if wanted: Bool) async {
        guard wanted else { return }
        try? await Task.sleep(for: .milliseconds(80))
        if !Task.isCancelled { withAnimation(Motion.select(reduceMotion)) { proxy.scrollTo(id, anchor: .top) } }
    }

    /// What each stage's pack was given and ran on, with the picker for the ones not started.
    @ViewBuilder private var enginesSection: some View {
        let page = EnginesPage(ticket, workspace.detail, packs: workspace.packs, engines: workspace.engines)
        let uses = workspace.detail?.engines ?? []
        if !uses.isEmpty || !page.rows.isEmpty {
            TaskEnginesView(uses: uses, page: page, row: -1) { onAsk(workspace.verbs.engine(ticket, $0)) }
                .padding(.bottom, 22)
                .id(Self.enginesId)
        }
    }

    /// The question a gate asks, then the tiles and where the time went; the ticket's own text under them.
    @ViewBuilder private var overview: some View {
        if bench.special == .question {
            TicketQuestionView(page: QuestionPage(ticket, workspace.detail), answers: Bindable(workspace).answers, canAnswer: canAct && ticket.action("answer")?.allowed == true) { workspace.sendAnswers() }
                .padding(.bottom, 22)
        }
        TicketOverview(overview: bench.overview, ticket: ticket, detail: workspace.detail, pr: workspace.pr?.pr ?? workspace.detail?.pr, diff: workspace.diff, onOpen: onPick)
        // The ticket's own text: the description with its editor, the criteria and the subtasks.
        BenchSection(title: "Ticket") {
            TaskBodySections(ticket: ticket, detail: workspace.detail, task: task, store: store, readOnly: !canAct, editRequest: editRequest, pendingEdit: pendingEdit)
        }
        .id(Self.ticketId)
    }
}

/// One tab of the bar: its glyph, its name in 12.5, what it holds in 11, and the accent underline under the one picked (the study's `.tab`).
struct BenchTabLabel: View {
    let tab: TicketWorkbench.Tab
    let badge: TicketWorkbenchView.Badge?
    let on: Bool
    let underline: Namespace.ID

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: TicketWorkbenchView.symbol(tab)).font(.system(size: TicketPageMetrics.tabIcon - 1, weight: .regular))
            Text(TicketWorkbenchView.name(tab)).lineLimit(1)
            switch badge {
            case .count(let words)?: Text(words).font(.system(size: TicketPageMetrics.tabCount, weight: .medium)).foregroundStyle(.tertiary).monospacedDigit()
            case .failing(let n)?: BenchChip(text: "\(n) failing", tone: .bad, size: 10.5)
            case nil: EmptyView()
            }
        }
        .font(.system(size: TicketPageMetrics.tabBar, weight: on ? .semibold : .regular))
        .foregroundStyle(on ? Color.primary : Color.secondary)
        .padding(.horizontal, 9)
        .frame(height: TicketPageMetrics.tabBarHeight)
        .overlay(alignment: .bottom) {
            if on {
                RoundedRectangle(cornerRadius: 1).fill(SettingsTheme.accent).frame(height: 2).padding(.horizontal, 7)
                    .matchedGeometryEffect(id: "underline", in: underline)
            }
        }
        .contentShape(.rect)
    }
}
