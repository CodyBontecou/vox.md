import AVFoundation
import Foundation

/// Follows a note's recording word by word while it plays (#347): the word
/// being said gets a highlight in the editor.
///
/// Notes keep no word timestamps, so the timing is estimated: each
/// recording's transcript words share the recording's *spoken* time (pauses
/// are left out, found from the audio's loudness) in proportion to their
/// length. That keeps the highlight on the right phrase through pauses,
/// without re-transcribing the audio.
enum NoteSpokenWordTimeline {
    /// One transcript word in the note: its UTF-16 range and its share of
    /// the spoken time.
    struct Word: Equatable, Sendable {
        var range: NSRange
        var weight: Double
    }

    // MARK: Words for each recording

    /// The transcript words for each recording embed, in the order of
    /// `recordings` (the embed lines being played, in note order).
    ///
    /// Recordings split the note body into stretches. A recording's
    /// transcript is the stretch above its embed line (embeds at the bottom,
    /// the default), or below it when nothing but the frontmatter comes
    /// before the first recording (embeds at the top).
    static func words(in text: String, recordings: [NSRange]) -> [[Word]] {
        guard !recordings.isEmpty else { return [] }
        let string = text as NSString
        let bodyStart = MarkdownRichBlocks.frontmatter(in: string).map { NSMaxRange($0.range) } ?? 0
        let otherEmbeds = MarkdownRichBlocks.embeds(in: string).map(\.range)
        let sorted = recordings.sorted { $0.location < $1.location }

        var stretches: [[Word]] = []
        var start = bodyStart
        for embed in sorted {
            let end = max(start, embed.location)
            stretches.append(spokenWords(in: string, range: NSRange(location: start, length: end - start), skipping: otherEmbeds))
            start = max(start, NSMaxRange(embed))
        }
        stretches.append(spokenWords(
            in: string,
            range: NSRange(location: start, length: max(0, string.length - start)),
            skipping: otherEmbeds
        ))

        let embedsAtTop = stretches[0].isEmpty
        let byLocation: [Int: [Word]] = Dictionary(
            sorted.enumerated().map { index, embed in
                (embed.location, embedsAtTop ? stretches[index + 1] : stretches[index])
            },
            uniquingKeysWith: { first, _ in first }
        )
        return recordings.map { byLocation[$0.location] ?? [] }
    }

    /// `words(in:recordings:)` for the files being played, in queue order.
    /// A queued file whose embed line was edited away gets no words.
    static func words(
        in text: String,
        recordings: [(url: URL, embed: NSRange)],
        queued: [URL]
    ) -> [[Word]] {
        let all = words(in: text, recordings: recordings.map(\.embed))
        var unused = Array(recordings.indices)
        return queued.map { url in
            guard let position = unused.firstIndex(where: { recordings[$0].url == url }) else { return [] }
            return all[unused.remove(at: position)]
        }
    }

    private static let wordPattern = try! NSRegularExpression(pattern: #"\S+"#)

    /// Words in `range`, leaving out headings, embed lines and Markdown
    /// marks (`-`, `**`, `>`), which are never spoken.
    static func spokenWords(in string: NSString, range: NSRange, skipping embeds: [NSRange] = []) -> [Word] {
        guard range.length > 0 else { return [] }
        var words: [Word] = []
        var location = range.location
        while location < NSMaxRange(range) {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(line) }
            let content = NSIntersectionRange(line, range)
            guard content.length > 0,
                  !embeds.contains(where: { NSIntersectionRange($0, line).length > 0 }) else { continue }
            let lineText = string.substring(with: content)
            if lineText.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
            for match in wordPattern.matches(in: string as String, range: content) {
                guard let word = trimmedWord(match.range, in: string) else { continue }
                words.append(word)
            }
        }
        return words
    }

    /// The token without the Markdown or punctuation around it; nil when it
    /// has no letters or digits.
    private static func trimmedWord(_ token: NSRange, in string: NSString) -> Word? {
        let text = string.substring(with: token)
        let scalars = Array(text.unicodeScalars)
        let isWordy: (Unicode.Scalar) -> Bool = { CharacterSet.alphanumerics.contains($0) }
        guard let first = scalars.firstIndex(where: isWordy),
              let last = scalars.lastIndex(where: isWordy) else { return nil }
        let leading = scalars[..<first].reduce(0) { $0 + String($1).utf16.count }
        let core = scalars[first...last].reduce(0) { $0 + String($1).utf16.count }
        let letters = scalars[first...last].filter(isWordy).count
        // Punctuation after a word is usually a short pause in the speech.
        let pause = text.unicodeScalars.last.map { ".,;:!?…".unicodeScalars.contains($0) } == true ? 1.5 : 0
        return Word(
            range: NSRange(location: token.location + leading, length: core),
            weight: Double(letters) + 1 + pause
        )
    }

    // MARK: Spoken time

    /// When a recording has speech, as voiced windows of `window` seconds.
    nonisolated struct SpeechActivity: Equatable, Sendable {
        var window: TimeInterval
        var voiced: [Bool]
        /// Spoken seconds before each window (one more entry than `voiced`).
        let spokenBefore: [TimeInterval]

        init(window: TimeInterval, voiced: [Bool]) {
            self.window = window
            self.voiced = voiced
            var total: TimeInterval = 0
            var before: [TimeInterval] = [0]
            before.reserveCapacity(voiced.count + 1)
            for isVoiced in voiced {
                if isVoiced { total += window }
                before.append(total)
            }
            spokenBefore = before
        }

        var duration: TimeInterval { Double(voiced.count) * window }
        var spokenDuration: TimeInterval { spokenBefore.last ?? 0 }

        /// Spoken seconds up to `time`.
        func spoken(at time: TimeInterval) -> TimeInterval {
            guard !voiced.isEmpty, time > 0 else { return 0 }
            let index = min(voiced.count, Int(time / window))
            guard index < voiced.count else { return spokenDuration }
            let partial = voiced[index] ? time - Double(index) * window : 0
            return spokenBefore[index] + min(window, max(0, partial))
        }

        /// Marks windows loud enough to be speech: well above the
        /// recording's noise floor. Short gaps inside speech (stops between
        /// syllables) count as speech.
        static func detect(levels: [Float], window: TimeInterval) -> SpeechActivity {
            guard !levels.isEmpty else { return SpeechActivity(window: window, voiced: []) }
            let sorted = levels.sorted()
            let floor = sorted[Int(Double(sorted.count - 1) * 0.1)]
            let peak = sorted[Int(Double(sorted.count - 1) * 0.95)]
            // No quiet stretches to tell apart: treat it all as speech.
            guard peak - floor >= 8 else {
                return SpeechActivity(window: window, voiced: Array(repeating: true, count: levels.count))
            }
            let threshold = floor + (peak - floor) * 0.3
            var voiced = levels.map { $0 >= threshold }
            let bridge = max(1, Int((0.25 / window).rounded()))
            var lastVoiced: Int?
            for index in voiced.indices where voiced[index] {
                if let last = lastVoiced, index - last - 1 <= bridge {
                    for gap in (last + 1)..<index { voiced[gap] = true }
                }
                lastVoiced = index
            }
            return SpeechActivity(window: window, voiced: voiced)
        }

        /// Reads a recording's loudness (dBFS per window). Nil when the file
        /// can't be decoded.
        static func analyze(_ url: URL, window: TimeInterval = 0.05) -> SpeechActivity? {
            guard let file = try? AVAudioFile(forReading: url) else { return nil }
            let format = file.processingFormat
            let windowFrames = AVAudioFrameCount(max(1, (format.sampleRate * window).rounded()))
            let chunkFrames = windowFrames * 200
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else { return nil }
            var levels: [Float] = []
            while file.framePosition < file.length {
                do { try file.read(into: buffer, frameCount: chunkFrames) } catch { break }
                guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { break }
                var start = 0
                let count = Int(buffer.frameLength)
                while start < count {
                    let end = min(count, start + Int(windowFrames))
                    var sum: Float = 0
                    for frame in start..<end { sum += channel[frame] * channel[frame] }
                    let rms = (sum / Float(end - start)).squareRoot()
                    levels.append(20 * log10(max(rms, 1e-6)))
                    start = end
                }
            }
            guard !levels.isEmpty else { return nil }
            return detect(levels: levels, window: window)
        }
    }

    // MARK: Word at a moment

    /// The word being said `time` seconds into a recording of `duration`
    /// seconds. Without `activity` (not analysed yet) the whole duration
    /// counts as speech. During a pause the last word said stays lit.
    static func wordIndex(
        at time: TimeInterval,
        words: [Word],
        activity: SpeechActivity?,
        duration: TimeInterval
    ) -> Int? {
        guard !words.isEmpty, time.isFinite else { return nil }
        let progress: Double
        if let activity, activity.spokenDuration > 0 {
            progress = activity.spoken(at: time) / activity.spokenDuration
        } else if duration.isFinite, duration > 0 {
            progress = time / duration
        } else {
            return nil
        }
        let total = words.reduce(0) { $0 + $1.weight }
        let target = min(1, max(0, progress)) * total
        var reached = 0.0
        for (index, word) in words.enumerated() {
            reached += word.weight
            if reached >= target { return index }
        }
        return words.count - 1
    }
}
