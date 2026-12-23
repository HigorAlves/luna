import SwiftUI
import LunaDesign
import BuddyEngine

/// A ritual as a mode of Today, as the Luna UI Study's Rituals draw it: this is its frame (the band's steps, the footer and
/// the keys); each step draws its own columns (`RitualPlanStep`, `RitualShutStep`). Every change is made to your real tasks
/// as you go; leaving keeps them and the step (opening it again comes back to it). The keys are the ritual's only while it
/// has them: never while the inspector beside it (its description's ⌘↩) or a field has them.
struct RitualView<Timeline: View>: View {
    let ritual: BoardNavigator.Ritual
    let board: Board
    /// The ritual's day, stamped as it opened (`BoardNavigator.ritualDay`): a shutdown finished after midnight is the evening's.
    let today: String
    let events: (String) -> [CalendarEventItem]
    let calendarOn: Bool
    let running: Set<UUID>
    let selected: UUID?
    var proposal: DayPlanner.Proposal? = nil
    var suggesting = false
    var onSuggest: (() -> Void)? = nil
    var onKeepAll: () -> Void = {}
    var onDiscardAll: () -> Void = {}
    var onKeepOne: (UUID) -> Void = { _ in }
    var onDiscardOne: (UUID) -> Void = { _ in }
    let onSelect: (UUID) -> Void
    let card: (BoardTask, TodayCardLook) -> AnyView
    /// The day's timeline: today's for planning, tomorrow's for the shutdown.
    @ViewBuilder let timeline: (String) -> Timeline

    @Environment(BoardStore.self) private var store
    @Environment(BoardNavigator.self) private var nav
    @State private var reader = BoardDayReader()
    @State private var focusedRow: String?
    @State private var press: RitualKeyPress?
    @State private var pressCount = 0
    @FocusState private var hasKeys: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var steps: [String] { Rituals.steps(ritual) }
    private var step: Int { min(nav.ritualStep[ritual] ?? 0, steps.count - 1) }
    private var minuteNow: Int { TodayPlan.minute(of: Date()) }

    private var load: TodayPlan.Load {
        TodayPlan.load(TodayPlan.byDay([today], board: board, today: today)[today] ?? [], events: events(today), calendar: calendarOn, board: board)
    }
    private var skipsFit: Bool { ritual == .planning && Rituals.skipsFit(load) }

    private var context: RitualContext {
        RitualContext(board: board, today: today, minute: minuteNow, running: running, selected: selected, events: events,
                      calendarOn: calendarOn, summary: { reader.days[$0] }, spentLast24h: reader.spentLast24h,
                      card: card, timeline: { AnyView(timeline($0)) }, onSelect: onSelect)
    }

    var body: some View {
        let ctx = context
        VStack(spacing: 0) {
            band
            Group {
                switch ritual {
                case .planning:
                    RitualPlanStep(step: step, ctx: ctx, focusedRow: $focusedRow, press: $press, proposal: proposal, suggesting: suggesting,
                                   onSuggest: onSuggest, onKeepAll: onKeepAll, onDiscardAll: onDiscardAll,
                                   onKeepOne: onKeepOne, onDiscardOne: onDiscardOne)
                case .shutdown:
                    RitualShutStep(step: step, ctx: ctx, focusedRow: $focusedRow, press: $press)
                }
            }
            .id(step)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Motion.fade(reduceMotion), value: step)
            footer
        }
        // The keys are the ritual's while focus is in it: the inspector's editor or a field elsewhere keeps its own ⌘↩ and esc.
        .focusable().focusEffectDisabled().focused($hasKeys)
        .onKeyPress(phases: .down) { event in
            guard !BoardView.isTyping() else { return .ignored }
            let others: EventModifiers = [.control, .option, .shift]
            guard event.modifiers.isDisjoint(with: others) else { return .ignored }
            guard let key = Self.key(event.key, command: event.modifiers.contains(.command), characters: event.characters) else { return .ignored }
            switch key {
            case .next: next()
            case .leave: leaveOrDiscard()
            case .up: moveFocus(by: -1)
            case .down: moveFocus(by: 1)
            case .row(let row): handOver(row)
            }
            return .handled
        }
        .onAppear { hasKeys = true }
        .onChange(of: step) { _, _ in focusedRow = nil }
        .task(id: step) { await readDays() }
    }

    enum Key: Equatable { case next, leave, up, down, row(RitualRowKey) }

    /// ⌘↩ goes on (or finishes), esc leaves, ↑↓ walk the rows, and ↩, m, t, ⌫ and 1–4 act on the focused row.
    /// `characters` tells the letters and the digits, which have no `KeyEquivalent` case of their own.
    nonisolated static func key(_ key: KeyEquivalent, command: Bool, characters: String = "") -> Key? {
        if key == .return { return command ? .next : .row(.primary) }
        if command { return nil }
        switch key {
        case .escape: return .leave
        case .upArrow: return .up
        case .downArrow: return .down
        case .delete, .deleteForward: return .row(.off)
        default: break
        }
        switch characters.isEmpty ? String(key.character) : characters {
        case "m": return .row(.move)
        case "t": return .row(.today)
        case "1": return .row(.estimate(15))
        case "2": return .row(.estimate(30))
        case "3": return .row(.estimate(60))
        case "4": return .row(.estimate(120))
        default: return nil
        }
    }

    // MARK: - The band: the steps, and the way out

    private var band: some View {
        WindowBand {
            let planning = ritual == .planning
            Image(systemName: planning ? "sun.max" : "moon").font(.system(size: 14))
                .foregroundStyle(planning ? SettingsTheme.accent : InspectorInk.working)
                .frame(width: 28, height: 28)
                .background((planning ? SettingsTheme.accent.opacity(0.12) : Color(hex: BotState.working.hex).opacity(0.13)),
                            in: .rect(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(planning ? "Plan the day" : "Shut down").font(.system(size: 13, weight: .semibold))
                Text(Self.dayName(today)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .fixedSize()
            Spacer(minLength: 12)
            stepper
            Spacer(minLength: 12)
            Button { leave() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    Text("Leave")
                    ListKeycap("esc")
                }
                .font(.system(size: 12)).padding(.horizontal, 9).frame(height: 26)
                .background(WindowChrome.raised, in: .rect(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Leaving keeps every change")
        }
    }

    /// "Wednesday 23 December".
    nonisolated static func dayName(_ day: String) -> String {
        guard let date = BoardLogic.date(ofDay: day) else { return day }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return f.string(from: date)
    }

    struct Pill: Equatable { let passed: Bool; let skipped: Bool; let title: String }

    /// A step's pill in the band: a Fit the day that was skipped reads as passed, with what it found.
    nonisolated static func pill(_ i: Int, named name: String, step: Int, ritual: BoardNavigator.Ritual,
                                 skipsFit: Bool, load: TodayPlan.Load) -> Pill {
        let passed = i < step
        let skipped = passed && ritual == .planning && i == 2 && skipsFit
        return Pill(passed: passed, skipped: skipped, title: skipped ? "\(name) · \(Rituals.fitsWords(load))" : name)
    }

    private var stepper: some View {
        HStack(spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, name in
                let pill = Self.pill(i, named: name, step: step, ritual: ritual, skipsFit: skipsFit, load: load)
                let passed = pill.passed
                let skipped = pill.skipped
                Button { if passed { go(i) } } label: {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle().fill(passed ? Color(hex: BotState.finished.hex) : i == step ? SettingsTheme.accent : .clear)
                            if !passed && i != step { Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1.3) }
                            if passed {
                                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                            } else {
                                Text("\(i + 1)").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(i == step ? AnyShapeStyle(SettingsTheme.onAccent) : AnyShapeStyle(.secondary))
                            }
                        }
                        .frame(width: 17, height: 17)
                        Text(pill.title)
                            .font(.system(size: 12, weight: i == step ? .semibold : .regular)).lineLimit(1)
                            .foregroundStyle(i == step ? AnyShapeStyle(SettingsTheme.accent) : AnyShapeStyle(.secondary))
                    }
                    .padding(.leading, 6).padding(.trailing, 10).frame(height: 26)
                    .background(i == step ? SettingsTheme.accentWash : .clear, in: Capsule())
                    .contentShape(.rect)
                    .opacity(skipped ? 0.55 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == step ? .isSelected : [])
                if i < steps.count - 1 { Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 14, height: 1) }
            }
        }
        .fixedSize()
    }

    // MARK: - The footer

    private var footer: some View {
        HStack(spacing: 8) {
            Text(Rituals.hint(ritual, step: step, board: board, today: today, minute: minuteNow))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if let back = Rituals.back(before: step, of: ritual, skipsFit: skipsFit) {
                Button("Back") { go(back) }.buttonStyle(InspectorButtonStyle(tone: .grey))
            }
            Button { next() } label: {
                HStack(spacing: 6) { Text(Rituals.nextTitle(after: step, of: ritual, skipsFit: skipsFit)); ListKeycap("⌘↩") }
            }
            .buttonStyle(InspectorButtonStyle(tone: .primary))
        }
        .padding(.leading, 24).padding(.trailing, 16)
        .frame(height: 52)
        .background(WindowChrome.raised.opacity(0.5))
        .overlay(alignment: .top) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    // MARK: - Moving through

    /// The days the shown step reads: Look back, today and yesterday; What you did, today.
    private func readDays() async {
        guard step == 0 else { return }
        await reader.read(store.tickets, day: today)
        if ritual == .planning { await reader.read(store.tickets, day: BoardLogic.day(today, plus: -1)) }
    }

    private var rowIds: [String] {
        let ctx = context
        return ritual == .planning ? RitualPlanStep.rowIds(step: step, ctx: ctx) : RitualShutStep.rowIds(step: step, ctx: ctx)
    }

    private func moveFocus(by delta: Int) {
        let ids = rowIds
        guard !ids.isEmpty else { return }
        guard let current = focusedRow.flatMap({ ids.firstIndex(of: $0) }) else {
            focusedRow = delta > 0 ? ids.first : ids.last
            return
        }
        focusedRow = ids[max(0, min(ids.count - 1, current + delta))]
    }

    private func handOver(_ key: RitualRowKey) {
        // At Timebox with suggestions, ↩ keeps them all.
        if key == .primary, ritual == .planning, step == 3, proposal != nil { onKeepAll(); return }
        pressCount += 1
        press = RitualKeyPress(key: key, n: pressCount)
    }

    private func go(_ i: Int) {
        nav.ritualStep[ritual] = max(0, min(i, steps.count - 1))
    }

    private func next() {
        if let n = Rituals.next(after: step, of: ritual, skipsFit: skipsFit) { go(n); return }
        finish()
    }

    private func leave() { nav.ritual = nil }

    /// At Timebox, esc puts the suggestions away first.
    private func leaveOrDiscard() {
        if ritual == .planning, step == 3, proposal != nil { onDiscardAll() } else { leave() }
    }

    /// The last step's button: the ritual done for its day. Start the day offers the first block's Focus in the notch.
    private func finish() { Self.finish(ritual, board: board, today: today, minute: minuteNow, store: store, nav: nav) }

    @MainActor static func finish(_ ritual: BoardNavigator.Ritual, board: Board, today: String, minute: Int,
                                  store: BoardStore, nav: BoardNavigator) {
        switch ritual {
        case .planning:
            store.markPlanned(on: today)
            // Only on the day itself: a block of a day that has turned is not up next.
            if today == store.today, let first = Rituals.firstBlock(board, today: today, minute: minute) {
                let end = TodayPlan.end(first, snap: board.settings.snapMinutes).map { TodayPlan.date(minute: $0, of: Date()) }
                nav.say(PlanNudge(kind: .timebox, text: "First up: \(first.title).",
                                  detail: TodayPlan.timeRange(first, on: today, snap: board.settings.snapMinutes), taskId: first.id,
                                  day: today, until: end))
            }
        case .shutdown:
            store.markShutDown(on: today)
        }
        nav.ritualStep[ritual] = nil
        nav.ritual = nil
    }

    /// The open cards of `rows` still on `day` (or carried onto it from an earlier one).
    nonisolated static func stillOnDay(_ rows: [BoardTask], day: String) -> [UUID] {
        rows.filter { t in !t.isDone && (t.day.map { $0 <= day } ?? false) }.map(\.id)
    }
}
