import SwiftUI
import LunaDesign

/// The study's `dayhead`: the week (one cell a day with its load; the days to come take a dropped card), then the day's load, once.
struct TodayDayBar: View {
    let week: [String]
    let day: String
    let today: String
    let loads: [String: TodayPlan.Load]
    let weekends: TodayViewOptions.Weekends
    let reading: Bool
    var dragging = false
    let onPick: (String) -> Void
    let onDrop: ([String], String) -> Bool
    let onFit: () -> Void

    @State private var targeted: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            strip
            Spacer(minLength: 4)
            if reading {
                Text("Reading…").font(.system(size: 11)).foregroundStyle(.tertiary)
            } else if let load = loads[day] {
                // Another day over says "20m over" only: Fit the day plans today.
                TodayLoadBar(load: load, wordsFirst: true, onFit: day == today ? onFit : nil)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(SettingsTheme.page)
        .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
    }

    // MARK: The week

    private var shown: [String] {
        // The picked day stays, so a weekend you opened never leaves the strip.
        weekends == .hide ? week.filter { !TodayPlan.isWeekend($0) || $0 == day } : week
    }

    private var strip: some View {
        HStack(spacing: 4) {
            arrow("chevron.left", help: "Last week") { onPick(BoardLogic.day(day, plus: -7)) }
            ForEach(shown, id: \.self) { cell($0) }
            arrow("chevron.right", help: "Next week") { onPick(BoardLogic.day(day, plus: 7)) }
            if !week.contains(today) {
                Button { onPick(today) } label: {
                    Text("Today").font(.system(size: 11.5, weight: .medium)).foregroundStyle(SettingsTheme.accent)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(SettingsTheme.accentWash, in: .rect(cornerRadius: 7, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).help("Back to today")
            }
        }
    }

    private func arrow(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 22, height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    /// While a card is dragged, the days after today take it, except weekends.
    nonisolated static func isTarget(_ d: String, today: String, dragging: Bool) -> Bool {
        dragging && d > today && !TodayPlan.isWeekend(d)
    }

    private func isTarget(_ d: String) -> Bool { Self.isTarget(d, today: today, dragging: dragging) }

    private func cell(_ d: String) -> some View {
        let on = d == day
        let load = loads[d]
        let target = isTarget(d)
        let hit = targeted == d
        return CellView(day: d, today: today, on: on, target: target, hit: hit, load: load,
                        dim: weekends == .dim && TodayPlan.isWeekend(d) && !on, help: help(d, load: load, target: target))
            .onTapGesture { onPick(d) }
            .dropDestination(for: String.self) { items, _ in
                d >= today ? onDrop(items, d) : false
            } isTargeted: { targeted = $0 ? d : (targeted == d ? nil : targeted) }
            .animation(Motion.fade(reduceMotion), value: target)
            .animation(Motion.fade(reduceMotion), value: hit)
    }

    /// "Thu 24: 2h of 6h, 4h free": the free time is said while a card is dragged.
    private func help(_ d: String, load: TodayPlan.Load?, target: Bool) -> String {
        let name = (BoardLogic.date(ofDay: d)?.formatted(.dateTime.weekday(.abbreviated)) ?? d) + " " + TodayPlan.dayNumber(d)
        guard let load, load.workday > 0 else { return name }
        let dur = BoardLogic.duration(minutes:)
        var words = "\(name): \(dur(load.total)) of \(dur(load.workday))"
        if target { words += load.over > 0 ? ", \(dur(load.over)) over" : ", \(dur(load.free)) free" }
        return words
    }

    private struct CellView: View {
        let day: String
        let today: String
        let on: Bool
        let target: Bool
        let hit: Bool
        let load: TodayPlan.Load?
        let dim: Bool
        let help: String
        @State private var hover = false

        private var ink: Color { day == today ? SettingsTheme.accent : .primary }
        private var fraction: CGFloat {
            guard let load, load.workday > 0 else { return 0 }
            return min(1, CGFloat(load.total) / CGFloat(load.workday))
        }

        var body: some View {
            VStack(spacing: 1) {
                Text(TodayPlan.weekday(day, today: today)).font(.system(size: 10.5))
                    .foregroundStyle(day == today ? AnyShapeStyle(SettingsTheme.accent) : AnyShapeStyle(.secondary))
                Text(TodayPlan.dayNumber(day)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(ink)
                Capsule().fill(Color.primary.opacity(0.08)).frame(width: 28, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(load?.fits == false ? InspectorInk.approval : Color.primary.opacity(0.35))
                            .frame(width: 28 * fraction, height: 3)
                    }
                    .padding(.top, 2)
            }
            .frame(width: 54, height: 42)
            .background {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                if on {
                    shape.fill(WindowChrome.raised).shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                } else if target || hit {
                    shape.fill(SettingsTheme.accent.opacity(hit ? 0.14 : 0.06))
                } else if hover {
                    shape.fill(SettingsTheme.selection)
                }
            }
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                if on { shape.strokeBorder(Color.primary.opacity(0.14)) }
                else if target { shape.strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
            }
            .opacity(dim ? 0.5 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hover = $0 }
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(help)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
    }
}

/// The load said once: one bar (meetings, tasks, over) against the workday, and its two lines (the study's `capBar` and `capWords`).
struct TodayLoadBar: View {
    let load: TodayPlan.Load
    var width: CGFloat = 190
    /// The words before the bar (the day bar); else after it.
    var wordsFirst = false
    /// nil: no "Fit the day" link.
    var onFit: (() -> Void)? = nil

    private var words: TodayPlan.LoadWords { TodayPlan.loadWords(load, fitLink: onFit != nil) }

    var body: some View {
        HStack(spacing: 12) {
            if wordsFirst { wordsView }
            bar
            if !wordsFirst { wordsView }
        }
        .fixedSize()
    }

    nonisolated static func accessibilityWords(_ load: TodayPlan.Load) -> String {
        "\(BoardLogic.duration(minutes: load.total)) of \(BoardLogic.duration(minutes: load.workday))"
    }

    private var bar: some View {
        let scale = CGFloat(max(load.total, load.workday, 1))
        // Over is the end of the total, so the meetings and tasks fill what is left of the workday.
        let within = load.total - load.over
        let meet = min(load.meetings, within)
        let tasks = within - meet
        let usable = width - 3
        func seg(_ minutes: Int) -> CGFloat { minutes > 0 ? max(2, usable * CGFloat(minutes) / scale) : 0 }
        return HStack(spacing: 1.5) {
            if meet > 0 { Rectangle().fill(Color.blue.opacity(0.5)).frame(width: seg(meet)) }
            if tasks > 0 { Rectangle().fill(SettingsTheme.accent).frame(width: seg(tasks)) }
            if load.over > 0 { Rectangle().fill(InspectorInk.approval).frame(width: seg(load.over)) }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: 6, alignment: .leading)
        .background(Color.primary.opacity(0.08))
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityWords(load))
    }

    private var wordsView: some View {
        let w = words
        let parts = w.rest.components(separatedBy: " · ")
        return VStack(alignment: .trailing, spacing: 0) {
            HStack(spacing: 0) {
                Text(w.total).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.primary)
                Text(" " + (parts.first ?? "")).foregroundStyle(.secondary)
                if parts.count > 1 {
                    Text(" · ").foregroundStyle(.secondary)
                    Text(parts[1]).fontWeight(w.over ? .semibold : .regular)
                        .foregroundStyle(w.over ? AnyShapeStyle(InspectorInk.approval) : AnyShapeStyle(.secondary))
                }
            }
            .font(.system(size: 11))
            if w.fitLink, let onFit {
                Button(action: onFit) {
                    Text(w.second).font(.system(size: 11, weight: .semibold)).foregroundStyle(SettingsTheme.accent)
                }
                .buttonStyle(.plain)
            } else {
                Text(w.second).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}
