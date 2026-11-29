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
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// Embed targets in `text` that are recordings: audio files, plus
    /// `.mp4`/`.mov` embeds whose file has no video track (Spatial Audio).
    /// `isAudioOnly` is only asked about video embeds.
    static func recordingTargets(in text: String) -> [MarkdownRichBlocks.Embed] {
        guard !text.isEmpty, text.utf16.count <= 60_000 else { return [] }
        return MarkdownRichBlocks.embeds(in: text as NSString).filter { $0.kind != .image }
    }

    /// Cheap check for the bar: does the note embed anything that can be a
    /// recording? Files are resolved only when Play is tapped.
    static func noteHasRecording(_ text: String) -> Bool {
        guard text.contains("![") else { return false }
        return !recordingTargets(in: text).isEmpty
    }

    /// The files to play: resolved audio embeds, and video embeds whose file
    /// holds only audio.
    static func recordingURLs(
        in text: String,
        resolve: (String) -> URL?,
        isAudioOnly: (URL) -> Bool = { MediaFileTracks.contents(of: $0) == .audioOnly }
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
        if let last = items.last {
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: last, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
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
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        queuedURLs = []
        isPlaying = false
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
