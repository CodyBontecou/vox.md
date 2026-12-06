import UIKit
import XCTest
@testable import Voxboard

/// #385: the formatted view draws a note's recording as a compact audio
/// card in place of its embed line; the raw view keeps plain Markdown.
@MainActor
final class NoteRecordingPlaybackTests: XCTestCase {
    private let note = "# Voice memo\n\nCall the venue about Friday.\n\n![[Voice memo.m4a]]\n"

    private func makeTextView(_ text: String, raw: Bool = false) -> MarkdownComposerUITextView {
        let textView = MarkdownComposerUITextView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        textView.font = MarkdownComposerStyler.baseFont
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 20, bottom: 24, right: 20)
        textView.resolveEmbedURL = { URL(fileURLWithPath: "/tmp/\($0)") }
        textView.text = text
        textView.showsRawMarkdown = raw
        textView.restyleMarkdown()
        textView.setNeedsLayout()
        textView.layoutIfNeeded()
        return textView
    }

    private func richCards(in textView: UITextView) -> [UIView] {
        textView.subviews.filter { $0 is MarkdownRichCardView }
    }

    private func embedFontSize(_ textView: UITextView, _ text: String) throws -> CGFloat {
        let range = (text as NSString).range(of: "![[Voice memo.m4a]]")
        XCTAssertNotEqual(range.location, NSNotFound)
        let font = try XCTUnwrap(textView.textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
        return font.pointSize
    }

    func testFormattedViewDrawsAnAudioCardForARecording() throws {
        let textView = makeTextView(note)
        let cards = richCards(in: textView)
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.first is MarkdownAudioEmbedView)
        // The embed line is hidden under the card.
        XCTAssertLessThan(try embedFontSize(textView, note), 5)
    }

    func testRawViewShowsTheRecordingEmbedAsPlainMarkdown() throws {
        let textView = makeTextView(note, raw: true)
        XCTAssertTrue(richCards(in: textView).isEmpty)
        XCTAssertEqual(textView.text, note)
        XCTAssertGreaterThan(try embedFontSize(textView, note), 5)
    }
}
