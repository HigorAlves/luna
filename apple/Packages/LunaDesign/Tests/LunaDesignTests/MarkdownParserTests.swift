import Testing
import Foundation
@testable import LunaDesign

/// The block parser. Everything Claude writes goes through this, so a wrong
/// rule does not error — it quietly renders structure as punctuation.
struct MarkdownParserTests {

    private func bullet(_ text: String, _ level: Int = 0) -> MarkdownListItem { .init(.bullet, level: level, text: text) }
    private func number(_ n: Int, _ text: String, _ level: Int = 0) -> MarkdownListItem { .init(.number(n), level: level, text: text) }

    // MARK: - Code

    @Test func fencedCodeIsOneBlockWithItsLanguage() {
        let blocks = MarkdownParser.parse("""
        before
        ```swift
        let x = 1
        let y = 2
        ```
        after
        """)
        #expect(blocks.count == 3)
        #expect(blocks[1] == .code(language: "swift", code: "let x = 1\nlet y = 2"))
    }

    @Test func codeWithoutALanguageStillParses() {
        let blocks = MarkdownParser.parse("```\nplain\n```")
        #expect(blocks == [.code(language: nil, code: "plain")])
    }

    /// A truncated reply can end mid-fence; the rest must not become prose.
    @Test func anUnterminatedFenceRunsToTheEnd() {
        let blocks = MarkdownParser.parse("```swift\nlet x = 1\nlet y = 2")
        #expect(blocks == [.code(language: "swift", code: "let x = 1\nlet y = 2")])
    }

    @Test func markdownInsideCodeIsNotInterpreted() {
        let blocks = MarkdownParser.parse("```\n# not a heading\n- not a bullet\n```")
        #expect(blocks == [.code(language: nil, code: "# not a heading\n- not a bullet")])
    }

    @Test func blankLinesInsideCodeAreKept() {
        let blocks = MarkdownParser.parse("```\na\n\nb\n```")
        #expect(blocks == [.code(language: nil, code: "a\n\nb")])
    }

    // MARK: - Headings

    @Test func headingsCarryTheirLevel() {
        #expect(MarkdownParser.parse("# One") == [.heading(level: 1, text: "One")])
        #expect(MarkdownParser.parse("### Three") == [.heading(level: 3, text: "Three")])
    }

    @Test func aHashWithoutASpaceIsNotAHeading() {
        #expect(MarkdownParser.parse("#hashtag") == [.paragraph("#hashtag")])
    }

    // MARK: - Lists

    @Test func bulletsGroupIntoOneBlock() {
        let blocks = MarkdownParser.parse("- one\n- two\n- three")
        #expect(blocks == [.list([bullet("one"), bullet("two"), bullet("three")])])
    }

    @Test func allThreeBulletMarkersWork() {
        #expect(MarkdownParser.parse("- a\n* b\n+ c") == [.list([bullet("a"), bullet("b"), bullet("c")])])
    }

    @Test func numberedListsGroupAndKeepOrder() {
        #expect(MarkdownParser.parse("1. first\n2. second") == [.list([number(1, "first"), number(2, "second")])])
        #expect(MarkdownParser.parse("1) a\n2) b") == [.list([number(1, "a"), number(2, "b")])])
    }

    @Test func switchingListStyleStartsANewBlock() {
        let blocks = MarkdownParser.parse("- a\n1. b")
        #expect(blocks == [.list([bullet("a")]), .list([number(1, "b")])])
    }

    /// `*emphasis*` and `---` both start with list-ish characters.
    @Test func emphasisAndRulesAreNotBullets() {
        #expect(MarkdownParser.parse("*emphasised*") == [.paragraph("*emphasised*")])
        #expect(MarkdownParser.parse("---") == [.rule])
    }

    // MARK: - Quotes, rules, tables

    @Test func blockquotesAreRecognised() {
        #expect(MarkdownParser.parse("> quoted") == [.quote("quoted")])
    }

    @Test func tableRowsStayTogetherAndVerbatim() {
        let md = "| a | b |\n|---|---|\n| 1 | 2 |"
        #expect(MarkdownParser.parse(md) == [.table(["| a | b |", "|---|---|", "| 1 | 2 |"])])
    }

    /// Prose often contains a pipe; a table row has one at both ends.
    @Test func proseContainingAPipeIsNotATable() {
        #expect(MarkdownParser.parse("run a | b to pipe") == [.paragraph("run a | b to pipe")])
    }

    // MARK: - Lists, nested and numbered

    @Test func nestedItemsKeepTheirLevel() {
        let blocks = MarkdownParser.parse("- top\n  - child\n    - grandchild\n  - child two\n- top two")
        #expect(blocks == [.list([bullet("top"), bullet("child", 1), bullet("grandchild", 2),
                                  bullet("child two", 1), bullet("top two")])])
    }

    @Test func aTabIndentsOneLevel() {
        #expect(MarkdownParser.parse("- a\n\t- b") == [.list([bullet("a"), bullet("b", 1)])])
    }

    @Test func anIndentedLineContinuesItsItem() {
        let blocks = MarkdownParser.parse("- first line\n  second line\n- next")
        #expect(blocks == [.list([bullet("first line\nsecond line"), bullet("next")])])
    }

    @Test func taskItemsAreCheckedOrNot() {
        let blocks = MarkdownParser.parse("- [ ] write\n- [x] ship\n- [X] rest\n- plain")
        #expect(blocks == [.list([.init(.task(checked: false), level: 0, text: "write"),
                                  .init(.task(checked: true), level: 0, text: "ship"),
                                  .init(.task(checked: true), level: 0, text: "rest"),
                                  bullet("plain")])])
    }

    @Test func anOrderedListKeepsItsStartNumber() {
        #expect(MarkdownParser.parse("3. c\n4. d") == [.list([number(3, "c"), number(4, "d")])])
    }

    @Test func numbersCountOnAcrossBlankLines() {
        let blocks = MarkdownParser.parse("1. one\n\n2. two\n\n3. three")
        #expect(blocks == [.list([number(1, "one"), number(2, "two"), number(3, "three")])])
    }

    @Test func aBlankLineThenProseEndsTheList() {
        let blocks = MarkdownParser.parse("- a\n\nafter")
        #expect(blocks == [.list([bullet("a")]), .paragraph("after")])
    }

    @Test func numbersNestUnderBullets() {
        let blocks = MarkdownParser.parse("- a\n  1. x\n  2. y")
        #expect(blocks == [.list([bullet("a"), number(1, "x", 1), number(2, "y", 1)])])
    }

    // MARK: - Quotes and callouts

    @Test func consecutiveQuoteLinesAreOneQuote() {
        #expect(MarkdownParser.parse("> one\n> two\n>\n> three") == [.quote("one\ntwo\n\nthree")])
    }

    @Test func aBlankLineSplitsQuotes() {
        #expect(MarkdownParser.parse("> a\n\n> b") == [.quote("a"), .quote("b")])
    }

    @Test func calloutsCarryTheirKindAndBody() {
        #expect(MarkdownParser.parse("> [!NOTE]\n> Mind the gap.\n> Twice.") == [.callout(kind: .note, body: "Mind the gap.\nTwice.")])
        for (word, kind) in [("TIP", MarkdownCallout.tip), ("IMPORTANT", .important), ("WARNING", .warning), ("CAUTION", .caution)] {
            #expect(MarkdownParser.parse("> [!\(word)]\n> x") == [.callout(kind: kind, body: "x")], "\(word)")
        }
    }

    @Test func anUnknownMarkerStaysAQuote() {
        #expect(MarkdownParser.parse("> [!WHATEVER]\n> x") == [.quote("[!WHATEVER]\nx")])
    }

    // MARK: - Fences, rules, headings, ids

    @Test func tildeFencesAreCode() {
        #expect(MarkdownParser.parse("~~~sh\nls\n```\n~~~") == [.code(language: "sh", code: "ls\n```")])
    }

    @Test func aTildeFenceIsNotClosedByBackticks() {
        #expect(MarkdownParser.parse("```\na\n~~~\nb\n```") == [.code(language: nil, code: "a\n~~~\nb")])
    }

    @Test func widerRulesAreRules() {
        for rule in ["----", "***", "* * *", "- - -", "___", "_ _ _ _"] {
            #expect(MarkdownParser.parse(rule) == [.rule], "\(rule)")
        }
        #expect(MarkdownParser.parse("- -") == [.list([bullet("-")])], "two marks are not a rule")
    }

    @Test func closingHashesAreTrimmed() {
        #expect(MarkdownParser.parse("## Title ##") == [.heading(level: 2, text: "Title")])
        #expect(MarkdownParser.parse("# C#") == [.heading(level: 1, text: "C#")])
    }

    @Test func blockIdsAreUniqueEvenForEqualBlocks() {
        let blocks = MarkdownParser.parse("---\n\nsame\n\n---\n\nsame")
        let ids = blocks.enumerated().map { $0.element.id(at: $0.offset) }
        #expect(blocks.count == 4)
        #expect(Set(ids).count == 4)
    }

    // MARK: - Paragraphs

    @Test func blankLinesSeparateParagraphs() {
        let blocks = MarkdownParser.parse("first para\n\nsecond para")
        #expect(blocks == [.paragraph("first para"), .paragraph("second para")])
    }

    @Test func softWrappedLinesStayInOneParagraph() {
        #expect(MarkdownParser.parse("one\ntwo") == [.paragraph("one\ntwo")])
    }

    @Test func emptyInputProducesNothing() {
        #expect(MarkdownParser.parse("").isEmpty)
        #expect(MarkdownParser.parse("\n\n  \n").isEmpty)
    }

    // MARK: - Inline

    @Test func inlineMarkupIsStrippedFromTheRenderedText() {
        let bold = MarkdownParser.inline("a **bold** word")
        #expect(String(bold.characters) == "a bold word", "markers must not survive as punctuation")

        let code = MarkdownParser.inline("use `let x` here")
        #expect(String(code.characters) == "use let x here")
    }

    @Test func inlineKeepsSoftLineBreaks() {
        let s = MarkdownParser.inline("line one\nline two")
        #expect(String(s.characters).contains("\n"), "the full parser would collapse this")
    }

    @Test func inlineFallsBackRatherThanLosingText() {
        let weird = "unclosed **bold and a [link"
        #expect(!String(MarkdownParser.inline(weird).characters).isEmpty)
    }

    // MARK: - A real reply

    @Test func aTypicalReplyParsesIntoTheRightShape() {
        let blocks = MarkdownParser.parse("""
        ## The fix

        Two things changed:

        - the container now fills
        - markdown renders

        ```swift
        let isTall = true
        ```

        > worth knowing
        """)
        // heading, paragraph, bullets, code, quote — blank lines separate, they
        // do not themselves become blocks.
        #expect(blocks.count == 5)
        #expect(blocks[0] == .heading(level: 2, text: "The fix"))
        #expect(blocks[1] == .paragraph("Two things changed:"))
        #expect(blocks[2] == .list([bullet("the container now fills"), bullet("markdown renders")]))
        #expect(blocks[3] == .code(language: "swift", code: "let isTall = true"))
        #expect(blocks[4] == .quote("worth knowing"))
    }
}

/// GitHub-style tables as a grid (Labs: Session tools, pin 22).
struct MarkdownTableTests {
    @Test func aTableWithItsRuleIsAGrid() throws {
        let rows = ["| Event | Releases | Since |", "|---|:--:|---:|", "| `Stop` | Yes, unless | 0.1.9 |", "| UserPromptSubmit | Yes |"]
        let grid = try #require(MarkdownParser.tableCells(rows))
        #expect(grid.header == ["Event", "Releases", "Since"])
        #expect(grid.rows == [["`Stop`", "Yes, unless", "0.1.9"], ["UserPromptSubmit", "Yes", ""]], "a short row is padded")
    }

    @Test func theAlignmentRowIsKeptPerColumn() throws {
        let grid = try #require(MarkdownParser.tableCells(["| a | b | c | d |", "|---|:--|:-:|--:|", "| 1 | 2 | 3 | 4 |"]))
        #expect(grid.alignments == [.none, .left, .center, .right])
    }

    @Test func aTableNeedsNoOuterPipes() throws {
        let md = "a | b\n:-- | --:\n1 | 2\n\nafter"
        let blocks = MarkdownParser.parse(md)
        #expect(blocks == [.table(["a | b", ":-- | --:", "1 | 2"]), .paragraph("after")])
        let grid = try #require(MarkdownParser.tableCells(["a | b", ":-- | --:", "1 | 2"]))
        #expect(grid.header == ["a", "b"])
        #expect(grid.alignments == [.left, .right])
    }

    @Test func rowsWithoutTheRuleStayAsTheyWere() {
        #expect(MarkdownParser.tableCells(["| a | b |", "| c | d |"]) == nil)
        #expect(MarkdownParser.tableCells(["| a |"]) == nil)
    }
}
