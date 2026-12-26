import Foundation

// MARK: - JiraGroups
// How the list groups its rows: by what Luna does with them, or by Jira's
// status. Pure: the rows, the board's facts and the search go in; the
// groups, their titles and their counts come out.

/// How the list groups its rows: the band's segments.
enum JiraGrouping: String, CaseIterable, Sendable {
    case luna, jira

    var label: String {
        switch self {
        case .luna: "Luna's work"
        case .jira: "Jira status"
        }
    }

    var short: String {
        switch self {
        case .luna: "Luna"
        case .jira: "Jira"
        }
    }
}

enum JiraGroupKind: String, CaseIterable, Sendable {
    /// Luna's work (done also under Jira status).
    case needs, luna, offBoard, done
    /// Jira status.
    case progress, todo
    /// Needs you.
    case refused, waiting, triage
    /// From intake.
    case inIntake, brief, notTaken
    /// Due this week, by Luna's work.
    case overdue, today, week
}

struct JiraGroup: Identifiable, Equatable, Sendable {
    enum Tone: Sendable { case plain, warn, faint }
    let kind: JiraGroupKind
    let title: String
    /// "moves in Jira as the ticket moves": after the count, faint.
    let why: String?
    let tone: Tone
    let rows: [JiraIssueItem]
    var id: String { kind.rawValue }
    /// Done sits folded at the bottom.
    var folded: Bool { kind == .done }
}

enum JiraGroups {
    /// Where the band offers Luna's work · Jira status: assigned, linked, dueThisWeek, project, found.
    nonisolated static func offersGrouping(_ view: JiraView) -> Bool {
        switch view {
        case .assigned, .linked, .dueThisWeek, .project, .found: true
        case .needs, .changed, .intake: false
        }
    }

    /// The groups of a view, empty ones left out, after the search, the Filter and the site. Needs you and From intake
    /// keep their own groups whatever the grouping: the band offers none there.
    nonisolated static func groups(_ view: JiraView, rows: [JiraIssueItem], grouping: JiraGrouping, facts: JiraStoryFacts,
                                   query: String = "", project: String? = nil, site: String? = nil) -> [JiraGroup] {
        let kept = rows.filter { JiraInbox.matches($0, query: query, project: project, site: site) }
        switch view {
        case .changed: return []
        case .needs: return needsYou(kept, facts)
        case .intake: return fromIntake(kept, facts)
        default: break
        }
        if grouping == .jira { return byStatus(kept, view: view) }
        return view == .dueThisWeek ? byDue(kept, facts) : byLuna(kept, view: view, facts)
    }

    nonisolated static func isOpen(_ group: JiraGroup, toggled: Set<JiraGroupKind>) -> Bool {
        group.folded ? toggled.contains(group.kind) : !toggled.contains(group.kind)
    }

    /// The rows the arrows walk: every open group's, top to bottom.
    nonisolated static func order(_ groups: [JiraGroup], toggled: Set<JiraGroupKind>) -> [String] {
        groups.filter { isOpen($0, toggled: toggled) }.flatMap { $0.rows.map(\.id) }
    }

    /// needs (its rows), assigned (open), intake, linked, dueThisWeek. Not changed (the feed counts it).
    nonisolated static func counts(_ inputs: JiraInputs, facts: JiraStoryFacts) -> [JiraView: Int] {
        var counts = JiraInbox.counts(inputs, now: facts.now, timeZone: facts.timeZone)
        let needing = JiraInbox.rows(.needs, inputs, now: facts.now, timeZone: facts.timeZone).filter { need(of: $0, facts) != nil }
        counts[.needs] = needing.count
        return counts
    }

    // MARK: Groups

    private nonisolated static let doneTitle = "Done this week"

    private nonisolated static func group(_ kind: JiraGroupKind, _ title: String, why: String? = nil, tone: JiraGroup.Tone = .plain,
                                          _ rows: [JiraIssueItem]) -> JiraGroup? {
        rows.isEmpty ? nil : JiraGroup(kind: kind, title: title, why: why, tone: tone, rows: rows)
    }

    private nonisolated static func isDone(_ row: JiraIssueItem) -> Bool { JiraInbox.section(of: row.issue) == .done }

    /// Why the row needs you; nil for a row Jira holds as done.
    private nonisolated static func need(of row: JiraIssueItem, _ facts: JiraStoryFacts) -> JiraNeed? {
        isDone(row) ? nil : JiraStory.need(row, ticket: facts.ticket(of: row))
    }

    private nonisolated static func byLuna(_ rows: [JiraIssueItem], view: JiraView, _ facts: JiraStoryFacts) -> [JiraGroup] {
        let open = rows.filter { !isDone($0) }
        let needing = open.filter { need(of: $0, facts) != nil }
        let rest = open.filter { need(of: $0, facts) == nil }
        let onBoard = rest.filter { $0.ticket != nil || facts.ticket(of: $0) != nil }
        let off = rest.filter { $0.ticket == nil && facts.ticket(of: $0) == nil }
        return [
            group(.needs, "Needs you", tone: .warn, needing),
            group(.luna, "Luna is on it", why: "moves in Jira as the ticket moves", onBoard),
            view == .linked ? nil : group(.offBoard, "Not on the board", why: "Import makes a ticket; Jira doesn't change", off),
            group(.done, doneTitle, tone: .faint, rows.filter(isDone)),
        ].compactMap { $0 }
    }

    private nonisolated static func byStatus(_ rows: [JiraIssueItem], view: JiraView) -> [JiraGroup] {
        JiraInbox.sections(rows, view: view).compactMap { section in
            switch section.kind {
            case .progress: group(.progress, section.title, section.rows)
            case .todo: group(.todo, section.title, section.rows)
            case .done: view == .dueThisWeek ? nil : group(.done, doneTitle, tone: .faint, section.rows)
            }
        }
    }

    private nonisolated static func needsYou(_ rows: [JiraIssueItem], _ facts: JiraStoryFacts) -> [JiraGroup] {
        func by(_ need: JiraNeed) -> [JiraIssueItem] { rows.filter { self.need(of: $0, facts) == need } }
        return [
            group(.refused, "Moves Jira refused", why: "Luna can't move these until a person does", tone: .warn, by(.refused)),
            group(.waiting, "Tickets that wait on you", why: "a plan to approve, a question, a review", tone: .warn, by(.waiting)),
            group(.triage, "Taken in, to triage", why: "the intake made the ticket; you start it", tone: .warn, by(.triage)),
        ].compactMap { $0 }
    }

    private nonisolated static func fromIntake(_ rows: [JiraIssueItem], _ facts: JiraStoryFacts) -> [JiraGroup] {
        let open = rows.filter { !isDone($0) }
        let noTicket = open.filter { $0.ticket == nil && facts.ticket(of: $0) == nil }
        return [
            group(.inIntake, "In Intake", why: "the machine made the ticket", open.filter { $0.ticket?.stage == .intake }),
            group(.brief, "Asked for a brief", why: "no ticket yet; the intake commented in Jira",
                  noTicket.filter { $0.issue.lastEvent?.kind == .intakeBrief }),
            group(.notTaken, "Not on the board", why: "the intake read it; nothing was made yet",
                  noTicket.filter { $0.issue.lastEvent?.kind != .intakeBrief }),
        ].compactMap { $0 }
    }

    private nonisolated static func byDue(_ rows: [JiraIssueItem], _ facts: JiraStoryFacts) -> [JiraGroup] {
        var overdue: [JiraIssueItem] = [], today: [JiraIssueItem] = [], week: [JiraIssueItem] = []
        for row in rows where !isDone(row) {
            let zone = row.issue.site.flatMap { facts.zones[$0] } ?? facts.timeZone
            guard let due = row.issue.dueAt, let days = JiraInbox.dayDiff(due, now: facts.now, timeZone: zone) else { continue }
            if days < 0 { overdue.append(row) } else if days == 0 { today.append(row) } else { week.append(row) }
        }
        return [
            group(.overdue, "Overdue", tone: .warn, overdue),
            group(.today, "Due today", tone: .warn, today),
            group(.week, "Due this week", week),
        ].compactMap { $0 }
    }
}
