import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaDesign

struct JiraGroupsTests {
    typealias F = JiraFixture
    private let site = "acme.atlassian.net"

    /// The study's world with what the groups need: PLAT-405 refused by Jira, PLAT-418 waits on you,
    /// PLAT-440 in Intake with a ticket, PLAT-441 asked for a brief, PLAT-442 not taken, PLAT-450 overdue.
    private func world() -> (inputs: JiraInputs, facts: JiraStoryFacts) {
        var inputs = F.inputs
        inputs.assigned.append(F.issue("PLAT-450", "Release notes", status: "To do", .new, type: "Task", due: "2026-10-30"))
        var brief = F.issue("PLAT-441", "Settings search", status: "To do", .new, type: "Story")
        brief.lastEvent = JiraEventFact(kind: .intakeBrief, by: .intake, text: "the intake asked for a brief", at: F.now, tone: .plain)
        inputs.intake = inputs.intake.map { $0.key == "PLAT-441" ? brief : $0 } + [F.issue("PLAT-442", "Sound pack", status: "To do", .new, type: "Task")]
        var board = inputs.board
        let refused = board.tasks.firstIndex { $0.jira?.key == "PLAT-405" }!
        board.tasks[refused].jira?.blocked = JiraLink.Block(wanted: "In review", current: "In progress", why: "Needs a reviewer", at: nil)
        let waiting = board.tasks.firstIndex { $0.jira?.key == "PLAT-418" }!
        board.tasks[waiting].machine = BoardMachineFacts(ticketId: "t47", state: "awaiting_approval", words: "waits", waitingOnYou: true)
        var taken = BoardTask(number: 49, title: "Notch shows the wrong buddy after sleep", columnId: BoardStage.intake.rawValue, order: 49)
        taken.projectId = F.luna.id
        taken.jira = JiraLink(key: "PLAT-440", url: "https://acme.atlassian.net/browse/PLAT-440", issueType: "Bug", status: "To do")
        board.tasks.append(taken)
        inputs.board = board
        return (inputs, JiraStoryFacts(board: board, now: F.now, zones: [site: F.zone], timeZone: F.zone))
    }

    private func rows(_ view: JiraView, _ inputs: JiraInputs) -> [JiraIssueItem] {
        JiraInbox.rows(view, inputs, now: F.now, timeZone: F.zone)
    }

    private func groups(_ view: JiraView, grouping: JiraGrouping = .luna, query: String = "", project: String? = nil,
                        site: String? = nil, facts: JiraStoryFacts? = nil) -> [JiraGroup] {
        let w = world()
        return JiraGroups.groups(view, rows: rows(view, w.inputs), grouping: grouping, facts: facts ?? w.facts,
                                 query: query, project: project, site: site)
    }

    private func keys(_ group: JiraGroup?) -> [String] { group?.rows.map(\.issue.key) ?? [] }

    @Test func assignedGroupsByLunasWork() {
        let g = groups(.assigned)
        #expect(g.map(\.kind) == [.needs, .luna, .offBoard, .done])
        #expect(g.map(\.title) == ["Needs you", "Luna is on it", "Not on the board", "Done this week"])
        #expect(g.map(\.why) == [nil, "moves in Jira as the ticket moves", "Import makes a ticket; Jira doesn't change", nil])
        #expect(g.map(\.tone) == [.warn, .plain, .plain, .faint])
        #expect(g.map(\.folded) == [false, false, false, true])
        #expect(keys(g[0]) == ["PLAT-405", "PLAT-418"])
        #expect(keys(g[1]) == ["PLAT-412", "PLAT-399", "PLAT-421"], "the machine's order inside a group")
        #expect(keys(g[2]) == ["PAN-77", "PLAT-430", "PLAT-450"])
        #expect(g[3].rows.count == 4)
    }

    @Test func onTheBoardHasNoNotOnTheBoardGroup() {
        let g = groups(.linked)
        #expect(g.map(\.kind) == [.needs, .luna])
        #expect(keys(g[0]) == ["PLAT-405", "PLAT-418", "PLAT-440"])
        #expect(keys(g[1]) == ["PLAT-412", "PLAT-399", "PLAT-421"])
    }

    @Test func projectAndFoundGroupLikeAssigned() {
        #expect(groups(.project("PAN")).map(\.kind) == [.offBoard])
        #expect(groups(.project("PLAT")).map(\.kind) == [.needs, .luna, .offBoard, .done])
    }

    @Test func needsYouSplitsByWhyAndLeavesDoneOut() {
        let g = groups(.needs)
        #expect(g.map(\.kind) == [.refused, .waiting, .triage])
        #expect(g.map(\.title) == ["Moves Jira refused", "Tickets that wait on you", "Taken in, to triage"])
        #expect(g.map(\.why) == ["Luna can't move these until a person does", "a plan to approve, a question, a review",
                                 "the intake made the ticket; you start it"])
        #expect(g.allSatisfy { $0.tone == .warn })
        #expect(g.map(keys) == [["PLAT-405"], ["PLAT-418"], ["PLAT-440"]])
        #expect(!g.flatMap(\.rows).contains { $0.issue.key.hasPrefix("PLAT-38") })
    }

    @Test func aDoneTicketIsNotInNeedsYou() {
        var w = world()
        let i = w.inputs.board.tasks.firstIndex { $0.jira?.key == "PLAT-405" }!
        w.inputs.board.tasks[i].completedAt = F.now
        let g = JiraGroups.groups(.needs, rows: rows(.needs, w.inputs), grouping: .luna, facts: JiraStoryFacts(board: w.inputs.board, now: F.now, zones: [site: F.zone], timeZone: F.zone))
        #expect(!g.flatMap(\.rows).contains { $0.issue.key == "PLAT-405" })
    }

    @Test func fromIntakeSplitsInIntakeBriefAndNotTaken() {
        let g = groups(.intake)
        #expect(g.map(\.kind) == [.inIntake, .brief, .notTaken])
        #expect(g.map(\.title) == ["In Intake", "Asked for a brief", "Not on the board"])
        #expect(g.map(\.why) == ["the machine made the ticket", "no ticket yet; the intake commented in Jira", "the intake read it; nothing was made yet"])
        #expect(g.map(keys) == [["PLAT-440"], ["PLAT-441"], ["PLAT-442"]])
    }

    @Test func dueThisWeekSplitsOverdueTodayAndWeek() {
        let g = groups(.dueThisWeek)
        #expect(g.map(\.kind) == [.overdue, .today, .week])
        #expect(g.map(\.title) == ["Overdue", "Due today", "Due this week"])
        #expect(g.map(\.tone) == [.warn, .warn, .plain])
        #expect(g.map(keys) == [["PLAT-450"], ["PLAT-412"], ["PLAT-405"]])
    }

    @Test func theDueDayIsCountedInTheRowsSiteZone() {
        // 22:00 on the 1st in São Paulo is the 2nd in UTC.
        let late = Date(timeIntervalSince1970: 1_793_581_200)
        let utc = TimeZone(identifier: "UTC")!
        let board = world().facts.board
        let inSite = JiraStoryFacts(board: board, now: late, zones: [site: F.zone], timeZone: utc)
        let inMac = JiraStoryFacts(board: board, now: late, zones: [:], timeZone: utc)
        #expect(keys(groups(.dueThisWeek, facts: inSite).first { $0.kind == .today }) == ["PLAT-412"])
        #expect(keys(groups(.dueThisWeek, facts: inMac).first { $0.kind == .overdue }) == ["PLAT-412", "PLAT-450"])
    }

    @Test func jiraStatusGroupsComeFromTheSections() {
        let g = groups(.assigned, grouping: .jira)
        #expect(g.map(\.kind) == [.progress, .todo, .done])
        #expect(g.map(\.title) == ["In progress", "To do", "Done this week"])
        #expect(g.map(\.folded) == [false, false, true])
        #expect(keys(g[0]) == ["PLAT-412", "PLAT-405", "PLAT-399"])
        #expect(g[2].tone == .faint)
    }

    @Test func dueByJiraStatusHasNoDone() {
        let g = groups(.dueThisWeek, grouping: .jira)
        #expect(g.map(\.kind) == [.progress, .todo])
        #expect(keys(g[1]) == ["PLAT-450"])
    }

    @Test func changedHasNoGroupsAndNeedsKeepsItsOwn() {
        #expect(groups(.changed).isEmpty)
        #expect(groups(.needs, grouping: .jira).map(\.kind) == [.refused, .waiting, .triage])
    }

    @Test func theSearchTheFilterAndTheSiteNarrowAndEmptyGroupsGoAway() {
        #expect(groups(.assigned, query: "codex").map(\.kind) == [.needs, .luna])
        #expect(groups(.assigned, project: "PAN").map(\.kind) == [.offBoard])
        #expect(groups(.assigned, site: "nimbus.atlassian.net").isEmpty)
        #expect(groups(.assigned, query: "nothing like it").isEmpty)
        #expect(groups(.assigned, grouping: .jira, query: "codex").map(\.kind) == [.progress])
    }

    @Test func orderSkipsAFoldedGroupUntilItIsOpened() {
        let g = groups(.assigned)
        #expect(JiraGroups.order(g, toggled: []).count == 8)
        #expect(JiraGroups.order(g, toggled: [.done]).count == 12)
        #expect(JiraGroups.order(g, toggled: [.needs]).first == "acme.atlassian.net/PLAT-412")
        #expect(JiraGroups.isOpen(g[0], toggled: []) && !JiraGroups.isOpen(g[0], toggled: [.needs]))
        #expect(!JiraGroups.isOpen(g[3], toggled: []) && JiraGroups.isOpen(g[3], toggled: [.done]))
    }

    @Test func theSidebarCounts() {
        let w = world()
        let counts = JiraGroups.counts(w.inputs, facts: w.facts)
        #expect(counts[.needs] == 3, "a refused move, a wait and a triage")
        #expect(counts[.assigned] == 8, "open issues only")
        #expect(counts[.intake] == 3)
        #expect(counts[.linked] == 6)
        #expect(counts[.dueThisWeek] == 3)
        #expect(counts[.changed] == nil, "the feed counts it")
    }

    @Test func theBandOffersGroupingForFiveViews() {
        for v in [JiraView.assigned, .linked, .dueThisWeek, .project("PLAT"), .found] { #expect(JiraGroups.offersGrouping(v)) }
        for v in [JiraView.needs, .changed, .intake] { #expect(!JiraGroups.offersGrouping(v)) }
        #expect(JiraGrouping.luna.label == "Luna's work" && JiraGrouping.jira.label == "Jira status")
        #expect(JiraGrouping.luna.short == "Luna" && JiraGrouping.jira.short == "Jira")
    }
}
