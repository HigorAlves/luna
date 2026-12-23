import AppKit
import LunaDesign
import LunaMachine
import SwiftUI
import Testing
@testable import Luna
import LunaCore
@testable import BuddyEngine

/// Renders the ticket's story page and workbench, its glance to PNGs, light and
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

    private func page(_ key: String, _ section: TicketSection? = nil, pr: TaskPrRead? = nil, diff: TicketDiff? = nil, suggesting: Bool = false, prDetail: PrDetail? = nil, sheetOpen: Bool = false, propertiesOpen: Bool = false) async throws -> AnyView {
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
        if let section { workspace.pick(section) }
        let order = listed.compactMap { UUID(uuidString: $0.id) }
        return AnyView(TicketStoryPage(workspace: workspace, task: try #require(store.task(id)), order: order, onOpenSession: { _ in }, onBack: {}, onOpen: { _ in }, sheetOpen: sheetOpen, propertiesOpen: propertiesOpen).environment(store).keyRoot(KeyRouter()))
    }

    /// The properties open on a ticket with links, and the Runs tab with its engines.
    @Test func renderTheLinksAndEngines() async throws {
        for key in ["LED-1", "ATL-3"] {
            try await write("bench-properties-\(key)", width: 1440, height: 900) { try await page(key, .detail, propertiesOpen: true) }
        }
        try await write("bench-runs-engines-ATL-3", width: 1440, height: 1100) { try await page("ATL-3", .runs) }
    }

    /// Overview with the ticket's own text: a draft and a working ticket; the feed's first card.
    @Test func renderTheTicketSection() async throws {
        for key in ["ATL-1", "ATL-3"] {
            try await write("bench-ticket-\(key)", width: 1440, height: 1000) { try await page(key, .detail) }
        }
        for key in ["LED-1", "ATL-1"] { try await write("story-opening-\(key)", width: 1440, height: 1000) { try await page(key) } }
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
            try await write("bench-\(section.rawValue)-\(key)", width: 1440, height: 900) { try await page(key, section, prDetail: pull) }
        }
        try await write("bench-sheet-1200-LED-1", width: 1200, height: 900) { try await page("LED-1", .review, sheetOpen: true) }
    }

    /// Overview: Time and Spend, then the small row (tests, risk, the change, what matters now, the evidence), and the stages on one
    /// line, each in its colour. ATL-3 gets an invented change so its Changes tile shows.
    @Test func renderTheOverview() async throws {
        let diff = try JSONDecoder().decode(TicketDiff.self, from: Data("""
        {"base":"main","head":"luna/atl-3","files":[{"path":"Sources/Retry.swift","status":"modified","added":312,"removed":64},
         {"path":"Sources/Store.swift","status":"modified","added":88,"removed":24},{"path":"Tests/RetryTests.swift","status":"added","added":120,"removed":0}]}
        """.utf8))
        for key in ["LED-1", "ATL-3", "LED-3", "ATL-5", "REL-3"] {
            let pull = key == "LED-3" ? try review(at: try timeline(key).stages.last?.start ?? "2026-12-01T10:00:00Z") : nil
            try await write("bench-overview-\(key)", width: 1440, height: 1000) { try await page(key, .detail, diff: key == "ATL-3" ? diff : nil, prDetail: pull) }
        }
    }

    /// An evidence file in its sheet, read through the machine as the page reads it: a report in Markdown, a JSON file laid out, and a
    /// kind the sheet can't show.
    @Test func renderTheEvidenceSheet() async throws {
        let rig = MachineBoardRig(tickets: [TicketJSON.wire()])
        try await rig.live()
        let store = rig.store
        let workspace = TicketWorkspace(id: TicketJSON.id, source: rig.domain, verbs: TicketVerbs(source: rig.domain, store: { store }))
        let report = """
        # Evidence report

        Ran on the demo data for **LUNA-45**, not on production.

        ## What was checked

        - [x] The row comes back after a restart
        - [x] A retry stops after three tries
        - [ ] The offline line says when it last read

        > [!NOTE]
        > The third scenario needs the machine down, so it was checked by hand.

        ## Results

        | Scenario | Result | Time |
        |---|---|---|
        | Row is there | pass | 1.2 s |
        | Retry cap | pass | 0.4 s |

        ```swift
        let tries = 3
        ```
        """
        let files: [(String, String, String)] = [("report.md", "Run report", report),
                                                 ("cases.json", "Cases", #"{"cases":[{"id":"S1","title":"Row is there","result":"pass"},{"id":"S2","title":"Retry cap","result":"pass"}],"ok":true}"#),
                                                 ("recording.webm", "Recording", "webm")]
        for (i, (name, label, body)) in files.enumerated() {
            rig.machine.answer("GET \(rig.path)/artifacts/a\(i)", 200, body)
            let artifact: TicketArtifact = try (["id": .string("a\(i)"), "kind": name.hasSuffix(".webm") ? "video" : "report", "label": .string(label), "name": .string(name)] as WireValue).decoded()
            let shot = (name as NSString).pathExtension
            try await write("evidence-sheet-\(shot)", width: 960, height: 680) { TicketEvidencePreview(artifact: artifact, workspace: workspace) {} }
        }
        workspace.close()
    }

    /// The story page, in the states of the demo data: a plan gate, working, stopped, shipping with a review, done, and a session.
    @Test func renderTheStoryPage() async throws {
        for (key, lane) in [("LED-1", "plan"), ("ATL-3", "build"), ("REL-3", "stopped"), ("LED-3", "ship"), ("ATL-5", "done"), ("REL-2", "session")] {
            let ship = try timeline(key).stages.last?.start ?? "2026-12-01T10:00:00Z"
            let pull = key == "LED-3" ? try review(at: ship) : nil
            try await write("story-1440-\(lane)-\(key)", width: 1440, height: 900) { try await page(key, prDetail: pull) }
            try await write("story-1200-\(lane)-\(key)", width: 1200, height: 900) { try await page(key, prDetail: pull) }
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

    /// Who did it, as the story draws it, and every mark at every size.
    @Test func renderTheActorMarks() async throws {
        for key in ["REL-3", "LED-1", "REL-2"] {
            try await write("actors-story-\(key)", width: 1200, height: 1000) { try await page(key) }
        }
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

    /// Triage's suggestion on a ticket, in the sidebar and on the story.
    @Test func renderTheSuggestion() async throws {
        for width in [280.0, 360, 460] { try await write("suggestion-glance-ATL-1-\(Int(width))", width: width, height: 1000) { try await glance("ATL-1", suggesting: true) } }
        try await write("suggestion-page-ATL-1", width: 1200, height: 1000) { try await page("ATL-1", suggesting: true) }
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

    /// The story page and the sidebar at the window's shortest (680) and two taller heights.
    @Test func renderShortWindows() async throws {
        for height in [680.0, 800, 1000] {
            try await write("task-short-\(Int(height))-page-ATL-3", width: 1200, height: height - 56) { try await page("ATL-3") }
            try await write("task-short-\(Int(height))-glance-ATL-3", width: 360, height: height - 56) { try await glance("ATL-3") }
        }
    }
}
