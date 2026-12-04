import XCTest

final class MarkdownBlocksTests: XCTestCase {
    func testTableBetweenParagraphs() {
        let blocks = MarkdownBlocks.parse("Results:\n\n| Model | Size |\n|---|---:|\n| Full | 18 GB |\n| 4-bit | 5 GB |\n\nDone.")
        XCTAssertEqual(blocks, [
            .paragraph("Results:"),
            .table(header: ["Model", "Size"], align: [.none, .right], rows: [["Full", "18 GB"], ["4-bit", "5 GB"]]),
            .paragraph("Done."),
        ])
    }

    func testShortRowsArePaddedAndOuterPipesOptional() {
        XCTAssertEqual(MarkdownBlocks.parse("a | b | c\n:-|:-:|-\n1 | 2"), [
            .table(header: ["a", "b", "c"], align: [.left, .center, .none], rows: [["1", "2", ""]]),
        ])
    }

    func testPipeLineWithoutRuleStaysText() {
        XCTAssertEqual(MarkdownBlocks.parse("a | b\nnot a rule"), [.paragraph("a | b\nnot a rule")])
    }

    func testLists() {
        XCTAssertEqual(MarkdownBlocks.parse("Intro\n- one\n- **two**\n3. three\n4) four\nEnd"), [
            .paragraph("Intro"),
            .list(ordered: false, start: 1, items: ["one", "**two**"]),
            .list(ordered: true, start: 3, items: ["three", "four"]),
            .paragraph("End"),
        ])
    }

    func testEscapedPipes() {
        XCTAssertEqual(MarkdownBlocks.cells("| a \\| b | c |"), ["a | b", "c"])
    }

    func testPlainTextIsOneParagraph() {
        XCTAssertEqual(MarkdownBlocks.parse("a\n\n  b"), [.paragraph("a\n\n  b")])
        XCTAssertFalse(MarkdownBlocks.hasBlocks("just **text**"))
    }
}
