import AppKit
import LunaDesign
import LunaMachine
import SwiftUI
import Testing
@testable import Luna
import LunaCore

/// Renders the proposal cards, the bind chip and the notch's Inbox entry to PNGs, light and dark.
/// Opt-in: `TEST_RUNNER_LUNA_SNAPSHOT_DIR=/some/dir xcodebuild … test -only-testing:LunaTests/SessionToolsSnapshot`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"] != nil), .tags(.snapshot))
struct SessionToolsSnapshot {
    private var dir: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["LUNA_SNAPSHOT_DIR"]!) }

    private func draw(_ view: some View, _ name: String, width: CGFloat = 620) throws {
        for dark in [false, true] {
            let hosting = NSHostingView(rootView: view.frame(width: width, alignment: .leading).padding(24).background(SettingsTheme.page).tint(SettingsTheme.accent).lunaEnvironment())
            hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }

    private let names = ProposalNames(projects: [.init(id: "p", name: "Luna", prefix: "LUNA", repo: "github.com/acme/app")], labels: ["agents": "l", "notch": "n"], own: "p")
    private func tickets() throws -> ProposalContent {
        let json = #"""
        {"tickets":[
        {"ref":"a","title":"The session list keeps its place after a resume","priority":"high","estimateMinutes":45,"labels":["agents"],"description":"Selecting a row, quitting and coming back starts at the top. Keep the row and the scroll.","criteria":["The same row is picked after a relaunch","A row that is gone picks the next one"]},
        {"ref":"b","title":"Previous sessions page in fifties","estimateMinutes":90,"dependsOn":["a"]},
        {"title":"Search reads the previous ones too","priority":"low","labels":["notch"],"due":"2026-12-18","start":true}]}
        """#
        return ProposalContent(.tickets(try ProposalReader.tickets(JSONDecoder().decode(WireValue.self, from: Data(json.utf8)), names: names).get()), destination: "The Luna machine · Luna")
    }

    private func desk(_ made: [ProposalContent], _ after: (inout ProposalBook) -> Void = { _ in }) throws -> ProposalDesk {
        var book = ProposalBook()
        for content in made { _ = try book.propose(content, session: session.id, who: "Claude Code in Tighten the list", at: Date()).get() }
        after(&book)
        let desk = ProposalDesk(isOn: { true }, port: { ProposalPort() }, tell: { _, _ in }, working: { _ in true }, name: { _, _, id in id })
        desk.show(book)
        return desk
    }
    private let session = AgentSession(id: UUID(), kind: .claudeCode, cwd: FileManager.default.temporaryDirectory, title: "Tighten the list")

    private func column(_ desk: ProposalDesk) -> some View { VStack(spacing: 12) { ProposalCards(session: session, desk: desk) } }

    @Test func cards() throws {
        try draw(column(desk([tickets()])), "proposal-tickets")
        try draw(column(desk([tickets()]) { book in
            let card = book.cards[0], keys = card.content.keys
            _ = book.accept(card.id, shown: card.content, rows: Set(keys))
            book.landed(card.id, [keys[0]: .done("LUNA-61"), keys[1]: .done("LUNA-62"), keys[2]: .failed("LUNA-63 is made but didn't start: No checkout of acme/app on the machine.", retry: true)])
        }), "proposal-tickets-partly")
        try draw(column(desk([tickets()]) { book in
            let card = book.cards[0]
            _ = book.accept(card.id, shown: card.content, rows: Set(card.content.keys))
        }), "proposal-tickets-sending")
        try draw(column(desk([tickets()]) { book in
            let card = book.cards[0], keys = card.content.keys
            _ = book.accept(card.id, shown: card.content, rows: Set(keys.prefix(2)))
            book.landed(card.id, [keys[0]: .done("LUNA-61"), keys[1]: .done("LUNA-62")])
        }), "proposal-tickets-done")
        try draw(column(desk([
            ProposalContent(.githubReply(repo: "acme/app", number: 212, thread: "t", body: "Done in 4f1c2aa: the host is stopped with its run."), destination: "GitHub · acme/app#212 · Sources/Host.swift:41, as higor",
                            answers: .init(from: "GitHub", text: "mkato: Doesn't this leak the listener?")),
            ProposalContent(.handOff(.init(ticket: "t", branch: "luna/luna-14-resume", note: "The list keeps its row; the paging is left.",
                                           text: .init(title: "Resume sessions", description: "Use --resume, and keep the list's place.", criteria: ["The row comes back", "The scroll too"]),
                                           changed: [.init(field: "criteria", before: "The row comes back")], seq: 1)), destination: "LUNA-14 · the machine's pipeline starts on it, as below"),
        ])), "proposal-sends")
        try draw(column(desk([
            ProposalContent(.jiraComment(JiraRef(site: "acme.atlassian.net", key: "PLAT-412"), body: "Fixed in 4.2.1."), destination: "Jira · acme.atlassian.net · PLAT-412 · Queue stalls under load"),
            ProposalContent(.startWork(ticket: "t"), destination: "LUNA-14 · Resume sessions · held by this session until it is handed off or released"),
            ProposalContent(.githubPull(GitHubOpenPR(repo: "github.com/acme/app", branch: "luna/luna-14-resume", title: "Keep the session list's place", body: "Closes LUNA-14.", base: "main")),
                            destination: "GitHub · acme/app · luna/luna-14-resume into main, as higor"),
        ])), "proposal-sends-2")
        let relayed = try desk([tickets()])
        try draw(ProposalCard(card: relayed.book.cards[0], relayedFrom: "Mod side", desk: relayed), "proposal-relayed")
    }

    // MARK: Sets of changes (docs/design/plan/session-changes.html)

    private func changes(_ name: String, _ sets: String..., refusal: String? = nil, width: CGFloat = 620) throws {
        let source = FakeChanges(), session = session
        source.sets = sets.map(ChangeJSON.read)
        let desk = ChangeDesk(isOn: { true }, session: { $0 == session.id ? session : nil }, turn: { _ in nil }, tell: { _, _ in }, say: { _ in })
        desk.take(source)
        try draw(VStack(spacing: 12) { ForEach(source.sets) { ChangeCard(set: $0, desk: desk, startsRead: true) } }, "changes-\(name)", width: width)
    }
    private func split(_ states: [String], _ messages: [String?] = []) -> [String] {
        func at(_ i: Int) -> (String, String?) { (states[i], messages.indices.contains(i) ? messages[i] : nil) }
        func made(_ i: Int) -> String { states[i] == "applied" ? #"{"key":"PLAT-10\#(i + 1)","url":"https://acme.atlassian.net/browse/PLAT-10\#(i + 1)","ticket":"n\#(i)"}"# : "null" }
        return [
            ChangeJSON.create("card", "Pay by card", state: at(0).0, made: made(0)), ChangeJSON.create("wallet", "Pay by wallet", state: at(1).0, after: ["card"], made: made(1)),
            ChangeJSON.create("refund", "Refund a payment", state: at(2).0, after: ["card"], made: made(2)),
            ChangeJSON.comment("say", state: at(3).0, message: at(3).1, text: "This story holds three things that can ship on their own, so we split it.", new: true),
            ChangeJSON.move("close", state: at(4).0, message: at(4).1), ChangeJSON.archive("archive", state: at(5).0),
        ]
    }

    @Test func changeCards() throws {
        let id = session.id
        try changes("split", ChangeJSON.set(session: id, rows: split(Array(repeating: "open", count: 6))))
        try changes("applying", ChangeJSON.set(session: id, state: "applying", rows: split(["applied", "sending", "open", "open", "open", "open"])))
        try changes("partly", ChangeJSON.set(session: id, state: "partial", rows: split(["applied", "applied", "skipped", "applied", "failed", "held"], [nil, nil, nil, nil, "Jira wants a Resolution for Closed"])))
        try changes("done", ChangeJSON.set(session: id, state: "applied", rows: split(Array(repeating: "applied", count: 6))))
        let edit = #""on":\#(ChangeJSON.both),"fields":[{"field":"title","before":"Export audit log","after":"Export the audit log as CSV"},{"field":"description","before":"Export it.","after":"An admin exports the audit log of one workspace.\n\nThe file has a line for each event: time, person, action, target."},{"field":"criteria","before":[],"after":["The file opens in Numbers and in Excel","100,000 events take less than a minute"]},{"field":"priority","before":null,"after":"High"}],"loses":["table"],"media":2"#
        try changes("edit", ChangeJSON.set(session: id, title: "Say what the export holds", replaces: "c0", rows: [ChangeJSON.row("e", "edit", edit)]))
        try changes("stale", ChangeJSON.set(session: id, title: "Say what the export holds", rows: [ChangeJSON.row("e", "edit", edit, message: "The title changed in Jira after this was written")]))
        let on = #""on":{"ticket":{"id":"t2","label":"LUNA-15","title":"Search the catalog","column":"Triage"},"issue":null}"#
        try changes("triage", ChangeJSON.set(session: id, title: "Answer triage, approve the export", rows: [
            ChangeJSON.row("a", "answer", #"\#(on),"answers":[{"question":"Which index does search read?","answer":"The product index. The order index comes later."}]"#),
            ChangeJSON.row("p", "approve_plan", #"\#(on),"plan":{"brief":"Writes the CSV in a job, and mails a link when it is ready.","steps":4,"risk":"low"}"#),
        ]), ChangeJSON.set("c2", session: id, title: "Something newer", rows: [#"{"id":"x","state":"open","kind":"later"}"#]))
        try changes("hand-off", ChangeJSON.set(session: id, title: "Hand the import over", rows: [ChangeJSON.handOff()]))
        try changes("github", ChangeJSON.set(session: id, title: "Open the import, answer the export", rows: [ChangeJSON.newPull(), ChangeJSON.pullComment(), ChangeJSON.pullReply()]),
                    ChangeJSON.set("c2", session: id, state: "applied", title: "Open the import", rows: [ChangeJSON.newPull(state: "applied", made: #"{"key":"acme/app#43","url":"https://github.com/acme/app/pull/43","ticket":null}"#)]))
        // In the Inbox's side panel.
        try changes("terminal", ChangeJSON.set(title: "Close the retry ticket", rows: [ChangeJSON.comment(text: "The new payment gateway retries failed calls by itself."), ChangeJSON.move(), ChangeJSON.archive(reason: "not_needed")]), width: 368)
    }

    @Test func chip() throws { try draw(BindChip(name: "LUNA-14") {}, "bind-chip", width: 200) }

    @Test func inbox() throws {
        var s = InboxQueue.Sources()
        s.proposals = [.init(id: UUID(), session: session.id, title: "Create 3 tickets", destination: "The Luna machine · Luna", who: "Claude Code in Tighten the list", since: Date().addingTimeInterval(-70))]
        let entry = InboxQueue.entries(s)[0]
        for dark in [false, true] {
            let view = VStack(spacing: 14) {
                NotchInboxCard(entry: entry, place: .queue(index: 0, count: 1)).frame(width: 560, height: 200)
                NotchInboxRow(entry: entry).frame(width: 560)
            }.padding(20).background(Color.black)
            NSAppearance.current = NSAppearance(named: dark ? .darkAqua : .aqua)
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light).lunaEnvironment())
            renderer.scale = 2
            let png = try #require(renderer.nsImage?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("inbox-proposal-\(dark ? "dark" : "light").png"))
        }
    }
}
