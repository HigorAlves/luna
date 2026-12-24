import SwiftUI
import LunaDesign
import BuddyEngine

/// A row of the window's Inbox, in two lines as Git's are. Line 1: what it is, who asks, how long it waits.
/// Line 2: why it waits, its timer, its project and its first verb. Picked, it wears the accent's wash.
struct InboxRow: View {
    let item: InboxItem
    let story: InboxRowStory
    let selected: Bool
    /// Short of room: the label and the project give way.
    var narrow = false
    var onPick: () -> Void = {}
    var onButton: (InboxVerb) -> Void = { _ in }
    var onMenu: () -> Void = {}

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let dot: CGFloat = 6
    private static let tile: CGFloat = 20
    private static let labelWidth: CGFloat = 108
    private static let whoSize: CGFloat = 18
    private static let ageWidth: CGFloat = 56
    private static let gap: CGFloat = 9

    /// The age the row has now, not the one the story had when it was made.
    nonisolated static func age(_ item: InboxItem, _ story: InboxRowStory, now: Date) -> String {
        item.since == .distantPast ? story.age : InboxQueue.age(item.since, now: now)
    }

    /// What VoiceOver reads: both lines and the age.
    nonisolated static func accessibilityLabel(_ item: InboxItem, _ story: InboxRowStory, now: Date) -> String {
        var parts = [story.label, story.title]
        if let badge = InboxChat.badge(item.priority.flatMap(InboxSay.priority)) { parts.append(badge.label) }
        parts.append(story.line.text)
        if let timer = InboxStory.timer(item, now: now) { parts.append(timer.text) }
        if let project = item.project { parts.append(project.name) }
        if let tag = story.tag { parts.append(tag) }
        let age = age(item, story, now: now)
        if !age.isEmpty { parts.append("waiting \(age)" + (story.late ? ", late" : "")) }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            firstLine
            secondLine.padding(.leading, textInset)
        }
        .padding(.leading, 6).padding(.trailing, 10).padding(.top, 7).padding(.bottom, 8)
        .background(fill, in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.fade(reduceMotion), value: hovering)
        .onTapGesture(perform: onPick)
        .overlay { RightClickCatcher(action: { onPick(); onMenu() }) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(item, story, now: Date()))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(.default, onPick)
        .accessibilityActions {
            if let verb = story.button { Button(verb.title) { onButton(verb) } }
            Button("More") { onPick(); onMenu() }
        }
    }

    private var fill: Color {
        if selected { return SettingsTheme.accent.opacity(0.12) }
        return hovering ? Color.primary.opacity(0.04) : .clear
    }

    /// Line 2 starts under the title: the dot, the tile and the label's column come first.
    private var textInset: CGFloat {
        Self.dot + Self.gap + Self.tile + Self.gap + (narrow ? 0 : Self.labelWidth + Self.gap)
    }

    // MARK: Line 1

    private var firstLine: some View {
        HStack(spacing: Self.gap) {
            Circle().fill(item.unseen ? SettingsTheme.accent : .clear).frame(width: Self.dot, height: Self.dot)
                .help(item.unseen ? "Not looked at yet" : "")
            InboxKindTile(kind: item.kind, size: Self.tile).help(item.kind.label)
            if !narrow {
                Text(story.label).font(.system(size: 11, design: .monospaced)).foregroundStyle(GitInk.strong)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(width: Self.labelWidth, alignment: .leading)
            }
            Text(story.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let badge = InboxChat.badge(item.priority.flatMap(InboxSay.priority)) { ChatPriorityBadge(badge: badge) }
            Group {
                if let who = story.who { InboxWhoMark(who: who, size: Self.whoSize) } else { Color.clear }
            }
            .frame(width: Self.whoSize, height: Self.whoSize)
            ageText
        }
    }

    private var ageText: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let age = Self.age(item, story, now: context.date)
            Text(age.isEmpty ? "" : story.late ? "\(age) · late" : age)
                .font(.system(size: 11, weight: story.late ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(story.late ? InspectorInk.removed : Color.secondary)
                .lineLimit(1)
        }
        .frame(width: Self.ageWidth, alignment: .trailing)
    }

    // MARK: Line 2

    private var secondLine: some View {
        HStack(spacing: 7) {
            Text(lineText).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
            timer
            if !narrow, let project = item.project {
                Text("·").foregroundStyle(.tertiary)
                HStack(spacing: 5) {
                    GitRepoDot(hex: project.hex)
                    Text(project.name).font(.system(size: 11.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
                .fixedSize()
            }
            if let tag = story.tag {
                GitTag(text: tag, hex: BotState.working.hex, symbol: "circle.dashed")
                    .help("The Harness's task on it, in its sandbox")
            }
            Spacer(minLength: 4)
            if let verb = story.button { action(verb) }
        }
        .frame(height: 20)
    }

    /// The line as one `Text`, its `strong` part in semibold, so VoiceOver and the cut see one sentence.
    private var lineText: AttributedString {
        var text = AttributedString(story.line.text)
        let ink = ink(story.line.tone)
        text.font = .system(size: 11.5)
        text.foregroundColor = ink
        if let strong = story.line.strong, let range = text.range(of: strong) {
            text[range].font = .system(size: 11.5, weight: .semibold)
            if story.line.tone == .plain { text[range].foregroundColor = .primary }
        }
        return text
    }

    private func ink(_ tone: InboxLine.Tone) -> Color {
        switch tone {
        case .plain: .secondary
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .good: InspectorInk.added
        }
    }

    /// The timer counts up or down, so it is made again every 30 s.
    private var timer: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let timer = InboxStory.timer(item, now: context.date) {
                HStack(spacing: 7) {
                    Text("·")
                    HStack(spacing: 4) {
                        Image(systemName: Self.symbol(timer.glyph)).font(.system(size: 10, weight: .semibold))
                        Text(timer.text).font(.system(size: 11.5)).lineLimit(1)
                    }
                }
                .foregroundStyle(.tertiary)
                .fixedSize()
            }
        }
    }

    private nonisolated static func symbol(_ glyph: InboxTimer.Glyph) -> String {
        switch glyph {
        case .clock: "clock"
        case .moon: "moon"
        case .check: "checkmark"
        }
    }

    /// A hover button shows on hover or when picked, and takes no click while it is hidden.
    @ViewBuilder private func action(_ verb: InboxVerb) -> some View {
        let shown = story.style != .hover || hovering || selected
        let primary = story.style == .primary
        Button { onButton(verb) } label: {
            HStack(spacing: 5) {
                Text(verb.title)
                if let key = verb.key { InspectorKeycap(keys: key, onAccent: primary) }
            }
        }
        .buttonStyle(InspectorButtonStyle(tone: primary ? .primary : story.style == .tinted ? .tinted : .grey, height: 20, size: 11))
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
    }
}

/// The kind's symbol on its tone's wash.
struct InboxKindTile: View {
    let kind: InboxKind
    var size: CGFloat = 20

    private var colors: (ink: Color, wash: Color) {
        switch kind.tone {
        case .question: (InspectorInk.question, InspectorInk.state(.question).opacity(0.16))
        case .approval: (InspectorInk.approval, InspectorInk.state(.approval).opacity(0.17))
        case .good: (InspectorInk.added, InspectorInk.state(.finished).opacity(0.15))
        case .bad: (InspectorInk.removed, InspectorInk.state(.error).opacity(0.15))
        case .idle: (Color.secondary, Color.primary.opacity(0.07))
        case .accent: (SettingsTheme.accent, SettingsTheme.accent.opacity(0.13))
        }
    }

    var body: some View {
        Image(systemName: kind.symbol).font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(colors.ink)
            .frame(width: size, height: size)
            .background(colors.wash, in: .rect(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Who asks: an agent's logo, a person's avatar, or Luna's icon.
struct InboxWhoMark: View {
    let who: InboxWho
    var size: CGFloat = 18
    @Environment(IslandState.self) private var island

    var body: some View {
        Group {
            switch who {
            case .agent(let kind): HarnessLogo(kind: kind, size: size)
            case .person(let login): GitAvatar(login: login, size: size)
            // The icon's art keeps macOS's margin round its squircle: grown back to the frame, as TaskAvatar does.
            case .luna: Image(island.appIcon.assetName).resizable().scaledToFit().scaleEffect(1.22)
            }
        }
        .frame(width: size, height: size)
    }
}
