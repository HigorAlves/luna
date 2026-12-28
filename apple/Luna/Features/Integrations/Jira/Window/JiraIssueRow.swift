import SwiftUI
import LunaDesign
import AppKit

/// The inks Jira's rows and cards use beyond Git's: the study's status
/// lozenges, the run dots and its amber for a refused move. State colours,
/// the same for every buddy.
@MainActor
enum JiraInk {
    /// Jira's blue, on the Import sheet's diamond.
    static let mark = Color(hex: "#2B6DE5")
    /// The amber wash under the token's warning.
    static let amberWash = Color(hex: "#D69715").opacity(0.13)
    /// The amber wash under a warn button on a row.
    static let warnWash = Color(hex: "#D69715").opacity(0.14)
    /// #7A5200 on the light page.
    static let amberText = dynamic(light: (0x7A, 0x52, 0x00, 1), dark: (0xF0, 0xBE, 0x52, 1))

    /// A run's dot: the hexes of `BotState`'s working, approval, idle, error and finished.
    static func run(_ r: JiraRun) -> Color {
        switch r {
        case .work: Color(hex: "#50ABFB")
        case .wait: Color(hex: "#D69715")
        case .idle: Color(hex: "#A0A5AC")
        case .stop: Color(hex: "#FB7570")
        case .done: Color(hex: "#14C37C")
        }
    }

    static func lozengeFill(_ l: JiraLozenge) -> Color {
        switch l {
        case .todo: Color.primary.opacity(0.07)
        case .progress: Color(hex: "#3B82F6").opacity(0.16)
        case .done: Color(hex: "#14C37C").opacity(0.17)
        }
    }

    static func lozengeInk(_ l: JiraLozenge) -> Color {
        switch l {
        case .todo: Color.primary.opacity(0.78)
        case .progress: dynamic(light: (0x1D, 0x4E, 0x9E, 1), dark: (0x8C, 0xC6, 0xFF, 1))
        case .done: InspectorInk.added
        }
    }

    private static func dynamic(light: (Int, Int, Int, CGFloat), dark: (Int, Int, Int, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: c.3)
        })
    }
}

/// An issue's type as a 16 pt tile in its colour, an SF Symbol on it.
struct JiraTypeTile: View {
    let type: String?
    var size: CGFloat = 16

    var body: some View {
        let kind = JiraIssueKind.of(type)
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.5, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(hex: kind.hex), in: .rect(cornerRadius: size / 4, style: .continuous))
            .accessibilityLabel(type ?? "Task")
    }
}

/// A status as Jira writes it, in capitals on its category's colour.
struct JiraLozengeView: View {
    let status: String?
    let category: JiraStatusCategory?
    /// Its site fails: the status is as it was read.
    var stale = false

    var body: some View {
        let l = JiraLozenge.of(category)
        Text((status ?? "No status").uppercased())
            .font(.system(size: 10, weight: .bold)).tracking(0.3)
            .foregroundStyle(JiraInk.lozengeInk(l))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(JiraInk.lozengeFill(l), in: .rect(cornerRadius: 4, style: .continuous))
            .lineLimit(1).fixedSize()
            .opacity(stale ? 0.6 : 1)
    }
}

/// The ticket an issue rides on: a run dot, then "LUNA-41 · Ship" in the accent.
struct JiraTicketChip: View {
    let tag: JiraTicketTag
    var run: JiraRun? = nil
    var showsStage = true

    var body: some View {
        HStack(spacing: 5) {
            if let run { Circle().fill(JiraInk.run(run)).frame(width: 7, height: 7) }
            Text(showsStage ? tag.text : tag.label)
        }
        .font(.system(size: 10.5, weight: .medium)).lineLimit(1)
        .foregroundStyle(SettingsTheme.accent)
        .padding(.leading, run == nil ? 8 : 7).padding(.trailing, 8).frame(height: 18)
        .background(SettingsTheme.accent.opacity(0.10), in: Capsule())
        .fixedSize()
    }
}

/// A row of the list, as the study draws it, in two lines. The first: a dot
/// for a change, the type's tile, the key, the summary (only it is cut), the
/// due day. The second, under the summary: the lozenge and the ticket it
/// rides on, what happened, and the button. Picked, it wears the accent's wash.
struct JiraIssueRow: View {
    let row: JiraIssueItem
    let selected: Bool
    let due: JiraDue
    /// Its site, where two meet.
    var site: String? = nil
    /// Short of room, the site leads the summary and the second line drops its stage and time.
    var narrow = false
    /// Why Import is off: the machine can't be reached, or its own reason.
    var importOff: String? = nil
    var onPick: () -> Void = {}
    var onImport: () -> Void = {}
    var onOpenTicket: (UUID) -> Void = { _ in }
    var story = JiraRowStory(run: nil, runWords: nil, need: nil, line: JiraLine(text: ""), action: nil, changed: false, importing: false)
    /// Its site fails: the lozenge at 0.6.
    var stale = false
    var onMove: () -> Void = {}
    var onDiscuss: (() -> Void)? = nil

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What VoiceOver reads: the row's columns and its story, in words.
    nonisolated static func accessibilityLabel(_ row: JiraIssueItem, story: JiraRowStory, due: JiraDue, site: String?) -> String {
        var parts = [row.issue.issueType ?? "Issue", row.issue.key, row.issue.summary, row.issue.status ?? "no status"]
        if let site { parts.append("on \(site)") }
        parts.append(row.ticket.map { "on the board as " + $0.text } ?? "not on the board")
        if let words = story.runWords { parts.append(words) }
        if !story.line.text.isEmpty { parts.append(story.line.text) }
        if let at = story.line.at { parts.append(at) }
        parts.append(due.text == "—" ? "no due date" : "due " + due.text)
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Circle().fill(story.changed ? SettingsTheme.accent : .clear).frame(width: 6, height: 6)
                    .help(story.changed ? "Changed since you looked" : "")
                JiraTypeTile(type: row.issue.issueType)
                Text(row.issue.key).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).frame(width: 66, alignment: .leading)
                Text((narrow ? site.map { $0 + " · " } ?? "" : "") + row.issue.summary).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let site, !narrow { JiraSiteTag(name: site) }
                Text(due.text)
                    .font(.system(size: 11, weight: due.tone == .plain ? .regular : .semibold).monospacedDigit())
                    .foregroundStyle(due.tone == .plain ? Color.secondary : InspectorInk.removed)
                    .lineLimit(1).frame(width: 44, alignment: .trailing)
            }
            secondLine.padding(.leading, 6 + 16 + 66 + 30)
        }
        .padding(.leading, 6).padding(.trailing, 10).padding(.top, 7).padding(.bottom, 8)
        .background(rowFill, in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.fade(reduceMotion), value: hovering)
        .onTapGesture(perform: onPick)
        .contextMenu { if onDiscuss != nil { actions } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(row, story: story, due: due, site: site))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(.default, onPick)
        .accessibilityActions { actions }
    }

    /// What the row does beside opening: its menu, and VoiceOver's actions.
    @ViewBuilder private var actions: some View {
        if story.action == .move { Button("Move in Jira", action: onMove) }
        if let tag = row.ticket { Button("Open the ticket") { onOpenTicket(tag.id) } }
        else if story.action == .importIssue, importOff == nil, !story.importing { Button(JiraImportWords.rowChip, action: onImport) }
        if let onDiscuss { Button("Discuss in a session", systemImage: TicketTalk.symbol, action: onDiscuss) }
    }

    private var rowFill: Color {
        if selected { return SettingsTheme.accent.opacity(0.12) }
        return hovering ? Color.primary.opacity(0.04) : .clear
    }

    private var secondLine: some View {
        HStack(spacing: 7) {
            HStack(spacing: 4) {
                JiraLozengeView(status: row.issue.status, category: row.issue.statusCategory, stale: stale)
                if let tag = row.ticket {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 11)).foregroundStyle(.tertiary)
                    Button { onOpenTicket(tag.id) } label: { JiraTicketChip(tag: tag, run: story.run, showsStage: !narrow) }
                        .buttonStyle(.plain)
                        .help("Open the ticket on the board")
                }
            }
            .fixedSize()
            if row.ticket == nil { Text("not on the board").font(.system(size: 11.5)).foregroundStyle(.tertiary).lineLimit(1).fixedSize() }
            if !narrow, !story.line.text.isEmpty { Text("·").foregroundStyle(.tertiary) }
            if !story.line.text.isEmpty {
                Text(lineText).font(.system(size: 11.5)).foregroundStyle(ink(story.line.tone))
                    .lineLimit(1).truncationMode(.tail)
                    .layoutPriority(-1)
            }
            if !narrow, let at = story.line.at {
                Text(at).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 4)
            action
        }
        .frame(height: 20)
    }

    /// The line as one `Text`, its `strong` part in semibold, so VoiceOver and the cut see one sentence.
    private var lineText: AttributedString {
        var text = AttributedString(story.line.text)
        if let strong = story.line.strong, let range = text.range(of: strong) {
            text[range].font = .system(size: 11.5, weight: .semibold)
            if story.line.tone == .plain { text[range].foregroundColor = .primary }
        }
        return text
    }

    private func ink(_ tone: JiraLine.Tone) -> Color {
        switch tone {
        case .plain: .secondary
        case .warn, .stale: InspectorInk.approval
        case .bad: InspectorInk.removed
        }
    }

    @ViewBuilder private var action: some View {
        switch story.action {
        case .move:
            Button("Move…", action: onMove)
                .buttonStyle(InspectorButtonStyle(tone: .plain, height: 20, size: 11, ink: InspectorInk.approval))
                .background(JiraInk.warnWash, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .help("Move the issue in Jira yourself")
        case .openTicket:
            if let tag = row.ticket {
                Button("Open ticket") { onOpenTicket(tag.id) }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 20, size: 11))
                    .help("Open the ticket on the board")
            }
        case .importIssue:
            Button(action: onImport) {
                HStack(spacing: 5) {
                    Text(story.importing ? "Reading…" : JiraImportWords.rowChip)
                    if !story.importing { ListKeycap("↩") }
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 20, size: 11))
            .disabled(importOff != nil || story.importing)
            .opacity(story.importing || hovering || selected ? 1 : 0)
            .help(importOff.map(JiraMachineWords.off) ?? JiraImportWords.help + " (↩)")
        case nil:
            EmptyView()
        }
    }
}
