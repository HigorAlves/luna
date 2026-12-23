import BuddyEngine
import CoreGraphics
import Foundation
import LunaMachine
import SwiftUI
import Testing
@testable import Luna

/// The ticket page's tabs and Overview: the pure parts behind what they draw.
@MainActor
struct TicketPageTabsTests {
    // MARK: Overview

    /// Tests, the risk, the change, then what matters now; the evidence only fills a free place, and four at most.
    @Test func theSmallRowKeepsItsOrderAndHoldsFour() {
        typealias O = TicketOverview
        #expect(O.small(quality: true, state: true, risk: true, changes: true, pr: true, evidence: true) == [.tests, .risk, .changes, .now])
        #expect(O.small(quality: true, state: false, risk: true, changes: true, pr: true, evidence: true) == [.tests, .risk, .changes, .pr], "no stage tile: the pull request")
        #expect(O.small(quality: true, state: false, risk: true, changes: false, pr: true, evidence: true) == [.tests, .risk, .pr, .evidence], "no change: the evidence fills it")
        #expect(O.small(quality: false, state: false, risk: true, changes: false, pr: false, evidence: false) == [.risk])
        #expect(O.small(quality: false, state: false, risk: false, changes: false, pr: false, evidence: false).isEmpty)
    }

    /// Each stage's part of the line is its share of the time, and a short one is lifted so it still shows.
    @Test func aStagesWidthIsItsShareButNeverTooThinToSee() {
        typealias T = TicketStageTimes
        #expect(T.widths([100, 300], room: 400) == [100, 300])
        let lifted = T.widths([1, 999], room: 100)
        #expect(lifted[0] == 6 && abs(lifted.reduce(0, +) - 100) < 0.001, "the short stage gets the least width, the rest share what is left")
        #expect(T.widths([0, 1000], room: 100) == [6, 94], "a stage that has only begun still shows")
        #expect(T.widths([100, 100], room: 0) == [0, 0] && T.widths([], room: 100).isEmpty)
    }

    /// One colour for each stage, and none is the amber of waiting on you or the red of a stage over its limit.
    @Test func everyStageHasItsOwnColourAndNoneIsAmberOrRed() {
        let journey = ["Intake", "Triage", "Plan", "Build", "Verify", "Evidence", "Ship", "Done"]
        let hexes = journey.map { TicketStageTimes.hexes($0) }
        #expect(Set(hexes.map(\.light)).count == journey.count && Set(hexes.map(\.dark)).count == journey.count)
        let reserved = Set([BotState.approval.hex, BotState.error.hex].map { $0.lowercased() })
        #expect(hexes.allSatisfy { !reserved.contains($0.light.lowercased()) && !reserved.contains($0.dark.lowercased()) })
    }

    // MARK: Plan and the result

    @Test func theRiskShieldSaysTheLevel() {
        #expect(["low", "medium", "high", "HIGH", "unheard of"].map(TicketPlanTab.riskSymbol)
                == ["checkmark.shield.fill", "exclamationmark.shield.fill", "xmark.shield.fill", "xmark.shield.fill", "exclamationmark.shield.fill"])
    }

    /// The info mark names every way a finding ends: the contract's `resolution.status`.
    @Test func theSettledInfoNamesEveryEnding() {
        for status in ["Fixed", "Kept", "Dismissed", "Waived"] { #expect(ResultPage.settledInfo.contains("\(status):"), "\(status)") }
        #expect(ResultPage.findingsInfo.contains("Blocker, Fix or Nit"))
    }

    // MARK: The feed

    private func story(_ reviews: [(String, String)]) throws -> TicketStory {
        let timeline = try JSONDecoder().decode(TaskTimeline.self, from: Data("""
        {"since":"2026-10-01T00:00:00Z","totals":{"agentsMs":0,"onYouMs":0,"waitingForStartMs":0,"notTriagedMs":0,"wallMs":0},"movesBack":0,"stages":[
        {"stage":"Ship","start":"2026-10-01T01:00:00Z","durationMs":7200000,"waitingOnYouMs":0,"current":true,"entries":[],"by":{"kind":"agent","name":"Claude Code"}}]}
        """.utf8))
        let list = reviews.enumerated().map { i, r in #"{"author":"\#(r.0)","state":"\#(r.1)","at":"2026-10-01T01:1\#(i):00Z"}"# }.joined(separator: ",")
        let pr = try JSONDecoder().decode(PrDetail.self, from: Data("""
        {"repo":"acme/ledger","number":12,"state":"open","facts":{"repo":"acme/ledger","number":12,"title":"Fix it","url":"https://github.com/acme/ledger/pull/12","author":"mika","isDraft":false,"headRef":"fix","baseRef":"main","mergeable":"MERGEABLE","mergeState":"CLEAN","unresolvedThreads":0,"checks":{"state":"success","total":0,"passed":0,"failed":[],"all":[]}},
         "threads":[],"reviews":[\(list)],"files":[]}
        """.utf8))
        return TicketStory.make(timeline: timeline, pr: pr)
    }

    private func shown(_ reviews: [(String, String)]) throws -> [String] {
        TicketStoryGroup.shown(try story(reviews).groups.flatMap(\.items)).map {
            if case .reviews(_, let cards) = $0 { "fold \(cards.count)" } else { "item" }
        }
    }

    /// Three or more bare reviews in a row, by one author in one state, are one line; anything else stays as it is.
    @Test func bareReviewsInARowFold() throws {
        #expect(try shown([("mika", "COMMENTED"), ("mika", "COMMENTED"), ("mika", "COMMENTED"), ("mika", "COMMENTED")]) == ["fold 4"])
        #expect(try shown([("mika", "COMMENTED"), ("mika", "COMMENTED"), ("mika", "COMMENTED"), ("mika", "APPROVED")]) == ["fold 3", "item"])
        #expect(try shown([("mika", "COMMENTED"), ("mika", "COMMENTED"), ("ana", "COMMENTED"), ("mika", "COMMENTED")]) == ["item", "item", "item", "item"])
        #expect(try shown([("mika", "COMMENTED"), ("mika", "COMMENTED")]) == ["item", "item"], "two are not folded")
    }

    // MARK: Tests and Changes

    @Test func theCasesFailFirstThenPassThenWait() throws {
        let tests = try JSONDecoder().decode(TaskTests.self, from: Data("""
        {"cases":[{"title":"a","verdict":"pass"},{"title":"b","verdict":"fail"},{"title":"c","verdict":"pending"},{"title":"d","verdict":"fail","layer":"unit"}],
         "totals":{"passed":1,"failed":2,"pending":1}}
        """.utf8))
        let rows = TicketTestsTab.rows(tests: tests, page: nil)
        #expect(rows.map(\.title) == ["b", "d", "a", "c"] && rows[1].layer == "unit")
    }

    /// A diff's lines are numbered from each hunk's head, the old side and the new side apart.
    @Test func aDiffLineCarriesItsOldAndNewNumbers() {
        let rows = TicketChangesTab.rows([DiffLine(mark: .hunk, text: "@@ -36,3 +36,4 @@"), DiffLine(mark: .same, text: "a"), DiffLine(mark: .removed, text: "b"),
                                          DiffLine(mark: .added, text: "c"), DiffLine(mark: .added, text: "d"), DiffLine(mark: .same, text: "e")])
        #expect(rows.map(\.old) == [nil, 36, 37, nil, nil, 38])
        #expect(rows.map(\.new) == [nil, 36, nil, 37, 38, 39])
    }

    // MARK: The evidence sheet

    @Test func theSheetShowsEachFileByItsKind() {
        typealias P = TicketEvidencePreview
        #expect(P.kind("a1-report.md") == .markdown && P.kind("a1-home.PNG") == .image && P.kind("walkthrough.mp4") == .video && P.kind("clip.mov") == .video)
        #expect(P.kind("run.log") == .text && P.kind("network.har") == .text && P.kind("cases.json") == .text)
        #expect(P.kind("recording.webm") == nil, "AVKit doesn't play a WebM: it opens in its app")
        #expect(P.kind("bundle.zip") == nil)
    }

    @Test func aJSONFileIsLaidOutAndALongOneIsCut() {
        let pretty = TicketEvidencePreview.text(Data(#"{"a":1}"#.utf8), pretty: true)
        #expect(pretty.lines == ["{", #"  "a" : 1"#, "}"] && pretty.more == 0)
        #expect(TicketEvidencePreview.text(Data("not json".utf8), pretty: true).lines == ["not json"], "what doesn't parse is shown as it is")
        let long = TicketEvidencePreview.text(Data("1\n2\n3\n4\n5".utf8), pretty: false, limit: 2)
        #expect(long.lines == ["1", "2"] && long.more == 3)
    }
}
