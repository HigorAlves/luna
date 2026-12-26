import Testing
import Foundation
@testable import Luna

/// Today is Sunday 1 November 2026, 09:00 in São Paulo.
@Suite struct JiraFeedTests {
    static let zone = TimeZone(identifier: "America/Sao_Paulo")!
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }()
    static let now = Date(timeIntervalSince1970: 1_793_534_400)

    /// A time on a day of this month: `day` 1 is today.
    static func at(_ day: Int, _ hour: Int, _ minute: Int, second: Int = 0, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    static func activity(_ id: String, _ date: Date, key: String? = "PLAT-412", kind: JiraActivityKind = .moved, by: JiraActivityBy = .machine,
                         text: String = "Luna moved PLAT-412", short: String = "Luna moved it", quote: String? = nil,
                         tone: JiraTone = .plain) -> JiraActivityEntry {
        JiraActivityEntry(id: id, at: date, site: "acme.atlassian.net", key: key, taskId: nil, kind: kind, by: by,
                          text: text, short: short, strong: nil, detail: nil, quote: quote, tone: tone)
    }

    static func issue(_ key: String = "PLAT-412", last: JiraCommentFacts.Last? = nil) -> JiraIssue {
        var i = JiraIssue(key: key, url: "https://acme.atlassian.net/browse/\(key)", summary: "S", description: "", status: "In review",
                          statusCategory: .indeterminate, issueType: "Bug", priority: "High", dueAt: nil, site: "acme.atlassian.net")
        i.commentFacts = JiraCommentFacts(count: last == nil ? 0 : 1, last: last)
        return i
    }

    static func row(_ key: String = "PLAT-412", last: JiraCommentFacts.Last? = nil) -> JiraIssueItem {
        JiraIssueItem(issue: issue(key, last: last), ticket: nil)
    }

    static func comment(_ author: String, at date: Date, mine: Bool = false, excerpt: String = "Same on Sequoia.",
                        authorId: String? = nil) -> JiraCommentFacts.Last {
        JiraCommentFacts.Last(author: author, authorId: authorId, at: date, mine: mine, excerpt: excerpt)
    }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return f.string(from: date)
    }

    // MARK: entries

    @Test func entriesMergeTheMachinesAndTheCommentsNewestFirst() {
        let acts = [Self.activity("a", Self.at(1, 8, 0)), Self.activity("b", Self.at(1, 7, 0))]
        let rows = [Self.row("PLAT-430", last: Self.comment("Jordan Reyes", at: Self.at(1, 7, 30), authorId: "J1"))]
        let entries = JiraFeed.entries(activity: acts, rows: rows)
        #expect(entries.map(\.id).count == 3)
        #expect(entries.map(\.at) == [Self.at(1, 8, 0), Self.at(1, 7, 30), Self.at(1, 7, 0)])
        let c = entries[1]
        #expect(c.who == .person("Jordan Reyes", accountId: "J1"))
        #expect(c.text == "Jordan Reyes commented on PLAT-430")
        #expect(c.quote == "Same on Sequoia.")
        #expect(c.issueId == "acme.atlassian.net/PLAT-430")
        #expect(c.site == "acme.atlassian.net")
        #expect(c.key == "PLAT-430")
    }

    @Test func yourOwnCommentIsNotAnEntry() {
        let rows = [Self.row(last: Self.comment("Higor Alves", at: Self.at(1, 8, 0), mine: true))]
        #expect(JiraFeed.entries(activity: [], rows: rows).isEmpty)
    }

    @Test func oneEntryPerId() {
        let acts = [Self.activity("a", Self.at(1, 8, 0)), Self.activity("a", Self.at(1, 8, 0))]
        let c = Self.comment("Jordan Reyes", at: Self.at(1, 7, 0))
        let rows = [Self.row(last: c), Self.row(last: c)]
        #expect(JiraFeed.entries(activity: acts, rows: rows).count == 2)
    }

    @Test func actionsFollowTheKind() {
        let acts = [
            Self.activity("m", Self.at(1, 8, 5), kind: .moveRefused, tone: .warn),
            Self.activity("i", Self.at(1, 8, 4), kind: .intakeTook, by: .intake),
            Self.activity("r", Self.at(1, 8, 3), key: nil, kind: .siteFailed, by: .site, text: "nimbus.atlassian.net refused the token", tone: .bad),
            Self.activity("e", Self.at(1, 8, 2), key: nil, kind: .siteFailed, by: .site, text: "The token of nimbus.atlassian.net has expired", tone: .bad),
            Self.activity("l", Self.at(1, 8, 1), key: nil, kind: .siteFailed, by: .site, text: "nimbus.atlassian.net limits the rate of calls", tone: .warn),
            Self.activity("x", Self.at(1, 8, 0)),
        ]
        let by = Dictionary(uniqueKeysWithValues: JiraFeed.entries(activity: acts, rows: []).map { ($0.id, $0) })
        #expect(by["m"]?.action == .move)
        #expect(by["i"]?.action == .openTicket)
        #expect(by["r"]?.action == .renew)
        #expect(by["e"]?.action == .renew)
        #expect(by["l"]?.action == nil)
        #expect(by["x"]?.action == nil)
        #expect(by["r"]?.issueId == nil)
        #expect(by["r"]?.who == .site)
        #expect(by["i"]?.who == .intake)
    }

    // MARK: filters

    static var mixed: [JiraFeedEntry] {
        JiraFeed.entries(activity: [
            activity("luna", at(1, 8, 9)),
            activity("warn", at(1, 8, 8), kind: .moveRefused, tone: .warn),
            activity("intake", at(1, 8, 7), kind: .intakeTook, by: .intake),
            activity("you", at(1, 8, 6), kind: .imported, by: .person),
            activity("site", at(1, 8, 5), key: nil, kind: .siteFailed, by: .site, tone: .bad),
            activity("jira", at(1, 8, 4), kind: .reached, by: .jira),
        ], rows: [row(last: comment("Jordan Reyes", at: at(1, 8, 3)))])
    }

    @Test func filtersPickTheirEntries() {
        let all = Self.mixed
        #expect(JiraFeed.filtered(all, .all).count == 7)
        #expect(JiraFeed.filtered(all, .luna).map(\.id) == ["luna", "warn", "intake"])
        #expect(JiraFeed.filtered(all, .people).map(\.id).count == 2)
        #expect(JiraFeed.filtered(all, .problems).map(\.id) == ["warn", "site"])
    }

    @Test func countsMatchTheFilters() {
        let counts = JiraFeed.counts(Self.mixed)
        #expect(counts[.all] == 7)
        #expect(counts[.luna] == 3)
        #expect(counts[.people] == 2)
        #expect(counts[.problems] == 2)
        #expect(JiraFeedFilter.allCases.map(\.label) == ["All", "By Luna", "By people", "Problems"])
    }

    // MARK: days

    static var week: [JiraFeedEntry] {
        JiraFeed.entries(activity: [
            activity("t1", at(1, 8, 30)),
            activity("t2", at(1, 8, 0)),
            activity("t3", at(1, 7, 0)),
            activity("y1", at(31, 17, 20, month: 10)),
            activity("o1", at(30, 11, 12, month: 10)),
        ], rows: [])
    }

    @Test func daysGroupTodayYesterdayAndOlder() {
        let days = JiraFeed.days(Self.week, seenAt: nil, now: Self.now, calendar: Self.calendar)
        #expect(days.map(\.title) == ["Today", "Yesterday", "Friday 30 October"])
        #expect(days.map(\.id) == ["2026-11-01", "2026-10-31", "2026-10-30"])
        #expect(days.map { $0.entries.count } == [3, 1, 1])
        #expect(days.allSatisfy { $0.seenBefore == nil })
    }

    @Test func theSeenLineGoesBeforeTheFirstEntryAtOrBeforeTheMark() {
        let days = JiraFeed.days(Self.week, seenAt: Self.at(1, 8, 0), now: Self.now, calendar: Self.calendar)
        #expect(days[0].seenBefore == 1)
        #expect(days[1].seenBefore == nil)
    }

    @Test func theSeenLineCanOpenAnOlderDay() {
        let days = JiraFeed.days(Self.week, seenAt: Self.at(31, 20, 0, month: 10), now: Self.now, calendar: Self.calendar)
        #expect(days[0].seenBefore == nil)
        #expect(days[1].seenBefore == 0)
    }

    @Test func noSeenLineWhenNothingIsNewer() {
        let days = JiraFeed.days(Self.week, seenAt: Self.at(1, 8, 45), now: Self.now, calendar: Self.calendar)
        #expect(days.allSatisfy { $0.seenBefore == nil })
    }

    @Test func noSeenLineWhenNothingIsOlder() {
        let days = JiraFeed.days(Self.week, seenAt: Self.at(1, 1, 0, month: 10), now: Self.now, calendar: Self.calendar)
        #expect(days.allSatisfy { $0.seenBefore == nil })
    }

    @Test func seenLineSaysTheTime() {
        #expect(JiraFeed.seenLine(Self.at(1, 9, 12), calendar: Self.calendar) == "Seen up to here at 09:12")
    }

    // MARK: unseen

    @Test func unseenCountsLaterThanTheMark() {
        let entries = Self.week
        #expect(JiraFeed.unseen(entries, seenAt: Self.at(1, 8, 0), now: Self.now) == 1)
        #expect(JiraFeed.isNew(entries[0], seenAt: Self.at(1, 8, 0), now: Self.now))
        #expect(!JiraFeed.isNew(entries[1], seenAt: Self.at(1, 8, 0), now: Self.now))
    }

    @Test func withNoMarkTheLastDayIsNew() {
        let entries = Self.week
        // Now is 09:00 today: the day reaches back to 09:00 yesterday, which holds the 17:20 entry.
        #expect(JiraFeed.unseen(entries, seenAt: nil, now: Self.now) == 4)
        #expect(!JiraFeed.isNew(entries[4], seenAt: nil, now: Self.now))
    }

    // MARK: issueActivity

    static func change(_ date: Date, _ text: String = "Marta Kato set the priority to Medium", by: String = "Marta Kato", id: String? = "M1")
        -> JiraChange {
        JiraChange(at: date, author: by, authorId: id, field: "priority", text: text, strong: nil)
    }

    @Test func issueWithNothingHasOnlyTheNextMove() {
        let next = JiraNextMove(text: "When the PR merges, Luna moves it to Done.", strong: "Done")
        let list = JiraFeed.issueActivity(Self.issue(), next: next, accountId: "H1", now: Self.now, calendar: Self.calendar)
        #expect(list.count == 1)
        #expect(list[0].who == .next)
        #expect(list[0].when == "next")
        #expect(list[0].strong == "Done")
        #expect(JiraFeed.issueActivity(Self.issue(), next: nil, accountId: nil, now: Self.now, calendar: Self.calendar).isEmpty)
    }

    @Test func theNextMoveIsFirstThenEverythingNewestFirst() {
        var issue = Self.issue()
        issue.activity = [Self.activity("a", Self.at(1, 8, 2), short: "Luna moved it from To do to In progress")]
        issue.history = [Self.change(Self.at(26, 11, 2, month: 10)), Self.change(Self.at(1, 8, 1), "Marta Kato assigned it to Higor", by: "Marta Kato")]
        issue.comments = [JiraComment(author: "Jordan Reyes", authorId: "J1", text: "Is `released` sent?\nSecond line", created: Self.stamp(Self.at(1, 8, 0)))]
        let next = JiraNextMove(text: "next", strong: nil)
        let list = JiraFeed.issueActivity(issue, next: next, accountId: "H1", now: Self.now, calendar: Self.calendar)
        #expect(list.map(\.who) == [.next, .luna, .person("Marta Kato", accountId: "M1"), .person("Jordan Reyes", accountId: "J1"),
                                         .person("Marta Kato", accountId: "M1")])
        #expect(list.map(\.when) == ["next", "08:02", "08:01", "08:00", "Mon 11:02"])
        #expect(list[3].text == "Jordan Reyes commented")
        #expect(list[3].quote == "Is `released` sent?")
    }

    @Test func anOlderDateReadsAsMonthAndDay() {
        var issue = Self.issue()
        issue.history = [Self.change(Self.at(25, 9, 0, month: 10))]
        let list = JiraFeed.issueActivity(issue, next: nil, accountId: nil, now: Self.now, calendar: Self.calendar)
        #expect(list[0].when == "Oct 25")
    }

    @Test func yourCommentNearLunasIsOneEntryWithItsQuote() {
        var issue = Self.issue()
        issue.activity = [Self.activity("c", Self.at(1, 8, 0, second: 0), kind: .commented, short: "Luna commented")]
        issue.comments = [JiraComment(author: "Higor Alves", authorId: "H1", text: "PR opened: github.com/acme/pull/29\nmore",
                                      created: Self.stamp(Self.at(1, 8, 1, second: 30)))]
        let list = JiraFeed.issueActivity(issue, next: nil, accountId: "H1", now: Self.now, calendar: Self.calendar)
        #expect(list.count == 1)
        #expect(list[0].who == .luna)
        #expect(list[0].text == "Luna commented")
        #expect(list[0].quote == "PR opened: github.com/acme/pull/29")
    }

    @Test func yourCommentFarFromLunasStaysYours() {
        var issue = Self.issue()
        issue.activity = [Self.activity("c", Self.at(1, 8, 0), kind: .commented, short: "Luna commented", quote: "Picked up")]
        issue.comments = [JiraComment(author: "Higor Alves", authorId: "H1", text: "Repro", created: Self.stamp(Self.at(1, 8, 3)))]
        let list = JiraFeed.issueActivity(issue, next: nil, accountId: "H1", now: Self.now, calendar: Self.calendar)
        #expect(list.count == 2)
        #expect(list[0].who == .you)
        #expect(list[0].text == "You commented")
        #expect(list[0].strong == "You")
        #expect(list[1].quote == "Picked up")
    }

    @Test func someoneElsesCommentNearLunasIsNotMerged() {
        var issue = Self.issue()
        issue.activity = [Self.activity("c", Self.at(1, 8, 0), kind: .commented, short: "Luna commented")]
        issue.comments = [JiraComment(author: "Jordan Reyes", authorId: "J1", text: "Hi", created: Self.stamp(Self.at(1, 8, 0, second: 30)))]
        let list = JiraFeed.issueActivity(issue, next: nil, accountId: "H1", now: Self.now, calendar: Self.calendar)
        #expect(list.count == 2)
    }

    @Test func aChangeOfYoursIsYou() {
        var issue = Self.issue()
        issue.history = [Self.change(Self.at(1, 8, 0), "You set the priority to High", by: "Higor Alves", id: "H1")]
        let list = JiraFeed.issueActivity(issue, next: nil, accountId: "H1", now: Self.now, calendar: Self.calendar)
        #expect(list[0].who == .you)
    }
}
