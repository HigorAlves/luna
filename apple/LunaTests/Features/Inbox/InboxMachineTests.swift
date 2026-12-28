import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// What stands for the machine's inbox, in a test.
@MainActor
@Observable
final class FakeInboxSource: InboxMachineSource {
    var items: [MachineInbox.Item] = []
    var digest: MachineDigest?
    var refusal: String?
    var readAt: Date? = Date()
    var makesNotices: Bool? = true
    var marks: [(String, InboxMark)] = []
    var seen = 0
    init(_ items: [WireValue] = []) { self.items = items.map(InboxJSON.read) }
    func mark(_ key: String, _ mark: InboxMark, rev: Int?) async -> String? { marks.append((key, mark)); return nil }
    func rev(of key: String) -> Int? { 3 }
    func approveAll(_ gates: InboxApproveAll) async throws -> [InboxApproved.Result] { [] }
    func digestSeen() async -> String? { seen += 1; return nil }
    func refresh() {}
}

@MainActor
struct InboxMachineTests {
    private let now = Date()
    private func inbox(_ items: [WireValue], reads: InboxMachine.Reads = .init(tickets: true, github: true)) -> (InboxMachine, FakeInboxSource) {
        let m = InboxMachine(reads: { reads }), source = FakeInboxSource(items)
        m.take(source)
        return (m, source)
    }
    private static let all = [InboxJSON.item(InboxJSON.taskKey), InboxJSON.pr, InboxJSON.p0, InboxJSON.item("base:acme/app:base", kind: "base", split: "machine", task: nil, gate: nil)]

    // MARK: Who lists what

    /// What this Mac still reads itself it still derives itself: never both.
    @Test func onlyWhatTheMachineReadsComesFromIt() {
        func kinds(_ reads: InboxMachine.Reads) -> [MachineInbox.Kind] { inbox(Self.all, reads: reads).0.items!.map(\.kind) }
        #expect(kinds(.init(tickets: true, github: true)) == [.ticket, .pr, .pr, .base])
        #expect(kinds(.init(tickets: true)) == [.ticket, .base] && kinds(.init(github: true)) == [.pr, .pr, .base] && kinds(.init()) == [.base])
        #expect(InboxMachine(reads: { .init(tickets: true) }).items == nil, "off, it has no say")
    }

    /// What an agent in a terminal proposes is drawn by the session tools: with them off, it is as if never built.
    @Test func aProposalOfATerminalShowsOnlyWithTheSessionTools() {
        #expect(inbox([Self.proposal], reads: .init(changes: true)).0.items?.map(\.key) == ["changes:c1"])
        #expect(inbox([Self.proposal], reads: .init(tickets: true, github: true)).0.items?.isEmpty == true)
    }
    private static let proposal = InboxJSON.item("changes:c1", kind: "changes", split: "review", task: nil, title: "Split the checkout story", why: "6 changes to look at", gate: nil, actions: [])

    /// Read in the Inbox itself, whose side panel has the card: no other page shows one of a terminal.
    @Test func aProposalOfATerminalOpensOnItsCard() {
        let item = InboxJSON.read(Self.proposal), nav = BoardNavigator()
        #expect(InboxMachine.place(item) == .proposal("changes:c1"))
        InboxMachine.open(item, inbox: inbox([Self.proposal]).0, nav: nav)
        #expect(nav.takeInboxView() == .needsYou && nav.takeInboxPick() == "changes:c1" && nav.takeInboxPick() == nil)
        nav.showInbox(view: .needsYou)
        #expect(nav.takeInboxPick() == nil)
        let e = queue([Self.proposal])[0]
        #expect(e.kind == .proposal && InboxQueue.label(e) == "PROPOSAL" && InboxQueue.title(e) == "Split the checkout story" && InboxQueue.machineNotes(e.machine!) == ["6 changes to look at"])
        #expect(InboxQueue.buttons(e).first?.title == "Read the card" && InboxQueue.primary(e) == .openMachine && NeedsYou(entries: [e]).proposals == 1, "no key of the notch applies it")
    }

    @Test func eachKindOpensWhereItIsActedOn() {
        func place(_ v: WireValue) -> InboxMachine.Place { InboxMachine.place(InboxJSON.read(v)) }
        #expect(place(InboxJSON.item(InboxJSON.taskKey)) == .ticket(TicketJSON.id) && place(InboxJSON.item("budget:x", kind: "budget", split: "machine")) == .ticket(TicketJSON.id))
        #expect(place(InboxJSON.pr) == .pull(URL(string: "https://github.com/acme/app/pull/7")!) && place(InboxJSON.p0) == .pull(URL(string: "https://github.com/acme/app/pull/9")!))
        #expect(place(InboxJSON.item("ticket_draft:d", kind: "ticket_draft", task: nil)) == .machine(.tickets) && place(InboxJSON.item("compliance_draft:d", kind: "compliance_draft", task: nil)) == .machine(.compliance))
        #expect(place(InboxJSON.item("base:a:base", kind: "base", task: nil)) == .machine(.repos) && place(InboxJSON.item("mcp:linear", kind: "mcp", task: nil)) == .machineSettings)
        #expect(place(InboxJSON.item("new:1", kind: "later", task: nil)) == .nowhere)
        for bad in ["pr:acme/app", "pr:acme#7", "pr:../app#7", "pr:a/b/c/d#7", "pr:acme/app?x#7", "pr:acme/app#-1", "pr:evil.com/acme/app#7", "x"] { #expect(InboxMachine.pullURL(bad) == nil, "\(bad)") }
    }

    // MARK: What is asked

    @Test func anActionThatIsOffSaysTheMachinesReason() {
        let item = InboxJSON.read(InboxJSON.item(InboxJSON.taskKey, actions: [TicketJSON.action("approve", "Two people approve this one."), TicketJSON.action("request_changes")]))
        #expect(InboxMachine.together([item]) { _ in "" }.isEmpty)
    }

    // MARK: The digest

    @Test func theDigestIsOneLineBesideThisMacsOwn() throws {
        let (m, source) = inbox([])
        source.digest = try JSONDecoder().decode(MachineDigest.self, from: Data(#"{"since":"2026-11-30T18:40:00.000Z","groups":[{"group":"needs_you","taskIds":["a","b"]}]}"#.utf8))
        #expect(m.digestLine == "2 need you")
        #expect(InboxMachine.away(machine: m.digestLine, local: "While you were away: luna finished") == "While you were away: 2 need you · luna finished")
        #expect(InboxMachine.away(machine: nil, local: "x") == "x" && InboxMachine.away(machine: nil, local: nil) == nil)
        source.digest = try JSONDecoder().decode(MachineDigest.self, from: Data(#"{"since":null,"groups":[{"group":"needs_you","taskIds":["a"]}]}"#.utf8))
        #expect(m.digestLine == nil, "before it was looked at once it is the whole history")
    }

    // MARK: What is said

    private func sayer(_ m: InboxMachine, on: Bool = true, busy: Bool = false, _ said: @escaping (String) -> Void) -> InboxSay {
        return InboxSay(inbox: m, name: { $0 == TicketJSON.id.uuidString.lowercased() ? "LUNA-14" : nil }, canSay: { _ in !busy }, perform: { said($0.text) })
    }
    private func notice(_ v: WireValue) -> MachineNotice { try! v.decoded() }

    @Test func aNoticeIsSaidFromItsItem() {
        let (m, _) = inbox(Self.all)
        var lines: [String] = []
        let say = sayer(m) { lines.append($0) }
        #expect(say.hear([notice(InboxJSON.notice("n1"))]) == ["n1"] && lines == ["LUNA-14 needs you: approve plan"] && say.line == lines.last)
        #expect(say.hear([notice(InboxJSON.notice("n2", "pr", entity: "pr", ref: "acme/app#7")), notice(InboxJSON.notice("n3", "pr", entity: "pr", ref: "acme/app#9"))]) == ["n2", "n3"])
        #expect(lines.last == "acme/app#9 Fix the outage: beta crashes — and 1 more", "the P0 leads")
        #expect(say.hear([notice(InboxJSON.notice("n4", ref: "gone"))]).isEmpty && lines.count == 2, "its item is gone: it needs nobody")
        #expect(say.hear([notice(InboxJSON.notice("n5", "jira_moved"))]) == ["n5"] && lines.last == "LUNA-14's issue was moved in Jira")
    }

    /// What this Mac reads itself it says itself, and what the machine makes no notices of is said as before: never twice.
    @Test func eachIsSaidByOneAlone() {
        let pull = notice(InboxJSON.notice("n", "pr", entity: "pr", ref: "acme/app#7"))
        for (reads, on, makes) in [(InboxMachine.Reads(tickets: true, github: true), true, true), (.init(tickets: true), true, true), (.init(tickets: true, github: true), false, true), (.init(tickets: true, github: true), true, false)] {
            let (m, source) = inbox(Self.all, reads: reads)
            source.makesNotices = makes
            var said = 0
            let mine = !sayer(m, on: on) { _ in said += 1 }.hear([pull]).isEmpty
            let pulls = ChatSay.saysOwn(byMachine: reads.github, noNotices: m.makesNoNotices)
            #expect(mine != pulls && said == (mine ? 1 : 0), "\(reads) \(on) \(makes)")
        }
    }

    @Test func aLineIsHeldAndSaidOnlyWhileItStillWaits() {
        let (m, source) = inbox(Self.all)
        var lines: [String] = [], busy = true
        let say = InboxSay(inbox: m, name: { _ in "LUNA-14" }, canSay: { _ in !busy }, perform: { lines.append($0.text) })
        #expect(say.hear([notice(InboxJSON.notice("n1"))]) == ["n1"] && lines.isEmpty)
        busy = false
        source.items = []
        say.sayHeld()
        #expect(lines.isEmpty, "answered meanwhile")
        source.items = Self.all.map(InboxJSON.read)
        busy = true
        _ = say.hear([notice(InboxJSON.notice("n2"))])
        busy = false
        say.sayHeld()
        #expect(lines == ["LUNA-14 needs you: approve plan"])
        #expect(!InboxSay.logLine(say.said!, held: false).contains("approve plan"))
    }

    // MARK: The notch's queue

    private func queue(_ items: [WireValue]) -> [InboxQueue.Entry] {
        var s = InboxQueue.Sources(now: now)
        s.machine = items.map { InboxQueue.MachineCard(item: InboxJSON.read($0)) }
        return InboxQueue.entries(s)
    }

    @Test func theQueueTakesEachKindAndTheGateOpensItsTicket() throws {
        let es = queue([InboxJSON.item(InboxJSON.taskKey), InboxJSON.pr, InboxJSON.item("mcp:linear", kind: "mcp", split: "machine", task: nil, gate: nil),
                        InboxJSON.item("task:f", split: "failed"), InboxJSON.item("task:r", split: "review")])
        #expect(es.map(\.kind) == [.plan, .machine, .failed, .waiting, .checks], "what is yours before the pull requests")
        for e in es {
            #expect(InboxQueue.primary(e) == .openMachine && InboxQueue.snoozes(e) && !InboxQueue.buttons(e).contains { $0.action == .allow }, "\(e.id)")
        }
        #expect(InboxQueue.refusal(es[0]) == .openMachine && InboxQueue.refusal(es[2]) == nil)
        #expect(InboxQueue.label(es[0]) == "APPROVE" && InboxQueue.label(es[1]) == "SIGN IN" && InboxQueue.title(es[0]) == "Resume sessions" && InboxQueue.machineNotes(es[0].machine!) == ["approve plan"])
        #expect(NeedsYou(entries: es).count == es.count, "the header and the queue are one list")
    }

    @Test func anOverdueOneAndAReasonAreOnItsCard() {
        let e = queue([InboxJSON.item(InboxJSON.taskKey, overdue: true, actions: [TicketJSON.action("approve", "Two people approve this one.")])])[0]
        #expect(InboxQueue.label(e) == "APPROVE · OVERDUE" && InboxQueue.machineNotes(e.machine!) == ["approve plan", "Two people approve this one."])
    }

    // MARK: Home

    @Test func upNextOpensTheTicketAndNeverApproves() {
        var i = UpNext.Inputs(now: now)
        i.inbox = (2, "Resume sessions", "approve plan")
        i.inboxMachine = .init(name: "LUNA-14", why: "approve plan", since: now.addingTimeInterval(-3120), ticket: TicketJSON.id)
        let line = UpNext.lines(i).first { $0.kind == .waitingTicket }
        #expect(line?.text == "LUNA-14" && line?.detail == "approve plan · 2 in Inbox" && line?.lead == "52 m" && line?.destination == .board(TicketJSON.id) && line?.action == .go("Open ↗"))
    }
}
