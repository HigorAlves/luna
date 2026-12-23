import Foundation
import Testing
@testable import Luna

@Suite("JiraHealth")
struct JiraHealthTests {
    private static let utc = TimeZone(identifier: "UTC")!
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = Self.utc; return c }
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private var now: Date { at("2026-11-02T10:12:00Z") }

    private func site(_ name: String, read: String? = "2026-11-02T10:09:00Z", problem: String? = nil, code: String? = nil,
                      refused: Bool = false, expires: String? = nil, backoff: String? = nil) -> JiraSiteFacts {
        var s = JiraSiteFacts(site: name, readAt: read.map(at), problem: problem, isRefused: refused)
        s.problemCode = code
        s.tokenExpires = expires.map(at)
        s.backoffUntil = backoff.map(at)
        return s
    }

    private func reads(_ sites: [JiraSiteFacts], reading: Bool = false, readAt: String? = "2026-11-02T10:09:00Z",
                       activity: [JiraActivityEntry] = []) -> JiraMachineReads {
        var r = JiraMachineReads()
        r.sites = sites
        r.isReading = reading
        r.readAt = readAt.map(at)
        r.activity = activity
        return r
    }

    private func failed(_ site: String, _ iso: String) -> JiraActivityEntry {
        JiraActivityEntry(id: "f-\(site)-\(iso)", at: at(iso), site: site, key: nil, taskId: nil, kind: .siteFailed, by: .site,
                          text: "", short: "", strong: nil, detail: nil, quote: nil, tone: .bad)
    }

    private var refusedNimbus: JiraSiteFacts { site("nimbus.atlassian.net", problem: "401", code: "unauthorized", refused: true, backoff: "2026-11-02T10:20:00Z") }

    // MARK: pill

    @Test func pillGatedBeatsEverything() {
        let r = reads([refusedNimbus], reading: true)
        let p = JiraHealth.pill(r, gated: true, now: now, started: true, calendar: calendar)
        #expect(p.tone == .bad && p.words == "Harness offline")
    }

    @Test func pillSiteProblemBeatsReading() {
        let r = reads([site("acme.atlassian.net"), refusedNimbus], reading: true)
        let p = JiraHealth.pill(r, gated: false, now: now, started: true, calendar: calendar)
        #expect(p.tone == .bad && p.words == "1 site needs you")
    }

    @Test func pillTwoRefusedSitesNeedYou() {
        let r = reads([refusedNimbus, site("acme.atlassian.net", code: "expired", refused: true)])
        #expect(JiraHealth.pill(r, gated: false, now: now, calendar: calendar).words == "2 sites need you")
    }

    @Test func pillUnreachableIsBad() {
        let r = reads([site("acme.atlassian.net", problem: "timeout", code: "unreachable")])
        let p = JiraHealth.pill(r, gated: false, now: now, calendar: calendar)
        #expect(p.tone == .bad && p.words == "1 site needs you")
    }

    @Test func pillRateLimitIsWarn() {
        let r = reads([site("acme.atlassian.net", problem: "429", code: "rate_limited")])
        let p = JiraHealth.pill(r, gated: false, now: now, calendar: calendar)
        #expect(p.tone == .warn && p.words == "1 site needs you")
    }

    @Test func pillTokenEndingWithinFourteenDaysIsWarn() {
        let r = reads([site("nimbus.atlassian.net", expires: "2026-11-13T00:00:00Z")])
        let p = JiraHealth.pill(r, gated: false, now: now, calendar: calendar)
        #expect(p.tone == .warn && p.words == "1 site needs you")
    }

    @Test func pillTokenEndingLaterIsOk() {
        let r = reads([site("nimbus.atlassian.net", expires: "2026-12-30T00:00:00Z")])
        #expect(JiraHealth.pill(r, gated: false, now: now, calendar: calendar).tone == .ok)
    }

    @Test func pillBadBeatsWarn() {
        let r = reads([site("a.atlassian.net", code: "rate_limited"), refusedNimbus])
        let p = JiraHealth.pill(r, gated: false, now: now, calendar: calendar)
        #expect(p.tone == .bad && p.words == "2 sites need you")
    }

    @Test func pillSyncedWords() {
        let r = reads([site("acme.atlassian.net")], readAt: "2026-11-02T10:09:00Z")
        let p = JiraHealth.pill(r, gated: false, now: now, calendar: calendar)
        #expect(p.tone == .ok && p.words == "Synced 3 m ago" && p.short == "3 m ago" && p.help == "Synced 3 m ago")
    }

    @Test func pillSyncedJustNow() {
        let r = reads([site("acme.atlassian.net")], readAt: "2026-11-02T10:11:40Z")
        #expect(JiraHealth.pill(r, gated: false, now: now, calendar: calendar).words == "Synced just now")
    }

    @Test func pillFirstReadShowsReading() {
        let r = reads([site("acme.atlassian.net", read: nil)], reading: true, readAt: nil)
        let p = JiraHealth.pill(r, gated: false, now: now, calendar: calendar)
        #expect(p.tone == .reading && p.words == "Reading Jira…")
    }

    @Test func pillReadTheMachineStartedKeepsSynced() {
        let r = reads([site("acme.atlassian.net")], reading: true)
        let p = JiraHealth.pill(r, gated: false, now: now, started: false, calendar: calendar)
        #expect(p.tone == .ok && p.words == "Synced 3 m ago")
    }

    @Test func pillReadThePersonStartedShowsReading() {
        let r = reads([site("acme.atlassian.net")], reading: true)
        let p = JiraHealth.pill(r, gated: false, now: now, started: true, calendar: calendar)
        #expect(p.tone == .reading && p.words == "Reading Jira…")
    }

    @Test func pillStartedWithNoReadInFlightStaysSynced() {
        let r = reads([site("acme.atlassian.net")], reading: false)
        #expect(JiraHealth.pill(r, gated: false, now: now, started: true, calendar: calendar).tone == .ok)
    }

    @Test func syncedAgoWords() {
        #expect(JiraHealth.syncedAgo(at("2026-11-02T10:09:00Z"), now: now) == "Synced 3 m ago")
        #expect(JiraHealth.syncedAgo(at("2026-11-02T10:11:30Z"), now: now) == "Synced just now")
        #expect(JiraHealth.syncedAgo(at("2026-11-02T08:12:00Z"), now: now) == "Synced 2 h ago")
        #expect(JiraHealth.syncedAgo(nil, now: now) == "Not synced yet")
    }

    @Test func projectTitleJoinsKeyAndBoardProject() {
        #expect(JiraHealth.projectTitle(key: "PLAT", boardProject: "luna-notch") == "PLAT → luna-notch")
    }

    // MARK: sites

    private func line(_ r: JiraMachineReads, gated: Bool = false, started: Bool = false, counts: [String: Int] = [:]) -> [JiraSiteLine] {
        JiraHealth.sites(r, gated: gated, counts: counts, now: now, calendar: calendar, started: started)
    }

    @Test func siteOkSaysReadAgoWithCapital() {
        let l = line(reads([site("acme.atlassian.net")]), counts: ["acme.atlassian.net": 7])
        #expect(l.map(\.words) == ["Read 3 m ago"] && l[0].tone == .ok && l[0].tag == "acme" && l[0].count == 7)
    }

    @Test func siteReadingOnFirstRead() {
        let l = line(reads([site("acme.atlassian.net", read: nil)], reading: true, readAt: nil))
        #expect(l[0].tone == .reading && l[0].words == "Reading…")
    }

    @Test func siteBackgroundReadKeepsReadAgo() {
        let r = reads([site("acme.atlassian.net")], reading: true)
        #expect(line(r)[0].words == "Read 3 m ago")
        #expect(line(r, started: true)[0].words == "Reading…")
    }

    @Test func siteGatedSaysAsRead() {
        let l = line(reads([site("acme.atlassian.net")]), gated: true)
        #expect(l[0].tone == .off && l[0].words == "Harness offline · as read 10:09")
    }

    @Test func siteRefusedTakesTheTimeOfItsNewestFailure() {
        let r = reads([refusedNimbus], activity: [failed("nimbus.atlassian.net", "2026-11-02T08:50:00Z"),
                                                    failed("nimbus.atlassian.net", "2026-11-01T22:00:00Z"),
                                                    failed("acme.atlassian.net", "2026-11-02T09:59:00Z")])
        let l = line(r)
        #expect(l[0].tone == .bad && l[0].words == "Refused the token at 08:50")
    }

    @Test func siteRateLimitSaysUntil() {
        let l = line(reads([site("acme.atlassian.net", problem: "429", code: "rate_limited", backoff: "2026-11-02T10:20:00Z")]))
        #expect(l[0].tone == .warn && l[0].words == "Limits the rate until 10:20")
    }

    @Test func siteTokenEndsInDays() {
        let l = line(reads([site("nimbus.atlassian.net", expires: "2026-11-13T00:00:00Z")]))
        #expect(l[0].tone == .warn && l[0].words == "Token ends in 11 days")
    }

    @Test func siteNotReadYet() {
        let l = line(reads([site("acme.atlassian.net", read: nil)], readAt: nil))
        #expect(l[0].tone == .off && l[0].words == "Not read yet")
    }

    @Test func siteTagsKeepWholeNameWhereTwoBeginAlike() {
        let l = line(reads([site("acme.atlassian.net"), site("acme.example.com")]))
        #expect(l.map(\.tag) == ["acme.atlassian.net", "acme.example.com"])
    }

    // MARK: notices

    private func notices(_ r: JiraMachineReads, state: JiraStore.State = .connected, gated: Bool = false,
                         counts: [String: Int] = [:]) -> [JiraNotice] {
        JiraHealth.notices(r, state: state, gated: gated, counts: counts, now: now, calendar: calendar)
    }

    @Test func noticeForARefusedSiteHasRenew() {
        let r = reads([site("acme.atlassian.net"), refusedNimbus], activity: [failed("nimbus.atlassian.net", "2026-11-02T08:50:00Z")])
        let n = notices(r, counts: ["nimbus.atlassian.net": 1])
        #expect(n.count == 1)
        #expect(n[0].tone == .bad && n[0].renew)
        #expect(n[0].strong == "nimbus.atlassian.net refused the token at 08:50.")
        #expect(n[0].text == "Its 1 issue shows as read then, and Luna sends it nothing. Luna tries again at 10:20.")
    }

    @Test func noticeSaysIssuesInPlural() {
        let r = reads([site("acme.atlassian.net"), refusedNimbus], activity: [failed("nimbus.atlassian.net", "2026-11-02T08:50:00Z")])
        #expect(notices(r, counts: ["nimbus.atlassian.net": 3])[0].text.hasPrefix("Its 3 issues show as read then"))
    }

    @Test func noticeForAnExpiredTokenHasRenew() {
        let r = reads([site("acme.atlassian.net"), site("nimbus.atlassian.net", problem: "expired", code: "expired")])
        let n = notices(r)
        #expect(n.count == 1 && n[0].renew)
    }

    @Test func noticeForUnreachableAndRateLimitHasNoRenew() {
        let r = reads([site("a.atlassian.net", problem: "timeout", code: "unreachable"),
                       site("b.atlassian.net", problem: "429", code: "rate_limited", backoff: "2026-11-02T10:20:00Z"),
                       site("c.atlassian.net")])
        let n = notices(r)
        #expect(n.count == 2)
        #expect(n.allSatisfy { !$0.renew })
        #expect(n[1].tone == .warn && n[1].text.hasSuffix("Luna tries again at 10:20."))
    }

    @Test func noticeNoneWhenSitesAreWell() {
        #expect(notices(reads([site("acme.atlassian.net"), site("nimbus.atlassian.net", expires: "2026-11-13T00:00:00Z")])).isEmpty)
    }

    @Test func noticeEverySiteFailingSaysJiraCantBeRead() {
        let r = reads([refusedNimbus, site("acme.atlassian.net", problem: "timeout", code: "unreachable")])
        let n = notices(r, state: .failed("every site refused or timed out"))
        #expect(n.count == 1)
        #expect(n[0].strong == "Jira can't be read: every site refused or timed out.")
        #expect(n[0].text == "The list shows what was read at 10:09. Luna tries again by itself.")
        #expect(n[0].renew)
    }

    @Test func noticeNoneWhenGated() {
        #expect(notices(reads([refusedNimbus, site("acme.atlassian.net", code: "unreachable")]), gated: true).isEmpty)
    }

    // MARK: popover

    private func project(_ key: String, site: String, intake: String = "", every: Int? = nil, polled: String? = nil, error: String? = nil,
                         comments: String? = nil, statuses: [String: String] = [:]) -> JiraProjectSettings {
        var p = JiraProjectSettings(projectKey: key)
        p.site = site
        p.intakeJQL = intake
        p.intakeEverySecs = every
        p.intakePolledAt = polled.map(at)
        p.intakeError = error
        p.comments = comments
        p.statuses = statuses
        return p
    }

    private func pop(_ r: JiraMachineReads, gated: Bool = false, counts: [String: Int] = [:], matched: [String: Int] = [:],
                     started: Bool = false) -> [JiraPopoverSite] {
        JiraHealth.popover(r, gated: gated, counts: counts, matched: matched, now: now, calendar: calendar, started: started)
    }

    @Test func popoverGatedHasOneEntry() {
        let p = pop(reads([site("acme.atlassian.net"), refusedNimbus]), gated: true)
        #expect(p.count == 1 && p[0].site == "The Harness" && p[0].status == "offline" && p[0].tone == .bad)
        #expect(p[0].alert?.strong == "Luna can't reach the Harness.")
        #expect(p[0].alert?.text == "Jira lives there, so nothing is read or sent. Luna tries again by itself.")
        #expect(p[0].facts.isEmpty)
    }

    @Test func popoverSiteListsAsReadIntakeMovesComments() {
        var acme = site("acme.atlassian.net")
        acme.account = JiraAccount(accountId: "u1", displayName: "Higor Alves", email: nil, timeZone: "America/Sao_Paulo")
        var r = reads([acme])
        let id = UUID()
        r.projects[id] = project("PLAT", site: "acme.atlassian.net", intake: "assignee = me", every: 300, polled: "2026-11-02T10:13:00Z",
                                 comments: "milestones", statuses: ["triage": "In refinement", "approved": "Ready", "build": "In progress",
                                                                    "verify": "In review", "ship": "In review", "done": "Done"])
        let p = pop(r, counts: ["acme.atlassian.net": 7], matched: ["PLAT": 2])[0]
        #expect(p.tone == .ok && p.status == "read 3 m ago" && p.alert == nil)
        let f = Dictionary(p.facts.map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a })
        // The city comes from `JiraInbox.city`, which the system's zone names decide.
        #expect(f["As"]?.value == "Higor Alves · \(JiraInbox.city("America/Sao_Paulo") ?? "") time")
        #expect(f["Read"]?.value == "3 m ago · 7 issues")
        #expect(f["Intake"]?.value == "PLAT · every 5 min · last 10:13, 2 matched")
        #expect(f["PLAT moves"]?.chips == ["Triage → In refinement", "Plan → Ready", "Build → In progress", "Verify → In review",
                                           "Ship → In review", "Done → Done"])
        #expect(f["Comments"]?.value == "At milestones")
        #expect(p.facts.map(\.label) == ["As", "Read", "Intake", "PLAT moves", "Comments"])
    }

    @Test func popoverIntakeFailedAndNoneSet() {
        var r = reads([site("acme.atlassian.net"), site("nimbus.atlassian.net")])
        r.projects[UUID()] = project("PLAT", site: "acme.atlassian.net", intake: "x", polled: "2026-11-02T10:13:00Z", error: "bad JQL")
        let p = pop(r)
        #expect(p[0].facts.first { $0.label == "Intake" }?.value == "PLAT · failed at 10:13: bad JQL")
        #expect(p[1].facts.first { $0.label == "Intake" }?.value == "none set")
        #expect(p[1].facts.contains { $0.label == "Comments" } == false)
    }

    @Test func popoverCommentsWords() {
        func words(_ c: String?) -> String? {
            var r = reads([site("acme.atlassian.net")])
            r.projects[UUID()] = project("PLAT", site: "acme.atlassian.net", comments: c)
            return pop(r)[0].facts.first { $0.label == "Comments" }?.value
        }
        #expect(words(nil) == "At milestones")
        #expect(words("gates") == "At every gate")
        #expect(words("none") == "Never")
    }

    @Test func popoverRefusedSiteHasAlertWithRenew() {
        let r = reads([refusedNimbus], activity: [failed("nimbus.atlassian.net", "2026-11-02T08:50:00Z")])
        let p = pop(r, counts: ["nimbus.atlassian.net": 1])[0]
        #expect(p.tone == .bad && p.status == "refused the token" && p.alert?.renew == true)
    }

    @Test func popoverTokenEndsHasWarnAlert() {
        let p = pop(reads([site("nimbus.atlassian.net", expires: "2026-11-13T00:00:00Z")]))[0]
        #expect(p.tone == .warn && p.status == "token ends Nov 13")
        #expect(p.alert?.strong == "The token ends in 11 days.")
        #expect(p.alert?.text == "After that, Luna can't read or write this site.")
        #expect(p.alert?.renew == true)
    }

    @Test func popoverReadingOnlyOnFirstReadOrWhenStarted() {
        let r = reads([site("acme.atlassian.net")], reading: true)
        #expect(pop(r)[0].status == "read 3 m ago")
        #expect(pop(r, started: true)[0].status == "reading…")
        let first = reads([site("acme.atlassian.net", read: nil)], reading: true, readAt: nil)
        #expect(pop(first)[0].status == "reading…" && pop(first)[0].tone == .reading)
    }

    @Test func popoverFoot() {
        let r = reads([site("acme.atlassian.net")])
        #expect(JiraHealth.popoverFoot(r, gated: false, calendar: calendar) == "Luna reads Jira every 5 minutes and when the Harness says it changed.")
        #expect(JiraHealth.popoverFoot(r, gated: true, calendar: calendar) == "Last read 10:09")
    }

    // MARK: band

    private func band(_ view: JiraView, _ f: JiraBandFacts, _ state: JiraBandState = .live) -> String {
        JiraHealth.band(view, f, state: state, now: now, calendar: calendar)
    }

    @Test func bandNonLiveStates() {
        #expect(band(.assigned, JiraBandFacts(), .offline) == "Harness offline")
        #expect(band(.assigned, JiraBandFacts(), .notConnected) == "Not connected")
        #expect(band(.assigned, JiraBandFacts(), .firstRead(sites: 2)) == "Reading your issues on 2 sites…")
        #expect(band(.assigned, JiraBandFacts(), .firstRead(sites: 1)) == "Reading your issues on 1 site…")
    }

    @Test func bandNeeds() {
        let f = JiraBandFacts(needs: 3, refused: 1, waiting: 1, triage: 1)
        #expect(band(.needs, f) == "3 need you · 1 move refused · 1 waits on you · 1 to triage")
        #expect(band(.needs, JiraBandFacts(needs: 1, triage: 1)) == "1 needs you · 1 to triage")
        #expect(band(.needs, JiraBandFacts()) == "Nothing needs you")
    }

    @Test func bandChanged() {
        let seen = at("2026-11-02T09:12:00Z")
        #expect(band(.changed, JiraBandFacts(changed: 9, seenAt: seen)) == "9 since you looked at 09:12 · by Luna, the intake and people")
        #expect(band(.changed, JiraBandFacts(changed: 9)) == "9 in the last day · by Luna, the intake and people")
        #expect(band(.changed, JiraBandFacts(changed: 0, seenAt: seen)) == "Nothing since you looked at 09:12")
        #expect(band(.changed, JiraBandFacts(changed: 9, keepsActivity: false)) == "Update the Harness to see what Luna did")
    }

    @Test func bandAssignedAndProject() {
        let f = JiraBandFacts(open: 8, sites: 2, onBoard: 5, needs: 2)
        #expect(band(.assigned, f) == "8 open on 2 sites · 5 on the board · 2 need you")
        #expect(band(.project("PLAT"), f) == "8 open on 2 sites · 5 on the board · 2 need you")
        #expect(band(.assigned, JiraBandFacts(open: 1, sites: 1, needs: 0)) == "1 open on 1 site")
        #expect(band(.assigned, JiraBandFacts()) == "Nothing open")
    }

    @Test func bandIntake() {
        #expect(band(.intake, JiraBandFacts(matched: 2, inIntake: 1, brief: 1)) == "2 the intakes matched · 1 in Intake · 1 asked for a brief")
        #expect(band(.intake, JiraBandFacts(matched: 2)) == "2 the intakes matched")
    }

    @Test func bandLinked() {
        #expect(band(.linked, JiraBandFacts(waiting: 2, tickets: 5, running: 3)) == "5 tickets carry an issue · 3 run · 2 wait on you")
        #expect(band(.linked, JiraBandFacts(tickets: 1)) == "1 ticket carries an issue")
    }

    @Test func bandDueThisWeek() {
        #expect(band(.dueThisWeek, JiraBandFacts(due: 4, dueToday: 1)) == "4 due by Sunday · 1 today · none overdue")
        #expect(band(.dueThisWeek, JiraBandFacts(due: 4, overdue: 2)) == "4 due by Sunday · 2 overdue")
        #expect(band(.dueThisWeek, JiraBandFacts()) == "Nothing due by Sunday")
    }

    @Test func bandFound() {
        #expect(band(.found, JiraBandFacts()) == "Found")
    }
}
