import AppKit
import BuddyEngine
import LunaDesign
import LunaMachine
import SwiftUI

/// The Changes tab, as the study's `changesTab` draws it, filling the pane: the changed files on the left (a status chip, the name over
/// its folder, + and −), the picked file's diff on the right under its head (status, path, the five-block stat, + and −, copy), with the
/// old and new line numbers. The machine gives one file's patch at a time, so the right side shows the file picked.
struct TicketChangesTab: View {
    let diff: TicketDiff?
    let patch: TicketDiff?
    let file: String?
    /// Reading, or why the ticket couldn't be read.
    let note: String?
    /// The pane is wide: the list takes 280, else 236.
    let wide: Bool
    let onFile: (String) -> Void

    var body: some View {
        if let diff, !diff.files.isEmpty {
            HStack(spacing: 0) {
                list(diff).frame(width: wide ? 280 : 236)
                Rectangle().fill(WindowChrome.hairline).frame(width: 1)
                fileView(diff).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            TicketNote(note ?? "No changes yet: Build makes the branch.")
                .padding(.horizontal, TicketPageMetrics.workbenchPadding).padding(.top, TicketPageMetrics.workbenchPaddingTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: The list

    private func list(_ diff: TicketDiff) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("\(diff.files.count) file\(diff.files.count == 1 ? "" : "s")").fontWeight(.semibold).foregroundStyle(.primary)
                    Text("+\(diff.added)").foregroundStyle(InspectorInk.added)
                    Text("−\(diff.removed)").foregroundStyle(InspectorInk.removed)
                    Spacer(minLength: 4)
                    Text(String(diff.head.prefix(7))).font(.system(size: 11.5, design: .monospaced)).help("\(diff.base) ← \(diff.head)")
                }
                .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 8)
                ForEach(diff.files) { f in
                    Button { onFile(f.path) } label: { row(f, on: f.path == file) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
        }
    }

    private func row(_ f: TicketDiff.File, on: Bool) -> some View {
        let name = (f.path as NSString).lastPathComponent, folder = (f.path as NSString).deletingLastPathComponent
        return HStack(spacing: 7) {
            TicketFileStatus(status: f.status)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                if !folder.isEmpty { Text(folder).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head) }
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                if f.added > 0 { Text("+\(f.added)").foregroundStyle(InspectorInk.added) }
                if f.removed > 0 { Text("−\(f.removed)").foregroundStyle(InspectorInk.removed) }
            }
            .font(.system(size: 11)).monospacedDigit().fixedSize()
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(minHeight: 30)
        .background(on ? SettingsTheme.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(.rect)
        .help(f.path)
    }

    // MARK: The file

    @ViewBuilder private func fileView(_ diff: TicketDiff) -> some View {
        if let f = diff.files.first(where: { $0.path == file }) ?? diff.files.first {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TicketFileStatus(status: f.status)
                    Text(f.path).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    TicketDiffStat(added: f.added, removed: f.removed)
                    Spacer(minLength: 8)
                    if f.added > 0 { Text("+\(f.added)").foregroundStyle(InspectorInk.added) }
                    if f.removed > 0 { Text("−\(f.removed)").foregroundStyle(InspectorInk.removed) }
                    InspectorIconButton(symbol: "doc.on.doc", help: "Copy the path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(f.path, forType: .string)
                    }
                }
                .font(.system(size: 12)).monospacedDigit()
                .padding(.horizontal, 14).padding(.vertical, 9)
                .overlay(alignment: .bottom) { Rectangle().fill(WindowChrome.hairline).frame(height: 1) }
                if let text = patch?.patch {
                    TicketCodeDiff(rows: Self.rows(TicketDiffView.lines(text)), path: f.path, truncated: patch?.truncated == true)
                } else {
                    TicketNote("Reading…").padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// A line of the diff with its old and new numbers, counted from each hunk's head ("@@ -36,10 +36,17 @@").
    struct Row: Equatable { let mark: DiffLine.Mark; let text: String; let old: Int?; let new: Int? }

    nonisolated static func rows(_ lines: [DiffLine]) -> [Row] {
        var old = 0, new = 0
        return lines.map { line in
            switch line.mark {
            case .hunk:
                let numbers = line.text.split(separator: " ").dropFirst().prefix(2).map { $0.dropFirst().split(separator: ",").first.flatMap { Int($0) } ?? 0 }
                if numbers.count == 2 { (old, new) = (numbers[0], numbers[1]) }
                return Row(mark: .hunk, text: line.text, old: nil, new: nil)
            case .added:
                defer { new += 1 }
                return Row(mark: .added, text: line.text, old: nil, new: new)
            case .removed:
                defer { old += 1 }
                return Row(mark: .removed, text: line.text, old: old, new: nil)
            case .same:
                defer { old += 1; new += 1 }
                return Row(mark: .same, text: line.text, old: old, new: new)
            }
        }
    }
}

/// A file's diff as the study's code table: two line-number columns, the sign, the code in 12 pt mono; added and removed lines on their
/// state's wash, a hunk's head on a faint blue one.
struct TicketCodeDiff: View {
    let rows: [TicketChangesTab.Row]
    let path: String
    let truncated: Bool

    var body: some View {
        GeometryReader { g in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in line(row) }
                    if truncated { TicketNote("Cut at 512 KB.").padding(14) }
                }
                .frame(minWidth: g.size.width, alignment: .leading)
            }
        }
    }

    private func line(_ row: TicketChangesTab.Row) -> some View {
        HStack(spacing: 0) {
            number(row.old)
            number(row.new)
            Text(Self.sign(row.mark)).foregroundStyle(row.mark == .added ? InspectorInk.added : row.mark == .removed ? InspectorInk.removed : Color.secondary).frame(width: 16)
            Group {
                if row.mark == .hunk { Text(row.text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary) }
                else { Text(SyntaxText.attributed(row.text, path: path, dimmed: row.mark == .removed)) }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, 16)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, row.mark == .hunk ? 3 : 2.4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.wash(row.mark))
        .textSelection(.enabled)
    }

    private func number(_ n: Int?) -> some View {
        Text(n.map(String.init) ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).monospacedDigit()
            .frame(width: 38, alignment: .trailing).padding(.trailing, 8)
    }

    nonisolated static func sign(_ mark: DiffLine.Mark) -> String {
        switch mark { case .added: "+"; case .removed: "−"; case .hunk, .same: "" }
    }

    static func wash(_ mark: DiffLine.Mark) -> Color {
        switch mark {
        case .added: Bench.state(.finished).opacity(0.11)
        case .removed: Bench.state(.error).opacity(0.11)
        case .hunk: Bench.state(.working).opacity(0.07)
        case .same: .clear
        }
    }
}

/// A, M, D (or R) as a 15 pt chip on its state's wash.
struct TicketFileStatus: View {
    let status: String
    var body: some View {
        let s = status.prefix(1).uppercased()
        let tone: BotState = s == "A" ? .finished : s == "D" ? .error : .approval
        Text(s).font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(s == "A" ? InspectorInk.added : s == "D" ? InspectorInk.removed : InspectorInk.approval)
            .frame(width: 15, height: 15)
            .background(Bench.state(tone).opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityLabel(s == "A" ? "Added" : s == "D" ? "Deleted" : s == "R" ? "Renamed" : "Changed")
    }
}

/// Five blocks: as many green as the share of added lines, the rest red.
struct TicketDiffStat: View {
    let added: Int
    let removed: Int
    var body: some View {
        let total = added + removed
        let green = total == 0 ? 0 : Int((Double(added) / Double(total) * 5).rounded())
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(total == 0 ? Bench.track : i < green ? Bench.state(.finished) : Bench.state(.error)).frame(width: 5, height: 7)
            }
        }
        .accessibilityHidden(true)
    }
}
