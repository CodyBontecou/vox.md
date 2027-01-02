import AVFoundation
import UIKit
import XCTest
@testable import Voxboard

/// #385: the formatted view draws a note's recording as an audio card in
/// place of its embed line; the raw view keeps plain Markdown (#206). The
/// capture bar's Play also replays it.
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

    func testRecordingTargetsAreAudioAndVideoEmbedsInNoteOrder() {
        let text = "![[first.m4a]]\n![](photo.jpg)\ntext ![[inline.m4a]] here\n![[take.mp4]]\n![[last.wav]]"
        XCTAssertEqual(
            NoteRecordingPlayer.recordingTargets(in: text).map(\.target),
            ["first.m4a", "take.mp4", "last.wav"]
        )
    }

    func testPlayNeedsTheRecordingFileAndAudioOnlyVideos() {
        func embed(_ line: String) -> MarkdownRichBlocks.Embed {
            MarkdownRichBlocks.embeds(in: line as NSString)[0]
        }
        let file = URL(fileURLWithPath: "/vault/clip")
        // A recording whose file is missing (or not copied in yet) is unknown.
        XCTAssertNil(NoteRecordingPlayer.isRecording(embed("![[a.m4a]]"), url: nil) { _ in
            XCTFail("no file to inspect"); return nil
        })
        // Audio that resolves is a recording without inspecting the file.
        XCTAssertEqual(NoteRecordingPlayer.isRecording(embed("![[a.m4a]]"), url: file) { _ in
            XCTFail("audio needs no track check"); return nil
        }, true)
        // An ordinary video is not; a Spatial Audio take (no video track) is.
        XCTAssertEqual(NoteRecordingPlayer.isRecording(embed("![[movie.mp4]]"), url: file) { _ in false }, false)
        XCTAssertEqual(NoteRecordingPlayer.isRecording(embed("![[take.mp4]]"), url: file) { _ in true }, true)
        XCTAssertNil(NoteRecordingPlayer.isRecording(embed("![[take.mp4]]"), url: file) { _ in nil })
    }

    func testNoteHasRecordingCombinesItsEmbeds() {
        func has(_ text: String, _ answers: [String: Bool?]) -> Bool? {
            NoteRecordingPlayer.noteHasRecording(text) { answers[$0.target] ?? nil }
        }
        XCTAssertEqual(has("![[missing.m4a]]\n![[ok.m4a]]", ["missing.m4a": nil, "ok.m4a": true]), true)
        // Only a missing file: no Play (yet).
        XCTAssertNil(has("![[missing.m4a]]", ["missing.m4a": nil]))
        XCTAssertEqual(has("![[movie.mp4]]", ["movie.mp4": false]), false)
        XCTAssertEqual(has("# Plain\n![](photo.jpg)", [:]), false)
        XCTAssertEqual(has("", [:]), false)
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
            liveNotes: Bool = true, open: Bool = true, hasRecording: Bool = true,
            session: Bool = false, recording: Bool = false
        ) -> Bool {
            QuickCaptureView.showsNoteRecordingControl(
                liveNotesEnabled: liveNotes,
                hasOpenNote: open,
                noteHasRecording: hasRecording,
                isPlayingOrPaused: session,
                isRecording: recording
            )
        }
        XCTAssertTrue(shows())
        XCTAssertFalse(shows(open: false), "a new, unsaved note has nothing to replay")
        XCTAssertFalse(shows(hasRecording: false))
        XCTAssertFalse(shows(liveNotes: false))
        XCTAssertFalse(shows(recording: true))
        // Playing or paused, it stays even if the embed line was edited away.
        XCTAssertTrue(shows(hasRecording: false, session: true))
    }

    func testAnUnplayableRecordingStopsPlaybackAndReportsIt() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("corrupt-\(UUID().uuidString).m4a")
        try Data("not audio".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }

        let player = NoteRecordingPlayer()
        let failed = expectation(description: "failure reported")
        player.onFailure = { failed.fulfill() }
        XCTAssertTrue(player.play([url]))
        wait(for: [failed], timeout: 10)
        XCTAssertFalse(player.isPlaying, "the button must not stay on Pause")
        XCTAssertTrue(player.queuedURLs.isEmpty)
    }

    func testPauseKeepsThePositionAndResumeContinues() throws {
        let url = try makeTone(seconds: 30)
        let player = NoteRecordingPlayer()
        XCTAssertTrue(player.play([url]))
        XCTAssertTrue(player.toggle(urls: []), "Pause")
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(player.hasSession, "paused, not stopped")
        // Seek instead of playing up to a position: a CI host's audio output
        // can take longer than any sensible timeout to start (#677).
        player.seek(to: 1)
        try waitUntil(timeout: 20) { player.currentTime >= 1 }
        // Resume continues from there; it does not ask for the files again.
        XCTAssertTrue(player.toggle(urls: { XCTFail("resume must not restart"); return [] }()))
        XCTAssertTrue(player.isPlaying)
        XCTAssertGreaterThanOrEqual(player.currentTime, 1)
        // Pausing during playback keeps the position too.
        XCTAssertTrue(player.toggle(urls: []), "Pause")
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(player.hasSession, "paused, not stopped")
        XCTAssertGreaterThanOrEqual(player.currentTime, 1)
        player.stop()
    }

    func testALateFailureFromAnEarlierQueueDoesNotStopNewPlayback() throws {
        let url = try makeTone(seconds: 3)
        let player = NoteRecordingPlayer()
        var failures = 0
        player.onFailure = { failures += 1 }
        XCTAssertTrue(player.play([url]))
        let earlier = player.currentGeneration
        XCTAssertTrue(player.play([url]))
        player.fail(generation: earlier)
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(failures, 0)
        player.fail(generation: player.currentGeneration)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(failures, 1)
    }

    private func makeTone(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tone-\(UUID().uuidString).wav")
        let rate = 44_100.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for frame in 0..<Int(buffer.frameLength) {
            samples[frame] = Float(0.1 * sin(2 * Double.pi * 440 * Double(frame) / rate))
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private struct TimedOut: Error {}

    /// Throws on timeout so the test stops there instead of piling up
    /// follow-on failures that hide the real cause.
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("timed out")
                throw TimedOut()
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func testPlayWithNothingToPlayReportsFailure() {
        let player = NoteRecordingPlayer()
        XCTAssertFalse(player.toggle(urls: []))
        XCTAssertFalse(player.isPlaying)
    }

    func testAudioCardShowsTheFileNameOrANotFoundState() {
        let card = MarkdownAudioEmbedView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
        card.configure(target: "attachments/Gone memo.m4a", url: nil)
        let missing = card.findLabel("markdown_audio_embed_title_missing")
        XCTAssertTrue(missing?.text?.contains("Gone memo.m4a") ?? false)
        XCTAssertFalse(card.findButton().isEnabled)
    }

    func testAudioCardPlayPostsWillPlayAndPausesWhenAnotherPlayerStarts() throws {
        let url = try makeTone(seconds: 3)
        let card = MarkdownAudioEmbedView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
        card.configure(target: url.lastPathComponent, url: url)
        let button = card.findButton()
        XCTAssertEqual(button.accessibilityLabel, "Play \(url.lastPathComponent)")

        var posted: AnyObject?
        let token = NotificationCenter.default.addObserver(forName: .voxNoteAudioWillPlay, object: nil, queue: .main) { posted = $0.object as AnyObject? }
        defer { NotificationCenter.default.removeObserver(token) }
        button.sendActions(for: .touchUpInside)
        XCTAssertTrue(posted === card, "starting the card tells the others to pause")
        XCTAssertEqual(button.accessibilityLabel, "Pause \(url.lastPathComponent)")

        // The card ignores its own notification, and pauses for another player's (the bar's Play).
        NotificationCenter.default.post(name: .voxNoteAudioWillPlay, object: card)
        XCTAssertEqual(button.accessibilityLabel, "Pause \(url.lastPathComponent)")
        NotificationCenter.default.post(name: .voxNoteAudioWillPlay, object: NoteRecordingPlayer())
        XCTAssertEqual(button.accessibilityLabel, "Play \(url.lastPathComponent)")
    }

    func testDraggingTheAudioCardScrubberSeeksAndTheTimeFollows() throws {
        let url = try makeTone(seconds: 4)
        let card = MarkdownAudioEmbedView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
        card.configure(target: url.lastPathComponent, url: url)
        let slider = try XCTUnwrap(card.findSlider())
        let time = try XCTUnwrap(card.findLabel("markdown_audio_embed_time"))
        // Paused, the card still shows the file's length once it loads.
        try waitUntil(timeout: 10) { time.text == "0:00 / 0:04" }

        slider.value = 0.5
        slider.sendActions(for: .touchDown)
        slider.sendActions(for: .valueChanged)
        XCTAssertEqual(time.text, "0:02 / 0:04", "the label follows the drag")
        slider.sendActions(for: .touchUpInside)
        // The seek lands and the label settles on the new position, still paused.
        try waitUntil(timeout: 10) { time.text == "0:02 / 0:04" && slider.value > 0.4 }
        XCTAssertEqual(card.findButton().accessibilityLabel, "Play \(url.lastPathComponent)")
    }

    func testTappingTheAudioCardTitleRevealsTheMarkdownSource() throws {
        let card = MarkdownAudioEmbedView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
        card.configure(target: "Voice memo.wav", url: nil)
        var revealed = 0
        card.onReveal = { revealed += 1 }
        let title = try XCTUnwrap(card.findLabel("markdown_audio_embed_title_missing"))
        XCTAssertTrue(title.isUserInteractionEnabled)
        XCTAssertTrue(title.gestureRecognizers?.contains { $0 is UITapGestureRecognizer } ?? false)
        // The tap recognizer's action is the card's private `reveal`.
        _ = card.perform(NSSelectorFromString("reveal"))
        XCTAssertEqual(revealed, 1)
    }

    func testStartingAnotherPlayerPostsTheStopNotification() {
        let posted = expectation(description: "will play")
        let token = NotificationCenter.default.addObserver(forName: .voxNoteAudioWillPlay, object: nil, queue: .main) { _ in posted.fulfill() }
        defer { NotificationCenter.default.removeObserver(token) }
        NotificationCenter.default.post(name: .voxNoteAudioWillPlay, object: nil)
        wait(for: [posted], timeout: 1)
    }
}

private extension UIView {
    func findLabel(_ id: String) -> UILabel? {
        if let l = self as? UILabel, l.accessibilityIdentifier == id { return l }
        return subviews.lazy.compactMap { $0.findLabel(id) }.first
    }
    func findSlider() -> UISlider? {
        (self as? UISlider) ?? subviews.lazy.compactMap { $0.findSlider() }.first
    }
    func findButton() -> UIButton {
        (self as? UIButton) ?? subviews.lazy.compactMap { $0.findButton() as UIButton? }.first!
    }
}
