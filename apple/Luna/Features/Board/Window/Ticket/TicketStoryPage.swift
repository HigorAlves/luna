import LunaMachine
import LunaDesign
import SwiftUI
import BuddyEngine

/// Where the page puts its two panes.
enum TicketStoryLayout {
    /// Under this the workbench is a sheet over the story.
    nonisolated static let sheetBelow: CGFloat = 1300

    nonisolated static func isSheet(width: CGFloat) -> Bool { width < sheetBelow }

    /// The story's share of a page wide enough for both: 46 %, at least 520 pt.
    nonisolated static func storyWidth(_ width: CGFloat) -> CGFloat { max(520, (width * 0.46).rounded()) }

    /// The sheet's: most of the story's width, never under 520 pt, never the whole page.
    nonisolated static func sheetWidth(_ width: CGFloat) -> CGFloat { min(max(520, (width * 0.6).rounded()), width - 120) }
}

/// A ticket of the machine's, whole: the band, then the story on the left and the workbench on the right. Under 1300 pt the workbench
/// is a sheet over the story. Its keys and the gate's rows are the old page's.
struct TicketStoryPage: View {
    let workspace: TicketWorkspace
    let task: BoardTask
    let order: [UUID]
    let onOpenSession: (UUID) -> Void
    let onBack: () -> Void
    let onOpen: (UUID) -> Void
    /// Opens with the sheet shown, for a snapshot.
    var sheetOpen = false
    /// The workbench's properties start unfolded (snapshots).
    var propertiesOpen = false
    @Environment(BoardStore.self) var store
    @Environment(RunController.self) var runs
    @Environment(GitStore.self) private var git
    @Environment(BoardNavigator.self) private var nav
    #if !APPSTORE
    @Environment(GitPullDetails.self) private var gitDetails
    @Environment(GitDesk.self) private var gitDesk
    #endif
    @State var desk = KeyDesk()
    @State private var filter = TicketStory.Filter.everything
    @State private var sheet = false
    @State private var hidden = false
    @State private var enginesJump = 0
    @State private var bodyJump = 0
    @State private var editRequest = 0
    @State private var pendingEdit = false
    /// The item j and k stand on, and the folds and threads that are open.
    @State private var cursor: String?
    @State private var expanded: Set<String> = []
    /// The evidence file shown in its sheet, as a run's log is.
    @State private var previewing: TicketArtifact?
    @FocusState private var commenting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var board: Board { store.board }
    private var ticket: MachineTicket? { workspace.ticket }
    private var offline: String? { workspace.source.refusal }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                let narrow = TicketStoryLayout.isSheet(width: g.size.width)
                VStack(spacing: 0) {
                    band(narrow: narrow)
                    ZStack(alignment: .trailing) {
                        panes(width: g.size.width, narrow: narrow)
                        if narrow, sheet, let ticket { sheetView(ticket, width: g.size.width) }
                    }
                }
                // A long unbreakable line (a path, a URL) must not widen the page past the window: the band and the panes keep its width.
                .frame(width: g.size.width, height: g.size.height, alignment: .top)
            }
        }
        .surfaceKeys(desk, source)
        .sheet(item: $previewing, onDismiss: { desk.refocus() }) { TicketEvidencePreview(artifact: $0, workspace: workspace) { previewing = nil } }
        .onAppear { workspace.load(); if sheetOpen { sheet = true } }
        // Opened to be read and answered: the window would give its title's field the cursor.
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            if !Task.isCancelled { desk.refocus() }
        }
        .onDisappear { workspace.close() }
        .onChange(of: ticket?.seq) { _, _ in workspace.load() }
        // Back from being away: what it shows is read again.
        .onChange(of: offline) { _, _ in workspace.load() }
        .modifier(BoardAnswers(store: store, desk: desk))
    }

    // MARK: - Panes

    @ViewBuilder private func panes(width: CGFloat, narrow: Bool) -> some View {
        if let ticket {
            HStack(spacing: 0) {
                story(ticket).frame(width: narrow || hidden ? nil : TicketStoryLayout.storyWidth(width)).frame(maxWidth: narrow || hidden ? .infinity : nil)
                if !narrow && !hidden {
                    Rectangle().fill(WindowChrome.hairline).frame(width: 1)
                    workbench(ticket, closes: false).frame(maxWidth: .infinity)
                }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TicketUnmade(task: task, store: store, offline: offline, desk: desk, onBack: onBack)
                    TicketOfflineBody(task: task, why: offline)
                }
                .padding(.horizontal, 40).padding(.vertical, 22).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func sheetView(_ ticket: MachineTicket, width: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.18).onTapGesture { sheet = false }
            HStack(spacing: 0) {
                Rectangle().fill(WindowChrome.hairline).frame(width: 1)
                workbench(ticket, closes: true).background(SettingsTheme.page)
            }
            .frame(width: TicketStoryLayout.sheetWidth(width)).shadow(color: .black.opacity(0.18), radius: 14, x: -3)
            .transition(.move(edge: .trailing))
        }
    }

    private func workbench(_ ticket: MachineTicket, closes: Bool) -> some View {
        TicketWorkbenchView(workspace: workspace, ticket: ticket, task: task, store: store, glance: glance(ticket, now: Date()), bench: bench(ticket), selected: selectedTab(ticket), canAct: offline == nil, onPick: pick,
                            onClose: closes ? { withAnimation(Motion.close(reduceMotion)) { sheet = false } } : nil, onAsk: ask, onOpenArtifact: openArtifact, onOpenReference: open, enginesJump: enginesJump, propertiesOpen: propertiesOpen, bodyJump: bodyJump, editRequest: editRequest, pendingEdit: $pendingEdit)
    }

    // MARK: - The story

    private func story(_ ticket: MachineTicket) -> some View {
        let now = Date()
        let glance = glance(ticket, now: now)
        let story = story(of: ticket)
        let paths = Self.threadPaths(story)
        return TicketStoryFeed(story: story, steps: glance.stages, ink: glance.card.ink, filter: $filter, onOpen: { reveal($0) }, opening: opening, onReadAll: readTicket, cursor: cursor, expanded: $expanded,
                               threads: threadContext,
                               title: { TicketTitleField(task: task, store: store, offline: offline) },
                               gate: { gate(ticket, glance, now: now) }, composer: { commentBox(ticket) })
            // The excerpts' patches, each read once.
            .task(id: paths) { if !paths.isEmpty { workspace.loadReviewPatches(for: paths) } }
            #if !APPSTORE
            // Git's own read of the threads, so its Reply and Resolve can ask.
            .task(id: paths.isEmpty ? nil : pull?.id) { if let pull, !paths.isEmpty { await gitDetails.read(pull) } }
            #endif
    }

    /// The files the review threads in the story sit on.
    nonisolated static func threadPaths(_ story: TicketStory) -> [String] {
        var paths: Set<String> = []
        for row in story.rows {
            guard case .group(let group) = row else { continue }
            for case .card(let card) in group.items {
                switch card.body {
                case .review(_, let threads), .threads(let threads): paths.formUnion(threads.compactMap { $0.line == nil ? nil : $0.path })
                case .comment: break
                }
            }
        }
        return paths.sorted()
    }

    /// The threads' patches, and Git mode's Reply and Resolve when Git holds the pull request; else the way to it in Git.
    private var threadContext: TicketThreadContext {
        var context = TicketThreadContext(patches: workspace.reviewPatches)
        #if !APPSTORE
        if let pull {
            let details = gitDetails, git = gitDesk
            let slot = { (part: GitPullDetails.Part) in GitDesk.Slot(pull.id, part.name) }
            let off = git.off(pull) ?? (details.detail(pull) == nil ? details.problem(pull) ?? "Git is still reading its threads" : nil)
            context.verbs = TicketThreadVerbs(off: off,
                                              words: { id in Binding(get: { details.words(.reply(id), on: pull) }, set: { details.say($0, .reply(id), on: pull) }) },
                                              resolving: { git.isWorking(slot(.resolve($0))) },
                                              replying: { git.isWorking(slot(.reply($0))) },
                                              failure: { git.failure(slot(.resolve($0))) ?? git.failure(slot(.reply($0))) },
                                              resolve: { ask(details.prompt(.resolve($0), on: pull)) },
                                              reply: { ask(details.prompt(.reply($0), on: pull)) })
            return context
        }
        #endif
        if let url = prURL { context.openInGit = { nav.open(pullRequest: url) } }
        return context
    }

    /// The description, as the feed's first card.
    private var opening: TicketOpening? {
        let text = task.brief.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : TicketOpening(task: task, jira: ticket?.card.jira?.key, text: text)
    }

    private func story(of ticket: MachineTicket) -> TicketStory {
        TicketStory.make(timeline: workspace.journey, comments: workspace.source.notes.comments(of: ticket.id).filter { $0.kind != .status }, pr: workspace.prDetail, filter: filter)
    }

    private func gate(_ ticket: MachineTicket, _ glance: TicketGlance, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TicketUnmade(task: task, store: store, offline: offline, desk: desk, onBack: onBack)
            TicketConflicts(workspace: workspace, task: task)
            HStack(alignment: .top, spacing: TicketPageMetrics.iconColumnGap) {
                // Where the ticket is now, on the feed's line.
                Circle().fill(TicketStatusCard.ink(glance.card.ink)).frame(width: 11, height: 11)
                    .background(Circle().fill(SettingsTheme.page).padding(-4))
                    .frame(width: TicketPageMetrics.iconCircle).padding(.top, 16)
                    .accessibilityHidden(true)
                TicketStatusCard(glance: Self.storyGlance(glance), ticket: ticket, desk: desk, offlineLine: offline.map { TicketGlance.offlineLine($0, reachable: workspace.source.failure == nil, readAt: workspace.source.readAt, now: now) },
                                 alsoOff: offline == nil ? [] : TicketGlanceKeys.wanted(facts(online: true)),
                                 live: runs.liveSession(for: task).map { live in { onOpenSession(live.id) } }, onOpenPage: { section in
                                     if let section { show(section) } else { workspace.picked = nil; revealBench() }
                                 }, now: now)
            }
        }
    }

    /// The gate's card as the feed shows it: at the plan gate only its second line, as the brief is the feed's first card and the Plan tab's.
    static func storyGlance(_ glance: TicketGlance) -> TicketGlance {
        var shown = glance
        if shown.card.kind == .planApproval { shown.card.body = nil }
        return shown
    }

    private func commentBox(_ ticket: MachineTicket) -> some View {
        TaskCommentBox(text: Bindable(workspace).comment, canComment: offline == nil, toAgent: ticket.execution == .session, onSend: comment, focus: $commenting)
    }

    private func glance(_ ticket: MachineTicket, now: Date) -> TicketGlance {
        TicketGlance.make(ticket: ticket, detail: workspace.detail, task: task, journey: workspace.journey, pull: pull, tickets: workspace.source.tickets, offline: offline, now: now)
    }

    /// The pull request, as GitHub's read has it, when the git store holds it.
    private var pull: GitPull? { workspace.detail?.pr.flatMap { git.pull("\($0.repo)#\($0.number)") } }

    // MARK: - The workbench

    private func bench(_ ticket: MachineTicket) -> TicketWorkbench {
        TicketWorkbench(ticket, workspace.detail, timeline: workspace.journey, diffFiles: workspace.diff?.files.count)
    }

    /// The tab picked, or the one the board asked for, or the one the ticket opens on; Overview when the ticket has not that tab.
    private func selectedTab(_ ticket: MachineTicket) -> TicketWorkbench.Tab {
        let bench = bench(ticket)
        let wanted = workspace.picked.map(TicketWorkbench.tab(for:)) ?? TicketWorkbench.opening(ticket, workspace.detail, timeline: workspace.journey, diffFiles: workspace.diff?.files.count)
        return bench.tabs.contains { $0.tab == wanted } ? wanted : .overview
    }

    private func open(_ reference: TicketReference) {
        if let url = reference.url { openURL(url) } else if let id = reference.ticket.flatMap(UUID.init(uuidString:)) { onOpen(id) }
    }

    private func pick(_ tab: TicketWorkbench.Tab) { workspace.pick(tab.section(atPlanGate: ticket?.atPlanGate ?? false)) }

    /// A click in the story: its tab, shown.
    private func reveal(_ tab: TicketWorkbench.Tab) { pick(tab); revealBench() }

    /// Overview, scrolled to the ticket's own text.
    private func readTicket() { workspace.pick(.detail); revealBench(); bodyJump += 1 }

    private func show(_ section: TicketSection) { workspace.pick(section); revealBench() }

    private func revealBench() {
        hidden = false
        withAnimation(Motion.open(reduceMotion)) { sheet = true }
    }

    // MARK: - Top

    private func band(narrow: Bool) -> some View {
        WindowBand {
            InspectorIconButton(symbol: "chevron.left", help: "Back to the board (esc)") { onBack() }
            HStack(spacing: 6) {
                Button("Board") { onBack() }.buttonStyle(.plain).foregroundStyle(.secondary)
                Text("/").foregroundStyle(.tertiary)
                if let p = ticket?.projectRef.map({ ($0.name, $0.hue) }) ?? board.project(task.projectId).map({ ($0.name, $0.hue) }) {
                    Circle().fill(Color(hex: BoardPalette.hex(p.1))).frame(width: 6, height: 6)
                    Text(p.0).foregroundStyle(.secondary)
                    Text("/").foregroundStyle(.tertiary)
                }
                Text(board.displayId(of: task) ?? task.title).font(.system(size: 12, weight: .semibold, design: board.displayId(of: task) == nil ? .default : .monospaced)).lineLimit(1)
            }
            .font(.system(size: 12.5))
        } trailing: {
            HStack(spacing: 8) {
                if ticket != nil {
                    InspectorIconButton(symbol: "sidebar.right", help: narrow ? "Workbench" : hidden ? "Show the workbench" : "Hide the workbench") {
                        withAnimation(Motion.open(reduceMotion)) { if narrow { sheet.toggle() } else { hidden.toggle() } }
                    }
                }
                if let at = TaskWords.position(of: task.id, in: order) { Text(at).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit() }
                step("chevron.up", "Previous ticket", -1)
                step("chevron.down", "Next ticket", 1)
                if nav.canDiscuss() { InspectorIconButton(symbol: TicketTalk.symbol, help: "Discuss in a session") { nav.discuss(task: task.id) } }
                InspectorIconButton(symbol: "link", help: "Copy link") { copyLink() }
                InspectorIconButton(symbol: "ellipsis", help: "More (x)") { _ = desk.take(KeyInput(KeyStroke("x"))) }
            }
        }
    }

    private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(BoardTaskPage.copyText(id: board.displayId(of: task), title: task.title), forType: .string)
    }

    private func step(_ symbol: String, _ help: String, _ by: Int) -> some View {
        let next = BoardTaskPage.neighbour(of: task.id, in: order, step: by)
        return InspectorIconButton(symbol: symbol, help: help) { if let next { onOpen(next) } }.disabled(next == nil)
    }

    private func ask(_ prompt: KeyPrompt?) { if let prompt { desk.ask(prompt) } }

    private func comment() {
        let text = workspace.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.comment(on: task.id, BoardComment(author: .you, body: text))
        workspace.comment = ""
    }

    /// A file of the machine's is read with Luna's own token, so it opens once Luna has it, never by a link.
    private func openArtifact(_ artifact: TicketArtifact) { previewing = artifact }

    // MARK: - Keys

    /// `online` reads them as if the Harness answered.
    private func facts(online: Bool = false) -> TicketKeyFacts {
        var f = TicketKeyFacts.of(task, workspace: workspace, board: board, runs: runs, onBoard: false)
        if online { f.offline = nil }
        return f
    }

    private var pageFacts: TicketPageKeys.Facts {
        let items = ticket.map { TicketStoryFeed<EmptyView, EmptyView, EmptyView>.nav(story(of: $0), expanded: expanded) } ?? []
        let at = items.first { $0.id == cursor }
        return TicketPageKeys.Facts(ticket: facts(), section: workspace.section.rawValue, sections: ticket.map { bench($0).tabs.count } ?? 1, hasRows: !items.isEmpty,
                             foldable: at.map { $0.kind == .fold || !$0.threads.isEmpty } ?? false,
                             canEdit: ticket != nil, engines: ticket.map { EnginesPage.canPick(EnginesPage($0, workspace.detail, packs: workspace.packs, engines: workspace.engines).rows) } ?? false, merged: ticket?.card.mergedInto != nil, hasEvidence: ticket?.card.evidence != nil)
    }

    /// The gate's surface, after the page's own.
    nonisolated static let gatePart = 1

    private var source: KeySource {
        KeySource([
            .surface(TicketPageKeys.self, facts: { pageFacts }, run: run, prompt: prompt),
            .surface(TicketGateKeys.self, facts: { facts() }, run: { action, _ in runGate(action) }, prompt: { action in ticket.flatMap { workspace.verbs.prompt(action, $0, detail: workspace.detail) } }),
        ], commands: TicketCommands(verbs: workspace.verbs, ticket: { workspace.ticket }, detail: { workspace.detail }, store: store, onOpen: onOpen, help: {}).commands)
    }

    private func runGate(_ action: TicketGateKeys.Action) {
        guard let ticket else { return }
        switch action {
        case .answer: show(.question)
        case .pull: openPR()
        case .run: if let s = runs.liveSession(for: task) { onOpenSession(s.id) } else { show(.runs) }
        case .startHere: runs.startHere(task.id)
        case .openGate, .openExcuse:
            workspace.picked = nil
            revealBench()
        default: workspace.verbs.run(action, ticket)
        }
    }

    private func openPR() {
        if let url = prURL { openURL(url) }
    }

    private var prURL: URL? { workspace.detail?.ship?.pr.flatMap { URL(string: $0.url) } ?? task.pullRequest?.url }

    private func prompt(_ action: TicketPageKeys.Action) -> KeyPrompt? {
        guard let ticket else { return nil }
        switch action {
        case .ship: return workspace.verbs.prompt(.ship, ticket, detail: workspace.detail)
        case .engine:
            // The Runs tab, at its engines, while the picker asks.
            reveal(.runs); enginesJump += 1
            let rows = EnginesPage(ticket, workspace.detail, packs: workspace.packs, engines: workspace.engines).rows
            return rows.first { !$0.isFixed }.map { workspace.verbs.engine(ticket, $0) }
        case .undoDuplicate: return workspace.verbs.undoDuplicate(ticket)
        case .notUseful: return workspace.verbs.notUseful(ticket)
        default: return nil
        }
    }

    private func run(_ action: TicketPageKeys.Action, _ stroke: KeyStroke) {
        guard let ticket else { if action == .close { onBack() }; return }
        switch action {
        case .section: if let n = stroke.digit, let tab = TicketPageKeys.tab(digit: n, in: bench(ticket).tabs.map(\.tab)) { reveal(tab) }
        case .nextSection: stepTab(1, ticket)
        case .previousSection: stepTab(-1, ticket)
        case .down: move(1)
        case .up: move(-1)
        case .first: move(to: 0)
        case .last: move(to: .max)
        case .halfDown: move(8)
        case .halfUp: move(-8)
        case .open: openCursor()
        case .references: break
        case .fold: foldCursor()
        // Which one is typed; the command asks before it ends this one.
        case .duplicate: desk.openPalette(text: "dup ")
        // The description is in Overview: show it, then open its editor (at once if Overview is up, else as it appears).
        case .edit:
            let there = selectedTab(ticket) == .overview
            readTicket()
            if there { editRequest += 1 }
            pendingEdit = true
            Task { try? await Task.sleep(for: .milliseconds(500)); pendingEdit = false }
        case .comment: commenting = true
        case .issue: if let url = TicketKeyFacts.issue(ticket) { openURL(url) }
        case .useful: workspace.verbs.rate(ticket, useful: true)
        case .close: if sheet { sheet = false } else { onBack() }
        case .ship, .engine, .undoDuplicate, .notUseful: break
        }
    }

    // MARK: - The story's items

    private var items: [TicketStoryFeed<EmptyView, EmptyView, EmptyView>.Nav] {
        ticket.map { TicketStoryFeed<EmptyView, EmptyView, EmptyView>.nav(story(of: $0), expanded: expanded) } ?? []
    }

    /// j and k: one item on; the first key of all stands on the newest, which is where the feed opens.
    private func move(_ by: Int) {
        let all = items
        guard !all.isEmpty else { return }
        guard let at = all.firstIndex(where: { $0.id == cursor }) else { cursor = all[all.count - 1].id; return }
        cursor = all[min(max(0, at + by), all.count - 1)].id
    }

    private func move(to index: Int) {
        let all = items
        if !all.isEmpty { cursor = all[min(index, all.count - 1)].id }
    }

    /// ↩: an item opens its tab, a fold opens in place.
    private func openCursor() {
        guard let item = items.first(where: { $0.id == cursor }) else { return }
        if let tab = item.tab { reveal(tab) } else { toggle(item.id) }
    }

    /// Space: a fold, or the threads of a review.
    private func foldCursor() {
        guard let item = items.first(where: { $0.id == cursor }) else { return }
        if item.kind == .fold { toggle(item.id); return }
        let open = item.threads.contains { expanded.contains($0) }
        withAnimation(Motion.select(reduceMotion)) { if open { expanded.subtract(item.threads) } else { expanded.formUnion(item.threads) } }
    }

    private func toggle(_ id: String) {
        withAnimation(Motion.select(reduceMotion)) { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } }
    }

    private func stepTab(_ by: Int, _ ticket: MachineTicket) {
        if let tab = TicketPageKeys.step(by, from: selectedTab(ticket), in: bench(ticket).tabs.map(\.tab)) { reveal(tab) }
    }
}
