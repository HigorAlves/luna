import Testing
import Foundation
@testable import Luna

/// A row's second line, its button, its dot, and the ticket's next move in Jira. Today is Sunday 1 November 2026, 09:00 in São Paulo.
struct JiraStoryTests {
    typealias F = JiraFixture

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = F.zone
        return c
    }

    private func ago(_ seconds: TimeInterval) -> Date { F.now.addingTimeInterval(-seconds) }

    private func facts(_ board: Board = F.board, sites: [JiraSiteFacts] = [], seenAt: Date? = nil) -> JiraStoryFacts {
        JiraStoryFacts(board: board, sites: sites, seenAt: seenAt, now: F.now, calendar: calendar, timeZone: F.zone)
    }

    private func ticket(_ key: String, in board: Board = F.board) -> BoardTask {
        board.tasks.first { $0.jira?.key == key }!
    }

    /// The row of a linked issue, as `JiraInbox` carries it by the ticket's id.
    private func row(_ issue: JiraIssue, ticket: BoardTask? = nil) -> JiraIssueItem {
        var issue = issue
        issue.ticketId = ticket?.id
        return JiraIssueItem(issue: issue, ticket: nil)
    }

    private func line(_ item: JiraIssueItem, _ facts: JiraStoryFacts) -> JiraLine {
        JiraStory.line(item, ticket: facts.ticket(of: item), facts: facts)
    }

    private func event(_ kind: JiraActivityKind = .moved, by: JiraActivityBy = .machine, text: String = "Luna moved it to In review",
                       strong: String? = "In review", at: Date, tone: JiraTone = .plain) -> JiraEventFact {
        JiraEventFact(kind: kind, by: by, text: text, strong: strong, at: at, tone: tone)
    }

    private func comment(by author: String, mine: Bool = false, at: Date) -> JiraCommentFacts {
        JiraCommentFacts(count: 1, last: .init(author: author, authorId: nil, at: at, mine: mine, excerpt: "Looks right"))
    }

    private func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// A board with the PLAT-412 ticket changed by `edit`.
    private func board(editing key: String = "PLAT-412", _ edit: (inout BoardTask) -> Void) -> Board {
        var b = F.board
        let i = b.tasks.firstIndex { $0.jira?.key == key }!
        edit(&b.tasks[i])
        return b
    }

    // MARK: The line's order

    @Test func aFailingSiteBeatsEverything() {
        var issue = F.assigned[0]
        issue.lastEvent = event(at: ago(3600))
        let b = board { $0.jira?.blocked = .init(wanted: "In review", current: nil, why: "Fix version", at: nil) }
        // The machine's own sentence names the site; the row words it from the code.
        var site = JiraSiteFacts(site: "acme.atlassian.net", readAt: ago(10 * 60), problem: "acme.atlassian.net refused the token (401).", isRefused: true)
        site.problemCode = "unauthorized"
        let f = facts(b, sites: [site])
        let l = line(row(issue, ticket: ticket("PLAT-412", in: b)), f)
        #expect(l == JiraLine(text: "acme refused the token: as read 08:50", tone: .stale))
    }

    @Test func theImportFailureBeatsTheSite() {
        var f = facts(sites: [JiraSiteFacts(site: "acme.atlassian.net", problem: "refused the token")])
        f.importFailure = JiraFailure(id: "acme.atlassian.net/PAN-77", words: "the issue is gone")
        let item = row(F.assigned[5])
        #expect(line(item, f) == JiraLine(text: "Couldn't read it for Import: the issue is gone", tone: .bad))
        #expect(line(row(F.assigned[1]), f).tone != .bad, "another row keeps its own line")
    }

    @Test func aRefusedMoveBeatsAGate() {
        var issue = F.assigned[0]
        issue.lastEvent = event(.moveRefused, text: "Luna couldn't move it to In review: Jira asks for Fix version", strong: "In review", at: ago(1800), tone: .warn)
        let b = board {
            $0.jira?.blocked = .init(wanted: "In review", current: nil, why: "Fix version", at: nil)
            $0.machine = BoardMachineFacts(ticketId: "t", state: "awaiting_approval", words: "plan")
        }
        let l = line(row(issue, ticket: ticket("PLAT-412", in: b)), facts(b))
        #expect(l.text == "Luna couldn't move it to In review: Jira asks for Fix version")
        #expect(l.tone == .warn)
        #expect(l.at == "08:30")
    }

    @Test func aBlockWithoutAnEventIsWordedByTheApp() {
        let b = board { $0.jira?.blocked = .init(wanted: "In review", current: nil, why: "Fix version", at: nil) }
        let l = line(row(F.assigned[0], ticket: ticket("PLAT-412", in: b)), facts(b))
        #expect(l == JiraLine(text: "Luna couldn't move it to In review: Fix version", strong: "In review", tone: .warn))
    }

    @Test func aGateIsWhatNeedsYou() {
        let b = board { $0.machine = BoardMachineFacts(ticketId: "t", state: "awaiting_approval", words: "plan") }
        let item = row(F.assigned[0], ticket: ticket("PLAT-412", in: b))
        let l = line(item, facts(b))
        #expect(l == JiraLine(text: "Plan ready for your review", tone: .warn))
        #expect(JiraStory.action(item, need: JiraStory.need(item, ticket: ticket("PLAT-412", in: b))) == .openTicket)
    }

    @Test func aStoppedTicketIsBad() {
        let b = board {
            var m = BoardMachineFacts(ticketId: "t", state: "escalated", words: "stopped")
            m.reason = "tests keep failing"
            $0.machine = m
        }
        let l = line(row(F.assigned[0], ticket: ticket("PLAT-412", in: b)), facts(b))
        #expect(l.tone == .bad)
        #expect(l.text.hasPrefix("Stopped"))
    }

    @Test func aTicketInIntakeAsksForTriage() {
        let b = board(editing: "PLAT-421") { $0.columnId = BoardStage.intake.rawValue }
        let l = line(row(F.assigned[3], ticket: ticket("PLAT-421", in: b)), facts(b))
        #expect(l == JiraLine(text: "Intake took it in: triage it on the board", tone: .warn))
    }

    @Test func theNewestOfEventCommentAndUpdatedWins() {
        var issue = F.assigned[1]
        let t = ticket("PLAT-405")
        issue.lastEvent = event(at: ago(3600))
        issue.commentFacts = comment(by: "Jordan Reyes", at: ago(7200))
        issue.updated = iso(ago(86_400))
        #expect(line(row(issue, ticket: t), facts()) == JiraLine(text: "Luna moved it to In review", strong: "In review", at: "08:00"))

        issue.commentFacts = comment(by: "Jordan Reyes", at: ago(1800))
        #expect(line(row(issue, ticket: t), facts()) == JiraLine(text: "Jordan Reyes commented", at: "08:30"))

        issue.lastEvent = event(at: ago(3 * 86_400))
        issue.commentFacts = comment(by: "Jordan Reyes", mine: true, at: ago(1800))
        issue.updated = iso(ago(86_400))
        #expect(line(row(issue, ticket: t), facts()) == JiraLine(text: "Updated in Jira", at: "yesterday"), "your own comment says nothing")
    }

    @Test func aQuietRowSaysForHowLong() {
        var issue = F.assigned[1]
        issue.updated = iso(ago(12 * 86_400))
        let l = line(row(issue, ticket: ticket("PLAT-405")), facts())
        #expect(l == JiraLine(text: "No change in Jira for 12 days"))
        #expect(l.at == nil)
    }

    @Test func aDoneRowSaysItsLastEventElseDoneInJira() {
        let issue = F.done[0]
        #expect(line(row(issue), facts()) == JiraLine(text: "Done in Jira"))
        var moved = issue
        moved.lastEvent = event(text: "Luna closed it", strong: nil, at: ago(3600))
        #expect(line(row(moved), facts()) == JiraLine(text: "Luna closed it", at: "08:00"))
    }

    // MARK: Action, dot, change

    @Test func theActionIsWhatTheRowCanDo() {
        let linked = row(F.assigned[1], ticket: ticket("PLAT-405"))
        #expect(JiraStory.action(linked, need: .refused) == .move)
        #expect(JiraStory.action(linked, need: .waiting) == .openTicket)
        #expect(JiraStory.action(linked, need: .triage) == .openTicket)
        #expect(JiraStory.action(linked, need: nil) == nil)
        #expect(JiraStory.action(row(F.assigned[5]), need: nil) == .importIssue)
        #expect(JiraStory.action(row(F.done[0]), need: nil) == nil)
    }

    @Test func theStoryHoldsTheRowsFacts() {
        var f = facts()
        f.importing = "acme.atlassian.net/PAN-77"
        let s = JiraStory.story(row(F.assigned[5]), f)
        #expect(s.run == nil)
        #expect(s.action == .importIssue)
        #expect(s.importing)
        #expect(!JiraStory.story(row(F.assigned[1], ticket: ticket("PLAT-405")), f).importing)
    }

    @Test func aMachineEventAfterTheMarkChanged() {
        var issue = F.assigned[0]
        issue.lastEvent = event(at: ago(3600))
        #expect(JiraStory.changed(issue, seenAt: ago(7200), now: F.now))
        #expect(!JiraStory.changed(issue, seenAt: ago(1800), now: F.now))
    }

    @Test func yourOwnEventIsNotAChange() {
        var issue = F.assigned[0]
        issue.lastEvent = event(by: .person, at: ago(3600))
        #expect(!JiraStory.changed(issue, seenAt: ago(7200), now: F.now))
    }

    @Test func someonesCommentAfterTheMarkChangedButYoursDidNot() {
        var issue = F.assigned[0]
        issue.commentFacts = comment(by: "Jordan Reyes", at: ago(3600))
        #expect(JiraStory.changed(issue, seenAt: ago(7200), now: F.now))
        issue.commentFacts = comment(by: "Higor Alves", mine: true, at: ago(3600))
        #expect(!JiraStory.changed(issue, seenAt: ago(7200), now: F.now))
    }

    @Test func withNoMarkChangedMeansTheLastDay() {
        var issue = F.assigned[0]
        issue.lastEvent = event(at: ago(23 * 3600))
        #expect(JiraStory.changed(issue, seenAt: nil, now: F.now))
        issue.lastEvent = event(at: ago(25 * 3600))
        #expect(!JiraStory.changed(issue, seenAt: nil, now: F.now))
    }

    // MARK: The next move

    private var mapped: JiraProjectSettings {
        var s = F.platform
        s.setStatus("Waiting for info", for: .waiting)
        s.setStatus("Blocked", for: .blocked)
        return s
    }

    @Test func shipMovesToDoneWhenThePRMerges() {
        let m = JiraStory.nextMove(stage: .ship, run: .idle, refused: false, issueStatus: "In review", settings: mapped)
        #expect(m == JiraNextMove(text: "When the PR merges, Luna moves it to Done.", strong: "Done"))
    }

    @Test func buildMovesToTheNextStagesStatus() {
        let m = JiraStory.nextMove(stage: .build, run: .work, refused: false, issueStatus: "In progress", settings: mapped)
        #expect(m == JiraNextMove(text: "When Verify starts, Luna moves it to In review.", strong: "In review"))
    }

    @Test func aStoppedTicketMovesBackWhenItRunsAgain() {
        let m = JiraStory.nextMove(stage: .build, run: .stop, refused: false, issueStatus: "Blocked", settings: mapped)
        #expect(m == JiraNextMove(text: "When it runs again, Luna moves it to In progress.", strong: "In progress"))
    }

    @Test func aWaitingTicketMovesBackWhenYouAnswer() {
        let m = JiraStory.nextMove(stage: .triage, run: .wait, refused: false, issueStatus: "Waiting for info", settings: mapped)
        #expect(m == JiraNextMove(text: "When you answer, Luna moves it to In refinement.", strong: "In refinement"))
    }

    @Test func aRefusedMoveWaitsForAPerson() {
        let m = JiraStory.nextMove(stage: .build, run: .idle, refused: true, issueStatus: "In progress", settings: mapped)
        #expect(m == JiraNextMove(text: "When you move it, Luna checks again at the next stage.", strong: nil))
    }

    @Test func nothingIsLeftWhenDoneOrNotLinked() {
        #expect(JiraStory.nextMove(stage: .done, run: .done, refused: false, issueStatus: "Done", settings: mapped) == nil)
        #expect(JiraStory.nextMove(stage: .build, run: .work, refused: false, issueStatus: "In progress", settings: JiraProjectSettings()) == nil)
    }

    @Test func eachStageSaysWhenItMoves() {
        var s = JiraProjectSettings(projectKey: "PLAT")
        for stage in JiraInbox.steps { s.setStatus("S-\(stage.rawValue)", for: stage) }
        let words: [(BoardStage, String)] = [
            (.intake, "When Triage starts"), (.triage, "When the plan is ready"), (.plan, "When the build starts"),
            (.build, "When Verify starts"), (.verify, "When Evidence starts"), (.evidence, "When the PR opens"), (.ship, "When the PR merges"),
        ]
        for (stage, when) in words {
            let m = JiraStory.nextMove(stage: stage, run: .idle, refused: false, issueStatus: nil, settings: s)
            #expect(m?.text.hasPrefix(when + ", Luna moves it to S-") == true, "\(stage)")
        }
    }

    // MARK: Comments, branch, time

    @Test func commentsLineSaysThePolicy() {
        var s = JiraProjectSettings(projectKey: "PLAT")
        #expect(JiraStory.commentsLine(s) == "Luna comments at milestones: picked up, PR opened, shipped.")
        s.comments = "milestones"
        #expect(JiraStory.commentsLine(s) == "Luna comments at milestones: picked up, PR opened, shipped.")
        s.comments = "gates"
        #expect(JiraStory.commentsLine(s) == "Luna comments at milestones and at every gate.")
        s.comments = "none"
        #expect(JiraStory.commentsLine(s) == "Luna doesn't comment on it.")
        #expect(JiraStory.commentsLine(JiraProjectSettings()) == nil)
    }

    @Test func branchLineForABranchMadeAndForThePattern() {
        let made = JiraStory.branchLine(ticket: ticket("PLAT-412"), issue: F.assigned[0], settings: F.platform)
        #expect(made == "Linked for good: the branch bug/PLAT-412 uses its key")
        let pattern = JiraStory.branchLine(ticket: ticket("PLAT-405"), issue: F.assigned[1], settings: F.platform)
        #expect(pattern == "Branch task/PLAT-405 · Jira lists the PR under the issue. The link stays while the branch uses its key.")
        #expect(JiraStory.branchLine(ticket: nil, issue: F.assigned[1], settings: JiraProjectSettings()) == nil)
    }

    @Test func atSaysTheTimeTheDayOrTheDate() {
        let c = calendar
        #expect(JiraStory.at(ago(3600), now: F.now, calendar: c) == "08:00")
        #expect(JiraStory.at(ago(86_400), now: F.now, calendar: c) == "yesterday")
        #expect(JiraStory.at(F.tuesday, now: F.now, calendar: c) == "Tue")
        #expect(JiraStory.at(ago(12 * 86_400), now: F.now, calendar: c) == "Oct 20")
    }
}
