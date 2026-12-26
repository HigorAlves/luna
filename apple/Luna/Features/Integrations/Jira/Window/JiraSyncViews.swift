import LunaDesign
import SwiftUI

// MARK: - JiraSyncViews
// The band's sync pill, its popover and the notice over the list. Each view takes the model that
// `JiraHealth` made; none reads a store. The words in a model are fixed at the time the caller made it,
// so the caller makes it again every 30 s to let "Synced 3 m ago" count up.

private extension JiraHealthTone {
    /// The study's `.hd` colours.
    var dot: Color {
        switch self {
        case .ok: Color(hex: "#14C37C")
        case .warn: Color(hex: "#D69715")
        case .bad: Color(hex: "#FB7570")
        case .off: Color(hex: "#A0A5AC")
        case .reading: Color(hex: "#50ABFB")
        }
    }

    /// The ink of a status or an alert, dark enough on a light page.
    @MainActor var ink: Color {
        switch self {
        case .ok: InspectorInk.added
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        case .off, .reading: .secondary
        }
    }

    /// The wash of a notice or an alert.
    var wash: Color {
        switch self {
        case .warn: Color(hex: "#D69715").opacity(0.11)
        case .bad: Color(hex: "#FB7570").opacity(0.10)
        default: Color.primary.opacity(0.06)
        }
    }
}

/// A site's health in one dot. Reading is a ring that holds still: it never moves.
struct JiraHealthDot: View {
    let tone: JiraHealthTone
    var size: CGFloat = 7

    var body: some View {
        Group {
            if tone == .reading {
                Circle().strokeBorder(tone.dot, lineWidth: 1.5)
            } else {
                Circle().fill(tone.dot)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The band's pill. A problem tints its words; the rest stay quiet.
struct JiraSyncPill: View {
    let pill: JiraPill
    let open: Bool
    var narrow = false
    let action: () -> Void

    var body: some View {
        ComposerChip(open: open, help: pill.help, chevron: false, action: action) {
            HStack(spacing: 6) {
                JiraHealthDot(tone: pill.tone)
                Text(narrow ? pill.short : pill.words).foregroundStyle(ink)
                if !narrow { ListKeycap("R") }
            }
        }
        // A problem washes the chip in its tone, as the study's pill does; the chip draws only its own rest fill.
        .background(wash, in: .rect(cornerRadius: 7, style: .continuous))
        .accessibilityLabel(pill.words)
    }

    private var wash: Color {
        switch pill.tone {
        case .warn, .bad: pill.tone.ink.opacity(0.1)
        default: .clear
        }
    }

    private var ink: Color {
        switch pill.tone {
        case .warn, .bad: pill.tone.ink
        default: .secondary
        }
    }
}

/// What the pill opens: each site, then the foot.
struct JiraSyncPopover: View {
    let sites: [JiraPopoverSite]
    let foot: String
    let gated: Bool
    let reading: Bool
    var onReadAgain: () -> Void
    var onRenew: () -> Void
    var onTryAgain: () -> Void
    /// Whose reads these are, in the help.
    var service = "Jira"

    static let width: CGFloat = 392

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(sites.enumerated()), id: \.element.id) { index, site in
                if index > 0 { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
                siteBlock(site)
            }
            footer
        }
        .frame(width: Self.width)
    }

    private func siteBlock(_ site: JiraPopoverSite) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                JiraHealthDot(tone: site.tone)
                Text(site.site).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(site.status).font(.system(size: 11, weight: .semibold)).foregroundStyle(site.tone.ink).lineLimit(1)
            }
            if let alert = site.alert { alertRow(alert) }
            if !site.facts.isEmpty { facts(site.facts) }
        }
        .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func alertRow(_ alert: JiraNotice) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(alert.tone.ink)
                .padding(.top, 1)
            Text("\(Text(alert.strong).fontWeight(.semibold)) \(alert.text)")
                .font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if alert.renew {
                link("Renew", action: onRenew)
            } else if gated {
                link("Try again", action: onTryAgain)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(alert.tone.wash, in: .rect(cornerRadius: 7, style: .continuous))
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(SettingsTheme.accent).fixedSize()
    }

    private func facts(_ facts: [JiraPopoverSite.Fact]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 3) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                GridRow {
                    Text(fact.label).foregroundStyle(.tertiary).frame(width: 82, alignment: .leading)
                    if fact.chips.isEmpty {
                        Text(fact.value).fixedSize(horizontal: false, vertical: true).gridColumnAlignment(.leading)
                    } else {
                        JiraChipFlow(spacing: 4, lineSpacing: 3) {
                            ForEach(Array(fact.chips.enumerated()), id: \.offset) { _, chip in
                                Text(chip).font(.system(size: 10.5)).lineLimit(1)
                                    .padding(.horizontal, 7).frame(height: 17)
                                    .background(Color.primary.opacity(0.07), in: .capsule)
                            }
                        }
                    }
                }
            }
        }
        .font(.system(size: 11.5))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(foot).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: onReadAgain) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                    Text("Read again")
                    ListKeycap("R")
                }
            }
            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11.5))
            .disabled(reading || gated)
            .help(gated ? "The Harness is offline" : reading ? "Luna is reading \(service)" : "Read \(service) now")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(SettingsTheme.page)
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }
}

/// Chips that wrap to the next line when the row is full.
private struct JiraChipFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = arrange(width: bounds.width, subviews: subviews)
        for (subview, origin) in zip(subviews, laid.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), origins)
    }
}

/// One notice over the list: the wash of its tone, the triangle, the words, and Renew when a new token helps.
struct JiraNoticeView: View {
    let notice: JiraNotice
    var onRenew: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(notice.tone.ink)
            Text("\(Text(notice.strong).fontWeight(.bold)) \(notice.text)")
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if notice.renew {
                Button("Renew", action: onRenew).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(SettingsTheme.accent).fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(notice.tone.wash, in: .rect(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
