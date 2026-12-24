import SwiftUI
import LunaDesign
import AppKit
import BuddyEngine

/// The inks Git's rows and cards use, as the study's greys: strong for a
/// row's repository and reasons, quiet for numbers and ages.
enum GitInk {
    /// #4A4A55 on the light page.
    @MainActor static var strong: Color { Color.primary.opacity(0.76) }
    /// #74747E: folded sections, why an action is off.
    @MainActor static var faint: Color { Color.primary.opacity(0.55) }
}

/// A pull request's checks as a 16 pt disc: ✓ green, ✗ red, a dashed ring
/// while they run, a dash with none. State colours, the same for every buddy.
struct GitCheckGlyph: View {
    let state: GitChecks.State
    var size: CGFloat = 16

    nonisolated static func symbol(_ s: GitChecks.State) -> String {
        switch s {
        case .success: "checkmark"
        case .failure: "xmark"
        case .pending: "circle.dashed"
        case .none: "minus"
        }
    }

    private var tone: BotState? {
        switch state {
        case .success: .finished
        case .failure: .error
        case .pending: .working
        case .none: nil
        }
    }

    var body: some View {
        Image(systemName: Self.symbol(state))
            .font(.system(size: state == .pending ? size * 0.56 : size * 0.5, weight: .bold))
            .foregroundStyle(tone.map { InspectorInk.ink($0) } ?? Color.secondary)
            .frame(width: size, height: size)
            .background(tone.map { InspectorInk.state($0).opacity(0.17) } ?? Color.primary.opacity(0.06), in: Circle())
            .accessibilityLabel(Self.label(state))
    }

    nonisolated static func label(_ s: GitChecks.State) -> String {
        switch s {
        case .success: "Checks passed"
        case .failure: "A check failed"
        case .pending: "Checks running"
        case .none: "No checks"
        }
    }
}

/// An author's two letters on a disc in a colour of their own, the same on
/// every launch; yours on the buddy's accent, as the study draws "HA".
struct GitAvatar: View {
    let login: String
    /// The pull request is yours: the accent, so you find your own at a glance.
    var mine = false
    var size: CGFloat = 18
    var avatars: GitAvatars = .shared

    /// Categorical for everyone else: the same author, the same colour. No
    /// purple, the accent's family, so no one else looks like you.
    nonisolated static let palette = ["#E17B52", "#5B8DEF", "#2E9E8F", "#D9558B", "#C9A227", "#4C8DF6", "#5FAF4E"]

    nonisolated static func hex(_ login: String) -> String {
        var h: UInt32 = 2166136261
        for b in login.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return palette[Int(h % UInt32(palette.count))]
    }

    /// "You" is a placeholder for a login the app does not know: it has no photo to ask.
    private var asks: Bool { login != "You" }

    var body: some View {
        Group {
            if asks, let image = avatars.image(login: login) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
                    .overlay { if mine { Circle().strokeBorder(SettingsTheme.accent, lineWidth: 1.5) } }
            } else {
                Text(GitInbox.initials(login)).font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(mine ? SettingsTheme.onAccent : .white)
                    .frame(width: size, height: size)
                    .background(mine ? SettingsTheme.accent : Color(hex: Self.hex(login)), in: Circle())
            }
        }
        .help(login)
        .task(id: login) {
            guard asks else { return }
            await avatars.load(login: login)
        }
    }
}

/// A repository's colour dot. The colour is worked out by the parent, once
/// for its rows (`GitInbox.colorHex` over the board's projects), never per row.
struct GitRepoDot: View {
    let hex: String
    var body: some View {
        Circle().fill(Color(hex: hex)).frame(width: 6, height: 6)
    }
}

/// A row of the list, as the study's anatomy numbers it: checks, the
/// repository in its colour, number and title (only the title is cut),
/// the author, why it's here, the machine's task or no checkout, how long it
/// has waited. Picked, it wears the accent's wash.
struct GitPullRow: View {
    let pull: GitPull
    let selected: Bool
    let now: Date
    /// The repository's colour, from the list.
    let repoHex: String
    /// The machine's account it is read as, where accounts mix.
    var account: String? = nil
    var onPick: () -> Void = {}
    var onMenu: () -> Void = {}
    /// An action from VoiceOver: the list's one path, the menu's and the keys'.
    var onRun: (GitAction) -> Void = { _ in }
    /// Why it waits, in a second line; nil keeps the one-line row.
    var story: GitRowStory? = nil
    /// Short of room: the repository shows its dot alone.
    var narrow = false
    var onButton: (GitRowButton) -> Void = { _ in }

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What VoiceOver reads for a row with a story: both lines and the age.
    nonisolated static func accessibilityLabel(_ p: GitPull, story: GitRowStory, now: Date) -> String {
        var parts = ["\(p.repoName) #\(p.pr.number)", p.pr.title, "by " + (p.mine ? "you" : p.pr.author),
                     GitCheckGlyph.label(p.checks.state), story.line.text]
        if let change = story.change { parts.append(change) }
        switch story.tag {
        case .harness(let words, _): parts.append(words)
        case .watching: parts.append("Watching")
        case .cloning: parts.append("Cloning")
        case .noCheckout: parts.append("No checkout")
        case nil: break
        }
        parts.append("waiting " + GitInbox.age(GitInbox.waitingSince(p), now: now))
        return parts.joined(separator: ", ")
    }

    /// What VoiceOver reads: the row's columns, in words.
    nonisolated static func accessibilityLabel(_ p: GitPull, now: Date) -> String {
        var parts = ["\(p.repoName) #\(p.pr.number)", p.pr.title, "by " + (p.mine ? "you" : p.pr.author),
                     GitCheckGlyph.label(p.checks.state), GitInbox.reason(p, now: now).text]
        if let job = p.pr.machine?.job { parts.append(jobTag(job)) }
        else if p.pr.machine?.cloning == true { parts.append("Cloning") }
        else if p.checkout == nil { parts.append("No checkout") }
        else { parts.append("Checked out") }
        parts.append("waiting " + GitInbox.age(GitInbox.waitingSince(p), now: now))
        return parts.joined(separator: ", ")
    }

    /// The machine's task on a row: what it does, Watching while it only watches, Review ready at its gate.
    nonisolated static func jobTag(_ job: MachinePullFacts.Job) -> String {
        if job.isWatching { return "Watching" }
        if jobWaits(job) { return job.action == .review && job.state == "awaiting_ship" ? "Review ready" : "Waits for you" }
        return job.action.working
    }

    /// The task waits on you (`MachinePullFacts.Job.waits`).
    nonisolated static func jobWaits(_ job: MachinePullFacts.Job) -> Bool { job.waits }

    /// The row's actions VoiceOver offers: the menu's, those that can run.
    nonisolated static func accessibleActions(_ p: GitPull, directBuild: Bool) -> [GitAction] {
        GitAction.menu.filter { GitInbox.blocker(p, $0, directBuild: directBuild) == nil }
    }

    /// What gives way, in order, so the title keeps its room in a narrow list: the account's tag, the repository's name (its
    /// dot stays), then a task's tag to its glyph. VoiceOver and the pointer's notes still say each.
    enum Step: CaseIterable { case whole, noAccount, noRepository, tight }

    /// About eighteen characters.
    static let titleRoom: CGFloat = 120

    var steps: [Step] {
        [.whole] + (account == nil ? [] : [.noAccount]) + [.noRepository] + (hasTag ? [.tight] : [])
    }

    /// Every row has one: a task, a clone, checked out or not.
    private var hasTag: Bool { true }

    private var columns: some View {
        ViewThatFits(in: .horizontal) { ForEach(steps, id: \.self) { columns($0) } }
    }

    func columns(_ step: Step) -> some View {
        let reason = GitInbox.reason(pull, now: now)
        let narrow = step == .noRepository || step == .tight
        return HStack(spacing: narrow ? 8 : 10) {
            GitCheckGlyph(state: pull.checks.state)
            if !narrow {
                HStack(spacing: 6) {
                    GitRepoDot(hex: repoHex)
                    Text(pull.repoName).lineLimit(1)
                }
                .font(.system(size: 11.5)).foregroundStyle(GitInk.strong)
                .frame(width: 84, alignment: .leading)
            }
            HStack(spacing: 6) {
                if narrow { GitRepoDot(hex: repoHex).help(pull.pr.repository) }
                Text(verbatim: "#\(pull.pr.number)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading).fixedSize()
            }
            Text(pull.pr.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
                .frame(idealWidth: Self.titleRoom, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
            if let account, step == .whole { GitAccountTag(name: account) }
            GitAvatar(login: pull.pr.author, mine: pull.mine)
            Text(reason.text).font(.system(size: 11)).lineLimit(1)
                .foregroundStyle(reason.tone == .red ? InspectorInk.removed : reason.tone == .green ? InspectorInk.added : GitInk.strong)
                .frame(width: step == .tight ? 84 : pull.split == .updatedSinceReview ? 230 : 120, alignment: .leading)
            tag(glyph: step == .tight)
            Text(GitInbox.age(GitInbox.waitingSince(pull), now: now)).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing).fixedSize()
        }
    }

    /// The machine's task at work, a clone, or no checkout.
    @ViewBuilder private func tag(glyph: Bool) -> some View {
        if let job = pull.pr.machine?.job {
            GitTag(text: Self.jobTag(job), hex: job.isWatching ? nil : Self.jobWaits(job) ? BotState.approval.hex : BotState.working.hex,
                   symbol: job.isWatching ? "eye" : "circle.dashed", glyphOnly: glyph)
                .help((glyph ? Self.jobTag(job) + ". " : "") + (job.isWatching ? "The Harness watches it: nothing runs, and nothing is blocked" : "The Harness's task on it, in its sandbox"))
        } else if pull.pr.machine?.cloning == true {
            GitTag(text: "Cloning", hex: BotState.working.hex, symbol: "arrow.down.circle", glyphOnly: glyph)
                .help("The Harness is cloning \(pull.pr.repository)")
        } else if let folder = pull.checkout {
            GitTag(text: "Checked out", hex: nil, symbol: "folder", glyphOnly: glyph)
                .help("The Harness has \(pull.pr.repository) at \(GitInbox.shortPath(folder, home: NSHomeDirectory()))")
        } else {
            GitTag(text: "No checkout", hex: nil, symbol: "house", glyphOnly: glyph)
                .help("No folder on the Harness has \(pull.pr.repository): it would clone it first")
        }
    }

    var body: some View {
        Group {
            if let story { twoLines(story) } else { columns }
        }
        .padding(.leading, story == nil ? 10 : 6).padding(.trailing, 10)
        .padding(.top, story == nil ? 8 : 7).padding(.bottom, 8)
        .background(fill, in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .onHover { if story != nil { hovering = $0 } }
        .animation(Motion.fade(reduceMotion), value: hovering)
        .onTapGesture(perform: onPick)
        .overlay { RightClickCatcher(action: { onPick(); onMenu() }) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((story.map { Self.accessibilityLabel(pull, story: $0, now: now) } ?? Self.accessibilityLabel(pull, now: now))
                            + (account.map { ", read as \($0)" } ?? ""))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(.default, onPick)
        .accessibilityActions {
            if let button = story?.button { Button(button.title) { onButton(button) } }
            ForEach(Self.accessibleActions(pull, directBuild: GitStore.directBuild), id: \.self) { a in
                Button(a.title) { onRun(a) }
            }
            Button("Show actions") { onPick(); onMenu() }
        }
    }

    private var fill: Color {
        if selected { return SettingsTheme.accent.opacity(0.12) }
        return hovering ? Color.primary.opacity(0.04) : .clear
    }

    // MARK: Two lines

    /// The repository's column, as the study's grid has it: 96 pt, or its dot alone.
    private var repoWidth: CGFloat { narrow ? 6 : 96 }

    private func twoLines(_ story: GitRowStory) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                Circle().fill(story.changed ? SettingsTheme.accent : .clear).frame(width: 6, height: 6)
                    .help(story.changed ? "Changed since you looked" : "")
                GitCheckGlyph(state: pull.checks.state)
                HStack(spacing: 6) {
                    GitRepoDot(hex: repoHex)
                    if !narrow { Text(pull.repoName).font(.system(size: 11.5)).foregroundStyle(GitInk.strong).lineLimit(1) }
                }
                .frame(width: repoWidth, alignment: .leading)
                .help(narrow ? pull.pr.repository : "")
                Text(verbatim: "#\(pull.pr.number)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .leading).fixedSize()
                Text(pull.pr.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let account, !narrow { GitAccountTag(name: account) }
                GitAvatar(login: pull.pr.author, mine: pull.mine)
                Text(GitInbox.age(GitInbox.waitingSince(pull), now: now)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing).fixedSize()
            }
            secondLine(story).padding(.leading, 6 + 9 + 16 + 9 + repoWidth + 9 + 40 + 9)
        }
    }

    private func secondLine(_ story: GitRowStory) -> some View {
        HStack(spacing: 7) {
            Text(lineText(story.line)).font(.system(size: 11.5)).foregroundStyle(ink(story.line.tone))
                .lineLimit(1).truncationMode(.tail).layoutPriority(-1)
            if let change = story.change {
                Text("·").foregroundStyle(.tertiary)
                Text(change).font(.system(size: 11.5, weight: .medium)).foregroundStyle(SettingsTheme.accent).lineLimit(1).fixedSize()
            }
            if let tag = story.tag { storyTag(tag) }
            Spacer(minLength: 4)
            if let button = story.button { action(button, story.style) }
        }
        .frame(height: 20)
    }

    /// The line as one `Text`, its `strong` part in semibold, so VoiceOver and the cut see one sentence.
    private func lineText(_ line: GitLine) -> AttributedString {
        var text = AttributedString(line.text)
        if let strong = line.strong, let range = text.range(of: strong) {
            text[range].font = .system(size: 11.5, weight: .semibold)
            if line.tone == .plain { text[range].foregroundColor = .primary }
        }
        return text
    }

    private func ink(_ tone: GitLine.Tone) -> Color {
        switch tone {
        case .plain: .secondary
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .good: InspectorInk.added
        }
    }

    @ViewBuilder private func storyTag(_ tag: GitRowTag) -> some View {
        switch tag {
        case .harness(let words, let waits):
            GitTag(text: words, hex: waits ? BotState.approval.hex : BotState.working.hex, symbol: "circle.dashed")
                .help("The Harness's task on it, in its sandbox")
        case .watching:
            GitTag(text: "Watching", hex: nil, symbol: "eye")
                .help("The Harness watches it: nothing runs, and nothing is blocked")
        case .cloning:
            GitTag(text: "Cloning", hex: BotState.working.hex, symbol: "arrow.down.circle")
                .help("The Harness is cloning \(pull.pr.repository)")
        case .noCheckout:
            GitTag(text: "No checkout", hex: nil, symbol: "house")
                .help(GitStory.noCheckout(pull.pr.repository))
        }
    }

    private func keycap(_ button: GitRowButton) -> String {
        switch button {
        case .merge: "m"
        case .answerThreads: "t"
        case .review, .reviewAgain, .readReview: "↩"
        }
    }

    @ViewBuilder private func action(_ button: GitRowButton, _ style: GitButtonStyle) -> some View {
        let label = Button { onButton(button) } label: {
            HStack(spacing: 5) {
                Text(button.title)
                ListKeycap(keycap(button))
            }
        }
        switch style {
        case .primary:
            label.buttonStyle(InspectorButtonStyle(tone: .primary, height: 20, size: 11))
        case .tinted:
            label.buttonStyle(InspectorButtonStyle(tone: .tinted, height: 20, size: 11))
                .opacity(hovering || selected ? 1 : 0)
        case .warn:
            label.buttonStyle(InspectorButtonStyle(tone: .plain, height: 20, size: 11, ink: InspectorInk.approval))
                .background(Color(hex: BotState.approval.hex).opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// A small tag on a row: the machine's task at work, or no checkout.
struct GitTag: View {
    let text: String
    /// The state's colour; nil for the quiet grey.
    let hex: String?
    var symbol: String? = nil
    /// Its glyph alone, where there is no room for its words.
    var glyphOnly = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)) }
            if !glyphOnly || symbol == nil { Text(text) }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(hex.map { StatusPill.shade($0) } ?? Color.secondary)
        .padding(.horizontal, 7).padding(.vertical, 1)
        .background(hex.map { Color(hex: $0).opacity(0.16) } ?? Color.primary.opacity(0.06), in: Capsule())
        .fixedSize()
    }
}

/// Hears a right-click and nothing else: every other click goes through to
/// the view below. SwiftUI has no right-click of its own but `contextMenu`,
/// a stock menu that can't draw the study's two-line actions.
struct RightClickCatcher: NSViewRepresentable {
    let action: () -> Void

    final class Catcher: NSView {
        var action: () -> Void = {}
        override func hitTest(_ point: NSPoint) -> NSView? {
            let type = NSApp.currentEvent?.type
            return type == .rightMouseDown || type == .rightMouseUp ? super.hitTest(point) : nil
        }
        override func rightMouseDown(with event: NSEvent) { action() }
    }

    func makeNSView(context: Context) -> Catcher {
        let v = Catcher()
        v.action = action
        return v
    }

    func updateNSView(_ v: Catcher, context: Context) { v.action = action }
}
