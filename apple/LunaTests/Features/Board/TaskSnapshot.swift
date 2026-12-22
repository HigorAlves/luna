import AppKit
import LunaDesign
import LunaMachine
import SwiftUI
import Testing
@testable import Luna
import LunaCore
@testable import BuddyEngine

/// Renders the task's full page (each lane of the demo database, the Timeline tab, each extra tab) and its inspector to PNGs, light and
/// dark, from the machine's real answers over the demo database (`Packages/LunaMachine/Tests/LunaMachineTests/Fixtures/task-view`).
/// Opt-in: `TEST_RUNNER_LUNA_SNAPSHOT_DIR=/some/dir xcodebuild test -only-testing:LunaTests/TaskSnapshot`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"] != nil), .tags(.snapshot))
struct TaskSnapshot {
    private static let fixtures = LunaSources.appRoot
        .appending(path: "Packages/LunaMachine/Tests/LunaMachineTests/Fixtures/task-view")

    private func data(_ name: String) throws -> Data { try Data(contentsOf: Self.fixtures.appending(path: "\(name).json")) }
    private func list() throws -> [WireValue] { try JSONDecoder().decode([WireValue].self, from: data("tasks")) }
    private func detail(_ key: String) throws -> TicketDetail { try JSONDecoder().decode(TicketDetail.self, from: data("detail-\(key)")) }
    private func timeline(_ key: String, stages: Bool = false) throws -> TaskTimeline { try JSONDecoder().decode(TaskTimeline.self, from: data("timeline-\(stages ? "stages-" : "")\(key)")) }

    private func write(_ name: String, width: CGFloat, height: CGFloat, folder: String? = nil, _ view: @MainActor () async throws -> some View) async throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"]!)
        let dir = folder.map { base.deletingLastPathComponent().appending(path: $0) } ?? base
        for dark in [false, true] {
            NSAppearance.current = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: try await view().frame(width: width, height: height).background(SettingsTheme.page).tint(SettingsTheme.accent).environment(\.colorScheme, dark ? .dark : .light).lunaEnvironment())
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = CGRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
            window.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(450))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            window.close()
            try rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
        }
    }

    /// The demo's tickets on a board, and a page for one of them in a tab.
    /// The demo's list with an open suggestion of triage's on one ticket: hours and the planner's one label.
    private func tasks(suggesting key: String?) throws -> Data {
        let raw = try data("tasks")
        guard let key, var rows = try JSONSerialization.jsonObject(with: raw) as? [[String: Any]], let i = rows.firstIndex(where: { $0["identifier"] as? String == key }) else { return raw }
        var record = rows[i]["record"] as? [String: Any] ?? ["kind": "feature", "size": "M", "version": 1]
        record["suggestion"] = ["estimateMinutes": 240, "labels": [TicketJSON.label], "at": "2026-12-02T10:00:00.000Z", "model": "claude-opus", "version": 1]
        rows[i]["record"] = record
        rows[i]["estimateMinutes"] = NSNull()
        return try JSONSerialization.data(withJSONObject: rows)
    }

    private func page(_ key: String, _ section: TicketSection? = nil, mode: TaskTimelineMode? = nil, pr: TaskPrRead? = nil, diff: TicketDiff? = nil, suggesting: Bool = false, story: Bool = false, prDetail: PrDetail? = nil, sheetOpen: Bool = false) async throws -> AnyView {
        let shown = try tasks(suggesting: suggesting ? key : nil)
        let all = try JSONDecoder().decode([WireValue].self, from: shown)
        let rig = MachineBoardRig(tickets: all)
        try await rig.live()
        let listed = try JSONDecoder().decode([MachineTicket].self, from: shown)
        let ticket = try #require(listed.first { $0.identifier == key || (key == "NOID" && $0.identifier == nil) })
        let id = try #require(UUID(uuidString: ticket.id))
        for comment in try JSONDecoder().decode(MachineList<TicketComment>.self, from: data("comments-\(key)")).items { rig.domain.keep(comment) }
        for subtask in try JSONDecoder().decode(MachineList<TicketSubtask>.self, from: data("subtasks-\(key)")).items { rig.domain.keep(subtask) }
        let store = rig.store
        let packs: [TicketPack] = try ([["id": "triage", "kind": "agent", "engines": ["default": "claude:opus", "allowed": ["claude:opus", "claude:haiku", "codex:sol"]], "states": ["triage"]],
                                        ["id": "test_design", "engines": ["default": "claude:sonnet", "allowed": ["claude:sonnet", "claude:opus"]], "states": ["test_design"]],
                                        ["id": "implementing", "engines": ["default": "claude:sonnet", "allowed": ["claude:sonnet", "claude:opus"]], "states": ["implementing"]]] as WireValue).decoded()
        let workspace = TicketWorkspace(id: id, source: rig.domain, verbs: TicketVerbs(source: rig.domain, store: { store }), detail: try detail(key), diff: diff, packs: packs, reads: TicketHost.reads(compact: false),
                                        stages: try timeline(key), everything: try timeline(key), pr: pr, prDetail: prDetail)
        if let mode { workspace.timelineMode = mode }
        if let section { workspace.pick(section) }
        let order = listed.compactMap { UUID(uuidString: $0.id) }
        if story {
            return AnyView(TicketStoryPage(workspace: workspace, task: try #require(store.task(id)), order: order, onOpenSession: { _ in }, onBack: {}, onOpen: { _ in }, sheetOpen: sheetOpen).environment(store).keyRoot(KeyRouter()))
        }
        return AnyView(TicketPage(workspace: workspace, task: try #require(store.task(id)), order: order, onOpenSession: { _ in }, onBack: {}, onOpen: { _ in }).environment(store)
            .keyRoot(KeyRouter()))
    }

    /// A review with its threads, invented, for the Ship group of the story.
    private func review(at ship: String) throws -> PrDetail {
        try JSONDecoder().decode(PrDetail.self, from: Data("""
        {"repo":"acme/ledger","number":12,"state":"open","facts":{"repo":"acme/ledger","number":12,"title":"Fix it","url":"https://github.com/acme/ledger/pull/12","author":"mika","isDraft":false,"headRef":"fix","baseRef":"main","mergeable":"MERGEABLE","mergeState":"CLEAN","unresolvedThreads":1,"checks":{"state":"success","total":0,"passed":0,"failed":[],"all":[]}},
         "threads":[{"id":"t1","path":"Sources/Retry.swift","line":42,"resolved":false,"outdated":false,"comments":[{"author":"mika","body":"Why not cap the tries here?","at":"\(ship)"},{"author":"agent","body":"It is capped by the caller.","at":"\(ship)"}]},
                    {"id":"t2","path":"Sources/Store.swift","line":7,"resolved":true,"outdated":false,"comments":[{"author":"mika","body":"Rename this.","at":"\(ship)"}]}],
         "reviews":[{"author":"mika","state":"CHANGES_REQUESTED","at":"\(ship)"}],"files":[]}
        """.utf8))
    }

    /// Each workbench tab on a ticket that has it, and the 1200 page with its sheet open.
    @Test func renderTheWorkbench() async throws {
        let cases: [(String, TicketSection)] = [("ATL-5", .detail), ("ATL-3", .runs), ("LED-3", .pr), ("LED-1", .review), ("REL-3", .tests), ("ATL-4", .evidence)]
        for (key, section) in cases {
            let pull = key == "LED-3" ? try review(at: try timeline(key).stages.last?.start ?? "2026-12-01T10:00:00Z") : nil
            try await write("bench-\(section.rawValue)-\(key)", width: 1440, height: 900) { try await page(key, section, story: true, prDetail: pull) }
        }
        try await write("bench-sheet-1200-LED-1", width: 1200, height: 900) { try await page("LED-1", .review, story: true, sheetOpen: true) }
    }

    /// The story page, in the states of the demo data: a plan gate, working, stopped, shipping with a review, done, and a session.
    @Test func renderTheStoryPage() async throws {
        for (key, lane) in [("LED-1", "plan"), ("ATL-3", "build"), ("REL-3", "stopped"), ("LED-3", "ship"), ("ATL-5", "done"), ("REL-2", "session")] {
            let ship = try timeline(key).stages.last?.start ?? "2026-12-01T10:00:00Z"
            let pull = key == "LED-3" ? try review(at: ship) : nil
            try await write("story-1440-\(lane)-\(key)", width: 1440, height: 900) { try await page(key, story: true, prDetail: pull) }
            try await write("story-1200-\(lane)-\(key)", width: 1200, height: 900) { try await page(key, story: true, prDetail: pull) }
        }
    }

    /// A ticket beside the board, as the glance draws it: a demo ticket with its answers, or one made of the wire's words.
    private func glance(_ key: String, suggesting: Bool = false, away: Bool = false) async throws -> some View {
        let shown = try tasks(suggesting: suggesting ? key : nil)
        let rig = MachineBoardRig(tickets: try JSONDecoder().decode([WireValue].self, from: shown))
        try await rig.live()
        let listed = try JSONDecoder().decode([MachineTicket].self, from: shown)
        let ticket = try #require(listed.first { $0.identifier == key })
        let id = try #require(UUID(uuidString: ticket.id))
        for comment in try JSONDecoder().decode(MachineList<TicketComment>.self, from: data("comments-\(key)")).items { rig.domain.keep(comment) }
        let store = rig.store
        let workspace = TicketWorkspace(id: id, source: rig.domain, verbs: TicketVerbs(source: rig.domain, store: { store }), detail: try detail(key), reads: TicketHost.reads(compact: true),
                                        stages: try timeline(key), everything: try timeline(key))
        if away { rig.down() }
        return TicketGlanceView(workspace: workspace, task: try #require(store.task(id)), onOpenSession: { _ in }, onBack: {}, onOpenPage: { _ in }).environment(store).keyRoot(KeyRouter())
    }

    private func glance(wire changes: [String: WireValue], others: [WireValue] = []) async throws -> some View {
        let rig = MachineBoardRig(tickets: [TicketJSON.wire(changes)] + others)
        try await rig.live()
        let store = rig.store
        let workspace = TicketWorkspace(id: TicketJSON.id, source: rig.domain, verbs: TicketVerbs(source: rig.domain, store: { store }), reads: TicketHost.reads(compact: true))
        return TicketGlanceView(workspace: workspace, task: try #require(store.task(TicketJSON.id)), onOpenSession: { _ in }, onBack: {}, onOpenPage: { _ in }).environment(store).keyRoot(KeyRouter())
    }

    /// Each lane of the demo data on its page, opening where the ticket asks.
    @Test func renderEachLane() async throws {
        for (key, lane) in [("ATL-1", "intake"), ("REL-1", "triage"), ("LED-1", "plan"), ("ATL-3", "build"), ("REL-3", "verify"), ("ATL-4", "evidence"), ("LED-3", "ship"), ("ATL-5", "done"), ("LED-4", "cancelled"), ("REL-2", "session")] {
            try await write("task-page-\(lane)-\(key)", width: 1200, height: 1000) { try await page(key) }
        }
    }

    /// The Timeline tab, Everything and Stages only.
    @Test func renderTheTimeline() async throws {
        for key in ["REL-3", "ATL-3", "LED-1", "ATL-5"] {
            try await write("task-timeline-\(key)", width: 1200, height: 1100) { try await page(key, .timeline) }
        }
        try await write("task-timeline-stages-REL-3", width: 1200, height: 900) { try await page("REL-3", .timeline, mode: .stages) }
    }

    /// Who did it, as the history draws it: Activity, the Timeline (page and inspector) and the comments, and every mark at every size.
    @Test func renderTheActorMarks() async throws {
        for key in ["REL-3", "LED-1"] {
            try await write("actors-activity-\(key)", width: 1200, height: 1000) { try await page(key, .activity) }
            try await write("actors-timeline-\(key)", width: 1200, height: 1100) { try await page(key, .timeline, mode: .everything) }
            try await write("actors-timeline-stages-\(key)", width: 1200, height: 900) { try await page(key, .timeline, mode: .stages) }
        }
        try await write("actors-comments-REL-2", width: 1200, height: 1000) { try await page("REL-2", .detail) }
        let actors: [TaskTimeline.Actor] = [.init(kind: .agent, name: "Claude Code", engine: "claude:opus"), .init(kind: .agent, name: "Codex", engine: "codex:sol"),
                                            .init(kind: .agent, name: "Apple Intelligence"), .init(kind: .agent, name: "OpenCode"), .init(kind: .system, name: "Luna"),
                                            .init(kind: .system, name: "GitHub"), .init(kind: .system, name: "Jira"),
                                            .init(kind: .person, name: "you"), .init(kind: .agent, name: "A session")]
        try await write("actors-marks", width: 420, height: 130) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach([14.0, 16, 18, 20], id: \.self) { size in
                    HStack(spacing: 12) { ForEach(Array(actors.enumerated()), id: \.offset) { TaskAvatar(actor: $0.element, size: size) } }
                }
            }
            .padding(12)
        }
    }

    /// Triage's suggestion on a ticket, in the sidebar and on the page.
    @Test func renderTheSuggestion() async throws {
        for width in [280.0, 360, 460] { try await write("suggestion-glance-ATL-1-\(Int(width))", width: width, height: 1000) { try await glance("ATL-1", suggesting: true) } }
        try await write("suggestion-page-ATL-1", width: 1200, height: 1000) { try await page("ATL-1", suggesting: true) }
        try await write("suggestion-wide-ATL-1", width: 1800, height: 1000, folder: "ui") { try await page("ATL-1", suggesting: true) }
    }

    /// Each tab the machine has data for beyond the design's five, once.
    @Test func renderTheExtraTabs() async throws {
        let live = try JSONDecoder().decode(TaskPrRead.self, from: Data("""
        {"pr":{"repo":"acme/ledger","number":214,"url":"https://github.com/acme/ledger/pull/214","state":"open","draft":false,"headRef":"luna/led-charge-idempotency","baseRef":"main",
        "checks":{"state":"failing","passed":11,"total":12,"failed":["unit (macos)"]},"reviewDecision":"review_required","mergeable":"mergeable","unresolvedThreads":2,"autoMerge":false,"fixRounds":1},
        "at":"2026-12-02T17:20:00.000Z","problems":[{"code":"pr_stale","message":"The checks were read 4 minutes ago: GitHub didn't answer in time."}]}
        """.utf8))
        for (key, section, name) in [("LED-1", TicketSection.review, "review"), ("ATL-3", .plan, "plan"), ("REL-3", .tests, "tests"), ("ATL-3", .engines, "engines"), ("ATL-4", .evidence, "evidence"),
                                     ("REL-1", .question, "question"), ("ATL-3", .stopped, "stopped"), ("LED-3", .result, "result"), ("ATL-3", .runs, "runs"), ("ATL-1", .detail, "detail")] {
            try await write("task-tab-\(name)-\(key)", width: 1200, height: 1000) { try await page(key, section) }
        }
        try await write("task-tab-pr-LED-3", width: 1200, height: 1000) { try await page("LED-3", .pr, pr: live) }
        try await write("task-tab-pr-LED-3-unread", width: 1200, height: 800) { try await page("LED-3", .pr) }
    }

    /// The glance beside the board at its three widths: each kind of card, a stack, a suggestion, and the Harness away.
    @Test func renderTheGlance() async throws {
        let parent = "0f8c1d1e-0000-4000-8000-0000000000a1"
        let demos: [(String, String)] = [("plan-gate", "LED-1"), ("stopped", "ATL-3"), ("verify-stopped", "REL-3"), ("questions", "REL-1"), ("ship", "LED-3"), ("done", "ATL-5"),
                                         ("cancelled", "LED-4"), ("session", "REL-2"), ("draft", "ATL-1")]
        let made: [(String, [String: WireValue])] = [("working", ["state": "implementing", "column": "Build", "running": true, "actions": []]),
                                                      ("watching", ["state": "pr_watch", "column": "Ship", "actions": []]),
                                                      ("stack", ["state": "implementing", "column": "Build", "running": true, "actions": [], "base": ["card": .string(parent), "branch": "luna/58-audit", "pending": true]])]
        for width in [280.0, 360, 460] {
            for (lane, key) in demos { try await write("glance-\(lane)-\(key)-\(Int(width))", width: width, height: 1000) { try await glance(key) } }
            for (lane, changes) in made { try await write("glance-\(lane)-\(Int(width))", width: width, height: 1000) { try await glance(wire: changes, others: lane == "stack" ? [TicketJSON.wire(["id": .string(parent), "number": 58, "title": "Audit log export", "state": "awaiting_ship", "column": "Ship", "actions": []])] : []) } }
            try await write("glance-offline-LED-1-\(Int(width))", width: width, height: 1000) { try await glance("LED-1", away: true) }
        }
    }

    /// The wide page: three zones from 1500 pt, the five views at 1800.
    @Test func renderTheWidePage() async throws {
        for width in [1440.0, 1800, 2400] {
            for (key, lane) in [("ATL-4", "evidence"), ("REL-3", "verify"), ("LED-1", "plan"), ("ATL-5", "done")] {
                try await write("wide-\(Int(width))-\(lane)-\(key)", width: width, height: 1300, folder: "task-wide") { try await page(key) }
            }
        }
        let diff: TicketDiff? = try? ([ "base": "a1b2c3d4e5", "head": "f6a7b8c9d0", "files": [["path": "src/theme/tokens.ts", "status": "M", "added": 148, "removed": 12], ["path": "src/theme/dark.css", "status": "A", "added": 120, "removed": 0],
                                                  ["path": "src/checkout/PaymentForm.tsx", "status": "M", "added": 44, "removed": 27]], "truncated": false] as WireValue).decoded()
        for (key, section, name) in [("ATL-3", TicketSection.plan, "plan"), ("REL-3", .tests, "tests"), ("ATL-3", .engines, "engines"), ("ATL-4", .evidence, "evidence"), ("ATL-5", .result, "result")] {
            try await write("wide-1800-view-\(name)-\(key)", width: 1800, height: 1400, folder: "task-wide") { try await page(key, section, diff: name == "result" ? diff : nil) }
        }
    }

    /// The New task sheet with the title's tokens read as chips and a template to fill it from.
    @Test func renderNewTask() async throws {
        let rig = MachineBoardRig(tickets: try list())
        try await rig.live()
        var board = rig.store.board
        board.templates = [BoardTemplate(title: "Bug report", estimateMinutes: 60, priority: .high)]
        board.settings.templates = true
        board.labels.append(BoardLabel(name: "hooks", hue: 1, excludedFromCapacity: false))
        var draft = NewTaskDraft(title: "Notch keeps asking after a terminal answer #hooks !1 =3h")
        draft.brief = "When the user answers a permission prompt in the terminal, the notch card stays until clicked."
        let b = board
        try await write("task-new-task", width: 680, height: 760) { NewTaskSheet(board: b, draft: draft, onCreate: { _, _ in }) }
    }

    /// Both right-side panels at the window's shortest (680) and two taller heights.
    @Test func renderShortWindows() async throws {
        for height in [680.0, 800, 1000] {
            try await write("task-short-\(Int(height))-page-ATL-3", width: 1200, height: height - 56) { try await page("ATL-3") }
            try await write("task-short-\(Int(height))-wide-ATL-3", width: 1800, height: height - 56) { try await page("ATL-3") }
            try await write("task-short-\(Int(height))-glance-ATL-3", width: 360, height: height - 56) { try await glance("ATL-3") }
        }
    }
}
