import Testing
import Foundation
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// Each kind's verbs, pure: the first verb, the lines, why one is off, the foot, Snooze's times and Approve together's list.
struct InboxVerbsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let allActions = [TicketJSON.action("approve"), TicketJSON.action("request_changes"), TicketJSON.action("reject")]

    /// A ticket's item in the state's gate; `auto` gives its gate an auto line.
    private func ticket(_ task: String, _ state: String, split: String = "approve", together: Bool = true, auto: Bool = false,
                        actions: [WireValue]? = nil) -> InboxItem {
        var wire = InboxJSON.item("task:\(task)", split: split, task: task, title: "Title \(task)", gate: "g-\(task)", together: together,
                                  actions: actions ?? allActions)
        if auto, case .object(var o) = wire, case .object(var g)? = o["gate"] {
            g["auto"] = .object(["at": .string("2026-12-24T10:52:00.000Z")])
            o["gate"] = .object(g)
            wire = .object(o)
        }
        let item = InboxJSON.read(wire)
        let entry = InboxQueue.machineEntry(.init(item: item, state: state), git: true, ready: [])
        return InboxItems.item(entry, facts: InboxItemFacts(states: [task: state], now: now))
    }

    private func machineItem(_ key: String, kind: String, split: String, snoozed: String? = nil, done: String? = nil) -> MachineInbox.Item {
        InboxJSON.read(InboxJSON.item(key, kind: kind, split: split, task: nil, gate: nil, actions: [], done: done, snoozed: snoozed))
    }

    private func machine(_ key: String, kind: String, split: String) -> InboxItem {
        let entry = InboxQueue.machineEntry(.init(item: machineItem(key, kind: kind, split: split)), git: true, ready: [])
        return InboxItems.item(entry, facts: InboxItemFacts(now: now))
    }

    private func marked(snoozed: String? = nil, done: String? = nil) -> InboxItem {
        InboxItems.marked(machineItem("task:m", kind: "ticket", split: "approve", snoozed: snoozed, done: done), facts: InboxItemFacts(now: now))
    }

    private func local(_ kind: InboxQueue.Kind, answerable: Bool = false) -> InboxItem {
        var entry = InboxQueue.Entry(id: "local-\(kind.rawValue)", kind: kind, since: now)
        if kind == .question {
            var q = PendingQuestion(sessionId: "s1", header: "Host", question: "Where?", options: ["Here", "There"])
            q.answerable = answerable
            entry.question = q
        }
        return InboxItems.item(entry, facts: InboxItemFacts(now: now))
    }

    private func pull(agentReady: Bool, kind: InboxQueue.Kind = .review) -> InboxItem {
        var entry = InboxQueue.Entry(id: "pr-\(kind.rawValue)", kind: kind, since: now)
        entry.agentReady = agentReady
        return InboxItems.item(entry, facts: InboxItemFacts(now: now))
    }

    private func verbs(_ item: InboxItem, _ facts: InboxVerbFacts = InboxVerbFacts()) -> [InboxVerb] {
        InboxVerbs.lines(item, facts).map(\.verb)
    }

    // MARK: - The first verb

    @Test func theFirstVerbIsTheStudysForEachKind() {
        let f = InboxVerbFacts()
        #expect(InboxVerbs.first(local(.question, answerable: true), f) == .answer)
        #expect(InboxVerbs.first(local(.question), f) == .openSession)
        #expect(InboxVerbs.first(local(.approval), f) == .allowOnce)
        #expect(InboxVerbs.first(local(.waiting), f) == .reply)
        #expect(InboxVerbs.first(local(.step), f) == .stepDone)
        #expect(InboxVerbs.first(local(.proposal), f) == .readProposal)
        #expect(InboxVerbs.first(local(.quiet), f) == .askWhere)
        #expect(InboxVerbs.first(local(.stale), f) == .openRun)
        #expect(InboxVerbs.first(ticket("a", "awaiting_approval"), f) == .approve)
        #expect(InboxVerbs.first(ticket("a", "awaiting_test_check"), f) == .approve)
        #expect(InboxVerbs.first(ticket("a", "awaiting_design"), f) == .approve)
        #expect(InboxVerbs.first(ticket("a", "awaiting_setup"), f) == .approve)
        #expect(InboxVerbs.first(ticket("a", "reviewing_memory"), f) == .approve)
        #expect(InboxVerbs.first(ticket("a", "awaiting_ship"), f) == .ship)
        #expect(InboxVerbs.first(ticket("a", "awaiting_answers", split: "review"), f) == .answerQuestions)
        #expect(InboxVerbs.first(ticket("a", "escalated", split: "failed"), f) == .retry)
        #expect(InboxVerbs.first(ticket("a", "paused_rate_limit", split: "stale"), f) == .resume)
        #expect(InboxVerbs.first(ticket("a", "in_build", split: "stale"), f) == .openRun)
        #expect(InboxVerbs.first(pull(agentReady: false), f) == .reviewInGit)
        #expect(InboxVerbs.first(machine("base:acme/app:base", kind: "base", split: "machine"), f) == .approveImage)
        #expect(InboxVerbs.first(machine("mcp:acme", kind: "mcp", split: "machine"), f) == .logIn)
        #expect(InboxVerbs.first(machine("budget:acme", kind: "budget", split: "machine"), f) == .raise)
        #expect(InboxVerbs.first(machine("jira:acme", kind: "jira", split: "machine"), f) == .openTicket)
        #expect(InboxVerbs.first(machine("draft:acme", kind: "ticket_draft", split: "review"), f) == .readDraft)
    }

    /// RFC 0019: a setup gate first takes the approval of a Dockerfile that waits, then of the setup. The line is the
    /// Harness's sentence for the state the gate is in; without one, it is true of both.
    @Test func aSetupsApproveSaysWhatThisGateDoes() {
        func does(_ confirms: [String: String]) -> String? {
            var f = InboxVerbFacts()
            f.confirms = confirms
            return InboxVerbs.lines(ticket("a", "awaiting_setup"), f).first { $0.verb == .approve }?.does
        }
        #expect(does(["approve": "This approves the Dockerfile .devcontainer/Dockerfile and proves the setup. The ticket comes back to this gate with the proof."])
                == "this approves the Dockerfile .devcontainer/Dockerfile and proves the setup. The ticket comes back to this gate with the proof")
        #expect(does(["approve": "This saves the proposed settings and opens a pull request with the files."]) == "this saves the proposed settings and opens a pull request with the files")
        #expect(does([:]) == "the settings are saved and a pull request opens; a Dockerfile that waits is approved and proven first")
        #expect(does(["reject": "This ends the ticket."]) == does([:]), "another action's sentence is not this one's")
    }

    /// The approval of an image is its file's hash: for a draft it says so, and no run is said to wait.
    @Test func approvingADraftsImageSaysTheMergeNeedsNoSecondOne() {
        func does(_ extra: [String: WireValue]) -> String? {
            guard case .object(var o) = InboxJSON.item("base:acme/app:x", kind: "base", split: "machine", task: nil, gate: nil, actions: [TicketJSON.action("approve")]) else { return nil }
            for (k, v) in extra { o[k] = v }
            let entry = InboxQueue.machineEntry(.init(item: InboxJSON.read(.object(o))), git: true, ready: [])
            return InboxVerbs.lines(InboxItems.item(entry, facts: InboxItemFacts(now: now)), InboxVerbFacts()).first { $0.verb == .approveImage }?.does
        }
        #expect(does(["ref": ["label": "app", "repo": "acme/app", "branch": "luna/setup"]]) == "the draft proof can build it; the same file needs no second approval after the merge")
        #expect(does(["ref": ["label": "app", "repo": "acme/app"]]) == "the Harness builds the image; the runs that wait start")
    }

    @Test func aSnoozedItemWakesAndADoneItemUndoes() {
        let f = InboxVerbFacts()
        let snoozed = marked(snoozed: "2026-12-25T10:00:00.000Z"), done = marked(done: "2026-12-24T10:00:00.000Z")
        #expect(InboxVerbs.first(snoozed, f) == .wake && verbs(snoozed) == [.wake, .snooze, .open])
        #expect(InboxVerbs.first(done, f) == .undo && verbs(done) == [.undo, .open])
    }

    // MARK: - The lines

    @Test func theLinesComeInOrderWithTheFirstPrimary() {
        let lines = InboxVerbs.lines(local(.approval), InboxVerbFacts(agent: "Codex"))
        #expect(lines.map(\.verb) == [.allowOnce, .alwaysAllow, .deny, .openSession])
        #expect(lines.map(\.primary) == [true, false, false, false])
        #expect(lines.map(\.key) == ["a", nil, "r", "f"])
        #expect(lines[0].does == "it runs; Codex asks again next time" && lines[2].does == "Codex gets your note and tries another way")
    }

    @Test func aPlanSaysWhatApproveDoesAndItsEstimate() {
        let lines = InboxVerbs.lines(ticket("a", "awaiting_approval"), InboxVerbFacts(estimate: "about 45 m"))
        #expect(lines[0].title == "Approve" && lines[0].does == "it moves on to Build with the plan as written · about 45 m")
        #expect(lines[1].does == "the Harness changes it with your note, and asks again")
        #expect(InboxVerbs.lines(ticket("a", "awaiting_test_check"), InboxVerbFacts())[0].does == "it moves on to Build")
    }

    @Test func rejectShowsOnlyWhenTheMachineAllowsIt() {
        #expect(verbs(ticket("a", "awaiting_approval")) == [.approve, .sendBack, .reject])
        #expect(verbs(ticket("a", "awaiting_approval", actions: [TicketJSON.action("approve"), TicketJSON.action("request_changes")])) == [.approve, .sendBack])
        #expect(verbs(ticket("a", "awaiting_approval"), InboxVerbFacts(offs: ["reject": "only a plan is rejected"])) == [.approve, .sendBack])
    }

    @Test func turnOffShowsOnlyWithAnAutoLine() {
        #expect(!verbs(ticket("a", "awaiting_approval")).contains(.hold))
        #expect(verbs(ticket("a", "awaiting_approval", auto: true)).last == .hold)
    }

    @Test func aFailedRunSaysWhichStageRunsAgain() {
        let lines = InboxVerbs.lines(ticket("a", "escalated", split: "failed"), InboxVerbFacts())
        #expect(lines.map(\.verb) == [.retry, .sendBack, .archive])
        #expect(lines[1].does == "back to Plan, with your note")
    }

    /// Its tickets are made only on its own card, so the Inbox reads it or ignores it.
    @Test func aProposalIsReadOrIgnored() {
        let lines = InboxVerbs.lines(local(.proposal), InboxVerbFacts(proposalCount: 3))
        #expect(lines.map(\.title) == ["Read", "Ignore…"])
        // An agent's in a terminal: the Harness holds it, so putting it away needs the Harness.
        var down = InboxVerbFacts()
        down.offline = "The Harness can't be reached."
        let its = InboxVerbs.lines(machine("changes:c1", kind: "changes", split: "review"), down)
        #expect(its.map(\.title) == ["Read", "Ignore…"] && its.map(\.off) == [nil, "The Harness can't be reached."])
        #expect(InboxVerbs.lines(local(.proposal), down).allSatisfy { $0.off == nil })
    }

    @Test func aPullRequestsAgentsShowOnlyWhenNothingStandsInTheWay() {
        #expect(verbs(pull(agentReady: false)) == [.reviewInGit])
        #expect(verbs(pull(agentReady: true)) == [.reviewInGit, .handToHarness])
        #expect(verbs(pull(agentReady: true, kind: .checks)) == [.reviewInGit, .fixCI])
        #expect(InboxVerbs.lines(pull(agentReady: true), InboxVerbFacts()).map(\.key) == ["↩", "v"])
    }

    @Test func aTerminalSessionAndOneLunaRunsAreNamedApart() {
        #expect(InboxVerbs.lines(local(.question), InboxVerbFacts())[0].does == "the terminal, to answer there")
        #expect(InboxVerbs.lines(local(.question), InboxVerbFacts(runByLuna: true))[0].does == "the session, in Sessions")
    }

    // MARK: - Why a verb is off

    @Test func offSaysTheMachinesReasonAndOfflineForWhatReachesTheHarness() {
        let plan = ticket("a", "awaiting_approval")
        #expect(InboxVerbs.off(.approve, plan, InboxVerbFacts()) == nil)
        #expect(InboxVerbs.off(.approve, plan, InboxVerbFacts(offs: ["approve": "a gate is not open"])) == "a gate is not open")
        #expect(InboxVerbs.off(.approve, plan, InboxVerbFacts(offline: "Harness offline")) == "Harness offline")
        #expect(InboxVerbs.off(.snooze, plan, InboxVerbFacts(offline: "Harness offline")) == "Harness offline")
        #expect(InboxVerbs.off(.openTicket, plan, InboxVerbFacts(offline: "Harness offline")) == nil)
    }

    @Test func aRequestOfThisMacIsNeverOffline() {
        let facts = InboxVerbFacts(offline: "Harness offline")
        for kind in [InboxQueue.Kind.approval, .waiting, .step] {
            #expect(InboxVerbs.lines(local(kind), facts).allSatisfy { $0.off == nil })
        }
        #expect(InboxVerbs.lines(local(.question, answerable: true), facts).allSatisfy { $0.off == nil })
    }

    // MARK: - The foot

    @Test func theFootIsSnoozeAndDoneButOpenForAMarkedItem() {
        #expect(InboxVerbs.foot(ticket("a", "awaiting_approval")) == [.snooze, .done])
        #expect(InboxVerbs.foot(local(.approval)) == [.snooze])
        #expect(InboxVerbs.foot(marked(snoozed: "2026-12-25T10:00:00.000Z")) == [.open])
        #expect(InboxVerbs.foot(marked(done: "2026-12-24T10:00:00.000Z")) == [.open])
    }

    // MARK: - Snooze

    @Test func snoozeRowsHaveTheStudysWordsAndTimes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10, minute: 40))!
        let rows = InboxVerbs.snoozeRows(now: wednesday, calendar: calendar)
        #expect(rows.map(\.title) == ["In an hour", "In 3 hours", "Tomorrow", "Monday"])
        #expect(rows.map(\.time) == ["11:40", "13:40", "Thu 09:00", "Mon 09:00"])
        #expect(rows[0].until == wednesday.addingTimeInterval(3_600))
    }

    // MARK: - Approve together

    @Test func togetherLeavesOutAShipAndAGateThatIsNotTogether() {
        let plan = ticket("a", "awaiting_approval"), check = ticket("b", "awaiting_test_check")
        let apart = ticket("c", "awaiting_approval", together: false), ship = ticket("d", "awaiting_ship")
        let off = ticket("e", "awaiting_approval", actions: [TicketJSON.action("approve", "no gate is open")])
        #expect(InboxVerbs.together([plan, check, apart, ship, off]).map(\.id) == [plan.id, check.id])
    }

    @Test func togetherFactsListEachGateAndTheShipsNote() {
        let plan = ticket("a", "awaiting_approval"), check = ticket("b", "awaiting_test_check"), ship = ticket("d", "awaiting_ship")
        let labels = [plan.id: "LUNA-41", check.id: "LUNA-44", ship.id: "LUNA-38"]
        let facts = InboxVerbs.togetherFacts([plan, check], all: [plan, check, ship], labels: labels)
        #expect(facts == [
            KeyPrompt.Fact(label: "LUNA-41 · the plan", value: "Moves on to Build with the plan as written"),
            KeyPrompt.Fact(label: "LUNA-44 · the test check", value: "Moves on to Build"),
            KeyPrompt.Fact(label: "LUNA-38", value: "Ships one at a time: shipping always asks on its own.")])
        #expect(InboxVerbs.togetherFacts([plan], all: [plan], labels: labels).count == 1)
    }
}
