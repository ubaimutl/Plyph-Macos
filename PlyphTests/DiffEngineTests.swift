import XCTest
@testable import Plyph

final class DiffEngineTests: XCTestCase {
    func testTokenizePreservesWordsWhitespaceAndPunctuation() {
        let tokens = DiffEngine.tokenize("Hello, world!  foo_bar123")
        XCTAssertEqual(tokens, ["Hello", ",", " ", "world", "!", "  ", "foo_bar123"])
    }

    func testIdenticalTextProducesSingleEqualPart() {
        let parts = DiffEngine.diffText(original: "Same text", result: "Same text")
        XCTAssertEqual(parts, [DiffPart(.equal, "Same text")])
    }

    func testWordReplacementDetectsRemovedAndAddedTokens() {
        let parts = DiffEngine.diffText(
            original: "The quick brown fox.",
            result: "The fast brown fox.")
        XCTAssertEqual(parts, [
            DiffPart(.equal, "The "),
            DiffPart(.removed, "quick"),
            DiffPart(.added, "fast"),
            DiffPart(.equal, " brown fox."),
        ])
    }

    func testAdditionsAndRemovalsAtEdges() {
        let parts = DiffEngine.diffText(
            original: "Hello world",
            result: "Hi world!")
        XCTAssertTrue(parts.contains(DiffPart(.removed, "Hello")))
        XCTAssertTrue(parts.contains(DiffPart(.added, "Hi")))
        XCTAssertTrue(parts.contains(DiffPart(.added, "!")))
    }

    func testEmptyInputsHandledCleanly() {
        XCTAssertEqual(DiffEngine.diffText(original: "", result: ""), [])
        XCTAssertEqual(DiffEngine.diffText(original: "", result: "Added"), [DiffPart(.added, "Added")])
        XCTAssertEqual(DiffEngine.diffText(original: "Removed", result: ""), [DiffPart(.removed, "Removed")])
    }
}
