import Foundation
import Testing
@testable import LunaMachine

/// The ticket page's feed, built from invented timelines, comments and pull requests.
struct TicketStoryTests {
    typealias Story = TicketStory

    private func entry(_ id: String, _ at: String, _ kind: String, _ text: String = "x", actor: String = "agent", name: String = "Claude Code") -> [String: Any] {
        ["id": id, "at": at, "kind": kind, "text": text, "tone": "normal", "actor": ["kind": actor, "name": name]]
    }

    private func stage(_ name: String, _ start: String, _ end: String?, _ entries: [[String: Any]], current: Bool = false) -> [String: Any] {
        var s: [String: Any] = ["stage": name, "start": start, "durationMs": 60_000, "current": current, "waitingOnYouMs": 5000, "entries": entries,
                                "by": ["kind": "agent", "name": "Claude Code"]]
        if let end { s["end"] = end }
        return s
    }

    private func timeline(_ stages: [[String: Any]], cursor: String? = nil) throws -> TaskTimeline {
        var json: [String: Any] = ["since": "2026-10-01T09:00:00Z", "stages": stages, "movesBack": 0,
                                   "totals": ["agentsMs": 0, "onYouMs": 0, "waitingForStartMs": 0, "notTriagedMs": 0, "wallMs": 0]]
        if let cursor { json["nextCursor"] = cursor }
        return try JSONDecoder().decode(TaskTimeline.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func comment(_ id: String, _ at: String, name: String = "Ana", body: String = "Looks **good**") throws -> TicketComment {
        let json: [String: Any] = ["id": id, "taskId": "t1", "author": "person", "name": name, "body": body, "kind": "note", "at": at]
        return try JSONDecoder().decode(TicketComment.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func pr(reviews: [[String: Any]] = [], threads: [[String: Any]] = []) throws -> PrDetail {
        let json: [String: Any] = [
            "repo": "a/b", "number": 7, "state": "open", "reviews": reviews, "threads": threads, "files": [],
            "facts": ["repo": "a/b", "number": 7, "title": "T", "url": "u", "author": "ana", "isDraft": false, "headRef": "h", "baseRef": "main",
                      "mergeable": "ok", "mergeState": "clean", "checks": ["state": "success", "passed": 1, "total": 1, "failed": [], "all": []],
                      "unresolvedThreads": 0, "account": "x"],
        ]
        return try JSONDecoder().decode(PrDetail.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func thread(_ id: String, at: String) -> [String: Any] {
        ["id": id, "path": "a.swift", "line": 3, "resolved": false, "outdated": false, "comments": [["author": "bo", "body": "Why?", "at": at]]]
    }

    /// Plan, Build (pass 1), Verify, Build (pass 2), Ship.
    private func journey() throws -> TaskTimeline {
        try timeline([
            stage("Plan", "2026-10-01T09:00:00Z", "2026-10-01T10:00:00Z", [entry("e1", "2026-10-01T09:05:00Z", "wrote_plan"), entry("e2", "2026-10-01T09:50:00Z", "approved", actor: "person", name: "Ana")]),
            stage("Build", "2026-10-01T10:00:00Z", "2026-10-01T11:00:00Z", [entry("e3", "2026-10-01T10:05:00Z", "run_started")]),
            stage("Verify", "2026-10-01T11:00:00Z", "2026-10-01T12:00:00Z", [entry("e4", "2026-10-01T11:05:00Z", "run_finished", "Run 2 failed")]),
            stage("Build", "2026-10-01T12:00:00Z", "2026-10-01T13:00:00Z", [entry("e5", "2026-10-01T12:05:00Z", "run_started")]),
            stage("Ship", "2026-10-01T13:00:00Z", nil, [entry("e6", "2026-10-01T13:05:00Z", "pr_opened", "Opened pull request #7")], current: true),
        ])
    }

    private func machineRun(_ kinds: [(String, String)]) throws -> TaskTimeline {
        let entries = kinds.enumerated().map { entry("m\($0.offset)", String(format: "2026-10-01T13:%02d:00Z", $0.offset + 1), $0.element.0, $0.element.1, actor: "system", name: "Harness") }
        return try timeline([stage("Ship", "2026-10-01T13:00:00Z", nil, entries, current: true)])
    }

    @Test func groupsFollowTheJourneyWithPassNumbers() throws {
        let story = Story.make(timeline: try journey())
        #expect(story.groups.map(\.stage) == ["Plan", "Build", "Verify", "Build", "Ship"])
        #expect(story.groups.map(\.pass) == [nil, 1, nil, 2, nil])
        #expect(story.groups[4].current && story.groups[0].waitingOnYouMs == 5000)
    }

    @Test func foldsFourMachineEventsWithItsWords() throws {
        let run = try machineRun([("run_started", "Started run 3"), ("phase", "Committed A"), ("phase", "Pushed B"), ("checks_failed", "1 of 2 checks failed"),
                                  ("checks_passed", "All 2 checks passed"), ("checks_passed", "All 2 checks passed")])
        let items = Story.make(timeline: run).groups[0].items
        guard case .fold(let fold) = items.first, items.count == 1 else { Issue.record("no fold"); return }
        #expect(fold.events.count == 6)
        #expect(fold.summary == "Ship · 6 events · 1 run · 2 pushes · 3 check runs · 1 failed")
    }

    @Test func threeMachineEventsDoNotFold() throws {
        let run = try machineRun([("run_started", "a"), ("phase", "b"), ("phase", "c")])
        #expect(Story.make(timeline: run).groups[0].items.count == 3)
    }

    @Test func peopleAndDecisionsBreakAFoldAndNeverFold() throws {
        let tl = try timeline([stage("Ship", "2026-10-01T13:00:00Z", nil, [
            entry("a", "2026-10-01T13:01:00Z", "phase", actor: "system"), entry("b", "2026-10-01T13:02:00Z", "phase", actor: "system"),
            entry("c", "2026-10-01T13:03:00Z", "approved", actor: "person", name: "Ana"),
            entry("d", "2026-10-01T13:04:00Z", "phase", actor: "system"), entry("e", "2026-10-01T13:05:00Z", "phase", actor: "system"),
            entry("f", "2026-10-01T13:06:00Z", "stopped", actor: "system"),
        ])])
        let items = Story.make(timeline: tl).groups[0].items
        #expect(items.count == 6)
        #expect(items.allSatisfy { if case .fold = $0 { false } else { true } })
    }

    @Test func commentsNeverFold() throws {
        let kinds = (0..<4).map { _ in ("phase", "x") }
        let tl = try machineRun(kinds)
        let story = Story.make(timeline: tl, comments: [try comment("c1", "2026-10-01T13:10:00Z")])
        let items = story.groups[0].items
        #expect(items.count == 2)
        guard case .fold = items[0], case .card = items[1] else { Issue.record("wrong items"); return }
    }

    @Test func filtersAndCounts() throws {
        let tl = try machineRun([("phase", "a"), ("phase", "b"), ("phase", "c"), ("phase", "d"), ("approved", "Approved")])
        let comments = [try comment("c1", "2026-10-01T13:10:00Z")]
        let all = Story.make(timeline: tl, comments: comments)
        #expect(all.counts == Story.Counts(everything: 6, conversation: 2, harness: 4))
        #expect(all.counts[.harness] == 4)
        let talk = Story.make(timeline: tl, comments: comments, filter: .conversation)
        #expect(talk.groups[0].items.count == 2)
        let work = Story.make(timeline: tl, comments: comments, filter: .harness)
        guard case .fold(let fold) = work.groups[0].items.first else { Issue.record("no fold"); return }
        #expect(fold.events.count == 4)
        #expect(work.counts == all.counts)
    }

    @Test func emptyGroupsLeaveOutUnderAFilter() throws {
        let story = Story.make(timeline: try journey(), filter: .conversation)
        #expect(story.groups.map(\.stage) == ["Plan"])
    }

    @Test func tabsPerKind() throws {
        func tab(_ kind: String, _ text: String = "x") throws -> Story.Tab {
            let tl = try timeline([stage("Ship", "2026-10-01T13:00:00Z", nil, [entry("a", "2026-10-01T13:01:00Z", kind, text)])])
            guard case .event(let e) = Story.make(timeline: tl).groups[0].items[0] else { throw CancellationError() }
            return e.tab
        }
        #expect(try tab("wrote_plan") == .plan)
        #expect(try tab("approved") == .plan)
        #expect(try tab("run_started") == .runs)
        #expect(try tab("phase") == .runs)
        #expect(try tab("phase", "Committed Fix") == .changes)
        #expect(try tab("checks_failed") == .tests)
        #expect(try tab("pr_opened") == .pr)
        #expect(try tab("merged") == .pr)
        #expect(try tab("phase", "Published the evidence") == .evidence)
        #expect(try tab("captured") == .overview)
    }

    @Test func aTimelineCommentAndItsCommentShowOnce() throws {
        let tl = try timeline([stage("Plan", "2026-10-01T09:00:00Z", nil, [entry("e1", "2026-10-01T09:05:00Z", "comment", "Commented", actor: "person", name: "Ana")])])
        let items = Story.make(timeline: tl, comments: [try comment("c1", "2026-10-01T09:05:01Z")]).groups[0].items
        #expect(items.count == 1)
        guard case .card(let card) = items[0], case .comment(let c) = card.body else { Issue.record("not a card"); return }
        #expect(c.body == "Looks **good**")
        // A comment entry with no loaded comment stays.
        #expect(Story.make(timeline: tl).groups[0].items.count == 1)
    }

    @Test func threadsAttachToTheirReviewElseShip() throws {
        let detail = try pr(reviews: [["author": "bo", "state": "CHANGES_REQUESTED", "at": "2026-10-01T13:10:00Z"]],
                            threads: [thread("t1", at: "2026-10-01T13:10:05Z"), thread("t2", at: "2026-10-01T13:01:00Z")])
        let story = Story.make(timeline: try journey(), pr: detail)
        let ship = story.groups[4].items.compactMap { item -> Story.Card? in if case .card(let c) = item { c } else { nil } }
        #expect(ship.count == 2)
        let review = try #require(ship.first { if case .review = $0.body { true } else { false } })
        guard case .review(_, let threads) = review.body else { return }
        #expect(threads.map(\.id) == ["t1"])
        let loose = try #require(ship.first { if case .threads = $0.body { true } else { false } })
        guard case .threads(let rest) = loose.body else { return }
        #expect(rest.map(\.id) == ["t2"])
    }

    @Test func cardsLandInTheStageThatHeldTheirTime() throws {
        let story = Story.make(timeline: try journey(), comments: [try comment("c1", "2026-10-01T10:30:00Z")])
        #expect(story.groups[1].items.count == 2)
        #expect(story.groups[0].items.count == 2)
    }

    @Test func nilAndEmptyTimelineGiveNothing() throws {
        #expect(Story.make(timeline: nil) == .empty)
        #expect(Story.make(timeline: try timeline([]), comments: [try comment("c", "2026-10-01T10:30:00Z")]) == .empty)
    }

    @Test func realNotesCountAsPushesAndRebases() throws {
        let run = try machineRun([("other", "fixed and pushed c267da3: 2 requests of one review"), ("other", "Rebased onto the parent's new tip (5dc9ba3)"),
                                  ("phase", "Committed Slice 2"), ("checks_passed", "All 2 checks passed")])
        guard case .fold(let fold) = Story.make(timeline: run).groups[0].items.first else { Issue.record("no fold"); return }
        #expect(fold.pushes == 2 && fold.rebases == 1)
        #expect(fold.summary == "Ship · 4 events · 2 pushes · 1 check run · 1 rebase")
    }

    @Test func emptyPassesCollapseToOneRow() throws {
        func bare(_ name: String, _ hour: Int) -> [String: Any] { stage(name, String(format: "2026-10-01T%02d:00:00Z", hour), nil, []) }
        let tl = try timeline([bare("Build", 1), bare("Verify", 2), bare("Build", 3), bare("Verify", 4), bare("Build", 5), bare("Verify", 6),
                               stage("Ship", "2026-10-01T07:00:00Z", nil, [entry("a", "2026-10-01T07:01:00Z", "pr_opened")], current: true)])
        let story = Story.make(timeline: tl)
        #expect(story.rows.count == 2)
        guard case .passes(let passes) = story.rows[0], case .group(let ship) = story.rows[1] else { Issue.record("wrong rows"); return }
        #expect(passes.count == 6 && passes.stages == ["Build", "Verify"] && passes.durationMs == 360_000)
        #expect(passes.summary == "Build ⇄ Verify · 6 passes · 6m")
        #expect(ship.stage == "Ship" && ship.pass == nil)
    }

    @Test func aSingleEmptyGroupStaysAGroup() throws {
        let tl = try timeline([stage("Build", "2026-10-01T01:00:00Z", nil, []), stage("Ship", "2026-10-01T02:00:00Z", nil, [entry("a", "2026-10-01T02:01:00Z", "merged")])])
        let rows = Story.make(timeline: tl).rows
        #expect(rows.count == 2)
        guard case .group = rows[0] else { Issue.record("not a group"); return }
    }

    @Test func hasEarlierFollowsTheCursor() throws {
        func load(_ cursor: String?) throws -> TaskTimeline {
            try timeline([stage("Ship", "2026-10-01T13:00:00Z", nil, [])], cursor: cursor)
        }
        #expect(Story.make(timeline: try load("abc")).hasEarlier)
        #expect(!Story.make(timeline: try load(nil)).hasEarlier)
        #expect(!Story.empty.hasEarlier)
    }
}
