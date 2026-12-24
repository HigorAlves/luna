import SwiftUI
import LunaDesign
import AppKit

#if !APPSTORE
/// The picked pull request beside the list, 400 pt as the study draws it: the header (repository, number,
/// Open on GitHub, More, title, facts), the box that says what stands in the way, the Harness's card and
/// chips, the ticket, the tabs Activity, Threads, Files and Checks, and a foot that says why Merge is off.
/// It has no `.id`: it takes a new pick in place, keeps its tab, and resets one pick's state in `.task(id:)`.
struct GitInspector: View {
    let pull: GitPull
    let now: Date
    let onRun: (GitAction) -> Void
    var onOpenTicket: (UUID) -> Void = { _ in }
    /// The board ticket, read once as the pick changes: the board is not
    /// watched from here.
    @State private var ticketCard: GitTicketCard?
    @State private var moreHead = false
    @State private var moreFoot = false
    @Environment(GitDesk.self) private var desk
    @Environment(BoardStore.self) private var board
    @Environment(GitStore.self) private var git
    @Environment(GitPullDetails.self) private var details
    @Environment(BoardNavigator.self) private var nav
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 400

    private static let harnessAnchor = "harness"

    var body: some View {
        let detail = details.detail(pull)
        let note = git.harnessNotes[pull.id]
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            boxView(detail)
                            harness
                            ticket
                            tabs(detail)
                            tabBody(detail, note: note)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 14)
                    }
                    .scrollIndicators(.never)
                    if git.inspectorTab == .threads {
                        GitPullComposer(pull: pull).id(pull.id).padding(.horizontal, 16).padding(.bottom, 8)
                    }
                    foot(note, proxy: proxy)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: pull.id) {
            // One inspector takes each pick in place: what was open for the last one closes.
            moreHead = false
            moreFoot = false
            ticketCard = GitStore.ticketCard(for: pull.pr, in: board.board)
            await read()
            await readPatches()
        }
        .task(id: stamp) { await read() }
    }

    /// What the list says of the pick; when it moves, the detail, the timeline and the checks are read again.
    private var stamp: String {
        "\(pull.id) \(pull.pr.updatedAt.timeIntervalSince1970) \(pull.pr.machine?.head ?? "") \(pull.pr.unresolvedThreads) \(pull.checks.state) \(pull.checks.passed)/\(pull.checks.total)"
    }

    private func read() async {
        async let detail: Void = details.read(pull)
        async let timeline: Void = details.readTimeline(pull)
        async let checks: Void = details.readChecks(pull)
        _ = await (detail, timeline, checks)
    }

    /// The code under each open thread, for the Threads tab: a few files at most.
    private func readPatches() async {
        let paths = (details.detail(pull)?.open ?? []).compactMap(\.path)
        for path in NSOrderedSet(array: paths).array.compactMap({ $0 as? String }).prefix(6) {
            await details.readPatch(path, of: pull)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                GitRepoDot(hex: GitInbox.colorHex(pull.pr.repository, projects: board.board.projects))
                Text(pull.repoName)
                Text(verbatim: "#\(pull.pr.number)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.primary).textSelection(.enabled)
                Spacer(minLength: 4)
                InspectorIconButton(symbol: "arrow.up.right", help: "Open on GitHub (o)") { onRun(.openOnGitHub) }
                Button { moreHead = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("More (x)")
                .accessibilityLabel("More")
                .popover(isPresented: $moreHead, arrowEdge: .bottom) { moreList }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .frame(height: 22)
            Text(pull.pr.title).font(.system(size: 15, weight: .semibold)).lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.top, 6).padding(.bottom, 9)
            facts
            GitReadAs(pull: pull).id(pull.id).padding(.top, 8)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    private var facts: some View {
        WrapLayout(spacing: 6) {
            chip {
                GitAvatar(login: pull.pr.author, mine: pull.mine, size: 14)
                Text(pull.pr.author).lineLimit(1)
            }
            if !pull.pr.branch.isEmpty {
                chip {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                    Text(pull.pr.branch).lineLimit(1).truncationMode(.middle)
                    if !pull.pr.base.isEmpty {
                        Image(systemName: "arrow.right").font(.system(size: 8))
                        Text(pull.pr.base).lineLimit(1)
                    }
                }
                .font(.system(size: 11, design: .monospaced))
            }
            if let added = pull.pr.additions, let removed = pull.pr.deletions {
                chip {
                    GitCounts(additions: added, deletions: removed)
                    if let files = pull.pr.changedFiles { Text("· \(files) \(files == 1 ? "file" : "files")") }
                }
            }
            chip { Text("waiting " + GitInbox.age(GitInbox.waitingSince(pull), now: now)) }
            ForEach(pull.pr.labels, id: \.name) { label in chip { Text(label.name).lineLimit(1) } }
        }
    }

    private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 5) { content() }
            .font(.system(size: 11.5)).foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .fixedSize()
    }

    // MARK: More

    /// What is not a Harness's task, each off with why, then what this pull request is not offered.
    private var moreList: some View {
        let items = GitBox.more(pull, cloneOff: desk.cloneOff(pull), offline: desk.offline).map { entry -> PopoverListRow in
            let off: String? = switch entry.item {
            case .updateBranch: entry.off ?? desk.updateBranchOff(pull)
            case .ready: entry.off ?? desk.readyOff(pull)
            default: entry.off
            }
            return PopoverListRow(id: entry.item.rawValue, title: entry.item.title, off: off)
        }
        let hidden = GitBox.hidden(pull, directBuild: GitStore.directBuild).enumerated().map { index, entry in
            PopoverListRow(id: "hidden:" + entry.action.rawValue, title: entry.action.title, disabled: true,
                           section: index == 0 ? "Not offered here" : nil, off: entry.why)
        }
        let offered = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.off) })
        return PopoverList(title: nil, rows: items + hidden, chosen: nil, width: 280, foot: false,
                           onPick: { id in
                               guard let item = GitMoreItem(rawValue: id), offered[id] ?? nil == nil else { return }
                               moreHead = false
                               moreFoot = false
                               switch item {
                               case .close: desk.ask(.close, pull)
                               case .ready: desk.askReady(pull)
                               case .updateBranch: desk.askUpdateBranch(pull)
                               case .copyBranch:
                                   NSPasteboard.general.clearContents()
                                   NSPasteboard.general.setString(pull.pr.branch, forType: .string)
                               case .clone: desk.askClone(pull)
                               }
                           }) { EmptyView() }
    }

    // MARK: The box

    private func boxView(_ detail: GitPullDetails.Detail?) -> some View {
        let story = GitBox.box(pull, threads: detail?.threads, checks: details.checks(pull), now: now)
        var working: Set<GitBoxStep> = []
        if desk.isWorking(.init(pull.id, GitPullDetails.Part.rerun.name)) { working.insert(.runAgain) }
        if desk.isWorking(.init(pull.id, "updateBranch")) { working.insert(.updateBranch) }
        var off: [GitBoxStep: String] = [:]
        if let why = desk.off(pull) { off[.runAgain] = why }
        if let why = desk.updateBranchOff(pull) { off[.updateBranch] = why }
        if let why = GitInbox.blocker(pull, .answerThreads) { off[.answerThreads] = why }
        return GitBoxView(box: story, working: working, off: off) { step in
            switch step {
            case .runAgain: if let asked = details.prompt(.rerun, on: pull) { desk.keys.ask(asked) }
            case .startReview: git.openReview()
            case .openThreads: git.inspectorTab = .threads
            case .answerThreads: onRun(.answerThreads)
            case .updateBranch: desk.askUpdateBranch(pull)
            }
        }
    }

    // MARK: The Harness

    private var harness: some View {
        VStack(alignment: .leading, spacing: 10) {
            GitMachineCard(pull: pull).id(pull.id)
            GitHarnessChips(actions: GitBox.chips(pull, directBuild: GitStore.directBuild), onRun: run)
        }
        .id(Self.harnessAnchor)
    }

    private func run(_ action: GitAction) {
        if action == .merge || action == .close { desk.ask(action, pull) } else { onRun(action) }
    }

    /// The board ticket this pull request is: a click opens it on the board.
    @ViewBuilder private var ticket: some View {
        if let t = ticketCard {
            Button { onOpenTicket(t.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.split.3x1").font(.system(size: 12.5)).foregroundStyle(SettingsTheme.accent)
                    Text("\(t.label) · \(Text(t.stage).bold())")
                        .font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("Open ticket").font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .inspectorCard(padding: EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            .help("The board's ticket for this pull request: \(t.title)")
        }
    }

    // MARK: Tabs

    private func tabs(_ detail: GitPullDetails.Detail?) -> some View {
        func label(_ tab: GitInspectorTab, _ count: Int?) -> String {
            guard let count, count > 0 else { return tab.label }
            return "\(tab.label) \(count)"
        }
        let open = detail?.open.count ?? pull.pr.unresolvedThreads
        let files = detail?.files.count ?? pull.pr.changedFiles
        return ThemedSegments(
            segments: [ThemedSegment(id: GitInspectorTab.activity, label: label(.activity, nil)),
                       ThemedSegment(id: GitInspectorTab.threads, label: label(.threads, open)),
                       ThemedSegment(id: GitInspectorTab.files, label: label(.files, files)),
                       ThemedSegment(id: GitInspectorTab.checks, label: label(.checks, pull.checks.total))],
            selection: Binding(get: { git.inspectorTab }, set: { git.inspectorTab = $0 }), labelPadding: 0, labelSize: 11.5)
            .padding(.top, 4)
    }

    @ViewBuilder private func tabBody(_ detail: GitPullDetails.Detail?, note: GitHarnessNote?) -> some View {
        switch git.inspectorTab {
        case .activity:
            let timeline = details.timeline(pull)
            let reading = timeline == nil && details.isReadingTimeline(pull)
            readLine(reading)
            GitActivityList(
                entries: GitFeed.pullActivity(timeline: timeline, events: git.events, harness: note.flatMap { GitFeed.harnessEntry(pull, note: $0) },
                                              now: now, pullID: pull.id),
                reading: reading,
                onOpen: { path, line in git.review(pull.id, path: path, line: line.map { GitLineAnchor(path: path, line: $0) }) })
        case .threads:
            let reading = detail == nil && details.isReading(pull)
            readLine(reading)
            problem(detail)
            GitThreadsList(pull: pull, threads: detail?.threads ?? [], comments: detail?.comments ?? [], context: context(detail), reading: reading,
                           onOpenInReview: { thread in
                               git.review(pull.id, path: thread.path, line: thread.path.flatMap { path in thread.line.map { GitLineAnchor(path: path, line: $0) } })
                           })
                .id(pull.id)
        case .files:
            let reading = detail == nil && details.isReading(pull)
            readLine(reading)
            problem(detail)
            GitFilesList(files: GitReview.tree(detail?.files ?? [], threads: detail?.threads ?? [], viewed: git.viewed(of: pull)),
                         onOpen: { git.review(pull.id, path: $0) }, onOpenReview: { git.openReview() })
            checkoutCard
        case .checks:
            let read = details.checks(pull)
            let reading = read == nil && details.isReadingChecks(pull)
            readLine(reading)
            GitChecksList(pull: pull, read: read, reading: reading,
                          fixCI: GitBox.chips(pull, directBuild: GitStore.directBuild).first { $0 == .fixCI }, onRun: run)
        }
    }

    /// The code each open thread sits on, once its file is read.
    private func context(_ detail: GitPullDetails.Detail?) -> [String: [DiffLine]] {
        var lines: [String: [DiffLine]] = [:]
        for thread in detail?.threads ?? [] {
            guard let path = thread.path, let line = thread.line, case .read(let patch)? = details.patch(path, of: pull) else { continue }
            let found = GitReview.context(patch, line: line)
            if !found.isEmpty { lines[thread.id] = found }
        }
        return lines
    }

    @ViewBuilder private func problem(_ detail: GitPullDetails.Detail?) -> some View {
        if detail == nil, let why = details.problem(pull) {
            Text("Couldn't read it: \(why)").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Still, as every skeleton here is: the ring never moves; the part draws its own still lines.
    @ViewBuilder private func readLine(_ reading: Bool) -> some View {
        if reading {
            HStack(spacing: 7) {
                ZStack {
                    Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1.8)
                    Circle().trim(from: 0, to: 0.7).stroke(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
                Text(verbatim: "Reading \(pull.repoName) #\(pull.pr.number) from GitHub…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }

    /// Where the Harness has the repository: its folder, Show in Finder and New session here (this Mac's Harness only:
    /// a session's composer in that folder, nothing sent); none, Clone, asked first as C asks. It sits under the files.
    @ViewBuilder private var checkoutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Checkout").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            switch GitInbox.checkout(pull, harnessOnThisMac: git.harnessOnThisMac) {
            case .at(let folder, let opens):
                Label { Text(GitInbox.shortPath(folder, home: NSHomeDirectory())).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
                    icon: { Image(systemName: "folder").foregroundStyle(.secondary) }
                if opens {
                    HStack(spacing: 8) {
                        Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        Button("New session here", systemImage: "bubble.left.and.text.bubble.right") { nav.compose("", in: folder) }
                            .help("A new session in this folder: its composer, nothing sent")
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24))
                } else {
                    Text("On the Harness's host, not this Mac.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            case .cloning:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("The Harness is cloning \(pull.pr.repository)…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .none:
                Text("No checkout on the Harness: it clones \(pull.repoName) beside its other repositories.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                let off = desk.cloneOff(pull)
                Button("Clone", systemImage: "arrow.down.circle") { desk.askClone(pull) }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24))
                    .disabled(off != nil)
                    .help(off.map { "Off: \($0)" } ?? "Asks first; the Harness clones it (C)")
            }
        }
        .inspectorCard()
        .padding(.top, 6)
    }

    // MARK: Foot

    private func foot(_ note: GitHarnessNote?, proxy: ScrollViewProxy) -> some View {
        let slots = GitBox.foot(pull, harness: note)
        return VStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(["merge", "close", "clone", "updateBranch", "ready"], id: \.self) { part in
                    GitSheetFailure(text: desk.failure(.init(pull.id, part)))
                }
                HStack(spacing: 8) {
                    footButton(slots.primary, primary: true, proxy: proxy)
                    footButton(slots.secondary, primary: false, proxy: proxy)
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
        }
    }

    @ViewBuilder private func footButton(_ action: GitFootAction, primary: Bool, proxy: ScrollViewProxy) -> some View {
        switch action {
        case .merge:
            let why = GitInbox.blocker(pull, .merge)
            let merging = desk.isWorking(.init(pull.id, "merge"))
            Button { if why == nil, !merging { run(.merge) } } label: {
                HStack(spacing: 6) {
                    Text(merging ? "Merging…" : GitBox.mergeButton(pull)).lineLimit(1)
                    if why == nil { InspectorKeycap(keys: PullKeys.keycap(.merge), onAccent: primary) }
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: why == nil && primary ? .primary : .grey, height: 30, fullWidth: true,
                                              ink: why == nil ? nil : GitInk.faint))
            .help(why.map { "Off: " + $0 } ?? "Merge with the repository's method; asks first")
        case .startReview:
            Button { git.openReview() } label: {
                HStack(spacing: 6) { Text("Start review").lineLimit(1); InspectorKeycap(keys: "↩", onAccent: primary) }
            }
            .buttonStyle(InspectorButtonStyle(tone: primary ? .primary : .grey, height: 30, fullWidth: true))
            .help("Open the review page for this pull request")
        case .readReview:
            Button {
                withAnimation(Motion.select(reduceMotion)) { proxy.scrollTo(Self.harnessAnchor, anchor: .top) }
            } label: { Text("Read the review").lineLimit(1) }
                .buttonStyle(InspectorButtonStyle(tone: primary ? .primary : .grey, height: 30, fullWidth: true))
                .help("The Harness's draft, with the verdict it would post")
        case .reviewOnGitHub:
            Button {
                guard !HookServer.isTestHost else { return }
                NSWorkspace.shared.open(pull.pr.url.appending(path: "files"))
            } label: { Text("Review on GitHub ↗").lineLimit(1) }
                .buttonStyle(InspectorButtonStyle(tone: primary ? .primary : .grey, height: 30, fullWidth: true))
                .help("Opens the pull request's files on GitHub: your verdict is posted there")
        case .more:
            Button { moreFoot = true } label: {
                HStack(spacing: 6) { Text("More…").lineLimit(1); InspectorKeycap(keys: "x") }
            }
            .buttonStyle(InspectorButtonStyle(tone: primary ? .primary : .grey, height: 30, fullWidth: true))
            .help("Close, Ready for review, Update branch, Copy the branch, Clone")
            .popover(isPresented: $moreFoot, arrowEdge: .top) { moreList }
        }
    }
}
#else
/// The App Store build has no Harness, so Git shows its own page and never this panel.
struct GitInspector: View {
    let pull: GitPull
    let now: Date
    let onRun: (GitAction) -> Void
    var onOpenTicket: (UUID) -> Void = { _ in }

    static let width: CGFloat = 400

    var body: some View { EmptyView() }
}
#endif
