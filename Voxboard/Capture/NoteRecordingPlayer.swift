import AVFoundation
import Foundation
import Observation
import VoxboardShared

/// Replays the open note's recordings from the capture bar (#206): the
/// note's audio embeds (`![[clip.m4a]]`) play one after another, in the
/// order they appear in the note. The editor shows those embed lines as
/// plain Markdown; this is where they are played.
@MainActor
@Observable
final class NoteRecordingPlayer {
    private(set) var isPlaying = false
    /// The recordings queued by the last Play, in note order.
    private(set) var queuedURLs: [URL] = []

    @ObservationIgnored private var player: AVQueuePlayer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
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
        return MarkdownRichBlocks.embeds(in: text as NSString).filter { $0.kind != .image }
    }

    /// Does the note have a recording to play? `videoIsAudioOnly` answers
    /// for a video embed's target: true/false, or nil while its file can't
    /// be found or read yet. Returns nil when only such unknown videos
    /// could still make it true.
    static func noteHasRecording(
        _ text: String,
        videoIsAudioOnly: (String) -> Bool?
    ) -> Bool? {
        var unknown = false
        for embed in recordingTargets(in: text) {
            switch embed.kind {
            case .audio: return true
            case .video:
                switch videoIsAudioOnly(embed.target) {
                case true?: return true
                case false?: break
                case nil: unknown = true
                }
            case .image: break
            }
        }
        return unknown ? nil : false
    }

    /// The files to play: resolved audio embeds, and video embeds whose file
    /// holds only audio.
    static func recordingURLs(
        in text: String,
        resolve: (String) -> URL?,
        isAudioOnly: (URL) -> Bool
    ) -> [URL] {
        recordingTargets(in: text).compactMap { embed in
            guard let url = resolve(embed.target) else { return nil }
            switch embed.kind {
            case .audio: return url
            case .video: return isAudioOnly(url) ? url : nil
            case .image: return nil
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
        let items = urls.map { AVPlayerItem(url: $0) }
        let player = AVQueuePlayer(items: items)
        player.actionAtItemEnd = .advance
        self.player = player
        queuedURLs = urls
        let center = NotificationCenter.default
        if let last = items.last {
            observers.append(center.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: last, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
        for item in items {
            observers.append(center.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.fail() }
            })
            statusObservations.append(item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                Task { @MainActor in self?.fail() }
            })
        }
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
        player?.pause()
        player?.removeAllItems()
        player = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        statusObservations.forEach { $0.invalidate() }
        statusObservations = []
        queuedURLs = []
        isPlaying = false
    }

    private func fail() {
        guard player != nil else { return }
        stop()
        onFailure?()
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
