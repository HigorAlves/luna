import Foundation
import Testing
@testable import LunaMachine

/// A ticket's size is intake's bucket, read from `classification.sizeBucket`.
struct TicketCardSizeTests {
    @Test func aTicketsSizeIsIntakesBucket() {
        let sized = TicketFixture.ticket(["classification": ["sizeBucket": "M", "kind": "bug"]])
        #expect(sized.card.sizeBucket == "M")
        let none = TicketFixture.ticket(["classification": nil])
        #expect(none.card.sizeBucket == nil)
        #expect(TicketFixture.ticket().card.sizeBucket == nil)
        let noBucket = TicketFixture.ticket(["classification": ["kind": "bug"]])
        #expect(noBucket.card.sizeBucket == nil)
    }
}
