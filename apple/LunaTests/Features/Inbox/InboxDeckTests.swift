import Testing
import AppKit
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The notch's Inbox at work (`InboxDeck`): the keys only while it shows,
/// and an unasked one's only once the pointer comes; one press one answer,
/// none in a card's first moment; a snooze leaving the queue; Inbox zero
/// after the last answer, and its own close. Nothing here reaches
/// `HookServer`, the board or GitHub: the queue is a review handed in, and the island is a stub.
@MainActor
@Suite(.serialized, .tags(.serial))
struct InboxDeckTests {

    final class Stub {
        var shown: [IslandView] = []
        var closed = 0
        var taken = 0
        var released = 0
        var clicked = false
        var lost: (@MainActor () -> Void)?
        var handle: (@MainActor (UInt16, NSEvent.ModifierFlags, Bool) -> Bool)?
        /// What the island shows, for the deck's last check before a key answers.
        var view: IslandView = .inbox
        var open = true
    }

    private func pr(_ n: Int) -> GitHubPullRequest {
        GitHubPullRequest(repository: "acme/pandacode", number: n, title: "PR \(n)", url: URL(string: "https://github.com/acme/pandacode/pull/\(n)")!,
                          author: "mkato", branch: "b", isDraft: false, updatedAt: Date().addingTimeInterval(-3600),
                          checks: .passing, review: .none, hasConflicts: false)
    }

    /// The deck's clock, held still: a card's first moment is a distance on it, not a race with the run.
    final class Clock {
        var now = Date()
    }

    private func make(reviews: [Int] = [212], held: HookServer.HeldRequests = .init(), clock: Clock = Clock(),
                      drafts: IslandDrafts? = nil, machine: InboxMachine? = nil) -> (InboxDeck, Stub) {
        var collaborators = InboxDeck.Collaborators()
        if let drafts { collaborators.drafts = drafts }
        if let machine { collaborators.machine = machine }
        // The closing beat waits no real seconds: a test waits on its end, not on the clock.
        let deck = InboxDeck(held: held, collaborators: collaborators, sleep: { _ in }, now: { clock.now })
        let stub = Stub()
        let prs = reviews.map(pr)
        deck.source = { now in var s = InboxQueue.Sources(now: now); s.reviews = prs; return s }
        // The app's own focus is no test's: a recap another suite left waiting must not decide here.
        deck.recapWaits = { false }
        deck.attach(island: InboxDeck.Island(
            close: { stub.closed += 1 },
            takeKeys: { handle, lost in stub.taken += 1; stub.handle = handle; stub.lost = lost; return stub.taken },
            releaseKeys: { _ in stub.released += 1 },
            show: { stub.shown.append($0) },
            clickedJustNow: { stub.clicked },
            showsNow: { (stub.view, stub.open) }))
        return (deck, stub)
    }

    @Test func theKeysAreTakenOnlyWhileTheInboxShows() {
        let (deck, stub) = make()
        deck.islandShows(.overview, open: true)
        #expect(stub.taken == 0)
        deck.islandShows(.inbox, open: true)
        #expect(stub.taken == 1, "opened by the user: the keys are the Inbox's")
        deck.islandShows(.overview, open: true)
        #expect(stub.released == 1)
    }

    @Test func anUnaskedInboxWaitsForThePointer() {
        let (deck, stub) = make()
        deck.arriving()
        deck.islandShows(.inbox, open: true)
        #expect(stub.taken == 0, "never the keyboard from what you were typing")
        deck.pointerArrived()
        #expect(stub.taken == 1)
    }

    @Test func onePressOneAnswerAndNoneInTheCardsFirstMoment() throws {
        let clock = Clock()
        let (deck, _) = make(reviews: [1, 2], clock: clock)
        deck.islandShows(.inbox, open: true)
        let later = clock.now.addingTimeInterval(1)
        // S snoozes the review up; held, its repeats do nothing.
        #expect(deck.key(1, [], isRepeat: false, now: clock.now))
        #expect(deck.entries().count == 2, "the card just came up: no answer yet")
        #expect(deck.key(1, [], isRepeat: true, now: later))
        #expect(deck.entries().count == 2, "a held key's repeats answer nothing")
        #expect(deck.key(1, [], isRepeat: false, now: later))
        #expect(deck.entries().count == 1)
        #expect(NeedsYou(entries: deck.entries()).reviews == 1, "the count follows the queue")
        #expect(!deck.key(13, .command, isRepeat: false), "⌘W is left alone")
    }

    @Test func theLastAnswerIsInboxZeroThenTheIslandCloses() async throws {
        let (deck, stub) = make()
        deck.islandShows(.inbox, open: true)
        let e = try #require(deck.entries().first)
        deck.perform(.snooze, on: e)
        #expect(stub.shown.last == .inboxZero)
        #expect(deck.closingIn == InboxDeck.zeroBeat)
        #expect(deck.holdsIsland)
        await eventually("the island closes after the beat") { stub.closed > 0 }
        #expect(stub.closed == 1)
    }

    /// From a focus's recap ("See the N held"): Inbox zero goes back to it, its break still waiting.
    @Test func inboxZeroGoesBackToAWaitingRecap() async throws {
        let (deck, stub) = make()
        deck.recapWaits = { true }
        deck.islandShows(.inbox, open: true)
        let e = try #require(deck.entries().first)
        deck.perform(.snooze, on: e)
        await eventually("the recap comes back") { stub.shown.last == .pomodoro }
        #expect(stub.closed == 0)
        #expect(stub.shown.last == .pomodoro)
    }

    @Test func typingKeepsTheLettersForTheField() {
        let (deck, _) = make()
        deck.islandShows(.inbox, open: true)
        deck.typing = true
        #expect(!deck.key(1, [], isRepeat: false, now: Date().addingTimeInterval(1)), "S goes to the field")
        #expect(deck.key(53, [], isRepeat: false))
        #expect(!deck.typing)
    }

    @Test func escClosesAndTheQueueKeepsItsPlace() {
        let (deck, stub) = make(reviews: [1, 2])
        deck.islandShows(.inbox, open: true)
        deck.step(1)
        let place = deck.current(deck.entries())?.id
        #expect(deck.key(53, [], isRepeat: false))
        #expect(stub.closed == 1)
        deck.islandShows(.overview, open: false)
        deck.islandShows(.inbox, open: true)
        #expect(deck.current(deck.entries())?.id == place)
    }

    // MARK: - The keys go back on every path

    /// "Open session ↗" brings Luna's window front: the panel stops being
    /// key, and the keys go back with it — ↩ in the window's composer never
    /// allows the request the card held.
    @Test func aClickElsewhereGivesTheKeysBack() throws {
        let (deck, stub) = make()
        deck.islandShows(.inbox, open: true)
        #expect(stub.taken == 1)
        let lost = try #require(stub.lost)
        lost()
        #expect(stub.released == 1, "the monitor goes, not just the deck's note of it")
        #expect(!deck.holdsIsland)
        deck.islandShows(.overview, open: true)
        #expect(stub.released == 1, "nothing left to give back twice")
        deck.islandShows(.inbox, open: true)
        deck.pointerArrived()
        #expect(stub.taken == 2, "the pointer coming back takes them again")
    }

    /// A key that reaches the deck once its card left the screen answers nothing.
    @Test func aKeyWithTheInboxGoneAnswersNothing() {
        let (deck, stub) = make(reviews: [1, 2])
        deck.islandShows(.inbox, open: true)
        let later = Date().addingTimeInterval(1)
        stub.view = .prompt
        #expect(!deck.key(1, [], isRepeat: false, now: later), "the island shows the chat now")
        stub.view = .inbox; stub.open = false
        #expect(!deck.key(1, [], isRepeat: false, now: later), "closed")
        #expect(deck.entries().count == 2)
        stub.open = true
        deck.islandShows(.overview, open: true)
        #expect(!deck.key(1, [], isRepeat: false, now: later), "the deck knows the Inbox left")
    }

    /// An Inbox the notch opened itself (a held request, GitHub's line)
    /// takes the keys only when the pointer comes after the card did, never
    /// because it was already on the island.
    @Test func anUnaskedOpeningWaitsEvenWithThePointerOnTheIsland() {
        let (deck, stub) = make()
        stub.clicked = true
        deck.openedUnasked()
        deck.islandShows(.inbox, open: true)
        #expect(stub.taken == 0)
        deck.pointerArrived()
        #expect(stub.taken == 1)
    }

    /// GitHub's line opens the Inbox unasked but holds no request: its card
    /// is not put away for want of one that blocks an agent.
    @Test func githubsLineIsNotPutAway() {
        let (deck, stub) = make()
        deck.openedUnasked()
        deck.islandShows(.inbox, open: true)
        deck.sync()
        #expect(!stub.shown.contains(.overview) && !stub.shown.contains(.empty))
    }

    /// An answer given outside the Inbox (a docked card, a Sessions, Home or
    /// Chat row) is no part of a visit: the next opening is no false Inbox zero.
    @Test func answersOutsideTheInboxAreNotRecorded() throws {
        let (deck, stub) = make(reviews: [1, 2])
        let e = try #require(deck.entries().first)
        deck.perform(.snooze, on: e)
        #expect(deck.visit.answered.isEmpty)
        deck.islandShows(.inbox, open: true)
        #expect(stub.shown.last != .inboxZero)
        #expect(!deck.visit.isZero(deck.entries()))
    }

    /// Opened again on the same card, the card waits out its first moment again.
    @Test func aVisitOpenedAgainSettlesAgain() {
        let clock = Clock()
        let (deck, _) = make(reviews: [1, 2], clock: clock)
        deck.islandShows(.inbox, open: true)
        deck.islandShows(.overview, open: true)
        deck.islandShows(.inbox, open: true)
        #expect(deck.key(1, [], isRepeat: false, now: clock.now))
        #expect(deck.entries().count == 2, "no snooze in the card's first moment")
    }

    /// An answer to a request that left meanwhile answered nothing: nothing recorded.
    @Test func aRequestGoneMeanwhileIsNotRecorded() {
        let held = HookServer.HeldRequests()
        let drafts = IslandDrafts()
        let (deck, _) = make(reviews: [], held: held, drafts: drafts)
        var gone = PendingQuestion(sessionId: "zz-not-held", header: "h", question: "Gone meanwhile?", options: ["a"])
        gone.answerable = true
        deck.source = { now in var s = InboxQueue.Sources(now: now); s.questions = [gone]; return s }
        deck.islandShows(.inbox, open: true)
        let e = deck.entries()[0]
        drafts.setAnswer("yes", to: gone.stepId)
        deck.perform(.answer, on: e)
        #expect(deck.visit.answered.isEmpty)
    }

    // MARK: - The docked card

    /// A waiting session's card, docked in `.session`, answers the same keys
    /// — but only in a session the user's click just opened, or once the
    /// pointer comes: a card docking under the composer never takes its ↩.
    @Test func aDockedCardTakesTheKeysOnlyFromTheUser() {
        let (deck, stub) = make(reviews: [7])
        let id = deck.entries()[0].id
        stub.view = .session
        deck.islandShows(.session, open: true)
        deck.docked(id)
        #expect(stub.taken == 0, "docked under the user's eyes: it waits")
        deck.pointerArrived()
        #expect(stub.taken == 1)
        #expect(!deck.key(124, [], isRepeat: false, now: Date().addingTimeInterval(1)), "→ is the queue's")
        deck.docked(nil)
        #expect(stub.released == 1, "answered or gone: the keys go back")

        stub.clicked = true
        deck.islandShows(.claude, open: true)
        deck.docked(id)
        deck.islandShows(.session, open: true)
        #expect(stub.taken == 2, "opened by the user's click with the card already docked")
        deck.islandShows(.claude, open: true)
        #expect(stub.released == 2)
    }

    // MARK: - The queue's cache

    /// Read from every body, the queue is worked out once per change of its
    /// sources, never per read.
    @Test func theQueueIsWorkedOutOncePerChange() async throws {
        let held = HookServer.HeldRequests()
        let (deck, _) = make(reviews: [3], held: held)
        let before = deck.builds
        _ = deck.entries(); _ = deck.entries(); _ = NeedsYou(entries: deck.entries())
        #expect(deck.builds == before + 1)
        let generation = deck.generation
        held.approvals = [ApprovalInfo(sessionId: "s", tool: "Bash", command: "ls")]
        _ = deck.entries()
        #expect(deck.builds == before + 2, "a held request coming: worked out again")
        await eventually("the readers are told") { deck.generation > generation }
        #expect(deck.generation > generation, "and the readers told")
        deck.source = { InboxQueue.Sources(now: $0) }
        #expect(deck.entries().isEmpty, "a new source forgets the queue at once")
    }

    // MARK: - Asks only the terminal can answer

    @Test func aSessionAskingWithNothingHeldStillNeedsYou() {
        let now = Date()
        var asking = AgentTask(id: "claude_abc", name: "luna-notch", color: "#fff", state: .approval, steps: ["Bash: rm -rf build"], source: .claudeCode)
        asking.lastActivity = now.addingTimeInterval(-200)
        var idle = asking; idle.id = "claude_def"; idle.state = .working
        var stale = asking; stale.id = "claude_old"; stale.lastActivity = now.addingTimeInterval(-HookServer.sessionIdleTimeout - 1)
        var held = asking; held.id = "claude_held"
        let waits = InboxDeck.terminalWaits([asking, idle, stale, held], queued: ["held"], now: now)
        #expect(waits.map(\.id) == ["terminal-claude_abc"])
        let w = waits[0]
        #expect(w.kind == .question && w.question?.answerable == false, "a card the notch can't answer")
        #expect(w.sessionId == "abc")
        #expect(InboxQueue.primary(w) == .openSession)
        #expect(NeedsYou(entries: waits).count == 1 && NeedsYou(entries: waits).blocksAnAgent)

        let review = InboxQueue.Entry(id: "review-1", kind: .review, since: now)
        let approval = InboxQueue.Entry(id: "approval-1", kind: .approval, since: now)
        #expect(InboxDeck.inserting(waits, into: [approval, review]).map(\.id) == ["approval-1", "terminal-claude_abc", "review-1"])
    }

    @Test func theDecksTerminalWaitsJoinItsQueue() {
        let (deck, _) = make(reviews: [4])
        var t = AgentTask(id: "claude_x", name: "p", color: "#fff", state: .question, steps: ["Which one?"], source: .claudeCode)
        t.lastActivity = Date()
        deck.terminalTasks = { [t] }
        let es = deck.entries()
        #expect(es.map(\.kind) == [.question, .review])
        #expect(es[0].question?.question == "Which one?")
    }

    // MARK: - The window's answers

    @Test func aRequestSnoozesHereLeavesTheQueueAndWakes() throws {
        let clock = Clock()
        let (deck, _) = make(reviews: [1, 2], clock: clock)
        let e = try #require(deck.entries().first)
        let until = clock.now.addingTimeInterval(3600)
        deck.snooze(e, until: until)
        #expect(deck.entries(now: clock.now).count == 1 && !deck.entries(now: clock.now).contains { $0.id == e.id })
        #expect(deck.heldHere(now: clock.now).map(\.entry.id) == [e.id] && deck.heldHere(now: clock.now).map(\.until) == [until])
        #expect(deck.visit.answered.isEmpty, "the window is no visit")
        deck.wake(e.id)
        #expect(deck.entries(now: clock.now).count == 2)
        #expect(deck.heldHere(now: clock.now).isEmpty)
    }

    @Test func whatIsHeldHereComesSoonestFirst() {
        let clock = Clock()
        let (deck, _) = make(reviews: [1, 2], clock: clock)
        let es = deck.entries()
        deck.snooze(es[0], until: clock.now.addingTimeInterval(7200))
        deck.snooze(es[1], until: clock.now.addingTimeInterval(60))
        #expect(deck.heldHere(now: clock.now).map(\.entry.id) == [es[1].id, es[0].id])
        #expect(deck.heldHere(now: clock.now.addingTimeInterval(3600)).map(\.entry.id) == [es[0].id], "one that woke is no longer held")
    }

    @Test func aDeniedRequestGoesBackWithTheNote() {
        let collaborators = InboxDeck.Collaborators()
        let hooks = collaborators.hooks
        hooks.releaseAllHeldReplies()
        let sent = HeldReplyTests.Sent()
        hooks.processPermissionRequest(reply: HookServer.Reply.stream(HookServer.StreamReply { sent.add($0) }),
                                       payload: ["session_id": "deck-deny", "cwd": "/tmp/demo", "tool_name": "Bash", "tool_input": ["command": "npm test"]])
        let deck = InboxDeck(collaborators: collaborators, sleep: { _ in })
        let held = hooks.held.approvals.filter { $0.sessionId == "deck-deny" }
        #expect(held.count == 1)
        deck.source = { now in var s = InboxQueue.Sources(now: now); s.approvals = held; return s }
        let e = deck.entries()[0]
        deck.deny(e, note: "  Use the test script.  ")
        #expect(sent.all.first?["behavior"] as? String == "deny")
        #expect(sent.all.first?["message"] as? String == "Use the test script.")
        hooks.releaseAllHeldReplies()
    }

    /// A session's set of changes is in the queue as its other proposals are, as soon as the machine says it.
    @Test func aSetOfChangesComesIntoTheQueue() async {
        let source = FakeChanges(), session = AgentSession(id: UUID(), kind: .claudeCode, cwd: URL(fileURLWithPath: "/w"), title: "Checkout"), set = UUID().uuidString.lowercased()
        var c = InboxDeck.Collaborators()
        c.changes = ChangeDesk(isOn: { true }, session: { $0 == session.id ? session : nil })
        c.changes.take(source)
        let deck = InboxDeck(held: HookServer.HeldRequests(), collaborators: c, sleep: { _ in })
        func shown() -> [String] { deck.entries().compactMap(\.proposal?.title) }
        #expect(!shown().contains("Split the checkout story"))
        source.sets = [ChangeJSON.read(ChangeJSON.set(set, session: session.id)), ChangeJSON.read(ChangeJSON.set(UUID().uuidString, title: "A terminal's"))]
        await eventually("the queue reads it") { shown().contains("Split the checkout story") }
        #expect(!shown().contains("A terminal's"), "that one is the machine's own item")
    }

    @Test func aTerminalAskerNamesItsAgent() {
        let c = InboxDeck.Collaborators()
        #expect(InboxDeck.asker("deck-no-such-session", state: c.state, c).agent == .claudeCode)
    }

    #if !APPSTORE
    @Test func aCardTakesTheItemsOwnState() throws {
        guard case .object(var fields) = InboxJSON.item("task:a", split: "approve") else { throw Failure.shape }
        fields["state"] = .string("awaiting_ship")
        let item = InboxJSON.read(.object(fields))
        let c = InboxDeck.Collaborators()
        var ready = Set<String>()
        let cards = InboxDeck.machineCards([item], inbox: InboxNeeds.Snapshot(board: Board(), facts: .init(), items: []), state: c.state, c, ready: &ready)
        #expect(cards.first?.state == "awaiting_ship")
        #expect(InboxQueue.machineEntry(try #require(cards.first), git: false, ready: []).kind == .ship)
    }

    private enum Failure: Error { case shape }

    @Test func aMachineItemSnoozesOnTheMachineWithItsTime() async throws {
        let machine = InboxMachine(reads: { .init(tickets: true, github: true) })
        let source = FakeInboxSource([InboxJSON.item(InboxJSON.taskKey)])
        machine.take(source)
        let (deck, _) = make(reviews: [], machine: machine)
        let item = InboxJSON.read(InboxJSON.item(InboxJSON.taskKey))
        let e = InboxQueue.machineEntry(.init(item: item), git: false, ready: [])
        let until = Date().addingTimeInterval(3600)
        deck.snooze(e, until: until)
        await eventually("the machine is told") { !source.marks.isEmpty }
        #expect(source.marks.map(\.0) == [item.key])
        #expect(source.marks.first?.1 == .snooze(until: until))
        #expect(deck.snoozes.isEmpty, "nothing is held on this Mac")
    }
    #endif
}

/// When the Inbox's card holds the island's keys, pure.
@Suite
struct InboxCardKeysTests {
    @Test func whereTheCardIs() {
        #expect(InboxCardKeys.place(showing: true, dockShown: true, docked: "a") == .inbox)
        #expect(InboxCardKeys.place(showing: false, dockShown: true, docked: "a") == .docked("a"))
        #expect(InboxCardKeys.place(showing: false, dockShown: true, docked: nil) == .none)
        #expect(InboxCardKeys.place(showing: false, dockShown: false, docked: "a") == .none)
    }

    @Test func takenAtOnceOnlyForTheUsersOpening() {
        #expect(InboxCardKeys.takesAtOnce(.inbox, unasked: false, clickedJustNow: false))
        #expect(!InboxCardKeys.takesAtOnce(.inbox, unasked: true, clickedJustNow: true), "unasked waits for the pointer")
        #expect(InboxCardKeys.takesAtOnce(.docked("a"), unasked: false, clickedJustNow: true))
        #expect(!InboxCardKeys.takesAtOnce(.docked("a"), unasked: false, clickedJustNow: false))
        #expect(!InboxCardKeys.takesAtOnce(.none, unasked: false, clickedJustNow: true))
    }

    @Test func thePointerTakesThemForACardUpWithout() {
        #expect(InboxCardKeys.takesOnPointer(.inbox, keysHeld: false))
        #expect(InboxCardKeys.takesOnPointer(.docked("a"), keysHeld: false))
        #expect(!InboxCardKeys.takesOnPointer(.inbox, keysHeld: true))
        #expect(!InboxCardKeys.takesOnPointer(.none, keysHeld: false))
    }

    @Test func aKeyReachesTheCardOnlyWhileItShows() {
        #expect(InboxCardKeys.accepts(.inbox, view: .inbox, open: true))
        #expect(InboxCardKeys.accepts(.inbox, view: .inboxZero, open: true))
        #expect(!InboxCardKeys.accepts(.inbox, view: .overview, open: true), "a card put away")
        #expect(!InboxCardKeys.accepts(.inbox, view: .inbox, open: false), "the island closed")
        #expect(InboxCardKeys.accepts(.docked("a"), view: .session, open: true))
        #expect(!InboxCardKeys.accepts(.docked("a"), view: .conversation, open: true))
        #expect(!InboxCardKeys.accepts(.none, view: .inbox, open: true))
    }

    @Test func aDockedCardAnswersItsOwnKeys() {
        let docked = InboxCardKeys.Place.docked("a")
        for k: InboxQueue.Key in [.primary, .refuse, .pick(1), .openInWindow, .close] { #expect(InboxCardKeys.handles(k, at: docked)) }
        for k: InboxQueue.Key in [.step(1), .skip, .snooze] { #expect(!InboxCardKeys.handles(k, at: docked)) }
        #expect(InboxCardKeys.handles(.skip, at: .inbox))
        #expect(!InboxCardKeys.handles(.primary, at: .none))
    }

}
