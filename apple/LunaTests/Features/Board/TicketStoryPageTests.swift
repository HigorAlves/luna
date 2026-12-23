import CoreGraphics
import Foundation
import SwiftUI
import LunaMachine
import Testing
@testable import Luna

/// The story page's pure parts: where the panes go, and the feed's jump and spy.
struct TicketStoryPageTests {
    @Test func theWorkbenchIsASheetUnder1300() {
        #expect(TicketStoryLayout.isSheet(width: 1299) && !TicketStoryLayout.isSheet(width: 1300))
        #expect(TicketStoryLayout.storyWidth(1440) == 662 && TicketStoryLayout.storyWidth(1000) == 520)
        #expect(TicketStoryLayout.sheetWidth(1200) == 720 && TicketStoryLayout.sheetWidth(600) == 480)
    }

    @Test func aGroupSaysItsPassAndItsLimit() throws {
        let timeline = try JSONDecoder().decode(TaskTimeline.self, from: Data("""
        {"since":"2026-10-01T00:00:00Z","totals":{"agentsMs":0,"onYouMs":0,"waitingForStartMs":0,"notTriagedMs":0,"wallMs":0},"movesBack":0,"stages":[
        {"stage":"Build","start":"2026-10-01T01:00:00Z","durationMs":4200000,"limitMs":3600000,"waitingOnYouMs":0,"current":false,"entries":[],"by":{"kind":"agent","name":"Claude Code"}},
        {"stage":"Verify","start":"2026-10-01T02:10:00Z","durationMs":60000,"waitingOnYouMs":0,"current":false,"entries":[],"by":{"kind":"agent","name":"Claude Code"}},
        {"stage":"Build","start":"2026-10-01T02:20:00Z","durationMs":60000,"waitingOnYouMs":0,"current":true,"entries":[{"id":"e1","at":"2026-10-01T02:21:00Z","actor":{"kind":"agent","name":"Claude Code"},"kind":"phase","text":"x","tone":"normal"}],"by":{"kind":"agent","name":"Claude Code"}}]}
        """.utf8))
        let story = TicketStory.make(timeline: timeline)
        let groups = story.groups
        let first = try #require(groups.first)
        #expect(TicketStoryGroup.eyebrow(first) == "BUILD · PASS 1 · 1H 10M OF 1H" && TicketStoryGroup.isLate(first))
        #expect(TicketStoryGroup.eyebrow(groups[1]) == "VERIFY · 1M" && !TicketStoryGroup.isLate(groups[1]))
        // A click on a stage finds its first row; the spy names the topmost one, or the last with the gate in view.
        let id = story.rows.last?.id ?? ""
        #expect(TicketStoryFeed<EmptyView, EmptyView, EmptyView>.row(of: "Build", in: story) != nil)
        #expect(TicketStoryFeed<EmptyView, EmptyView, EmptyView>.row(of: "Ship", in: story) == nil)
        #expect(TicketStoryFeed<EmptyView, EmptyView, EmptyView>.stage(of: [id], in: story) == "Build")
        #expect(TicketStoryFeed<EmptyView, EmptyView, EmptyView>.stage(of: ["nothing"], in: story) == nil)
    }
}
