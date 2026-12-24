#if !APPSTORE
import SwiftUI
import LunaDesign
import BuddyEngine

// MARK: - Shared

/// The words with `strong` in bold, when the words hold it.
private func gitParts(_ text: String, strong: String?) -> Text {
    guard let strong, !strong.isEmpty, let range = text.range(of: strong) else { return Text(text) }
    let bold = Text(strong).fontWeight(.semibold)
    return Text("\(String(text[..<range.lowerBound]))\(bold)\(String(text[range.upperBound...]))")
}

/// A still bar for a part that is being read. It does not move.
private struct GitSkeletonLines: View {
    var widths: [CGFloat] = [0.9, 0.7, 0.8]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, w in
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07))
                        .frame(width: geo.size.width * w, height: 10)
                }
                .frame(height: 10)
            }
        }
        .accessibilityLabel("Reading")
    }
}

private func gitEmpty(_ text: String) -> some View {
    Text(text).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 6)
}

// MARK: - GitBoxView

/// The box under the title: what stands in the way of a merge, in four lines.
struct GitBoxView: View {
    let box: GitBoxStory
    var working: Set<GitBoxStep> = []
    /// Why a step is off, by step.
    var off: [GitBoxStep: String] = [:]
    var onStep: (GitBoxStep) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: box.symbol).font(.system(size: 12.5)).foregroundStyle(ink)
                Text(box.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
                Spacer(minLength: 4)
                if box.githubSays { Text("GitHub says").font(.system(size: 11)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(wash)
            ForEach(box.lines) { row($0) }
        }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(border))
        .accessibilityElement(children: .contain)
    }

    private var state: BotState { box.tone == .good ? .finished : box.tone == .warn ? .approval : .error }
    private var ink: Color { InspectorInk.ink(state) }
    private var wash: Color { InspectorInk.state(state).opacity(0.1) }
    private var border: Color { InspectorInk.state(state).opacity(0.45) }

    private func row(_ line: GitBoxLine) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(WindowChrome.hairline).frame(height: 1)
            HStack(alignment: .center, spacing: 8) {
                glyph(line.state).frame(width: 16)
                Text(line.label).font(.system(size: 11.5)).foregroundStyle(.tertiary).frame(width: 74, alignment: .leading)
                gitParts(line.text, strong: line.strong).font(.system(size: 11.5))
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if let step = line.step { stepButton(step) }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    private func stepButton(_ step: GitBoxStep) -> some View {
        let busy = working.contains(step), why = off[step]
        return Button(busy ? "Asking…" : step.title) { onStep(step) }
            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
            .disabled(busy || why != nil)
            .help(why.map { "Off: " + $0 } ?? "")
    }

    @ViewBuilder private func glyph(_ state: GitBoxLine.State) -> some View {
        switch state {
        case .ok: Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(InspectorInk.added)
        case .bad: Image(systemName: "xmark.circle").font(.system(size: 12)).foregroundStyle(InspectorInk.removed)
        case .running: Image(systemName: "circle.dotted").font(.system(size: 12)).foregroundStyle(InspectorInk.working)
        case .warn: Image(systemName: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(InspectorInk.approval)
        }
    }
}

// MARK: - GitHarnessChips

/// "Hand to the Harness": a chip for each task it can take.
struct GitHarnessChips: View {
    let actions: [GitAction]
    var onRun: (GitAction) -> Void

    var body: some View {
        if !actions.isEmpty {
            // Wraps as the study's chips do: in a 380 pt panel, three chips beside the label cut every title.
            WrapLayout(spacing: 6) {
                Text("HAND TO THE HARNESS").font(.system(size: 10, weight: .bold)).tracking(0.7).foregroundStyle(.tertiary)
                    .frame(height: 22)
                ForEach(actions, id: \.self) { action in
                    Button { onRun(action) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: action.symbol).font(.system(size: 10.5))
                            Text(action.title)
                            InspectorKeycap(keys: action.keyLabel)
                        }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
                    .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - GitActivityList

/// What happened, newest first: a rail behind the marks, the time after the words.
struct GitActivityList: View {
    let entries: [GitStoryEntry]
    let reading: Bool
    /// A review comment's place: the path and its line.
    var onOpen: (String, Int?) -> Void

    var body: some View {
        if reading && entries.isEmpty {
            GitSkeletonLines().padding(.top, 6)
        } else if entries.isEmpty {
            gitEmpty("Nothing has happened here yet.")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(entries) { entry in
                    HStack(alignment: .top, spacing: 9) {
                        GitFeedWho(who: entry.who, size: 22)
                            .background(Circle().fill(SettingsTheme.page).padding(-3))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(gitParts(entry.text, strong: entry.strong).foregroundStyle(entry.tone == .warn ? InspectorInk.approval : Color.primary))\(Text("  " + entry.when).font(.system(size: 11)).foregroundStyle(.tertiary))")
                                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                            if let place = entry.path { placeButton(place, entry.line) }
                            if let quote = entry.quote { quoteCard(quote) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .combine)
                }
            }
            .background(alignment: .leading) {
                Rectangle().fill(WindowChrome.hairline).frame(width: 1).padding(.leading, 10).padding(.vertical, 12)
            }
        }
    }

    private func placeButton(_ path: String, _ line: Int?) -> some View {
        Button { onOpen(path, line) } label: {
            Text((path as NSString).lastPathComponent + (line.map { ":\($0)" } ?? "")).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(SettingsTheme.accent).lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .help("Open it in the review")
    }

    private func quoteCard(_ quote: String) -> some View {
        Text(quote).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(WindowChrome.hairline))
    }
}

// MARK: - GitThreadsList

/// The threads with their code, then the conversation.
struct GitThreadsList: View {
    let pull: GitPull
    let threads: [GitThread]
    let comments: [GitComment]
    /// The code around a thread, by thread id.
    let context: [String: [DiffLine]]
    let reading: Bool
    var onOpenInReview: (GitThread) -> Void
    @Environment(GitPullDetails.self) private var details
    @Environment(GitDesk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSettled = false
    @State private var replying: String?

    private var open: [GitThread] { threads.filter { !$0.resolved } }
    private var settled: [GitThread] { threads.filter(\.resolved) }
    private var off: String? { desk.off(pull) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if reading && threads.isEmpty && comments.isEmpty {
                GitSkeletonLines().padding(.top, 6)
            } else {
                if threads.isEmpty { gitEmpty("No threads on the code.") }
                ForEach(open) { thread($0, settled: false) }
                if !settled.isEmpty {
                    Button(showSettled ? "Hide the resolved ones" : "Show the resolved ones") { showSettled.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent)
                        .padding(.vertical, 4)
                    if showSettled { ForEach(settled) { thread($0, settled: true) } }
                }
                if !comments.isEmpty { conversation }
            }
        }
        .animation(Motion.fade(reduceMotion), value: showSettled)
    }

    private func thread(_ t: GitThread, settled: Bool) -> some View {
        let resolve = GitPullDetails.Part.resolve(t.id), unresolve = GitPullDetails.Part.unresolve(t.id)
        let part = settled ? unresolve : resolve
        let busy = desk.isWorking(.init(pull.id, part.name))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(t.place).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SettingsTheme.accent)
                    .lineLimit(1).truncationMode(.middle).help(t.path ?? t.place)
                if t.outdated { GitTag(text: "Outdated", hex: nil) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            if let lines = context[t.id], !lines.isEmpty {
                Rectangle().fill(WindowChrome.hairline).frame(height: 1)
                GitPatchLines(lines: lines, path: t.path)
                    .frame(maxWidth: .infinity, alignment: .leading).clipped()
            }
            Rectangle().fill(WindowChrome.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(t.comments.enumerated()), id: \.offset) { _, c in
                    HStack(alignment: .top, spacing: 7) {
                        GitAvatar(login: c.author, size: 14).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Text(c.author).fontWeight(.semibold))\(Text(c.at.map { "  " + GitInbox.age($0, now: Date()) } ?? "").foregroundStyle(.tertiary))")
                                .font(.system(size: 11.5))
                            Text(c.body).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                }
                if replying == t.id && !settled {
                    GitSayBox(pull: pull, part: .reply(t.id), prompt: "Reply on this thread", verb: "Reply…", onCancel: { replying = nil })
                } else {
                    HStack(spacing: 6) {
                        if !settled {
                            Button("Reply") { replying = t.id }
                                .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 22, size: 11)).disabled(off != nil)
                        }
                        Button(busy ? "Asking…" : settled ? "Open again…" : "Resolve…") { ask(part) }
                            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11)).disabled(busy || off != nil)
                        Button { onOpenInReview(t) } label: {
                            HStack(spacing: 5) { Text("Open in review"); InspectorKeycap(keys: "↩") }
                        }
                        .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
                        Spacer(minLength: 0)
                    }
                    .help(off.map { "Off: " + $0 } ?? "")
                }
                GitSheetFailure(text: desk.failure(.init(pull.id, part.name)))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WindowChrome.hairline))
        .opacity(settled ? 0.75 : 1)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Thread at \(t.place) by \(t.author)")
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CONVERSATION").font(.system(size: 10, weight: .bold)).tracking(0.7).foregroundStyle(.tertiary).padding(.top, 6)
            ForEach(comments) { c in
                HStack(alignment: .top, spacing: 7) {
                    GitAvatar(login: c.author, size: 14).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Text(c.author).fontWeight(.semibold))\(Text(c.at.map { "  " + GitInbox.age($0, now: Date()) } ?? "").foregroundStyle(.tertiary))")
                            .font(.system(size: 11.5))
                        Text(c.body).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func ask(_ part: GitPullDetails.Part) {
        if let prompt = details.prompt(part, on: pull) { desk.keys.ask(prompt) }
    }
}

// MARK: - GitPullComposer

/// The box for a comment on the pull request itself. The prompt asks first and names who it goes as.
struct GitPullComposer: View {
    let pull: GitPull
    @Environment(GitPullDetails.self) private var details
    @Environment(GitDesk.self) private var desk
    @FocusState private var typing: Bool

    var body: some View {
        let part = GitPullDetails.Part.comment
        let slot = GitDesk.Slot(pull.id, part.name)
        let sending = desk.isWorking(slot), off = desk.off(pull)
        let empty = details.words(part, on: pull).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "text.bubble").font(.system(size: 12)).foregroundStyle(.tertiary).padding(.top, 2)
                TextField("Comment on the pull request…", text: Binding(get: { details.words(part, on: pull) }, set: { details.say($0, part, on: pull) }), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 12)).lineLimit(1...8).focused($typing)
                Button {
                    if let asked = details.prompt(part, on: pull) { typing = false; desk.keys.ask(asked) }
                } label: {
                    HStack(spacing: 5) { Text(sending ? "Sending…" : "Comment…"); InspectorKeycap(keys: "⌘↩") }
                }
                .buttonStyle(InspectorButtonStyle(tone: empty ? .grey : .tinted, height: 22, size: 11))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(sending || empty || off != nil)
                .help(off.map { "Off: " + $0 } ?? "Shows it first, and who it goes as")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(minHeight: 30)
            .background(.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
            if let off { Text("Off: " + off).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            GitSheetFailure(text: desk.failure(slot))
        }
    }
}

// MARK: - GitFilesList

/// The changed files, then the way into the review.
struct GitFilesList: View {
    let files: [GitTreeFile]
    var onOpen: (String) -> Void
    var onOpenReview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if files.isEmpty { gitEmpty("No files read yet.") }
            ForEach(files) { f in
                Button { onOpen(f.path) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: f.viewed ? "checkmark" : "doc").font(.system(size: 10.5, weight: f.viewed ? .semibold : .regular))
                            .foregroundStyle(f.viewed ? InspectorInk.added : Color.secondary).frame(width: 14)
                        Text(f.path).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.head)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        GitCounts(additions: f.additions, deletions: f.deletions)
                        Text(f.threads > 0 ? "\(f.threads)" : "").font(.system(size: 10, weight: .bold)).foregroundStyle(InspectorInk.approval)
                            .frame(minWidth: 10, alignment: .trailing)
                    }
                    .padding(.horizontal, 2).padding(.vertical, 6).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(f.threads > 0 ? "\(f.threads) open" : "Its change")
                .accessibilityLabel("\(f.path), \(f.additions) added, \(f.deletions) removed" + (f.viewed ? ", viewed" : "") + (f.threads > 0 ? ", \(f.threads) open threads" : ""))
                Rectangle().fill(WindowChrome.hairline).frame(height: 1)
            }
            Button(action: onOpenReview) {
                HStack(spacing: 6) { Text("Open the review"); InspectorKeycap(keys: "↩", onAccent: true) }
            }
            .buttonStyle(InspectorButtonStyle(tone: .primary, height: 26, size: 12))
            .padding(.top, 10)
        }
    }
}

// MARK: - GitChecksList

/// The checks: the failed first with their gist, then the running and the passed.
struct GitChecksList: View {
    let pull: GitPull
    let read: GitChecksRead?
    let reading: Bool
    var fixCI: GitAction? = nil
    var onRun: (GitAction) -> Void
    @Environment(GitPullDetails.self) private var details
    @Environment(GitDesk.self) private var desk

    private var runs: [GitCheckRun] {
        let all = read?.checks ?? []
        return all.filter { $0.verdict == .failed } + all.filter { $0.verdict == .pending } + all.filter { $0.verdict == .passed }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if read == nil && reading {
                GitSkeletonLines().padding(.top, 6)
            } else if runs.isEmpty {
                gitEmpty("No checks on this commit.")
            } else {
                ForEach(runs) { row($0) }
            }
            if !pull.checks.failed.isEmpty || fixCI != nil { actions.padding(.top, 10) }
        }
    }

    private func row(_ run: GitCheckRun) -> some View {
        let gist = read?.failures.first { $0.checks.contains(run.name) }?.gist
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                glyph(run.verdict).frame(width: 16)
                Text(run.name).font(.system(size: 12, weight: run.verdict == .failed ? .semibold : .regular)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                took(run)
            }
            if run.verdict == .failed, let gist, !gist.isEmpty {
                Text(gist).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(InspectorInk.removed)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(InspectorInk.state(.error).opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.leading, 24)
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func glyph(_ v: GitHubCheck.Verdict) -> some View {
        switch v {
        case .passed: Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(InspectorInk.added)
        case .failed: Image(systemName: "xmark.circle").font(.system(size: 12)).foregroundStyle(InspectorInk.removed)
        case .pending: Image(systemName: "circle.dotted").font(.system(size: 12)).foregroundStyle(InspectorInk.working)
        }
    }

    /// A finished check shows how long it ran; a running one counts up, redrawn every 30 s.
    @ViewBuilder private func took(_ run: GitCheckRun) -> some View {
        if let start = run.startedAt, let end = run.completedAt {
            Text(Self.span(end.timeIntervalSince(start))).font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
        } else if let start = run.startedAt, run.verdict == .pending {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Self.span(context.date.timeIntervalSince(start))).font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
    }

    /// "41 s", "4 m".
    nonisolated static func span(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s) s" : s < 3600 ? "\(s / 60) m" : "\(s / 3600) h"
    }

    @ViewBuilder private var actions: some View {
        let slot = GitDesk.Slot(pull.id, GitPullDetails.Part.rerun.name)
        let running = desk.isWorking(slot), off = desk.off(pull)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if !pull.checks.failed.isEmpty {
                    Button(running ? "Asking…" : "Run failed again…") {
                        if let asked = details.prompt(.rerun, on: pull) { desk.keys.ask(asked) }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
                    .disabled(running || off != nil)
                    .help(off.map { "Off: " + $0 } ?? "The failed jobs of its workflows, on GitHub; asks first")
                }
                if let fixCI {
                    Button { onRun(fixCI) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: fixCI.symbol).font(.system(size: 10.5))
                            Text(fixCI.title)
                            InspectorKeycap(keys: fixCI.keyLabel)
                        }
                    }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
                }
                Spacer(minLength: 0)
            }
            if let said = details.saidOfChecks(pull) { Text(said).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            GitSheetFailure(text: desk.failure(slot))
        }
    }
}
#endif
