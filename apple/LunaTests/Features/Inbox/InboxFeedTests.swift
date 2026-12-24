import Testing
import Foundation
import LunaMachine
@testable import Luna

/// Today is Sunday 1 November 2026, 09:00 in São Paulo.
@Suite struct InboxFeedTests {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return c
    }()
    static let now = at(1, 9, 0)

    /// A time on a day of November 2026: `day` 1 is today.
    static func at(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A notice as the machine sends it; a nil field is left out, as an older machine does.
    static func notice(_ id: String, _ date: Date?, kind: String = "needs_you", entity: String = "task", ref: String = "t1", title: String? = nil,
                       key: String? = nil, line: String? = nil, tone: String? = nil, actor: String? = nil) throws -> MachineNotice {
        var json: [String: Any] = ["id": id, "kind": kind, "ref": ["entity": entity, "id": ref]]
        if let date { json["at"] = MachineDate.text(date) }
        for (name, value) in ["title": title, "key": key, "line": line, "tone": tone, "actor": actor] { if let value { json[name] = value } }
        return try JSONDecoder().decode(MachineNotice.self, from: JSONSerialization.data(withJSONObject: json))
    }

    static func entry(_ id: String, _ date: Date, kind: MachineNotice.Kind = .needsYou) -> InboxFeedEntry {
        InboxFeedEntry(id: id, at: date, kind: kind, who: .luna, itemKey: "task:\(id)", key: nil, text: "T", line: nil, tone: .plain)
    }

    static func ids(_ entries: [InboxFeedEntry]) -> [String] { entries.map(\.id) }

    // MARK: entries

    @Test func entriesAreNewestFirstOnePerId() throws {
        let list = [try Self.notice("a", Self.at(1, 8, 0), title: "A one"), try Self.notice("b", Self.at(1, 8, 30), title: "B"),
                    try Self.notice("a", Self.at(1, 7, 0), title: "A two")]
        let out = InboxFeed.entries(list) { _ in nil }
        #expect(Self.ids(out) == ["b", "a"])
        #expect(out[1].text == "A one")
    }

    @Test func theMachinesWordsAreKept() throws {
        let n = try Self.notice("a", Self.at(1, 8, 0), kind: "escalated", title: "The plan for LUNA-41 is ready", key: "LUNA-41",
                                line: "6 steps", tone: "bad")
        let e = try #require(InboxFeed.entries([n]) { _ in "ignored" }.first)
        #expect(e.text == "The plan for LUNA-41 is ready" && e.key == "LUNA-41" && e.line == "6 steps" && e.tone == .bad)
        #expect(e.itemKey == "task:t1" && e.kind == .escalated && e.at == Self.at(1, 8, 0))
    }

    @Test func anOlderMachinesWordsAreMadeFromTheName() throws {
        let cases: [(String, String)] = [
            ("needs_you", "LUNA-41 needs you"), ("escalated", "LUNA-41 stopped"), ("gate_overdue", "LUNA-41 is late"),
            ("stage_overdue", "LUNA-41 is late"), ("paused", "LUNA-41 paused at the usage limit"),
            ("jira_moved", "LUNA-41 moved in Jira"), ("pr", "LUNA-41 asks for you"),
        ]
        for (kind, text) in cases {
            let e = try #require(InboxFeed.entries([try Self.notice("a", Self.at(1, 8, 0), kind: kind)]) { _ in "LUNA-41" }.first)
            #expect(e.text == text && e.key == "LUNA-41")
        }
        let stopped = try #require(InboxFeed.entries([try Self.notice("a", Self.at(1, 8, 0), kind: "escalated")]) { _ in "LUNA-41" }.first)
        #expect(stopped.tone == .bad)
    }

    @Test func aNoticeWithNoNameOrNoTimeIsLeftOut() throws {
        #expect(InboxFeed.entries([try Self.notice("a", Self.at(1, 8, 0))]) { _ in nil }.isEmpty)
        #expect(InboxFeed.entries([try Self.notice("a", nil, title: "Words")]) { _ in "LUNA-41" }.isEmpty)
        #expect(InboxFeed.entries([try Self.notice("a", Self.at(1, 8, 0), kind: "shipped")]) { _ in "LUNA-41" }.isEmpty)
    }

    @Test func whoIsAPersonJiraOrLuna() throws {
        let list = [try Self.notice("a", Self.at(1, 8, 0), kind: "pr", entity: "pr", ref: "o/pandacode#212", title: "mkato asked", actor: "mkato"),
                    try Self.notice("b", Self.at(1, 7, 0), kind: "jira_moved", title: "Moved", actor: "mkato"),
                    try Self.notice("c", Self.at(1, 6, 0), title: "Needs you"),
                    try Self.notice("d", Self.at(1, 5, 0), kind: "pr", entity: "pr", ref: "o/pandacode#9", title: "CI failed")]
        let out = InboxFeed.entries(list) { _ in nil }
        #expect(out.map(\.who) == [.person("mkato"), .jira, .luna, .luna])
        #expect(out[0].itemKey == "pr:o/pandacode#212")
    }

    @Test func theToneFollowsTheMachine() throws {
        let list = [try Self.notice("a", Self.at(1, 8, 0), title: "A", tone: "warn"), try Self.notice("b", Self.at(1, 7, 0), title: "B", tone: "good"),
                    try Self.notice("c", Self.at(1, 6, 0), title: "C", tone: "other"), try Self.notice("d", Self.at(1, 5, 0), title: "D")]
        #expect(InboxFeed.entries(list) { _ in nil }.map(\.tone) == [.warn, .good, .plain, .plain])
    }

    // MARK: filtered and counts

    static let mixed: [InboxFeedEntry] = [
        entry("a", at(1, 8, 0), kind: .needsYou), entry("b", at(1, 7, 0), kind: .gateOverdue), entry("c", at(1, 6, 0), kind: .stageOverdue),
        entry("d", at(1, 5, 0), kind: .paused), entry("e", at(1, 4, 0), kind: .shipped), entry("f", at(1, 3, 0), kind: .closed),
        entry("g", at(1, 2, 0), kind: .escalated), entry("h", at(1, 1, 0), kind: .pr), entry("i", at(1, 0, 30), kind: .jiraMoved),
        entry("j", at(1, 0, 10), kind: .unknown),
    ]

    @Test func eachFilterKeepsItsKinds() {
        #expect(Self.ids(InboxFeed.filtered(Self.mixed, .all)).count == 10)
        #expect(Self.ids(InboxFeed.filtered(Self.mixed, .needsYou)) == ["a", "b", "c", "d"])
        #expect(Self.ids(InboxFeed.filtered(Self.mixed, .shipped)) == ["e", "f"])
        #expect(Self.ids(InboxFeed.filtered(Self.mixed, .stopped)) == ["g"])
        #expect(Self.ids(InboxFeed.filtered(Self.mixed, .pulls)) == ["h"])
        #expect(Self.ids(InboxFeed.filtered(Self.mixed, .jira)) == ["i"])
    }

    @Test func countsHoldEveryFilter() {
        let counts = InboxFeed.counts(Self.mixed)
        #expect(counts[.all] == 10 && counts[.needsYou] == 4 && counts[.shipped] == 2)
        #expect(counts[.stopped] == 1 && counts[.pulls] == 1 && counts[.jira] == 1)
        #expect(InboxFeedFilter.allCases.map(\.label) == ["All", "Needs you", "Shipped", "Stopped", "Pull requests", "Jira"])
    }

    // MARK: days

    @Test func daysAreTodayYesterdayAndAnOlderDay() {
        let list = [Self.entry("a", Self.at(1, 8, 0)), Self.entry("b", Self.at(1, 7, 0)), Self.entry("c", Self.at(31, 18, 0, month: 10)),
                    Self.entry("d", Self.at(28, 10, 0, month: 10))]
        let days = InboxFeed.days(list, seenAt: nil, now: Self.now, calendar: Self.calendar)
        #expect(days.map(\.title) == ["Today", "Yesterday", "Wednesday 28 October"])
        #expect(days.map(\.id) == ["2026-11-01", "2026-10-31", "2026-10-28"])
        #expect(days[0].entries.map(\.id) == ["a", "b"])
        #expect(days.allSatisfy { $0.seenBefore == nil })
    }

    @Test func theSeenLineGoesBeforeTheFirstOlderEntry() {
        let list = [Self.entry("a", Self.at(1, 8, 0)), Self.entry("b", Self.at(1, 7, 0)), Self.entry("c", Self.at(31, 18, 0, month: 10))]
        let days = InboxFeed.days(list, seenAt: Self.at(1, 7, 30), now: Self.now, calendar: Self.calendar)
        #expect(days[0].seenBefore == 1)
        #expect(days[1].seenBefore == nil)
        let older = InboxFeed.days(list, seenAt: Self.at(1, 2, 0), now: Self.now, calendar: Self.calendar)
        #expect(older[0].seenBefore == nil && older[1].seenBefore == 0)
    }

    @Test func noSeenLineWhenNothingIsNewerOrThereIsNoMark() {
        let list = [Self.entry("a", Self.at(1, 8, 0)), Self.entry("b", Self.at(1, 7, 0))]
        #expect(InboxFeed.days(list, seenAt: Self.at(1, 8, 30), now: Self.now, calendar: Self.calendar)[0].seenBefore == nil)
        #expect(InboxFeed.days(list, seenAt: Self.at(1, 6, 0), now: Self.now, calendar: Self.calendar)[0].seenBefore == nil)
        #expect(InboxFeed.days(list, seenAt: nil, now: Self.now, calendar: Self.calendar)[0].seenBefore == nil)
    }

    @Test func theSeenLineSaysItsTime() {
        #expect(InboxFeed.seenLine(Self.at(1, 9, 12), calendar: Self.calendar) == "Seen up to here at 09:12")
    }

    // MARK: unseen and isNew

    @Test func unseenCountsEntriesLaterThanTheMark() {
        let list = [Self.entry("a", Self.at(1, 8, 0)), Self.entry("b", Self.at(1, 7, 0)), Self.entry("c", Self.at(1, 6, 0))]
        #expect(InboxFeed.unseen(list, seenAt: Self.at(1, 6, 30), now: Self.now) == 2)
        #expect(InboxFeed.isNew(list[0], seenAt: Self.at(1, 8, 0), now: Self.now) == false)
        #expect(InboxFeed.isNew(list[0], seenAt: Self.at(1, 7, 59), now: Self.now))
    }

    @Test func withNoMarkTheLastDayIsNew() {
        let list = [Self.entry("a", Self.at(1, 8, 0)), Self.entry("b", Self.at(31, 8, 0, month: 10)), Self.entry("c", Self.at(30, 8, 0, month: 10))]
        #expect(InboxFeed.unseen(list, seenAt: nil, now: Self.now) == 1)
        #expect(InboxFeed.isNew(list[1], seenAt: nil, now: Self.now) == false)
    }
}
