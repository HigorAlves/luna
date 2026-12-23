import SwiftUI
import LunaDesign
import LunaMachine
import BuddyEngine

/// The four steps of Plan the day, as the study's `ritualMain()` draws them, each with its own columns:
/// Look back, Choose today, Fit the day and Timebox. RitualView owns the band, the footer and the keys;
/// a step acts on `press` for the focused row. Every move is one plan change with its own Undo,
/// and nothing moves a card but a click or a key of yours.
struct RitualPlanStep: View {
    let step: Int
    let ctx: RitualContext
    @Binding var focusedRow: String?
    @Binding var press: RitualKeyPress?
    var proposal: DayPlanner.Proposal? = nil
    var suggesting = false
    var onSuggest: (() -> Void)? = nil
    var onKeepAll: () -> Void = {}
    var onDiscardAll: () -> Void = {}
    var onKeepOne: (UUID) -> Void = { _ in }
    var onDiscardOne: (UUID) -> Void = { _ in }

    @Environment(BoardStore.self) private var store
    @Environment(BoardNavigator.self) private var nav
    @Environment(IslandState.self) private var island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var weekTarget: String?
    /// The row whose Move menu the m key opened.
    @State private var menuRow: String?

    // MARK: - What the steps read

    private var board: Board { ctx.board }
    private var day: String { ctx.today }
    private var tasks: [BoardTask] { Self.dayTasks(ctx) }
    private var load: TodayPlan.Load { Self.load(ctx) }
    private var lookBack: RitualDays.LookBack { Self.lookBack(ctx) }

    nonisolated private static func dayTasks(_ ctx: RitualContext) -> [BoardTask] {
        TodayPlan.byDay([ctx.today], board: ctx.board, today: ctx.today)[ctx.today] ?? []
    }

    nonisolated private static func load(_ ctx: RitualContext) -> TodayPlan.Load {
        TodayPlan.load(dayTasks(ctx), events: ctx.events(ctx.today), calendar: ctx.calendarOn, board: ctx.board)
    }

    nonisolated private static func lookBack(_ ctx: RitualContext) -> RitualDays.LookBack {
        RitualDays.lookBack(ctx.board, today: ctx.today, todaySummary: ctx.summary(ctx.today),
                            yesterday: ctx.summary(BoardLogic.day(ctx.today, plus: -1)))
    }

    nonisolated private static func wire(_ t: BoardTask) -> String { t.id.uuidString.lowercased() }

    /// Days outside the calendar's two weeks are not read: tasks only.
    private func readEvents(_ d: String) -> [CalendarEventItem]? {
        guard let date = BoardLogic.date(ofDay: d), CalendarService.holds(date) else { return nil }
        return ctx.events(d)
    }

    private var targets: [RitualDays.MoveTarget] {
        RitualDays.moveTargets(from: day, today: day, board: board, events: { readEvents($0) }, calendar: ctx.calendarOn)
    }

    nonisolated static func rowIds(step: Int, ctx: RitualContext) -> [String] {
        switch step {
        case 0: return lookBack(ctx).carried.map(\.id)
        case 1: return (TodayPlan.sections(ctx.board).flatMap(\.tasks) + dayTasks(ctx)).map(wire)
        case 2: return RitualDays.fitRows(dayTasks(ctx), snap: ctx.board.settings.snapMinutes).map(wire)
        default: return []
        }
    }

    // MARK: - Body

    var body: some View {
        Group {
            switch step {
            case 0: lookBackStep
            case 1: chooseStep
            case 2: fitStep
            default: timeboxStep
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: press) { _, p in
            guard let p else { return }
            handle(p.key)
            press = nil
        }
        // Suggest times runs once on the way in, never again on a redraw.
        .task(id: step) {
            if step == 3, proposal == nil, !suggesting, let onSuggest, !TodayPlan.tray(tasks, day: day).isEmpty { onSuggest() }
        }
    }

    // MARK: - Step 1: Look back

    private var lookBackStep: some View {
        let lb = lookBack
        return HStack(spacing: 0) {
            center {
                question(RitualDays.lookBackLine(lb))
                section("Carried from yesterday", count: lb.carried.count) {
                    if lb.carried.isEmpty { quiet("Nothing was left over.") }
                    ForEach(lb.carried) { r in
                        ritualRow(r, meta: r.rolledCount > 0 ? "rolled \(r.rolledCount)×" : "") { EmptyView() } control: {
                            if let t = r.task {
                                MoveControl(title: "On today", targets: targets,
                                            onDefault: { if t.day != day { move([t.id], to: day) } },
                                            onPick: { move([t.id], to: $0) }, opened: menuBinding(r.id))
                            }
                        }
                    }
                }
                section("Done yesterday", count: lb.done.count, trailing: lb.done.isEmpty ? nil : AnyView(
                    Text(RitualDays.doneWords(lb)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                )) {
                    if lb.done.isEmpty { quiet("Nothing was done yesterday.") }
                    ForEach(lb.done) { r in
                        ritualRow(r, lead: .done, meta: RitualDays.focusWords(seconds: r.focusSeconds, estimate: r.estimate)) {
                            meter(seconds: r.focusSeconds, estimate: r.estimate)
                        } control: { EmptyView() }
                    }
                }
            }
            Divider()
            side("Today", "\(TodayPlan.weekday(day, today: "")) \(TodayPlan.dayNumber(day))",
                 width: 340) { ctx.timeline(day) }
        }
    }

    // MARK: - Step 2: Choose today

    private var chooseStep: some View {
        let sections = TodayPlan.sections(board)
        let todays = tasks
        return HStack(spacing: 0) {
            side("Not planned", "\(sections.reduce(0) { $0 + $1.tasks.count })", width: 290) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(sections) { s in
                            groupHead(s)
                            ForEach(s.tasks) { t in
                                ritualRow(row(t), wraps: true, meta: t.estimateMinutes.map { BoardLogic.duration(minutes: $0) } ?? "") { EmptyView() } control: {
                                    iconButton("plus", help: "Add to today (t)") { add(t) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
                .scrollIndicators(.never)
            }
            Divider()
            center {
                question(RitualDays.chooseLine(load))
                TodayLoadBar(load: load, width: 260)
                section("Today", count: todays.count) {
                    if todays.isEmpty { quiet("Nothing yet. Press + on a task in Not planned, or drag one here.") }
                    ForEach(todays) { t in
                        ritualRow(row(t), lead: t.isDone ? .done : .priority, meta: t.estimateMinutes.map { BoardLogic.duration(minutes: $0) } ?? "") {
                            if t.estimateMinutes == nil, !t.isDone { estimatePicker(t) }
                        } control: {
                            iconButton("xmark", help: "Back to Not planned (⌫)") { move([t.id], to: nil) }
                        }
                    }
                }
            }
            Divider()
            side("Today", "\(TodayPlan.weekday(day, today: "")) \(TodayPlan.dayNumber(day))", width: 320) { ctx.timeline(day) }
        }
    }

    private func estimatePicker(_ t: BoardTask) -> some View {
        HStack(spacing: 2) {
            ForEach([15, 30, 60, 120], id: \.self) { m in
                Button { estimate(t, m) } label: {
                    Text(BoardLogic.duration(minutes: m)).font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 1).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(SettingsTheme.tile, in: .rect(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(WindowChrome.hairline))
        .help("Estimate: 1 to 4")
    }

    // MARK: - Step 3: Fit the day

    private var fitStep: some View {
        let l = load
        let rows = RitualDays.fitRows(tasks, snap: board.settings.snapMinutes)
        let moves = targets
        return HStack(spacing: 0) {
            center {
                question(RitualDays.fitLine(l))
                TodayLoadBar(load: l, width: 260)
                section("On today", count: rows.count, trailing: l.over > 0 ? AnyView(raiseLink(l)) : nil) {
                    ForEach(rows) { t in
                        ritualRow(row(t), meta: t.estimateMinutes.map { BoardLogic.duration(minutes: $0) } ?? "") { EmptyView() } control: {
                            MoveControl(title: "Move", targets: moves,
                                        onDefault: { move([t.id], to: moves.first?.day) },
                                        onPick: { move([t.id], to: $0) }, opened: menuBinding(Self.wire(t)))
                        }
                    }
                }
            }
            Divider()
            side("The week", "drag a row onto a day", width: 320) { weekList }
        }
    }

    private func raiseLink(_ l: TodayPlan.Load) -> some View {
        let minutes = RitualDays.raisedWorkday(l, snap: board.settings.snapMinutes)
        return Button {
            var s = board.settings
            s.workdayMinutes = minutes
            store.setSettings(s)
        } label: {
            Text("Or keep it all: raise your workday to \(BoardLogic.duration(minutes: minutes))")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(SettingsTheme.accent).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var weekList: some View {
        let days = (1...7).map { BoardLogic.day(day, plus: $0) }
        let loads = TodayPlan.weekLoads(days, board: board, today: day, events: { readEvents($0) }, calendar: ctx.calendarOn)
        return ScrollView {
            VStack(spacing: 4) {
                ForEach(days, id: \.self) { d in weekRow(d, loads[d]) }
            }
            .padding(.horizontal, 12).padding(.bottom, 12)
        }
        .scrollIndicators(.never)
    }

    private func weekRow(_ d: String, _ l: TodayPlan.Load?) -> some View {
        let load = l ?? TodayPlan.Load(workday: board.settings.workdayMinutes)
        let over = load.over > 0
        let fraction = load.workday > 0 ? min(1, CGFloat(load.total) / CGFloat(load.workday)) : 0
        let hit = weekTarget == d
        return HStack(spacing: 10) {
            Text("\(TodayPlan.weekday(d, today: day)) \(TodayPlan.dayNumber(d))").font(.system(size: 12, weight: .semibold))
                .frame(width: 74, alignment: .leading)
            Capsule().fill(Color.primary.opacity(0.07)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        Capsule().fill(over ? Color(hex: BotState.approval.hex) : Color.primary.opacity(0.4)).frame(width: g.size.width * fraction)
                    }
                }
            Text(over ? "\(BoardLogic.duration(minutes: load.over)) over" : "\(BoardLogic.duration(minutes: load.free)) free")
                .font(.system(size: 11, weight: over ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(over ? AnyShapeStyle(InspectorInk.approval) : AnyShapeStyle(.secondary))
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(WindowChrome.raised, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WindowChrome.hairline))
        .overlay {
            if hit {
                RoundedRectangle(cornerRadius: 8, style: .continuous).inset(by: 1)
                    .strokeBorder(SettingsTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
        }
        .opacity(TodayPlan.isWeekend(d) ? 0.5 : 1)
        .animation(Motion.fade(reduceMotion), value: hit)
        .dropDestination(for: String.self) { items, _ in
            let ids = items.compactMap { UUID(uuidString: $0) }.filter { store.task($0) != nil }
            guard !ids.isEmpty else { return false }
            move(ids, to: d)
            nav.dragging = nil
            return true
        } isTargeted: { weekTarget = $0 ? d : (weekTarget == d ? nil : weekTarget) }
    }

    // MARK: - Step 4: Timebox

    private var timeboxStep: some View {
        let cards = TodayPlan.tray(tasks, day: day)
        let minutes = cards.reduce(0) { $0 + ($1.estimateMinutes ?? BoardLogic.blockMinutes(nil, snap: board.settings.snapMinutes)) }
        return HStack(spacing: 0) {
            side("No time yet", "\(cards.count) · \(BoardLogic.duration(minutes: minutes))", width: 290) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(cards) { t in trayCard(t) }
                        Text("Drag a card onto a time, or keep the suggested one.").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                            .padding(.horizontal, 2).padding(.vertical, 4)
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
                .scrollIndicators(.never)
            }
            Divider()
            VStack(spacing: 0) {
                timeboxBanner(hasCards: !cards.isEmpty)
                ctx.timeline(day)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func trayCard(_ t: BoardTask) -> some View {
        let start = DayPlanner.suggestedStart(t.id, in: proposal)
        return ctx.card(t, TodayCardLook(size: .standard, suggested: start.map { TodayPlan.clock($0) }))
            .contentShape(.rect)
            .onTapGesture { ctx.onSelect(t.id) }
            .onDrag { nav.dragging = .task(t.id); return NSItemProvider(object: t.id.uuidString as NSString) }
            .overlay(alignment: .topTrailing) {
                if start != nil {
                    HStack(spacing: 4) {
                        iconButton("checkmark", help: "Keep this time") { onKeepOne(t.id) }
                        iconButton("xmark", help: "Discard this time") { onDiscardOne(t.id) }
                    }
                    .padding(5)
                }
            }
    }

    @ViewBuilder private func timeboxBanner(hasCards: Bool) -> some View {
        if let p = proposal {
            let names = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, board.displayId(of: $0) ?? $0.title) })
            let b = DayPlanner.banner(p, names: names, dayEnd: board.settings.dayEndsAt)
            bannerFrame {
                Text("\(b.lead) \(b.fits)").font(.system(size: 12)).lineLimit(2)
                Spacer(minLength: 8)
                Button(action: onKeepAll) { HStack(spacing: 5) { Text("Keep all"); ListKeycap("⏎") } }
                    .buttonStyle(InspectorButtonStyle(tone: .primary, height: 24, size: 11.5))
                Button(action: onDiscardAll) { HStack(spacing: 5) { Text("Discard"); ListKeycap("esc") } }
                    .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 11.5))
            }
        } else if suggesting {
            bannerFrame { Text("Suggesting times…").font(.system(size: 12)).foregroundStyle(.secondary); Spacer(minLength: 0) }
        } else if let onSuggest, hasCards {
            bannerFrame {
                Text("No times are suggested.").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(action: onSuggest) { Text("Suggest times") }
                    .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 24, size: 11.5))
            }
        }
    }

    private func bannerFrame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(SettingsTheme.accent)
            content()
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(SettingsTheme.accent.opacity(0.08), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsTheme.accent.opacity(0.3)))
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
    }

    // MARK: - Keys

    private func menuBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { menuRow == id }, set: { menuRow = $0 ? id : nil })
    }

    /// What a key does to the focused row.
    enum RowEffect: Equatable {
        case openMenu(String)
        case moveToDay(BoardTask)
        /// Fit the day's default: the Move menu's first day.
        case moveToFirstTarget(BoardTask)
        case add(BoardTask)
        case moveOff(BoardTask)
        case estimate(BoardTask, Int)
    }

    nonisolated static func effect(of key: RitualRowKey, on id: String, step: Int, ctx: RitualContext) -> RowEffect? {
        if key == .move { return .openMenu(id) }
        let tasks = dayTasks(ctx)
        switch step {
        case 0:
            if key == .primary, let t = lookBack(ctx).carried.first(where: { $0.id == id })?.task, t.day != ctx.today { return .moveToDay(t) }
        case 1:
            switch key {
            case .today:
                if let t = TodayPlan.sections(ctx.board).flatMap(\.tasks).first(where: { wire($0) == id }) { return .add(t) }
            case .off:
                if let t = tasks.first(where: { wire($0) == id }) { return .moveOff(t) }
            case .estimate(let m):
                if let t = tasks.first(where: { wire($0) == id }), !t.isDone { return .estimate(t, m) }
            default: break
            }
        case 2:
            if key == .primary, let t = tasks.first(where: { wire($0) == id }) { return .moveToFirstTarget(t) }
        default: break
        }
        return nil
    }

    private func handle(_ key: RitualRowKey) {
        guard let id = focusedRow, let effect = Self.effect(of: key, on: id, step: step, ctx: ctx) else { return }
        switch effect {
        case .openMenu(let row): menuRow = row
        case .moveToDay(let t): move([t.id], to: day)
        case .moveToFirstTarget(let t): move([t.id], to: targets.first?.day)
        case .add(let t): add(t)
        case .moveOff(let t): move([t.id], to: nil)
        case .estimate(let t, let m): estimate(t, m)
        }
    }

    // MARK: - Changes

    private func name(_ id: UUID) -> String {
        store.task(id).map { board.displayId(of: $0) ?? $0.title } ?? "Task"
    }

    private func move(_ ids: [UUID], to target: String?) {
        store.planChange(ids, words: TodayPlan.movedWords(ids.map(name), to: target, start: nil, today: day)) {
            for id in ids { store.moveOn(id, to: target) }
        }
    }

    private func add(_ t: BoardTask) {
        store.planChange([t.id], words: TodayPlan.movedWords([name(t.id)], to: day, start: nil, today: day)) {
            store.schedule(t.id, on: day)
        }
    }

    private func estimate(_ t: BoardTask, _ minutes: Int) {
        store.planChange([t.id], words: "\(name(t.id)) estimated at \(BoardLogic.duration(minutes: minutes))") {
            store.edit(t.id) { $0.estimateMinutes = minutes }
        }
    }

    // MARK: - Pieces

    private func row(_ t: BoardTask) -> RitualDays.Row {
        RitualDays.Row(id: Self.wire(t), task: t, title: t.title, displayId: board.displayId(of: t), estimate: t.estimateMinutes,
                       rolledCount: t.rolledCount)
    }

    /// A ritual row, ringed in the accent while the keys are on it.
    private func ritualRow<M: View, C: View>(_ r: RitualDays.Row, lead: RitualLead = .priority, wraps: Bool = false, meta: String,
                                             @ViewBuilder middle: @escaping () -> M,
                                             @ViewBuilder control: @escaping () -> C) -> some View {
        RitualRow(row: r, lead: lead, wraps: wraps, meta: meta,
                  onSelect: { id in focusedRow = r.id; ctx.onSelect(id) },
                  middle: middle, control: control)
            .overlay {
                if focusedRow == r.id {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsTheme.accent, lineWidth: 1.5).allowsHitTesting(false)
                }
            }
    }

    private func center<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity)
    }

    /// A column beside the center: its title and count over its content.
    private func side<Content: View>(_ title: String, _ count: String, width: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(count).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
    }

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

    private func section<Content: View>(_ title: String, count: Int, trailing: AnyView? = nil,
                                        @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 10, weight: .bold)).tracking(0.7).textCase(.uppercase)
                Text("\(count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                Spacer(minLength: 0)
                if let trailing { trailing }
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 2).padding(.bottom, 2)
            .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
            .padding(.bottom, 3)
            content()
        }
    }

    private func groupHead(_ s: TodayPlan.Section) -> some View {
        HStack(spacing: 5) {
            Text(s.title).font(.system(size: 10, weight: .bold)).tracking(0.7).textCase(.uppercase)
            Text("\(s.tasks.count)").font(.system(size: 10)).monospacedDigit()
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 2).padding(.top, 8).padding(.bottom, 2)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 2)
    }

    private func iconButton(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(SettingsTheme.tile, in: .rect(cornerRadius: 6, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    /// What a done row took against its estimate: full and amber when over.
    private func meter(seconds: Int, estimate: Int?) -> some View {
        let minutes = seconds / 60
        let over = estimate.map { minutes > $0 } ?? false
        let fraction: CGFloat = estimate.map { $0 > 0 ? min(1, CGFloat(minutes) / CGFloat($0)) : 1 } ?? (minutes > 0 ? 1 : 0)
        return Capsule().fill(Color.primary.opacity(0.07)).frame(width: 110, height: 5)
            .overlay(alignment: .leading) {
                Capsule().fill(over ? Color(hex: BotState.approval.hex) : Color.primary.opacity(0.4)).frame(width: 110 * fraction, height: 5)
            }
    }
}
