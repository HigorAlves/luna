#if !APPSTORE
import Foundation

// MARK: - GitReview
// The review's files, lines and threads, pure: the tree with its viewed marks,
// a file's diff with each thread under its line, and the line cursor.

/// A file of the review's tree.
struct GitTreeFile: Identifiable, Equatable, Sendable {
    let path: String
    /// "agents/", or "" at the top.
    let folder: String
    let name: String
    let additions: Int
    let deletions: Int
    /// Its open threads.
    let threads: Int
    let viewed: Bool
    var id: String { path }
}

/// A row of a file's diff, with the threads in place.
enum GitDiffRow: Identifiable, Equatable, Sendable {
    case hunk(String, index: Int)
    case line(DiffLine, old: Int?, new: Int?, index: Int)
    case thread(GitThread)

    var id: String {
        switch self {
        case .hunk(_, let index): "hunk:\(index)"
        case .line(_, _, _, let index): "line:\(index)"
        case .thread(let thread): "thread:" + thread.id
        }
    }
}

enum GitReview {
    /// In the detail's order; `viewed` holds paths.
    nonisolated static func tree(_ files: [GitPullDetails.File], threads: [GitThread], viewed: Set<String>) -> [GitTreeFile] {
        files.map { file in
            let name = (file.path as NSString).lastPathComponent
            let folder = String(file.path.dropLast(name.count))
            return GitTreeFile(path: file.path, folder: folder, name: name, additions: file.additions, deletions: file.deletions,
                               threads: threads.filter { $0.path == file.path && !$0.resolved }.count, viewed: viewed.contains(file.path))
        }
    }

    /// "1 of 4 viewed".
    nonisolated static func progressLine(_ files: [GitTreeFile]) -> String {
        "\(files.filter(\.viewed).count) of \(files.count) viewed"
    }

    /// The next or previous file, wrapping at the ends; the first when none is shown.
    nonisolated static func step(_ files: [GitTreeFile], from path: String?, by delta: Int) -> String? {
        guard let first = files.first else { return nil }
        guard let path, let at = files.firstIndex(where: { $0.path == path }) else { return first.path }
        let count = files.count
        return files[((at + delta) % count + count) % count].path
    }

    /// The first file not viewed, else the first.
    nonisolated static func firstToReview(_ files: [GitTreeFile]) -> String? {
        (files.first { !$0.viewed } ?? files.first)?.path
    }

    /// The patch's rows (`NumberedDiff.numbered`), each open or resolved thread of the file after the line its `line` names on the new side.
    nonisolated static func rows(_ patch: GitPatch, threads: [GitThread], path: String) -> [GitDiffRow] {
        // An outdated thread's line is of an older head: it would sit on the wrong code.
        let here = threads.filter { $0.path == path && !$0.outdated && $0.line != nil }
        var rows: [GitDiffRow] = []
        for (index, row) in NumberedDiff.numbered(patch.lines).enumerated() {
            if row.0.mark == .hunk {
                rows.append(.hunk(row.0.text, index: index))
                continue
            }
            rows.append(.line(row.0, old: row.old, new: row.new, index: index))
            if let new = row.new {
                rows += here.filter { $0.line == new }.map(GitDiffRow.thread)
            }
        }
        return rows
    }

    /// The file's threads no row holds: outdated, or on a line the patch does not show.
    nonisolated static func unplaced(_ threads: [GitThread], rows: [GitDiffRow], path: String) -> [GitThread] {
        let placed = Set(rows.compactMap { row -> String? in
            if case .thread(let thread) = row { thread.id } else { nil }
        })
        return threads.filter { $0.path == path && !placed.contains($0.id) }
    }

    /// The line a row is: the new side's number, else the old side's.
    nonisolated static func anchor(of row: GitDiffRow, path: String) -> GitLineAnchor? {
        guard case .line(_, let old, let new, _) = row else { return nil }
        if let new { return GitLineAnchor(path: path, line: new, side: .right) }
        if let old { return GitLineAnchor(path: path, line: old, side: .left) }
        return nil
    }

    /// The line cursor moved by `delta` lines (hunks and threads skipped), held at the ends; the first line when none.
    nonisolated static func move(_ rows: [GitDiffRow], from: GitLineAnchor?, by delta: Int, path: String) -> GitLineAnchor? {
        let anchors = rows.compactMap { anchor(of: $0, path: path) }
        guard let first = anchors.first else { return nil }
        guard let from, let at = anchors.firstIndex(of: from) else { return first }
        return anchors[min(max(at + delta, 0), anchors.count - 1)]
    }

    /// The thread on a line, if any. A thread sits on the new side only.
    nonisolated static func thread(at anchor: GitLineAnchor, rows: [GitDiffRow]) -> GitThread? {
        guard anchor.side == .right else { return nil }
        for case .thread(let thread) in rows where thread.line == anchor.line { return thread }
        return nil
    }

    /// The code around a thread's line, for the Threads tab: `count` lines up to it, the line included.
    nonisolated static func context(_ patch: GitPatch, line: Int, count: Int = 2) -> [DiffLine] {
        let shown = NumberedDiff.numbered(patch.lines).filter { $0.0.mark != .hunk }
        guard let at = shown.firstIndex(where: { $0.new == line }) else { return [] }
        return shown[max(at - count + 1, 0)...at].map(\.0)
    }
}
#endif
