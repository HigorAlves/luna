import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What each verb of the window's Inbox does, through the path Luna already has. The deck, the machine and the navigator are fakes
/// or fresh objects; nothing opens a window or a browser.
@MainActor
@Suite(.serialized, .tags(.serial))
struct InboxActsTests {
    /// Gives back what a test left held.
    private func release() { InboxDeck.Collaborators().hooks.releaseAllHeldReplies() }

    private func item(_ e: InboxQueue.Entry) -> InboxItem { InboxItems.item(e, facts: InboxItemFacts()) }

    /// A deck over one held approval of its own session.
    private func approval(_ session: String) -> (InboxDeck, HeldReplyTests.Sent, InboxItem) {
        let collaborators = InboxDeck.Collaborators()
        let hooks = collaborators.hooks
        let sent = HeldReplyTests.Sent()
        hooks.processPermissionRequest(reply: HookServer.Reply.stream(HookServer.StreamReply { sent.add($0) }),
                                       payload: ["session_id": session, "cwd": "/tmp/demo", "tool_name": "Bash", "tool_input": ["command": "npm test"],
                                                 "permission_suggestions": [["type": "addRules"]]])
        let deck = InboxDeck(collaborators: collaborators, sleep: { _ in })
        let held = hooks.held.approvals.filter { $0.sessionId == session }
        deck.source = { now in var s = InboxQueue.Sources(now: now); s.approvals = held; return s }
        return (deck, sent, item(deck.entries()[0]))
    }

    @Test func anApprovalAllowsOnce() {
        let (deck, sent, item) = approval("acts-once")
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), deck: deck)
        #expect(acts.prompt(.allowOnce, item) == nil, "it runs at once")
        #expect(acts.run(.allowOnce, item) == nil)
        #expect(sent.all.first?["behavior"] as? String == "allow")
        #expect(sent.all.first?["updatedPermissions"] == nil, "nothing is kept")
        release()
    }

    @Test func anApprovalAllowsForTheSession() {
        let (deck, sent, item) = approval("acts-session")
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), deck: deck)
        #expect(acts.run(.alwaysAllow, item) == nil)
        #expect(sent.all.first?["behavior"] as? String == "allow")
        #expect(sent.all.first?["updatedPermissions"] != nil, "the agent's own rule goes back")
        release()
    }

    @Test func denyAsksForANoteAndSendsIt() throws {
        let (deck, sent, item) = approval("acts-deny")
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), deck: deck)
        let prompt = try #require(acts.prompt(.deny, item))
        guard case .text = prompt.body else { Issue.record("a note is asked"); return }
        #expect(sent.all.isEmpty, "nothing goes before the answer")
        #expect(prompt.send(.text("Use the test script.")) == nil)
        #expect(sent.all.first?["behavior"] as? String == "deny")
        #expect(sent.all.first?["message"] as? String == "Use the test script.")
        release()
    }

    // MARK: - A question

    private func question(_ drafts: IslandDrafts) -> (InboxDeck, InboxItem, PendingQuestion) {
        var collaborators = InboxDeck.Collaborators()
        collaborators.drafts = drafts
        let deck = InboxDeck(collaborators: collaborators, sleep: { _ in })
        var q = PendingQuestion(sessionId: "acts-question", header: "h", question: "Which one?", options: ["a", "b"])
        q.answerable = true
        deck.source = { now in var s = InboxQueue.Sources(now: now); s.questions = [q]; return s }
        return (deck, item(deck.entries()[0]), q)
    }

    @Test func theDigitsTickAndReturnAnswersThePicks() throws {
        let drafts = IslandDrafts()
        let (deck, item, q) = question(drafts)
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), deck: deck)
        #expect(acts.run(.answer, item) == "Pick an answer first.", "no pick, nothing is sent")
        acts.pick(2, item)
        #expect(drafts.picks(for: q.stepId) == ["b"])
        acts.pick(1, item)
        #expect(drafts.picks(for: q.stepId) == ["a"], "one answer: the second pick takes the first's place")
        #expect(deck.answer(q) == "a")
        #expect(acts.run(.answer, item) == nil)
    }

    // MARK: - A set of changes

    private func changes(_ source: FakeChanges, _ session: AgentSession? = nil) -> ChangeDesk {
        let desk = ChangeDesk(isOn: { true }, session: { $0 == session?.id ? session : nil }, turn: { _ in nil }, tell: { _, _ in }, say: { _ in })
        desk.take(source)
        return desk
    }

    @Test func aTerminalsSetIsReadOnItsCardAndIgnoredWithAY() async throws {
        let source = FakeChanges(), nav = BoardNavigator()
        source.sets = [ChangeJSON.read(ChangeJSON.set("c1"))]
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), nav: nav, changes: changes(source))
        let it = item(InboxQueue.machineEntry(.init(item: InboxJSON.read(InboxJSON.item("changes:c1", kind: "changes", split: "review", task: nil, gate: nil))), git: false, ready: []))
        #expect(acts.run(.readProposal, it) == nil && nav.takeInboxPick() == "changes:c1")
        let prompt = try #require(acts.prompt(.ignoreProposal, it))
        #expect(prompt.accepts == .yOnly && prompt.question == "Ignore Split the checkout story?" && source.dismissed.isEmpty)
        #expect(prompt.send(.yes) == nil)
        await eventually("it is put away") { source.dismissed == ["c1"] }
        #expect(acts.prompt(.ignoreProposal, it) == nil && acts.run(.ignoreProposal, it) == "That proposal is gone.")
    }

    @Test func aSessionsSetIsIgnoredTheSameWay() async throws {
        let source = FakeChanges(), id = UUID(), session = AgentSession(id: UUID(), kind: .codex, cwd: URL(fileURLWithPath: "/w"), title: "Checkout")
        source.sets = [ChangeJSON.read(ChangeJSON.set(id.uuidString.lowercased(), session: session.id))]
        let desk = changes(source, session)
        let proposal = try #require(InboxDeck.proposal(desk.waiting[0]))
        #expect(proposal.id == id && proposal.session == session.id && proposal.destination == "2 changes to look at" && proposal.who == "Claude Code in Checkout")
        let it = item(InboxQueue.entries({ var s = InboxQueue.Sources(now: Date()); s.proposals = [proposal]; return s }())[0])
        let prompt = try #require(InboxActs(verbs: nil, keys: KeyDesk(), changes: desk).prompt(.ignoreProposal, it))
        #expect(prompt.send(.yes) == nil)
        await eventually("it is put away") { source.dismissed == [id.uuidString.lowercased()] }
    }

    // MARK: - A pull request

    #if !APPSTORE
    private func machineItem(_ value: WireValue) -> InboxItem {
        item(InboxQueue.machineEntry(.init(item: InboxJSON.read(value)), git: true, ready: []))
    }

    @Test func aPullRequestsReturnAsksGitForItsReview() {
        let git = GitStore()
        let nav = BoardNavigator(git: git)
        nav.hasMachine = { true }
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), nav: nav, git: git)
        let pr = machineItem(InboxJSON.pr)
        #expect(pr.kind == .pr)
        let before = nav.gitAsks
        acts.open(pr)
        #expect(nav.gitAsks == before + 1)
    }

    @Test func anImageAsksYThenPostsTheAct() async throws {
        final class Source: InboxMachineSource {
            var items: [MachineInbox.Item] = []
            var digest: MachineDigest?
            var refusal: String?
            var readAt: Date? = Date()
            var makesNotices: Bool? = true
            var acted: [(String, InboxHint, String)] = []
            func mark(_ key: String, _ mark: InboxMark, rev: Int?) async -> String? { nil }
            func rev(of key: String) -> Int? { 3 }
            func approveAll(_ gates: InboxApproveAll) async throws -> [InboxApproved.Result] { [] }
            func digestSeen() async -> String? { nil }
            func refresh() {}
            func act(_ key: String, _ hint: InboxHint, episode: String) async -> (url: URL?, why: String?) { acted.append((key, hint, episode)); return (nil, nil) }
        }
        let image = InboxJSON.item("base:acme/app:base", kind: "base", split: "machine", task: nil, gate: nil, actions: [TicketJSON.action("approve")], episode: "e1")
        let source = Source()
        source.items = [InboxJSON.read(image)]
        let inbox = InboxMachine(reads: { .init(tickets: true, github: true) })
        inbox.take(source)
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), machine: inbox)
        let it = machineItem(image)
        let prompt = try #require(acts.prompt(.approveImage, it))
        #expect(prompt.accepts == .yOnly)
        #expect(source.acted.isEmpty, "nothing goes before the y")
        #expect(prompt.send(.yes) == nil)
        await eventually("the act is posted") { !source.acted.isEmpty }
        #expect(source.acted.first?.0 == "base:acme/app:base" && source.acted.first?.1 == .approve && source.acted.first?.2 == "e1")
    }

    @Test func aLoginOpensNoQuestionAndTheBrowser() async {
        final class Source: InboxMachineSource {
            var items: [MachineInbox.Item] = []
            var digest: MachineDigest?
            var refusal: String?
            var readAt: Date? = Date()
            var makesNotices: Bool? = true
            func mark(_ key: String, _ mark: InboxMark, rev: Int?) async -> String? { nil }
            func rev(of key: String) -> Int? { 3 }
            func approveAll(_ gates: InboxApproveAll) async throws -> [InboxApproved.Result] { [] }
            func digestSeen() async -> String? { nil }
            func refresh() {}
            func act(_ key: String, _ hint: InboxHint, episode: String) async -> (url: URL?, why: String?) { (URL(string: "https://example.com/login"), nil) }
        }
        let login = InboxJSON.item("mcp:acme", kind: "mcp", split: "machine", task: nil, gate: nil, actions: [TicketJSON.action("login")], episode: "e2")
        let source = Source()
        source.items = [InboxJSON.read(login)]
        let inbox = InboxMachine(reads: { .init(tickets: true, github: true) })
        inbox.take(source)
        var opened: [URL] = []
        let acts = InboxActs(verbs: nil, keys: KeyDesk(), machine: inbox, browse: { opened.append($0) })
        let it = machineItem(login)
        #expect(acts.prompt(.logIn, it) == nil)
        #expect(acts.run(.logIn, it) == nil)
        await eventually("the page opens") { !opened.isEmpty }
        #expect(opened == [URL(string: "https://example.com/login")!])
    }

    // MARK: - A ticket

    @Test func aTicketsApproveAsksTheTicketsQuestion() async throws {
        let gate: [String: WireValue] = ["state": "awaiting_approval", "column": "Plan", "waitingOnYou": true,
                                         "gate": ["id": "g1", "state": "awaiting_approval", "requested": ["brief": "b"]],
                                         "actions": [TicketJSON.action("approve"), TicketJSON.action("request_changes"), TicketJSON.action("reject")]]
        let rig = MachineBoardRig(tickets: [TicketJSON.wire(gate)])
        try await rig.live()
        let store = rig.store
        let verbs = TicketVerbs(source: rig.domain, store: { store }, approver: { "Ana" })
        let acts = InboxActs(verbs: verbs, keys: KeyDesk(), board: store)
        let it = item(InboxQueue.machineEntry(.init(item: InboxJSON.read(InboxJSON.item(InboxJSON.taskKey))), git: false, ready: []))
        let prompt = try #require(acts.prompt(.approve, it))
        #expect(prompt.question.hasPrefix("Approve"))
        #expect(acts.run(.approve, it) == nil, "it asks first")
        #expect(rig.machine.count("POST \(rig.path)/decision") == 0, "nothing goes before the answer")
    }
    #endif
}
