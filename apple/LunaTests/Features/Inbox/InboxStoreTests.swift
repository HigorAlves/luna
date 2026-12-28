import Testing
import Foundation
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What stands for the machine's inbox in the window's store: the marked lists, the feed and the marks it receives.
@MainActor
@Observable
final class StoreSource: InboxMachineSource {
    var items: [MachineInbox.Item] = []
    var digest: MachineDigest?
    var refusal: String?
    var readAt: Date? = Date()
    var makesNotices: Bool? = true
    var isDown = false
    var snoozed: [MachineInbox.Item] = []
    var done: [MachineInbox.Item] = []
    var keepsMarks = true
    var feed: [MachineNotice] = []
    var keepsFeed = true
    var feedSeenAt: Date?
    var marks: [(String, InboxMark)] = []
    var seenUps: [Date] = []
    init(_ items: [WireValue] = []) { self.items = items.map(InboxJSON.read) }
    func mark(_ key: String, _ mark: InboxMark, rev: Int?) async -> String? { marks.append((key, mark)); return nil }
    func rev(of key: String) -> Int? { 3 }
    func approveAll(_ gates: InboxApproveAll) async throws -> [InboxApproved.Result] { [] }
    func digestSeen() async -> String? { nil }
    func refresh() {}
    func seenUpTo(_ at: Date) async -> String? { seenUps.append(at); return nil }
}

@MainActor
@Suite(.serialized, .tags(.serial))
struct InboxStoreTests {
    private let two = "0f8c1d1e-0000-4000-8000-000000000015"

    private struct Rig {
        let store: InboxStore
        let machine: InboxMachine
        let source: StoreSource
        let deck: InboxDeck
        let board: BoardStore
    }

    private func ask() -> PendingQuestion { PendingQuestion(sessionId: "claude-1", header: "Cards", question: "Which stale cards?", options: []) }

    private func rig(_ items: [WireValue] = [], local: [PendingQuestion] = [], setUp: Bool = true) -> Rig {
        let machine = InboxMachine(reads: { .init(tickets: true, github: true) })
        let source = StoreSource(items)
        machine.take(source)
        let deck = InboxDeck(held: HookServer.HeldRequests(), collaborators: InboxDeck.Collaborators(), sleep: { _ in })
        deck.source = { [weak machine] _ in
            var s = InboxQueue.Sources()
            s.questions = local
            s.machine = (machine?.items ?? []).map { InboxQueue.MachineCard(item: $0) }
            return s
        }
        let board = BoardStore(folders: ProjectFolders(defaults: nil))
        let store = InboxStore(deck: deck, machine: machine, board: board, git: GitStore(), hasMachine: { setUp }, marksSeen: true)
        return Rig(store: store, machine: machine, source: source, deck: deck, board: board)
    }

    private var plan: WireValue { InboxJSON.item(InboxJSON.taskKey) }
    private var failed: WireValue {
        InboxJSON.item("task:\(two)", split: "failed", task: two, title: "Cut 1.2", why: "stopped", gate: nil, overdue: true, actions: [])
    }

    /// The Harness's sentence for an action reaches the verbs' lines: a setup gate's Approve says which of its two states it is in.
    @Test func theHarnesssSentenceForAnActionReachesTheVerbs() throws {
        let said = "This approves the Dockerfile .devcontainer/Dockerfile and proves the setup. The ticket comes back to this gate with the proof."
        let r = rig([InboxJSON.item(InboxJSON.taskKey, why: "approve the setup", actions: [TicketJSON.action("approve", confirm: said), TicketJSON.action("reject", "No gate is open.")])])
        let item = try #require(r.store.needs.first { $0.machine?.key == InboxJSON.taskKey })
        let facts = r.store.verbFacts(item)
        #expect(facts.confirms == ["approve": said] && facts.offs["reject"] == "No gate is open.")
    }

    @Test func oneCountIsTheQueueCounted() {
        let r = rig([plan, InboxJSON.item("base:acme/app:base", kind: "base", split: "machine", task: nil, gate: nil)], local: [ask()])
        #expect(r.store.needsYou == NeedsYou(entries: r.deck.entries()).count)
        #expect(r.store.needsYou == r.store.needs.count && r.store.needsYou == 3)
    }

    @Test func theListIsWorkedOutOnceUntilSomethingChanges() {
        let r = rig([plan])
        _ = r.store.needs; _ = r.store.sections; _ = r.store.stories
        let first = r.store.workings
        _ = r.store.needs; _ = r.store.order; _ = r.store.groupCounts
        #expect(r.store.workings == first)
        r.store.query = "x"
        _ = r.store.sections
        #expect(r.store.workings == first, "a search does not read the sources again")
    }

    @Test func theSectionsFollowTheViewTheSearchAndTheFilter() {
        let r = rig([plan, failed], local: [ask()])
        #expect(r.store.sections.map(\.title) == ["Questions", "Approve", "Failed"])
        r.store.view = .group(.failed)
        #expect(r.store.sections.map(\.title) == ["Failed"])
        r.store.view = .needsYou
        r.store.query = "cut"
        #expect(r.store.sections.flatMap(\.items).count == 1)
        r.store.query = ""
        r.store.filter = .late
        #expect(r.store.sections.flatMap(\.items).map(\.id) == r.store.needs.filter(\.overdue).map(\.id))
        r.store.toggled = ["failed"]
        #expect(r.store.order.isEmpty, "a folded section has no rows to walk")
    }

    @Test func snoozedHoldsTheMachinesAndThisMacs() async throws {
        let r = rig([plan], local: [ask()])
        r.source.snoozed = [InboxJSON.read(InboxJSON.item("task:\(two)", task: two, snoozed: "2026-12-30T10:00:00.000Z"))]
        let q = try #require(r.store.needs.first { $0.kind == .question })
        let until = Date().addingTimeInterval(3600)
        r.store.snooze(q, until: until)
        await eventually("held here") { r.store.snoozed.count == 2 }
        #expect(!r.store.needs.contains { $0.id == q.id })
        #expect(r.store.snoozed.contains { $0.id == q.id && $0.snoozedUntil == until })
        #expect(r.store.snoozed.contains { $0.id == "marked-task:\(two)" })
        r.store.undo()
        await eventually("woken") { r.store.needs.contains { $0.id == q.id } }
    }

    @Test func offlineListsThisMacsOnlyAndHarnessSaysWhy() async {
        let r = rig([plan], local: [ask()])
        #expect(r.store.harness == .live && r.store.needs.count == 2)
        r.source.refusal = "The Harness is offline."
        r.source.isDown = true
        r.deck.invalidate()
        await eventually("local only") { r.store.needs.map(\.kind) == [.question] }
        #expect(r.store.harness == .offline("The Harness is offline."))
        #expect(rig(setUp: false).store.harness == .notSetUp)
        let reading = rig()
        reading.source.readAt = nil
        #expect(reading.store.harness == .reading)
    }

    @Test func doneThenUndoSendsTheTwoMarks() async throws {
        let r = rig([plan])
        let item = try #require(r.store.needs.first)
        r.store.done(item)
        #expect(r.store.toast?.verb == "Done")
        await eventually("done sent") { r.source.marks.count == 1 && r.machine.lastDone != nil }
        #expect(r.source.marks[0].0 == InboxJSON.taskKey && r.source.marks[0].1 == .done(true))
        #expect(r.store.canUndo)
        r.store.undo()
        await eventually("undone") { r.source.marks.count == 2 }
        #expect(r.source.marks[1].1 == .done(false) && r.store.toast == nil && !r.store.canUndo)
    }

    @Test func aRequestIsNeverMarkedDone() throws {
        let r = rig(local: [ask()])
        let q = try #require(r.store.needs.first)
        r.store.done(q)
        #expect(r.store.toast == nil && r.source.marks.isEmpty)
    }

    @Test func theTabIsKeptAcrossPicksWhenTheNewPickHasIt() throws {
        let r = rig([plan, failed], local: [ask(), ask()])
        let questions = r.store.needs.filter { $0.kind == .question }
        r.store.selected = questions[0].id
        r.store.tab = .session
        r.store.selected = questions[1].id
        #expect(r.store.tab == .session)
        r.store.selected = try #require(r.store.needs.first { $0.kind == .plan }).id
        #expect(r.store.tab == nil, "the plan has no Session tab")
    }

    @Test func aPickThatLeavesMovesToTheNextRow() async throws {
        let r = rig([plan, failed])
        let rows = r.store.order
        #expect(rows.count == 2)
        r.store.selected = rows[0]
        r.source.items = [InboxJSON.read(failed)]
        r.deck.invalidate()
        await eventually("moved") { r.store.selected == rows[1] }
    }

    @Test func pullReviewedMarksThePullRequestsItemSeenOnce() async throws {
        let pr = InboxJSON.item("pr:acme/app#7", kind: "pr", split: "pr", task: nil, title: "acme/app#7 Fix", why: "CI failed", gate: nil, actions: [])
        let r = rig([pr])
        r.store.pullReviewed("acme/app#7")
        r.store.pullReviewed("acme/app#7")
        await eventually("seen sent") { !r.source.marks.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(r.source.marks.count == 1 && r.source.marks[0].0 == "pr:acme/app#7" && r.source.marks[0].1 == .seen)
    }

    @Test func aFeedEntrysPickPicksItsItem() throws {
        let r = rig([plan])
        r.source.feed = [try JSONDecoder().decode(MachineNotice.self, from: Data(
            #"{"id":"n1","kind":"needs_you","ref":{"entity":"task","id":"\#(TicketJSON.id.uuidString.lowercased())"},"at":"2026-12-23T10:00:00.000Z","title":"The plan is ready","key":"LUNA-1"}"#.utf8))]
        #expect(r.store.feedEntries.map(\.id) == ["n1"])
        r.store.selectedEntry = "n1"
        #expect(r.store.selected == r.store.needs.first?.id && r.store.pick?.machine?.key == InboxJSON.taskKey)
    }

    @Test func markAllSeenSendsTheNewestTime() async throws {
        let r = rig()
        r.source.feed = [try JSONDecoder().decode(MachineNotice.self, from: Data(
            #"{"id":"n1","kind":"escalated","ref":{"entity":"task","id":"\#(two)"},"at":"2026-12-23T10:00:00.000Z","title":"LUNA-2 stopped"}"#.utf8))]
        await r.store.markFeedSeen()
        #expect(r.source.seenUps == [r.store.feedEntries[0].at])
    }

    @Test func togetherAsksForTheGatesAndNothingWithNone() {
        #expect(rig([failed]).store.togetherPrompt() == nil)
        let prompt = rig([plan]).store.togetherPrompt()
        #expect(prompt?.question == "Approve 1 together?" && prompt?.accepts == .yOnly)
    }

    @Test func snoozeAsksUntilWhenWithFourRows() throws {
        let r = rig([plan])
        let prompt = r.store.snoozePrompt(try #require(r.store.needs.first), now: Date())
        guard case .pick(let pick) = prompt.body else { Issue.record("no list"); return }
        #expect(pick.options.count == 4 && prompt.question.hasPrefix("Snooze ") && prompt.question.hasSuffix(" until"))
    }
}
