import Foundation
import LunaMachine

// MARK: - InboxFeed

enum InboxFeedFilter: String, CaseIterable, Sendable {
    case all, needsYou, shipped, stopped, pulls, jira

    var label: String {
        switch self {
        case .all: "All"
        case .needsYou: "Needs you"
        case .shipped: "Shipped"
        case .stopped: "Stopped"
        case .pulls: "Pull requests"
        case .jira: "Jira"
        }
    }
}

struct InboxFeedEntry: Identifiable, Equatable, Sendable {
    enum Who: Equatable, Sendable { case luna, jira, person(String) }
    enum Tone: Sendable { case plain, warn, bad, good }

    let id: String
    let at: Date
    let kind: MachineNotice.Kind
    let who: Who
    /// The item's key in the Inbox (`task:<id>`, `pr:<owner>/<name>#<n>`), to pick it.
    let itemKey: String
    /// "LUNA-41": the chip.
    let key: String?
    /// With the key: "The plan for LUNA-41 is ready".
    let text: String
    let line: String?
    let tone: Tone
}

struct InboxFeedDay: Identifiable, Equatable, Sendable {
    /// "2026-12-23".
    let id: String
    /// "Today", "Yesterday", "Monday 21 December".
    let title: String
    let entries: [InboxFeedEntry]
    /// The "Seen up to here" line goes before this entry; nil when not in this day.
    let seenBefore: Int?
}

/// What changed, pure: the machine's notices in words, by day, with the seen line and the filters.
enum InboxFeed {
    /// The notices in words, newest first, one per id. An older machine sends no `title`: the words are made here from `name`.
    /// A notice with no time, or with no words and no name, is left out.
    nonisolated static func entries(_ notices: [MachineNotice], name: (MachineNotice) -> String?) -> [InboxFeedEntry] {
        let dated = notices.enumerated().compactMap { offset, notice -> (offset: Int, at: Date, notice: MachineNotice)? in
            MachineDate.read(notice.at).map { (offset, $0, notice) }
        }
        let sorted = dated.sorted { $0.at != $1.at ? $0.at > $1.at : $0.offset < $1.offset }
        var seen = Set<String>()
        return sorted.compactMap { item -> InboxFeedEntry? in
            let notice = item.notice
            guard seen.insert(notice.id).inserted else { return nil }
            let nameOf = name(notice)
            let text = notice.title ?? nameOf.flatMap { words(notice.kind, name: $0) }
            guard let text else { return nil }
            return InboxFeedEntry(id: notice.id, at: item.at, kind: notice.kind, who: who(of: notice), itemKey: notice.itemKey,
                                  key: notice.title == nil ? nameOf : notice.key, text: text, line: notice.line, tone: tone(of: notice))
        }
    }

    /// needsYou: needs_you, gate_overdue, stage_overdue, paused; shipped: shipped, closed; stopped: escalated; pulls: pr; jira: jira_moved.
    nonisolated static func filtered(_ entries: [InboxFeedEntry], _ filter: InboxFeedFilter) -> [InboxFeedEntry] {
        switch filter {
        case .all: entries
        case .needsYou: entries.filter { [.needsYou, .gateOverdue, .stageOverdue, .paused].contains($0.kind) }
        case .shipped: entries.filter { [.shipped, .closed].contains($0.kind) }
        case .stopped: entries.filter { $0.kind == .escalated }
        case .pulls: entries.filter { $0.kind == .pr }
        case .jira: entries.filter { $0.kind == .jiraMoved }
        }
    }

    nonisolated static func counts(_ entries: [InboxFeedEntry]) -> [InboxFeedFilter: Int] {
        Dictionary(uniqueKeysWithValues: InboxFeedFilter.allCases.map { ($0, filtered(entries, $0).count) })
    }

    /// By day, newest first. The seen line goes before the first entry at or before `seenAt`, only when an entry above it is newer.
    nonisolated static func days(_ entries: [InboxFeedEntry], seenAt: Date?, now: Date, calendar: Calendar = .current) -> [InboxFeedDay] {
        // Sorted newest first, so an index above 0 means a newer entry sits above the line.
        let line = seenAt.flatMap { mark in entries.firstIndex { $0.at <= mark } }.flatMap { $0 > 0 ? entries[$0].id : nil }
        var groups: [(start: Date, entries: [InboxFeedEntry])] = []
        for e in entries {
            let start = calendar.startOfDay(for: e.at)
            if let i = groups.firstIndex(where: { $0.start == start }) {
                groups[i].entries.append(e)
            } else {
                groups.append((start, [e]))
            }
        }
        return groups.map { group in
            InboxFeedDay(id: format("yyyy-MM-dd", group.start, calendar), title: title(of: group.start, now: now, calendar: calendar),
                         entries: group.entries, seenBefore: line.flatMap { id in group.entries.firstIndex { $0.id == id } })
        }
    }

    /// "Seen up to here at 09:12".
    nonisolated static func seenLine(_ seenAt: Date, calendar: Calendar = .current) -> String {
        "Seen up to here at \(format("HH:mm", seenAt, calendar))"
    }

    /// Entries later than the mark; with no mark, those of the last 24 hours.
    nonisolated static func unseen(_ entries: [InboxFeedEntry], seenAt: Date?, now: Date) -> Int {
        entries.filter { isNew($0, seenAt: seenAt, now: now) }.count
    }

    nonisolated static func isNew(_ entry: InboxFeedEntry, seenAt: Date?, now: Date) -> Bool {
        entry.at > (seenAt ?? now.addingTimeInterval(-86_400))
    }

    // MARK: Private

    nonisolated private static func words(_ kind: MachineNotice.Kind, name: String) -> String? {
        switch kind {
        case .needsYou: "\(name) needs you"
        case .escalated: "\(name) stopped"
        case .gateOverdue, .stageOverdue: "\(name) is late"
        case .paused: "\(name) paused at the usage limit"
        case .jiraMoved: "\(name) moved in Jira"
        case .pr: "\(name) asks for you"
        case .shipped, .closed, .unknown: nil
        }
    }

    nonisolated private static func who(of notice: MachineNotice) -> InboxFeedEntry.Who {
        if notice.kind == .jiraMoved { return .jira }
        if notice.kind == .pr, let actor = notice.actor { return .person(actor) }
        return .luna
    }

    nonisolated private static func tone(of notice: MachineNotice) -> InboxFeedEntry.Tone {
        switch notice.tone {
        case .warn: .warn
        case .bad: .bad
        case .good: .good
        case .plain, .unknown: .plain
        case nil: notice.title == nil && notice.kind == .escalated ? .bad : .plain
        }
    }

    nonisolated private static func title(of day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        return format("EEEE d MMMM", day, calendar)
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
