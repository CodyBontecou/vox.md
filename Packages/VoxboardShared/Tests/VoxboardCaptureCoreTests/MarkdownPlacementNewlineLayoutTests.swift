import XCTest
@testable import VoxboardCaptureCore

/// Exact newline layout for append and prepend of a typed entry (#365).
/// Prose and the existing body are separate paragraphs in both directions;
/// the boundary after front matter belongs to the user's file and is kept.
final class MarkdownPlacementNewlineLayoutTests: XCTestCase {
    private let requestID = UUID(uuidString: "36536536-5365-3653-6536-536536536536")!

    // MARK: Empty file

    func test_emptyFile_prependWritesOnlyTheEntry() throws {
        XCTAssertEqual(try edit("", "Typed", .prepend), "Typed")
    }

    func test_emptyFile_appendWritesOnlyTheEntry() throws {
        XCTAssertEqual(try edit("", "Typed", .append), "Typed")
    }

    // MARK: File with content

    func test_content_prependSeparatesParagraphsWithOneBlankLine() throws {
        XCTAssertEqual(try edit("Older line\n", "Typed", .prepend), "Typed\n\nOlder line")
    }

    func test_content_appendSeparatesParagraphsWithOneBlankLine() throws {
        XCTAssertEqual(try edit("Older line\n", "Typed", .append), "Older line\n\nTyped")
    }

    func test_listContent_prependStacksTightly() throws {
        XCTAssertEqual(try edit("- Older\n", "- Typed", .prepend), "- Typed\n- Older")
    }

    func test_listContent_appendStacksTightly() throws {
        XCTAssertEqual(try edit("- Older\n", "- Typed", .append), "- Older\n- Typed")
    }

    // MARK: File with front matter, no blank line after it

    func test_tightFrontmatter_prependAddsNoBlankLineBeforeEntry() throws {
        XCTAssertEqual(
            try edit("---\ntags: journal\n---\nOlder line\n", "Typed", .prepend),
            "---\ntags: journal\n---\nTyped\n\nOlder line"
        )
    }

    func test_tightFrontmatter_appendKeepsFrontmatterBoundary() throws {
        XCTAssertEqual(
            try edit("---\ntags: journal\n---\nOlder line\n", "Typed", .append),
            "---\ntags: journal\n---\nOlder line\n\nTyped"
        )
    }

    func test_tightFrontmatter_listPrependStacksTightly() throws {
        XCTAssertEqual(
            try edit("---\ntags: journal\n---\n- Older\n", "- Typed", .prepend),
            "---\ntags: journal\n---\n- Typed\n- Older"
        )
    }

    // MARK: File with front matter and a blank line after it

    func test_looseFrontmatter_prependKeepsTheBlankLine() throws {
        XCTAssertEqual(
            try edit("---\ntags: journal\n---\n\nOlder line\n", "Typed", .prepend),
            "---\ntags: journal\n---\n\nTyped\n\nOlder line"
        )
    }

    func test_looseFrontmatter_appendKeepsTheBlankLine() throws {
        XCTAssertEqual(
            try edit("---\ntags: journal\n---\n\nOlder line\n", "Typed", .append),
            "---\ntags: journal\n---\n\nOlder line\n\nTyped"
        )
    }

    // MARK: Helpers

    private func edit(_ document: String, _ entry: String, _ placement: CapturePlacement) throws -> String {
        try MarkdownDocumentEditor().applying(
            MarkdownCaptureMutation(requestID: requestID, entry: entry, placement: placement),
            to: document
        )
    }
}
