import Foundation
import Testing
@testable import Luna

/// What the window is asked for when something opens the Inbox on a view or a ticket's page.
@MainActor
struct InboxNavigationTests {
    @Test func showInboxOnAViewAsksForTheInboxAndTheViewIsTakenOnce() {
        let nav = BoardNavigator()
        nav.showInbox(view: .changed)
        #expect(nav.inboxAsks == 1)
        #expect(nav.takeInbox())
        #expect(nav.takeInboxView() == .changed)
        #expect(nav.takeInboxView() == nil)
    }

    @Test func showInboxLeavesAPageAndARitual() {
        let nav = BoardNavigator()
        nav.openPage(UUID())
        nav.ritual = .planning
        nav.showInbox(view: .done)
        #expect(nav.pageTask == nil)
        #expect(nav.ritual == nil)
    }

    @Test func showDigestAsksForWhatChanged() {
        let nav = BoardNavigator()
        nav.showDigest()
        #expect(nav.takeInboxView() == .changed)
        #expect(nav.inboxDigest)
        #expect(nav.inboxAsks == 1)
    }

    @Test func showPageOpensThePageAndAsksForTheBoard() {
        let nav = BoardNavigator()
        let id = UUID()
        nav.openTask = UUID()
        nav.showInbox(view: .needsYou)
        let before = nav.asks
        nav.showPage(id)
        #expect(nav.pageTask == id)
        #expect(nav.openTask == nil)
        #expect(nav.asks == before + 1)
        #expect(!nav.takeInbox())
    }
}
