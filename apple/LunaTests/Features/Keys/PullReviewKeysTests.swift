import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// The review page's keys: luna's, through the registry.
struct PullReviewKeysTests {
    private static let open = PullReviewKeys.Facts(files: 3, hasLine: true)

    @Test func theTableHolds() {
        var offAll = PullReviewKeys.Facts(off: Dictionary(uniqueKeysWithValues: GitAction.menu.map { ($0, "why") }), commentOff: "no writer")
        offAll.hasNext = false
        offAll.hasPrevious = false
        let facts = [Self.open, PullReviewKeys.Facts(off: nil), offAll, PullReviewKeys.Facts(files: 3, hasLine: true, lineHasThread: true)]
        #expect(KeyAudit.problems(PullReviewKeys.self, facts: facts) == [])
        #expect(KeyAudit.problems(composed: [PullReviewKeys.rows(Self.open), KeyShell.rows(.init(), part: 1)]) == [])
    }

    private func press(_ key: String, _ facts: PullReviewKeys.Facts = open) -> KeyMatch {
        let table = KeyTable([PullReviewKeys.rows(facts), KeyShell.rows(.init(), part: 1)])
        let stroke = KeySequence.parse(key)!.first!.stroke
        return table.resolve(KeyInput(stroke))
    }

    private func action(_ key: String, _ facts: PullReviewKeys.Facts = open) -> PullReviewKeys.Action? {
        if case .run(let row) = press(key, facts) { PullReviewKeys.action(of: row.id) } else { nil }
    }

    @Test func eachKeyIsThePlans() {
        var facts = Self.open
        facts.lineHasThread = true
        let does: [String: PullReviewKeys.Action] = ["esc": .back, "]": .nextFile, "[": .previousFile, "j": .nextPull, "k": .previousPull,
                                                     "up": .lineUp, "down": .lineDown, "v": .viewed, "c": .comment, "enter": .reply,
                                                     "m": .merge, "X": .close, "o": .open, "x": .menu, "1": .split, "9": .split]
        for (key, wanted) in does { #expect(action(key, facts) == wanted, "\(key)") }
    }

    @Test func xIsTheGitMenuNotTheShells() {
        guard case .run(let row) = press("x") else { Issue.record("x did not run"); return }
        #expect(PullReviewKeys.action(of: row.id) == .menu)
        guard case .off(_, "no pull request is under review") = press("x", .init(off: nil)) else { Issue.record("x ran with none under review"); return }
    }

    @Test func onlyCCommentsOnALineAndEnterRepliesOnlyWhereAThreadIs() {
        #expect(action("c") == .comment)
        guard case .off(_, "no thread is on this line") = press("enter") else { Issue.record("enter ran with no thread"); return }
        var facts = Self.open
        facts.hasLine = false
        guard case .off(_, "no line is picked") = press("c", facts) else { Issue.record("c ran with no line"); return }
        facts.hasLine = true
        facts.commentOff = "the Harness is offline"
        guard case .off(_, "the Harness is offline") = press("c", facts) else { Issue.record("c ran offline"); return }
    }

    @Test func mergeAndCloseAskAndOnlyYAnswersThem() {
        let risk = { (a: PullReviewKeys.Action) in PullReviewKeys.bindings.first { $0.action == a }?.risk }
        #expect(risk(.merge) == .destructive && risk(.close) == .destructive)
        var facts = Self.open
        facts.off = [.merge: "a check is red"]
        guard case .off(_, "a check is red") = press("m", facts) else { Issue.record("m ran"); return }
    }

    @Test func keysThatHaveNothingToMoveSayWhy() {
        var facts = Self.open
        facts.files = 0
        facts.hasNext = false
        facts.hasPrevious = false
        for key in ["]", "[", "down", "up", "v"] {
            guard case .off = press(key, facts) else { Issue.record("\(key) ran with no files"); return }
        }
        guard case .off(_, "this is the last pull request") = press("j", facts) else { Issue.record("j ran"); return }
        guard case .off(_, "this is the first pull request") = press("k", facts) else { Issue.record("k ran"); return }
    }

    @Test func theActionsThatActOnThePullRequest() {
        #expect(PullReviewKeys.action(.merge) == .merge && PullReviewKeys.action(.close) == .close && PullReviewKeys.action(.open) == .openOnGitHub)
        #expect(PullReviewKeys.action(.comment) == nil && PullReviewKeys.action(.viewed) == nil)
    }
}
