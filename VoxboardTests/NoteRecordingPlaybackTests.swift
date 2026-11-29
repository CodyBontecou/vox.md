import UIKit
import XCTest
@testable import Voxboard

/// #206: a note's recording is no longer a player box at the bottom of the
/// note. Its embed line stays plain Markdown in both views, and the capture
/// bar's Play replays it.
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

    func testFormattedViewDrawsNoPlayerBoxForARecording() throws {
        let textView = makeTextView(note)
        XCTAssertTrue(richCards(in: textView).isEmpty, "the recording must not get a player box")
        // The embed line is readable text, not hidden under a widget.
        XCTAssertGreaterThan(try embedFontSize(textView, note), 5)
    }

    func testRawViewShowsTheRecordingEmbedAsPlainMarkdown() throws {
        let textView = makeTextView(note, raw: true)
        XCTAssertTrue(richCards(in: textView).isEmpty)
        XCTAssertEqual(textView.text, note)
        XCTAssertGreaterThan(try embedFontSize(textView, note), 5)
    }

    func testRecordingTargetsAreAudioAndVideoEmbedsInNoteOrder() {
        let text = "![[first.m4a]]\n![](photo.jpg)\ntext ![[inline.m4a]] here\n![[take.mp4]]\n![[last.wav]]"
        XCTAssertEqual(
            NoteRecordingPlayer.recordingTargets(in: text).map(\.target),
            ["first.m4a", "take.mp4", "last.wav"]
        )
        XCTAssertTrue(NoteRecordingPlayer.noteHasRecording(text))
        XCTAssertFalse(NoteRecordingPlayer.noteHasRecording("# Plain\n![](photo.jpg)"))
        XCTAssertFalse(NoteRecordingPlayer.noteHasRecording(""))
    }

    func testRecordingURLsSkipMissingFilesAndVideosWithPictures() {
        let text = "![[a.m4a]]\n![[missing.m4a]]\n![[spatial.mp4]]\n![[movie.mov]]"
        let urls = NoteRecordingPlayer.recordingURLs(
            in: text,
            resolve: { $0 == "missing.m4a" ? nil : URL(fileURLWithPath: "/vault/\($0)") },
            isAudioOnly: { $0.lastPathComponent == "spatial.mp4" }
        )
        XCTAssertEqual(urls.map(\.lastPathComponent), ["a.m4a", "spatial.mp4"])
    }

    func testPlayShowsOnlyForAnOpenNoteWithARecording() {
        func shows(
            liveNotes: Bool = true, open: Bool = true, text: String? = nil,
            recording: Bool = false, typing: Bool = false
        ) -> Bool {
            QuickCaptureView.showsNoteRecordingControl(
                liveNotesEnabled: liveNotes,
                hasOpenNote: open,
                noteText: text ?? note,
                isRecording: recording,
                isTyping: typing
            )
        }
        XCTAssertTrue(shows())
        XCTAssertFalse(shows(open: false), "a new, unsaved note has nothing to replay")
        XCTAssertFalse(shows(text: "# No recording"))
        XCTAssertFalse(shows(liveNotes: false))
        XCTAssertFalse(shows(recording: true))
        XCTAssertFalse(shows(typing: true))
    }

    func testPlayWithNothingToPlayReportsFailure() {
        let player = NoteRecordingPlayer()
        XCTAssertFalse(player.toggle(urls: []))
        XCTAssertFalse(player.isPlaying)
    }
}
