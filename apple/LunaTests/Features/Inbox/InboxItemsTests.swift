import Testing
import Foundation
import LunaMachine
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The window's items, pure: each item's kind and group, the sections of a view, the search, the Filter, the folds and the keys' views.
struct InboxItemsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var facts: InboxItemFacts { InboxItemFacts(now: now) }

    private func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }

    private func pr(_ n: Int, repository: String = "acme/pandacode") -> GitHubPullRequest {
        var p = GitHubPullRequest(repository: repository, number: n, title: "PR \(n)",
                                  url: URL(string: "https://github.com/\(repository)/pull/\(n)")!, author: "mkato", branch: "b\(n)",
                                  isDraft: false, updatedAt: ago(3600), checks: .passing, review: .none, hasConflicts: false)
        p.createdAt = ago(3600)
        return p
    }

    private func queued(_ kind: InboxQueue.Kind, _ id: String, since: TimeInterval = 60) -> InboxQueue.Entry {
        InboxQueue.Entry(id: id, kind: kind, since: ago(since))
    }

    private func machine(_ key: String, kind: String = "ticket", split: String = "approve", task: String? = nil, priority: String? = nil, overdue: Bool = false,
                         since: String = "2026-12-01T10:00:00.000Z", seen: String? = nil, done: String? = nil, snoozed: String? = nil) -> MachineInbox.Item {
        InboxJSON.read(InboxJSON.item(key, kind: kind, split: split, task: task, title: "Title \(key)", why: "waits", since: since, gate: nil,
                                      priority: priority, overdue: overdue, actions: [], seen: seen, done: done, snoozed: snoozed))
    }

    private func entry(_ m: MachineInbox.Item, state: String? = nil, pr: GitHubPullRequest? = nil) -> InboxQueue.Entry {
        InboxQueue.machineEntry(.init(item: m, state: state, pr: pr), git: true, ready: [])
    }

    private func sections(_ needs: [InboxItem], snoozed: [InboxItem] = [], done: [InboxItem] = [], view: InboxView = .needsYou,
                          query: String = "", filter: InboxFilter = .all) -> [InboxSection] {
        InboxItems.sections(needs: needs, snoozed: snoozed, done: done, view: view, query: query, filter: filter)
    }

    /// One item in each of the seven groups, oldest group last, so that the order is the group's and not the age's.
    private var oneEach: [InboxItem] {
        [InboxItems.item(queued(.approval, "approval-a", since: 10), facts: facts),
         InboxItems.item(entry(machine("task:p")), facts: facts),
         InboxItems.item(queued(.proposal, "proposal-a"), facts: facts),
         InboxItems.item(entry(machine("task:f", split: "failed")), facts: facts),
         InboxItems.item(entry(machine("pr:acme/pandacode#7", kind: "pr", split: "pr"), pr: pr(7)), facts: facts),
         InboxItems.item(queued(.quiet, "quiet-a"), facts: facts),
         InboxItems.item(entry(machine("base:acme/app:base", kind: "base", split: "machine")), facts: facts)]
    }

    // MARK: - Kinds and groups

    @Test func eachQueueKindMapsToItsKindAndGroup() {
        let table: [(InboxQueue.Kind, InboxKind, InboxGroup)] = [
            (.approval, .approval, .questions), (.question, .question, .questions), (.waiting, .waiting, .questions), (.step, .step, .questions),
            (.plan, .plan, .approve), (.ship, .ship, .approve), (.proposal, .proposal, .review), (.failed, .failed, .failed),
            (.review, .pr, .pulls), (.checks, .pr, .pulls), (.pull, .pr, .pulls),
            (.quiet, .session, .quiet), (.stale, .quiet, .quiet), (.machine, .other, .setup)]
        for (queue, kind, group) in table {
            let item = InboxItems.item(queued(queue, "x"), facts: facts)
            #expect(item.kind == kind && item.group == group, "\(queue)")
        }
    }

    @Test func eachMachineKindMapsToItsKindAndGroup() {
        let table: [(String, String, InboxKind, InboxGroup)] = [
            ("pr", "pr", .pr, .pulls), ("ticket_draft", "machine", .draft, .review), ("compliance_draft", "machine", .draft, .review),
            ("base", "machine", .base, .setup), ("mcp", "machine", .mcp, .setup), ("budget", "machine", .budget, .setup),
            ("jira", "machine", .jira, .setup), ("changes", "review", .proposal, .review), ("later", "unknown", .other, .setup)]
        for (kind, split, expected, group) in table {
            let m = machine("k:\(kind)", kind: kind, split: split)
            #expect(InboxKind.of(m, state: nil) == expected && expected.group == group, "\(kind)")
            #expect(InboxItems.item(entry(m), facts: facts).kind == expected && InboxItems.marked(m, facts: facts).kind == expected, "\(kind)")
        }
    }

    @Test func aTicketsKindComesFromItsStateThenItsSplit() {
        let states: [(String, InboxKind)] = [
            ("awaiting_approval", .plan), ("awaiting_test_check", .check), ("awaiting_design", .design), ("awaiting_setup", .setup),
            ("awaiting_ship", .ship), ("awaiting_answers", .answers), ("reviewing_memory", .memory), ("escalated", .failed), ("paused_rate_limit", .paused)]
        for (state, kind) in states {
            #expect(InboxKind.ticket(split: .machine, state: state) == kind, "\(state)")
        }
        let splits: [(MachineInbox.Split, InboxKind)] = [(.approve, .plan), (.review, .answers), (.failed, .failed), (.stale, .quiet), (.machine, .other)]
        for (split, kind) in splits { #expect(InboxKind.ticket(split: split, state: nil) == kind) }
        #expect(InboxKind.ticket(split: .approve, state: "building") == .plan, "a state with no gate of its own leaves the split")
    }

    @Test func theStatesOfTheFactsReachTheItem() {
        let id = UUID().uuidString.lowercased()
        let m = machine("task:\(id)", task: id)
        var f = facts
        #expect(InboxItems.item(entry(m), facts: f).kind == .plan)
        f.states[id] = "awaiting_ship"
        #expect(InboxItems.item(entry(m), facts: f).kind == .ship && InboxItems.marked(m, facts: f).kind == .ship)
        #expect(InboxItems.item(entry(m), facts: f).taskId == UUID(uuidString: id))
    }

    @Test func everyKindHasWordsASymbolAndAGroup() {
        #expect(InboxKind.allCases.count == 23)
        for kind in InboxKind.allCases { #expect(!kind.label.isEmpty && !kind.symbol.isEmpty, "\(kind)") }
        #expect(InboxKind.approval.tone == .approval && InboxKind.question.tone == .question && InboxKind.ship.tone == .good)
        #expect(InboxKind.failed.tone == .bad && InboxKind.session.tone == .idle && InboxKind.plan.tone == .accent)
        #expect(InboxGroup.allCases.map(\.label) == ["Questions", "Approve", "Review", "Failed", "Pull requests", "Gone quiet", "Setup"])
        #expect(InboxGroup.allCases.filter(\.faint) == [.quiet])
    }

    // MARK: - The sidebar's views

    @Test func theDigitsAndTheCycleFollowTheSidebar() {
        #expect(InboxView.digits == [.needsYou, .changed, .snoozed, .done, .group(.questions), .group(.approve), .group(.review), .group(.failed), .group(.pulls)])
        #expect(InboxView.cycle == [.needsYou, .changed, .snoozed, .done] + InboxGroup.allCases.map(InboxView.group))
        #expect(InboxView.digits.map(\.title) == ["Needs you", "What changed", "Snoozed", "Done", "Questions", "Approve", "Review", "Failed", "Pull requests"])
        #expect(InboxView.project("luna-notch").title == "luna-notch")
    }

    @Test func stepGoesRoundTheEnd() {
        #expect(InboxView.step(from: .needsYou, by: 1) == .changed)
        #expect(InboxView.step(from: .needsYou, by: -1) == .group(.setup))
        #expect(InboxView.step(from: .group(.setup), by: 1) == .needsYou)
        #expect(InboxView.step(from: .project("luna-notch"), by: 1) == .changed, "a project steps from Needs you")
    }

    // MARK: - Order

    @Test func lateComesFirstThenPriorityThenOldestAndRequestsOfThisMacKeepTheirOrder() {
        let local1 = InboxItems.item(queued(.question, "question-b", since: 5), facts: facts)
        let local2 = InboxItems.item(queued(.approval, "approval-b", since: 50), facts: facts)
        let old = InboxItems.item(entry(machine("task:old", since: "2026-10-01T10:00:00.000Z")), facts: facts)
        let p1 = InboxItems.item(entry(machine("task:p1", priority: "P1")), facts: facts)
        let p0 = InboxItems.item(entry(machine("task:p0", priority: "P0", since: "2026-12-02T10:00:00.000Z")), facts: facts)
        let p0older = InboxItems.item(entry(machine("task:p0o", priority: "P0")), facts: facts)
        let late = InboxItems.item(entry(machine("task:late", priority: "P3", overdue: true)), facts: facts)
        let sorted = InboxItems.sorted([old, p1, local1, p0, late, local2, p0older])
        #expect(sorted.map(\.id) == ["question-b", "approval-b", "machine-task:late", "machine-task:p0o", "machine-task:p0", "machine-task:p1", "machine-task:old"])
    }

    // MARK: - Sections

    @Test func needsYouHoldsTheSevenGroupsInOrderAndLeavesAnEmptyOneOut() {
        let all = sections(oneEach)
        #expect(all.map(\.group) == InboxGroup.allCases.map(Optional.some))
        #expect(all.map(\.faint) == [false, false, false, false, false, true, false])
        #expect(all.map(\.title) == InboxGroup.allCases.map(\.label) && all.map(\.id) == InboxGroup.allCases.map(\.rawValue))
        let without = sections(oneEach.filter { $0.group != .failed })
        #expect(without.map(\.group) == [.questions, .approve, .review, .pulls, .quiet, .setup])
        #expect(sections([]).isEmpty)
    }

    @Test func aGroupViewHoldsItsOneGroup() {
        let one = sections(oneEach, view: .group(.pulls))
        #expect(one.map(\.group) == [.pulls] && one.first?.items.count == 1)
        #expect(sections(oneEach.filter { $0.group != .pulls }, view: .group(.pulls)).isEmpty)
    }

    @Test func aProjectViewHoldsItsItemsByGroup() {
        let items = oneEach
        let held = sections(items, view: .project("pandacode"))
        #expect(held.map(\.group) == [.pulls] && held.flatMap(\.items).map(\.id) == ["machine-pr:acme/pandacode#7"])
        #expect(sections(items, view: .project("nowhere")).isEmpty)
    }

    @Test func snoozedHoldsOneSectionSoonestToWakeFirst() {
        let later = InboxItems.marked(machine("task:later", snoozed: "2026-12-26T10:00:00.000Z"), facts: facts)
        let sooner = InboxItems.marked(machine("task:sooner", snoozed: "2026-12-25T10:00:00.000Z"), facts: facts)
        let here = InboxItems.heldHere(queued(.review, "review-x"), until: Date(timeIntervalSince1970: 1_000), facts: facts)
        let s = sections([], snoozed: [later, sooner, here], view: .snoozed)
        #expect(s.count == 1 && s[0].group == nil && s[0].title == "Snoozed" && s[0].id == "Snoozed")
        #expect(s[0].items.map(\.id) == ["review-x", "marked-task:sooner", "marked-task:later"])
        #expect(here.snoozedUntil == Date(timeIntervalSince1970: 1_000) && sooner.snoozedUntil != nil && sooner.doneAt == nil)
        #expect(sections([], view: .snoozed).isEmpty)
    }

    @Test func doneHoldsOneSectionNewestFirst() {
        let first = InboxItems.marked(machine("task:a", done: "2026-12-20T10:00:00.000Z"), facts: facts)
        let last = InboxItems.marked(machine("task:b", done: "2026-12-22T10:00:00.000Z"), facts: facts)
        let s = sections([], done: [first, last], view: .done)
        #expect(s.count == 1 && s[0].title == "Done" && s[0].items.map(\.id) == ["marked-task:b", "marked-task:a"])
        #expect(last.doneAt != nil && last.id == "marked-task:b")
    }

    @Test func whatChangedHasNoSections() {
        #expect(sections(oneEach, snoozed: oneEach, done: oneEach, view: .changed).isEmpty)
    }

    // MARK: - Search and Filter

    @Test func theSearchReadsTheEntrysWordsAndTheMachinesTitleAndWhy() {
        let items = oneEach
        #expect(sections(items, query: "PANDACODE").flatMap(\.items).map(\.group) == [.pulls])
        #expect(sections(items, query: "  title task:f ").flatMap(\.items).map(\.group) == [.failed])
        #expect(sections(items, query: "waits").flatMap(\.items).count == 4, "the machine's why")
        #expect(sections(items, query: "no such word").isEmpty)
        let m = machine("task:needle")
        #expect(InboxItems.marked(m, facts: facts).haystack.contains("title task:needle"))
    }

    @Test func eachFilterNarrowsTheList() {
        let late = InboxItems.item(entry(machine("task:late", overdue: true)), facts: facts)
        let p0 = InboxItems.item(entry(machine("task:p0", priority: "P0")), facts: facts)
        let p1 = InboxItems.item(entry(machine("task:p1", priority: "P1")), facts: facts)
        let p2 = InboxItems.item(entry(machine("task:p2", priority: "P2")), facts: facts)
        let pull = InboxItems.item(entry(machine("pr:acme/pandacode#7", kind: "pr", split: "pr"), pr: pr(7)), facts: facts)
        let all = [late, p0, p1, p2, pull]
        func ids(_ f: InboxFilter) -> [String] { sections(all, filter: f).flatMap(\.items).map(\.id).sorted() }
        #expect(ids(.all).count == 5)
        #expect(ids(.late) == ["machine-task:late"])
        #expect(ids(.pressing) == ["machine-task:p0", "machine-task:p1"])
        #expect(ids(.project("pandacode")) == ["machine-pr:acme/pandacode#7"])
        #expect([InboxFilter.all, .late, .pressing, .project("luna-notch")].map(\.label) == ["Everything", "Late only", "P0 and P1", "luna-notch"])
    }

    // MARK: - Folds, walk, counts

    @Test func aSectionStartsOpenAndAToggleFoldsIt() {
        let s = sections(oneEach)
        let quiet = s.first { $0.group == .quiet }!
        #expect(InboxItems.isOpen(quiet, toggled: []), "Gone quiet starts open, as the study draws it")
        #expect(!InboxItems.isOpen(quiet, toggled: ["quiet"]))
        #expect(InboxItems.isOpen(s[0], toggled: ["quiet"]))
    }

    @Test func theWalkSkipsAFoldedSection() {
        let s = sections(oneEach)
        #expect(InboxItems.order(s, toggled: []).count == 7)
        let walk = InboxItems.order(s, toggled: ["approve", "quiet"])
        #expect(walk.count == 5 && !walk.contains("machine-task:p") && !walk.contains("quiet-a"))
        #expect(InboxItems.order(s, toggled: ["approve"]).first == "approval-a")
    }

    @Test func countsHoldEveryGroup() {
        let c = InboxItems.counts(oneEach + [InboxItems.item(queued(.question, "question-c"), facts: facts)])
        #expect(c.count == 7 && c[.questions] == 2 && c[.approve] == 1 && c[.setup] == 1)
        #expect(InboxItems.counts([]).values.allSatisfy { $0 == 0 })
    }

    // MARK: - Project, priority, seen

    @Test func theProjectIsTheTicketsThenThePullRequestsThenTheAskers() {
        var board = Board()
        let luna = BoardProject(name: "luna-notch", hue: 2), panda = BoardProject(name: "pandacode", hue: 5)
        board.projects = [luna, panda]
        var task = BoardTask(number: 1, title: "Fix it", columnId: "backlog", order: 1)
        task.projectId = luna.id
        board.tasks = [task]
        let f = InboxItemFacts(board: board, now: now)

        let ticket = InboxItems.item(entry(machine("task:t", task: task.id.uuidString.lowercased())), facts: f)
        #expect(ticket.project == InboxProject(name: "luna-notch", hex: "2E9E8F") && ticket.taskId == task.id)

        let pull = InboxItems.item(entry(machine("pr:acme/pandacode#7", kind: "pr", split: "pr"), pr: pr(7)), facts: f)
        #expect(pull.project == InboxProject(name: "pandacode", hex: "C9A227"))
        let unknown = InboxItems.item(queued(.review, "review-z"), facts: f)
        #expect(unknown.project == nil)

        var ask = queued(.approval, "approval-c")
        ask.asker = InboxQueue.Asker(who: "Codex in the assistant", project: "luna-notch")
        #expect(InboxItems.item(ask, facts: f).project == InboxProject(name: "luna-notch", hex: "2E9E8F"))

        var board2 = Board()
        board2.projects = [luna]
        var waiting = queued(.waiting, "waiting-a")
        waiting.item = Inbox.Item(kind: .waiting, taskId: task.id, since: ago(60), ticket: "LUNA-1", text: "waits")
        board2.tasks = [task]
        #expect(InboxItems.item(waiting, facts: InboxItemFacts(board: board2, now: now)).project?.name == "luna-notch")
        #expect(InboxItems.item(waiting, facts: InboxItemFacts(board: board2, now: now)).taskId == task.id)
    }

    @Test func projectsAreCountedMostFirstThenByName() {
        func item(_ name: String, _ n: Int) -> InboxItem {
            var i = InboxItems.item(queued(.review, "review-\(name)\(n)"), facts: facts)
            i.project = InboxProject(name: name, hex: "FFFFFF")
            return i
        }
        let none = InboxItems.item(queued(.review, "review-none"), facts: facts)
        let list = InboxItems.projects([item("zeta", 1), item("alpha", 1), item("zeta", 2), item("beta", 1), none, item("zeta", 3), item("beta", 2)])
        #expect(list.map { $0.project.name } == ["zeta", "beta", "alpha"] && list.map { $0.count } == [3, 2, 1])
        #expect(InboxItems.projects([none]).isEmpty)
    }

    @Test func aRequestOfThisMacIsUnseenUntilItWasPickedAndTheMachinesUntilSeenAt() {
        let ask = queued(.approval, "approval-d")
        var f = facts
        #expect(InboxItems.item(ask, facts: f).unseen && InboxItems.item(ask, facts: f).isLocal)
        f.seenHere = ["approval-d"]
        #expect(!InboxItems.item(ask, facts: f).unseen)
        #expect(!InboxItems.item(queued(.review, "review-q"), facts: facts).unseen && !InboxItems.item(queued(.review, "review-q"), facts: facts).isLocal)
        #expect(InboxItems.item(entry(machine("task:u")), facts: facts).unseen)
        #expect(!InboxItems.item(entry(machine("task:s", seen: "2026-12-02T10:00:00.000Z")), facts: facts).unseen)
        #expect(InboxItems.marked(machine("task:m"), facts: facts).unseen && !InboxItems.marked(machine("task:n", seen: "2026-12-02T10:00:00.000Z"), facts: facts).unseen)
    }

    @Test func priorityAndLateComeFromTheMachinesItem() {
        let i = InboxItems.item(entry(machine("task:x", priority: "P1", overdue: true)), facts: facts)
        #expect(i.priority == .p1 && i.overdue && i.since == InboxJSON.read(InboxJSON.item("a")).since)
        let plain = InboxItems.item(queued(.review, "review-p"), facts: facts)
        #expect(plain.priority == nil && !plain.overdue)
    }

    @Test func anAskerNamesItsAgent() {
        #expect(InboxQueue.Asker(who: "Codex").agent == nil)
        #expect(InboxQueue.Asker(who: "Codex", project: "luna-notch", agent: .codex).agent == .codex)
    }
}
