#if !APPSTORE
import SwiftUI
import LunaDesign

/// One file's change in the review, as the study's `.dfile` draws it: the file's header, then its
/// lines with each thread under its line, a "+" on the line under the pointer and the line cursor's
/// wash. Threads the patch does not hold sit at the top under "Not in this diff".
struct GitReviewDiff: View {
    let pull: GitPull
    let path: String
    let file: GitPullDetails.File?
    let state: GitPullDetails.PatchState?
    let viewed: Bool
    let line: GitLineAnchor?
    var onLine: (GitLineAnchor) -> Void
    var onViewed: () -> Void
    // The page owns both: its keys (c and enter) open them. Defaulted so a caller of the plan's signature still compiles.
    var composing: Binding<GitLineAnchor?> = .constant(nil)
    var replying: Binding<String?> = .constant(nil)

    @Environment(GitPullDetails.self) private var details
    @Environment(GitDesk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let threads = details.detail(pull)?.threads ?? []
        let patch = readPatch
        let rows = patch.map { GitReview.rows($0, threads: threads, path: path) } ?? []
        let unplaced = patch == nil ? [] : GitReview.unplaced(threads, rows: rows, path: path)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Rectangle().fill(WindowChrome.hairline).frame(height: 1)
                    if !unplaced.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Not in this diff").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            ForEach(unplaced) { t in
                                HStack(spacing: 6) {
                                    Text(t.place).font(.system(size: 11, design: .monospaced)).foregroundStyle(SettingsTheme.accent)
                                    if t.outdated { GitTag(text: "Outdated", hex: nil) }
                                }
                                card(t, indent: 0)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        Rectangle().fill(WindowChrome.hairline).frame(height: 1)
                    }
                    content(rows)
                }
                .background(SettingsTheme.card, in: .rect(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsTheme.cardStroke))
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
            }
            .onChange(of: line) { _, new in
                guard let new, let row = rows.first(where: { GitReview.anchor(of: $0, path: path) == new }) else { return }
                withAnimation(Motion.select(reduceMotion)) { scroll.scrollTo(row.id) }
            }
            .onChange(of: composingWorking) { was, now in
                if was, !now, let anchor = composing.wrappedValue, saidNothing(.lineComment(anchor)) { composing.wrappedValue = nil }
            }
            .onChange(of: replyingWorking) { was, now in
                if was, !now, let id = replying.wrappedValue, saidNothing(.reply(id)) { replying.wrappedValue = nil }
            }
        }
        .background(SettingsTheme.page)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(path).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).lineLimit(1).truncationMode(.head)
                if let was = file?.previousPath {
                    Text("was \(was)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            if let file { GitCounts(additions: file.additions, deletions: file.deletions) }
            Spacer(minLength: 8)
            Button(action: onViewed) {
                HStack(spacing: 5) {
                    Image(systemName: viewed ? "checkmark.circle.fill" : "checkmark.circle")
                    Text("Viewed")
                    InspectorKeycap(keys: "v")
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: viewed ? .tinted : .grey, height: 22, size: 11))
            .help(viewed ? "Viewed: mark it not viewed (v)" : "Mark the file viewed (v)")
            Button { NSWorkspace.shared.open(pull.pr.url.appending(path: "files")) } label: {
                HStack(spacing: 5) { Text("GitHub"); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)) }
            }
            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
            .help("Open the pull request's files on GitHub")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(SettingsTheme.page)
    }

    // MARK: Lines

    private var readPatch: GitPatch? {
        if case .read(let patch) = state, patch.why == nil { return patch }
        return nil
    }

    @ViewBuilder private func content(_ rows: [GitDiffRow]) -> some View {
        switch state {
        case nil, .reading:
            VStack(alignment: .leading, spacing: 8) {
                Text("Reading the files…").font(.system(size: 12)).foregroundStyle(.secondary)
                ForEach([0.9, 0.7, 0.8], id: \.self) { width in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.07)).frame(height: 10)
                        .containerRelativeFrame(.horizontal) { w, _ in w * 0.5 * width }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        case .failed(let why):
            VStack(alignment: .leading, spacing: 8) {
                GitSheetFailure(text: why)
                Button("Read again") { Task { await details.readPatch(path, of: pull) } }.buttonStyle(InspectorButtonStyle(tone: .grey))
            }
            .padding(16)
        case .read(let patch):
            if let why = patch.why {
                Text(why).font(.system(size: 12)).foregroundStyle(.secondary).padding(16)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        switch row {
                        case .hunk(let text, _):
                            Text(text).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary)
                                .padding(.horizontal, 10).frame(minHeight: 19).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.035))
                                .id(row.id)
                        case .line(let line, let old, let new, _):
                            let anchor = GitReview.anchor(of: row, path: path)
                            GitReviewLine(line: line, old: old, new: new, path: path, cursor: anchor != nil && anchor == self.line, onTap: {
                                if let anchor { onLine(anchor) }
                            }, onAdd: {
                                if let anchor { onLine(anchor); composing.wrappedValue = anchor }
                            })
                            .id(row.id)
                            if let anchor, composing.wrappedValue == anchor { composer(anchor) }
                        case .thread(let thread):
                            card(thread, indent: 90).id(row.id)
                        }
                    }
                }
            }
        }
    }

    private func composer(_ anchor: GitLineAnchor) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Comment on \(anchor.place)").font(.system(size: 11.5, weight: .semibold))
            GitSayBox(pull: pull, part: .lineComment(anchor), prompt: "Comment on \(anchor.place)", verb: "Comment…", onCancel: { composing.wrappedValue = nil })
        }
        .padding(10)
        .background(SettingsTheme.page, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
        .padding(.leading, 90).padding(.trailing, 12).padding(.vertical, 4)
    }

    // MARK: A thread in place

    private func card(_ t: GitThread, indent: CGFloat) -> some View {
        let resolve = GitPullDetails.Part.resolve(t.id)
        let slot = GitDesk.Slot(pull.id, resolve.name)
        let off = desk.off(pull)
        return VStack(alignment: .leading, spacing: 0) {
            if t.resolved { GitTag(text: "Resolved", hex: nil).padding(.horizontal, 10).padding(.top, 8) }
            ForEach(Array(t.comments.enumerated()), id: \.offset) { _, c in
                HStack(alignment: .top, spacing: 8) {
                    GitAvatar(login: c.author, size: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(c.author).font(.system(size: 12, weight: .semibold))
                            if let at = c.at { Text(GitInbox.age(at, now: Date())).font(.system(size: 11)).foregroundStyle(.tertiary) }
                        }
                        Text(c.body).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 10).padding(.top, 8)
            }
            Group {
                if replying.wrappedValue == t.id {
                    GitSayBox(pull: pull, part: .reply(t.id), prompt: "Reply on this thread", verb: "Reply…", onCancel: { replying.wrappedValue = nil })
                } else if t.resolved {
                    HStack {
                        Spacer(minLength: 0)
                        Button("Open again…") { if let p = details.prompt(.unresolve(t.id), on: pull) { desk.keys.ask(p) } }
                            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11)).disabled(off != nil)
                            .help(off.map { "Off: " + $0 } ?? "Shows it first, and who it goes as")
                    }
                } else {
                    HStack(spacing: 6) {
                        Button { replying.wrappedValue = t.id } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bubble.left").font(.system(size: 11))
                                Text("Reply…")
                                Spacer(minLength: 0)
                                InspectorKeycap(keys: "↩")
                            }
                            .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                            .padding(.horizontal, 9).frame(height: 28)
                            .background(SettingsTheme.card, in: .rect(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).disabled(off != nil)
                        Button(desk.isWorking(slot) ? "Resolving…" : "Resolve…") { if let p = details.prompt(resolve, on: pull) { desk.keys.ask(p) } }
                            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 28, size: 11)).disabled(desk.isWorking(slot) || off != nil)
                    }
                    .help(off.map { "Off: " + $0 } ?? "")
                }
                GitSheetFailure(text: desk.failure(slot))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .background(SettingsTheme.page, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
        .opacity(t.resolved ? 0.75 : 1)
        .padding(.leading, indent).padding(.trailing, indent == 0 ? 0 : 12).padding(.vertical, indent == 0 ? 0 : 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Thread at \(t.place) by \(t.author)")
    }

    // MARK: Sending

    private var composingWorking: Bool {
        composing.wrappedValue.map { desk.isWorking(.init(pull.id, GitPullDetails.Part.lineComment($0).name)) } ?? false
    }

    private var replyingWorking: Bool {
        replying.wrappedValue.map { desk.isWorking(.init(pull.id, GitPullDetails.Part.reply($0).name)) } ?? false
    }

    /// The box closes once what it sent is gone from it; a send that failed keeps its words.
    private func saidNothing(_ part: GitPullDetails.Part) -> Bool {
        details.words(part, on: pull).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A line of the diff: the patch's own line, the cursor's wash, and a "+" while the pointer is on it.
/// It holds the hover itself, so a pointer moving over the diff redraws one line.
private struct GitReviewLine: View {
    let line: DiffLine
    let old: Int?
    let new: Int?
    let path: String
    let cursor: Bool
    let onTap: () -> Void
    let onAdd: () -> Void
    @State private var hovered = false

    var body: some View {
        GitPatchLine(line: line, old: old, new: new, path: path)
            .overlay { if cursor { Rectangle().fill(SettingsTheme.accent.opacity(0.14)).allowsHitTesting(false) } }
            .overlay(alignment: .leading) { if cursor { Rectangle().fill(SettingsTheme.accent).frame(width: 2).allowsHitTesting(false) } }
            .overlay(alignment: .trailing) {
                if hovered {
                    Button(action: onAdd) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(SettingsTheme.onAccent)
                            .frame(width: 18, height: 16).background(SettingsTheme.accent, in: .rect(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain).padding(.trailing, 8)
                    .help("Comment on this line (c)")
                    .accessibilityLabel("Comment on this line")
                }
            }
            .contentShape(.rect)
            .onTapGesture(perform: onTap)
            .onHover { hovered = $0 }
    }
}
#endif
