import AVFoundation
import Foundation
import Observation
import VoxboardShared

extension Notification.Name {
    /// Posted (object: the starter) when a note's audio starts playing, so
    /// the bar's player and the audio cards never play at once (#385).
    static let voxNoteAudioWillPlay = Notification.Name("voxNoteAudioWillPlay")
}

/// Replays the open note's recordings from the capture bar (#206): the
/// note's audio embeds (`![[clip.m4a]]`) play one after another, in the
/// order they appear in the note. The formatted view also draws them as
/// audio cards (#385); this plays them from the bar.
@MainActor
@Observable
final class NoteRecordingPlayer {
    private(set) var isPlaying = false
    /// The recordings queued by the last Play, in note order. Non-empty
    /// while playing or paused; Pause keeps the position for the next Play.
    private(set) var queuedURLs: [URL] = []
    var hasSession: Bool { !queuedURLs.isEmpty }

    @ObservationIgnored private var player: AVQueuePlayer?
    /// Bumped by every play/stop, so a late notification from an earlier
    /// queue's item can't end the current one.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var otherAudioObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservations: [NSKeyValueObservation] = []
    /// Called when a queued recording can't be played (corrupt, or a cloud
    /// file not downloaded yet). Playback has already stopped.
    @ObservationIgnored var onFailure: (() -> Void)?
    /// Whether a `.mp4`/`.mov` file holds only audio, by path and
    /// modification date (read once; the bar asks on every note change).
    @ObservationIgnored private var audioOnlyByFile: [String: Bool] = [:]

    /// Embed targets in `text` that can be recordings: audio files, plus
    /// `.mp4`/`.mov` embeds (a recording only when the file has no video
    /// track, as Spatial Audio takes do).
    static func recordingTargets(in text: String) -> [MarkdownRichBlocks.Embed] {
        guard !text.isEmpty, text.contains("!["), text.utf16.count <= 60_000 else { return [] }
        return MarkdownRichBlocks.embeds(in: text as NSString).filter { $0.kind == .audio || $0.kind == .video }
    }

    /// Does the note have a recording to play? `isRecording` answers for
    /// each audio or video embed: true/false, or nil while its file can't
    /// be found or read yet. Returns nil when only such unknown embeds could
    /// still make it true.
    static func noteHasRecording(
        _ text: String,
        isRecording: (MarkdownRichBlocks.Embed) -> Bool?
    ) -> Bool? {
        var unknown = false
        for embed in recordingTargets(in: text) {
            switch isRecording(embed) {
            case true?: return true
            case false?: break
            case nil: unknown = true
            }
        }
        return unknown ? nil : false
    }

    /// One embed's answer for `noteHasRecording`: its file must resolve,
    /// and a video counts only when it holds no video track. nil while the
    /// file can't be found or read yet.
    static func isRecording(
        _ embed: MarkdownRichBlocks.Embed,
        url: URL?,
        isAudioOnly: (URL) -> Bool?
    ) -> Bool? {
        guard let url else { return nil }
        switch embed.kind {
        case .audio: return true
        case .video: return isAudioOnly(url)
        case .image, .file, .map: return false
        }
    }

    /// Where the current recording is, in seconds (Pause keeps it).
    var currentTime: TimeInterval {
        guard let time = player?.currentTime().seconds, time.isFinite else { return 0 }
        return time
    }

    /// The files to play: resolved audio embeds, and video embeds whose file
    /// holds only audio.
    static func recordingURLs(
        in text: String,
        resolve: (String) -> URL?,
        isAudioOnly: (URL) -> Bool
    ) -> [URL] {
        recordings(in: text, resolve: resolve, isAudioOnly: isAudioOnly).map(\.url)
    }

    /// `recordingURLs`, with the embed line each file comes from.
    static func recordings(
        in text: String,
        resolve: (String) -> URL?,
        isAudioOnly: (URL) -> Bool
    ) -> [(url: URL, embed: NSRange)] {
        recordingTargets(in: text).compactMap { embed in
            guard let url = resolve(embed.target) else { return nil }
            switch embed.kind {
            case .audio: return (url, embed.range)
            case .video: return isAudioOnly(url) ? (url, embed.range) : nil
            case .image, .file, .map: return nil
            }
        }
    }

    // MARK: Following along in the note (#347)

    /// The note's word being said right now (UTF-16 range), for the editor's
    /// highlight. Stays on the word while paused; nil once playback stops.
    private(set) var spokenWordRange: NSRange?

    /// Each queued recording's transcript words, in queue order. Set at Play
    /// and again when the note is edited during playback.
    @ObservationIgnored var spokenWords: [[NoteSpokenWordTimeline.Word]] = [] {
        didSet { updateSpokenWord() }
    }

    /// When each recording has speech, by file path; read off the main
    /// thread once per file. Until it is ready, words share the whole length.
    @ObservationIgnored private var speechActivity: [String: NoteSpokenWordTimeline.SpeechActivity] = [:]
    @ObservationIgnored private var timeObserver: Any?

    /// Index in `queuedURLs` of the recording playing now.
    private var currentIndex: Int? {
        guard let player, player.currentItem != nil else { return nil }
        let index = queuedURLs.count - player.items().count
        return queuedURLs.indices.contains(index) ? index : nil
    }

    private func updateSpokenWord() {
        var range: NSRange?
        if let player, let index = currentIndex, spokenWords.indices.contains(index) {
            let words = spokenWords[index]
            let duration = player.currentItem?.duration.seconds ?? .nan
            if let word = NoteSpokenWordTimeline.wordIndex(
                at: currentTime,
                words: words,
                activity: speechActivity[queuedURLs[index].path],
                duration: duration
            ) {
                range = words[word].range
            }
        }
        if range != spokenWordRange { spokenWordRange = range }
    }

    private func analyzeSpeech(in urls: [URL]) {
        for url in Set(urls) where speechActivity[url.path] == nil {
            Task { [weak self] in
                let activity = await Task.detached(priority: .utility) {
                    NoteSpokenWordTimeline.SpeechActivity.analyze(url)
                }.value
                guard let self, let activity else { return }
                speechActivity[url.path] = activity
                updateSpokenWord()
            }
        }
    }

    /// Whether a video file holds only audio; nil while it can't be read
    /// (still copying into the vault). Known answers are cached.
    func isAudioOnly(_ url: URL) -> Bool? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970
        guard let modified else { return nil }
        let key = "\(url.path)#\(modified)"
        if let known = audioOnlyByFile[key] { return known }
        switch MediaFileTracks.contents(of: url) {
        case .audioOnly: audioOnlyByFile[key] = true; return true
        case .video: audioOnlyByFile[key] = false; return false
        case .unreadable: return nil
        }
    }

    /// Play from the first recording, pause, or resume.
    func toggle(urls: @autoclosure () -> [URL]) -> Bool {
        if isPlaying {
            pause()
            return true
        }
        if let player, player.currentItem != nil {
            activateSession()
            player.play()
            isPlaying = true
            return true
        }
        return play(urls())
    }

    /// Starts `urls` from the beginning. Returns false when there is nothing
    /// to play.
    @discardableResult
    func play(_ urls: [URL]) -> Bool {
        stop()
        guard !urls.isEmpty else { return false }
        NotificationCenter.default.post(name: .voxNoteAudioWillPlay, object: self)
        if otherAudioObserver == nil {
            otherAudioObserver = NotificationCenter.default.addObserver(
                forName: .voxNoteAudioWillPlay, object: nil, queue: .main
            ) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, note.object as AnyObject? !== self else { return }
                    self.pause()
                }
            }
        }
        let items = urls.map { AVPlayerItem(url: $0) }
        let player = AVQueuePlayer(items: items)
        player.actionAtItemEnd = .advance
        self.player = player
        queuedURLs = urls
        let center = NotificationCenter.default
        let generation = generation
        if let last = items.last {
            observers.append(center.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: last, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.generation == generation else { return }
                    self.stop()
                }
            })
        }
        for item in items {
            observers.append(center.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.fail(generation: generation) }
            })
            statusObservations.append(item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                Task { @MainActor in self?.fail(generation: generation) }
            })
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 20), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSpokenWord() }
        }
        analyzeSpeech(in: urls)
        activateSession()
        player.play()
        isPlaying = true
        return true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    /// Ends playback; the next Play starts from the first recording.
    func stop() {
        generation += 1
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.removeAllItems()
        player = nil
        spokenWordRange = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        statusObservations.forEach { $0.invalidate() }
        statusObservations = []
        queuedURLs = []
        isPlaying = false
    }

    /// A queued item failed. Ignored when it belongs to an earlier queue.
    func fail(generation: Int) {
        guard player != nil, generation == self.generation else { return }
        stop()
        onFailure?()
    }

    /// The current queue's token (tests: simulate an item's failure).
    var currentGeneration: Int { generation }

    /// Moves within the current recording (tests: reach a position without
    /// waiting for the host's audio output to start).
    func seek(to seconds: TimeInterval) {
        player?.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    /// Keyboard Listening keeps a `.playAndRecord` session running, which
    /// plays fine; switching it to `.playback` would stop the microphone.
    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .default)
        }
        try? session.setActive(true)
    }
}
