import SwiftUI
import LunaDesign
import AppKit

/// Jira's list, as the study draws it: the band (the view's name, a line of
/// facts, the grouping, the sync pill, Filter, New issue), then the site
/// notices and the groups with their rows, or What changed's feed. The
/// registry's keys (`JiraSurface`) walk the rows and act on the pick. With
/// no machine, one "Connect a Harness" card.
struct JiraListView: View {
    var onSearch: () -> Void = {}
    var onOpenTicket: (UUID) -> Void = { _ in }
    /// Discuss: the issue, and its ticket when the board has one.
    var onDiscuss: ((JiraIssue, UUID?) -> Void)? = nil
    /// The window's inspector, shown or hidden from the band's end as on the board.
    var inspector: Binding<Bool>? = nil
    @Environment(JiraWindow.self) private var window
    @Environment(JiraStore.self) private var jira
    @Environment(BoardStore.self) private var boardStore
    @Environment(IslandState.self) private var island
    @State private var filtering = false
    @State private var syncing = false
    /// The list is short of room (the machine's, with a site beside each issue).
    @State private var narrow = false
    @State private var keys = KeyDesk()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A row the window gave no story for: the study's quiet line.
    private static let noStory = JiraRowStory(run: nil, runWords: nil, need: nil, line: JiraLine(text: ""), action: nil, changed: false, importing: false)

    var body: some View {
        @Bindable var window = window
        let board = boardStore.board
        let now = Date()
        let listed = window.listed(board: board, now: now)
        VStack(spacing: 0) {
            list(listed, board: board, now: now)
            KeyFooter(desk: keys)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { narrow = $0 }
        .surfaceKeys(keys, source(listed, board: board, now: now))
        .onAppear { window.settle(listed.order) }
        .onChange(of: listed.order) { _, order in window.settle(order) }
        .animation(Motion.fade(reduceMotion), value: window.view)
        .sheet(isPresented: $window.creating) {
            JiraNewIssueSheet(projects: window.projects(board: board), onDone: { window.creating = false })
        }
        .sheet(item: $window.commenting) { issue in
            JiraCommentSheet(issue: issue, onDone: { window.commenting = nil })
        }
        .sheet(item: $window.moving) { issue in
            JiraMoveSheet(issue: issue, account: window.account(of: issue)?.displayName, machine: jira.machine, onDone: { window.moving = nil })
        }
        .sheet(item: $window.importing) { issue in
            JiraImportSheet(model: .live(issue, state: island, jira: jira, window: window), onDone: { window.importing = nil },
                            onOpenTicket: { id in window.importing = nil; onOpenTicket(id) })
        }
    }

    /// Nothing was read yet, and a read is under way or not answered: the rows are skeletons.
    private var firstRead: Bool {
        jira.lastRead == nil && (jira.reading || jira.state == .checking) && window.view != .found
    }

    private func list(_ listed: JiraWindow.Listed, board: Board, now: Date) -> some View {
        VStack(spacing: 0) {
            band(listed, board: board, now: now)
            HarnessGate(subject: .init(name: "Jira"), isSetUp: jira.hasMachine()) { issues(listed, now: now) }
        }
    }

    @ViewBuilder private func issues(_ listed: JiraWindow.Listed, now: Date) -> some View {
        VStack(spacing: 0) {
            if !jira.isSetUp {
                JiraNotSetUpCard().padding(.horizontal, 14).padding(.top, 14)
                Spacer(minLength: 0)
            } else if window.view == .changed {
                noticeStack(now).padding(.horizontal, 14)
                feed(listed, now: now)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            noticeStack(now)
                            if firstRead {
                                skeletons
                            } else {
                                ForEach(listed.groups) { g in groupView(g, listed: listed, now: now) }
                                if listed.groups.isEmpty { empty() }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 4)
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: window.selected) { _, key in
                        if let key { withAnimation(Motion.select(reduceMotion)) { scroll.scrollTo(key) } }
                    }
                }
            }
        }
    }

    // MARK: Notices

    private func openJiraSettings() { island.openSettings(at: .machineJira) }

    /// One notice per failing site, or one for all of them.
    @ViewBuilder private func noticeStack(_ now: Date) -> some View {
        let notices = JiraHealth.notices(jira.machineReads, state: jira.state, gated: window.gated, counts: openCounts(), now: now)
        if !notices.isEmpty {
            VStack(spacing: 6) {
                ForEach(notices) { n in JiraNoticeView(notice: n, onRenew: openJiraSettings) }
            }
            .padding(.top, 10)
        }
    }

    /// Open issues by site, for the notices, the sync popover and the sites' words.
    private func openCounts() -> [String: Int] {
        jira.assigned.filter { JiraInbox.section(of: $0) != .done }
            .reduce(into: [:]) { if let site = $1.site { $0[site, default: 0] += 1 } }
    }

    /// What each site's intake matched at the last read.
    private func matchedCounts() -> [String: Int] {
        window.intake.reduce(into: [:]) { if let site = $1.site { $0[site, default: 0] += 1 } }
    }

    // MARK: Keys

    private func facts(_ listed: JiraWindow.Listed, board: Board, now: Date) -> JiraSurface.Facts {
        let pick = window.pick(in: listed)
        let issue = pick.map { window.issue(for: $0) }
        let unseen = listed.days.contains { $0.entries.contains { JiraFeed.isNew($0, seenAt: window.seenAt, now: now) } }
        return JiraSurface.Facts(hasPick: pick != nil, hasTicket: pick?.ticket != nil, offline: window.offline,
                                 commentOff: issue?.off["comment"], importOff: issue?.off["import"],
                                 newOff: window.projects(board: board).isEmpty ? "no project is set up for Jira" : nil,
                                 isReading: window.refreshing || jira.reading,
                                 inFeed: window.view == .changed, moveOff: issue?.off["transition"], hasUnseen: unseen)
    }

    private func source(_ listed: JiraWindow.Listed, board: Board, now: Date) -> KeySource {
        KeySource([.surface(JiraSurface.self, facts: { facts(listed, board: board, now: now) }, run: { action, _ in
            perform(action, listed, board: board)
        })])
    }

    // MARK: Band

    private func band(_ listed: JiraWindow.Listed, board: Board, now: Date) -> some View {
        let projects = window.projects(board: board)
        let title: String = if case .project(let key, _) = window.view, let p = projects.first(where: { $0.key == key }) {
            JiraHealth.projectTitle(key: key, boardProject: p.project)
        } else {
            JiraInbox.title(window.view, found: window.found?.key)
        }
        let state: JiraBandState = window.gated ? .offline : !jira.isSetUp ? .notConnected
            : firstRead ? .firstRead(sites: jira.machineReads?.sites.count ?? 0) : .live
        let live = state == .live
        return WindowBand {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(JiraHealth.band(window.view, listed.band, state: state, now: now)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(-1)
            Spacer(minLength: 8)
            if live, listed.offersGrouping { groupingSegments(listed) }
            if jira.isSetUp { syncPill() }
            ComposerChip(open: filtering, help: "Show one Jira project's issues", chevron: false, action: { filtering.toggle() }) {
                bandLabel(window.project ?? "Filter", symbol: "line.3.horizontal.decrease")
            }
            .disabled(!live)
            .popover(isPresented: $filtering, arrowEdge: .bottom) { filterList(listed, projects: projects) }
            Button { window.creating = true } label: {
                Label("New issue", systemImage: "plus").labelStyle(.titleAndIcon)
            }
            .buttonStyle(InspectorButtonStyle(tone: .primary, height: 26))
            .disabled(!live || projects.isEmpty || window.offline != nil)
            .help(window.offline.map(JiraMachineWords.off) ?? (projects.isEmpty ? "Off: set a project up for Jira in Settings → Harness → Projects" : "Make an issue in Jira (n)"))
        } trailing: {
            if let inspector { InspectorToggle(isOn: inspector) }
        }
    }

    private func groupingSegments(_ listed: JiraWindow.Listed) -> some View {
        let pick = Binding(get: { listed.grouping }, set: { window.setGrouping($0) })
        return ThemedSegments(segments: JiraGrouping.allCases.map { ThemedSegment(id: $0, label: narrow ? $0.short : $0.label) },
                              selection: pick, raised: true)
            .fixedSize()
    }

    /// The pill counts up: its words are made again every 30 s, as Harness mode's running view does.
    private func syncPill() -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let reads = jira.machineReads
            let pill = JiraHealth.pill(reads, gated: window.gated, now: context.date, started: window.readStarted)
            JiraSyncPill(pill: pill, open: syncing, narrow: narrow, action: { syncing.toggle() })
                .popover(isPresented: $syncing, arrowEdge: .bottom) {
                    JiraSyncPopover(
                        sites: JiraHealth.popover(reads, gated: window.gated, counts: openCounts(), matched: matchedCounts(),
                                                  now: context.date, started: window.readStarted),
                        foot: JiraHealth.popoverFoot(reads, gated: window.gated), gated: window.gated,
                        reading: window.refreshing || jira.reading,
                        onReadAgain: { Task { await window.refresh() } },
                        onRenew: { syncing = false; openJiraSettings() },
                        onTryAgain: { Task { await window.refresh() } })
                }
        }
    }

    private func filterList(_ listed: JiraWindow.Listed, projects: [JiraWindowProject]) -> some View {
        let rows = [PopoverListRow(id: "", title: "Every project", detail: "\(listed.rows.count) here")]
            + Self.projectKeys(listed.rows).map { k in
                PopoverListRow(id: k, title: projects.first { $0.key == k }.map { JiraHealth.projectTitle(key: k, boardProject: $0.project) } ?? k,
                               detail: "\(listed.rows.filter { $0.issue.projectKey == k }.count) here")
            }
        return PopoverList(title: "Jira project", rows: rows, chosen: window.project ?? "", width: 260,
                           onPick: { id in window.project = id.isEmpty ? nil : id; filtering = false }) { EmptyView() }
    }

    /// A chip's words; its glyph alone where the band is short of room.
    @ViewBuilder private func bandLabel(_ title: String, symbol: String) -> some View {
        if narrow { Label(title, systemImage: symbol).labelStyle(.iconOnly) } else { Label(title, systemImage: symbol) }
    }

    /// The Jira projects the rows come from, in key order.
    nonisolated static func projectKeys(_ rows: [JiraIssueItem]) -> [String] {
        Array(Set(rows.map(\.issue.projectKey).filter { !$0.isEmpty })).sorted()
    }

    // MARK: Groups

    @ViewBuilder private func groupView(_ g: JiraGroup, listed: JiraWindow.Listed, now: Date) -> some View {
        let open = window.isOpen(g)
        let ink: Color = switch g.tone {
        case .plain: GitInk.strong
        case .warn: InspectorInk.approval
        case .faint: GitInk.faint
        }
        Button {
            withAnimation(Motion.select(reduceMotion)) { window.toggle(g.kind) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 11)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .animation(Motion.select(reduceMotion), value: open)
                Text(g.title).foregroundStyle(ink)
                Text("\(g.rows.count)").fontWeight(.medium).foregroundStyle(GitInk.faint)
                if let why = g.why { Text(why).font(.system(size: 11.5, weight: .regular)).foregroundStyle(.tertiary).lineLimit(1) }
                Spacer(minLength: 4)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ink)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 4).padding(.top, 12).padding(.bottom, 6)
        if open {
            ForEach(g.rows) { r in
                JiraIssueRow(row: r, selected: window.selected == r.id, due: JiraInbox.due(r.issue.dueAt, now: now, timeZone: window.timeZone(of: r.issue)),
                             site: window.site == nil ? window.siteTag(of: r.issue) : nil, narrow: narrow, importOff: window.offline ?? r.issue.off["import"],
                             onPick: { window.selected = r.id; keys.refocus() },
                             onImport: { importIssue(r) },
                             onOpenTicket: onOpenTicket,
                             story: listed.stories[r.id] ?? Self.noStory,
                             stale: isStale(r, now: now),
                             onMove: { window.moving = window.issue(for: r) },
                             onDiscuss: onDiscuss.map { discuss in { discuss(r.issue, r.ticket?.id) } })
                    .id(r.id)
            }
        }
    }

    /// Its site fails: the row shows what was read then.
    private func isStale(_ row: JiraIssueItem, now: Date) -> Bool {
        guard let site = row.issue.site, let facts = jira.machineReads?.site(site) else { return false }
        return JiraHealth.failureWords(facts, now: now, calendar: .current) != nil
    }

    // MARK: The feed

    private func feed(_ listed: JiraWindow.Listed, now: Date) -> some View {
        @Bindable var window = window
        return JiraFeedView(days: listed.days, counts: listed.filterCounts, filter: $window.feedFilter, selected: window.selected,
                            seenAt: window.seenAt, now: now, reading: firstRead, keepsActivity: jira.machineReads?.keepsActivity ?? true,
                            onPick: { window.selected = $0.id; keys.refocus() },
                            onMarkSeen: { Task { await window.markSeen() } },
                            onAction: { entry, action in
                                window.selected = entry.id
                                let row = listed.rows.first { $0.id == entry.issueId }
                                switch action {
                                case .move: if let row { window.moving = window.issue(for: row) }
                                case .openTicket: if let id = row?.ticket?.id { onOpenTicket(id) }
                                case .renew: openJiraSettings()
                                }
                            })
    }

    // MARK: Skeletons and empty words

    /// Six static rows: nothing pulses, so Reduce Motion has nothing to stop.
    private var skeletons: some View {
        VStack(spacing: 16) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)).frame(width: 16, height: 16)
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 66, height: 10)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08))
                            .frame(width: geo.size.width * CGFloat(60 - i * 6) / 100, height: 10)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 44, height: 10)
                }
                .frame(height: 16)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading Jira")
    }

    @ViewBuilder private func empty() -> some View {
        let words: String = if !window.query.isEmpty, JiraInbox.key(in: window.query) != nil {
            "No issue here matches \u{201C}\(window.query)\u{201D}. Press return to look it up in Jira."
        } else if !window.query.isEmpty {
            "No issue matches \u{201C}\(window.query)\u{201D}."
        } else {
            switch window.view {
            case .needs: "Nothing needs you."
            case .changed: "Nothing changed since you looked."
            case .assigned: "Nothing is assigned to you."
            case .intake: "Nothing new: the intakes matched nothing that waits."
            case .linked: "No ticket carries an issue yet."
            case .dueThisWeek: "Nothing is due this week."
            case .project: "No issue from this project here."
            case .found: "No issue here."
            }
        }
        Text(words).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.top, 40)
    }

    // MARK: Keys

    private func perform(_ action: JiraSurface.Action, _ listed: JiraWindow.Listed, board: Board) {
        let pick = window.pick(in: listed)
        switch action {
        case .up: window.selected = GitStore.step(listed.order, from: window.selected, by: -1)
        case .down: window.selected = GitStore.step(listed.order, from: window.selected, by: 1)
        case .search: onSearch()
        case .refresh: Task { await window.refresh() }
        case .newIssue: if jira.isSetUp { window.creating = true }
        case .open:
            guard let pick, let url = URL(string: pick.issue.url) else { NSSound.beep(); return }
            if !HookServer.isTestHost { NSWorkspace.shared.open(url) }
        case .importIssue:
            guard let pick, pick.ticket == nil else { NSSound.beep(); return }
            importIssue(pick)
        case .ticket:
            guard let id = pick?.ticket?.id else { NSSound.beep(); return }
            onOpenTicket(id)
        case .comment:
            guard let pick, jira.isSetUp else { NSSound.beep(); return }
            window.commenting = window.issue(for: pick)
        case .move:
            guard let pick else { NSSound.beep(); return }
            window.moving = window.issue(for: pick)
        case .markSeen: Task { await window.markSeen() }
        case .openIssue: window.openPickedEntry(board: board)
        }
    }

    /// The Import sheet on the row's issue, picked so its whole read
    /// follows; nothing is made or sent until the sheet's Create.
    private func importIssue(_ row: JiraIssueItem) {
        window.selected = row.id
        let issue = window.issue(for: row)
        Task { await window.startImport(issue) }
    }
}

/// The machine has no Jira site: where to add one.
struct JiraNotSetUpCard: View {
    @Environment(IslandState.self) private var island
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "link").font(.system(size: 12.5)).foregroundStyle(.secondary)
                Text("Jira isn't connected").font(.system(size: 12.5, weight: .semibold))
            }
            Text("Add a site in Settings → Integrations → Jira; the Harness keeps its token and reads it. Your issues, what is taken in and each ticket's issue show here.")
                .font(.system(size: 12)).foregroundStyle(GitInk.strong).fixedSize(horizontal: false, vertical: true)
            Button("Open Settings → Integrations → Jira") { island.openSettings(at: .machineJira) }
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24))
        }
        .inspectorCard(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        .frame(maxWidth: 420, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
