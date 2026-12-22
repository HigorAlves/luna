import SwiftUI

// MARK: - Blocks

/// One item of a list, at its nesting level.
public struct MarkdownListItem: Equatable {
    public enum Marker: Equatable {
        case bullet
        /// The item's number: the source's start number, then counted on.
        case number(Int)
        case task(checked: Bool)
    }

    public var marker: Marker
    /// 0 for the top of the list, one more for each indent.
    public var level: Int
    /// The item's text; a continuation line is joined with "\n".
    public var text: String

    public init(_ marker: Marker, level: Int, text: String) {
        self.marker = marker
        self.level = level
        self.text = text
    }
}

/// GitHub's `> [!NOTE]` kinds.
public enum MarkdownCallout: String, Equatable, CaseIterable {
    case note, tip, important, warning, caution
}

/// A table column's `:` marks in the rule row.
public enum MarkdownAlignment: Equatable {
    case none, left, center, right
}

/// One structural piece of a markdown document.
///
/// Deliberately shallow: no reference links, no HTML, no code inside a list.
public enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    /// One list, bullets, numbers and tasks, nested by each item's level.
    case list([MarkdownListItem])
    case code(language: String?, code: String)
    /// Consecutive `>` lines, joined with "\n".
    case quote(String)
    case callout(kind: MarkdownCallout, body: String)
    /// The rows as written; `MarkdownParser.tableCells` makes the grid.
    case table([String])
    case rule

    /// Unique in its document: the position is part of it, so two `---` or two equal paragraphs differ.
    public func id(at index: Int) -> String {
        switch self {
        case .heading:   return "h-\(index)"
        case .paragraph: return "p-\(index)"
        case .list:      return "l-\(index)"
        case .code:      return "code-\(index)"
        case .quote:     return "q-\(index)"
        case .callout:   return "c-\(index)"
        case .table:     return "tbl-\(index)"
        case .rule:      return "hr-\(index)"
        }
    }
}

// MARK: - Parser

public enum MarkdownParser {

    /// Splits markdown into blocks. Pure, and the only place the rules live.
    public static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var items: [MarkdownListItem] = []
        /// The indent of each open level, outermost first.
        var indents: [Int] = []
        /// The last number given at a level, while its siblings are numbers.
        var counts: [Int: Int] = [:]
        var table: [String] = []
        var quote: [String] = []
        var sawBlank = false

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }
        func flushList() {
            if !items.isEmpty { blocks.append(.list(items)) }
            items = []; indents = []; counts = [:]
        }
        func flushTable() {
            if !table.isEmpty { blocks.append(.table(table)); table = [] }
        }
        func flushQuote() {
            guard !quote.isEmpty else { return }
            blocks.append(callout(quote) ?? .quote(quote.joined(separator: "\n")))
            quote = []
        }
        func flushAll() { flushParagraph(); flushList(); flushTable(); flushQuote() }

        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let blankBefore = sawBlank
            sawBlank = false

            // Fenced code. An unterminated fence runs to the end rather than
            // swallowing the rest as prose.
            if let fence = fenceOpening(trimmed) {
                flushAll()
                var body: [String] = []
                i += 1
                while i < lines.count, !closes(lines[i], fence) {
                    body.append(lines[i])
                    i += 1
                }
                i += 1   // closing fence
                blocks.append(.code(language: fence.info.isEmpty ? nil : fence.info,
                                    code: body.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                // A list stays open: the next item may still belong to it.
                flushParagraph(); flushTable(); flushQuote()
                sawBlank = true
                i += 1
                continue
            }

            // Horizontal rule before heading and list: "---" is not a heading, "* * *" is not a bullet.
            if isRule(trimmed) {
                flushAll()
                blocks.append(.rule)
                i += 1
                continue
            }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }.count
                if hashes <= 6, trimmed.dropFirst(hashes).hasPrefix(" ") {
                    flushAll()
                    blocks.append(.heading(
                        level: hashes,
                        text: headingText(String(trimmed.dropFirst(hashes)))
                    ))
                    i += 1
                    continue
                }
            }

            if trimmed.hasPrefix(">") {
                flushParagraph(); flushList(); flushTable()
                quote.append(String(trimmed.dropFirst(1)).trimmingCharacters(in: .whitespaces))
                i += 1
                continue
            }

            // A table row has a pipe at both ends, or is a header row with a rule row under it;
            // else prose that merely contains a pipe would be eaten.
            let outerPipes = trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.count > 2
            let headed = table.isEmpty && trimmed.contains("|") && i + 1 < lines.count && isTableRule(lines[i + 1])
            if outerPipes || headed || (!table.isEmpty && trimmed.contains("|")) {
                flushParagraph(); flushList(); flushQuote()
                table.append(trimmed)
                i += 1
                continue
            }

            if let (marker, body) = listItem(trimmed) {
                flushParagraph(); flushTable(); flushQuote()
                let indent = indentWidth(line)
                // Numbers do not continue a bullet list at the top: that is a new list.
                if indent <= (indents.first ?? 0), let top = items.last(where: { $0.level == 0 }), isNumber(top.marker) != isNumber(marker) {
                    flushList()
                }
                while let last = indents.last, last > indent { indents.removeLast() }
                if indents.last != indent { indents.append(indent) }
                let level = indents.count - 1
                for deeper in counts.keys where deeper > level { counts[deeper] = nil }
                var marker = marker
                if case .number(let start) = marker {
                    marker = .number(counts[level].map { $0 + 1 } ?? start)
                    if case .number(let n) = marker { counts[level] = n }
                } else {
                    counts[level] = nil
                }
                items.append(MarkdownListItem(marker, level: level, text: body))
                i += 1
                continue
            }

            // An indented line, with no blank above it, goes on with its item.
            if !items.isEmpty, !blankBefore, indentWidth(line) > 0 {
                items[items.count - 1].text += "\n" + trimmed
                i += 1
                continue
            }

            flushList(); flushTable(); flushQuote()
            paragraph.append(trimmed)
            i += 1
        }

        flushAll()
        return blocks
    }

    private static func isNumber(_ marker: MarkdownListItem.Marker) -> Bool {
        if case .number = marker { return true }
        return false
    }

    /// Spaces before the first character; a tab counts four.
    private static func indentWidth(_ line: String) -> Int {
        var width = 0
        for c in line {
            if c == " " { width += 1 } else if c == "\t" { width += 4 } else { break }
        }
        return width
    }

    /// A heading's words without its closing `#`s ("## Title ##"); "C#" keeps its own.
    private static func headingText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if let hashes = text.range(of: #"\s+#+$"#, options: .regularExpression) {
            text.removeSubrange(hashes)
        } else if !text.isEmpty, text.allSatisfy({ $0 == "#" }) {
            text = ""
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A rule is three or more of one of `-`, `*`, `_`, with spaces between if you like.
    private static func isRule(_ trimmed: String) -> Bool {
        guard let mark = trimmed.first, "-*_".contains(mark) else { return false }
        let rest = trimmed.filter { $0 != " " && $0 != "\t" }
        return rest.count >= 3 && rest.allSatisfy { $0 == mark }
    }

    private struct Fence {
        let mark: Character
        let length: Int
        let info: String
    }

    /// A line of three or more backticks or tildes, and what follows them.
    private static func fenceOpening(_ trimmed: String) -> Fence? {
        guard let mark = trimmed.first, mark == "`" || mark == "~" else { return nil }
        let length = trimmed.prefix { $0 == mark }.count
        guard length >= 3 else { return nil }
        return Fence(mark: mark, length: length, info: String(trimmed.dropFirst(length)).trimmingCharacters(in: .whitespaces))
    }

    /// The closing fence: the same mark, at least as long, and nothing else on the line.
    private static func closes(_ line: String, _ fence: Fence) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= fence.length && trimmed.allSatisfy { $0 == fence.mark }
    }

    /// A quote whose first line is `[!NOTE]` and so on: the kind, then the rest as its body.
    private static func callout(_ lines: [String]) -> MarkdownBlock? {
        guard let first = lines.first, first.hasPrefix("[!"), let end = first.firstIndex(of: "]"),
              let kind = MarkdownCallout(rawValue: first[first.index(first.startIndex, offsetBy: 2)..<end].lowercased())
        else { return nil }
        let rest = first[first.index(after: end)...].trimmingCharacters(in: .whitespaces)
        let body = ((rest.isEmpty ? [] : [rest]) + lines.dropFirst()).joined(separator: "\n")
        return .callout(kind: kind, body: body)
    }

    /// `- item`, `* item`, `+ item`, `- [x] task`, `1. item`, `12) item` — but not `*emphasis*`.
    private static func listItem(_ line: String) -> (MarkdownListItem.Marker, String)? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            let rest = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { return nil }
            for (box, checked) in [("[ ]", false), ("[x]", true), ("[X]", true)] where rest == box || rest.hasPrefix(box + " ") {
                return (.task(checked: checked), String(rest.dropFirst(3)).trimmingCharacters(in: .whitespaces))
            }
            return (.bullet, rest)
        }
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        let item = String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        return item.isEmpty ? nil : (.number(number), item)
    }

    /// One row's cells, with or without outer pipes.
    private static func cells(_ row: String) -> [String] {
        var inner = row.trimmingCharacters(in: .whitespaces)
        if inner.hasPrefix("|") { inner.removeFirst() }
        if inner.hasSuffix("|") { inner.removeLast() }
        return inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isRuleCell(_ cell: String) -> Bool {
        !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" } && cell.contains("-")
    }

    /// `---|:-:`: the row under a header. It needs a pipe, so a lone `---` stays a rule.
    private static func isTableRule(_ row: String) -> Bool {
        row.contains("|") && cells(row).allSatisfy(isRuleCell)
    }

    /// A GitHub-style table as a grid (Labs: Session tools): the header, the
    /// rows padded to its width, and each column's alignment. Nil without the
    /// `|---|` rule under the header: such rows stay as they were written.
    public static func tableCells(_ rows: [String]) -> (header: [String], rows: [[String]], alignments: [MarkdownAlignment])? {
        guard rows.count >= 2 else { return nil }
        let rule = cells(rows[1])
        guard rule.allSatisfy(isRuleCell) else { return nil }
        let header = cells(rows[0])
        let body = rows.dropFirst(2).map { row -> [String] in
            let c = cells(row)
            return Array((c + Array(repeating: "", count: max(0, header.count - c.count))).prefix(header.count))
        }
        let alignments = (0..<header.count).map { column -> MarkdownAlignment in
            guard column < rule.count else { return .none }
            switch (rule[column].hasPrefix(":"), rule[column].hasSuffix(":")) {
            case (true, true):   return .center
            case (true, false):  return .left
            case (false, true):  return .right
            case (false, false): return .none
            }
        }
        return (header, Array(body), alignments)
    }

    /// Inline markdown — bold, italic, code spans, links.
    ///
    /// `inlineOnlyPreservingWhitespace` is what keeps soft line breaks; the
    /// full parser collapses them into one run.
    public static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

// MARK: - Parsed once

/// A text parsed: its blocks, and each run of inline markdown in them.
public struct MarkdownDocument {
    /// A table's cells, worked out with the document (`MarkdownParser.tableCells`).
    public struct Grid {
        public let header: [String]
        public let rows: [[String]]
        public let alignments: [MarkdownAlignment]

        public init(header: [String], rows: [[String]], alignments: [MarkdownAlignment] = []) {
            self.header = header
            self.rows = rows
            self.alignments = alignments
        }
    }

    public let blocks: [MarkdownBlock]
    private let runs: [String: AttributedString]
    private let grids: [String: Grid]

    public init(_ text: String) {
        blocks = MarkdownParser.parse(text)
        var runs: [String: AttributedString] = [:]
        var grids: [String: Grid] = [:]
        for block in blocks {
            switch block {
            case .heading(_, let run), .paragraph(let run), .quote(let run), .callout(_, let run):
                runs[run] = MarkdownParser.inline(run)
            case .list(let items):
                for item in items { runs[item.text] = MarkdownParser.inline(item.text) }
            case .table(let rows):
                if let cells = MarkdownParser.tableCells(rows) {
                    grids[rows.joined(separator: "\n")] = Grid(header: cells.header, rows: cells.rows, alignments: cells.alignments)
                    for cell in cells.header + cells.rows.joined() where runs[cell] == nil { runs[cell] = MarkdownParser.inline(cell) }
                }
            case .code, .rule:
                break
            }
        }
        self.runs = runs
        self.grids = grids
    }

    /// Every run of inline markdown in the document: what a reply's links are looked for in.
    public var runTexts: [String] { Array(runs.keys) }

    /// A table's grid, nil when its rows have no rule under the header.
    public func grid(_ rows: [String]) -> Grid? { grids[rows.joined(separator: "\n")] }

    /// A run of this document's inline markdown, attributed.
    public func inline(_ run: String) -> AttributedString {
        runs[run] ?? MarkdownParser.inline(run)
    }
}

/// Documents by their text, so a message is parsed once however often its
/// bubble's body runs. It used to be parsed there, block by block: a session
/// shows forty bubbles, and every hook event ran every one of them again.
@MainActor
public final class MarkdownCache {
    /// Room for two sessions' threads; the oldest text goes first.
    public static let shared = MarkdownCache(limit: 2 * 40) // twice the thread's kept messages (`ConversationReader.maxMessages`)

    private let limit: Int
    private var documents: [String: MarkdownDocument] = [:]
    /// The cached texts, oldest first.
    private var order: [String] = []
    /// Texts parsed so far: a hit does not count.
    public private(set) var parseCount = 0

    public init(limit: Int) {
        self.limit = max(1, limit)
    }

    /// `keep` is false for a reply still being written: a new text at every
    /// beat, each of which would push a finished bubble out and have the
    /// thread parse itself again as the reply went on.
    public func document(for text: String, keep: Bool = true) -> MarkdownDocument {
        if let hit = documents[text] { return hit }
        parseCount += 1
        let document = MarkdownDocument(text)
        guard keep else { return document }
        documents[text] = document
        order.append(text)
        if order.count > limit { documents[order.removeFirst()] = nil }
        return document
    }
}

// MARK: - View

/// Renders markdown at a size that suits the island.
///
/// Sizes scale from `baseSize` so the same view works in a 10pt message bubble
/// and anywhere larger later.
public struct MarkdownView: View {
    public let text: String
    public var baseSize: CGFloat = 10
    public var tint: Color = .white
    /// Room between lines of a paragraph; the island keeps none, the Agents window a fifth of the size.
    public var lineSpacing: CGFloat = 0
    /// The code block's fill; nil keeps the island's black wash.
    public var codeFill: Color? = nil
    /// Still being written: parsed for this pass, not kept in the cache.
    public var streaming = false
    /// Find in the thread (Labs: Session tools): every match tinted, the `findCurrent`th solid.
    public var find: String? = nil
    public var findCurrent: Int? = nil
    /// The window's code blocks (Labs: Session tools): a header with the language and file, Wrap and Copy.
    public var codeTools = false
    /// The session's folder (Labs: Session tools): `path:line`, `#24` and keys become links, found once
    /// per finished reply (`ReplyLinkCache`) and opened only from a click (`ReplyLinksLive`). Nil, none.
    public var linksIn: URL? = nil
    /// The session's folder for a shell fence's Run in terminal (Labs: Session tools); nil hides it.
    public var runIn: URL? = nil

    public init(text: String, baseSize: CGFloat = 10, tint: Color = .white, lineSpacing: CGFloat = 0, codeFill: Color? = nil, streaming: Bool = false, find: String? = nil, findCurrent: Int? = nil, codeTools: Bool = false, linksIn: URL? = nil, runIn: URL? = nil) {
        self.text = text
        self.baseSize = baseSize
        self.tint = tint
        self.lineSpacing = lineSpacing
        self.codeFill = codeFill
        self.streaming = streaming
        self.find = find
        self.findCurrent = findCurrent
        self.codeTools = codeTools
        self.linksIn = linksIn
        self.runIn = runIn
    }

    public var body: some View {
        let document = MarkdownCache.shared.document(for: text, keep: !streaming)
        let linked = linksIn.map { streaming ? [:] : MarkdownHooks.linkRuns(document, text, $0) } ?? [:]
        let page = Page(document: document, linked: linked)
        content(page)
            .environment(\.openURL, OpenURLAction { url in
                guard let folder = linksIn, MarkdownHooks.openLink(url, folder) else { return .systemAction }
                return .handled
            })
    }

    /// The document, with its runs' links where it has them.
    public struct Page {
        public let document: MarkdownDocument
        public let linked: [String: AttributedString]

        public init(document: MarkdownDocument, linked: [String: AttributedString]) {
            self.document = document
            self.linked = linked
        }
        public func inline(_ run: String) -> AttributedString { linked[run] ?? document.inline(run) }
    }

    @ViewBuilder private func content(_ page: Page) -> some View {
        let document = page.document
        let starts = find == nil ? [] : Self.findStarts(document, query: find)
        VStack(alignment: .leading, spacing: max(5, baseSize * 0.5)) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { i, block in
                let start = starts.isEmpty ? 0 : starts[i]
                switch block {
                case .heading(let level, let text):
                    heading(level, text: lit(page.inline(text), from: start))
                        .padding(.top, i == 0 ? 0 : Self.spaceAbove(level, base: baseSize))

                case .paragraph(let text):
                    Text(lit(page.inline(text), from: start))
                        .font(.system(size: baseSize))
                        .lineSpacing(lineSpacing)
                        .foregroundStyle(tint.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)

                case .list(let items):
                    list(items, in: page, from: start)

                case .code(let language, let code):
                    codeBlock(language: language, code: code, from: start)

                case .quote(let text):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(tint.opacity(0.25))
                            .frame(width: 3)
                        Text(lit(page.inline(text), from: start))
                            .font(.system(size: baseSize))
                            .lineSpacing(lineSpacing)
                            .foregroundStyle(tint.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                case .callout(let kind, let body):
                    callout(kind, text: lit(page.inline(body), from: start))

                case .table(let rows):
                    if let grid = document.grid(rows) {
                        TableGrid(grid: grid, inline: { Self.chips(page.inline($0), size: baseSize, tint: tint) }, size: baseSize, tint: tint)
                    } else {
                        // No rule row under the header: kept as written, and scrolls rather than wrapping.
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                    Text(row)
                                        .font(.system(size: baseSize - 1, design: .monospaced))
                                        .foregroundStyle(tint.opacity(0.7))
                                }
                            }
                        }
                    }

                case .rule:
                    Rectangle()
                        .fill(tint.opacity(0.12))
                        .frame(height: 1)
                        .padding(.vertical, baseSize * 0.4)
                }
            }
        }
    }

    /// The heading scale, from the base size.
    nonisolated static func headingSize(_ level: Int, base: CGFloat) -> CGFloat {
        switch level {
        case 1:  return base + 7.5
        case 2:  return base + 4
        case 3:  return base + 2
        default: return base - 0.5
        }
    }

    /// Room above a heading, so a section starts apart from the one before.
    nonisolated static func spaceAbove(_ level: Int, base: CGFloat) -> CGFloat {
        switch level {
        case 1:  return base * 1.2
        case 2:  return base * 1.0
        case 3:  return base * 0.7
        default: return base * 0.5
        }
    }

    @ViewBuilder private func heading(_ level: Int, text: AttributedString) -> some View {
        if level >= 4 {
            Text(text)
                .font(.system(size: Self.headingSize(level, base: baseSize), weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(tint.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: baseSize * 0.4) {
                Text(text)
                    .font(.system(size: Self.headingSize(level, base: baseSize), weight: .semibold))
                    .foregroundStyle(tint.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
                if level == 2 {
                    Rectangle().fill(tint.opacity(0.12)).frame(height: 1)
                }
            }
        }
    }

    /// The symbol and state ink of a callout's kind.
    nonisolated static func calloutLook(_ kind: MarkdownCallout) -> (symbol: String, ink: String) {
        switch kind {
        case .note:      return ("info.circle", StateInk.working)
        case .tip:       return ("lightbulb", StateInk.finished)
        case .important: return ("exclamationmark.bubble", StateInk.thinking)
        case .warning:   return ("exclamationmark.triangle", StateInk.approval)
        case .caution:   return ("exclamationmark.octagon", StateInk.error)
        }
    }

    private func callout(_ kind: MarkdownCallout, text: AttributedString) -> some View {
        let look = Self.calloutLook(kind)
        let ink = Color(hex: look.ink)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: look.symbol)
                .font(.system(size: baseSize + 1, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: baseSize + 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.rawValue.capitalized)
                    .font(.system(size: baseSize - 0.5, weight: .semibold))
                    .foregroundStyle(ink)
                Text(text)
                    .font(.system(size: baseSize))
                    .lineSpacing(lineSpacing)
                    .foregroundStyle(tint.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.opacity(0.08), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ink.opacity(0.35)))
    }

    /// Where each block's matches start counting, so the current one is lit wherever it falls.
    public nonisolated static func findStarts(_ document: MarkdownDocument, query: String?) -> [Int] {
        var starts: [Int] = [], n = 0
        for block in document.blocks {
            starts.append(n)
            switch block {
            case .heading(_, let run), .paragraph(let run), .quote(let run), .callout(_, let run):
                n += FindHighlight.count(String(document.inline(run).characters), query: query)
            case .list(let items):
                n += items.reduce(0) { $0 + FindHighlight.count(String(document.inline($1.text).characters), query: query) }
            case .code(_, let code):
                n += FindHighlight.count(code, query: query)
            case .table, .rule:
                break
            }
        }
        return starts
    }

    private func lit(_ text: AttributedString, from start: Int) -> AttributedString {
        let text = Self.chips(text, size: baseSize, tint: tint)
        guard find != nil else { return text }
        return FindHighlight.apply(text, query: find, current: findCurrent.map { $0 - start }).text
    }

    /// Inline code as a chip: monospaced on a faint fill. A text run cannot have a border or padding.
    public nonisolated static func chips(_ text: AttributedString, size: CGFloat, tint: Color) -> AttributedString {
        var out = text
        for run in text.runs {
            guard let intent = run.inlinePresentationIntent, intent.contains(.code) else { continue }
            out[run.range].font = .system(size: size - 0.5, design: .monospaced)
            out[run.range].backgroundColor = tint.opacity(0.1)
        }
        return out
    }

    /// How far each level moves in.
    nonisolated static let indent: CGFloat = 18

    /// A bullet for each level: •, ◦, ▪.
    nonisolated static func bullet(level: Int) -> String { ["•", "◦", "▪"][level % 3] }

    private func list(_ items: [MarkdownListItem], in page: Page, from start: Int = 0) -> some View {
        let document = page.document
        // Each item's matches count on from the ones before it.
        let starts = items.reduce(into: [start]) { $0.append($0.last! + FindHighlight.count(String(document.inline($1.text).characters), query: find)) }
        // One marker column for the list, wide enough for its longest number, so "9." and "10." line up.
        let digits = items.reduce(0) { n, item in
            if case .number(let value) = item.marker { return max(n, String(value).count) }
            return n
        }
        let column = max(baseSize * 1.3, CGFloat(digits) * baseSize * 0.62 + baseSize * 0.7)
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                let done: Bool = { if case .task(true) = item.marker { return true } else { return false } }()
                HStack(alignment: .top, spacing: 4) {
                    marker(item)
                        .frame(width: column, alignment: .trailing)
                    Text(lit(page.inline(item.text), from: starts[i]))
                        .font(.system(size: baseSize))
                        .lineSpacing(lineSpacing)
                        .foregroundStyle(tint.opacity(done ? 0.5 : 0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(item.level) * Self.indent)
            }
        }
    }

    @ViewBuilder private func marker(_ item: MarkdownListItem) -> some View {
        switch item.marker {
        case .bullet:
            Text(Self.bullet(level: item.level))
                .font(.system(size: baseSize))
                .lineSpacing(lineSpacing)
                .foregroundStyle(tint.opacity(0.4))
        case .number(let n):
            Text("\(n).")
                .font(.system(size: baseSize, weight: .semibold).monospacedDigit())
                .lineSpacing(lineSpacing)
                .foregroundStyle(tint.opacity(0.4))
        case .task(let checked):
            let side = baseSize * 1.05
            ZStack {
                if checked {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: StateInk.finished))
                    Image(systemName: "checkmark").font(.system(size: side * 0.6, weight: .bold)).foregroundStyle(.white)
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(tint.opacity(0.4), lineWidth: 1.5)
                }
            }
            .frame(width: side, height: side)
            .padding(.top, 1.5)
        }
    }

    @ViewBuilder private func codeBlock(language: String?, code: String, from start: Int = 0) -> some View {
        let fence = CodeFence.parse(language)
        let text = lit(SyntaxText.attributed(block: code, language: .named(language)), from: start)
        if codeTools, language?.lowercased() == "mermaid" {
            // Drawn on the Mac when Luna reads it, and only once finished; else the code, saying why.
            if !streaming, let diagram = MermaidCache.shared.diagram(code) {
                MermaidView(diagram: diagram, size: baseSize)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    CodeBlockCard(fence: fence, code: code, text: text, size: baseSize - 1, tools: true, tint: tint, fill: codeFill)
                    if !streaming {
                        Label(MermaidFlow.unsupported, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            let folder = runIn
            let command = codeTools && folder != nil && !streaming && MarkdownHooks.terminalOffers(language)
                ? MarkdownHooks.terminalCommand(code, language) : nil
            CodeBlockCard(fence: fence, code: code, text: text, size: baseSize - 1, tools: codeTools, tint: tint, fill: codeFill,
                          run: command.flatMap { c in folder.map { f in { MarkdownHooks.runInTerminal(c, f) } } })
        }
    }
}

/// A code block: a card with a header naming the language (and the file and line), and Copy. In the
/// window (Labs: Session tools) it also has Wrap and Run in terminal.
public struct CodeBlockCard: View {
    public let fence: CodeFence
    public let code: String
    /// The code as drawn, find's matches lit.
    public let text: AttributedString
    public let size: CGFloat
    /// Wrap and Run in terminal; off, the header has Copy only.
    public var tools = true
    public var tint: Color = .primary
    /// The card's fill; nil is the window's raised card.
    public var fill: Color? = nil
    /// Run in terminal (Labs: Session tools): types the command into your terminal; ↩ is yours. Nil hides it.
    public var run: (() -> Void)? = nil

    public init(fence: CodeFence, code: String, text: AttributedString, size: CGFloat, tools: Bool = true, tint: Color = .primary, fill: Color? = nil, run: (() -> Void)? = nil) {
        self.fence = fence
        self.code = code
        self.text = text
        self.size = size
        self.tools = tools
        self.tint = tint
        self.fill = fill
        self.run = run
    }
    @State private var wrap = false
    @State private var copied = false

    private var head: CGFloat { max(9, size - 1.5) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(fence.header).font(.system(size: head, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if tools, let run {
                    button("Run in terminal", "apple.terminal", help: "Types the command into your terminal in the session's folder; you press ↩ there", action: run)
                }
                if tools {
                    button(wrap ? "Unwrap" : "Wrap", "arrow.turn.down.left", help: "Wrap long lines") { wrap.toggle() }
                }
                button(copied ? "Copied" : "Copy", copied ? "checkmark" : "doc.on.doc", help: "Copy the code") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                }
            }
            .foregroundStyle(tint.opacity(0.55))
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(height: head * 2.6)
            .overlay(alignment: .bottom) { Rectangle().fill(tint.opacity(0.08)).frame(height: 1) }
            Group {
                if wrap {
                    body(of: text).fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) { body(of: text).fixedSize(horizontal: true, vertical: true) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(fill ?? WindowChrome.raised, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.1)))
    }

    private func body(of text: AttributedString) -> some View {
        Text(text).font(.system(size: size, design: .monospaced)).foregroundStyle(tint.opacity(0.85)).lineSpacing(3).textSelection(.enabled)
    }

    private func button(_ title: String, _ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: head))
                .padding(.horizontal, 7).frame(height: head * 1.9).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A GitHub-style table as a grid: a header on a faint fill, a hairline under each row, each
/// column aligned as its rule row says. It scrolls sideways only when wider than the column.
public struct TableGrid: View {
    public let grid: MarkdownDocument.Grid
    public let inline: (String) -> AttributedString
    public let size: CGFloat
    public let tint: Color

    public init(grid: MarkdownDocument.Grid, inline: @escaping (String) -> AttributedString, size: CGFloat, tint: Color) {
        self.grid = grid
        self.inline = inline
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            table
            ScrollView(.horizontal, showsIndicators: false) { table }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.12)))
    }

    private func alignment(_ column: Int) -> Alignment {
        switch column < grid.alignments.count ? grid.alignments[column] : .none {
        case .right:  return .trailing
        case .center: return .center
        default:      return .leading
        }
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(grid.header.enumerated()), id: \.offset) { column, cell in
                    Text(inline(cell)).font(.system(size: size - 0.5, weight: .semibold)).foregroundStyle(tint.opacity(0.6))
                        .lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: alignment(column))
                        .background(tint.opacity(0.05))
                }
            }
            Rectangle().fill(tint.opacity(0.12)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
            ForEach(Array(grid.rows.enumerated()), id: \.offset) { r, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        Text(inline(cell)).font(.system(size: size - 0.5).monospacedDigit()).foregroundStyle(tint.opacity(0.8))
                            .textSelection(.enabled)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: alignment(column))
                    }
                }
                if r < grid.rows.count - 1 {
                    Rectangle().fill(tint.opacity(0.08)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }
}
