import XCTest
@testable import Plyph

final class MarkdownParserTests: XCTestCase {
    func testInlineEmphasisAndCodeSpans() {
        let spans = MarkdownParser.parseToSpans("Hello **bold** and *italic* and `code` and ~~old~~")
        XCTAssertTrue(spans.contains(MarkdownSpan("bold", bold: true)))
        XCTAssertTrue(spans.contains(MarkdownSpan("italic", italic: true)))
        XCTAssertTrue(spans.contains(MarkdownSpan("code", monospace: true)))
        XCTAssertTrue(spans.contains(MarkdownSpan("old", strikethrough: true)))
    }

    func testHeadingsBulletsBlockquotesAndFencedCode() {
        let md = """
        # Heading
        - First item
        > Quoted line
        ```swift
        let x = 1
        ```
        """
        let spans = MarkdownParser.parseToSpans(md)
        XCTAssertTrue(spans.contains(MarkdownSpan("Heading", bold: true, headingLevel: 1)))
        XCTAssertTrue(spans.contains { $0.text.contains("• First item") })
        XCTAssertTrue(spans.contains { $0.text.contains("│ Quoted line") })
        XCTAssertTrue(spans.contains(MarkdownSpan("let x = 1", monospace: true)))
    }

    func testLinksRenderLabelAndTarget() {
        let spans = MarkdownParser.parseToSpans("See [Plyph](https://example.com)")
        let combined = spans.map(\.text).joined()
        XCTAssertEqual(combined, "See Plyph (https://example.com)")
    }

    func testUnderscoresInsideIdentifiersAreNotItalicized() {
        let spans = MarkdownParser.parseToSpans("snake_case_identifier")
        XCTAssertEqual(spans, [MarkdownSpan("snake_case_identifier")])
    }

    func testRawMarkdownPreferenceRules() {
        XCTAssertFalse(MarkdownParser.shouldPreferRawMarkdown(
            userInstruction: "Explain this vm_stat output",
            actionPrompt: nil,
            sourceText: "Pages free: 36190.\nPages active: 1230594."))
        XCTAssertTrue(MarkdownParser.shouldPreferRawMarkdown(
            userInstruction: "Format this as Markdown",
            actionPrompt: nil,
            sourceText: "Pages free: 36190."))
        XCTAssertTrue(MarkdownParser.shouldPreferRawMarkdown(
            userInstruction: "Rewrite more clearly",
            actionPrompt: nil,
            sourceText: "# Memory\n- **Pages free:** 36190"))
        XCTAssertTrue(MarkdownParser.containsMarkdownFormatting(
            "**1. Basic system size**\n- **Pages free:** 141 MB (`vm.swapusage`)"))
        XCTAssertFalse(MarkdownParser.containsMarkdownFormatting("Just a normal plain sentence."))
    }
}
