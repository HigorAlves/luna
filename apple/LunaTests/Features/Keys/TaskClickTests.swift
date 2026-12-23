import AppKit
import LunaMachine
import SwiftUI
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// The ways a ticket opens and closes on the machine's board, through what VoiceOver presses and a real click on a hosted window.
@MainActor
@Suite(.serialized, .tags(.ui))
struct TaskClickTests {
    @MainActor final class Box { var selected: UUID?; var page: UUID?; var closed = 0; var opened = 0; var section: TicketSection?? }

    private static let fixtures = LunaSources.appRoot
        .appending(path: "Packages/LunaMachine/Tests/LunaMachineTests/Fixtures/task-view")

    private func demo(_ key: String) throws -> (rig: MachineBoardRig, id: UUID) {
        let all = try JSONDecoder().decode([WireValue].self, from: Data(contentsOf: Self.fixtures.appending(path: "tasks.json")))
        let rig = MachineBoardRig(tickets: all)
        let tickets = try JSONDecoder().decode([MachineTicket].self, from: Data(contentsOf: Self.fixtures.appending(path: "tasks.json")))
        return (rig, UUID(uuidString: tickets.first { $0.identifier == key }!.id)!)
    }

    /// Presses what VoiceOver finds under `label`, as its user would.
    private func press(_ label: String, in w: KeyWindow) async {
        await w.settle("(\(label) is there)") { AXWords.element(in: w.host, where: { $0.contains(label) }) != nil }
        let element = AXWords.element(in: w.host, where: { $0.contains(label) })
        #expect(element.map(AXWords.press) == true, "\(label) takes a press; VoiceOver finds \(AXWords.of(w.host)); \(String(describing: element.map { type(of: $0) }))")
    }

    /// The sidebar's glance of a demo ticket, over the real board's keys.
    private func glance(_ key: String, router: KeyRouter, box: Box) async throws -> some View {
        let (rig, id) = try demo(key)
        try await rig.live()
        let detail = try JSONDecoder().decode(TicketDetail.self, from: Data(contentsOf: Self.fixtures.appending(path: "detail-\(key).json")))
        let store = rig.store
        let ws = TicketWorkspace(id: id, source: rig.domain, verbs: TicketVerbs(source: rig.domain, store: { store }), detail: detail, reads: TicketHost.reads(compact: true))
        return TicketGlanceView(workspace: ws, task: try #require(store.task(id)), onOpenSession: { _ in }, onBack: { box.closed += 1 }, onOpenPage: { box.opened += 1; box.section = $0 })
            .environment(store).keyRoot(router)
    }

    /// The glance's ×, its open-page icon, a row, and a gate's button.
    @Test func theGlanceClosesOpensARowAndAsksBeforeApproving() async throws {
        let box = Box(), router = KeyRouter()
        AXWords.on(true)
        defer { AXWords.on(false) }
        let w = KeyWindow(try await glance("LED-1", router: router, box: box), width: 460, height: 900)
        defer { w.close() }
        await press("Close (esc)", in: w)
        await w.settle("(the × closed it)") { box.closed == 1 }
        #expect(box.closed == 1 && box.opened == 0)
        await press("Open the full page", in: w)
        await w.settle("(the icon opened it)") { box.opened == 1 }
        #expect(box.section == .some(nil), "the icon opens the page on no section")
        await press("Criteria", in: w)
        await w.settle("(the row opened it)") { box.opened == 2 }
        #expect(box.section == .some(.review), "at the plan gate the criteria row opens Review")
        await w.settle("(attached)") { router.front != nil }
        await press("Approve…", in: w)
        await w.settle("(Approve asked)") { router.front?.prompt != nil }
        #expect(router.front?.prompt != nil && box.closed == 1, "Approve asks before it acts")
    }

    /// A digit is the page's: the glance has no sections to jump to, and the keys it has are heard.
    @Test func aDigitChangesNothingInTheGlance() async throws {
        let box = Box(), router = KeyRouter()
        let w = KeyWindow(try await glance("LED-1", router: router, box: box), width: 460, height: 900)
        defer { w.close() }
        await w.settle("(attached)") { router.front != nil }
        let desk = try #require(router.front)
        #expect(desk.take(KeyInput(KeyStroke("1"))) == false && box.opened == 0 && box.closed == 0 && desk.prompt == nil)
        #expect(desk.take(KeyInput(KeyStroke(.return))) && box.opened == 1 && box.section == .some(nil), "↩ opens the full page")
        #expect(desk.take(KeyInput(KeyStroke(.escape))) && box.closed == 1, "esc closes")
    }

    /// A page made for a section opens on it, while the ticket has it.
    @Test func aWorkspaceMadeForASectionShowsIt() throws {
        let (rig, id) = try demo("ATL-3")
        let verbs = TicketVerbs(source: rig.domain, store: { rig.store })
        #expect(TicketWorkspace(id: id, source: rig.domain, verbs: verbs, picked: .runs).picked == .runs)
        #expect(TicketWorkspace(id: id, source: rig.domain, verbs: verbs).picked == nil)
    }

    /// A card on the board.
    @Test func aClickOnACardPicksIt() async throws {
        let (rig, id) = try demo("ATL-3")
        try await rig.live()
        let nav = BoardNavigator.shared, was = (nav.band, nav.pageTask)
        nav.band = .board; nav.pageTask = nil
        defer { nav.band = was.0; nav.pageTask = was.1 }
        let box = Box()
        let title = try #require(rig.store.task(id)).title
        let selected = Binding<UUID?>(get: { box.selected }, set: { box.selected = $0 })
        let view = BoardView(selectedTask: selected, filter: .constant(.init()), onOpenSession: { _ in }).environment(rig.store).keyRoot(KeyRouter())
        AXWords.on(true)
        defer { AXWords.on(false) }
        let w = KeyWindow(view, width: 1440, height: 820)
        defer { w.close() }
        // The card's own text, found where VoiceOver finds it: a click on it is a click on the card.
        await w.settle("(the card is drawn)") { AXWords.element(in: w.host, where: { $0.contains(title) }) != nil }
        let element = try #require(AXWords.element(in: w.host, where: { $0.contains(title) }), "VoiceOver finds \(AXWords.of(w.host))")
        let at = w.window.convertFromScreen(try #require(AXWords.frame(element)))
        await w.click(x: at.midX, y: at.midY)
        await w.settle("(the click picked a card)") { box.selected != nil }
        #expect(box.selected == id, "the card of \(title)")
    }

    /// The page's keys: a digit opens that workbench tab, j stands on the newest item of the story and ↩ opens its tab.
    @Test func theStoryPageTakesDigitsAndFeedKeys() async throws {
        let (rig, id) = try demo("ATL-3")
        try await rig.live()
        for comment in try JSONDecoder().decode(MachineList<TicketComment>.self, from: Data(contentsOf: Self.fixtures.appending(path: "comments-ATL-3.json"))).items { rig.domain.keep(comment) }
        let detail = try JSONDecoder().decode(TicketDetail.self, from: Data(contentsOf: Self.fixtures.appending(path: "detail-ATL-3.json")))
        let timeline = try JSONDecoder().decode(TaskTimeline.self, from: Data(contentsOf: Self.fixtures.appending(path: "timeline-ATL-3.json")))
        let store = rig.store
        let ws = TicketWorkspace(id: id, source: rig.domain, verbs: TicketVerbs(source: rig.domain, store: { store }), detail: detail, stages: timeline, everything: timeline)
        let router = KeyRouter()
        let view = TicketStoryPage(workspace: ws, task: try #require(store.task(id)), order: [id], onOpenSession: { _ in }, onBack: {}, onOpen: { _ in }).environment(store).keyRoot(router)
        let w = KeyWindow(view, width: 1440, height: 900)
        defer { w.close() }
        await w.settle("(attached)") { router.front != nil }
        let desk = try #require(router.front)
        let story = TicketStory.make(timeline: timeline, comments: rig.domain.notes.comments(of: MachineBoardMap.wire(id)).filter { $0.kind != .status })
        let newest = try #require(TicketStoryFeed<EmptyView, EmptyView, EmptyView>.nav(story, expanded: []).last?.tab)
        let tabs = TicketWorkbench(try #require(ws.ticket), detail, timeline: timeline).tabs.map(\.tab)
        #expect(tabs.count >= 2 && desk.take(KeyInput(KeyStroke("9"))) == true, "a digit past the tabs is heard and does nothing")
        #expect(ws.picked == nil)
        let first = tabs.first { $0 != newest }!, digit = tabs.firstIndex(of: first)! + 1
        #expect(desk.take(KeyInput(KeyStroke(Character(String(digit))))))
        await w.settle("(the digit picked the tab)") { ws.picked.map(TicketWorkbench.tab(for:)) == first }
        #expect(desk.take(KeyInput(KeyStroke("j"))) && desk.take(KeyInput(KeyStroke(.return))))
        await w.settle("(↩ opened the item's tab)") { ws.picked.map(TicketWorkbench.tab(for:)) == newest }
        #expect(ws.picked.map(TicketWorkbench.tab(for:)) == newest)
    }
}
