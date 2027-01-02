import AVFoundation
import UIKit
import XCTest
@testable import Voxboard

/// #347: while a note's recording plays, the word being said is highlighted
/// in the note.
@MainActor
final class NoteSpokenWordTimelineTests: XCTestCase {
    private typealias Timeline = NoteSpokenWordTimeline

    private func texts(_ words: [Timeline.Word], in text: String) -> [String] {
        words.map { (text as NSString).substring(with: $0.range) }
    }

    private func embedRange(_ line: String, in text: String) -> NSRange {
        (text as NSString).range(of: line)
    }

    func testWordsSkipFrontmatterHeadingsEmbedsAndMarkdownMarks() {
        let text = """
        ---
        type: capture
        ---
        # 09:23
        Okay, I **think** another - cool idea.
        ![](photo.jpg)
        ![[memo.m4a]]
        """
        let words = Timeline.words(in: text, recordings: [embedRange("![[memo.m4a]]", in: text)])
        XCTAssertEqual(words.count, 1)
        XCTAssertEqual(texts(words[0], in: text), ["Okay", "I", "think", "another", "cool", "idea"])
    }

    func testEachRecordingGetsTheTranscriptAboveIt() {
        let text = "First take words.\n\n![[one.m4a]]\n\nSecond take.\n\n![[two.m4a]]\n\nTyped later."
        let words = Timeline.words(in: text, recordings: [
            embedRange("![[one.m4a]]", in: text),
            embedRange("![[two.m4a]]", in: text),
        ])
        XCTAssertEqual(words.map { texts($0, in: text) }, [["First", "take", "words"], ["Second", "take"]])
    }

    func testRecordingsAtTheTopGetTheTranscriptBelowThem() {
        let text = "---\ntitle: x\n---\n\n![[one.m4a]]\n\nHello there.\n\n![[two.m4a]]\n\nAnd again."
        let words = Timeline.words(in: text, recordings: [
            embedRange("![[one.m4a]]", in: text),
            embedRange("![[two.m4a]]", in: text),
        ])
        XCTAssertEqual(words.map { texts($0, in: text) }, [["Hello", "there"], ["And", "again"]])
    }

    func testQueuedFilesAreMatchedToTheirEmbedLines() {
        let text = "Alpha.\n![[a.m4a]]\nBeta.\n![[b.m4a]]"
        let a = URL(fileURLWithPath: "/v/a.m4a"), b = URL(fileURLWithPath: "/v/b.m4a")
        let recordings = [
            (url: a, embed: embedRange("![[a.m4a]]", in: text)),
            (url: b, embed: embedRange("![[b.m4a]]", in: text)),
        ]
        let words = Timeline.words(in: text, recordings: recordings, queued: [a, b, URL(fileURLWithPath: "/v/gone.m4a")])
        XCTAssertEqual(words.map { texts($0, in: text) }, [["Alpha"], ["Beta"], []])
    }

    func testTheHighlightMovesThroughTheWordsAsTimePasses() {
        let text = "one two three four"
        let words = Timeline.spokenWords(in: text as NSString, range: NSRange(location: 0, length: 18))
        let at: (Double) -> Int? = { Timeline.wordIndex(at: $0, words: words, activity: nil, duration: 4) }
        XCTAssertEqual(at(0), 0)
        XCTAssertEqual(at(4), 3)
        let indices = stride(from: 0.0, through: 4, by: 0.1).compactMap(at)
        XCTAssertEqual(indices, indices.sorted(), "never moves backwards")
        XCTAssertEqual(Set(indices), [0, 1, 2, 3], "every word gets its turn")
        XCTAssertNil(Timeline.wordIndex(at: 1, words: [], activity: nil, duration: 4))
        XCTAssertNil(Timeline.wordIndex(at: 1, words: words, activity: nil, duration: .nan))
    }

    func testPausesInTheSpeechHoldTheLastWord() {
        // Speech 0–1 s, silence 1–3 s, speech 3–4 s; two equal words.
        let voiced = Array(repeating: true, count: 10) + Array(repeating: false, count: 20) + Array(repeating: true, count: 10)
        let activity = Timeline.SpeechActivity(window: 0.1, voiced: voiced)
        XCTAssertEqual(activity.spokenDuration, 2, accuracy: 0.001)
        XCTAssertEqual(activity.spoken(at: 2), 1, accuracy: 0.001)
        let words = Timeline.spokenWords(in: "aaaa bbbb", range: NSRange(location: 0, length: 9))
        let at: (Double) -> Int? = { Timeline.wordIndex(at: $0, words: words, activity: activity, duration: 4) }
        XCTAssertEqual(at(0.5), 0)
        XCTAssertEqual(at(2.5), 0, "the pause keeps the first word, it does not jump ahead")
        XCTAssertEqual(at(3.5), 1)
    }

    func testSpeechDetectionFindsSilenceAndBridgesShortGaps() {
        let loud: Float = -20, quiet: Float = -60
        let levels = Array(repeating: loud, count: 10) + [quiet, quiet] + Array(repeating: loud, count: 10)
            + Array(repeating: quiet, count: 20)
        let activity = Timeline.SpeechActivity.detect(levels: levels, window: 0.05)
        XCTAssertTrue(activity.voiced[10], "a 0.1 s stop inside speech counts as speech")
        XCTAssertFalse(activity.voiced[30])
        let flat = Timeline.SpeechActivity.detect(levels: Array(repeating: -30, count: 5), window: 0.05)
        XCTAssertEqual(flat.voiced, Array(repeating: true, count: 5))
    }

    func testAnalysingARecordingReadsItsSilence() throws {
        let url = try makeTone(pattern: [true, false, true])
        let activity = try XCTUnwrap(Timeline.SpeechActivity.analyze(url))
        XCTAssertEqual(activity.duration, 3, accuracy: 0.1)
        XCTAssertEqual(activity.spokenDuration, 2, accuracy: 0.3)
    }

    func testPlayerHighlightsTheWordBeingSaidAndClearsOnStop() throws {
        let url = try makeTone(pattern: [true, true])
        let text = "hello world\n![[tone.wav]]"
        let player = NoteRecordingPlayer()
        XCTAssertTrue(player.play([url]))
        player.spokenWords = Timeline.words(
            in: text,
            recordings: [(url: url, embed: embedRange("![[tone.wav]]", in: text))],
            queued: player.queuedURLs
        )
        // Paused and moved by seeking: a CI host's audio output can take longer
        // than any sensible timeout to start (#677).
        player.pause()
        player.seek(to: 0.5)
        try waitUntil { player.spokenWordRange == NSRange(location: 0, length: 5) }
        player.seek(to: 1.5)
        try waitUntil { player.spokenWordRange == NSRange(location: 6, length: 5) }
        XCTAssertNotNil(player.spokenWordRange, "pausing keeps the place")
        player.stop()
        XCTAssertNil(player.spokenWordRange)
    }

    func testEditorDrawsThePillBehindTheSpokenWord() throws {
        let text = "Okay, I think another cool maybe"
        let textView = MarkdownComposerUITextView(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        textView.font = MarkdownComposerStyler.baseFont
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 20, bottom: 24, right: 20)
        textView.text = text
        textView.restyleMarkdown()
        textView.layoutIfNeeded()
        XCTAssertNil(textView.spokenWordFrame)

        textView.spokenWordRange = (text as NSString).range(of: "think")
        textView.layoutIfNeeded()
        let think = try XCTUnwrap(textView.spokenWordFrame)
        textView.spokenWordRange = (text as NSString).range(of: "another")
        textView.layoutIfNeeded()
        let another = try XCTUnwrap(textView.spokenWordFrame)
        XCTAssertGreaterThan(another.minX, think.maxX - 8, "the pill moves on to the next word")
        XCTAssertEqual(another.midY, think.midY, accuracy: 1)
        XCTAssertEqual(textView.text, text, "the note's text is never changed")

        textView.spokenWordRange = nil
        XCTAssertNil(textView.spokenWordFrame)
    }

    // MARK: Helpers

    /// One second of tone (true) or silence (false) per entry.
    private func makeTone(pattern: [Bool]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("speech-\(UUID().uuidString).wav")
        let rate = 16_000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = AVAudioFrameCount(rate * Double(pattern.count))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) {
            let on = pattern[min(pattern.count - 1, frame / Int(rate))]
            samples[frame] = on ? Float(0.2 * sin(2 * Double.pi * 300 * Double(frame) / rate)) : 0.0005
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func waitUntil(timeout: TimeInterval = 20, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}
