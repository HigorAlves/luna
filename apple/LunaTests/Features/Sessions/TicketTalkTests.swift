import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// Talking a ticket over in a session: what the composer opens on for each moment, and how the session starts.
struct TicketTalkTests {
    private func task(_ stage: BoardStage, waits: Bool = false) -> BoardTask {
        var t = BoardTask(number: 14, title: "Resume sessions", columnId: stage.rawValue, order: 1)
        t.machine = BoardMachineFacts(ticketId: "t", state: "s", words: "w", waitingOnYou: waits)
        return t
    }

    @Test func theMomentIsWhereTheTicketStands() {
        #expect(TicketTalk.moment(task(.intake)) == .idea && TicketTalk.moment(task(.intake, waits: true)) == .idea)
        #expect(TicketTalk.moment(task(.triage)) == .idea, "triage still reads it")
        #expect(TicketTalk.moment(task(.triage, waits: true)) == .triaged && TicketTalk.moment(task(.plan)) == .triaged)
        for stage in [BoardStage.build, .verify, .evidence, .ship] { #expect(TicketTalk.moment(task(stage)) == .working, "\(stage)") }
        #expect(TicketTalk.moment(task(.done)) == .over)
    }

    @Test(arguments: [(JiraStatusCategory?.none, TicketTalk.Moment.idea), (.new, .idea), (.indeterminate, .working), (.done, .over)])
    func anIssueThatIsOnNoBoardHasItsStatus(_ category: JiraStatusCategory?, _ moment: TicketTalk.Moment) {
        #expect(TicketTalk.moment(JiraIssue(key: "PLAT-9", url: "", summary: "", description: "", statusCategory: category)) == moment)
    }

    /// Each draft names the ticket once, as its mention, and binds nothing: a session that talks about a ticket doesn't hold it.
    @Test(arguments: [TicketTalk.Moment.idea, .triaged, .working, .over], ["LUNA-14", "\"Resume sessions\""])
    func aDraftNamesTheTicketAndBindsNothing(_ moment: TicketTalk.Moment, _ token: String) {
        let draft = TicketTalk.draft(token, moment), ticket = UUID()
        #expect(SessionMentions.contains(token, in: draft) && draft.components(separatedBy: "@").count == 2)
        #expect(draft.contains("ropose"), "what is agreed on comes as a card")
        #expect(StartWork.plan(draft, unbound: []) { SessionMentions.contains(token, in: $0) ? [ticket] : [] } == ([], nil))
    }

    @Test func eachMomentAsksItsOwnThing() {
        let all = [TicketTalk.Moment.idea, .triaged, .working, .over].map { TicketTalk.draft("LUNA-14", $0) }
        #expect(Set(all).count == 4)
        #expect(all[0].contains("before any work starts") && all[1].contains("triage") && all[2].contains("what comes next") && all[3].contains("follow-up"))
    }

    /// Codex's Standard writes in the project unasked, so a discussion starts it on Read only.
    @Test func itStartsInAModeThatAsksBeforeAChange() {
        #expect(TicketTalk.askingMode(.claudeCode) == "default" && TicketTalk.askingMode(.codex) == "read-only")
        for kind in AgentKind.allCases { #expect(AgentComposer.modes(kind).contains { $0.id == TicketTalk.askingMode(kind) }, "\(kind)") }
    }

    /// Only Claude Code and Codex have the Harness's tools.
    @Test func itsAgentIsOneThatHasTheTools() {
        #expect(TicketTalk.agent(.claudeCode) == .claudeCode && TicketTalk.agent(.codex) == .codex)
        #expect(TicketTalk.agent(.apple) == .claudeCode && TicketTalk.agent(.opencode) == .claudeCode)
    }

    /// The asking mode is the discussion's: with its ticket taken out of the words, a new session starts as it always does.
    @Test func theModeGoesWithTheDraft() {
        let m = SessionMention(token: "LUNA-14", ref: .task(UUID()))
        #expect(TicketTalk.startMode(m, draft: "Where does @LUNA-14 stand?", kind: .codex) == "read-only")
        #expect(TicketTalk.startMode(m, draft: "Fix the login", kind: .codex) == nil)
        #expect(TicketTalk.startMode(nil, draft: "Where does @LUNA-14 stand?", kind: .codex) == nil)
    }
}
