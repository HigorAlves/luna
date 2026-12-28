import LunaDesign
import LunaMachine
import SwiftUI
import BuddyEngine

/// What a session proposes for tickets through the machine's own tools (Labs: Session tools): one card a set, every
/// text whole, a tick a row, one click (docs/design/plan/session-changes.html). A coordinator's chat shows its
/// threads' too. No key applies one.
struct ChangeCards: View {
    @Environment(BoardNavigator.self) private var navigator
    let session: AgentSession
    var store: AgentSessionStore = .shared
    var desk: ChangeDesk = .shared

    var body: some View {
        ForEach(desk.cards(of: session.id)) { ChangeCard(set: $0, desk: desk) }
        if session.leads {
            ForEach(ThreadReports.threads(of: session.id, in: store.sessions)) { thread in
                ForEach(desk.cards(of: thread.id)) { set in
                    ChangeCard(set: set, relayedFrom: thread.title, desk: desk) { navigator.show(session: thread.id.uuidString) }
                }
            }
        }
    }
}

/// One set. A terminal's is drawn in the Inbox's side panel, as Luna has no thread for it.
struct ChangeCard: View {
    let set: ChangeSet
    var relayedFrom: String? = nil
    var desk: ChangeDesk = .shared
    /// As once it could be read: for a snapshot, which runs no task.
    var startsRead = false
    var openThread: () -> Void = {}
    /// Rows the user unticked.
    @State private var left: Set<String> = []
    /// Its first moment passed (`ChangeDesk.isReady`).
    @State private var isRead = false
    /// Fields whose text from before shows.
    @State private var unfolded: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ticked: Set<String> { self.set.tickable.subtracting(left) }
    private var isApplying: Bool { desk.isApplying(set) }
    /// Something is left to say to it.
    private var isOpen: Bool { self.set.state == .open || set.state == .partial }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let relayedFrom {
                HStack(spacing: 6) {
                    Text(ProposalCard.relayHead(relayedFrom)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open thread", action: openThread).buttonStyle(InspectorButtonStyle(tone: .plain))
                }
            }
            head
            if !set.why.isEmpty { small(set.why, size: 11.5).textSelection(.enabled) }
            ForEach(set.rows) { row in
                Rectangle().fill(WindowChrome.hairline).frame(height: 1)
                self.row(row)
            }
            if isOpen || isApplying { foot }
            if let why = desk.refusals[set.id] { failure(why) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(WindowChrome.raised, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(isOpen && !isApplying ? Color(hex: BotState.approval.hex).opacity(0.5) : Color.primary.opacity(0.08)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(set.title + (set.replaces == nil ? "" : ", revised"))
        .task(id: "\(set.id) \(set.hash)") {
            left = []
            isRead = false
            desk.shown(set.id)
            try? await Task.sleep(for: .seconds(ChangeDesk.readFor + 0.05))
            if !Task.isCancelled { isRead = true }
        }
    }

    private var head: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(set.title, systemImage: "ticket").font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if set.replaces != nil { tag("Revised") }
            if set.from.kind == .terminal { tag("Terminal · \(set.from.label)") }
            Spacer(minLength: 8)
            if !isOpen, !isApplying {
                Button { desk.putAway(set.id) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(InspectorButtonStyle(tone: .plain)).help("Put it away").accessibilityLabel("Put it away")
            }
        }
    }

    // MARK: - A row

    private func row(_ row: ChangeSet.Row) -> some View {
        let line = ChangeWords.line(row, in: set), can = set.tickable.contains(row.id) && !isApplying
        let on = set.tickable.contains(row.id) ? !left.contains(row.id) : row.state != .skipped
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                if left.contains(row.id) { left.remove(row.id) } else { left.insert(row.id) }
            } label: { FilterCheckbox(on: on) }
                .buttonStyle(.plain).disabled(!can).opacity(can ? 1 : 0.4)
                .accessibilityLabel([line.head, line.from, line.to].compactMap { $0 }.joined(separator: ", ")).accessibilityValue(on ? "ticked" : "not ticked")
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Image(systemName: line.symbol).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                headline(line)
                if let meta = line.meta, !meta.isEmpty { small(meta) }
                texts(row)
                result(row)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .opacity(on ? 1 : 0.55)
    }

    private func headline(_ line: ChangeWords.Line) -> some View {
        let from = line.from.map { Text("\($0) →").fontWeight(.regular).foregroundStyle(.secondary) }
        let words = switch (from, line.to) {
        case (let from?, let to?): Text("\(Text(verbatim: line.head)) \(from) \(Text(verbatim: to))")
        case (nil, let to?): Text(verbatim: "\(line.head) → \(to)")
        default: Text(verbatim: line.head)
        }
        return words.font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    /// Everything of it that goes out, whole.
    @ViewBuilder
    private func texts(_ row: ChangeSet.Row) -> some View {
        switch row.what {
        case .edit(_, let edit):
            ForEach(edit.fields, id: \.field) { field($0, of: row.id) }
            if let losses = ChangeWords.losses(edit) { warning(losses) }
        case .create(let new):
            if !new.description.isEmpty || !new.criteria.isEmpty {
                tile {
                    if !new.description.isEmpty { plain(new.description) }
                    criteria(new.criteria)
                }
            }
            own(new.issue?.fields ?? [:])
        case .comment(_, let text, let listsNew):
            tile { plain(text) }
            if listsNew { small("Then the list of the new tickets").padding(.top, 2) }
        case .move(_, _, _, let fields): own(fields)
        case .answer(_, let answers):
            ForEach(Array(answers.enumerated()), id: \.offset) { _, answer in
                tile {
                    name(answer.question)
                    plain(answer.answer)
                }
            }
        case .sendBack(_, let note): tile { plain(note) }
        case .approvePlan(_, let plan):
            if !plan.brief.isEmpty { tile { plain(plan.brief) } }
            warning("The build starts")
        case .handOff(_, let hand): handOff(hand)
        case .openPull(let new):
            tile {
                Text(verbatim: new.title).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if !new.body.isEmpty { plain(new.body) }
            }
        case .pullComment(_, let text, _): tile { plain(text) }
        case .pullReply(_, let thread, let text, _):
            tile { plain(text) }
            if let last = thread.last {
                small("Answers \(last.author):").padding(.top, 2)
                tile { plain(last.body).foregroundStyle(.secondary) }
            }
        case .archive, .unreadable: EmptyView()
        }
    }

    /// The ticket as the Harness's stages get it: all of it, with what a session wrote marked.
    @ViewBuilder
    private func handOff(_ hand: ChangeSet.HandOff) -> some View {
        tile {
            Text(verbatim: hand.title).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            changed(hand, .title)
            plain(hand.description.isEmpty ? "No description" : hand.description)
            changed(hand, .description)
            if hand.criteria.isEmpty { small("No criteria") } else { criteria(hand.criteria) }
            changed(hand, .criteria)
        }
        if let branch = hand.branch { small("Branch: \(branch)").textSelection(.enabled).padding(.top, 2) }
        if let note = hand.note { tile { name("Note"); plain(note) } }
        warning("The Harness starts on it, and this session no longer holds it")
    }

    @ViewBuilder
    private func changed(_ hand: ChangeSet.HandOff, _ field: ChangeSet.HandOff.Changed.Name) -> some View {
        if let change = ChangeWords.changed(hand, field) {
            warning(change.words)
            if let before = change.before { plain(before).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private func field(_ field: ChangeSet.Edit.Field, of row: String) -> some View {
        tile {
            name(field.field.rawValue.capitalized)
            value(field.after, lists: field.field == .criteria)
        }
        switch field.field {
        case .title, .priority, .labels:
            small("was: \(Self.flat(field.before) ?? "nothing")").textSelection(.enabled).padding(.top, 2)
        case .description, .criteria:
            let key = "\(row) \(field.field.rawValue)", shows = unfolded.contains(key)
            Button(shows ? "Hide what it was" : "Show what it was") {
                withAnimation(Motion.press(reduceMotion)) { if shows { unfolded.remove(key) } else { unfolded.insert(key) } }
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(SettingsTheme.accent).padding(.top, 2)
            if shows { tile { value(field.before, lists: field.field == .criteria).foregroundStyle(.secondary) } }
        }
    }

    @ViewBuilder
    private func value(_ text: ChangeSet.Text?, lists: Bool) -> some View {
        if lists, case .list(let all) = text, !all.isEmpty { criteria(all) } else { plain(Self.flat(text) ?? "Nothing") }
    }

    /// Nil: there is nothing.
    nonisolated static func flat(_ text: ChangeSet.Text?) -> String? {
        switch text {
        case .text(let words) where !words.isEmpty: words
        case .list(let all) where !all.isEmpty: all.joined(separator: ", ")
        default: nil
        }
    }

    @ViewBuilder
    private func own(_ fields: [String: WireValue]) -> some View {
        ForEach(ChangeWords.fields(fields), id: \.self) { small($0).textSelection(.enabled).padding(.top, 2) }
    }

    @ViewBuilder
    private func result(_ row: ChangeSet.Row) -> some View {
        switch ChangeWords.result(row) {
        case .going(let words): Label(words, systemImage: "ellipsis").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 2)
        case .done(let words, let page):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(words, systemImage: "checkmark").font(.system(size: 11.5, weight: .medium)).foregroundStyle(InspectorInk.added).fixedSize(horizontal: false, vertical: true)
                if let page {
                    Link(destination: page) { Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)) }
                        .help(page.absoluteString).accessibilityLabel(ChangeWords.open(page))
                }
            }
            .padding(.top, 2)
        case .failed(let why): failure(why).padding(.top, 2)
        case .quiet(let words): Text(words).font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 2)
        case nil: EmptyView()
        }
    }

    // MARK: - The foot

    private var foot: some View {
        let blocked = isApplying ? nil : ChangeWords.blocked(set, ticked: ticked)
        let going = set.rows.filter { isApplying ? $0.state != .skipped : ticked.contains($0.id) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button(ChangeWords.button(going, retry: set.state == .partial)) {
                    let shown = set, rows = ticked
                    Task { await desk.apply(shown.id, shown: shown, rows: rows) }
                }
                .buttonStyle(InspectorButtonStyle(tone: .primary))
                .disabled(isApplying || blocked != nil || !(isRead || startsRead))
                Button(set.state == .partial ? "Leave it there" : "Not now") { Task { await desk.dismiss(set.id) } }
                    .buttonStyle(InspectorButtonStyle(tone: .grey)).disabled(isApplying)
            }
            small(blocked ?? ChangeWords.foot(set))
        }
        .padding(.top, 2)
    }

    // MARK: - Parts

    private func small(_ words: String, size: CGFloat = 11) -> some View {
        Text(verbatim: words).font(.system(size: size)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func plain(_ words: String) -> some View {
        Text(verbatim: words).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }

    private func name(_ words: String) -> some View {
        Text(verbatim: words).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func criteria(_ all: [String]) -> some View {
        ForEach(Array(all.enumerated()), id: \.offset) { _, words in
            Label { Text(verbatim: words) } icon: { Image(systemName: "circle") }.font(.system(size: 11.5)).labelStyle(ProposalCard.CriterionStyle())
        }
    }

    private func tile(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) { content() }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(SettingsTheme.tile, in: .rect(cornerRadius: 8, style: .continuous))
            .padding(.top, 4)
    }

    private func tag(_ words: String) -> some View {
        Text(verbatim: words).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 4, style: .continuous))
    }

    private func warning(_ words: String) -> some View {
        Text(verbatim: words).font(.system(size: 11, weight: .semibold)).foregroundStyle(InspectorInk.approval).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
    }

    private func failure(_ why: String) -> some View {
        Label { Text(verbatim: why) } icon: { Image(systemName: "exclamationmark.triangle") }
            .font(.system(size: 11)).foregroundStyle(InspectorInk.removed).fixedSize(horizontal: false, vertical: true)
    }
}
