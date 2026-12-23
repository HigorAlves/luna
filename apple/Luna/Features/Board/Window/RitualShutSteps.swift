import SwiftUI
import LunaDesign
import BuddyEngine

/// The three steps of Shut down, as the study's `ritualMain()` draws them: what you did, what's left, tomorrow.
/// Nothing moves a card but a click here: the machine's own verbs are the only others, and there is no Done button.
struct RitualShutStep: View {
    let step: Int
    let ctx: RitualContext
    @Binding var focusedRow: String?
    @Binding var press: RitualKeyPress?

    @Environment(BoardStore.self) private var store
    @Environment(IslandState.self) private var island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What's left, as the step opened: a card sent on stays in its row, faint, saying where it went.
    @State private var seen: [UUID] = []
    /// The row whose Move menu the m key opened.
    @State private var menuRow: String?

    private var day: String { ctx.today }
    private var tomorrow: String { BoardLogic.day(ctx.today, plus: 1) }

    /// The rows the keys walk: what is left and still here.
    nonisolated static func rowIds(step: Int, ctx: RitualContext) -> [String] {
        guard step == 1 else { return [] }
        return RitualDays.left(ctx.board, day: ctx.today, running: ctx.running).left.map(rowId)
    }

    nonisolated private static func rowId(_ t: BoardTask) -> String { t.id.uuidString.lowercased() }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { center }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 16)
            }
            .scrollIndicators(.never)
            .frame(maxWidth: .infinity)
            Divider()
            side.frame(width: step == 2 ? 420 : 340)
        }
        .onChange(of: press) { _, p in act(on: p) }
        .onAppear { if seen.isEmpty { seen = Self.left(ctx).left.map(\.id) } }
    }

    @ViewBuilder private var center: some View {
        switch step {
        case 0: didStep
        case 1: leftStep
        default: tomorrowStep
        }
    }

    // MARK: - What you did

    private var did: RitualDays.Did {
        RitualDays.did(ctx.board, day: day, summary: ctx.summary(day), spentLast24h: ctx.spentLast24h)
    }

    @ViewBuilder private var didStep: some View {
        let d = did
        question(RitualDays.didLine(d))
        stats(d)
        if !d.finished.isEmpty {
            section("You finished", count: d.finished.count) {
                ForEach(d.finished) { r in
                    RitualRow(row: r, lead: .done, meta: RitualDays.focusWords(seconds: r.focusSeconds, estimate: r.estimate),
                              onSelect: ctx.onSelect, middle: { took(r) }, control: { EmptyView() })
                }
            }
        }
        if !d.shipped.isEmpty {
            section("The machine shipped", count: d.shipped.count) {
                ForEach(d.shipped) { r in
                    RitualRow(row: r, lead: .merged, meta: r.endedAt.map { "merged \(clock($0))" } ?? "merged",
                              onSelect: ctx.onSelect, middle: { EmptyView() }, control: { EmptyView() })
                }
            }
        }
        if !d.cancelled.isEmpty {
            section("Cancelled", count: d.cancelled.count) {
                ForEach(d.cancelled) { r in
                    RitualRow(row: r, lead: .cancelled, meta: RitualDays.endedWords(r),
                              onSelect: ctx.onSelect, middle: { EmptyView() }, control: { EmptyView() })
                }
            }
        }
    }

    private func stats(_ d: RitualDays.Did) -> some View {
        let goal = island.pomodoroConfig.dailyGoalMinutes
        let met = goal > 0 && d.focusSeconds / 60 >= goal
        return HStack(spacing: 8) {
            stat("Done", "\(d.finished.count)", d.cancelled.isEmpty ? "none cancelled" : "and \(d.cancelled.count) cancelled")
            stat("Focused", BoardLogic.duration(minutes: d.focusSeconds / 60),
                 RitualDays.goalWords(focusSeconds: d.focusSeconds, goalMinutes: goal), good: met)
            stat("Shipped", "\(d.shipped.count)", "merged by the machine")
            stat("Spent", d.spentUsd.map { String(format: "$%.2f", $0) } ?? "None", d.spentIsDay ? "agents, today" : "agents, last 24 h")
        }
    }

    private func stat(_ label: String, _ value: String, _ detail: String, good: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.7).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().lineLimit(1)
            Text(detail).font(.system(size: 11, weight: good ? .semibold : .regular))
                .foregroundStyle(good ? AnyShapeStyle(InspectorInk.added) : AnyShapeStyle(.secondary)).lineLimit(1)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsTheme.card, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WindowChrome.hairline))
        .accessibilityElement(children: .combine)
    }

    /// How long the card took against its estimate: the bar is amber when it took longer.
    @ViewBuilder private func took(_ r: RitualDays.Row) -> some View {
        if let estimate = r.estimate, estimate > 0, r.focusSeconds > 0 {
            let ratio = Double(r.focusSeconds) / 60 / Double(estimate)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(ratio > 1 ? InspectorInk.approval : SettingsTheme.accent)
                    .frame(width: 110 * min(1, ratio))
            }
            .frame(width: 110, height: 5)
            .accessibilityHidden(true)
        }
    }

    // MARK: - What's left

    nonisolated private static func left(_ ctx: RitualContext) -> RitualDays.Left {
        RitualDays.left(ctx.board, day: ctx.today, running: ctx.running)
    }

    private var tomorrowLoad: TodayPlan.Load {
        RitualDays.tomorrow(ctx.board, today: day, events: ctx.events(tomorrow), calendar: ctx.calendarOn).load
    }

    @ViewBuilder private var leftStep: some View {
        let now = Self.left(ctx)
        let stillHere = Set(now.left.map(\.id))
        // A card moved on stays in the list the step opened with.
        let rows = (seen + now.left.map(\.id).filter { !seen.contains($0) }).compactMap { id in ctx.board.tasks.first { $0.id == id } }
        question(RitualDays.leftLine(now, tomorrowFree: tomorrowLoad.free))
        section("Left today", count: rows.count, trailing: {
            if !now.left.isEmpty {
                Button("All to tomorrow") { send(now.left, to: tomorrow) }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 22, size: 11))
            }
        }) {
            ForEach(rows) { t in leftRow(t, here: stillHere.contains(t.id)) }
        }
        if !now.working.isEmpty {
            section("Still working", count: now.working.count, trailing: {
                Text("The machine keeps going, and tells the notch.").font(.system(size: 11)).foregroundStyle(.secondary)
                    .textCase(nil).tracking(0)
            }) {
                ForEach(now.working) { t in
                    RitualRow(row: row(t), onSelect: ctx.onSelect, middle: { EmptyView() }, control: { EmptyView() })
                }
            }
        }
    }

    private func leftRow(_ t: BoardTask, here: Bool) -> some View {
        let id = Self.rowId(t)
        return RitualRow(row: row(t), moved: !here, onSelect: ctx.onSelect, middle: { EmptyView() }, control: {
            if here {
                MoveControl(title: "Tomorrow",
                            targets: RitualDays.moveTargets(from: day, today: day, board: ctx.board, events: { ctx.events($0) }, calendar: ctx.calendarOn),
                            verbs: BoardBulk.verbs([t], board: ctx.board),
                            onDefault: { send([t], to: tomorrow) },
                            onPick: { send([t], to: $0) },
                            onCancel: { store.placeAll([t.id], to: .done) },
                            opened: Binding(get: { menuRow == id }, set: { menuRow = $0 ? id : nil }))
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold))
                    Text(placeWords(t))
                }
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(SettingsTheme.accent)
            }
        })
        .overlay {
            if focusedRow == id {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsTheme.accent.opacity(0.7), lineWidth: 1.5)
            }
        }
        .animation(Motion.fade(reduceMotion), value: here)
    }

    /// Where a moved card went, in the Move menu's words.
    private func placeWords(_ t: BoardTask) -> String {
        guard let d = t.day else { return "Not planned" }
        return d == tomorrow ? "Tomorrow" : "\(TodayPlan.weekday(d, today: day)) \(TodayPlan.dayNumber(d))"
    }

    /// One plan change for the cards, so one Undo puts them all back.
    private func send(_ tasks: [BoardTask], to target: String?) {
        guard !tasks.isEmpty else { return }
        let names = tasks.map { ctx.board.displayId(of: $0) ?? $0.title }
        store.planChange(tasks.map(\.id), words: TodayPlan.movedWords(names, to: target, start: nil, today: day)) {
            for t in tasks { store.moveOn(t.id, to: target) }
        }
    }

    /// ↩ does the focused row's default; m, t, ⌫ and 1–4 mean nothing here (MoveControl has no way to open from outside).
    enum RowEffect: Equatable { case openMenu(String), sendTomorrow(BoardTask) }

    nonisolated static func effect(of key: RitualRowKey, on id: String, step: Int, ctx: RitualContext) -> RowEffect? {
        guard step == 1 else { return nil }
        if key == .move { return .openMenu(id) }
        guard key == .primary, let t = left(ctx).left.first(where: { rowId($0) == id }) else { return nil }
        return .sendTomorrow(t)
    }

    private func act(on p: RitualKeyPress?) {
        guard let p, step == 1 else { return }
        press = nil
        guard let id = focusedRow, let effect = Self.effect(of: p.key, on: id, step: step, ctx: ctx) else { return }
        switch effect {
        case .openMenu(let row): menuRow = row
        case .sendTomorrow(let t): send([t], to: tomorrow)
        }
    }

    // MARK: - Tomorrow

    @ViewBuilder private var tomorrowStep: some View {
        let t = RitualDays.tomorrow(ctx.board, today: day, events: ctx.events(tomorrow), calendar: ctx.calendarOn)
        question(RitualDays.tomorrowLine(t))
        TodayLoadBar(load: t.load, width: 260)
        section("On tomorrow", count: t.tasks.count, trailing: {
            let loose = t.tasks.filter { !TodayPlan.isTimed($0, on: tomorrow) }.count
            if loose > 0 {
                Text(loose == t.tasks.count ? "no time yet" : "\(loose) with no time yet")
                    .font(.system(size: 11)).foregroundStyle(.secondary).textCase(nil).tracking(0)
            }
        }) {
            ForEach(t.tasks) { task in
                RitualRow(row: row(task), meta: task.estimateMinutes.map { BoardLogic.duration(minutes: $0) } ?? "",
                          onSelect: ctx.onSelect, middle: { EmptyView() }, control: { EmptyView() })
            }
        }
        if !t.dueSoon.isEmpty {
            section("Due soon", count: t.dueSoon.count) {
                ForEach(t.dueSoon) { task in
                    RitualRow(row: row(task), onSelect: ctx.onSelect, middle: {
                        if let due = task.dueAt {
                            Text("Due \(TodayPlan.weekday(BoardLogic.dayKey(due), today: day))")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }, control: { EmptyView() })
                }
            }
        }
    }

    // MARK: - Beside the center

    @ViewBuilder private var side: some View {
        let shown = step == 0 ? day : tomorrow
        let load = step == 1 ? tomorrowLoad : nil
        VStack(spacing: 0) {
            // The load sits under the title: beside it, the pane is too narrow for both.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(step == 0 ? "Today" : "Tomorrow").font(.system(size: 12.5, weight: .semibold)).fixedSize()
                    Text(step == 2 ? TodayPlan.title(day: shown, today: "")
                                   : "\(TodayPlan.weekday(shown, today: "")) \(TodayPlan.dayNumber(shown))")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                if let load { TodayLoadBar(load: load, width: 120, onFit: nil) }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            ctx.timeline(shown)
        }
        .background(SettingsTheme.page)
    }

    // MARK: - Parts

    /// The buddy's question: a 30 pt mark, 16 pt semibold, the line under it.
    private func question(_ l: Rituals.Line) -> some View {
        HStack(spacing: 12) {
            BuddyPreviewView(buddy: island.buddySettings.buddy, state: .idle).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(l.question).font(.system(size: 16, weight: .semibold))
                Text(l.detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func section<Rows: View, Trailing: View>(_ title: String, count: Int,
                                                      @ViewBuilder trailing: () -> Trailing,
                                                      @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.7)
                Text("\(count)").font(.system(size: 10, weight: .semibold))
                Spacer(minLength: 0)
                trailing()
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 2).padding(.bottom, 5)
            .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            .padding(.bottom, 3)
            rows()
        }
    }

    private func section<Rows: View>(_ title: String, count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        section(title, count: count, trailing: { EmptyView() }, rows: rows)
    }

    private func row(_ t: BoardTask) -> RitualDays.Row {
        RitualDays.Row(id: Self.rowId(t), task: t, title: t.title, displayId: ctx.board.displayId(of: t), estimate: t.estimateMinutes)
    }

    private func clock(_ date: Date) -> String { TodayPlan.clock(TodayPlan.minute(of: date)) }
}
