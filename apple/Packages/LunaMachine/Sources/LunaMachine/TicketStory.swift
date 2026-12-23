import Foundation

/// The ticket page's feed: the journey stage by stage, with the comments and the review in time order.
/// Pure: it reads a timeline, the comments and a PR, and gives groups of items for the views to draw.
public struct TicketStory: Equatable, Sendable {
    public enum Filter: String, CaseIterable, Sendable { case everything, conversation, harness }

    /// The workbench tab an item opens.
    public enum Tab: String, Equatable, Sendable { case overview, plan, changes, tests, evidence, pr, runs }

    public struct Event: Equatable, Sendable, Identifiable {
        public let id: String
        public let at: String
        public let kind: TaskTimeline.Kind
        public let actor: TaskTimeline.Actor
        public let text: String
        public let quote: String?
        public let tone: TaskTimeline.Tone
        public let tab: Tab
        public var isPeople: Bool { actor.kind == .person }
    }

    public struct Card: Equatable, Sendable, Identifiable {
        public enum Body: Equatable, Sendable {
            case comment(TicketComment)
            case review(PrDetail.Review, threads: [PrDetail.Thread])
            /// Threads that no review owns; they sit in the Ship group.
            case threads([PrDetail.Thread])
        }
        public let id: String
        public let at: String
        public let body: Body
        public let tab: Tab
    }

    /// Four or more machine events in a row, as one line. It keeps its events.
    public struct Fold: Equatable, Sendable, Identifiable {
        public let id: String
        public let events: [Event]
        public let pushes: Int
        public let checkRuns: Int
        public let rebases: Int
        public let runs: Int
        public let failed: Int
        /// "Ship · 6 events · 2 pushes · 3 check runs · 2 failed".
        public let summary: String
    }

    public enum Item: Equatable, Sendable, Identifiable {
        case event(Event), card(Card), fold(Fold)
        public var id: String {
            switch self {
            case .event(let e): e.id
            case .card(let c): c.id
            case .fold(let f): f.id
            }
        }
    }

    public struct Group: Equatable, Sendable, Identifiable {
        public let id: String
        public let stage: String
        /// Set when the stage was entered more than once: 1, 2, ...
        public let pass: Int?
        public let start: String
        public let end: String?
        public let durationMs: Int
        public let limitMs: Int?
        public let waitingOnYouMs: Int
        public let current: Bool
        public let summary: TaskTimeline.Summary?
        public let items: [Item]
    }

    /// Two or more groups in a row that hold no item in the loaded page, as one line.
    public struct Passes: Equatable, Sendable, Identifiable {
        public let id: String
        public let groups: [Group]
        public var count: Int { groups.count }
        /// The stage names of the run in order, each once.
        public let stages: [String]
        public let durationMs: Int
        /// "Build ⇄ Verify · 6 passes · 3h 10m".
        public let summary: String
    }

    public enum Row: Equatable, Sendable, Identifiable {
        case group(Group), passes(Passes)
        public var id: String {
            switch self {
            case .group(let g): g.id
            case .passes(let p): p.id
            }
        }
    }

    public struct Counts: Equatable, Sendable {
        public let everything: Int
        public let conversation: Int
        public let harness: Int
        public subscript(_ filter: Filter) -> Int {
            switch filter {
            case .everything: everything
            case .conversation: conversation
            case .harness: harness
            }
        }
    }

    public let groups: [Group]
    /// The groups, with each run of empty ones as one `passes` row.
    public let rows: [Row]
    /// Older entries wait behind the timeline's `nextCursor`.
    public let hasEarlier: Bool
    /// Counts of events and cards; folds do not change them. They ignore the filter.
    public let counts: Counts

    public static let empty = TicketStory(groups: [], rows: [], hasEarlier: false, counts: Counts(everything: 0, conversation: 0, harness: 0))
    /// Machine events in a row that make a fold.
    public static let foldFrom = 4

    // MARK: Build

    public static func make(timeline: TaskTimeline?, comments: [TicketComment] = [], pr: PrDetail? = nil, filter: Filter = .everything) -> TicketStory {
        guard let timeline, !timeline.stages.isEmpty else { return .empty }
        var buckets = [[Entry]](repeating: [], count: timeline.stages.count)
        var passes: [String: Int] = [:]
        let totals = Dictionary(timeline.stages.map { ($0.stage, 1) }, uniquingKeysWith: +)

        // Own entries first; the comment entries that a loaded comment already shows are left out.
        var unmatched = comments.filter { $0.at != nil }
        for (index, stage) in timeline.stages.enumerated() {
            for entry in stage.entries where entry.kind != .waitingOnYou && entry.kind != .waitingForStart {
                if entry.kind == .comment, let match = unmatched.firstIndex(where: { sameMoment($0.at, entry.at) && sameName($0.name, entry.actor.name) }) {
                    unmatched.remove(at: match)
                    continue
                }
                buckets[index].append(Entry(at: entry.at, order: buckets[index].count, item: .event(event(entry))))
            }
        }
        for comment in comments {
            guard let at = comment.at else { continue }
            let card = Card(id: "comment|\(comment.id)", at: at, body: .comment(comment), tab: .overview)
            buckets[stageIndex(timeline.stages, at: at)].append(Entry(at: at, order: Int.max, item: .card(card)))
        }

        // A thread goes to the latest review at or before its first comment; else to the Ship group.
        var owned: [Int: [PrDetail.Thread]] = [:]
        var orphans: [PrDetail.Thread] = []
        let reviews = pr?.reviews ?? []
        for thread in pr?.threads ?? [] {
            let first = thread.comments.first.flatMap { MachineDate.read($0.at) }
            let owner = reviews.indices.filter { i in first.map { f in MachineDate.read(reviews[i].at).map { $0 <= f } ?? false } ?? false }
                .max { (MachineDate.read(reviews[$0].at) ?? .distantPast) < (MachineDate.read(reviews[$1].at) ?? .distantPast) }
            if let owner { owned[owner, default: []].append(thread) } else { orphans.append(thread) }
        }
        for (i, review) in reviews.enumerated() {
            let card = Card(id: "review|\(i)|\(review.at)", at: review.at, body: .review(review, threads: owned[i] ?? []), tab: .pr)
            buckets[stageIndex(timeline.stages, at: review.at)].append(Entry(at: review.at, order: Int.max, item: .card(card)))
        }
        if !orphans.isEmpty {
            let ship = timeline.stages.lastIndex { $0.stage == "Ship" } ?? timeline.stages.count - 1
            let at = orphans.compactMap { $0.comments.first?.at }.first ?? timeline.stages[ship].start
            buckets[ship].append(Entry(at: at, order: Int.max, item: .card(Card(id: "threads|\(orphans[0].id)", at: at, body: .threads(orphans), tab: .pr))))
        }

        var counts = (0, 0, 0)
        var groups: [Group] = []
        for (index, stage) in timeline.stages.enumerated() {
            let pass = totals[stage.stage, default: 1] > 1 ? passes[stage.stage, default: 0] + 1 : nil
            passes[stage.stage, default: 0] += 1
            let sorted = buckets[index].sorted { a, b in
                let (x, y) = (date(a.at), date(b.at))
                return x != y ? x < y : a.order < b.order
            }.map(\.item)
            for item in sorted {
                counts.0 += 1
                if isConversation(item) { counts.1 += 1 } else { counts.2 += 1 }
            }
            let shown = sorted.filter { matches($0, filter) }
            if filter != .everything && shown.isEmpty { continue }
            groups.append(Group(id: stage.id, stage: stage.stage, pass: pass, start: stage.start, end: stage.end, durationMs: stage.durationMs,
                                limitMs: stage.limitMs, waitingOnYouMs: stage.waitingOnYouMs, current: stage.current, summary: stage.summary,
                                items: folded(shown, stage: stage.stage)))
        }
        return TicketStory(groups: groups, rows: rows(groups), hasEarlier: timeline.nextCursor != nil, counts: Counts(everything: counts.0, conversation: counts.1, harness: counts.2))
    }

    private static func rows(_ groups: [Group]) -> [Row] {
        var out: [Row] = []
        var run: [Group] = []
        func flush() {
            if run.count >= 2 { out.append(.passes(passes(run))) } else { out += run.map { .group($0) } }
            run = []
        }
        for group in groups {
            if group.items.isEmpty { run.append(group) } else { flush(); out.append(.group(group)) }
        }
        flush()
        return out
    }

    private static func passes(_ groups: [Group]) -> Passes {
        var names: [String] = []
        for g in groups where !names.contains(g.stage) { names.append(g.stage) }
        let ms = groups.reduce(0) { $0 + $1.durationMs }
        let span = ms >= 3_600_000 ? "\(ms / 3_600_000)h \(ms % 3_600_000 / 60_000)m" : "\(ms / 60_000)m"
        return Passes(id: "passes|\(groups[0].id)", groups: groups, stages: names, durationMs: ms,
                      summary: "\(names.joined(separator: " ⇄ ")) · \(groups.count) passes · \(span)")
    }

    // MARK: Rules

    /// What opens when you pick the event.
    public static func tab(_ entry: TaskTimeline.Entry) -> Tab {
        let text = entry.text.lowercased()
        switch entry.kind {
        case .wrotePlan, .planReady, .planRevised, .approved, .sentBack: return .plan
        case .checksFailed, .checksPassed: return .tests
        case .prOpened, .merged: return .pr
        case .runStarted, .runFinished, .stopped, .escalated, .resumed: return .runs
        case .phase, .other, .sessionReported:
            if text.contains("evidence") { return .evidence }
            return isPush(entry.text) || isRebase(entry.text) ? .changes : (entry.kind == .phase ? .runs : .overview)
        default: return .overview
        }
    }

    /// People, decisions, stops and every card talk; the rest is the Harness's work.
    public static func isConversation(_ item: Item) -> Bool {
        switch item {
        case .card: true
        case .fold: false
        case .event(let e): isConversation(e)
        }
    }

    static func isConversation(_ e: Event) -> Bool {
        e.isPeople || [.questionAsked, .answered, .planReady, .approved, .sentBack, .stopped, .escalated, .cancelled].contains(e.kind)
    }

    static func matches(_ item: Item, _ filter: Filter) -> Bool {
        switch filter {
        case .everything: true
        case .conversation: isConversation(item)
        case .harness: !isConversation(item)
        }
    }

    /// The machine's notes read "fixed and pushed c267da3: ..." and "Committed <slice>".
    static func isPush(_ text: String) -> Bool {
        let text = text.lowercased()
        return text.contains("pushed") || text.hasPrefix("committed")
    }

    static func isRebase(_ text: String) -> Bool { text.lowercased().hasPrefix("rebased") }

    private static func folded(_ items: [Item], stage: String) -> [Item] {
        var out: [Item] = []
        var run: [Event] = []
        func flush() {
            if run.count >= foldFrom { out.append(.fold(fold(run, stage: stage))) } else { out += run.map { .event($0) } }
            run = []
        }
        for item in items {
            if case .event(let e) = item, !isConversation(e) { run.append(e) } else { flush(); out.append(item) }
        }
        flush()
        return out
    }

    private static func fold(_ events: [Event], stage: String) -> Fold {
        let pushes = events.filter { isPush($0.text) }.count
        let rebases = events.filter { isRebase($0.text) }.count
        let checks = events.filter { $0.kind == .checksPassed || $0.kind == .checksFailed }.count
        let runs = events.filter { $0.kind == .runStarted }.count
        let failed = events.filter { $0.kind == .checksFailed || ($0.kind == .runFinished && $0.text.lowercased().contains("failed")) }.count
        var parts = ["\(events.count) events"]
        if runs > 0 { parts.append("\(runs) \(runs == 1 ? "run" : "runs")") }
        if pushes > 0 { parts.append("\(pushes) \(pushes == 1 ? "push" : "pushes")") }
        if checks > 0 { parts.append("\(checks) check \(checks == 1 ? "run" : "runs")") }
        if rebases > 0 { parts.append("\(rebases) \(rebases == 1 ? "rebase" : "rebases")") }
        if failed > 0 { parts.append("\(failed) failed") }
        return Fold(id: "fold|\(events[0].id)", events: events, pushes: pushes, checkRuns: checks, rebases: rebases, runs: runs, failed: failed,
                    summary: ([stage] + parts).joined(separator: " · "))
    }

    // MARK: Helpers

    private struct Entry { let at: String; let order: Int; let item: Item }

    private static func event(_ e: TaskTimeline.Entry) -> Event {
        Event(id: e.id, at: e.at, kind: e.kind, actor: e.actor, text: e.text, quote: e.quote, tone: e.tone, tab: tab(e))
    }

    private static func date(_ text: String) -> Date { MachineDate.read(text) ?? .distantPast }

    private static func sameMoment(_ a: String?, _ b: String) -> Bool {
        guard let a = MachineDate.read(a), let b = MachineDate.read(b) else { return false }
        return abs(a.timeIntervalSince(b)) <= 2
    }

    private static func sameName(_ a: String?, _ b: String) -> Bool { (a ?? "").isEmpty || b.isEmpty || a == b }

    /// The stage that held the moment; before the first, the first; after the last, the last.
    private static func stageIndex(_ stages: [TaskTimeline.Stage], at: String) -> Int {
        let t = date(at)
        return stages.lastIndex { date($0.start) <= t } ?? 0
    }
}
