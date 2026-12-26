#if !APPSTORE
import Foundation
import Testing
@testable import Luna

/// The review's tree, lines and threads: pure, no machine.
struct GitReviewTests {
    private func file(_ path: String, _ add: Int = 1, _ del: Int = 0) -> GitPullDetails.File {
        .init(path: path, additions: add, deletions: del, previousPath: nil)
    }

    private func thread(_ id: String, path: String = "a/b.swift", line: Int?, resolved: Bool = false, outdated: Bool = false) -> GitThread {
        GitThread(id: id, path: path, line: line, resolved: resolved, outdated: outdated,
                  comments: [.init(author: "ana", body: "hm", at: nil)])
    }

    /// New lines 10 (same), 11 (added), 12 (same); old line 11 removed.
    private var patch: GitPatch {
        GitPatch(patch: "@@ -10,3 +10,3 @@\n same\n-old\n+new\n tail", truncated: false)
    }

    private func tree(_ viewed: Set<String> = []) -> [GitTreeFile] {
        GitReview.tree([file("README.md"), file("agents/a.swift"), file("agents/b.swift"), file("c.swift")], threads: [], viewed: viewed)
    }

    // MARK: Tree

    @Test func treeSplitsFolderAndName() {
        let files = tree()
        #expect(files[0].folder == "" && files[0].name == "README.md")
        #expect(files[1].folder == "agents/" && files[1].name == "a.swift")
        #expect(files[1].path == "agents/a.swift")
    }

    @Test func treeCountsOpenThreadsAndMarksViewed() {
        let threads = [thread("1", path: "c.swift", line: 1), thread("2", path: "c.swift", line: 2, resolved: true), thread("3", path: "README.md", line: 1)]
        let files = GitReview.tree([file("README.md", 3, 2), file("c.swift")], threads: threads, viewed: ["c.swift"])
        #expect(files[0].threads == 1 && !files[0].viewed)
        #expect(files[0].additions == 3 && files[0].deletions == 2)
        #expect(files[1].threads == 1 && files[1].viewed)
    }

    @Test func progressLine() {
        #expect(GitReview.progressLine(tree(["c.swift"])) == "1 of 4 viewed")
        #expect(GitReview.progressLine([]) == "0 of 0 viewed")
    }

    @Test func stepWalksAndWraps() {
        let files = tree()
        #expect(GitReview.step(files, from: "README.md", by: 1) == "agents/a.swift")
        #expect(GitReview.step(files, from: "c.swift", by: 1) == "README.md")
        #expect(GitReview.step(files, from: "README.md", by: -1) == "c.swift")
        #expect(GitReview.step(files, from: nil, by: 1) == "README.md")
        #expect(GitReview.step(files, from: "gone", by: -1) == "README.md")
        #expect(GitReview.step([], from: nil, by: 1) == nil)
    }

    @Test func firstToReview() {
        #expect(GitReview.firstToReview(tree(["README.md", "agents/a.swift"])) == "agents/b.swift")
        #expect(GitReview.firstToReview(tree(["README.md", "agents/a.swift", "agents/b.swift", "c.swift"])) == "README.md")
        #expect(GitReview.firstToReview([]) == nil)
    }

    // MARK: Rows

    @Test func rowsPutAThreadAfterItsLine() {
        let t = thread("1", line: 11)
        let rows = GitReview.rows(patch, threads: [t], path: "a/b.swift")
        #expect(rows.count == 6)
        guard case .hunk(_, let hunk) = rows[0] else { Issue.record("hunk first"); return }
        #expect(hunk == 0)
        guard case .line(let added, let old, let new, let index) = rows[3] else { Issue.record("added line"); return }
        #expect(added.mark == .added && old == nil && new == 11 && index == 3)
        #expect(rows[4] == .thread(t))
    }

    @Test func rowsPlaceAResolvedThreadToo() {
        let t = thread("1", line: 10, resolved: true)
        let rows = GitReview.rows(patch, threads: [t], path: "a/b.swift")
        #expect(rows[2] == .thread(t))
    }

    @Test func rowsIgnoreOtherFilesAndOutdatedThreads() {
        let rows = GitReview.rows(patch, threads: [thread("1", path: "z.swift", line: 10), thread("2", line: 10, outdated: true)], path: "a/b.swift")
        #expect(rows.count == 5)
    }

    @Test func unplacedHoldsOutdatedAndOffPatchThreads() {
        let placed = thread("1", line: 11)
        let outdated = thread("2", line: 11, outdated: true)
        let off = thread("3", line: 99)
        let noLine = thread("4", line: nil)
        let other = thread("5", path: "z.swift", line: 11)
        let all = [placed, outdated, off, noLine, other]
        let rows = GitReview.rows(patch, threads: all, path: "a/b.swift")
        #expect(GitReview.unplaced(all, rows: rows, path: "a/b.swift") == [outdated, off, noLine])
    }

    // MARK: Cursor

    @Test func anchorOfEachLineKind() {
        let rows = GitReview.rows(patch, threads: [thread("1", line: 10)], path: "a/b.swift")
        #expect(GitReview.anchor(of: rows[0], path: "a/b.swift") == nil)
        #expect(GitReview.anchor(of: rows[1], path: "a/b.swift") == GitLineAnchor(path: "a/b.swift", line: 10))
        #expect(GitReview.anchor(of: rows[2], path: "a/b.swift") == nil)
        #expect(GitReview.anchor(of: rows[3], path: "a/b.swift") == GitLineAnchor(path: "a/b.swift", line: 11, side: .left))
        #expect(GitReview.anchor(of: rows[4], path: "a/b.swift") == GitLineAnchor(path: "a/b.swift", line: 11))
    }

    @Test func moveSkipsHunksAndThreadsAndStopsAtTheEnds() {
        let path = "a/b.swift"
        let rows = GitReview.rows(patch, threads: [thread("1", line: 10)], path: path)
        let first = GitLineAnchor(path: path, line: 10)
        let removed = GitLineAnchor(path: path, line: 11, side: .left)
        #expect(GitReview.move(rows, from: nil, by: 1, path: path) == first)
        #expect(GitReview.move(rows, from: first, by: 1, path: path) == removed)
        #expect(GitReview.move(rows, from: first, by: -1, path: path) == first)
        let last = GitLineAnchor(path: path, line: 12)
        #expect(GitReview.move(rows, from: removed, by: 5, path: path) == last)
        #expect(GitReview.move(rows, from: last, by: 1, path: path) == last)
        #expect(GitReview.move([], from: nil, by: 1, path: path) == nil)
    }

    @Test func threadAtALine() {
        let t = thread("1", line: 11)
        let rows = GitReview.rows(patch, threads: [t], path: "a/b.swift")
        #expect(GitReview.thread(at: GitLineAnchor(path: "a/b.swift", line: 11), rows: rows) == t)
        #expect(GitReview.thread(at: GitLineAnchor(path: "a/b.swift", line: 10), rows: rows) == nil)
        #expect(GitReview.thread(at: GitLineAnchor(path: "a/b.swift", line: 11, side: .left), rows: rows) == nil)
    }

    // MARK: Context

    @Test func contextGivesTheLinesUpToTheThreads() {
        let lines = GitReview.context(patch, line: 11)
        #expect(lines.map(\.text) == ["old", "new"])
        #expect(GitReview.context(patch, line: 10).map(\.text) == ["same"])
        #expect(GitReview.context(patch, line: 1).isEmpty)
    }
}
#endif
