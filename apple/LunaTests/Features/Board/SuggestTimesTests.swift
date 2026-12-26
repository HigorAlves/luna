import Testing
import Foundation
@testable import Luna

/// Suggest times: the banner's two lines, and keeping or discarding one suggestion.
struct SuggestTimesTests {
    private let a = UUID(), b = UUID(), c = UUID()

    private func block(_ id: UUID, _ start: Int, _ minutes: Int = 30) -> DayPlanner.Block {
        DayPlanner.Block(taskId: id, title: "T", start: start, minutes: minutes)
    }

    @Test func theBannerSaysEverythingFits() {
        let p = DayPlanner.Proposal(blocks: [block(a, 600), block(b, 660)], leftOver: [], focus: [.init(start: 720, minutes: 45, taskId: nil)])
        let banner = DayPlanner.banner(p, names: [:], dayEnd: 18 * 60)
        #expect(banner.lead == "Times for 2 tasks and a 45m focus block.")
        #expect(banner.fits == "Everything fits before \(TodayPlan.clock(18 * 60)).")
        #expect(banner.allFit)
    }

    @Test func theBannerNamesOneTaskThatDoesNotFit() {
        let p = DayPlanner.Proposal(blocks: [block(a, 600)], leftOver: [b])
        let banner = DayPlanner.banner(p, names: [b: "REL-9"], dayEnd: 18 * 60)
        #expect(banner.lead == "Times for 1 task.")
        #expect(banner.fits == "REL-9 doesn't fit before \(TodayPlan.clock(18 * 60)).")
        #expect(!banner.allFit)
    }

    @Test func theBannerNamesTwoTasksThatDoNotFit() {
        let p = DayPlanner.Proposal(blocks: [block(a, 600)], leftOver: [b, c])
        let banner = DayPlanner.banner(p, names: [b: "REL-9", c: "ORB-9"], dayEnd: 18 * 60)
        #expect(banner.fits == "REL-9 and ORB-9 don't fit before \(TodayPlan.clock(18 * 60)).")
    }

    @Test func theBannerForFocusAloneHasNoTasks() {
        let p = DayPlanner.Proposal(blocks: [], leftOver: [], focus: [.init(start: 600, minutes: 45, taskId: nil)])
        #expect(DayPlanner.banner(p, names: [:], dayEnd: 18 * 60).lead == "Times for a 45m focus block.")
    }

    @Test func theBannerNeverHidesATaskWithoutAName() {
        let p = DayPlanner.Proposal(blocks: [block(a, 600)], leftOver: [b])
        #expect(DayPlanner.banner(p, names: [:], dayEnd: 18 * 60).fits == "A task doesn't fit before \(TodayPlan.clock(18 * 60)).")
    }

    @Test func removingOneKeepsTheRestAndNilsTheLast() {
        let focus = DayPlanner.Proposal.self
        let p = focus.init(blocks: [block(a, 600), block(b, 660)], leftOver: [c], focus: [.init(start: 720, minutes: 30, taskId: nil)])
        let rest = DayPlanner.removing(a, from: p)
        #expect(rest?.blocks.map(\.taskId) == [b])
        #expect(rest?.leftOver == [c] && rest?.focus.count == 1)
        let only = focus.init(blocks: [block(a, 600)], leftOver: [c])
        #expect(DayPlanner.removing(a, from: only) == nil)
    }

    @Test func removingAFocusBlockKeepsTheTasks() {
        let p = DayPlanner.Proposal(blocks: [block(a, 600)], leftOver: [],
                                    focus: [.init(start: 720, minutes: 30, taskId: nil), .init(start: 780, minutes: 30, taskId: nil)])
        #expect(DayPlanner.removingFocus(at: 720, from: p)?.focus.map(\.start) == [780])
        let focusOnly = DayPlanner.Proposal(blocks: [], leftOver: [], focus: [.init(start: 720, minutes: 30, taskId: nil)])
        #expect(DayPlanner.removingFocus(at: 720, from: focusOnly) == nil)
    }

    @Test func aCardReadsItsSuggestedStart() {
        let p = DayPlanner.Proposal(blocks: [block(a, 840)], leftOver: [])
        #expect(DayPlanner.suggestedStart(a, in: p) == 840)
        #expect(DayPlanner.suggestedStart(b, in: p) == nil)
        #expect(DayPlanner.suggestedStart(a, in: nil) == nil)
    }
}
