import Testing
import Foundation
@testable import Luna
import LunaCore
import LunaDesign

/// What the app keeps of what the Harness sends of Jira: the link's site and refusal, the run, why a row needs you, the views.
struct JiraModelsTests {
    typealias F = JiraFixture

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func ticket(_ stage: BoardStage, _ machine: BoardMachineFacts? = nil) -> BoardTask {
        var t = BoardTask(number: 1, title: "Notch keeps asking", columnId: stage.rawValue, order: 0)
        t.machine = machine
        return t
    }

    private func facts(_ state: String, words: String = "building", running: Bool = false, queued: Bool = false,
                       waiting: Bool = false, reason: String? = nil) -> BoardMachineFacts {
        var m = BoardMachineFacts(ticketId: "t1", state: state, words: words)
        m.running = running; m.queued = queued; m.waitingOnYou = waiting; m.reason = reason
        return m
    }

    private func row(facts: JiraTicketFacts? = nil) -> JiraIssueItem {
        var issue = F.assigned[0]
        issue.ticketFacts = facts
        return JiraIssueItem(issue: issue, ticket: nil)
    }

    private let block = JiraLink.Block(wanted: "Done", current: nil, why: "A required field is empty", at: nil)

    // MARK: The link

    @Test func aLinkFromBeforeReadsItsSiteFromItsPage() throws {
        let read = try decode(JiraLink.self, #"{"key":"PLAT-412","url":"https://Acme.atlassian.net/browse/PLAT-412"}"#)
        #expect(read.site == "acme.atlassian.net")
        #expect(read.blocked == nil)
        let named = try decode(JiraLink.self, #"{"key":"PLAT-412","url":"https://x.example/browse/PLAT-412","site":"acme.atlassian.net"}"#)
        #expect(named.site == "acme.atlassian.net", "the machine's site wins")
    }

    @Test func aLinkKeepsWhatJiraRefused() throws {
        let json = #"{"key":"PLAT-412","url":"https://acme.atlassian.net/browse/PLAT-412","blocked":{"wanted":"Done","current":"In review","why":"A required field is empty","at":"2026-11-01T10:00:00.000Z"}}"#
        let read = try decode(JiraLink.self, json)
        #expect(read.blocked?.wanted == "Done" && read.blocked?.current == "In review")
        #expect(read.blocked?.why == "A required field is empty")
        #expect(read.blocked?.date != nil)

        var task = ticket(.ship)
        task.jira = read
        let again = try JSONDecoder().decode(BoardTask.self, from: JSONEncoder().encode(task))
        #expect(again.jira == read)
        #expect(again.jira?.blocked?.at == "2026-11-01T10:00:00.000Z" && again.jira?.site == "acme.atlassian.net")
    }

    // MARK: The run

    @Test func theRunSaysWhatTheTicketDoes() {
        #expect(JiraStory.run(of: nil) == nil)
        var done = ticket(.done)
        done.completedAt = F.now
        #expect(JiraStory.run(of: done) == .done)
        #expect(JiraStory.run(of: ticket(.build, facts("failed", reason: "the tests failed"))) == .stop)
        #expect(JiraStory.run(of: ticket(.plan, facts("awaiting_approval", words: "waiting", waiting: true))) == .wait)
        #expect(JiraStory.run(of: ticket(.build, facts("building", running: true))) == .work)
        #expect(JiraStory.run(of: ticket(.build, facts("building", queued: true))) == .work)
        #expect(JiraStory.run(of: ticket(.intake)) == .wait)
        #expect(JiraStory.run(of: ticket(.build, facts("idle", words: "idle"))) == .idle)
    }

    @Test func theRunsWords() {
        #expect(JiraStory.runWords(of: ticket(.plan, facts("awaiting_approval", words: "waiting", waiting: true)))
                == "Waiting on you: plan ready for your review")
        #expect(JiraStory.runWords(of: ticket(.build, facts("failed", reason: "the tests failed"))) == "Stopped: the tests failed")
        #expect(JiraStory.runWords(of: ticket(.build, facts("building", running: true))) == "An agent is building")
        #expect(JiraStory.runWords(of: ticket(.intake)) == "In Intake: triage it on the board")
    }

    @Test func whyARowNeedsYou() {
        var refusedLink = ticket(.ship)
        refusedLink.jira = JiraLink(key: "PLAT-412", url: "https://acme.atlassian.net/browse/PLAT-412", blocked: block)
        #expect(JiraStory.need(row(), ticket: refusedLink) == .refused)
        let refusedFacts = JiraTicketFacts(taskId: nil, state: "awaiting_ship", stage: .ship, blocked: block, syncedAt: nil)
        #expect(JiraStory.need(row(facts: refusedFacts), ticket: nil) == .refused)
        #expect(JiraStory.need(row(), ticket: ticket(.plan, facts("awaiting_approval", words: "waiting", waiting: true))) == .waiting)
        #expect(JiraStory.need(row(), ticket: ticket(.build, facts("failed", reason: "x"))) == .waiting)
        #expect(JiraStory.need(row(), ticket: ticket(.intake)) == .triage)
        var done = ticket(.intake)
        done.completedAt = F.now
        #expect(JiraStory.need(row(), ticket: done) == nil)
        #expect(JiraStory.need(row(), ticket: nil) == nil)
    }

    // MARK: The views

    @Test func theSixViewsInTheStudysOrder() {
        #expect(JiraView.shown.map(\.label) == ["Needs you", "What changed", "Assigned to me", "From intake", "On the board", "Due this week"])
        #expect(JiraView.shown.map(\.symbol) == ["bell", "waveform.path.ecg", "person", "tray", "link", "flag"])
    }

    @Test func theFourListsStay() {
        #expect(JiraView.sidebar == [.assigned, .intake, .linked, .dueThisWeek])
    }

    @Test func needsYouAndWhatChangedHoldEveryOpenRowOnce() {
        let all = JiraInbox.rows(.needs, F.inputs, now: F.now, timeZone: F.zone)
        let ids = all.map(\.id)
        #expect(Set(ids).count == ids.count, "once")
        #expect(ids.contains("acme.atlassian.net/PLAT-412") && ids.contains("acme.atlassian.net/PLAT-440"))
        #expect(JiraInbox.rows(.changed, F.inputs, now: F.now, timeZone: F.zone).map(\.id) == ids)
    }

    // MARK: Words

    @Test func aStoppedRunIsStopped() {
        #expect(JiraStage.blocked.name == "Stopped")
    }

    @Test func offlineIsOneWord() {
        #expect(JiraMachineWords.unreachable == "The Harness is offline.")
    }
}
