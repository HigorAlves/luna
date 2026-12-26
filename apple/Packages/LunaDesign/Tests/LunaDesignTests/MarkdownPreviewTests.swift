import Testing
import Foundation
@testable import LunaDesign

/// The one-to-three-line previews: inline styles stay, block syntax goes.
struct MarkdownPreviewTests {
    private func words(_ markdown: String, limit: Int? = nil) -> String {
        String(MarkdownPreview.plain(markdown, limit: limit).characters)
    }

    @Test func headingsAndMarksLoseTheirSyntax() {
        #expect(words("## The plan\n\nDo it.") == "The plan Do it.")
        #expect(words("> a quote\n> over two lines") == "a quote over two lines")
    }

    @Test func listItemsLoseTheirMarkers() {
        #expect(words("- one\n  - two\n1. three") == "one two three")
        #expect(words("- [x] done\n- [ ] open") == "done open")
    }

    @Test func fencesAndTablePipesAreDropped() {
        #expect(words("before\n```swift\nlet x = 1\n```\nafter") == "before let x = 1 after")
        #expect(words("| a | b |\n|---|---|\n| 1 | 2 |") == "a b 1 2")
    }

    @Test func calloutsKeepTheirBody() {
        #expect(words("> [!NOTE]\n> Mind it.") == "Mind it.")
    }

    @Test func inlineStylesStay() {
        let text = MarkdownPreview.plain("Use `code` and **bold**", limit: nil)
        #expect(String(text.characters) == "Use code and bold")
        #expect(text.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
        #expect(text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    }

    @Test func aLimitCutsAtAWordWithAnEllipsis() {
        #expect(words("one two three four", limit: 9) == "one two…")
        #expect(words("short", limit: 20) == "short")
    }

    @Test func emptyInputIsEmpty() {
        #expect(words("").isEmpty)
        #expect(words("---").isEmpty)
    }
}
