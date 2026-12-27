import UIKit
import XCTest
import VoxboardShared
@testable import Voxboard

/// #240: a Watch recording whose Capture export throws is handed off to the
/// shared Capture queue only when that queue retries it on its own. Problems
/// that need the person keep the Watch card failed and point to Activity.
@MainActor
final class WatchCaptureExportFailureTests: XCTestCase {
    private var root: URL!
    private var captureRoot: URL!
    private var statsURL: URL!
    private var createdRecordingIDs: [String] = []

    override func setUp() async throws {
        // The shared inbox lives in the app's container, so a recording an
        // earlier run (or an e2e seed) left behind would show up as a card here.
        for stale in WatchRecordingInbox.shared.load() where !stale.phase.isTerminal {
            _ = WatchRecordingInbox.shared.discard(id: stale.id)
        }
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "WatchCaptureExportFailureTests-\(UUID().uuidString)",
            isDirectory: true
        )
        captureRoot = root.appendingPathComponent("Capture", isDirectory: true)
        try FileManager.default.createDirectory(at: captureRoot, withIntermediateDirectories: true)
        statsURL = root.appendingPathComponent("activity-stats.json")
    }

    override func tearDown() async throws {
        for id in createdRecordingIDs {
            _ = WatchRecordingInbox.shared.discard(id: id)
        }
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Classification

    func testOutcomeFollowsCaptureStateAndRetryDisposition() {
        let automatic = ConfiguredTranscriptCaptureError.queuedForRetry("busy", disposition: .automatic)
        let needsUser = ConfiguredTranscriptCaptureError.queuedForRetry("expired", disposition: .needsUser)

        XCTAssertEqual(WatchCaptureExportFailure.outcome(captureState: .pending, error: automatic), .queuedInCapture)
        XCTAssertEqual(WatchCaptureExportFailure.outcome(captureState: .processing, error: automatic), .queuedInCapture)
        XCTAssertEqual(WatchCaptureExportFailure.outcome(captureState: .pending, error: needsUser), .needsUserInCaptureQueue)
        XCTAssertEqual(
            WatchCaptureExportFailure.outcome(captureState: .pending, error: CocoaError(.fileWriteUnknown)),
            .needsUserInCaptureQueue
        )
        XCTAssertEqual(WatchCaptureExportFailure.outcome(captureState: .completed, error: needsUser), .delivered)
        XCTAssertEqual(WatchCaptureExportFailure.outcome(captureState: nil, error: automatic), .failed)
        XCTAssertEqual(WatchCaptureExportFailure.outcome(captureState: .failed, error: automatic), .failed)
    }

    func testFailureMessageNeverRepeatsTheRetryText() {
        let alreadySaysRetry = WatchCaptureExportFailure.failureMessage(
            for: ConfiguredTranscriptCaptureError.requestPreparationFailed,
            retained: .transcriptAndAudio
        )
        XCTAssertEqual(
            alreadySaysRetry,
            "The voice note could not be prepared for capture. The local transcript and recording were kept for retry."
        )
        XCTAssertEqual(occurrences(of: "retry", in: alreadySaysRetry), 1)

        XCTAssertEqual(
            WatchCaptureExportFailure.failureMessage(
                for: ConfiguredTranscriptCaptureError.storageUnavailable,
                retained: .transcriptAndAudio
            ),
            "Capture could not be delivered: Shared capture storage is unavailable. The transcript and audio are saved for retry."
        )
        XCTAssertEqual(
            WatchCaptureExportFailure.needsUserMessage(
                for: ConfiguredTranscriptCaptureError.queuedForRetry(
                    ConfiguredTranscriptCaptureError.staleDestination("Vault").localizedDescription,
                    disposition: .needsUser
                )
            ),
            "The Files permission for ‘Vault’ expired. Edit the capture destination and choose its folder again. Open Activity to fix it, then tap Retry."
        )
    }

    // MARK: - Pipeline

    func testRetryableErrorsHandOffToTheCaptureQueueAndLogOnlyOnDelivery() async throws {
        let retryable: [(String, Error)] = [
            ("busy note", CaptureFileBusyError(
                requestID: UUID(),
                fileName: "2026-11-29.md",
                relativeNotePath: "Vox/2026-11-29.md",
                reason: .changedDuringWrite
            )),
            ("quota", CaptureDeliveryQuotaError.limitReached(limit: 1)),
        ]
        for (label, underlying) in retryable {
            let error = ConfiguredTranscriptCaptureError.queuedForRetry(
                underlying.localizedDescription,
                disposition: ConfiguredTranscriptCaptureDestinationExporter.retryDisposition(for: underlying)
            )
            let exporter = StubCaptureExporter(error: error, enqueues: true)
            let pipeline = makePipeline(exporter: exporter)
            let item = try enqueueWatchRecording(transcriptionEnabled: false)

            pipeline.resume()
            let handedOff = try await waitForItem(item.id, label) { $0.phase == .delivered }

            XCTAssertTrue(handedOff.isWaitingInCaptureQueue, label)
            XCTAssertEqual(handedOff.watchStatusTitle, "Watch recording queued in Capture", label)
            XCTAssertEqual(handedOff.watchStatusSubtitle, WatchCaptureExportFailure.queuedMessage, label)
            XCTAssertFalse(pipeline.hasVisibleItems, "\(label): no Watch card while the Capture queue owns it")
            XCTAssertFalse(try loggedRecordingIDs().contains(item.requestID), "\(label): queued is not completed")

            // The Capture queue delivers it later.
            let captureInbox = CaptureInbox(rootDirectoryURL: captureRoot)
            _ = try await captureInbox.claim(requestID: item.requestID)
            try await captureInbox.complete(requestID: item.requestID)
            pipeline.resume()
            let delivered = try await waitForItem(item.id, label) { !$0.isWaitingInCaptureQueue }

            XCTAssertEqual(delivered.watchStatusTitle, "Watch recording saved", label)
            XCTAssertEqual(delivered.statusMessage, "Recording captured without a transcript", label)
            XCTAssertTrue(try loggedRecordingIDs().contains(item.requestID), "\(label): logged once delivered")
        }
    }

    func testTranscribedRecordingHandedOffSettlesAsSavedToCapture() async throws {
        let exporter = StubCaptureExporter(
            error: .queuedForRetry("2026-11-29.md is being saved by another app", disposition: .automatic),
            enqueues: true
        )
        let transcripts = TranscriptStore()
        let pipeline = makePipeline(exporter: exporter, transcriptStore: transcripts)
        let item = try enqueueWatchRecording(transcriptionEnabled: true)
        // Already transcribed (its stats were written then), so the pipeline
        // goes straight to Capture delivery.
        transcripts.add(Transcript(
            id: item.requestID,
            text: "Synthetic Watch note",
            date: item.createdAt,
            duration: 3,
            modelUsed: "test",
            language: "en"
        ))
        defer { transcripts.delete(ids: [item.requestID]) }

        pipeline.resume()
        let handedOff = try await waitForItem(item.id, "transcript") { $0.phase == .delivered }
        XCTAssertTrue(handedOff.isWaitingInCaptureQueue)
        XCTAssertEqual(handedOff.watchStatusTitle, "Watch recording queued in Capture")
        XCTAssertFalse(handedOff.recordsActivityOnCaptureDelivery)

        let captureInbox = CaptureInbox(rootDirectoryURL: captureRoot)
        _ = try await captureInbox.claim(requestID: item.requestID)
        try await captureInbox.complete(requestID: item.requestID)
        pipeline.resume()
        let delivered = try await waitForItem(item.id, "transcript") { !$0.isWaitingInCaptureQueue }
        XCTAssertEqual(delivered.statusMessage, "Saved to Capture")
        XCTAssertFalse(try loggedRecordingIDs().contains(item.requestID), "transcription logs its own stats")
    }

    func testErrorsThatNeedThePersonKeepTheWatchCardFailed() async throws {
        let needsUser: [(String, ConfiguredTranscriptCaptureError)] = [
            ("expired folder permission", .queuedForRetry(
                ConfiguredTranscriptCaptureError.staleDestination("Vault").localizedDescription,
                disposition: ConfiguredTranscriptCaptureDestinationExporter.retryDisposition(
                    for: ConfiguredTranscriptCaptureError.staleDestination("Vault")
                )
            )),
            ("location decision", .queuedForRetry(
                "Location was unavailable. Open Vox.md to send without location or discard this exact capture.",
                disposition: .needsUser
            )),
        ]
        for (label, error) in needsUser {
            let exporter = StubCaptureExporter(error: error, enqueues: true)
            let pipeline = makePipeline(exporter: exporter)
            let item = try enqueueWatchRecording(transcriptionEnabled: false)

            pipeline.resume()
            let failed = try await waitForItem(item.id, label) { $0.phase == .failed }

            XCTAssertFalse(failed.isWaitingInCaptureQueue, label)
            XCTAssertEqual(failed.watchStatusTitle, "Watch recording needs attention", label)
            XCTAssertTrue(failed.watchStatusSubtitle.hasSuffix("Open Activity to fix it, then tap Retry."), label)
            XCTAssertFalse(failed.watchStatusSubtitle.contains("automatically"), label)
            XCTAssertTrue(failed.hasAudio, "\(label): the Watch audio is kept for Retry")
            XCTAssertTrue(pipeline.hasVisibleItems, label)
            XCTAssertFalse(try loggedRecordingIDs().contains(item.requestID), label)
        }
    }

    func testErrorThatNeverReachedTheCaptureQueueStaysFailedWithItsReason() async throws {
        let exporter = StubCaptureExporter(
            error: ConfiguredTranscriptCaptureError.storageUnavailable,
            enqueues: false
        )
        let pipeline = makePipeline(exporter: exporter)
        let item = try enqueueWatchRecording(transcriptionEnabled: false)

        pipeline.resume()
        let failed = try await waitForItem(item.id, "not queued") { $0.phase == .failed }

        XCTAssertEqual(
            failed.statusMessage,
            "Capture could not be delivered: Shared capture storage is unavailable. The recording is saved for retry."
        )
        XCTAssertTrue(failed.hasAudio)
    }

    func testItemsThatFailedBeforeClassificationAreRetriedOnceAndHandedOff() async throws {
        let exporter = StubCaptureExporter(
            error: .queuedForRetry("2026-11-29.md is being saved by another app", disposition: .automatic),
            enqueues: true
        )
        let pipeline = makePipeline(exporter: exporter)
        let item = try enqueueWatchRecording(transcriptionEnabled: false)
        try await makeLegacyFailure(item)

        pipeline.resume()
        let handedOff = try await waitForItem(item.id, "legacy") { $0.phase == .delivered }

        XCTAssertTrue(handedOff.isWaitingInCaptureQueue)
        XCTAssertEqual(exporter.exportCount, 1)
    }

    func testLegacyFailureThatNeedsThePersonIsRetriedOnlyOnce() async throws {
        let exporter = StubCaptureExporter(
            error: .queuedForRetry(
                ConfiguredTranscriptCaptureError.staleDestination("Vault").localizedDescription,
                disposition: .needsUser
            ),
            enqueues: true
        )
        let pipeline = makePipeline(exporter: exporter)
        let item = try enqueueWatchRecording(transcriptionEnabled: false)
        try await makeLegacyFailure(item)

        pipeline.resume()
        let failed = try await waitForItem(item.id, "legacy needs user") {
            $0.phase == .failed && $0.statusMessage != WatchCaptureExportFailure.legacyUnclassifiedMessage
        }
        XCTAssertTrue(failed.watchStatusSubtitle.hasSuffix("Open Activity to fix it, then tap Retry."))

        // Later reconciles leave the classified failure alone.
        pipeline.resume()
        pipeline.resume()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(exporter.exportCount, 1)
        XCTAssertEqual(WatchRecordingInbox.shared.load().first(where: { $0.id == item.id })?.phase, .failed)
    }

    // MARK: - Interrupted transcription (#659)

    /// A multi-hour take that kills the app mid-transcription must not be
    /// retried on every launch. The audio stays, and the card is failed.
    func testRepeatedInterruptedTranscriptionStopsAutomaticRetry() throws {
        let item = try enqueueWatchRecording(transcriptionEnabled: true)
        interruptTranscription(item, times: WatchRecordingInbox.maxAutomaticTranscriptionAttempts)

        let pipeline = makePipeline(exporter: StubCaptureExporter(error: .requestPreparationFailed, enqueues: false))
        pipeline.resume()

        let latest = try XCTUnwrap(WatchRecordingInbox.shared.load().first(where: { $0.id == item.id }))
        XCTAssertEqual(latest.phase, .failed)
        XCTAssertEqual(latest.failureStage, .transcription)
        XCTAssertTrue(latest.hasAudio, "Audio is never deleted without the user asking")
        XCTAssertFalse(pipeline.isProcessing)
        XCTAssertEqual(pipeline.failedItems.map(\.id), [item.id])
    }

    /// Items written by an older version have no marker of their own; an
    /// interrupted one with a single recorded attempt still gets another try.
    func testSingleInterruptedAttemptIsStillRetriedAutomatically() async throws {
        let item = try enqueueWatchRecording(transcriptionEnabled: true)
        interruptTranscription(item, times: 1)

        let pipeline = makePipeline(exporter: StubCaptureExporter(error: .requestPreparationFailed, enqueues: false))
        pipeline.resume()

        // The stub audio can't be decoded, so the retry ends as an ordinary
        // handled failure with a second counted attempt.
        let failed = try await waitForItem(item.id, "second attempt") {
            $0.phase == .failed && $0.attemptCount == 2
        }
        XCTAssertNotEqual(failed.statusMessage, interruptedMessage)
    }

    /// Items stuck in the loop on an older build carry the attempts the old
    /// build counted, so the first launch of the fix stops them.
    func testItemStuckBeforeTheFixIsStoppedOnFirstLaunch() throws {
        let item = try enqueueWatchRecording(transcriptionEnabled: true)
        interruptTranscription(item, times: 7)

        let pipeline = makePipeline(exporter: StubCaptureExporter(error: .requestPreparationFailed, enqueues: false))
        pipeline.resume()

        XCTAssertEqual(WatchRecordingInbox.shared.load().first(where: { $0.id == item.id })?.phase, .failed)
    }

    func testRetryAfterStoppedAttemptsGetsFreshAttempts() async throws {
        let item = try enqueueWatchRecording(transcriptionEnabled: true)
        interruptTranscription(item, times: 5)
        let pipeline = makePipeline(exporter: StubCaptureExporter(error: .requestPreparationFailed, enqueues: false))
        pipeline.resume()
        let stopped = try XCTUnwrap(WatchRecordingInbox.shared.load().first(where: { $0.id == item.id }))
        XCTAssertEqual(stopped.phase, .failed)

        pipeline.retry(stopped)
        let retried = try await waitForItem(item.id, "retried once") {
            $0.phase == .failed && $0.statusMessage != self.interruptedMessage
        }
        XCTAssertEqual(retried.attemptCount, 1)
    }

    // MARK: - Helpers

    private var interruptedMessage: String {
        "Transcription was interrupted before it finished. The recording is kept; retry or delete it."
    }

    /// Leaves the item as a killed transcription does: still `.transcribing`,
    /// with one counted attempt per start.
    private func interruptTranscription(_ item: WatchRecordingInboxItem, times: Int) {
        for _ in 0..<times {
            _ = WatchRecordingInbox.shared.transition(id: item.id, to: .transcribing, message: "Transcribing on iPhone")
        }
    }

    private func makePipeline(
        exporter: StubCaptureExporter,
        transcriptStore: TranscriptStore = TranscriptStore()
    ) -> WatchRecordingPipeline {
        let tracker = UsageTracker(defaults: nil)
        tracker.unlock()
        let captureRoot = captureRoot
        let statsURL = statsURL
        return WatchRecordingPipeline(
            transcriptStore: transcriptStore,
            usageTracker: tracker,
            transcriptionService: AppTranscriptionServices.shared,
            transcriptEnricher: nil,
            backgroundTaskService: ImmediateBackgroundTaskService(),
            captureExporter: exporter,
            captureRootURL: { captureRoot },
            activityStatsURL: { statsURL }
        )
    }

    private func enqueueWatchRecording(transcriptionEnabled: Bool) throws -> WatchRecordingInboxItem {
        let recordingID = UUID().uuidString
        let source = root.appendingPathComponent("\(recordingID).m4a")
        try Data((0..<2_048).map { UInt8($0 % 251) }).write(to: source)
        let preset = CapturePreset(
            id: UUID().uuidString,
            name: "Watch Test",
            symbolName: "waveform",
            transcriptionEnabled: transcriptionEnabled
        )
        let item = try WatchRecordingInbox.shared.enqueue(
            fileURL: source,
            metadata: [
                WatchRecordingFileMetadataKey.kind: WatchRecordingFileMetadataKey.watchAudioRecordingKind,
                WatchRecordingFileMetadataKey.recordingID: recordingID,
                WatchRecordingFileMetadataKey.createdAt: Date().timeIntervalSince1970,
                WatchRecordingFileMetadataKey.duration: 3.0,
                WatchRecordingFileMetadataKey.originalFilename: source.lastPathComponent,
                WatchRecordingFileMetadataKey.presetSnapshot: try JSONEncoder().encode(preset),
            ]
        )
        createdRecordingIDs.append(item.id)
        return item
    }

    /// The state #240 left behind: a failed Watch item with the generic
    /// message, and its Capture request pending in the Capture inbox.
    private func makeLegacyFailure(_ item: WatchRecordingInboxItem) async throws {
        try await CaptureInbox(rootDirectoryURL: captureRoot).enqueue(
            StubCaptureExporter.request(id: item.requestID)
        )
        _ = WatchRecordingInbox.shared.transition(
            id: item.id,
            to: .failed,
            failureStage: .delivery,
            message: WatchCaptureExportFailure.legacyUnclassifiedMessage
        )
    }

    private func loggedRecordingIDs() throws -> Set<UUID> {
        guard FileManager.default.fileExists(atPath: statsURL.path) else { return [] }
        return Set(try ActivityStatsStore(fileURL: statsURL).load().recordings.map(\.id))
    }

    private func waitForItem(
        _ id: String,
        _ label: String,
        timeout: TimeInterval = 15,
        until condition: (WatchRecordingInboxItem) -> Bool
    ) async throws -> WatchRecordingInboxItem {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let item = WatchRecordingInbox.shared.load().first(where: { $0.id == id }),
               condition(item) {
                return item
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let last = WatchRecordingInbox.shared.load().first(where: { $0.id == id })
        XCTFail("\(label): timed out; last phase \(String(describing: last?.phase)) message \(last?.statusMessage ?? "nil")")
        throw CancellationError()
    }

    private func occurrences(of needle: String, in text: String) -> Int {
        text.lowercased().components(separatedBy: needle).count - 1
    }
}

/// A Capture destination that always throws `error`, after durably enqueuing
/// the request first when `enqueues` is set (as the real exporter does).
nonisolated private final class StubCaptureExporter: WatchCaptureExporting, @unchecked Sendable {
    let error: ConfiguredTranscriptCaptureError
    let enqueues: Bool
    private let lock = NSLock()
    private var storedExportCount = 0
    private static let destinationID = UUID()

    init(error: ConfiguredTranscriptCaptureError, enqueues: Bool) {
        self.error = error
        self.enqueues = enqueues
    }

    var exportCount: Int { lock.withLock { storedExportCount } }

    static func request(id: UUID) -> CaptureRequest {
        CaptureRequest(
            id: id,
            source: .watch,
            destinationID: destinationID,
            payloads: [.text("Synthetic Watch capture")]
        )
    }

    func destinationID(for flow: CapturePreset, captureRootURL: URL) async -> UUID? {
        Self.destinationID
    }

    func exportTranscript(
        _ transcript: Transcript,
        flow: CapturePreset,
        destinationID: UUID,
        audioSourceURL: URL?,
        locationOutcome: CaptureLocationOutcome?,
        captureRootURL: URL
    ) async throws {
        try await fail(requestID: transcript.id, captureRootURL: captureRootURL)
    }

    func exportRecording(
        requestID: UUID,
        createdAt: Date,
        flow: CapturePreset,
        destinationID: UUID,
        audioSourceURL: URL,
        preferredFilename: String?,
        locationOutcome: CaptureLocationOutcome?,
        captureRootURL: URL
    ) async throws {
        try await fail(requestID: requestID, captureRootURL: captureRootURL)
    }

    private func fail(requestID: UUID, captureRootURL: URL) async throws -> Never {
        lock.withLock { storedExportCount += 1 }
        if enqueues {
            let inbox = CaptureInbox(rootDirectoryURL: captureRootURL)
            if try await inbox.state(of: requestID) == nil {
                try await inbox.enqueue(Self.request(id: requestID))
            }
        }
        throw error
    }
}

nonisolated private final class ImmediateBackgroundTaskService: WatchRecordingBackgroundTaskServicing, @unchecked Sendable {
    func begin(
        name: String,
        expirationHandler: @escaping @MainActor @Sendable () -> Void
    ) -> UIBackgroundTaskIdentifier {
        UIBackgroundTaskIdentifier(rawValue: 240)
    }

    func end(_ identifier: UIBackgroundTaskIdentifier) {}
}
