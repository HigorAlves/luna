import Testing
import Foundation
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What the new Inbox's window shows and does, as its store hands it over: the band's Approve together, a row's line and button,
/// the sidebar's counts, the Harness offline, and the side panel's tabs. Each test has its own store, deck and machine.
@MainActor
@Suite(.serialized, .tags(.serial))
struct InboxWindowTests {
    private func id(_ n: Int) -> String { "0f8c1d1e-0000-4000-8000-0000000000" + String(format: "%02d", n) }

    private struct Rig {
        let store: InboxStore
        let source: StoreSource
        let deck: InboxDeck
    }

    private func rig(_ items: [WireValue] = [], questions: [PendingQuestion] = [], approvals: [ApprovalInfo] = []) -> Rig {
        let machine = InboxMachine(reads: { .init(tickets: true, github: true) })
        let source = StoreSource(items)
        machine.take(source)
        let deck = InboxDeck(held: HookServer.HeldRequests(), collaborators: InboxDeck.Collaborators(), sleep: { _ in })
        deck.source = { [weak machine] _ in
            var s = InboxQueue.Sources()
            s.questions = questions
            s.approvals = approvals
            s.machine = (machine?.items ?? []).map { InboxQueue.MachineCard(item: $0) }
            return s
        }
        let board = BoardStore(folders: ProjectFolders(defaults: nil))
        return Rig(store: InboxStore(deck: deck, machine: machine, board: board, git: GitStore(), hasMachine: { true }, marksSeen: false),
                   source: source, deck: deck)
    }

    private func plan(_ n: Int, title: String = "Resume sessions", together: Bool = true) -> WireValue {
        InboxJSON.item("task:\(id(n))", split: "approve", task: id(n), title: title, why: "approve plan", gate: "g\(n)", together: together)
    }

    private func pull() -> WireValue {
        InboxJSON.item("pr:acme/pandacode#212", kind: "pr", split: "pr", task: nil, title: "acme/pandacode#212 Warm agents keep their MCP host",
                       why: "Review requested", gate: nil, actions: [])
    }

    private func ask() -> PendingQuestion {
        PendingQuestion(sessionId: "claude-1", header: "Cards", question: "Which stale cards?", options: ["Archive all", "Keep recent"])
    }

    // MARK: The band

    @Test func approveTogetherNeedsTwoGatesOneYesAnswers() throws {
        #expect(InboxVerbs.together(rig([plan(41)]).store.needs).count == 1, "one gate has nothing to approve together")
        let two = rig([plan(41), plan(44, title: "Slack digest skips muted channels")])
        #expect(InboxVerbs.together(two.store.needs).count == 2)
        #expect(two.store.togetherPrompt() != nil)
        let apart = rig([plan(41), plan(44, together: false)])
        #expect(InboxVerbs.together(apart.store.needs).count == 1, "a gate the machine keeps apart is left out")
    }

    // MARK: A row

    @Test func aPlansRowOffersApproveAndAQuestionsRowAnAnswer() throws {
        let r = rig([plan(41)], questions: [ask()])
        let plan = try #require(r.store.needs.first { $0.kind == .plan })
        let question = try #require(r.store.needs.first { $0.kind == .question })
        let planStory = try #require(r.store.stories[plan.id])
        let questionStory = try #require(r.store.stories[question.id])
        #expect(planStory.button == .approve)
        #expect(!planStory.line.text.isEmpty && !questionStory.line.text.isEmpty)
        #expect(questionStory.button != .approve)
        #expect(InboxRow.accessibilityLabel(plan, planStory, now: Date()).contains(planStory.title))
        #expect(InboxRow.accessibilityLabel(question, questionStory, now: Date()).contains(questionStory.line.text))
    }

    // MARK: The sidebar

    @Test func theSidebarsCountsFollowTheStore() async throws {
        let r = rig([plan(41), plan(44), pull()], questions: [ask()])
        #expect(r.store.needsYou == 4 && r.store.needsYou == r.store.needs.count)
        #expect(r.store.groupCounts[.questions] == 1 && r.store.groupCounts[.approve] == 2 && r.store.groupCounts[.pulls] == 1)
        r.source.items.removeAll { $0.key == "task:\(id(41))" }
        r.deck.invalidate()
        await eventually("count follows") { r.store.groupCounts[.approve] == 1 }
        #expect(r.store.needsYou == 3)
    }

    // MARK: Offline

    @Test func offlineSaysSoAndKeepsOnlyThisMacsQuestions() async {
        let r = rig([plan(41)], questions: [ask()])
        r.source.refusal = "The Luna machine isn't running."
        r.source.isDown = true
        r.deck.invalidate()
        await eventually("local only") { r.store.needs.map(\.kind) == [.question] }
        #expect(r.store.harness == .offline("The Luna machine isn't running."))
        let band = InboxStory.band(view: .needsYou, shown: 1, late: 0, oldest: nil, unseen: 0, seenAt: nil, snoozed: [], done: 0,
                                   harness: r.store.harness, now: Date())
        #expect(band == "Harness offline · this Mac's questions only")
    }

    // MARK: The side panel

    @Test func thePanelsTabsFollowTheKind() throws {
        let r = rig([plan(41), pull()], questions: [ask()])
        func tabs(_ kind: InboxKind) throws -> [InboxTab] { InboxStory.tabs(try #require(r.store.needs.first { $0.kind == kind })) }
        #expect(try tabs(.question) == [.context, .session])
        #expect(try tabs(.plan) == [.plan, .details, .activity])
        #expect(try tabs(.pr) == [.activity, .threads])
    }

    @Test func aKeptTabGoesWhenTheNextPickHasNone() throws {
        let r = rig([plan(41), pull()], questions: [ask()])
        r.store.selected = try #require(r.store.needs.first { $0.kind == .plan }).id
        r.store.tab = .details
        r.store.selected = try #require(r.store.needs.first { $0.kind == .pr }).id
        #expect(r.store.tab == nil, "a pull request has no Details")
        r.store.tab = .threads
        r.store.selected = try #require(r.store.needs.first { $0.kind == .question }).id
        #expect(r.store.tab == nil)
        r.store.tab = .session
        r.store.selected = try #require(r.store.needs.first { $0.kind == .plan }).id
        #expect(r.store.tab == nil)
    }
}
