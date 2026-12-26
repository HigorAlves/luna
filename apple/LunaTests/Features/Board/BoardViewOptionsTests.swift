import Foundation
import Testing
@testable import Luna

/// Display's options: the study's defaults, what an older Luna wrote, and what a newer one may write.
struct BoardViewOptionsTests {
    private func decode(_ json: String) throws -> BoardViewOptions {
        try JSONDecoder().decode(BoardViewOptions.self, from: Data(json.utf8))
    }

    @Test func theDefaultsAreTheStudys() {
        let v = BoardViewOptions()
        #expect(v.cardSize == .standard && v.emptyStages == .fold && v.rows == .none)
        #expect(v.activity && v.thumbs)
        #expect(v.order == .priorityFirst && v.properties == BoardViewOptions.defaultProperties)
        #expect(BoardViewOptions.allProperties.count == 20)
        #expect(BoardViewOptions.defaultProperties.isSubset(of: Set(BoardViewOptions.allProperties)))
    }

    @Test func aDisplayFromBeforeIsCarriedOver() throws {
        let json = #"{"groupBy":"kind","order":"priority","doneWindow":"all","properties":["id","type","pr","labels"],"showRuns":false,"showCost":false}"#
        let v = try decode(json)
        #expect(v.groupBy == .status && v.order == .priorityFirst && v.doneWindow == .all && v.activity == false)
        #expect(v.properties == ["id", "labels", "due", "criteria", "comments", "changes"])
        let withCost = try decode(#"{"properties":["id"],"showRuns":true}"#)
        #expect(withCost.properties.contains("spend"), "without showCost, spend shows")
    }

    @Test func aDisplayWithTheNewKeysKeepsItsProperties() throws {
        let v = try decode(#"{"size":"compact","properties":["id","future"]}"#)
        #expect(v.cardSize == .compact && v.properties == ["id", "future"])
    }

    @Test func itRoundTripsUnderTheStudysKeys() throws {
        var v = BoardViewOptions()
        v.cardSize = .detailed
        v.rows = .engine
        v.emptyStages = .show
        v.activity = false
        let data = try JSONEncoder().encode(v)
        let keys = Set((try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]).keys)
        #expect(["size", "empty", "rows", "activity", "thumbs"].allSatisfy(keys.contains))
        #expect(!keys.contains("showRuns") && !keys.contains("showCost"))
        #expect(try JSONDecoder().decode(BoardViewOptions.self, from: data) == v)
    }

    @Test func aValueANewerLunaWroteTakesTheDefault() throws {
        let v = try decode(#"{"size":"huge","rows":"assignee","empty":"hide"}"#)
        #expect(v.cardSize == .standard && v.rows == .none && v.emptyStages == .fold)
    }

    @Test func aBoardWithoutOpenedStillOpens() throws {
        #expect(try JSONDecoder().decode(Board.self, from: Data("{}".utf8)).opened == [])
        let b = try JSONDecoder().decode(Board.self, from: Data(#"{"opened":["verify","nope"]}"#.utf8))
        #expect(b.opened == [.verify])
    }

    @Test func aSavedViewWithoutOptionsStillOpens() throws {
        let v = try JSONDecoder().decode(BoardSavedView.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"Mine","filter":{}}"#.utf8))
        #expect(v.options == nil)
    }

    @Test func theShownOptionsAreTheDraftsForItsViewOnly() {
        var own = BoardViewOptions(); own.cardSize = .compact
        var saved = BoardViewOptions(); saved.cardSize = .detailed
        var drafted = BoardViewOptions(); drafted.rows = .project
        var b = Board()
        b.view = own
        b.savedViews = [BoardSavedView(name: "Plain", filter: .init()), BoardSavedView(name: "Sized", filter: .init(), options: saved)]
        #expect(b.shownOptions(for: nil, draft: nil) == own, "no draft")
        #expect(b.shownOptions(for: "Plain", draft: BoardViewDraft(view: nil, options: drafted)) == own, "a draft for another view")
        #expect(b.shownOptions(for: nil, draft: BoardViewDraft(view: "Sized", options: drafted)) == own, "a draft for a view does not show on the board's own")
        #expect(b.shownOptions(for: "Plain", draft: nil) == own, "a saved view without options takes the board's")
        #expect(b.shownOptions(for: "Sized", draft: nil) == saved)
        #expect(b.shownOptions(for: "Sized", draft: BoardViewDraft(view: "Sized", options: drafted)) == drafted)
        #expect(b.shownOptions(for: nil, draft: BoardViewDraft(view: nil, options: drafted)) == drafted)
    }

    @Test func aTicketsOlderCacheStillOpens() throws {
        // An older cache is today's facts without the new keys.
        var now = BoardMachineFacts(ticketId: "t", state: "draft", words: "draft")
        now.workedMs = 1; now.diff = .init(added: 1, removed: 1); now.tests = .init(passed: 1, total: 1); now.retries = 1
        now.dependsOn = ["u"]; now.part = .init(n: 1, of: 2); now.engines = ["Codex"]; now.size = "M"
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(now)) as? [String: Any])
        for key in ["workedMs", "diff", "tests", "retries", "dependsOn", "part", "engines", "size"] { json[key] = nil }
        let f = try JSONDecoder().decode(BoardMachineFacts.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(f.workedMs == nil && f.diff == nil && f.tests == nil && f.retries == nil)
        #expect(f.dependsOn == nil && f.part == nil && f.engines == nil && f.size == nil)
        #expect(f.ticketId == "t" && f.state == "draft")
    }
}
