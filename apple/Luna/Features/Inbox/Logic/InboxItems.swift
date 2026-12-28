import Foundation
import LunaMachine

// MARK: - InboxItems
// The window's Inbox, pure: the notch's queue (and, in Snoozed and Done, what the
// machine holds back) goes in; each item's kind, its group, the sections of a
// view and the keys' views come out. The window, the badge and the notch count
// the same entries.

/// What an item is: the row's tile, the side panel's eyebrow, its group (the study's `KIND`).
enum InboxKind: String, CaseIterable, Sendable {
    case question, approval, waiting, step
    case plan, check, design, setup, ship, memory
    case answers, proposal, draft
    case failed
    case pr
    case quiet, paused, session
    case base, mcp, budget, jira, other

    var label: String {
        switch self {
        case .question: "Question"
        case .approval: "Command to allow"
        case .waiting: "Session waits"
        case .step: "Your step"
        case .plan: "Plan to approve"
        case .check: "Test check to approve"
        case .design: "Design to sign off"
        case .setup: "Setup to approve"
        case .ship: "Ready to ship"
        case .memory: "Rules to keep"
        case .answers: "Questions before the plan"
        case .proposal: "Proposal"
        case .draft: "Draft"
        case .failed: "Failed run"
        case .pr: "Pull request"
        case .quiet: "Gone quiet"
        case .paused: "Paused"
        case .session: "Quiet session"
        case .base: "Sandbox image"
        case .mcp: "MCP login"
        case .budget: "Budget spent"
        case .jira: "Jira transition"
        case .other: "Waits"
        }
    }

    var symbol: String {
        switch self {
        case .question: "bubble.left"
        case .approval: "shield"
        case .waiting: "hand.raised"
        case .step: "person.crop.circle.badge.checkmark"
        case .plan, .check, .design, .setup, .memory: "checkmark.seal"
        case .ship: "shippingbox"
        case .answers: "text.bubble"
        case .proposal: "tray.and.arrow.up"
        case .draft: "doc.text"
        case .failed: "exclamationmark.triangle"
        case .pr: "arrow.triangle.pull"
        case .quiet: "waveform.path.ecg"
        case .paused: "pause.circle"
        case .session: "zzz"
        case .base: "server.rack"
        case .mcp: "key"
        case .budget: "dollarsign.circle"
        case .jira: "link"
        case .other: "tray"
        }
    }

    /// The tile's wash.
    enum Tone: Sendable { case question, approval, good, bad, idle, accent }

    var tone: Tone {
        switch self {
        case .question: .question
        case .approval: .approval
        case .ship: .good
        case .failed: .bad
        case .quiet, .paused, .session: .idle
        default: .accent
        }
    }

    var group: InboxGroup {
        switch self {
        case .question, .approval, .waiting, .step: .questions
        case .plan, .check, .design, .setup, .ship, .memory: .approve
        case .answers, .proposal, .draft: .review
        case .failed: .failed
        case .pr: .pulls
        case .quiet, .paused, .session: .quiet
        case .base, .mcp, .budget, .jira, .other: .setup
        }
    }

    /// A ticket's gate by its state, else by `split`.
    nonisolated static func ticket(split: MachineInbox.Split, state: String?) -> InboxKind {
        switch state {
        case "awaiting_approval": return .plan
        case "awaiting_test_check": return .check
        case "awaiting_design": return .design
        case "awaiting_setup": return .setup
        case "awaiting_ship": return .ship
        case "awaiting_answers": return .answers
        case "reviewing_memory": return .memory
        case "escalated": return .failed
        case "paused_rate_limit": return .paused
        default: break
        }
        return switch split {
        case .approve: .plan
        case .review: .answers
        case .failed: .failed
        case .stale: .quiet
        case .pr, .machine, .unknown: .other
        }
    }

    nonisolated static func of(_ e: InboxQueue.Entry, state: String?) -> InboxKind {
        if let item = e.machine { return of(item, state: state) }
        return switch e.kind {
        case .approval: .approval
        case .question: .question
        case .waiting: .waiting
        case .step: .step
        case .quiet: .session
        case .proposal: .proposal
        case .review, .checks, .pull: .pr
        case .plan: .plan
        case .ship: .ship
        case .failed: .failed
        case .stale: .quiet
        case .machine: .other
        }
    }

    nonisolated static func of(_ item: MachineInbox.Item, state: String?) -> InboxKind {
        switch item.kind {
        case .ticket: ticket(split: item.split, state: state)
        case .pr: .pr
        case .ticketDraft, .complianceDraft: .draft
        case .base: .base
        case .mcp: .mcp
        case .budget: .budget
        case .jira: .jira
        case .changes: .proposal
        case .unknown: .other
        }
    }
}

/// A group of the list and the sidebar, in the study's order.
enum InboxGroup: String, CaseIterable, Hashable, Sendable {
    case questions, approve, review, failed, pulls, quiet, setup

    var label: String {
        switch self {
        case .questions: "Questions"
        case .approve: "Approve"
        case .review: "Review"
        case .failed: "Failed"
        case .pulls: "Pull requests"
        case .quiet: "Gone quiet"
        case .setup: "Setup"
        }
    }

    var symbol: String {
        switch self {
        case .questions: "bubble.left.and.bubble.right"
        case .approve: "checkmark.seal"
        case .review: "eye"
        case .failed: "xmark.circle"
        case .pulls: "arrow.triangle.pull"
        case .quiet: "hourglass"
        case .setup: "server.rack"
        }
    }

    /// After the count, faint.
    var why: String? {
        switch self {
        case .questions: "sessions wait for your answer"
        case .pulls: "the four reasons that ask for you"
        case .quiet: "no event for 20 minutes"
        case .setup: "a key, a login or an image"
        case .approve, .review, .failed: nil
        }
    }

    /// Gone quiet waits on something else: its header is faint.
    var faint: Bool { self == .quiet }
}

/// The sidebar's pick.
enum InboxView: Hashable, Sendable {
    case needsYou, changed, snoozed, done
    case group(InboxGroup)
    case project(String)

    var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .changed: "What changed"
        case .snoozed: "Snoozed"
        case .done: "Done"
        case .group(let g): g.label
        case .project(let name): name
        }
    }

    /// 1 to 9 in the sidebar's order.
    nonisolated static let digits: [InboxView] = [.needsYou, .changed, .snoozed, .done,
                                                  .group(.questions), .group(.approve), .group(.review), .group(.failed), .group(.pulls)]

    /// h and l.
    nonisolated static let cycle: [InboxView] = [.needsYou, .changed, .snoozed, .done] + InboxGroup.allCases.map(InboxView.group)

    nonisolated static func step(from view: InboxView, by delta: Int) -> InboxView {
        let n = cycle.count
        let at = cycle.firstIndex(of: view) ?? 0
        return cycle[((at + delta) % n + n) % n]
    }
}

/// The band's Filter: one choice.
enum InboxFilter: Hashable, Sendable {
    case all, late, pressing, project(String)

    var label: String {
        switch self {
        case .all: "Everything"
        case .late: "Late only"
        case .pressing: "P0 and P1"
        case .project(let name): name
        }
    }
}

struct InboxProject: Hashable, Sendable {
    let name: String
    /// Six hex digits.
    let hex: String
}

/// One thing the window's Inbox lists: an entry of the notch's queue or, in Snoozed and Done, an item held back.
/// Not `Inbox.Item`, the board's.
struct InboxItem: Identifiable, Equatable {
    enum Source: Equatable {
        case entry(InboxQueue.Entry)
        /// Snoozed or done on the machine (`GET /inbox?state=`).
        case marked(MachineInbox.Item)
        /// Held back on this Mac, until then.
        case heldHere(InboxQueue.Entry, until: Date)
    }
    let source: Source
    let kind: InboxKind
    /// Since when it waits.
    let since: Date
    var taskId: UUID? = nil
    var project: InboxProject? = nil
    var priority: MachinePriority? = nil
    var overdue = false
    /// Not looked at: the machine's `seenAt` is nil; a request of this Mac until it was picked once.
    var unseen = false
    /// Its words in one lower-case string, for the search.
    var haystack = ""

    /// The entry's id; "marked-<key>" for one marked on the machine.
    var id: String {
        switch source {
        case .entry(let e), .heldHere(let e, _): e.id
        case .marked(let m): "marked-\(m.key)"
        }
    }

    var entry: InboxQueue.Entry? {
        switch source {
        case .entry(let e), .heldHere(let e, _): e
        case .marked: nil
        }
    }

    var machine: MachineInbox.Item? {
        switch source {
        case .entry(let e), .heldHere(let e, _): e.machine
        case .marked(let m): m
        }
    }

    var group: InboxGroup { kind.group }

    /// A request of this Mac: it blocks an agent, it is answered and never marked done.
    var isLocal: Bool { entry?.kind.blocksAnAgent == true }

    var snoozedUntil: Date? {
        switch source {
        case .entry: nil
        case .marked(let m): m.snoozedUntil
        case .heldHere(_, let until): until
        }
    }

    var doneAt: Date? {
        if case .marked(let m) = source { return m.doneAt }
        return nil
    }
}

/// What the board and this window know beside the queue.
struct InboxItemFacts {
    var board = Board()
    /// Each ticket's state, by the machine's id (`MachineInbox.Item.taskId`).
    var states: [String: String] = [:]
    /// The requests of this Mac picked once in this window.
    var seenHere: Set<String> = []
    /// For the words the search reads (`InboxQueue.meta`).
    var now = Date()
}

/// A group of a view's list.
struct InboxSection: Identifiable, Equatable {
    /// Nil for Snoozed and Done, one section each.
    let group: InboxGroup?
    let title: String
    let why: String?
    let items: [InboxItem]
    let faint: Bool
    var id: String { group?.rawValue ?? title }
}

enum InboxItems {
    // MARK: - Items

    nonisolated static func item(_ e: InboxQueue.Entry, facts: InboxItemFacts) -> InboxItem {
        make(.entry(e), e, facts: facts)
    }

    nonisolated static func heldHere(_ e: InboxQueue.Entry, until: Date, facts: InboxItemFacts) -> InboxItem {
        make(.heldHere(e, until: until), e, facts: facts)
    }

    nonisolated static func marked(_ m: MachineInbox.Item, facts: InboxItemFacts) -> InboxItem {
        let taskId = m.taskId.flatMap(UUID.init(uuidString:))
        var item = InboxItem(source: .marked(m), kind: .of(m, state: m.taskId.flatMap { facts.states[$0] }), since: m.since ?? .distantPast)
        item.taskId = taskId
        item.project = project(task: taskId, pr: nil, asker: nil, facts: facts)
        item.priority = m.priority
        item.overdue = m.overdue
        item.unseen = m.seenAt == nil
        item.haystack = [m.title, m.why].joined(separator: " ").lowercased()
        return item
    }

    private nonisolated static func make(_ source: InboxItem.Source, _ e: InboxQueue.Entry, facts: InboxItemFacts) -> InboxItem {
        let machineTask = e.machine?.taskId
        let taskId = e.item?.taskId ?? machineTask.flatMap(UUID.init(uuidString:))
        let key = machineTask ?? e.item?.taskId.uuidString.lowercased()
        var item = InboxItem(source: source, kind: .of(e, state: key.flatMap { facts.states[$0] }), since: e.since)
        item.taskId = taskId
        item.project = project(task: taskId, pr: e.pr, asker: e.asker?.project, facts: facts)
        item.priority = e.machine?.priority
        item.overdue = e.machine?.overdue ?? false
        if let m = e.machine {
            item.unseen = m.seenAt == nil
        } else if e.kind.blocksAnAgent {
            item.unseen = !facts.seenHere.contains(e.id)
        }
        let words = [InboxQueue.title(e), InboxQueue.line(e), InboxQueue.who(e), InboxQueue.meta(e, now: facts.now), e.machine?.title, e.machine?.why]
        item.haystack = words.compactMap { $0 }.joined(separator: " ").lowercased()
        return item
    }

    /// The board's project of the ticket, else the pull request's repository, else the asker's project.
    private nonisolated static func project(task: UUID?, pr: GitHubPullRequest?, asker: String?, facts: InboxItemFacts) -> InboxProject? {
        func hex(_ s: String) -> String { String(s.drop { $0 == "#" }) }
        if let task, let id = facts.board.tasks.first(where: { $0.id == task })?.projectId, let p = facts.board.project(id) {
            return InboxProject(name: p.name, hex: hex(BoardPalette.hex(p.hue)))
        }
        if let pr {
            return InboxProject(name: GitInbox.shortName(pr.repository), hex: hex(GitInbox.colorHex(pr.repository, projects: facts.board.projects)))
        }
        if let asker, !asker.isEmpty {
            return InboxProject(name: asker, hex: hex(GitInbox.colorHex(asker, projects: facts.board.projects)))
        }
        return nil
    }

    // MARK: - Order

    /// Late first, then P0 to P3 (none last), then oldest; requests of this Mac keep their arrival order, before the rest.
    nonisolated static func sorted(_ items: [InboxItem]) -> [InboxItem] {
        func rank(_ p: MachinePriority?) -> Int {
            switch p {
            case .p0: 0
            case .p1: 1
            case .p2: 2
            case .p3: 3
            case .unknown, nil: 4
            }
        }
        let rest = items.enumerated().filter { !$0.element.isLocal }.sorted { a, b in
            if a.element.overdue != b.element.overdue { return a.element.overdue }
            if rank(a.element.priority) != rank(b.element.priority) { return rank(a.element.priority) < rank(b.element.priority) }
            if a.element.since != b.element.since { return a.element.since < b.element.since }
            return a.offset < b.offset
        }.map(\.element)
        return items.filter(\.isLocal) + rest
    }

    nonisolated static func matches(_ item: InboxItem, query: String, filter: InboxFilter) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.isEmpty || item.haystack.contains(q) else { return false }
        return switch filter {
        case .all: true
        case .late: item.overdue
        case .pressing: item.priority == .p0 || item.priority == .p1
        case .project(let name): item.project?.name == name
        }
    }

    // MARK: - Sections

    /// The sections a view shows after the search and the Filter, an empty one left out.
    nonisolated static func sections(needs: [InboxItem], snoozed: [InboxItem], done: [InboxItem], view: InboxView, query: String,
                                     filter: InboxFilter) -> [InboxSection] {
        func kept(_ items: [InboxItem]) -> [InboxItem] { items.filter { matches($0, query: query, filter: filter) } }
        func groups(_ items: [InboxItem], only: InboxGroup? = nil) -> [InboxSection] {
            (only.map { [$0] } ?? InboxGroup.allCases).compactMap { g in
                let rows = sorted(items.filter { $0.group == g })
                return rows.isEmpty ? nil : InboxSection(group: g, title: g.label, why: g.why, items: rows, faint: g.faint)
            }
        }
        func single(_ title: String, _ items: [InboxItem]) -> [InboxSection] {
            items.isEmpty ? [] : [InboxSection(group: nil, title: title, why: nil, items: items, faint: false)]
        }
        switch view {
        case .needsYou: return groups(kept(needs))
        case .group(let g): return groups(kept(needs), only: g)
        case .project(let name): return groups(kept(needs).filter { $0.project?.name == name })
        case .snoozed:
            let rows = kept(snoozed).sorted { ($0.snoozedUntil ?? .distantFuture) < ($1.snoozedUntil ?? .distantFuture) }
            return single("Snoozed", rows)
        case .done:
            let rows = kept(done).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
            return single("Done", rows)
        case .changed: return []
        }
    }

    /// Every section starts open; a toggle folds it.
    nonisolated static func isOpen(_ s: InboxSection, toggled: Set<String>) -> Bool {
        !toggled.contains(s.id)
    }

    /// The rows j and k walk: every open section's, top to bottom.
    nonisolated static func order(_ sections: [InboxSection], toggled: Set<String>) -> [String] {
        sections.filter { isOpen($0, toggled: toggled) }.flatMap { $0.items.map(\.id) }
    }

    nonisolated static func counts(_ items: [InboxItem]) -> [InboxGroup: Int] {
        var out = Dictionary(uniqueKeysWithValues: InboxGroup.allCases.map { ($0, 0) })
        for item in items { out[item.group, default: 0] += 1 }
        return out
    }

    /// The sidebar's projects: each with how many of `items` it holds, most first, then by name.
    nonisolated static func projects(_ items: [InboxItem]) -> [(project: InboxProject, count: Int)] {
        var held: [String: (project: InboxProject, count: Int)] = [:]
        for p in items.compactMap(\.project) { held[p.name, default: (p, 0)].count += 1 }
        return held.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.project.name < $1.project.name }
    }
}
