import Foundation
import LunaMachine
import Testing
@testable import Luna
import LunaCore
import LunaDesign
@testable import BuddyEngine

/// Discuss: a new session on a draft that names the ticket or the issue, never sent from here.
@MainActor
struct BoardDiscussTests {
    private let rig = MachineBoardRig()
    private let project = UUID(uuidString: TicketJSON.project)!

    private func nav(on: Bool = true) -> BoardNavigator {
        let nav = BoardNavigator(board: rig.store)
        nav.canDiscuss = { on }
        return nav
    }
    private func issue(_ category: JiraStatusCategory = .new) -> JiraIssue {
        JiraIssue(key: "PLAT-9", url: "https://acme.atlassian.net/browse/PLAT-9", summary: "Faster checkout", description: "", statusCategory: category, site: "acme.atlassian.net")
    }

    @Test func aTicketOpensANewSessionInItsProjectsFolder() async throws {
        try await rig.live()
        let folder = URL(fileURLWithPath: "/tmp/luna-discuss")
        rig.store.setFolder(folder, for: project)
        let nav = nav()
        nav.discuss(task: TicketJSON.id)
        let ask = try #require(nav.takeCompose())
        #expect(ask.discusses == SessionMention(token: "LUNA-14", ref: .task(TicketJSON.id)) && ask.folder?.path == folder.path)
        #expect(ask.text == TicketTalk.draft("LUNA-14", .idea) && nav.composeAsks == 1)
        #expect(nav.takeCompose() == nil, "taken once")
    }

    /// No folder on this Mac: the composer asks for one, and nothing is guessed.
    @Test func withNoFolderItIsYoursToPick() async throws {
        try await rig.live()
        let nav = nav()
        nav.discuss(task: TicketJSON.id)
        #expect(nav.takeCompose()?.folder == nil)
    }

    @Test func theDraftFitsWhereTheTicketStands() async throws {
        try await rig.live()
        rig.says(["state": "awaiting_approval", "column": "Plan", "waitingOnYou": true], seq: 130)
        let nav = nav()
        nav.discuss(task: TicketJSON.id)
        #expect(nav.takeCompose()?.text == TicketTalk.draft("LUNA-14", .triaged))
    }

    @Test func anIssueIsItsTicketOnceTheBoardHasIt() async throws {
        try await rig.live()
        let nav = nav()
        nav.discuss(issue: issue(), ticket: TicketJSON.id, project: nil)
        #expect(nav.takeCompose()?.discusses?.ref == .task(TicketJSON.id))
        nav.discuss(issue: issue(.indeterminate), ticket: nil, project: project)
        let ask = try #require(nav.takeCompose())
        #expect(ask.discusses == SessionMention(token: "PLAT-9", ref: .jira("acme.atlassian.net/PLAT-9")), "named with its site: a key can be on two")
        #expect(ask.text == TicketTalk.draft("PLAT-9", .working))
    }

    /// Off, or with no Harness that keeps the board, there is nothing to discuss with.
    @Test func offItOpensNothing() async throws {
        try await rig.live()
        let nav = nav(on: false)
        nav.discuss(task: TicketJSON.id)
        nav.discuss(issue: issue(), ticket: nil, project: nil)
        #expect(nav.takeCompose() == nil && nav.composeAsks == 0)
    }

    @Test func aSessionAskedForElsewhereDiscussesNothing() {
        let nav = nav()
        nav.compose("Fix it", in: URL(fileURLWithPath: "/tmp"))
        let ask = nav.takeCompose()
        #expect(ask?.text == "Fix it" && ask?.folder?.path == "/tmp" && ask?.discusses == nil)
    }
}
