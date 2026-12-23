import Foundation

// MARK: - GitFeed

enum GitFeedFilter: String, CaseIterable, Sendable {
    case all, pushes, reviews, comments, checks

    var label: String {
        switch self {
        case .all: "All"
        case .pushes: "Pushes"
        case .reviews: "Reviews"
        case .comments: "Comments"
        case .checks: "Checks"
        }
    }
}

/// The Harness's work on a pull request, worded by the app from the task it holds.
struct GitHarnessEntry: Equatable, Sendable {
    let pullID: String
    /// "pandacode #208", which the view draws as a chip.
    let key: String
    let at: Date
    let text: String
    let short: String
    let quote: String?
    let tone: GitEventTone
}

struct GitFeedEntry: Identifiable, Equatable, Sendable {
    enum Who: Equatable, Sendable { case luna, ci, you, person(String) }

    let id: String
    let at: Date
    let who: Who
    let pullID: String
    /// "pandacode #212", which the view draws as a chip.
    let key: String
    /// With the key.
    let text: String
    let strong: String?
    let detail: String?
    let quote: String?
    let tone: GitEventTone
    let mine: Bool
    /// The machine's kind, which the filters read; nil for the Harness's entries.
    var kind: GitEventKind? = nil
}

struct GitFeedDay: Identifiable, Equatable, Sendable {
    /// "2026-12-23".
    let id: String
    /// "Today", "Yesterday", "Monday 21 December".
    let title: String
    let entries: [GitFeedEntry]
    /// The "Seen up to here" line goes before this entry; nil when not in this day.
    let seenBefore: Int?
}

/// One line of a pull request's Activity tab.
struct GitStoryEntry: Identifiable, Equatable, Sendable {
    let id: String
    let who: GitFeedEntry.Who
    let text: String
    let strong: String?
    let quote: String?
    let tone: GitEventTone
    /// "10:02", "Mon 09:12", "Oct 12".
    let when: String
    /// A review comment's place, to open the review there.
    let path: String?
    let line: Int?
}

enum GitFeed {
    /// "The Harness reviewed pandacode #208: request changes", "The Harness is fixing CI on pandacode #208", "The Harness stopped on …",
    /// "The Harness waits for you on …". Nil when the task has no time.
    nonisolated static func harnessEntry(_ p: GitPull, note: GitHarnessNote) -> GitHarnessEntry? {
        guard let at = note.at else { return nil }
        let key = "\(p.repoName) #\(p.pr.number)"
        let text: String
        let short: String
        var quote: String?
        var tone = GitEventTone.plain
        switch note.stage {
        case .reviewReady:
            let verdict = note.verdict.map { ": " + $0 } ?? ""
            text = "The Harness reviewed \(key)\(verdict)"
            short = "The Harness reviewed it\(verdict)"
            quote = note.comments > 0
                ? "\(note.comments) line comment\(note.comments == 1 ? "" : "s"); the draft waits for you before it posts."
                : "The draft waits for you before it posts."
            tone = .warn
        case .waits:
            text = "The Harness waits for you on \(key)"
            short = "The Harness waits for you"
            quote = note.why
            tone = .warn
        case .stuck:
            text = "The Harness stopped on \(key)"
            short = "The Harness stopped"
            quote = note.why
            tone = .bad
        case .working:
            // The note does not name the task; a failed check is the one case the Harness works on its own.
            let fixing = p.pr.machine?.blocker?.kind == .checkFailed
            text = "The Harness is \(fixing ? "fixing CI on" : "working on") \(key)"
            short = fixing ? "The Harness is fixing CI" : "The Harness is working on it"
        }
        return GitHarnessEntry(pullID: p.id, key: key, at: at, text: text, short: short, quote: quote, tone: tone)
    }

    /// The machine's events and the Harness's entries, newest first, one per id.
    nonisolated static func entries(events: [GitEvent], harness: [GitHarnessEntry]) -> [GitFeedEntry] {
        var all = events.map { e in
            GitFeedEntry(id: e.id, at: e.at, who: who(of: e), pullID: e.pullID, key: "\(GitInbox.shortName(e.repository)) #\(e.number)", text: e.text,
                         strong: e.strong, detail: e.detail, quote: e.quote, tone: e.tone, mine: e.mine, kind: e.kind)
        }
        all += harness.map { h in
            GitFeedEntry(id: harnessID(h), at: h.at, who: .luna, pullID: h.pullID, key: h.key, text: h.text, strong: nil, detail: nil,
                         quote: h.quote, tone: h.tone, mine: false)
        }
        var seen = Set<String>()
        // The index keeps the sort stable for entries at one time.
        return all.filter { seen.insert($0.id).inserted }.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }
            .map(\.element)
    }

    nonisolated static func filtered(_ entries: [GitFeedEntry], _ filter: GitFeedFilter) -> [GitFeedEntry] {
        switch filter {
        case .all: entries
        case .pushes: entries.filter { $0.kind == .pushed }
        case .reviews:
            entries.filter { $0.who == .luna || holds($0, [.reviewRequested, .approved, .changesRequested, .reviewed]) }
        case .comments: entries.filter { holds($0, [.commented, .threads]) }
        case .checks: entries.filter { holds($0, [.checksFailed, .checksPassed, .readyToMerge]) }
        }
    }

    nonisolated static func counts(_ entries: [GitFeedEntry]) -> [GitFeedFilter: Int] {
        Dictionary(uniqueKeysWithValues: GitFeedFilter.allCases.map { ($0, filtered(entries, $0).count) })
    }

    /// By day, newest first. The seen line goes before the first entry at or before `seenAt`, only when an entry above it is newer.
    nonisolated static func days(_ entries: [GitFeedEntry], seenAt: Date?, now: Date, calendar: Calendar = .current) -> [GitFeedDay] {
        // Sorted newest first, so an index above 0 means a newer entry sits above the line.
        let line = seenAt.flatMap { mark in entries.firstIndex { $0.at <= mark } }.flatMap { $0 > 0 ? entries[$0].id : nil }
        var groups: [(start: Date, entries: [GitFeedEntry])] = []
        for e in entries {
            let start = calendar.startOfDay(for: e.at)
            if let i = groups.firstIndex(where: { $0.start == start }) {
                groups[i].entries.append(e)
            } else {
                groups.append((start, [e]))
            }
        }
        return groups.map { group in
            GitFeedDay(id: format("yyyy-MM-dd", group.start, calendar), title: title(of: group.start, now: now, calendar: calendar),
                       entries: group.entries, seenBefore: line.flatMap { id in group.entries.firstIndex { $0.id == id } })
        }
    }

    /// "Seen up to here at 09:12".
    nonisolated static func seenLine(_ seenAt: Date, calendar: Calendar = .current) -> String {
        "Seen up to here at " + format("HH:mm", seenAt, calendar)
    }

    /// Entries not yours later than the mark; with none, those of the last 24 hours.
    nonisolated static func unseen(_ entries: [GitFeedEntry], seenAt: Date?, now: Date) -> Int {
        entries.filter { isNew($0, seenAt: seenAt, now: now) }.count
    }

    nonisolated static func isNew(_ entry: GitFeedEntry, seenAt: Date?, now: Date) -> Bool {
        !entry.mine && entry.at > (seenAt ?? now.addingTimeInterval(-86_400))
    }

    /// A pull request's Activity tab: the Harness's entry first, then the timeline (else, from an older machine, the feed's events of the pull request), newest first.
    /// `pullID` keeps only the events of that pull request; leave it nil when `events` holds them already.
    nonisolated static func pullActivity(timeline: [GitEvent]?, events: [GitEvent], harness: GitHarnessEntry?, now: Date, pullID: String? = nil,
                                         calendar: Calendar = .current) -> [GitStoryEntry] {
        let source = timeline ?? events.filter { pullID == nil || $0.pullID == pullID }
        let lines = source.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }
            .map { item -> GitStoryEntry in
                let e = item.element
                return GitStoryEntry(id: "event/\(e.id)", who: who(of: e), text: e.short, strong: e.strong, quote: e.quote, tone: e.tone,
                                     when: when(e.at, now: now, calendar: calendar), path: e.path, line: e.line)
            }
        guard let harness else { return lines }
        let first = GitStoryEntry(id: harnessID(harness), who: .luna, text: harness.short, strong: nil, quote: harness.quote, tone: harness.tone,
                                  when: when(harness.at, now: now, calendar: calendar), path: nil, line: nil)
        return [first] + lines
    }

    // MARK: Private

    nonisolated private static func holds(_ e: GitFeedEntry, _ kinds: Set<GitEventKind>) -> Bool {
        e.kind.map(kinds.contains) ?? false
    }

    nonisolated private static func harnessID(_ h: GitHarnessEntry) -> String {
        "harness/\(h.pullID)/\(Int(h.at.timeIntervalSince1970))"
    }

    nonisolated private static func who(of e: GitEvent) -> GitFeedEntry.Who {
        if e.mine { return .you }
        switch e.kind {
        case .checksFailed, .checksPassed, .readyToMerge: return .ci
        default: return .person(e.actor ?? "GitHub")
        }
    }

    nonisolated private static func title(of day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        return format("EEEE d MMMM", day, calendar)
    }

    /// "10:02" today, "Mon 09:12" within 6 days, else "Oct 12".
    nonisolated private static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return format("HH:mm", date, calendar) }
        if days <= 6 { return format("EEE HH:mm", date, calendar) }
        return format("MMM d", date, calendar)
    }

    nonisolated private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
