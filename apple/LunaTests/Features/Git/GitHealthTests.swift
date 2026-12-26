import Testing
import Foundation
@testable import Luna

/// Today is Sunday 1 November 2026, 09:00 in São Paulo.
@Suite struct GitHealthTests {
    static let calendar = JiraFeedTests.calendar
    static let now = JiraFeedTests.now

    static func reader(_ id: String = "r1", login: String? = "HigorAlves", error: String? = nil, readAt: Date? = now.addingTimeInterval(-40),
                       pulls: Int = 9) -> MachineReader {
        MachineReader(id: id, login: login, error: error, readAt: readAt, pulls: pulls)
    }

    static let refused = reader("r2", login: "acme", error: "GitHub refused the token (401)", readAt: JiraFeedTests.at(1, 8, 50), pulls: 2)

    static func pill(readAt: Date? = now.addingTimeInterval(-40), readers: [MachineReader] = [], error: String? = nil, served: Bool? = nil,
                     gated: Bool = false, reading: Bool = false) -> JiraPill {
        GitHealth.pill(readAt: readAt, readers: readers, error: error, served: served, gated: gated, reading: reading, now: now)
    }

    // MARK: Pill

    @Test func gatedComesFirst() {
        let p = Self.pill(readers: [Self.refused], error: "x", served: false, gated: true, reading: true)
        #expect(p.tone == .bad)
        #expect(p.words == "Harness offline")
    }

    @Test func refusedAccountsComeBeforeTheRest() {
        let one = Self.pill(readers: [Self.reader(), Self.refused], error: "x", served: false, reading: true)
        #expect(one.tone == .bad)
        #expect(one.words == "1 account needs you")
        let two = Self.pill(readers: [Self.refused, Self.reader("r3", login: "b", error: "no")])
        #expect(two.words == "2 accounts need you")
        #expect(two.short == "2 accounts need you")
    }

    @Test func gitHubOffWarnsBeforeTheError() {
        let p = Self.pill(error: "boom", served: false, reading: true)
        #expect(p.tone == .warn)
        #expect(p.words == "GitHub is off")
    }

    @Test func theErrorComesBeforeReading() {
        let p = Self.pill(error: "boom", reading: true)
        #expect(p.tone == .bad)
        #expect(p.words == "GitHub can't be read")
    }

    @Test func readingComesBeforeSynced() {
        let p = Self.pill(reading: true)
        #expect(p.tone == .reading)
        #expect(p.words == "Reading GitHub…")
        #expect(p.short == "Reading…")
    }

    @Test func syncedSaysWhenItWasRead() {
        let fresh = Self.pill(readAt: Self.now.addingTimeInterval(-3))
        #expect(fresh.tone == .ok)
        #expect(fresh.words == "Synced just now")
        #expect(fresh.short == "just now")
        let seconds = Self.pill()
        #expect(seconds.words == "Synced 40 s ago")
        #expect(seconds.short == "40 s ago")
        let minutes = Self.pill(readAt: Self.now.addingTimeInterval(-180))
        #expect(minutes.words == "Synced 3 m ago")
        #expect(minutes.short == "3 m ago")
    }

    @Test func neverReadIsOff() {
        let p = Self.pill(readAt: nil)
        #expect(p.tone == .off)
        #expect(p.words == "Not synced yet")
    }

    // MARK: Accounts

    @Test func accountsSayWhatEachOneDid() {
        let lines = GitHealth.accounts([Self.reader(), Self.refused, Self.reader("r3", login: "idle", readAt: nil, pulls: 0)],
                                       gated: false, now: Self.now, calendar: Self.calendar)
        #expect(lines.map(\.words) == ["Read 40 s ago", "Refused the token · as read 08:50", "Not read yet"])
        #expect(lines.map(\.tone) == [.ok, .bad, .off])
        #expect(lines.map(\.site) == ["r1", "r2", "r3"])
        #expect(lines.map(\.tag) == ["HigorAlves", "acme", "idle"])
        #expect(lines.map(\.count) == [9, 2, 0])
    }

    @Test func gatedAccountsAreOffWithTheirLastRead() {
        let lines = GitHealth.accounts([Self.refused, Self.reader("r3", readAt: nil)], gated: true, now: Self.now, calendar: Self.calendar)
        #expect(lines.map(\.words) == ["Harness offline · as read 08:50", "Harness offline"])
        #expect(lines.allSatisfy { $0.tone == .off })
    }

    // MARK: Notices

    static func notices(readers: [MachineReader] = [], error: String? = nil, served: Bool? = nil, unchosen: [String] = [], gated: Bool = false,
                        readAt: Date? = JiraFeedTests.at(1, 9, 12)) -> [JiraNotice] {
        GitHealth.notices(readers: readers, error: error, served: served, unchosen: unchosen, gated: gated, counts: ["r2": 2], readAt: readAt,
                          calendar: calendar)
    }

    @Test func aRefusedAccountHasItsOwnNoticeWithRenew() {
        let list = Self.notices(readers: [Self.reader(), Self.refused])
        #expect(list.count == 1)
        #expect(list[0].id == "r2")
        #expect(list[0].tone == .bad)
        #expect(list[0].strong == "acme refused its token.")
        #expect(list[0].text == "Its 2 pull requests show as read at 08:50, and Luna sends it nothing. The other account carries on.")
        #expect(list[0].renew)
    }

    @Test func aLoneRefusedAccountHasNoOtherToCarryOn() {
        let one = MachineReader(id: "r2", login: "acme", error: "no", readAt: JiraFeedTests.at(1, 8, 50), pulls: 1)
        let list = GitHealth.notices(readers: [one], error: nil, served: nil, unchosen: [], gated: false, counts: ["r2": 1], readAt: nil,
                                     calendar: Self.calendar)
        #expect(list[0].text == "Its 1 pull request shows as read at 08:50, and Luna sends it nothing.")
    }

    @Test func gitHubOffUsesTheOffLine() {
        let list = Self.notices(served: false)
        #expect(list.count == 1)
        #expect(list[0].tone == .warn)
        #expect(list[0].text == GitAccountProblems.offLine)
        #expect(!list[0].renew)
    }

    @Test func thePollsErrorSaysWhatWasRead() {
        let list = Self.notices(error: "no answer.")
        #expect(list.count == 1)
        #expect(list[0].tone == .bad)
        #expect(list[0].strong == "GitHub can't be read: no answer.")
        #expect(list[0].text == "The list shows what was read at 09:12. Luna tries again by itself.")
        let never = Self.notices(error: "no answer", readAt: nil)
        #expect(never[0].text == "Luna tries again by itself.")
    }

    @Test func aRepositoryWithNoAccountHasANotice() {
        let list = Self.notices(unchosen: ["acme/web"])
        #expect(list.count == 1)
        #expect(list[0].tone == .warn)
        #expect(list[0].strong == GitAccountWords.unchosenLine(["acme/web"]))
    }

    @Test func nothingWhenGatedOrWell() {
        #expect(Self.notices(readers: [Self.refused], error: "x", served: false, unchosen: ["a/b"], gated: true).isEmpty)
        #expect(Self.notices(readers: [Self.reader()]).isEmpty)
    }

    // MARK: Popover

    @Test func gatedPopoverIsTheHarness() {
        let list = GitHealth.popover(readers: [Self.reader()], gated: true, counts: [:], repos: [:], now: Self.now, calendar: Self.calendar)
        #expect(list.count == 1)
        #expect(list[0].site == "The Harness")
        #expect(list[0].status == "offline")
        #expect(list[0].tone == .bad)
        #expect(list[0].alert?.strong == "Luna can't reach the Harness.")
        #expect(list[0].alert?.text == "GitHub lives there, so nothing is read or sent. Luna tries again by itself.")
        #expect(list[0].facts.isEmpty)
    }

    @Test func livePopoverHasOneBlockPerAccount() {
        let list = GitHealth.popover(readers: [Self.reader(), Self.refused, Self.reader("r3", login: "idle", readAt: nil, pulls: 0)], gated: false,
                                     counts: ["r1": 9, "r2": 2], repos: ["r1": ["HigorAlves/luna-notch", "o/luna"], "r2": ["acme/web"]],
                                     now: Self.now, calendar: Self.calendar)
        #expect(list.map(\.site) == ["HigorAlves · github.com", "acme · github.com", "idle · github.com"])
        #expect(list.map(\.status) == ["read 40 s ago", "refused the token", "not read yet"])
        #expect(list.map(\.tone) == [.ok, .bad, .off])
        #expect(list[0].alert == nil)
        #expect(list[0].facts.map(\.label) == ["Read", "Repos"])
        #expect(list[0].facts[0].value == "40 s ago · 9 pull requests")
        #expect(list[0].facts[1].chips == ["luna-notch", "luna"])
        #expect(list[1].alert?.renew == true)
        #expect(list[1].alert?.strong == "acme refused its token.")
        #expect(list[1].facts[0].value == "10 m ago · 2 pull requests")
        #expect(list[2].facts.isEmpty)
    }

    @Test func popoverFootSaysWhoReads() {
        #expect(GitHealth.popoverFoot(gated: false, readAt: nil, calendar: Self.calendar) == "The Harness reads GitHub and tells Luna what changed.")
        #expect(GitHealth.popoverFoot(gated: true, readAt: JiraFeedTests.at(1, 10, 9), calendar: Self.calendar) == "Last read 10:09")
        #expect(GitHealth.popoverFoot(gated: true, readAt: nil, calendar: Self.calendar) == "Nothing read yet")
    }

    // MARK: Band

    static func band(_ state: GitBandState = .live, view: GitView = .needsYou, shown: Int = 5, accounts: Int = 1, sort: GitSort = .waiting,
                     unseen: Int = 0, seenAt: Date? = nil, keepsActivity: Bool = true) -> String {
        GitHealth.band(GitBandFacts(view: view, shown: shown, accounts: accounts, sort: sort, unseen: unseen, seenAt: seenAt,
                                    keepsActivity: keepsActivity), state: state, calendar: calendar)
    }

    @Test func bandStatesBeforeLive() {
        #expect(Self.band(.offline) == "Harness offline")
        #expect(Self.band(.notConnected) == "Not connected")
        #expect(Self.band(.firstRead(accounts: 1)) == "Reading GitHub…")
        #expect(Self.band(.firstRead(accounts: 2)) == "Reading GitHub on 2 accounts…")
    }

    @Test func bandCountsPullRequests() {
        #expect(Self.band() == "5 pull requests · waiting longest first")
        #expect(Self.band(shown: 1, sort: .updated) == "1 pull request · updated first")
        #expect(Self.band(accounts: 2) == "5 pull requests from 2 accounts · waiting longest first")
        #expect(Self.band(shown: 0, accounts: 2) == "No pull requests · waiting longest first")
        #expect(Self.band(view: .allRepos) == "5 pull requests · waiting longest first")
    }

    @Test func bandForWhatChanged() {
        let seen = JiraFeedTests.at(1, 9, 5)
        #expect(Self.band(view: .changed, unseen: 6, seenAt: seen) == "6 since you looked at 09:05 · pushes, reviews, comments, checks")
        #expect(Self.band(view: .changed, unseen: 6) == "6 in the last day · pushes, reviews, comments, checks")
        #expect(Self.band(view: .changed, unseen: 0, seenAt: seen) == "Nothing since you looked at 09:05")
        #expect(Self.band(view: .changed, unseen: 0) == "Nothing in the last day")
        #expect(Self.band(view: .changed, unseen: 6, seenAt: seen, keepsActivity: false) == "Update the Harness to see what changed")
    }
}
