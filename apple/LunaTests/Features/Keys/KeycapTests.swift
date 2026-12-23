import Testing
@testable import Luna

/// A hint on a screen reads its key from the registry, so it never names a key that does something else.
@MainActor
struct KeycapTests {
    @Test func theHintsAreTheRegistrysKeys() {
        #expect(TicketGateKeys.keycap(.pull) == "O")
        #expect(TicketGateKeys.keycap(.run) == "f")
        #expect(TicketGateKeys.keycap(.start) == "a")
        #expect(KeyShell.keycap(.menu) == "x")
        #expect(BoardKeySurface.keycap(.new) == "n")
        #expect(BoardKeySurface.keycap(.byToday) == "gt")
        #expect(BoardKeySurface.keycap(.fold) == "zc")
        #expect(BoardKeySurface.keycap(.markColumn) == "V")
    }

    /// Asked before its view is on, the menu waits for it, as the palette does.
    @Test func openMenuWaitsForItsToken() {
        let d = KeyDeskTests.Demo(attached: false)
        #expect(d.desk.openMenu())
        #expect(d.desk.menu == nil)
        d.token = d.desk.attach(to: d.router, d.source)
        #expect(d.desk.menu == 0)
    }
}
