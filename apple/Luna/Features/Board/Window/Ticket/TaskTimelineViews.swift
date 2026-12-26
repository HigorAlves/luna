import LunaMachine
import LunaDesign
import SwiftUI
import BuddyEngine

/// What the timeline's readers share: the mode the workspace reads it in, whose mark an actor gets, and the quote under an entry.

/// "Stages only" folds each stage to its header; "Everything" lists each entry.
enum TaskTimelineMode: String, Hashable { case stages, everything }

/// Whose mark a ticket's history draws for an actor, read off the machine's `actor {kind, name, engine?}` in one place.
enum TaskActorMark: Equatable {
    /// Claude Code, Codex, Apple Intelligence or OpenCode: its logo as Sessions draws it (`HarnessLogo`).
    case harness(AgentKind)
    /// The Luna machine and its system lines: Luna's own icon.
    case luna
    /// GitHub or Jira as the one who did it: its glyph on its brand tile, as Settings draws it.
    case integration(SettingsPane)
    /// A person: their initials.
    case person
    /// An agent nobody named: a neutral glyph.
    case agent

    nonisolated static func of(_ actor: TaskTimeline.Actor) -> TaskActorMark {
        if actor.kind == .person { return .person }
        if let engine = actor.engine?.split(separator: ":").first.map({ String($0).lowercased() }), let kind = harness(engine) { return .harness(kind) }
        let name = actor.name.lowercased().filter(\.isLetter)
        if let kind = harness(name) { return .harness(kind) }
        switch name {
        case "github": return .integration(.machineGitHub)
        case "jira": return .integration(.machineJira)
        case "luna", "lunamachine": return .luna
        default: return actor.kind == .agent ? .agent : .luna
        }
    }

    /// An engine's prefix ("claude" of "claude:opus") or a name squeezed to its letters ("claudecode").
    private nonisolated static func harness(_ word: String) -> AgentKind? {
        switch word {
        case "claude", "claudecode": .claudeCode
        case "codex": .codex
        case "apple", "appleintelligence": .apple
        case "opencode": .opencode
        default: nil
        }
    }
}

/// Who did it: the harness's logo, Luna's icon, the integration's tile, an agent's neutral glyph, or the person's initials on the accent.
struct TaskAvatar: View {
    @Environment(IslandState.self) private var island
    let actor: TaskTimeline.Actor
    var size: CGFloat = 16

    nonisolated static func initials(_ name: String = NSFullUserName()) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "Y" : letters
    }

    var body: some View {
        Group {
            switch TaskActorMark.of(actor) {
            case .harness(let kind): HarnessLogo(kind: kind, size: size)
            // The app icon's art keeps macOS's margin round its squircle (a fifth of the canvas): grown back to the frame.
            case .luna: Image(island.appIcon.assetName).resizable().scaledToFit().scaleEffect(1.22)
            case .integration(let pane): if let brand = pane.brand { BrandTile(glyph: brand.glyph, colorHex: brand.colorHex, size: size) }
            case .person: disc(Text(Self.initials()).font(.system(size: size * 0.5, weight: .bold)), SettingsTheme.accent)
            case .agent: disc(Image(systemName: "sparkle").font(.system(size: size * 0.55, weight: .semibold)), Color.secondary.opacity(0.7))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func disc(_ content: some View, _ fill: Color) -> some View {
        content.foregroundStyle(.white).frame(width: size, height: size).background(fill, in: Circle())
    }
}

/// What was said under a timeline entry.
enum TaskEntryRow {
    /// What was said under the row, when the row's own words don't already carry it.
    nonisolated static func quote(_ entry: TaskTimeline.Entry) -> String? {
        guard let quote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty, !entry.text.contains(quote) else { return nil }
        return quote
    }
}

/// A comment, a send-back's reason or a note: 12 pt, a 2 pt rule at its left, two lines until you open it.
struct TaskQuote: View {
    let text: String
    var tone: TaskTimeline.Tone = .normal
    @State private var open = false

    var body: some View {
        TicketPreview(text, size: 12).body.foregroundStyle(.secondary)
            .lineLimit(open ? nil : 2).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 8)
            .overlay(alignment: .leading) { Rectangle().fill(tone == .back ? InspectorInk.removed.opacity(0.6) : Color.primary.opacity(0.2)).frame(width: 2) }
            .contentShape(.rect).onTapGesture { open.toggle() }
            .help(open ? "Fold it" : "Read it whole")
    }
}
