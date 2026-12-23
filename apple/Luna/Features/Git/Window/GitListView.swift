import SwiftUI
import LunaDesign
import AppKit
import BuddyEngine

/// Git's list, as the study draws it: one band (the view's name and its
/// line, the sort, the sync pill, Filter and the side panel's toggle), the
/// notices, then the groups with the rows that say why they wait, or What
/// changed's feed. ↑↓ walk the rows, ↩ opens the review, x or a right-click
/// opens a row's actions, c t v m ⇧X o run one. Before the first read the
/// rows are still skeletons; when GitHub can't be read it says why above
/// what was read; with nothing waiting it says so; with no machine it asks
/// for one.
struct GitListView: View {
    let onRun: (GitAction, GitPull) -> Void
    var onSearch: () -> Void = {}
    /// The window's side panel, shown or hidden from the band's end as on the board.
    var inspector: Binding<Bool>? = nil
    @Environment(GitStore.self) private var git
    @Environment(IslandState.self) private var state
    @Environment(BoardStore.self) private var board
    /// The Luna machine's keys, questions and accounts.
    @Environment(GitDesk.self) private var desk
    /// The row whose actions are open.
    @State private var menuFor: String?
    @State private var filtering = false
    @State private var syncing = false
    /// The list is short of room: the band and the rows give up their words.
    @State private var narrow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = Date()
        VStack(spacing: 0) {
            band(now: now)
            HarnessGate(subject: .init(name: "Pull requests", plural: true), isSetUp: GitStore.hasMachine) { list(now: now) }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { narrow = $0 }
    }

    /// Nothing was read yet and nothing went wrong: the Harness is up and the first read is on its way.
    private var firstRead: Bool {
        state.githubSnapshot == nil && (state.githubError ?? "").isEmpty && state.machineProblem == nil && !git.gated
    }

    @ViewBuilder private func list(now: Date) -> some View {
        let pulls = git.pulls
        let groups = git.groups
        let count = git.shownCount
        // Read once for every row: the repositories' colours are the board's projects'.
        let projects = board.board.projects
        let snapshot = state.githubSnapshot
        let capped = Self.capped(snapshot, view: git.view)
        VStack(spacing: 0) {
            if git.view == .changed {
                noticeStack(now: now).padding(.horizontal, 14)
                feed(now: now)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            noticeStack(now: now)
                            if firstRead {
                                skeletons
                            } else {
                                if snapshot != nil, git.view == .needsYou, count == 0, git.query.isEmpty {
                                    GitNothingCard(line: GitInbox.nothingLine(pulls)).padding(.vertical, 12)
                                }
                                ForEach(Array(groups.enumerated()), id: \.element.id) { i, g in
                                    groupView(g, caption: g.folded && !(i > 0 && groups[i - 1].folded), now: now, projects: projects,
                                              capped: g.kind == .reviewRequested ? capped.reviews : nil)
                                }
                                if groups.isEmpty, snapshot != nil, !(git.view == .needsYou && count == 0 && git.query.isEmpty) {
                                    Text(git.query.isEmpty ? "No pull request here." : "No pull request matches “\(git.query)”.")
                                        .font(.system(size: 12)).foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity).padding(.top, 40)
                                }
                                if let mine = capped.mine {
                                    GitCappedLink(text: mine + " of your pull requests listed", url: Self.minePage)
                                        .padding(.horizontal, 4).padding(.top, 12).padding(.bottom, 6)
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        // One popover for the list, at the row whose actions are open.
                        .overlayPreferenceValue(GitMenuAnchor.self) { anchor in
                            GeometryReader { geo in
                                let r = anchor.map { geo[$0] } ?? .zero
                                Color.clear
                                    .frame(width: r.width, height: r.height)
                                    .popover(isPresented: menuShown, arrowEdge: .bottom) {
                                        if let p = git.pull(menuFor) {
                                            GitActionMenu(pull: p, readAt: state.githubUpdatedAt) { a in run(a, p) }
                                        }
                                    }
                                    // Laid out there, not offset: the popover points at the frame.
                                    .padding(.leading, r.minX).padding(.top, r.minY)
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: git.selected) { _, id in
                        if let id { withAnimation(Motion.select(reduceMotion)) { scroll.scrollTo(id) } }
                    }
                }
            }
            KeyFooter(desk: desk.keys)
        }
        .surfaceKeys(desk.keys, keySource)
        .onAppear {
            if git.selected == nil || !git.order.contains(git.selected ?? "") { git.selected = git.order.first }
        }
        .animation(Motion.fade(reduceMotion), value: git.view)
    }

    /// When GitHub can't be read, and why: what the card advises follows from it.
    private var unreadable: GitOffline? {
        // The Luna machine being down is what keeps the list stale, said in its words.
        if let why = state.machineProblem { return .machineDown(why) }
        return GitOffline.kind(error: state.githubError, read: state.githubSnapshot != nil)
    }

    /// The actions open on a row, as the one popover's binding.
    private var menuShown: Binding<Bool> {
        Binding(get: { menuFor != nil }, set: { if !$0 { menuFor = nil } })
    }

    // MARK: Capped searches

    /// GitHub's two searches read one page each: "20 of 25" where they were cut,
    /// for Review requested's section and for yours at the foot; nil where nothing was.
    /// A repository's view is left out: the totals are every repository's.
    nonisolated static func capped(_ snapshot: GitHubSnapshot?, view: GitView) -> (reviews: String?, mine: String?) {
        guard let snapshot else { return (nil, nil) }
        if case .repository = view { return (nil, nil) }
        if view == .allRepos { return (nil, nil) }
        if case .account = view { return (nil, nil) }
        let mineShown: Bool = switch view {
        case .needsYou, .harness, .changed, .repository, .allRepos, .account: true
        case .split(let s): s != .reviewRequested
        }
        let reviewsShown: Bool = if case .split(let s) = view { s == .reviewRequested } else { true }
        return (reviewsShown ? snapshot.reviewsListed.label : nil, mineShown ? snapshot.mineListed.label : nil)
    }

    /// GitHub's own lists, for the ones a page left out.
    static let reviewsPage = URL(string: "https://github.com/pulls/review-requested")!
    static let minePage = URL(string: "https://github.com/pulls")!

    // MARK: Band

    private var bandState: GitBandState {
        git.gated ? .offline : !GitStore.hasMachine ? .notConnected : firstRead ? .firstRead(accounts: desk.readers.count) : .live
    }

    private func band(now: Date) -> some View {
        let pulls = git.shownPulls
        let live = bandState == .live
        let facts = GitBandFacts(view: git.view, shown: git.shownCount,
                                 accounts: desk.isMixed ? GitInbox.accounts(pulls, in: git.view) : 0,
                                 sort: git.sort, unseen: git.unseen, seenAt: git.seenAt, keepsActivity: git.keepsActivity)
        return WindowBand {
            VStack(alignment: .leading, spacing: 1) {
                Text(GitInbox.title(git.view, readers: desk.readers)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(GitHealth.band(facts, state: bandState)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(-1)
            Spacer(minLength: 8)
            if live, git.view != .changed { sortSegments }
            syncPill()
            ComposerChip(open: filtering, help: "Show one repository's pull requests", chevron: false, action: { filtering.toggle() }) {
                HStack(spacing: 5) {
                    if narrow {
                        Label("Filter", systemImage: "line.3.horizontal.decrease").labelStyle(.iconOnly)
                    } else {
                        Label(git.repository.map(GitInbox.shortName) ?? "Filter", systemImage: "line.3.horizontal.decrease")
                        InspectorKeycap(keys: PullKeys.keys(.filter))
                    }
                }
            }
            .disabled(!live)
            .popover(isPresented: $filtering, arrowEdge: .bottom) {
                let repos = GitInbox.repositories(pulls)
                PopoverList(title: "Repository", rows: [PopoverListRow(id: "", title: "Every repository", detail: "\(pulls.count) open")]
                            + repos.map { PopoverListRow(id: $0.name, title: $0.shortName, detail: "\($0.count) open" + ($0.hasCheckout ? "" : " · no checkout")) },
                            chosen: git.repository ?? "", width: 260,
                            onPick: { id in git.repository = id.isEmpty ? nil : id; filtering = false }) { EmptyView() }
            }
        } trailing: {
            if let inspector { InspectorToggle(isOn: inspector) }
        }
    }

    private var sortSegments: some View {
        let pick = Binding(get: { git.sort }, set: { git.sort = $0 })
        return ThemedSegments(segments: GitSort.allCases.map { ThemedSegment(id: $0, label: narrow ? $0.short : $0.label) },
                              selection: pick, raised: true)
            .fixedSize()
    }

    /// The pill counts up: its words are made again every 30 s, as Jira's does.
    private func syncPill() -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let pill = GitHealth.pill(readAt: state.githubUpdatedAt, readers: desk.readers, error: readError, served: served,
                                      gated: git.gated, reading: firstRead || git.readStarted, now: context.date)
            JiraSyncPill(pill: pill, open: syncing, narrow: narrow, action: { syncing.toggle() })
                .popover(isPresented: $syncing, arrowEdge: .bottom) {
                    JiraSyncPopover(
                        sites: GitHealth.popover(readers: desk.readers, gated: git.gated, counts: accountCounts, repos: accountRepos, now: context.date),
                        foot: GitHealth.popoverFoot(gated: git.gated, readAt: state.githubUpdatedAt), gated: git.gated,
                        reading: git.refreshing,
                        onReadAgain: { git.refresh() },
                        onRenew: { syncing = false; openGitHubSettings() },
                        onTryAgain: { git.refresh() },
                        service: "GitHub")
                }
        }
    }

    // MARK: Notices

    private func openGitHubSettings() { state.openSettings(at: .machineGitHub) }

    private var readError: String? { (state.githubError ?? "").isEmpty ? nil : state.githubError }

    /// False when GitHub is off on the Harness: the desk says so, and nothing else says it.
    private var served: Bool? { desk.notice == nil ? nil : false }

    /// Pull requests by the account that reads them.
    private var accountCounts: [String: Int] {
        git.pulls.reduce(into: [:]) { if case .id(let id) = $1.pr.machine?.account { $0[id, default: 0] += 1 } }
    }

    /// The repositories each account reads, from the pull requests it carries.
    private var accountRepos: [String: [String]] {
        var out: [String: [String]] = [:]
        for p in git.pulls {
            guard case .id(let id) = p.pr.machine?.account, !(out[id] ?? []).contains(p.pr.repository) else { continue }
            out[id, default: []].append(p.pr.repository)
        }
        return out
    }

    /// One notice per problem. The poll's error is the offline card's: it is left out here so it is said once.
    @ViewBuilder private func noticeStack(now: Date) -> some View {
        let notices = GitHealth.notices(readers: desk.readers, error: nil, served: served, unchosen: GitAccountWords.unchosen(git.shownPulls),
                                        gated: git.gated, counts: accountCounts, readAt: state.githubUpdatedAt)
        VStack(spacing: 6) {
            if !firstRead, let offline = unreadable {
                GitOfflineCard(offline: offline, readAgo: offline == .unread ? nil : state.githubUpdatedAt.map { GitInbox.age($0, now: now) })
            }
            ForEach(notices) { n in JiraNoticeView(notice: n, onRenew: openGitHubSettings) }
        }
        .padding(.top, 10)
    }

    // MARK: Groups

    @ViewBuilder private func groupView(_ g: GitGroup, caption: Bool, now: Date, projects: [BoardProject], capped: String?) -> some View {
        let open = GitGroups.isOpen(g, toggled: git.toggled)
        let ink: Color = g.kind == .harness ? InspectorInk.approval : g.folded ? GitInk.faint : GitInk.strong
        HStack(spacing: 8) {
            Button {
                withAnimation(Motion.select(reduceMotion)) {
                    if git.toggled.contains(g.kind) { git.toggled.remove(g.kind) } else { git.toggled.insert(g.kind) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 11)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .animation(Motion.select(reduceMotion), value: open)
                    Text(g.kind.sectionLabel)
                    Text("\(g.pulls.count)").fontWeight(.medium).foregroundStyle(GitInk.faint)
                    if let why = g.kind.why ?? (caption ? "not waiting on you" : nil) {
                        Text(why).font(.system(size: 11.5, weight: .regular)).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ink)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            if let capped { GitCappedLink(text: capped, url: Self.reviewsPage) }
        }
        .padding(.horizontal, 4).padding(.top, 12).padding(.bottom, 6)
        if open {
            ForEach(g.pulls) { p in
                GitPullRow(pull: p, selected: git.selected == p.id, now: now,
                           repoHex: GitInbox.colorHex(p.pr.repository, projects: projects),
                           account: desk.tag(p),
                           onPick: { git.selected = p.id; desk.keys.refocus() },
                           onMenu: { menuFor = p.id },
                           onRun: { a in run(a, p) },
                           story: git.stories[p.id], narrow: narrow,
                           onButton: { button in press(button, on: p) })
                    .id(p.id)
                    .anchorPreference(key: GitMenuAnchor.self, value: .bounds) { menuFor == p.id ? $0 : nil }
            }
        }
    }

    /// A row's button: the pick follows it, then it does what its words say.
    private func press(_ button: GitRowButton, on pull: GitPull) {
        git.selected = pull.id
        switch button {
        case .review, .reviewAgain: git.openReview()
        case .readReview:
            git.inspectorTab = .activity
            inspector?.wrappedValue = true
        case .answerThreads: onRun(.answerThreads, pull)
        case .merge: desk.ask(.merge, pull)
        }
    }

    // MARK: The feed

    private func feed(now: Date) -> some View {
        @Bindable var git = git
        return GitFeedView(days: git.feedDays, counts: git.feedCounts, filter: $git.feedFilter, selected: git.selectedEntry,
                           seenAt: git.seenAt, now: now, reading: firstRead, keepsActivity: git.keepsActivity,
                           onPick: { entry in
                               git.selectedEntry = entry.id
                               git.selected = entry.pullID
                               desk.keys.refocus()
                           },
                           onMarkSeen: { Task { await git.markSeen() } })
    }

    // MARK: Skeletons

    /// Six static rows: nothing pulses, so Reduce Motion has nothing to stop.
    private var skeletons: some View {
        VStack(spacing: 16) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 10) {
                    Circle().fill(Color.primary.opacity(0.08)).frame(width: 16, height: 16)
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 96, height: 10)
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 40, height: 10)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08))
                            .frame(width: geo.size.width * CGFloat(62 - i * 6) / 100, height: 10)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 40, height: 10)
                }
                .frame(height: 16)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading GitHub")
    }

    // MARK: Keys

    private var keySource: KeySource {
        KeySource([.surface(PullKeys.self, facts: {
            var facts = desk.facts(git.pick, filtered: git.repository != nil, refreshing: git.refreshing, hasAll: state.githubAllSnapshot != nil,
                                   hasRows: !git.order.isEmpty)
            facts.inFeed = git.view == .changed
            facts.hasUnseen = git.unseen > 0
            return facts
        }, run: { action, stroke in perform(action, stroke) }, prompt: { action in
            guard let pick = git.pick else { return nil }
            return action == .clone ? desk.clonePrompt(pick) : PullKeys.action(action).flatMap { desk.prompt($0, pick) }
        })], commands: .init(run: { command in
            switch command {
            case .filter(let text): git.query = text
            case .view(.pulls): git.view = .needsYou
            default: return PaletteProblem("That isn't Pulls': open it from its own view")
            }
            return nil
        }, ask: { _ in .failure(PaletteProblem("That isn't Pulls': open it from its own view")) }))
    }

    private func perform(_ action: PullKeys.Action, _ stroke: KeyStroke) {
        let order = git.order
        func pick(_ id: String?) {
            git.selected = id
            // The feed's wash follows the pick to that pull request's newest entry.
            if git.view == .changed { git.selectedEntry = git.feedEntries.first { $0.pullID == id }?.id }
        }
        func move(_ by: Int) { pick(GitStore.step(order, from: git.selected, by: by)) }
        switch action {
        case .up: move(-1)
        case .down: move(1)
        case .halfUp: move(-8)
        case .halfDown: move(8)
        case .first: pick(order.first)
        case .last: pick(order.last)
        case .previousSplit: git.view = PullKeys.step(from: git.view, by: -1, hasAll: state.githubAllSnapshot != nil)
        case .nextSplit: git.view = PullKeys.step(from: git.view, by: 1, hasAll: state.githubAllSnapshot != nil)
        case .split: if let digit = stroke.digit, GitGroups.digits.indices.contains(digit - 1) { git.view = GitGroups.digits[digit - 1] }
        case .allRepos: git.view = .allRepos
        case .find: onSearch()
        case .filter: filtering = true
        case .everyRepo: git.repository = nil
        case .refresh: git.refresh()
        case .openReview: git.openReview()
        case .menu: menuFor = git.selected
        case .markSeen: Task { await git.markSeen() }
        case .fixCI, .review, .threads, .open:
            if let pick = git.pick, let a = PullKeys.action(action) { run(a, pick) }
        // Asked first: their prompts act.
        case .merge, .close, .clone: break
        }
    }

    /// An action on a row, from its menu, a key or VoiceOver: the one way
    /// the list hands it to the window, which asks or starts it. One that
    /// can't run does nothing but say so.
    private func run(_ action: GitAction, _ pull: GitPull) {
        guard GitInbox.blocker(pull, action, directBuild: GitStore.directBuild) == nil else { NSSound.beep(); return }
        menuFor = nil
        // What sends is asked by the list's own question, where only y answers.
        if action == .merge || action == .close { desk.ask(action, pull) } else { onRun(action, pull) }
    }
}

/// Where the open actions' row is, for the list's one popover.
private struct GitMenuAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// "20 of 25 · Open on GitHub": a search GitHub cut at a page, and where the rest are.
struct GitCappedLink: View {
    let text: String
    let url: URL
    var body: some View {
        HStack(spacing: 4) {
            Text(text).foregroundStyle(GitInk.faint)
            Text("·").foregroundStyle(GitInk.faint)
            Button("Open on GitHub") { if !HookServer.isTestHost { NSWorkspace.shared.open(url) } }
                .buttonStyle(.plain).foregroundStyle(SettingsTheme.accent)
                .help("GitHub's search gave Luna one page: the rest are on GitHub")
        }
        .font(.system(size: 11))
        .fixedSize()
    }
}

/// "Nothing needs you": a green check, and what is left.
struct GitNothingCard: View {
    let line: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(InspectorInk.added)
                .frame(width: 30, height: 30).background(InspectorInk.state(.finished).opacity(0.17), in: Circle())
            Text("Nothing needs you").font(.system(size: 12.5, weight: .semibold))
            Text(line).font(.system(size: 12)).foregroundStyle(GitInk.strong).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
    }
}

/// Why GitHub can't be read, from what the machine's poll left: the machine can't be reached, GitHub
/// refused it or said something else, or there is no read yet. Each has its own advice.
enum GitOffline: Equatable {
    case unread
    /// GitHub's words, or the machine's.
    case failed(String)
    /// The Luna machine can't be reached, or refused Luna: its words.
    case machineDown(String)

    /// Nil when GitHub was read and nothing went wrong since: "not read yet" otherwise.
    static func kind(error: String?, read: Bool) -> GitOffline? {
        guard let error, !error.isEmpty else { return read ? nil : .unread }
        return .failed(error)
    }

    var title: String { "GitHub can't be read" }

    var reason: String {
        switch self {
        case .unread: "GitHub hasn't been read yet."
        case .failed(let error): error.hasSuffix(".") ? error : error + "."
        case .machineDown(let why): why
        }
    }

    /// The command that fixes it, to copy into a terminal.
    var command: String? {
        switch self {
        case .machineDown: "make up"
        default: nil
        }
    }

    /// What to do when there is no command.
    var advice: String? {
        switch self {
        case .machineDown: "Luna connects again by itself."
        default: nil
        }
    }

    /// Settings → Integrations → GitHub is where an account GitHub refused is replaced.
    var opensSettings: Bool {
        if case .failed = self { true } else { false }
    }
}

/// "GitHub can't be read": why, what the list shows, and what fixes it.
struct GitOfflineCard: View {
    @Environment(IslandState.self) private var state
    let offline: GitOffline
    /// How long ago the list shown was read; nil when nothing was.
    let readAgo: String?
    @State private var copied = false

    /// "GitHub refused the token (401). The list shows what was read 2 h ago."
    nonisolated static func line(reason: String, readAgo: String?) -> String {
        reason + (readAgo.map { " The list shows what was read \($0) ago." } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12.5)).foregroundStyle(InspectorInk.approval)
                Text(offline.title).font(.system(size: 12.5, weight: .semibold))
            }
            Text(Self.line(reason: offline.reason, readAgo: readAgo)).font(.system(size: 12)).foregroundStyle(GitInk.strong)
                .fixedSize(horizontal: false, vertical: true)
            if let advice = offline.advice {
                Text(advice).font(.system(size: 12)).foregroundStyle(GitInk.faint).fixedSize(horizontal: false, vertical: true)
            }
            if let command = offline.command {
                HStack {
                    Text(command).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copied = true
                    }
                    .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 7, style: .continuous))
            }
            if offline.opensSettings {
                Button("Open Settings → Integrations → GitHub") { state.openSettings(at: .machineGitHub) }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24))
            }
        }
        .inspectorCard(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
        .frame(maxWidth: 420, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
