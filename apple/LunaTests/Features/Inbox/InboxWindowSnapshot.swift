import Testing
import AppKit
import SwiftUI
import LunaDesign
import LunaMachine
@testable import Luna
import LunaCore
@testable import BuddyEngine

/// Renders the Inbox mode of the window (`InboxSidebar`, `InboxListView`, `InboxInspector`) to PNGs, light and dark, for a person to
/// compare with `docs/design/plan/inbox.html`. Each state has its own store, deck and machine: nothing is read or sent.
/// Opt-in: `TEST_RUNNER_LUNA_SNAPSHOT_DIR=/some/dir xcodebuild test -testPlan Snapshots "-only-testing:LunaSnapshots/InboxWindowSnapshot"`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"] != nil), .tags(.snapshot))
struct InboxWindowSnapshot {
    /// What stands for the machine's inbox: lists the test sets, marks it ignores.
    @MainActor
    @Observable
    final class Source: InboxMachineSource {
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
        func mark(_ key: String, _ mark: InboxMark, rev: Int?) async -> String? { nil }
        func rev(of key: String) -> Int? { 1 }
        func approveAll(_ gates: InboxApproveAll) async throws -> [InboxApproved.Result] { [] }
        func digestSeen() async -> String? { nil }
        func refresh() {}
        func seenUpTo(_ at: Date) async -> String? { nil }
    }

    /// One state's stores.
    struct Rig {
        let store: InboxStore
        let deck: InboxDeck
        let machine: InboxMachine
        let board: BoardStore
        let source: Source
    }

    private static func id(_ n: Int) -> String { "0f8c1d1e-0000-4000-8000-0000000000" + String(format: "%02d", n) }
    private static func ago(_ minutes: Double) -> String { Date().addingTimeInterval(-minutes * 60).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    private static func ahead(_ minutes: Double) -> String { ago(-minutes) }

    /// The machine's item, with the project and the person the study's rows show.
    private static func item(_ key: String, kind: String = "ticket", split: String = "approve", task: Int? = nil, title: String, why: String,
                             minutes: Double, project: (String, Double)? = ("luna-notch", 0.58), who: String? = nil,
                             gate: Bool = true, together: Bool = true, overdue: Bool = false, priority: String? = nil, state: String? = nil, seen: Bool = true,
                             snoozed: String? = nil, done: String? = nil, pr: (String, Int)? = nil) -> MachineInbox.Item {
        var wire = InboxJSON.item(key, kind: kind, split: split, task: task.map(id), title: title, why: why, since: ago(minutes),
                                  gate: gate ? "g\(task ?? 0)" : nil, together: together, priority: priority, overdue: overdue,
                                  actions: gate ? [TicketJSON.action("approve")] : [], seen: seen ? ago(1) : nil, done: done, snoozed: snoozed)
        guard case .object(var fields) = wire else { return InboxJSON.read(wire) }
        if let project { fields["project"] = WireValue.object(["name": WireValue.string(project.0), "hue": WireValue.double(project.1)]) }
        if let who { fields["who"] = WireValue.object(["login": WireValue.string(who)]) }
        if let state { fields["state"] = WireValue.string(state) }
        if let pr {
            fields["pr"] = WireValue.object(["repo": WireValue.string("acme/\(pr.0)"), "number": WireValue.int(pr.1),
                                             "url": WireValue.string("https://github.com/acme/\(pr.0)/pull/\(pr.1)")])
        }
        wire = .object(fields)
        return InboxJSON.read(wire)
    }

    static var plan: MachineInbox.Item {
        item("task:\(id(41))", task: 41, title: "Resume sessions after a restart", why: "approve plan", minutes: 52, state: "awaiting_approval")
    }

    /// The study's needs: two plans one yes approves, a failed run, questions before a plan, a pull request, a setup.
    static var needs: [MachineInbox.Item] {
        [plan,
         item("task:\(id(44))", task: 44, title: "Slack digest skips muted channels", why: "approve plan", minutes: 190, project: ("pandacode", 0.08),
              overdue: true, priority: "P1", state: "awaiting_approval"),
         item("task:\(id(48))", split: "failed", task: 48, title: "Warm agents keep their MCP host", why: "lint failed 3 times on McpHost.swift",
              minutes: 240, project: ("pandacode", 0.08), gate: false, together: false, state: "escalated"),
         item("task:\(id(39))", split: "review", task: 39, title: "Board week strip", why: "answer questions", minutes: 60, together: false, state: "awaiting_answers"),
         item("pr:acme/pandacode#212", kind: "pr", split: "pr", title: "acme/pandacode#212 Warm agents keep their MCP host", why: "Review requested",
              minutes: 3 * 1440, project: ("pandacode", 0.08), who: "mkato", gate: false, pr: ("pandacode", 212)),
         item("base:acme/luna-notch:base", kind: "base", split: "machine", title: "acme/luna-notch", why: "node:22-bookworm waits for approval",
              minutes: 300, gate: false)]
    }

    static func question() -> PendingQuestion {
        PendingQuestion(sessionId: "claude-1", header: "Cards", question: "Which stale cards should I archive?",
                        options: ["Every card idle for a month", "Only the done ones", "Ask me for each"])
    }

    static func approval() -> ApprovalInfo {
        ApprovalInfo(sessionId: "claude-1", tool: "Bash", command: "xcodebuild -scheme Luna test", reason: "Run the tests for the notch's queue")
    }

    private static func notice(_ n: Int, _ kind: String, task: Int, minutes: Double, title: String, key: String, line: String? = nil, tone: String = "plain",
                               actor: String? = nil) -> MachineNotice {
        var fields: [String: WireValue] = ["id": .string("n\(n)"), "kind": .string(kind), "ref": ["entity": "task", "id": .string(id(task))],
                                           "at": .string(ago(minutes)), "seenAt": .null, "title": .string(title), "key": .string(key), "tone": .string(tone)]
        if let line { fields["line"] = .string(line) }
        if let actor { fields["actor"] = .string(actor) }
        let made: MachineNotice = try! WireValue.object(fields).decoded()
        return made
    }

    /// A state's stores. The board knows the tickets by the ids the machine's items carry.
    static func rig(needs: [MachineInbox.Item] = needs, questions: [PendingQuestion] = [], approvals: [ApprovalInfo] = [],
                    configure: (Source) -> Void = { _ in }) -> Rig {
        let board = BoardStore(folders: ProjectFolders(defaults: nil))
        let notch = board.addProject(named: "luna-notch")
        board.editProject(notch.id) { $0.prefix = "LUNA"; $0.hue = 0 }
        let panda = board.addProject(named: "pandacode")
        board.editProject(panda.id) { $0.prefix = "PAN"; $0.hue = 2 }
        board.update { model in
            let named: [(Int, String, UUID)] = [(41, "Resume sessions after a restart", notch.id), (44, "Slack digest skips muted channels", panda.id),
                                                (48, "Warm agents keep their MCP host", panda.id), (39, "Board week strip", notch.id),
                                                (36, "Codex in the assistant", notch.id)]
            for (n, title, project) in named {
                var t = BoardTask(number: n, title: title, columnId: BoardStage.triage.rawValue, order: Double(n))
                t.id = UUID(uuidString: id(n))!
                t.number = n
                t.projectId = project
                model.tasks.append(t)
            }
        }

        let machine = InboxMachine(reads: { .init(tickets: true, github: true) })
        let source = Source()
        source.items = needs
        configure(source)
        machine.take(source)
        let deck = InboxDeck(held: HookServer.HeldRequests(), collaborators: InboxDeck.Collaborators(), sleep: { _ in })
        deck.source = { [weak machine] _ in
            var s = InboxQueue.Sources()
            s.questions = questions
            s.approvals = approvals
            s.machine = (machine?.items ?? []).map { InboxQueue.MachineCard(item: $0) }
            return s
        }
        let store = InboxStore(deck: deck, machine: machine, board: board, git: GitStore(), hasMachine: { true }, marksSeen: false)
        return Rig(store: store, deck: deck, machine: machine, board: board, source: source)
    }

    private func write(_ view: some View, _ name: String, width: CGFloat, height: CGFloat, dark: Bool) throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"]!)
        let host = NSHostingView(rootView: view.frame(width: width, height: height).environment(\.colorScheme, dark ? .dark : .light).lunaEnvironment())
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: dir.appendingPathComponent("inbox-\(name)-\(dark ? "dark" : "light").png"))
    }

    /// The window as `AgentsView` places the mode: the sidebar under the switch, the list, the 400 pt panel while an item is picked.
    private func window(_ rig: Rig, panel: Bool = true) -> some View {
        let store = rig.store
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                WindowModeSwitch(modes: AgentsView.modes(gitBadge: 0, inboxBadge: store.needsYou), selection: .constant(AgentsView.Mode.inbox))
                    .padding(.horizontal, 10).padding(.top, 34).padding(.bottom, 8)
                InboxSidebar()
            }
            .frame(width: 260).background(SidebarGround())
            InboxListView(inspector: .constant(panel))
                .background(SettingsTheme.page)
            if panel, let pick = store.pick {
                InboxInspector(item: pick, now: Date())
                    .frame(width: 400).frame(maxHeight: .infinity)
                    .background(SettingsTheme.page)
                    .overlay(alignment: .leading) { Rectangle().fill(WindowChrome.hairline).frame(width: 1) }
            }
        }
        // Every store the window reads is this state's, in place of the app's.
        .environment(store).environment(rig.deck).environment(rig.machine).environment(rig.board)
    }

    private func render(_ rig: Rig, _ name: String, width: CGFloat = 1440, height: CGFloat = 900, panel: Bool = true) throws {
        for dark in [false, true] {
            NSAppearance.current = NSAppearance(named: dark ? .darkAqua : .aqua)
            try write(window(rig, panel: panel), name, width: width, height: height, dark: dark)
        }
    }

    private func pick(_ rig: Rig, _ kind: InboxKind) throws {
        rig.store.selected = try #require(rig.store.needs.first { $0.kind == kind }).id
    }

    // MARK: States

    @Test func renderNeedsYouWithAPlan() throws {
        let rig = Self.rig(questions: [Self.question()], approvals: [Self.approval()])
        try pick(rig, .plan)
        try render(rig, "needs-plan")
        try render(rig, "needs-plan-1180", width: 1180)
    }

    @Test func renderASessionsQuestion() throws {
        let rig = Self.rig(questions: [Self.question()], approvals: [Self.approval()])
        try pick(rig, .question)
        try render(rig, "needs-question")
    }

    @Test func renderACommandToAllow() throws {
        let rig = Self.rig(questions: [Self.question()], approvals: [Self.approval()])
        try pick(rig, .approval)
        try render(rig, "needs-command")
    }

    @Test func renderWhatChanged() throws {
        let rig = Self.rig(questions: [Self.question()]) { source in
            source.feedSeenAt = Date().addingTimeInterval(-6 * 3600)
            source.feed = [
                Self.notice(1, "needs_you", task: 41, minutes: 52, title: "The plan for LUNA-41 is ready", key: "LUNA-41"),
                Self.notice(2, "shipped", task: 36, minutes: 150, title: "LUNA-36 shipped", key: "LUNA-36", line: "Merged into main by mkato", tone: "good", actor: "mkato"),
                Self.notice(3, "escalated", task: 48, minutes: 240, title: "PAN-48 stopped", key: "PAN-48", line: "lint failed 3 times on McpHost.swift", tone: "bad"),
                Self.notice(4, "gate_overdue", task: 44, minutes: 60 * 20, title: "The plan for PAN-44 waits too long", key: "PAN-44", tone: "warn"),
            ]
        }
        rig.store.view = .changed
        rig.store.selectedEntry = rig.store.feedEntries.first?.id
        try render(rig, "changed")
    }

    @Test func renderSnoozed() throws {
        let rig = Self.rig(needs: Array(Self.needs.prefix(3))) { source in
            source.snoozed = [
                Self.item("task:\(Self.id(36))", task: 36, title: "Codex in the assistant", why: "approve plan", minutes: 300, state: "awaiting_approval",
                          snoozed: Self.ahead(180)),
                Self.item("pr:acme/pandacode#205", kind: "pr", split: "pr", title: "acme/pandacode#205 Composer keeps the draft", why: "Review requested",
                          minutes: 2000, project: ("pandacode", 0.08), who: "ana-l", gate: false, snoozed: Self.ahead(60 * 20), pr: ("pandacode", 205)),
            ]
        }
        rig.store.view = .snoozed
        rig.store.selected = rig.store.snoozed.first?.id
        try render(rig, "snoozed")
    }

    @Test func renderInboxZero() throws {
        let rig = Self.rig(needs: []) { source in
            source.done = [Self.item("task:\(Self.id(36))", task: 36, title: "Codex in the assistant", why: "approve plan", minutes: 400, gate: false, done: Self.ago(30))]
            source.snoozed = [Self.item("task:\(Self.id(39))", task: 39, title: "Board week strip", why: "approve plan", minutes: 500, gate: false, snoozed: Self.ahead(240))]
        }
        try render(rig, "zero", height: 700, panel: false)
    }

    @Test func renderHarnessOffline() throws {
        let rig = Self.rig(questions: [Self.question()], approvals: [Self.approval()]) { source in
            source.isDown = true
            source.refusal = "The Luna machine isn't running."
        }
        try pick(rig, .question)
        try render(rig, "offline")
    }

    @Test func renderThePanelHidden() throws {
        let rig = Self.rig(questions: [Self.question()], approvals: [Self.approval()])
        try pick(rig, .plan)
        try render(rig, "panel-hidden", panel: false)
    }
}
