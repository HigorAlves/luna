import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The sidebar's one card: what happens now, who it waits on and for how long, and the buttons that answer it. Its words are
/// `TicketGlance.Card`'s; the ring is amber only while the ticket waits on you.
struct TicketStatusCard: View {
    let glance: TicketGlance
    let ticket: MachineTicket?
    let desk: KeyDesk
    /// Why nothing can be changed now, in a line.
    var offlineLine: String?
    /// The buttons that stay, off, while the Harness cannot be reached.
    var alsoOff: Set<KeyRow.ID> = []
    /// Opens the live session, when it is this Mac's.
    var live: (() -> Void)?
    let onOpenPage: (TicketSection?) -> Void
    var now = Date()
    @State private var readAll = false

    private var card: TicketGlance.Card { glance.card }
    private var ink: Color { Self.ink(card.ink) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let offlineLine {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: offlineLine.hasPrefix("Can't reach") ? "wifi.slash" : "exclamationmark.triangle").font(.system(size: 11)).accessibilityHidden(true)
                    Text(offlineLine).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(InspectorInk.approval)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
                .padding(.bottom, 8)
            }
            top
            Text(card.headline).font(.system(size: 13, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, 7)
            if let body = card.body, !body.isEmpty { bodyText(body).padding(.top, 4) }
            if let suggestion = card.suggestion { recommended(suggestion).padding(.top, 7) }
            if let second = card.second { Text(second).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
            if !card.chips.isEmpty {
                WrapLayout(spacing: 5) { ForEach(Array(card.chips.enumerated()), id: \.offset) { chip($0.element) } }.padding(.top, 8)
            }
            if let link = card.linkTitle {
                Button { onOpenPage(card.opensPage) } label: {
                    HStack(spacing: 4) { Text(link); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }.font(.system(size: 12))
                }
                .buttonStyle(.plain).foregroundStyle(SettingsTheme.accent).padding(.top, 6)
            }
            buttons.padding(.top, 11)
        }
        .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WindowChrome.raised)
            if card.waits { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: BotState.approval.hex).opacity(0.05)) }
        }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(card.waits ? Color(hex: BotState.approval.hex) : WindowChrome.hairline, lineWidth: card.waits ? 1.5 : 1))
        .accessibilityElement(children: .contain)
    }

    /// The glyph and eyebrow with the time at the end; a time that has no room goes under them.
    private var top: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) { eyebrow; Spacer(minLength: 6); time }
            VStack(alignment: .leading, spacing: 4) { eyebrow; time }
        }
    }

    private var eyebrow: some View {
        HStack(spacing: 7) {
            Image(systemName: card.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink).accessibilityHidden(true)
            Text(card.eyebrow.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(Self.text(card.ink)).lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder private var time: some View {
        if let clock = card.clock {
            let tone = Self.tone(clock.tone)
            Text(clock.text).font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(tone)
                .padding(.horizontal, 7).padding(.vertical, 1).background(tone.opacity(0.15), in: Capsule()).fixedSize()
                .help("The gate's clock: amber from 80 %, red past it")
        } else if let when = TicketGlance.when(card, now: now) {
            Text(when).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
    }

    private func bodyText(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if readAll { TicketText(text).foregroundStyle(.secondary) }
            else { TicketPreview(text).body.foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            if ReviewWords.isLong(text) {
                Button(readAll ? "Show less" : "Read all") { readAll.toggle() }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(SettingsTheme.accent)
            }
        }
    }

    private func recommended(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle").font(.system(size: 10.5))
            Text(text).font(.system(size: 11.5)).lineLimit(2)
        }
        .foregroundStyle(InspectorInk.question)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color(hex: BotState.question.hex).opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func chip(_ chip: TicketGlance.Chip) -> some View {
        let tone = Self.tone(chip.tone)
        return Text(chip.text).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(tone)
            .padding(.horizontal, 8).padding(.vertical, 2).background(tone.opacity(0.15), in: Capsule())
    }

    // MARK: - The buttons

    /// The session's own, then the gate's: the heaviest last. Too wide for one row, the primary goes alone on the row below;
    /// too narrow for that, one under another.
    @ViewBuilder private var buttons: some View {
        if !isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { Spacer(minLength: 0); others; primary }
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) { Spacer(minLength: 0); others }
                    primary
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                VStack(alignment: .trailing, spacing: 6) { others; primary }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var isEmpty: Bool { live == nil && Self.extra(desk.shown.rows, kind: card.kind, alsoOff: alsoOff).isEmpty && TicketGateButtons.shown(desk.shown.rows, part: TicketStoryPage.gatePart, alsoOff: alsoOff).isEmpty }

    /// Every button but the gate's primary.
    @ViewBuilder private var others: some View {
        if let live { Button("Open the session") { live() }.buttonStyle(InspectorButtonStyle(tone: .grey, height: 28)) }
        ForEach(Self.extra(desk.shown.rows, kind: card.kind, alsoOff: alsoOff)) { row in
            Button { desk.fire(row) } label: { HStack(spacing: 6) { Text(TicketGlanceKeys.short(row)); InspectorKeycap(keys: row.keycap) }.fixedSize() }
                .buttonStyle(InspectorButtonStyle(tone: .grey, height: 28, ink: row.risk == .destructive ? InspectorInk.removed : nil))
                .disabled(!row.isOn).help(row.reason.map { "Off: \($0)" } ?? row.label)
        }
        TicketGateButtons(desk: desk, ticket: ticket, height: 28, short: true, alsoOff: alsoOff, part: .others)
    }

    /// The gate's primary: the heaviest.
    private var primary: some View { TicketGateButtons(desk: desk, ticket: ticket, height: 28, short: true, alsoOff: alsoOff, part: .primary) }

    /// What a card of a run or a session adds to the gate's own: Stop, or its hold's end and its hand-off.
    nonisolated static func extra(_ rows: [KeyRow], kind: TicketGlance.Card.Kind, alsoOff: Set<KeyRow.ID> = []) -> [KeyRow] {
        switch kind {
        case .working, .queued, .watching:
            rows.filter { $0.id.part == TicketStoryPage.gatePart && TicketGateKeys.action(of: $0.id, part: $0.id.part) == .abort && ($0.isOn || alsoOff.contains($0.id)) }
        case .session: TicketSessionButtons.rows(rows)
        default: []
        }
    }

    // MARK: - Colour

    /// The state colour, for the glyph and the ring.
    static func ink(_ ink: TicketGlance.Ink) -> Color { Color(hex: state(ink).hex) }

    /// The same, dark enough to read on a light page.
    static func text(_ ink: TicketGlance.Ink) -> Color { ink == .idle ? .secondary : InspectorInk.ink(state(ink)) }

    static func state(_ ink: TicketGlance.Ink) -> BotState {
        switch ink {
        case .working: .working
        case .approval: .approval
        case .question: .question
        case .error: .error
        case .finished: .finished
        case .ratelimit: .ratelimit
        case .idle: .idle
        }
    }

    static func tone(_ tone: TicketGlance.Tone) -> Color {
        switch tone {
        case .plain: .secondary
        case .good: InspectorInk.added
        case .warn: InspectorInk.approval
        case .bad: InspectorInk.removed
        }
    }
}
