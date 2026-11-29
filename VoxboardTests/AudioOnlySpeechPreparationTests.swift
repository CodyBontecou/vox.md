import VoxboardShared
import XCTest
@testable import Voxboard

/// An audio-only route ("Transcribe Recordings" off) starts recording
/// without preparing speech recognition, and so without speech errors (#233).
@MainActor
final class AudioOnlySpeechPreparationTests: XCTestCase {
    private var savedModelID: Any?

    override func setUp() async throws {
        try await super.setUp()
        // Automatic prepares through the injected Apple Speech backend.
        savedModelID = AppConstants.sharedDefaults?.object(forKey: AppConstants.selectedModelKey)
        AppConstants.sharedDefaults?.set(TranscriptionBackendID.automatic, forKey: AppConstants.selectedModelKey)
    }

    override func tearDown() async throws {
        if let savedModelID {
            AppConstants.sharedDefaults?.set(savedModelID, forKey: AppConstants.selectedModelKey)
        } else {
            AppConstants.sharedDefaults?.removeObject(forKey: AppConstants.selectedModelKey)
        }
        try await super.tearDown()
    }

    private func makeRecorder(_ backend: CountingSpeechBackend) throws -> PersistentRecorder {
        PersistentRecorder(
            transcriptStore: TranscriptStore(),
            usageTracker: UsageTracker(defaults: try XCTUnwrap(UserDefaults(suiteName: "AudioOnlySpeech-\(UUID().uuidString)"))),
            transcriptionService: OnDeviceTranscriptionService(
                systemBackend: backend, usesDownloadedLocalFallbacks: false
            ),
            captureDraftEventHandler: { _ in false }
        )
    }

    private func waitForPrepareCalls(_ backend: CountingSpeechBackend, atLeast count: Int) async throws -> Int {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let calls = await backend.prepareCalls
            if calls >= count { return calls }
            try await Task.sleep(for: .milliseconds(20))
        }
        return await backend.prepareCalls
    }

    func test_audioOnlyStartPreparesNoSpeechAndShowsNoError() async throws {
        let backend = CountingSpeechBackend(failsPreparation: true)
        let recorder = try makeRecorder(backend)

        recorder.prepareSpeechForListening(transcribes: false)
        try await Task.sleep(for: .milliseconds(200))

        let calls = await backend.prepareCalls
        XCTAssertEqual(calls, 0, "an audio-only take loads no speech model")
        XCTAssertFalse(recorder.hasPreparedSpeechForListening)
        XCTAssertNil(recorder.lastError, "no Apple Speech error on an audio-only take")
    }

    func test_transcribingStartPreparesSpeechOncePerSession() async throws {
        let backend = CountingSpeechBackend(failsPreparation: false)
        let recorder = try makeRecorder(backend)

        recorder.prepareSpeechForListening(transcribes: true)
        let calls = try await waitForPrepareCalls(backend, atLeast: 1)
        XCTAssertEqual(calls, 1, "a transcribing route still preloads")
        XCTAssertTrue(recorder.hasPreparedSpeechForListening)

        recorder.prepareSpeechForListening(transcribes: true)
        try await Task.sleep(for: .milliseconds(100))
        let repeated = await backend.prepareCalls
        XCTAssertEqual(repeated, 1)
    }

    /// Keyboard Listening taking over a session an audio-only take opened
    /// prepares speech then, because dictation always transcribes.
    func test_keyboardListeningTakeoverPreparesSpeechSkippedByAudioOnlyTake() async throws {
        let backend = CountingSpeechBackend(failsPreparation: false)
        let recorder = try makeRecorder(backend)
        let defaults = AppConstants.sharedDefaults
        let savedAutoListen = defaults?.object(forKey: AppConstants.autoListenEnabledKey)
        defer {
            recorder.isListening = false
            if let savedAutoListen {
                defaults?.set(savedAutoListen, forKey: AppConstants.autoListenEnabledKey)
            } else {
                defaults?.removeObject(forKey: AppConstants.autoListenEnabledKey)
            }
        }
        // A temporary session opened by an audio-only take.
        recorder.isListening = true
        recorder.prepareSpeechForListening(transcribes: false)

        // Another one-shot start keeps the session as it is...
        XCTAssertTrue(recorder.startListening(persistPreference: false, transcribes: false))
        try await Task.sleep(for: .milliseconds(100))
        let before = await backend.prepareCalls
        XCTAssertEqual(before, 0)

        // ...Keyboard Listening prepares speech.
        XCTAssertTrue(recorder.startListening(persistPreference: true))
        let after = try await waitForPrepareCalls(backend, atLeast: 1)
        XCTAssertEqual(after, 1)
    }

    // MARK: - Route resolution for one-shot starts

    private func makeDefaults(transcribing: Bool) throws -> UserDefaults {
        let suite = "AudioOnlyRoute-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        var route = CapturePresetStore.makeCustomFlow()
        route.name = "Field Audio"
        route.transcriptionEnabled = transcribing
        CapturePresetStore.saveFlows([route], defaults: defaults, widgetRefresh: .disabled)
        CapturePresetStore.selectFlow(id: route.id, defaults: defaults)
        return defaults
    }

    /// The main record screen, widgets, intents and the Live Activity start
    /// on the selected (or requested) route with no explicit mode.
    func test_oneShotOnAudioOnlyRouteDoesNotTranscribe() throws {
        let defaults = try makeDefaults(transcribing: false)
        let routeID = CapturePresetStore.selectedFlowId(defaults: defaults)
        XCTAssertFalse(PersistentRecorder.oneShotTranscribes(completionMode: nil, flowId: nil, defaults: defaults))
        XCTAssertFalse(PersistentRecorder.oneShotTranscribes(completionMode: nil, flowId: routeID, defaults: defaults))
        XCTAssertFalse(PersistentRecorder.oneShotTranscribes(
            completionMode: .runVox(flowID: routeID), flowId: routeID, defaults: defaults
        ))
        // The composer with the recording attached follows the route too.
        XCTAssertFalse(PersistentRecorder.oneShotTranscribes(
            completionMode: .captureDraft(attachAudio: true), flowId: routeID, defaults: defaults
        ))
    }

    func test_oneShotOnTranscribingRouteTranscribes() throws {
        let defaults = try makeDefaults(transcribing: true)
        XCTAssertTrue(PersistentRecorder.oneShotTranscribes(completionMode: nil, flowId: nil, defaults: defaults))
        XCTAssertTrue(PersistentRecorder.oneShotTranscribes(
            completionMode: .captureDraft(attachAudio: true), flowId: nil, defaults: defaults
        ))
    }

    func test_dictationOneShotsAlwaysTranscribe() throws {
        let defaults = try makeDefaults(transcribing: false)
        for mode: RecordingCompletionMode in [.keyboardTranscription, .captureDraft(attachAudio: false)] {
            XCTAssertTrue(
                PersistentRecorder.oneShotTranscribes(completionMode: mode, flowId: nil, defaults: defaults),
                "\(mode)"
            )
        }
    }
}

/// Apple Speech stand-in that counts preparation and can fail it.
private actor CountingSpeechBackend: SystemTranscriptionBackend {
    private(set) var prepareCalls = 0
    private let failsPreparation: Bool

    init(failsPreparation: Bool) {
        self.failsPreparation = failsPreparation
    }

    nonisolated func availability(language: String) async -> SystemTranscriptionAvailability { .ready }

    func prepare(language: String) async throws {
        prepareCalls += 1
        if failsPreparation { throw OnDeviceTranscriptionError.systemBackendUnavailable }
    }

    nonisolated func transcribe(audioURL: URL, language: String) async throws -> SystemTranscriptionOutput {
        throw OnDeviceTranscriptionError.systemBackendUnavailable
    }

    nonisolated func startLiveTranscription(
        language: String,
        onUpdate: @escaping @concurrent @Sendable (SystemTranscriptionUpdate) async -> Void
    ) async throws -> any SystemLiveTranscriptionSession {
        throw OnDeviceTranscriptionError.systemBackendUnavailable
    }
}
