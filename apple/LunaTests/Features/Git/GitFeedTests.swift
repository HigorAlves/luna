import Testing
import Foundation
@testable import Luna

/// Today is Sunday 1 November 2026, 09:00 in São Paulo.
@Suite struct GitFeedTests {
    static let calendar = JiraFeedTests.calendar
    static let now = JiraFeedTests.now

    /// A time on a day of this month: `day` 1 is today.
    static func at(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 11) -> Date { JiraFeedTests.at(day, hour, minute, month: month) }

    static func event(_ id: String, _ date: Date, kind: GitEventKind = .pushed, number: Int = 212, actor: String? = "mkato", mine: Bool = false,
                      tone: GitEventTone = .plain, quote: String? = nil) -> GitEvent {
        GitEvent(id: id, at: date, kind: kind, repository: "o/pandacode", number: number, title: "T", url: nil, actor: actor, mine: mine,
                 text: "mkato pushed 2 commits to pandacode #\(number)", short: "mkato pushed 2 commits", strong: "mkato", detail: nil, quote: quote,
                 path: nil, line: nil, tone: tone)
    }

    static func harness(_ id: String = "h", _ date: Date, pullID: String = "o/pandacode#208") -> GitHarnessEntry {
        GitHarnessEntry(pullID: pullID, key: "pandacode #208", at: date, text: "The Harness reviewed pandacode #208: request changes",
                        short: "The Harness reviewed it: request changes", quote: "3 line comments", tone: .warn)
    }

    static func pull(_ n: Int = 208, checkFailed: Bool = false) -> GitPull {
        let p = GitInboxTests.pull(GitInboxTests.pr(n, repo: "o/pandacode"))
        guard checkFailed else { return p }
        var read = p.pr
        read.machine = MachinePullFacts(split: nil, blockers: [:], needsClone: [], checkout: nil, job: nil,
                                        blocker: GitBlocker(kind: .checkFailed, reason: "lint failed", checks: ["lint"], who: []))
        return GitPull(pr: read, mine: p.mine, reviewRequested: false, checks: p.checks, checkout: nil)
    }

    // MARK: harnessEntry

    @Test func aReadyReviewIsWordedWithItsVerdictAndLineComments() throws {
        let note = GitHarnessNote(stage: .reviewReady, verdict: "request changes", comments: 3, at: Self.at(1, 8, 0))
        let e = try #require(GitFeed.harnessEntry(Self.pull(), note: note))
        #expect(e.pullID == "o/pandacode#208" && e.key == "pandacode #208" && e.at == Self.at(1, 8, 0))
        #expect(e.text == "The Harness reviewed pandacode #208: request changes")
        #expect(e.short == "The Harness reviewed it: request changes")
        #expect(e.quote == "3 line comments; the draft waits for you before it posts." && e.tone == .warn)
    }

    @Test func aWorkingTaskIsFixingCIWhenTheCheckFailedElseWorking() throws {
        let note = GitHarnessNote(stage: .working, at: Self.at(1, 8, 0))
        let fix = try #require(GitFeed.harnessEntry(Self.pull(checkFailed: true), note: note))
        #expect(fix.text == "The Harness is fixing CI on pandacode #208" && fix.tone == .plain && fix.quote == nil)
        let other = try #require(GitFeed.harnessEntry(Self.pull(), note: note))
        #expect(other.text == "The Harness is working on pandacode #208")
    }

    @Test func aStuckTaskGivesItsReasonAndAWaitingOneAsksForYou() throws {
        let stuck = try #require(GitFeed.harnessEntry(Self.pull(), note: GitHarnessNote(stage: .stuck, why: "no checkout", at: Self.at(1, 8, 0))))
        #expect(stuck.text == "The Harness stopped on pandacode #208" && stuck.quote == "no checkout" && stuck.tone == .bad)
        let waits = try #require(GitFeed.harnessEntry(Self.pull(), note: GitHarnessNote(stage: .waits, why: "Asks a question", at: Self.at(1, 8, 0))))
        #expect(waits.text == "The Harness waits for you on pandacode #208" && waits.quote == "Asks a question" && waits.tone == .warn)
    }

    @Test func aNoteWithoutATimeMakesNoEntry() {
        #expect(GitFeed.harnessEntry(Self.pull(), note: GitHarnessNote(stage: .working)) == nil)
    }

    // MARK: entries

    @Test func entriesMergeNewestFirstOnePerIdWithWho() {
        let events = [Self.event("a", Self.at(1, 8, 0)), Self.event("b", Self.at(1, 6, 0), kind: .checksFailed, actor: nil, tone: .bad),
                      Self.event("c", Self.at(1, 5, 0), mine: true), Self.event("a", Self.at(1, 8, 0))]
        let list = GitFeed.entries(events: events, harness: [Self.harness("h", Self.at(1, 7, 0))])
        #expect(list.map(\.at) == [Self.at(1, 8, 0), Self.at(1, 7, 0), Self.at(1, 6, 0), Self.at(1, 5, 0)])
        #expect(list.map(\.who) == [.person("mkato"), .luna, .ci, .you])
        #expect(list[0].key == "pandacode #212" && list[0].pullID == "o/pandacode#212" && list[0].strong == "mkato")
        #expect(list[1].pullID == "o/pandacode#208" && list[1].text.hasPrefix("The Harness reviewed") && list[1].mine == false)
        #expect(list[3].mine)
    }

    // MARK: filters

    private static var mixed: [GitFeedEntry] {
        GitFeed.entries(events: [
            Self.event("p", Self.at(1, 8, 0), kind: .pushed), Self.event("r", Self.at(1, 7, 59), kind: .reviewRequested),
            Self.event("a", Self.at(1, 7, 58), kind: .approved), Self.event("c", Self.at(1, 7, 57), kind: .commented),
            Self.event("t", Self.at(1, 7, 56), kind: .threads), Self.event("f", Self.at(1, 7, 55), kind: .checksFailed, actor: nil),
            Self.event("g", Self.at(1, 7, 54), kind: .checksPassed, actor: nil), Self.event("m", Self.at(1, 7, 53), kind: .readyToMerge, actor: nil),
            Self.event("x", Self.at(1, 7, 52), kind: .conflict), Self.event("q", Self.at(1, 7, 51), kind: .changesRequested),
            Self.event("v", Self.at(1, 7, 50), kind: .reviewed),
        ], harness: [Self.harness("h", Self.at(1, 7, 49))])
    }

    @Test func eachFilterKeepsItsKinds() {
        let all = Self.mixed
        #expect(GitFeed.filtered(all, .all).count == 12)
        #expect(GitFeed.filtered(all, .pushes).map(\.id) == ["p"])
        #expect(Set(GitFeed.filtered(all, .reviews).map(\.id)) == ["r", "a", "q", "v", all.last!.id])
        #expect(GitFeed.filtered(all, .comments).map(\.id) == ["c", "t"])
        #expect(GitFeed.filtered(all, .checks).map(\.id) == ["f", "g", "m"])
    }

    @Test func countsFollowTheFilters() {
        let counts = GitFeed.counts(Self.mixed)
        #expect(counts == [.all: 12, .pushes: 1, .reviews: 5, .comments: 2, .checks: 3])
    }

    // MARK: days

    private static func plain(_ id: String, _ date: Date, mine: Bool = false) -> GitFeedEntry {
        GitFeed.entries(events: [event(id, date, mine: mine)], harness: [])[0]
    }

    @Test func daysGroupByDayNewestFirstWithTitles() {
        let list = [Self.plain("a", Self.at(1, 8, 0)), Self.plain("b", Self.at(1, 7, 0)), Self.plain("c", Self.at(31, 18, 0, month: 10)),
                    Self.plain("d", Self.at(21, 9, 0, month: 10))]
        let days = GitFeed.days(list, seenAt: nil, now: Self.now, calendar: Self.calendar)
        #expect(days.map(\.title) == ["Today", "Yesterday", "Wednesday 21 October"])
        #expect(days.map(\.id) == ["2026-11-01", "2026-10-31", "2026-10-21"])
        #expect(days.map { $0.entries.count } == [2, 1, 1])
        #expect(days.allSatisfy { $0.seenBefore == nil })
    }

    @Test func theSeenLineGoesBeforeTheFirstOlderEntryWhenANewerOneIsAbove() {
        let list = [Self.plain("a", Self.at(1, 8, 0)), Self.plain("b", Self.at(1, 7, 0)), Self.plain("c", Self.at(1, 5, 0)), Self.plain("d", Self.at(31, 9, 0, month: 10))]
        let days = GitFeed.days(list, seenAt: Self.at(1, 6, 0), now: Self.now, calendar: Self.calendar)
        #expect(days[0].seenBefore == 2 && days[1].seenBefore == nil)
        let older = GitFeed.days(list, seenAt: Self.at(1, 4, 0), now: Self.now, calendar: Self.calendar)
        #expect(older[0].seenBefore == nil && older[1].seenBefore == 0)
    }

    @Test func noSeenLineWhenNothingIsNewerOrThereIsNoMark() {
        let list = [Self.plain("a", Self.at(1, 5, 0)), Self.plain("b", Self.at(1, 4, 0))]
        #expect(GitFeed.days(list, seenAt: Self.at(1, 6, 0), now: Self.now, calendar: Self.calendar)[0].seenBefore == nil)
        #expect(GitFeed.days(list, seenAt: nil, now: Self.now, calendar: Self.calendar)[0].seenBefore == nil)
        #expect(GitFeed.days(list, seenAt: Self.at(1, 1, 0), now: Self.now, calendar: Self.calendar)[0].seenBefore == nil)
    }

    @Test func theSeenLineNamesTheTime() {
        #expect(GitFeed.seenLine(Self.at(1, 9, 12), calendar: Self.calendar) == "Seen up to here at 09:12")
    }

    // MARK: unseen

    @Test func unseenSkipsYoursAndUsesTheMarkOrTheLastDay() {
        let list = [Self.plain("a", Self.at(1, 8, 0)), Self.plain("b", Self.at(1, 7, 0), mine: true), Self.plain("c", Self.at(1, 5, 0)),
                    Self.plain("d", Self.at(30, 5, 0, month: 10))]
        #expect(GitFeed.unseen(list, seenAt: Self.at(1, 6, 0), now: Self.now) == 1)
        #expect(GitFeed.unseen(list, seenAt: nil, now: Self.now) == 2, "the last 24 hours")
        #expect(GitFeed.isNew(list[0], seenAt: Self.at(1, 6, 0), now: Self.now))
        #expect(!GitFeed.isNew(list[1], seenAt: Self.at(1, 6, 0), now: Self.now))
        #expect(!GitFeed.isNew(list[3], seenAt: nil, now: Self.now))
    }

    // MARK: pullActivity

    @Test func theActivityTabPutsTheHarnessFirstThenTheTimeline() {
        let timeline = [Self.event("o", Self.at(1, 6, 0), kind: .commented), Self.event("n", Self.at(1, 8, 0), kind: .pushed),
                        Self.event("y", Self.at(31, 9, 0, month: 10), kind: .approved, actor: "me", mine: true)]
        let list = GitFeed.pullActivity(timeline: timeline, events: [Self.event("ignored", Self.at(1, 1, 0))],
                                        harness: Self.harness("h", Self.at(1, 7, 0)), now: Self.now, calendar: Self.calendar)
        #expect(list.map(\.id) == ["harness/o/pandacode#208/\(Int(Self.at(1, 7, 0).timeIntervalSince1970))", "event/n", "event/o", "event/y"])
        #expect(list.map(\.who) == [.luna, .person("mkato"), .person("mkato"), .you])
        #expect(list.map(\.when) == ["07:00", "08:00", "06:00", "Sat 09:00"])
        #expect(list[0].text == "The Harness reviewed it: request changes" && list[0].quote == "3 line comments")
        #expect(list[1].text == "mkato pushed 2 commits" && list[1].strong == "mkato")
    }

    @Test func withoutATimelineTheActivityTabUsesTheFeedsEventsOfThePull() {
        let events = [Self.event("a", Self.at(1, 8, 0), number: 212), Self.event("b", Self.at(1, 7, 0), number: 33)]
        let list = GitFeed.pullActivity(timeline: nil, events: events, harness: nil, now: Self.now, pullID: "o/pandacode#33", calendar: Self.calendar)
        #expect(list.map(\.id) == ["event/b"])
        #expect(GitFeed.pullActivity(timeline: [], events: events, harness: nil, now: Self.now, pullID: "o/pandacode#33", calendar: Self.calendar).isEmpty)
    }

    @Test func anOldDayShowsTheMonthAndDay() {
        let old = [Self.event("o", Self.at(12, 9, 0, month: 10))]
        let list = GitFeed.pullActivity(timeline: old, events: [], harness: nil, now: Self.now, calendar: Self.calendar)
        #expect(list[0].when == "Oct 12")
    }
}
