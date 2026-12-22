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
                    Text(lit(page.inline(text), from: start))
                        .font(.system(size: headingSize(level), weight: .semibold))
                        .foregroundStyle(tint.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)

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
                    HStack(alignment: .top, spacing: 6) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(tint.opacity(0.25))
                            .frame(width: 2)
                        Text(lit(page.inline(text), from: start))
                            .font(.system(size: baseSize))
                            .foregroundStyle(tint.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case .callout(let kind, let body):
                    HStack(alignment: .top, spacing: 6) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(tint.opacity(0.25))
                            .frame(width: 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.rawValue.capitalized)
                                .font(.system(size: baseSize, weight: .semibold))
                                .foregroundStyle(tint.opacity(0.7))
                            Text(lit(page.inline(body), from: start))
                                .font(.system(size: baseSize))
                                .foregroundStyle(tint.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                case .table(let rows) where codeTools && document.grid(rows) != nil:
                    TableGrid(grid: document.grid(rows)!, inline: page.inline, size: baseSize, tint: tint)

                case .table(let rows):
                    // Scrolls rather than wrapping — wrapping a table makes it
                    // unreadable.
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                Text(row)
                                    .font(.system(size: baseSize - 1, design: .monospaced))
                                    .foregroundStyle(tint.opacity(0.7))
                            }
                        }
                    }

                case .rule:
                    Rectangle()
                        .fill(tint.opacity(0.12))
                        .frame(height: 1)
                        .padding(.vertical, 1)
                }
            }
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1:  return baseSize + 3
        case 2:  return baseSize + 2
        default: return baseSize + 1
        }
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
        guard find != nil else { return text }
        return FindHighlight.apply(text, query: find, current: findCurrent.map { $0 - start }).text
    }

    private func list(_ items: [MarkdownListItem], in page: Page, from start: Int = 0) -> some View {
        let document = page.document
        // Each item's matches count on from the ones before it.
        let starts = items.reduce(into: [start]) { $0.append($0.last! + FindHighlight.count(String(document.inline($1.text).characters), query: find)) }
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .top, spacing: 5) {
                    marker(item.marker)
                        .frame(minWidth: 10, alignment: .trailing)
                    Text(lit(page.inline(item.text), from: starts[i]))
                        .font(.system(size: baseSize))
                        .foregroundStyle(tint.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(item.level) * 14)
            }
        }
    }

    @ViewBuilder private func marker(_ marker: MarkdownListItem.Marker) -> some View {
        switch marker {
        case .bullet:
            Text("•").font(.system(size: baseSize, weight: .semibold)).foregroundStyle(tint.opacity(0.4))
        case .number(let n):
            Text("\(n).").font(.system(size: baseSize, weight: .semibold)).foregroundStyle(tint.opacity(0.4))
        case .task(let checked):
            Image(systemName: checked ? "checkmark.square" : "square")
                .font(.system(size: baseSize)).foregroundStyle(tint.opacity(0.4))
        }
    }

    @ViewBuilder private func codeBlock(language: String?, code: String, from start: Int = 0) -> some View {
        if codeTools, language?.lowercased() == "mermaid" {
            // Drawn on the Mac when Luna reads it, and only once finished; else the code, saying why.
            if !streaming, let diagram = MermaidCache.shared.diagram(code) {
                MermaidView(diagram: diagram, size: baseSize)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    CodeBlockCard(fence: CodeFence.parse(language), code: code, text: lit(SyntaxText.attributed(block: code, language: .named(language)), from: start), size: baseSize - 1)
                    if !streaming {
                        Label(MermaidFlow.unsupported, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
        } else if codeTools {
            let folder = runIn
            let command = folder != nil && !streaming && MarkdownHooks.terminalOffers(language)
                ? MarkdownHooks.terminalCommand(code, language) : nil
            CodeBlockCard(fence: CodeFence.parse(language), code: code, text: lit(SyntaxText.attributed(block: code, language: .named(language)), from: start), size: baseSize - 1,
                          run: command.flatMap { c in folder.map { f in { MarkdownHooks.runInTerminal(c, f) } } })
        } else {
            plainCodeBlock(language: language, code: code, from: start)
        }
    }

    private func plainCodeBlock(language: String?, code: String, from start: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let language {
                Text(language.uppercased())
                    .font(.system(size: baseSize - 3, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(tint.opacity(0.3))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(lit(AttributedString(code), from: start))
                    .font(.system(size: baseSize - 1, design: .monospaced))
                    .foregroundStyle(tint.opacity(0.8))
                    .textSelection(.enabled)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
            }
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(codeFill ?? Color.black.opacity(0.28))
            )
        }
    }
}

/// A code block in the window (Labs: Session tools), as the thread study draws it: a raised card,
/// its header naming the language and the file and line, Wrap and Copy.
public struct CodeBlockCard: View {
    public let fence: CodeFence
    public let code: String
    /// The code as drawn, find's matches lit.
    public let text: AttributedString
    public let size: CGFloat
    /// Run in terminal (Labs: Session tools): types the command into your terminal; ↩ is yours. Nil hides it.
    public var run: (() -> Void)? = nil

    public init(fence: CodeFence, code: String, text: AttributedString, size: CGFloat, run: (() -> Void)? = nil) {
        self.fence = fence
        self.code = code
        self.text = text
        self.size = size
        self.run = run
    }
    @State private var wrap = false
    @State private var copied = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(fence.header).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if let run {
                    button("Run in terminal", "apple.terminal", help: "Types the command into your terminal in the session's folder; you press ↩ there", action: run)
                }
                button(wrap ? "Unwrap" : "Wrap", "arrow.turn.down.left", help: "Wrap long lines") { wrap.toggle() }
                button(copied ? "Copied" : "Copy", copied ? "checkmark" : "doc.on.doc", help: "Copy the code") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                }
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(height: 30)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1) }
            Group {
                if wrap {
                    body(of: text).fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) { body(of: text) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(WindowChrome.raised, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func body(of text: AttributedString) -> some View {
        Text(text).font(.system(size: size, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
    }

    private func button(_ title: String, _ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 11.5))
                .padding(.horizontal, 7).frame(height: 22).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A GitHub-style table as a grid (Labs: Session tools): the header over a
/// rule, a hairline under each row; it scrolls sideways rather than wrapping.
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
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(grid.header.enumerated()), id: \.offset) { _, cell in
                        Text(inline(cell)).font(.system(size: size - 1, weight: .semibold)).foregroundStyle(tint.opacity(0.7))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                    }
                }
                Rectangle().fill(tint.opacity(0.12)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                ForEach(Array(grid.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(inline(cell)).font(.system(size: size - 1)).foregroundStyle(tint.opacity(0.8))
                                .textSelection(.enabled)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                        }
                    }
                    Rectangle().fill(tint.opacity(0.05)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }
}
