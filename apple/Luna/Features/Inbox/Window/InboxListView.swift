import SwiftUI
import LunaDesign
import LunaMachine
import BuddyEngine

/// The window's Inbox list, as the study draws it: one band (the view's name and its line, Approve together, Filter and the side panel's
/// toggle), the notices, then the groups with their rows, or What changed's feed. Each row's button is its first verb. The keys are
/// `InboxListKeys`; a ticket's own keys join them only while a ticket is picked.
struct InboxListView: View {
    var onSearch: () -> Void = {}
    /// The window's side panel, shown or hidden from the band's end as on the board.
    var inspector: Binding<Bool>? = nil
    @Environment(InboxStore.self) private var store
    @Environment(BoardStore.self) private var board
    @Environment(BoardNavigator.self) private var nav
    @Environment(RunController.self) private var runs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filtering = false
    /// The list is short of room: the band and the rows give up their words.
    @State private var narrow = false

    var body: some View {
        VStack(spacing: 0) {
            band
            content
            KeyFooter(desk: store.keys)
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                toastView(toast).padding(.bottom, 40).transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .surfaceKeys(store.keys, keySource)
        .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { narrow = $0 }
        .onAppear(perform: settlePick)
        .onChange(of: store.view) { settlePick() }
        // A pick that rests 2 s is looked at.
        .task(id: store.selected) {
            guard let id = store.selected else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if let item = store.pick, item.id == id { store.seen(item) }
        }
        .animation(Motion.pop(reduceMotion), value: store.toast)
        .animation(Motion.fade(reduceMotion), value: store.view)
    }

    /// The store settles a pick that left; a list with no pick takes its first row.
    private func settlePick() {
        guard store.view != .changed else { return }
        if store.selected == nil || !store.order.contains(store.selected ?? "") { store.selected = store.order.first }
    }

    // MARK: Band

    private var live: Bool { store.harness == .live }

    /// The Filter has rows to narrow only in a list that shows needs.
    private var canFilter: Bool { live && store.view != .changed && !store.needs.isEmpty }

    private var band: some View {
        let shown = store.sections.flatMap(\.items)
        let oldest = shown.map(\.since).filter { $0 != .distantPast }.min()
        let together = togetherCount
        return WindowBand {
            // Read here, so the line follows the store; the clock alone is read in the timeline.
            let title = store.view.title
            let view = store.view, late = store.late, unseen = store.unseen, seenAt = store.seenAt
            let snoozed = store.snoozed, done = store.done.count, harness = store.harness
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(InboxStory.band(view: view, shown: shown.count, late: late, oldest: oldest, unseen: unseen, seenAt: seenAt,
                                         snoozed: snoozed, done: done, harness: harness, now: context.date))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .layoutPriority(-1)
            Spacer(minLength: 8)
            if together >= 2, live, store.view == .needsYou || store.view == .group(.approve) { togetherButton(together) }
            filterChip
        } trailing: {
            if let inspector { InspectorToggle(isOn: inspector) }
        }
    }

    /// How many gates one yes answers: the same count the `A` key and its question use.
    private var togetherCount: Int { InboxVerbs.together(store.needs).count }

    private func togetherButton(_ count: Int) -> some View {
        Button {
            if let prompt = store.togetherPrompt() { store.keys.ask(prompt) }
        } label: {
            HStack(spacing: 6) {
                Text(narrow ? "Approve \(count)…" : "Approve \(count) together…")
                InspectorKeycap(keys: InboxListKeys.keys(.together), ink: SettingsTheme.accent)
            }
        }
        .buttonStyle(InspectorButtonStyle(tone: .tinted, height: 26))
        .help("Approve every gate that can go together, with one yes")
    }

    private var filterChip: some View {
        ComposerChip(open: filtering, help: "Show some of what needs you", chevron: false, action: { filtering.toggle() }) {
            HStack(spacing: 5) {
                if narrow {
                    Label("Filter", systemImage: "line.3.horizontal.decrease").labelStyle(.iconOnly)
                } else {
                    Label(store.filter == .all ? "Filter" : store.filter.label, systemImage: "line.3.horizontal.decrease")
                    InspectorKeycap(keys: InboxListKeys.keys(.filter))
                }
            }
        }
        .disabled(!canFilter)
        .popover(isPresented: $filtering, arrowEdge: .bottom) {
            PopoverList(title: "Filter", rows: filterRows, chosen: Self.filterID(store.filter), width: 260,
                        onPick: { id in store.filter = Self.filter(id); filtering = false }) { EmptyView() }
        }
    }

    private var filterRows: [PopoverListRow] {
        let pressing = store.needs.filter { $0.priority == .p0 || $0.priority == .p1 }.count
        return [PopoverListRow(id: "all", title: InboxFilter.all.label, detail: "\(store.needs.count)"),
                PopoverListRow(id: "late", title: InboxFilter.late.label, detail: "\(store.late)"),
                PopoverListRow(id: "pressing", title: InboxFilter.pressing.label, detail: "\(pressing)")]
            + store.projects.map { PopoverListRow(id: "project:\($0.project.name)", title: $0.project.name, detail: "\($0.count)") }
    }

    nonisolated static func filterID(_ filter: InboxFilter) -> String {
        switch filter {
        case .all: "all"
        case .late: "late"
        case .pressing: "pressing"
        case .project(let name): "project:\(name)"
        }
    }

    nonisolated static func filter(_ id: String) -> InboxFilter {
        switch id {
        case "late": .late
        case "pressing": .pressing
        case _ where id.hasPrefix("project:"): .project(String(id.dropFirst("project:".count)))
        default: .all
        }
    }

    // MARK: Body

    @ViewBuilder private var content: some View {
        if store.view == .changed {
            VStack(spacing: 0) {
                notices.padding(.horizontal, 14)
                feed
            }
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        notices
                        listBody
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                }
                .scrollIndicators(.automatic)
                .onChange(of: store.selected) { _, id in
                    if let id { withAnimation(Motion.select(reduceMotion)) { scroll.scrollTo(id) } }
                }
            }
        }
    }

    @ViewBuilder private var listBody: some View {
        if store.harness == .reading {
            skeletons
        } else if store.view == .needsYou, store.needs.isEmpty, live {
            zeroCard
        } else if store.sections.isEmpty {
            Text(emptyLine)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.top, 40)
        } else {
            ForEach(store.sections) { section in sectionView(section) }
        }
    }

    private var emptyLine: String {
        if !store.query.isEmpty { return "Nothing matches “\(store.query)”." }
        if store.filter != .all { return "Nothing matches this filter." }
        switch store.view {
        case .snoozed: return store.keepsMarks ? "Nothing is snoozed." : "Update the Harness to see what you snoozed."
        case .done: return store.keepsMarks ? "Nothing is marked done." : "Update the Harness to see what you marked done."
        case .needsYou: return "No question waits on this Mac."
        default: return "Nothing here."
        }
    }

    // MARK: Notices

    @ViewBuilder private var notices: some View {
        switch store.harness {
        case .offline:
            notice(Text("**The Harness is offline.** Its tickets, pull requests and setup come back when it answers. The questions from sessions on this Mac still show."),
                   ink: InspectorInk.removed, retry: BoardOfflineCard.reconnect)
        case .notSetUp:
            notice(Text("**No Harness is connected.** Tickets, pull requests and setup come from it. The questions from sessions on this Mac show here."),
                   ink: InspectorInk.approval, retry: nil)
        case .reading, .live:
            EmptyView()
        }
    }

    private func notice(_ words: Text, ink: Color, retry: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(ink).accessibilityHidden(true)
            words.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button("Try again", action: retry)
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(SettingsTheme.accent)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(ink.opacity(0.1), in: .rect(cornerRadius: 9, style: .continuous))
        .padding(.top, 10).padding(.bottom, 2)
    }

    // MARK: Groups

    private func sectionView(_ section: InboxSection) -> some View {
        let open = InboxItems.isOpen(section, toggled: store.toggled)
        let ink: Color = section.group == .questions ? InspectorInk.approval : section.faint ? .secondary : .primary
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.select(reduceMotion)) {
                    if store.toggled.contains(section.id) { store.toggled.remove(section.id) } else { store.toggled.insert(section.id) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 11)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .animation(Motion.select(reduceMotion), value: open)
                    Text(section.title)
                    Text("\(section.items.count)").fontWeight(.medium).foregroundStyle(.tertiary)
                    if let why = why(section) {
                        Text(why).font(.system(size: 11.5, weight: .regular)).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ink)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 4).padding(.top, 12).padding(.bottom, 6)
            if open {
                ForEach(section.items) { item in row(item) }
            }
        }
    }

    /// The marked lists have one section each, and `InboxSection` gives it no words.
    private func why(_ section: InboxSection) -> String? {
        if let why = section.why { return why }
        guard section.group == nil else { return nil }
        return store.view == .snoozed ? "each wakes at its time, or earlier when it changes" : "each comes back when it changes: a new gate, a new push"
    }

    @ViewBuilder private func row(_ item: InboxItem) -> some View {
        if let story = store.stories[item.id] {
            InboxRow(item: item, story: story, selected: store.selected == item.id, narrow: narrow,
                     onPick: { pick(item) },
                     onButton: { verb in pick(item); press(verb, item) },
                     onMenu: { store.keys.openMenu() })
                .id(item.id)
        }
    }

    private func pick(_ item: InboxItem) {
        store.selected = item.id
        store.keys.refocus()
    }

    // MARK: Zero

    private var zeroCard: some View {
        let doneToday = store.done.filter { $0.doneAt.map(Calendar.current.isDateInToday) == true }.count
        return VStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 22, weight: .bold)).foregroundStyle(InspectorInk.added)
                .frame(width: 54, height: 54).background(InspectorInk.state(.finished).opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            Text("Nothing needs you").font(.system(size: 16, weight: .semibold))
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(InboxStory.zeroLine(doneToday: doneToday, snoozed: store.snoozed, now: context.date))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                zeroLink(store.unseen > 0 ? "What changed · \(store.unseen)" : "What changed", .changed)
                zeroLink(store.snoozed.isEmpty ? "Snoozed" : "Snoozed · \(store.snoozed.count)", .snoozed)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 80)
    }

    private func zeroLink(_ title: String, _ view: InboxView) -> some View {
        Button(title) { store.show(view) }.buttonStyle(InspectorButtonStyle(tone: .grey, height: 24))
    }

    // MARK: The feed

    private var feed: some View {
        @Bindable var store = store
        return InboxFeedView(days: store.feedDays, counts: store.feedCounts, filter: $store.feedFilter, selected: store.selectedEntry,
                             seenAt: store.seenAt, now: Date(), reading: store.harness == .reading, keepsFeed: store.keepsFeed,
                             onPick: { entry in
                                 store.selectedEntry = entry.id
                                 store.keys.refocus()
                             },
                             onMarkSeen: { Task { await store.markFeedSeen() } })
    }

    // MARK: Skeletons

    /// Six static rows: nothing pulses, so Reduce Motion has nothing to stop.
    private var skeletons: some View {
        VStack(spacing: 16) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)).frame(width: 20, height: 20)
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 96, height: 10)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08))
                            .frame(width: geo.size.width * CGFloat(62 - i * 6) / 100, height: 10)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)).frame(width: 40, height: 10)
                }
                .frame(height: 20)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading the Harness")
    }

    // MARK: Toast

    private func toastView(_ toast: InboxToast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(InspectorInk.state(.finished))
            Text("\(toast.verb): **\(toast.label)**").lineLimit(1)
            // ⌘Z is the key registry's: the button names it and takes no shortcut of its own.
            Button { store.undo() } label: {
                HStack(spacing: 4) { Text("Undo"); Text(InboxListKeys.keys(.undo)).opacity(0.7) }
            }
            .buttonStyle(InspectorButtonStyle(tone: .grey, height: 24, size: 11.5, ink: InspectorInk.terminalText))
        }
        .font(.system(size: 12))
        .foregroundStyle(InspectorInk.terminalText)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(InspectorInk.terminal, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 11, y: 8)
        // A toast is gone after 6 s; a new one has a new id and starts its own wait.
        .task(id: toast.id) {
            do {
                try await Task.sleep(for: .seconds(6))
                store.dropToast(toast.id)
            } catch {}
        }
    }

    // MARK: Keys

    private var acts: InboxActs { InboxActs(verbs: store.verbs, keys: store.keys) }

    private var keySource: KeySource {
        KeySource([listPart, gatePart], commands: .init(run: { command in
            if case .filter(let text) = command {
                store.query = text
                return nil
            }
            return PaletteProblem("That isn't the Inbox's: open it from its own view")
        }, ask: { _ in .failure(PaletteProblem("That isn't the Inbox's: open it from its own view")) }))
    }

    /// Built by hand, not with `.surface`: its rows are `InboxListKeys.live`, so a key hidden here stays free for the ticket's own.
    private var listPart: KeySource.Part {
        KeySource.Part(rows: { part in InboxListKeys.live(listFacts(), part: part).map(relaxed) },
                       run: { id, stroke in
                           if let action = InboxListKeys.action(of: id, part: id.part) { perform(action, stroke) }
                       },
                       prompt: { id in InboxListKeys.action(of: id, part: id.part).flatMap(listPrompt) })
    }

    /// The ticket's keys: the part is always there so its place in the list never moves, and it has rows only while a ticket is picked.
    private var gatePart: KeySource.Part {
        KeySource.Part(rows: { part in pickKind(store.pick) == .ticket ? TicketGateKeys.rows(ticketFacts(), part: part) : [] },
                       run: { id, _ in
                           if let action = TicketGateKeys.action(of: id, part: id.part) { runGate(action) }
                       },
                       prompt: { id in TicketGateKeys.action(of: id, part: id.part).flatMap(gatePrompt) })
    }

    private func pickKind(_ item: InboxItem?) -> InboxListKeys.Facts.Pick {
        guard let item else { return .none }
        if item.isLocal { return .local }
        if item.snoozedUntil != nil || item.doneAt != nil { return .marked }
        return item.machine?.kind == .ticket ? .ticket : .machine
    }

    private func listFacts() -> InboxListKeys.Facts {
        var facts = InboxListKeys.Facts()
        let item = store.pick
        facts.pick = pickKind(item)
        facts.inFeed = store.view == .changed
        facts.hasRows = facts.inFeed ? !store.feedEntries.isEmpty : !store.order.isEmpty
        facts.hasUnseen = store.unseen > 0
        facts.canUndo = store.canUndo
        if case .offline(let why) = store.harness { facts.offline = why }
        if store.view == .needsYou || store.view == .group(.approve) {
            let count = togetherCount
            facts.together = count >= 2 ? count : 0
        }
        guard let item else { return facts }
        let verbFacts = store.verbFacts(item)
        if let verb = InboxVerbs.first(item, verbFacts) {
            facts.first = Self.words(verb)
            facts.firstOff = InboxVerbs.off(verb, item, verbFacts)
        }
        facts.approval = item.kind == .approval
        facts.snoozed = item.snoozedUntil != nil
        if let q = item.entry?.question, q.answerable {
            facts.options = min(4, InboxQueue.options(q).count + (q.allowsFreeText ? 1 : 0))
        }
        if facts.pick == .ticket {
            let ticket = ticketFacts()
            facts.excuses = ticket.state(["awaiting_approval"])
            facts.skipsRules = ticket.state(["reviewing_memory"])
        }
        return facts
    }

    /// "Allow once", "Review in Git": as the registry's words, the verb's title in lower case and without its "…".
    nonisolated static func words(_ verb: InboxVerb) -> String {
        let title = verb.title.replacingOccurrences(of: "…", with: "")
        return title.prefix(1).lowercased() + title.dropFirst()
    }

    private func ticketFacts() -> TicketKeyFacts {
        let item = store.pick
        let task = board.task(item?.taskId)
        var facts = TicketKeyFacts.of(task, ticket: store.verbs?.ticket(item?.taskId), detail: nil, board: board.board, runs: runs, onBoard: false)
        facts.inInbox = true
        return facts
    }

    /// A key with a risk must have a question to ask, or the registry refuses it. The first verb of many items runs at once
    /// (Allow once, Review in Git), and the plan's Excuse opens the ticket's page: those keys lose their risk.
    private func relaxed(_ row: KeyRow) -> KeyRow {
        guard row.risk != .none, let action = InboxListKeys.action(of: row.id, part: row.id.part), action == .first || action == .excuse,
              listPrompt(action) == nil else { return row }
        return KeyRow(id: row.id, keycap: row.keycap, sequences: row.sequences, label: row.label, group: row.group, weight: row.weight,
                      command: row.command, risk: .none, symbol: row.symbol, word: row.word, availability: row.availability)
    }

    private func listPrompt(_ action: InboxListKeys.Action) -> KeyPrompt? {
        guard let item = store.pick else { return nil }
        switch action {
        case .first:
            guard let verb = InboxVerbs.first(item, store.verbFacts(item)), !verb.isMark else { return nil }
            return acts.prompt(verb, item)
        case .deny: return acts.prompt(.deny, item)
        case .snooze: return store.snoozePrompt(item, now: Date())
        case .together: return store.togetherPrompt()
        case .skipRules: return gatePrompt(.skipRules)
        default: return nil
        }
    }

    private func gatePrompt(_ action: TicketGateKeys.Action) -> KeyPrompt? {
        guard let verbs = store.verbs, let ticket = verbs.ticket(store.pick?.taskId) else { return nil }
        return verbs.prompt(action, ticket)
    }

    private func perform(_ action: InboxListKeys.Action, _ stroke: KeyStroke) {
        let item = store.pick
        switch action {
        case .open: if let item { run(.open, item) }
        case .first: if let item, let verb = InboxVerbs.first(item, store.verbFacts(item)) { press(verb, item) }
        case .session: if let item { run(.openSession, item) }
        case .option: if let item, let n = stroke.digit { acts.pick(n, item) }
        case .done: if let item { store.done(item) }
        case .wake: if let item { store.wake(item) }
        case .undo: store.undo()
        // The criteria are excused on the ticket's page, where the plan's rows are.
        case .excuse: if let id = item?.taskId { nav.showPage(id) }
        case .up: move(-1)
        case .down: move(1)
        case .top: move(to: .first)
        case .bottom: move(to: .last)
        case .previousView: store.show(InboxView.step(from: store.view, by: -1))
        case .nextView: store.show(InboxView.step(from: store.view, by: 1))
        case .view:
            if let digit = stroke.digit, InboxListKeys.views.indices.contains(digit - 1) { store.show(InboxListKeys.views[digit - 1]) }
        case .find: onSearch()
        case .filter: if canFilter { filtering = true }
        case .markSeen: Task { await store.markFeedSeen() }
        case .close:
            store.selectedEntry = nil
            store.selected = nil
        // Asked first: their questions act.
        case .deny, .snooze, .together, .skipRules: break
        }
    }

    private enum Edge { case first, last }

    /// The rows j and k walk; in What changed, the feed's entries.
    private func move(_ by: Int) {
        if store.view == .changed {
            store.selectedEntry = Self.stepped(store.feedEntries.map(\.id), from: store.selectedEntry, by: by)
        } else {
            store.selected = Self.stepped(store.order, from: store.selected, by: by)
        }
    }

    private func move(to edge: Edge) {
        if store.view == .changed {
            let ids = store.feedEntries.map(\.id)
            store.selectedEntry = edge == .first ? ids.first : ids.last
        } else {
            store.selected = edge == .first ? store.order.first : store.order.last
        }
    }

    /// One step along `ids`, stopping at the ends; the first or last with nothing picked.
    nonisolated static func stepped(_ ids: [String], from id: String?, by: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let id, let at = ids.firstIndex(of: id) else { return by > 0 ? ids.first : ids.last }
        return ids[min(max(at + by, 0), ids.count - 1)]
    }

    /// A verb of a row's button or of the first-verb key. The marks are the store's; the rest is `InboxActs`'.
    private func press(_ verb: InboxVerb, _ item: InboxItem) {
        switch verb {
        case .snooze: store.keys.ask(store.snoozePrompt(item, now: Date()))
        case .done: store.done(item)
        case .wake: store.wake(item)
        case .undo:
            // The row's Undo takes back its own item, not the last one marked.
            guard let marked = item.machine else { return }
            let acts = acts, board = board
            Task {
                if let why = await acts.machine.mark(marked, .done(false)) { board.refuse(why) }
            }
        default: run(verb, item)
        }
    }

    private func run(_ verb: InboxVerb, _ item: InboxItem) {
        if let why = acts.run(verb, item) { board.refuse(why) }
    }

    /// A ticket's key runs as the board's does: its page for a gate to open and for its questions, Git for its pull request, its session
    /// or its page for the run, else the verbs.
    private func runGate(_ action: TicketGateKeys.Action) {
        guard let verbs = store.verbs, let id = store.pick?.taskId, let task = board.task(id), let ticket = verbs.ticket(id) else { return }
        switch action {
        case .openGate, .openExcuse, .answer: nav.showPage(task.id)
        case .pull: if let pr = task.pullRequest { nav.open(pullRequest: pr.url) }
        case .run:
            if let live = runs.liveSession(for: task) { nav.show(session: live.id.uuidString) } else { nav.showPage(task.id) }
        case .startHere: runs.startHere(task.id)
        default: verbs.run(action, ticket)
        }
    }
}
