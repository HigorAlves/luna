import Testing
@testable import Luna
import LunaCore
import LunaDesign

/// Pulls' keys while the Luna machine reads GitHub: luna's, through the registry.
struct PullKeysTests {
    private static let pick = PullKeys.Facts(off: [:])

    @Test func theTableHolds() {
        var facts = [Self.pick, PullKeys.Facts(off: nil, hasRows: false), PullKeys.Facts(off: [:], inFeed: true, hasUnseen: true), PullKeys.Facts(off: [:], inFeed: true)]
        facts.append(.init(off: Dictionary(uniqueKeysWithValues: GitAction.menu.map { ($0, "why") }), cloneOff: "already checked out", filtered: true, refreshing: true, hasAll: false))
        #expect(KeyAudit.problems(PullKeys.self, facts: facts) == [])
        #expect(KeyAudit.problems(composed: [PullKeys.rows(Self.pick), KeyShell.rows(.init(), part: 1)]) == [])
    }

    private func press(_ key: String, _ facts: PullKeys.Facts = pick) -> KeyMatch {
        let table = KeyTable([PullKeys.rows(facts), KeyShell.rows(.init(), part: 1)])
        let stroke = KeySequence.parse(key)!.first!.stroke
        return table.resolve(KeyInput(stroke))
    }

    private func action(_ key: String, _ facts: PullKeys.Facts = pick) -> PullKeys.Action? {
        if case .run(let row) = press(key, facts) { PullKeys.action(of: row.id) } else { nil }
    }

    @Test func eachKeyIsThePlans() {
        let does: [String: PullKeys.Action] = ["m": .merge, "c": .fixCI, "v": .review, "t": .threads, "X": .close, "o": .open, "C": .clone,
                                               "f": .filter, "F": .everyRepo, "R": .refresh, "1": .split, "9": .split, "0": .allRepos,
                                               "j": .down, "k": .up, "h": .previousSplit, "l": .nextSplit, "G": .last, "/": .find,
                                               "enter": .openReview, "x": .menu]
        var facts = Self.pick
        facts.filtered = true
        for (key, wanted) in does { #expect(action(key, facts) == wanted, "\(key)") }
        #expect(press("M") == .none && press("r") == .none)
    }

    @Test func xIsTheGitMenuNotTheShells() {
        let rows = PullKeys.rows(Self.pick)
        guard case .run(let row) = press("x") else { Issue.record("x did not run"); return }
        #expect(PullKeys.action(of: row.id) == .menu && rows.contains { $0.id == row.id })
        guard case .off(_, "no pull request is picked") = press("x", .init(off: nil)) else { Issue.record("x ran with none picked"); return }
        guard case .off(_, "no pull request is picked") = press("enter", .init(off: nil)) else { Issue.record("enter ran with none picked"); return }
    }

    @Test func eMarksSeenOnlyInWhatChanged() {
        #expect(press("e") == .none, "hidden outside the feed")
        var facts = Self.pick
        facts.inFeed = true
        guard case .off(_, "nothing new") = press("e", facts) else { Issue.record("e ran with nothing new"); return }
        facts.hasUnseen = true
        #expect(action("e", facts) == .markSeen)
    }

    @Test func mergeAndCloseAskAndOnlyYAnswersThem() {
        let risk = { (a: PullKeys.Action) in PullKeys.bindings.first { $0.action == a }?.risk }
        #expect(risk(.merge) == .destructive && risk(.close) == .destructive && risk(.clone) == .confirm)
    }

    @Test func aKeyThatIsOffSaysWhyInTheMachinesWords() {
        var facts = Self.pick
        facts.off = [.merge: "a check is red"]
        guard case .off(_, "a check is red") = press("m", facts) else { Issue.record("m ran"); return }
        guard case .off(_, "no pull request is picked") = press("v", .init(off: nil)) else { Issue.record("v ran"); return }
        guard case .off(_, "no repository is picked") = press("F") else { Issue.record("F ran"); return }
        facts.cloneOff = "already checked out"
        guard case .off(_, "already checked out") = press("C", facts) else { Issue.record("C ran"); return }
        facts.hasAll = false
        guard case .off = press("0", facts) else { Issue.record("0 ran"); return }
    }

    @Test func theKeycapsAreTheKeysAsTyped() {
        #expect(GitAction.menu.map { PullKeys.keycap($0) } == ["c", "t", "v", "m", "X", "o"])
        #expect(PullKeys.keys(.split) == "1–9" && PullKeys.keys(.refresh) == "R")
    }

    @Test func theDigitsFollowTheSidebarAndHAndLWalkRound() {
        #expect(PullKeys.views == [.needsYou, .harness, .split(.reviewRequested), .split(.updatedSinceReview), .split(.ciFailed), .split(.changesRequested), .split(.readyToMerge), .split(.ciRunning), .split(.mine)])
        #expect(PullKeys.views == GitGroups.digits)
        #expect(PullKeys.views.last == GitGroupKind.mine.view, "9 is Mine")
        #expect(PullKeys.step(from: .needsYou, by: 1, hasAll: true) == .changed)
        #expect(PullKeys.step(from: .changed, by: 1, hasAll: true) == .harness)
        #expect(PullKeys.step(from: .harness, by: -1, hasAll: true) == .changed)
        #expect(PullKeys.step(from: .needsYou, by: -1, hasAll: true) == .allRepos)
        #expect(PullKeys.step(from: .allRepos, by: 1, hasAll: true) == .needsYou)
        #expect(PullKeys.step(from: .split(.mine), by: 1, hasAll: true) == .allRepos)
        #expect(PullKeys.step(from: .split(.mine), by: 1, hasAll: false) == .needsYou)
        #expect(PullKeys.step(from: .repository("a/b"), by: 1, hasAll: true) == .needsYou)
    }
}
