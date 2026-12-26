#if !APPSTORE
import SwiftUI
import LunaDesign
import BuddyEngine

/// The review in the window, as the study's `reviewPage()` draws it: the bar (the crumb, the progress,
/// File and Pull request steps), the files beside the diff, the keys at the foot. Merge and Close ask
/// first, and only y answers; a comment and a reply ask first through the line's own box.
struct GitReviewPage: View {
    let onRun: (GitAction, GitPull) -> Void
    var inspector: Binding<Bool>? = nil

    @Environment(GitStore.self) private var git
    @Environment(GitPullDetails.self) private var details
    @Environment(GitDesk.self) private var desk
    @Environment(IslandState.self) private var state
    @Environment(BoardStore.self) private var board
    @State private var menuOpen = false
    @State private var composing: GitLineAnchor?
    @State private var replying: String?

    var body: some View {
        if let place = git.review, let pull = git.pull(place.pull) {
            let detail = details.detail(pull)
            let tree = GitReview.tree(detail?.files ?? [], threads: detail?.threads ?? [], viewed: git.viewed(of: pull))
            let shown = place.path ?? GitReview.firstToReview(tree)
            VStack(spacing: 0) {
                bar(pull, tree: tree)
                HStack(spacing: 0) {
                    filesColumn(pull, tree: tree, detail: detail, shown: shown)
                        .frame(width: 230)
                    Rectangle().fill(WindowChrome.hairline).frame(width: 1)
                    diff(pull, place: place, detail: detail, shown: shown)
                }
                .frame(maxHeight: .infinity)
                .background(SettingsTheme.page)
                KeyFooter(desk: desk.keys)
            }
            .surfaceKeys(desk.keys, keySource)
            .task(id: "\(pull.id) \(pull.pr.updatedAt.timeIntervalSince1970) \(pull.pr.machine?.head ?? "")") { await details.read(pull) }
            .task(id: "\(pull.id) \(pull.pr.machine?.head ?? "") \(shown ?? "")") {
                if let shown { await details.readPatch(shown, of: pull) }
            }
            .onChange(of: shown) { composing = nil; replying = nil }
            .onChange(of: pull.id) { composing = nil; replying = nil }
        }
    }

    // MARK: Bar

    private func bar(_ pull: GitPull, tree: [GitTreeFile]) -> some View {
        let projects = board.board.projects
        let viewed = tree.filter(\.viewed).count
        let fraction = tree.isEmpty ? 0 : CGFloat(viewed) / CGFloat(tree.count)
        return WindowBand {
            Button { git.closeReview() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text(GitInbox.title(git.view, readers: desk.readers)).lineLimit(1)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Back to the list (esc)")
            Text("/").font(.system(size: 12)).foregroundStyle(.tertiary)
            GitRepoDot(hex: GitInbox.colorHex(pull.pr.repository, projects: projects))
            Button { menuOpen.toggle() } label: {
                Text(verbatim: "\(pull.repoName) #\(pull.pr.number)").font(.system(size: 12, weight: .semibold)).lineLimit(1).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("The Git menu (x)")
            .popover(isPresented: $menuOpen, arrowEdge: .bottom) {
                GitActionMenu(pull: pull, readAt: state.githubUpdatedAt) { run($0, pull) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Text(GitReview.progressLine(tree)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(InspectorInk.state(.finished)).frame(width: 48 * fraction)
                }
                .frame(width: 48, height: 4)
            }
            .fixedSize()
            stepper("File", help: "Previous file ([) · next file (])", off: tree.isEmpty) { by in
                if let next = GitReview.step(tree, from: git.review?.path ?? GitReview.firstToReview(tree), by: by) { git.showFile(next) }
            }
            stepper("Pull request", help: "Previous pull request (k) · next (j)", off: false) { git.stepPull(by: $0) }
        } trailing: {
            if let inspector { InspectorToggle(isOn: inspector) }
        }
    }

    /// ‹ Label ›: the label is always on; the ends step.
    private func stepper(_ label: String, help: String, off: Bool, step: @escaping (Int) -> Void) -> some View {
        ThemedSegments(segments: [ThemedSegment(id: -1, label: "", symbol: "chevron.left"),
                                  ThemedSegment(id: 0, label: label),
                                  ThemedSegment(id: 1, label: "", symbol: "chevron.right")],
                       selection: Binding(get: { 0 }, set: { if $0 != 0 { step($0) } }), labelPadding: 8)
            .fixedSize()
            .disabled(off)
            .help(help)
    }

    // MARK: The files

    private func filesColumn(_ pull: GitPull, tree: [GitTreeFile], detail: GitPullDetails.Detail?, shown: String?) -> some View {
        let added = tree.reduce(0) { $0 + $1.additions }, removed = tree.reduce(0) { $0 + $1.deletions }
        let open = detail?.open.filter { $0.path != nil } ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                heading("Files", tree.isEmpty ? "" : "\(tree.count) · +\(added) −\(removed)")
                if detail == nil {
                    if let problem = details.problem(pull) {
                        GitSheetFailure(text: problem).padding(.horizontal, 6)
                        Button("Read again") { Task { await details.read(pull, again: true) } }
                            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11)).padding(.horizontal, 6)
                    } else {
                        skeleton.padding(.horizontal, 6)
                    }
                } else if tree.isEmpty {
                    Text("No files here.").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 6)
                }
                ForEach(tree) { file in
                    fileRow(file, pull: pull, on: file.path == shown)
                }
                if !open.isEmpty {
                    heading("Threads", "\(open.count) open").padding(.top, 14)
                    ForEach(open) { t in
                        Button {
                            guard let path = t.path else { return }
                            if git.review?.path != path { git.showFile(path) }
                            if let line = t.line { git.setLine(GitLineAnchor(path: path, line: line)) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bubble.left").font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 14)
                                Text(t.place).font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text("\(t.comments.count)").font(.system(size: 10, weight: .bold)).foregroundStyle(InspectorInk.approval)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 5).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(t.path ?? t.place)
                    }
                }
            }
            .padding(8)
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        HStack {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.7)
            Spacer(minLength: 4)
            Text(detail).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 4)
    }

    private func fileRow(_ file: GitTreeFile, pull: GitPull, on: Bool) -> some View {
        HStack(spacing: 6) {
            Button { git.toggleViewed(file.path, of: pull) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(file.viewed ? InspectorInk.state(.finished) : .clear)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(file.viewed ? Color.clear : Color.primary.opacity(0.3), lineWidth: 1.5)
                    if file.viewed { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white) }
                }
                .frame(width: 12, height: 12).frame(width: 14, height: 18).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(file.viewed ? "Viewed: mark it not viewed (v)" : "Mark the file viewed (v)")
            Button { git.showFile(file.path) } label: {
                HStack(spacing: 6) {
                    Text("\(Text(file.folder).foregroundStyle(.tertiary))\(file.name)")
                        .font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 4)
                    if file.threads > 0 { Text("\(file.threads)").font(.system(size: 10, weight: .bold)).foregroundStyle(InspectorInk.approval) }
                    GitCounts(additions: file.additions, deletions: file.deletions)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(file.path)
            .accessibilityLabel("\(file.path), \(file.additions) added, \(file.deletions) removed")
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(on ? SettingsTheme.accent.opacity(0.12) : .clear, in: .rect(cornerRadius: 6, style: .continuous))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reading the files…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            ForEach([0.9, 0.7, 0.8], id: \.self) { width in
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.07)).frame(height: 10)
                    .containerRelativeFrame(.horizontal) { w, _ in w * 0.2 * width }
            }
        }
    }

    // MARK: The diff

    @ViewBuilder private func diff(_ pull: GitPull, place: GitReviewPlace, detail: GitPullDetails.Detail?, shown: String?) -> some View {
        if let shown {
            GitReviewDiff(pull: pull, path: shown, file: detail?.files.first { $0.path == shown }, state: details.patch(shown, of: pull),
                          viewed: git.viewed(of: pull).contains(shown), line: place.line?.path == shown ? place.line : nil,
                          onLine: { git.setLine($0) }, onViewed: { git.toggleViewed(shown, of: pull) },
                          composing: $composing, replying: $replying)
                .id(pull.id + shown)
        } else {
            VStack { skeleton.padding(20) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Keys

    private var current: GitPull? { git.review.flatMap { git.pull($0.pull) } }

    private func tree(_ pull: GitPull) -> [GitTreeFile] {
        let detail = details.detail(pull)
        return GitReview.tree(detail?.files ?? [], threads: detail?.threads ?? [], viewed: git.viewed(of: pull))
    }

    private func shownPath(_ pull: GitPull) -> String? { git.review?.path ?? GitReview.firstToReview(tree(pull)) }

    /// The shown file's rows; none until its patch is read.
    private func rows(_ pull: GitPull) -> [GitDiffRow] {
        guard let path = shownPath(pull), case .read(let patch) = details.patch(path, of: pull), patch.why == nil else { return [] }
        return GitReview.rows(patch, threads: details.detail(pull)?.threads ?? [], path: path)
    }

    private func facts() -> PullReviewKeys.Facts {
        guard let pull = current else { return PullReviewKeys.Facts(off: nil) }
        var facts = PullReviewKeys.Facts()
        facts.off = desk.facts(pull, filtered: false, refreshing: false, hasAll: false, hasRows: true).off
        facts.files = tree(pull).count
        facts.hasLine = git.review?.line != nil
        if let line = git.review?.line { facts.lineHasThread = GitReview.thread(at: line, rows: rows(pull)) != nil }
        facts.commentOff = desk.off(pull)
        let order = git.order
        let at = order.firstIndex(of: pull.id)
        facts.hasNext = at.map { $0 < order.count - 1 } ?? false
        facts.hasPrevious = at.map { $0 > 0 } ?? false
        return facts
    }

    private var keySource: KeySource {
        KeySource([.surface(PullReviewKeys.self, facts: { facts() }, run: { action, stroke in perform(action, stroke) }, prompt: { action in
            guard let pull = current, let kind = PullReviewKeys.action(action), kind == .merge || kind == .close else { return nil }
            return desk.prompt(kind, pull)
        })])
    }

    private func perform(_ action: PullReviewKeys.Action, _ stroke: KeyStroke) {
        guard let pull = current else { return }
        switch action {
        case .back: git.closeReview()
        case .nextFile, .previousFile:
            let files = tree(pull)
            if let next = GitReview.step(files, from: shownPath(pull), by: action == .nextFile ? 1 : -1) { git.showFile(next) }
        case .nextPull: git.stepPull(by: 1)
        case .previousPull: git.stepPull(by: -1)
        case .lineDown, .lineUp:
            guard let path = shownPath(pull) else { return }
            git.setLine(GitReview.move(rows(pull), from: git.review?.line, by: action == .lineDown ? 1 : -1, path: path))
        case .viewed:
            if let path = shownPath(pull) { git.toggleViewed(path, of: pull) }
        case .comment:
            if let line = git.review?.line, desk.off(pull) == nil { replying = nil; composing = line }
        case .reply:
            if let line = git.review?.line, desk.off(pull) == nil, let thread = GitReview.thread(at: line, rows: rows(pull)), !thread.resolved {
                composing = nil; replying = thread.id
            }
        case .open: onRun(.openOnGitHub, pull)
        case .menu: menuOpen = true
        case .split:
            if let digit = stroke.digit, PullKeys.views.indices.contains(digit - 1) {
                git.closeReview()
                git.view = PullKeys.views[digit - 1]
            }
        // Asked first: their prompts act, and only y answers.
        case .merge, .close: break
        }
    }

    /// An action from the Git menu: Merge and Close ask, the rest go to the window.
    private func run(_ action: GitAction, _ pull: GitPull) {
        guard GitInbox.blocker(pull, action, directBuild: GitStore.directBuild) == nil else { NSSound.beep(); return }
        menuOpen = false
        if action == .merge || action == .close { desk.ask(action, pull) } else { onRun(action, pull) }
    }
}
#endif
