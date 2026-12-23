import Foundation

/// A short look at Markdown for one to three lines of a card or a row: the inline styles stay
/// (bold, italic, code, links), the block syntax goes (`#`, `- `, `1. `, `> `, `[ ]`, fences, table pipes).
public enum MarkdownPreview {
    /// The text with its blocks joined by a space; cut at a word with "…" when it is over `limit` characters.
    public static func plain(_ markdown: String, limit: Int? = nil) -> AttributedString {
        var out = AttributedString()
        func add(_ run: String) {
            let flat = run.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard !flat.isEmpty else { return }
            if !out.characters.isEmpty { out += AttributedString(" ") }
            out += MarkdownParser.inline(flat)
        }
        for block in MarkdownParser.parse(markdown) {
            switch block {
            case .heading(_, let run), .paragraph(let run), .quote(let run), .callout(_, let run): add(run)
            case .list(let items): items.forEach { add($0.text) }
            case .code(_, let code): add(code)
            case .table(let rows):
                if let grid = MarkdownParser.tableCells(rows) {
                    (grid.header + grid.rows.joined()).forEach(add)
                } else {
                    rows.forEach { add($0.replacingOccurrences(of: "|", with: " ")) }
                }
            case .rule: break
            }
        }
        guard let limit, out.characters.count > limit else { return out }
        let head = String(out.characters.prefix(max(0, limit - 1)))
        let cut = head.lastIndex(of: " ").map { head.distance(from: head.startIndex, to: $0) } ?? head.count
        let end = out.index(out.startIndex, offsetByCharacters: cut)
        var shortened = AttributedString(out[..<end])
        shortened += AttributedString("…")
        return shortened
    }
}
