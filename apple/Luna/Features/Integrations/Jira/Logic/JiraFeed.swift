import Foundation

// MARK: - JiraFeed

enum JiraFeedFilter: String, CaseIterable, Sendable {
    case all, luna, people, problems

    var label: String {
        switch self {
        case .all: "All"
        case .luna: "By Luna"
        case .people: "By people"
        case .problems: "Problems"
        }
    }
}

/// A button on a feed entry.
enum JiraFeedAction: Equatable, Sendable { case move, openTicket, renew }

struct JiraFeedEntry: Identifiable, Equatable, Sendable {
    enum Who: Equatable, Sendable { case luna, intake, jira, site, you, person(String, accountId: String?) }
    let id: String
    let at: Date
    let who: Who
    /// `site/KEY`; nil for a site's own entry.
    let issueId: String?
    let key: String?
    /// With the key, which the view draws as a chip.
    let text: String
    let strong: String?
    let detail: String?
    let quote: String?
    let tone: JiraTone
    let action: JiraFeedAction?

    /// The site of the issue ("acme.atlassian.net"), read from `issueId`: a person's photo is asked of it.
    var site: String? { issueId?.components(separatedBy: "/").first }
}

struct JiraFeedDay: Identifiable, Equatable, Sendable {
    /// "2026-11-01".
    let id: String
    /// "Today", "Yesterday", "Friday 30 October".
    let title: String
    let entries: [JiraFeedEntry]
    /// The "Seen up to here" line goes before this entry; nil when not in this day.
    let seenBefore: Int?
}

/// One line of an issue's Activity tab.
struct JiraStoryEntry: Identifiable, Equatable, Sendable {
    enum Who: Equatable, Sendable { case luna, intake, jira, site, you, person(String, accountId: String?), next }
    let id: String
    let who: Who
    let text: String
    let strong: String?
    let quote: String?
    let tone: JiraTone
    /// "10:02", "Mon 11:02", "Oct 12", or "next".
    let when: String
}

enum JiraFeed {
    /// A comment of yours is Luna's own when it falls this close to Luna's `commented` entry: Luna posts through your account.
    nonisolated static let mergeSeconds: TimeInterval = 120

    nonisolated static func entries(activity: [JiraActivityEntry], rows: [JiraIssueItem]) -> [JiraFeedEntry] {
        var all = activity.map(entry(of:))
        for row in rows {
            guard let last = row.issue.commentFacts?.last, !last.mine else { continue }
            all.append(JiraFeedEntry(
                id: "comment/\(row.issue.id)/\(Int(last.at.timeIntervalSince1970))", at: last.at, who: .person(last.author, accountId: last.authorId),
                issueId: row.issue.id, key: row.issue.key, text: "\(last.author) commented on \(row.issue.key)",
                strong: last.author, detail: nil, quote: last.excerpt, tone: .plain, action: nil))
        }
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.id).inserted }
        // The index keeps the sort stable for entries at one time.
        return unique.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }
            .map(\.element)
    }

    nonisolated static func filtered(_ entries: [JiraFeedEntry], _ filter: JiraFeedFilter) -> [JiraFeedEntry] {
        switch filter {
        case .all: entries
        case .luna: entries.filter { $0.who == .luna || $0.who == .intake }
        case .people: entries.filter { if case .you = $0.who { true } else if case .person = $0.who { true } else { false } }
        case .problems: entries.filter { $0.tone == .warn || $0.tone == .bad }
        }
    }

    nonisolated static func counts(_ entries: [JiraFeedEntry]) -> [JiraFeedFilter: Int] {
        Dictionary(uniqueKeysWithValues: JiraFeedFilter.allCases.map { ($0, filtered(entries, $0).count) })
    }

    nonisolated static func days(_ entries: [JiraFeedEntry], seenAt: Date?, now: Date, calendar: Calendar = .current) -> [JiraFeedDay] {
        // Sorted newest first, so the first entry at or before the mark is the one the line goes before.
        let line = seenAt.flatMap { mark in entries.firstIndex { $0.at <= mark } }.flatMap { $0 > 0 ? entries[$0].id : nil }
        var groups: [(start: Date, entries: [JiraFeedEntry])] = []
        for e in entries {
            let start = calendar.startOfDay(for: e.at)
            if let i = groups.firstIndex(where: { $0.start == start }) {
                groups[i].entries.append(e)
            } else {
                groups.append((start, [e]))
            }
        }
        return groups.map { group in
            JiraFeedDay(id: format("yyyy-MM-dd", group.start, calendar), title: title(of: group.start, now: now, calendar: calendar),
                        entries: group.entries, seenBefore: line.flatMap { id in group.entries.firstIndex { $0.id == id } })
        }
    }

    /// "Seen up to here at 09:12".
    nonisolated static func seenLine(_ seenAt: Date, calendar: Calendar = .current) -> String {
        "Seen up to here at " + format("HH:mm", seenAt, calendar)
    }

    nonisolated static func unseen(_ entries: [JiraFeedEntry], seenAt: Date?, now: Date) -> Int {
        entries.filter { isNew($0, seenAt: seenAt, now: now) }.count
    }

    nonisolated static func isNew(_ entry: JiraFeedEntry, seenAt: Date?, now: Date) -> Bool {
        entry.at > (seenAt ?? now.addingTimeInterval(-86_400))
    }

    nonisolated static func issueActivity(_ issue: JiraIssue, next: JiraNextMove?, accountId: String?, now: Date,
                                          calendar: Calendar = .current) -> [JiraStoryEntry] {
        // `host` marks Luna's own `commented` entries: they may take the quote of your comment.
        var items: [(at: Date, entry: JiraStoryEntry, host: Bool)] = []
        for e in issue.activity {
            let host = e.kind == .commented && e.by == .machine
            items.append((e.at, JiraStoryEntry(id: "activity/\(e.id)", who: story(e.by), text: e.short, strong: e.strong, quote: e.quote,
                                               tone: e.tone, when: when(e.at, now: now, calendar: calendar)), host))
        }
        for (i, c) in issue.history.enumerated() {
            let who: JiraStoryEntry.Who = c.authorId != nil && c.authorId == accountId ? .you : .person(c.author, accountId: c.authorId)
            items.append((c.at, JiraStoryEntry(id: "history/\(i)", who: who, text: c.text, strong: c.strong, quote: nil, tone: .plain,
                                               when: when(c.at, now: now, calendar: calendar)), false))
        }
        var taken = Set<Int>()
        for (i, c) in issue.comments.enumerated() {
            guard let at = JiraInbox.commentDate(c.created) else { continue }
            let mine = JiraInbox.isMine(c, accountId: accountId)
            if mine {
                let near = items.indices.filter { !taken.contains($0) && items[$0].host && abs(items[$0].at.timeIntervalSince(at)) <= mergeSeconds }
                if let j = near.min(by: { abs(items[$0].at.timeIntervalSince(at)) < abs(items[$1].at.timeIntervalSince(at)) }) {
                    taken.insert(j)
                    let e = items[j].entry
                    items[j].entry = JiraStoryEntry(id: e.id, who: e.who, text: e.text, strong: e.strong, quote: firstLine(c.text),
                                                    tone: e.tone, when: e.when)
                    continue
                }
            }
            let name = mine ? "You" : c.author
            items.append((at, JiraStoryEntry(id: "comment/\(i)", who: mine ? .you : .person(c.author, accountId: c.authorId), text: "\(name) commented", strong: name,
                                             quote: firstLine(c.text), tone: .plain, when: when(at, now: now, calendar: calendar)), false))
        }
        let sorted = items.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }
            .map { $0.element.entry }
        guard let next else { return sorted }
        return [JiraStoryEntry(id: "next", who: .next, text: next.text, strong: next.strong, quote: nil, tone: .plain, when: "next")] + sorted
    }

    // MARK: Private

    nonisolated private static func entry(of e: JiraActivityEntry) -> JiraFeedEntry {
        let who: JiraFeedEntry.Who = switch e.by {
        case .machine: .luna
        case .intake: .intake
        case .site: .site
        case .person: .you
        case .jira, .unknown: .jira
        }
        let action: JiraFeedAction? = switch e.kind {
        case .moveRefused: .move
        case .intakeTook: .openTicket
        case .siteFailed where e.text.contains("refused the token") || e.text.contains("has expired"): .renew
        default: nil
        }
        return JiraFeedEntry(id: e.id, at: e.at, who: who, issueId: e.issueId, key: e.key, text: e.text, strong: e.strong, detail: e.detail,
                             quote: e.quote, tone: e.tone, action: action)
    }

    nonisolated private static func story(_ by: JiraActivityBy) -> JiraStoryEntry.Who {
        switch by {
        case .machine: .luna
        case .intake: .intake
        case .site: .site
        case .person: .you
        case .jira, .unknown: .jira
        }
    }

    nonisolated private static func firstLine(_ text: String) -> String {
        (text.components(separatedBy: .newlines).first ?? text).trimmingCharacters(in: .whitespaces)
    }

    nonisolated private static func title(of day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        return format("EEEE d MMMM", day, calendar)
    }

    /// "10:02" today, "Mon 11:02" within 6 days, else "Oct 12".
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
