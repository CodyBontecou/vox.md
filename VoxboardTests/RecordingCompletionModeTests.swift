import VoxboardShared
import XCTest
@testable import Voxboard

final class RecordingCompletionModeTests: XCTestCase {
    func testCompletionModesResolveDistinctAutoStopOrigins() {
        XCTAssertEqual(
            RecordingCompletionMode.keyboardTranscription.defaultCommandOrigin,
            .keyboardExtension
        )
        XCTAssertEqual(
            RecordingCompletionMode.captureDraft(attachAudio: false).defaultCommandOrigin,
            .inAppDraft
        )
        XCTAssertEqual(
            RecordingCompletionMode.runVox(flowID: "general").defaultCommandOrigin,
            .inAppImmediate
        )
    }

    func testOnlyImmutablePresetDeliveryPermitsSelectingTheNextPresetWhileProcessing() {
        XCTAssertTrue(
            RecordingCompletionMode.captureDraft(attachAudio: false)
                .blocksCapturePresetSelectionDuringProcessing
        )
        XCTAssertTrue(
            RecordingCompletionMode.captureDraft(attachAudio: true)
                .blocksCapturePresetSelectionDuringProcessing
        )
        XCTAssertFalse(
            RecordingCompletionMode.runVox(flowID: "journal")
                .blocksCapturePresetSelectionDuringProcessing
        )
        XCTAssertTrue(
            RecordingCompletionMode.keyboardTranscription
                .blocksCapturePresetSelectionDuringProcessing
        )
    }

    func testExternalCapturePathOverridesInAppCompletionOrigin() {
        let completionMode = RecordingCompletionMode.runVox(flowID: "general")

        XCTAssertEqual(completionMode.commandOrigin(overriding: .quickRecord), .quickRecord)
        XCTAssertEqual(completionMode.commandOrigin(overriding: .watch), .watch)
    }

    func testOnlyVisibleInAppRecordingsPreviewLiveTextInComposer() {
        XCTAssertTrue(
            RecordingCompletionMode.captureDraft(attachAudio: false)
                .previewsLiveTranscriptInComposer(commandOrigin: .inAppDraft)
        )
        XCTAssertTrue(
            RecordingCompletionMode.runVox(flowID: "general")
                .previewsLiveTranscriptInComposer(commandOrigin: .inAppImmediate)
        )
        for origin in [
            RecordingCommand.Origin.keyboardExtension,
            .quickRecord,
            .liveActivity,
            .watch,
        ] {
            XCTAssertFalse(
                RecordingCompletionMode.runVox(flowID: "general")
                    .previewsLiveTranscriptInComposer(commandOrigin: origin)
            )
        }
        XCTAssertFalse(
            RecordingCompletionMode.keyboardTranscription
                .previewsLiveTranscriptInComposer(commandOrigin: .keyboardExtension)
        )
    }

    func testKeyboardCommandRunsItsExplicitPreset() {
        let command = RecordingCommand(
            requestId: "keyboard",
            action: .startSegment,
            flowId: "custom",
            origin: .keyboardExtension
        )

        XCTAssertEqual(
            RecordingCompletionMode.completionMode(
                forExternalCommand: command,
                fallbackFlowID: "general"
            ),
            .runVox(flowID: "custom")
        )
    }

    func testKeyboardCommandWithoutPresetIsTranscriptionOnly() {
        let command = RecordingCommand(
            requestId: "keyboard",
            action: .startSegment,
            origin: .keyboardExtension
        )

        XCTAssertEqual(
            RecordingCompletionMode.completionMode(
                forExternalCommand: command,
                fallbackFlowID: "general"
            ),
            .keyboardTranscription
        )
    }

    func testLegacyKeyboardCommandWithoutOriginIsTranscriptionOnly() {
        let command = RecordingCommand(
            requestId: "legacy-keyboard",
            action: .startSegment,
            flowId: "custom"
        )

        XCTAssertEqual(
            RecordingCompletionMode.completionMode(
                forExternalCommand: command,
                fallbackFlowID: "general"
            ),
            .keyboardTranscription
        )
    }

    func testPresetSnapshotRemainsImmutableWhenLivePresetChanges() {
        let original = CapturePreset(
            id: "custom",
            name: "Original",
            symbolName: "location",
            locationPolicy: CapturePresetLocationPolicy(isEnabled: true, precision: .exact)
        )
        var live = original
        let snapshot = RecordingCompletionMode.presetSnapshot(
            for: .runVox(flowID: original.id),
            lookup: { $0 == live.id ? live : nil },
            fallback: { live }
        )

        live.name = "Edited Later"
        live.locationPolicy.precision = .city

        XCTAssertEqual(snapshot, original)
        XCTAssertEqual(snapshot?.locationPolicy.precision, .exact)
        XCTAssertEqual(snapshot?.name, "Original")
        XCTAssertNil(RecordingCompletionMode.presetSnapshot(
            for: .captureDraft(attachAudio: false),
            lookup: { _ in live },
            fallback: { live }
        ))

        let draftVoicePolicy = RecordingCompletionMode.voiceProcessingConfiguration(
            for: .captureDraft(attachAudio: false),
            selectedPreset: original
        )
        live.speakerDiarizationEnabled = true
        XCTAssertEqual(
            draftVoicePolicy,
            RecordingVoiceProcessingConfiguration(
                presetID: "custom",
                speakerDiarizationEnabled: false
            )
        )
        XCTAssertNil(RecordingCompletionMode.voiceProcessingConfiguration(
            for: .keyboardTranscription,
            selectedPreset: original
        ))
    }

    func testSegmentHandoffSnapshotPreservesDraftSessionAndPresetIdentity() {
        let draftID = UUID()
        let sessionID = UUID()
        let preset = CapturePreset(id: "snapshot", name: "Snapshot", symbolName: "mic")

        let snapshot = PersistentRecorder.handoffSnapshot(
            draftRequestID: draftID,
            liveSessionID: sessionID,
            presetSnapshot: preset,
            voiceProcessingConfiguration: RecordingVoiceProcessingConfiguration(
                presetID: preset.id,
                speakerDiarizationEnabled: true
            )
        )

        XCTAssertEqual(snapshot.draftRequestID, draftID)
        XCTAssertEqual(snapshot.liveSessionID, sessionID)
        XCTAssertEqual(snapshot.presetSnapshot, preset)
        XCTAssertEqual(snapshot.voiceProcessingConfiguration?.presetID, preset.id)
        XCTAssertEqual(snapshot.voiceProcessingConfiguration?.speakerDiarizationEnabled, true)
    }

    func testNonKeyboardExternalCommandStillRunsItsPreset() {
        let command = RecordingCommand(
            requestId: "live-activity",
            action: .startSegment,
            flowId: "custom",
            origin: .liveActivity
        )

        XCTAssertEqual(
            RecordingCompletionMode.completionMode(
                forExternalCommand: command,
                fallbackFlowID: "general"
            ),
            .runVox(flowID: "custom")
        )
    }

    // MARK: - Persisted recording result mode (`capture.voice.defaultResult.v1`)

    func testAbsentPersistedResultModeDefaultsToDraft() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Key absent (fresh installs and pre-2.8 upgrades) → "Add to Draft".
        XCTAssertEqual(
            QuickCaptureView.externallyRequestedVoiceRecordingMode(defaults: defaults),
            .draft
        )
        XCTAssertEqual(
            QuickCaptureView.completionMode(for: .draft, attachAudio: false, flowID: "general"),
            .captureDraft(attachAudio: false)
        )
    }

    func testPersistedSendImmediatelyModeFlowsIntoCompletionMode() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            CaptureRecordingMode.preset.rawValue,
            forKey: CapturePreferenceKeys.defaultRecordingResultMode
        )

        // The Shortcuts "Record a Capture" path must honor a persisted
        // "Send Immediately" choice instead of forcing the draft flow.
        let mode = QuickCaptureView.externallyRequestedVoiceRecordingMode(defaults: defaults)
        XCTAssertEqual(mode, .preset)
        XCTAssertEqual(
            QuickCaptureView.completionMode(for: mode, attachAudio: false, flowID: "general"),
            .runVox(flowID: "general")
        )
    }

    func testPersistedDraftModeFlowsIntoCompletionModeWithAttachAudio() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            CaptureRecordingMode.draft.rawValue,
            forKey: CapturePreferenceKeys.defaultRecordingResultMode
        )

        let mode = QuickCaptureView.externallyRequestedVoiceRecordingMode(defaults: defaults)
        XCTAssertEqual(mode, .draft)
        XCTAssertEqual(
            QuickCaptureView.completionMode(for: mode, attachAudio: true, flowID: "general"),
            .captureDraft(attachAudio: true)
        )
    }

    func testInvalidPersistedResultModeFallsBackToDraft() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            "unknown-mode",
            forKey: CapturePreferenceKeys.defaultRecordingResultMode
        )

        XCTAssertEqual(
            QuickCaptureView.externallyRequestedVoiceRecordingMode(defaults: defaults),
            .draft
        )
    }

    func testPersistedResultModeRoundTripsThroughRawValue() {
        // The persisted payload is the enum's String raw value, so values
        // written by the details-bar picker resolve back to the same mode.
        for mode in CaptureRecordingMode.allCases {
            XCTAssertEqual(CaptureRecordingMode(persistedRawValue: mode.rawValue), mode)
        }
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "test.recording-completion-mode.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suiteName)), suiteName)
    }
}

final class DraftRecordingAudioDefaultTests: XCTestCase {
    func testDraftRecordingKeepsAudioWhenPresetSavesIt() {
        XCTAssertTrue(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .alongsideTranscript, override: nil))
        XCTAssertTrue(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .attachmentsFolder, override: nil))
        XCTAssertFalse(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .off, override: nil))
    }

    func testAudioSwitchOverridesThePreset() {
        XCTAssertFalse(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .alongsideTranscript, override: false))
        XCTAssertTrue(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .off, override: true))
    }
}

/// Route switch "Transcribe Recordings" (#163): only route deliveries skip
/// speech-to-text; dictation modes always produce text.
final class RouteTranscriptionSwitchTests: XCTestCase {
    private func preset(transcribing: Bool) -> CapturePreset {
        var preset = CapturePreset(id: "field-audio", name: "Field Audio", symbolName: "waveform")
        preset.transcriptionEnabled = transcribing
        return preset
    }

    func test_routeWithTranscriptionOffSkipsTranscription() {
        XCTAssertFalse(PersistentRecorder.segmentTranscribes(
            completionMode: .runVox(flowID: "field-audio"),
            presetSnapshot: preset(transcribing: false)
        ))
    }

    func test_routeWithTranscriptionOnTranscribes() {
        XCTAssertTrue(PersistentRecorder.segmentTranscribes(
            completionMode: .runVox(flowID: "field-audio"),
            presetSnapshot: preset(transcribing: true)
        ))
    }

    func test_dictationModesAlwaysTranscribe() {
        for mode: RecordingCompletionMode in [.keyboardTranscription, .captureDraft(attachAudio: false)] {
            XCTAssertTrue(PersistentRecorder.segmentTranscribes(
                completionMode: mode,
                presetSnapshot: preset(transcribing: false),
                draftRoute: preset(transcribing: false)
            ), "\(mode)")
        }
    }

    func test_draftWithAttachedAudioFollowsRouteSwitch() {
        XCTAssertFalse(PersistentRecorder.segmentTranscribes(
            completionMode: .captureDraft(attachAudio: true),
            presetSnapshot: nil,
            draftRoute: preset(transcribing: false)
        ))
        XCTAssertTrue(PersistentRecorder.segmentTranscribes(
            completionMode: .captureDraft(attachAudio: true),
            presetSnapshot: nil,
            draftRoute: preset(transcribing: true)
        ))
        XCTAssertTrue(PersistentRecorder.segmentTranscribes(
            completionMode: .captureDraft(attachAudio: true),
            presetSnapshot: nil,
            draftRoute: nil
        ))
    }

    func test_draftKeepsAudioWhenRouteTranscriptionIsOff() {
        XCTAssertTrue(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .off, presetTranscribes: false, override: nil))
        XCTAssertFalse(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .off, presetTranscribes: true, override: nil))
        // An explicit per-take choice still wins.
        XCTAssertFalse(QuickCaptureView.draftRecordingAttachesAudio(
            presetAudioSaveMode: .off, presetTranscribes: false, override: false))
    }

    func test_audioOnlyResultIsEmpty() {
        XCTAssertEqual(PersistentRecorder.audioOnlyResult(modelId: "m", language: "en").text, "")
    }

    func test_missingSnapshotOrModeTranscribes() {
        XCTAssertTrue(PersistentRecorder.segmentTranscribes(completionMode: .runVox(flowID: "x"), presetSnapshot: nil))
        XCTAssertTrue(PersistentRecorder.segmentTranscribes(completionMode: nil, presetSnapshot: preset(transcribing: false)))
    }
}

/// Per-route Recording Quality (#163): the route's override decides the kept
/// file of route and draft recordings; dictation has none.
final class RouteRecordingQualityOverrideTests: XCTestCase {
    private func preset(quality: RecordingQuality?) -> CapturePreset {
        var preset = CapturePreset(id: "field-audio", name: "Field Audio", symbolName: "waveform")
        preset.recordingQuality = quality
        return preset
    }

    func test_routeDeliveryUsesTheRouteOverride() {
        XCTAssertEqual(PersistentRecorder.segmentRecordingQualityOverride(
            completionMode: .runVox(flowID: "field-audio"),
            presetSnapshot: preset(quality: .lossless)
        ), .lossless)
        XCTAssertNil(PersistentRecorder.segmentRecordingQualityOverride(
            completionMode: .runVox(flowID: "field-audio"),
            presetSnapshot: preset(quality: nil)
        ), "Use Default follows Settings › Recording Quality")
    }

    func test_draftUsesItsRoute() {
        XCTAssertEqual(PersistentRecorder.segmentRecordingQualityOverride(
            completionMode: .captureDraft(attachAudio: true),
            presetSnapshot: nil,
            draftRoute: preset(quality: .high)
        ), .high)
    }

    /// A one-shot route's quality must not outlive its take when Keyboard
    /// Listening takes over the running session.
    @MainActor
    func test_turningOnKeyboardListeningDropsTheRouteOverride() throws {
        let recorder = PersistentRecorder(
            transcriptStore: TranscriptStore(),
            usageTracker: UsageTracker(defaults: try XCTUnwrap(UserDefaults(suiteName: "RouteQuality-\(UUID().uuidString)"))),
            transcriptionService: AppTranscriptionServices.shared,
            captureDraftEventHandler: { _ in false }
        )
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
        // A temporary session opened at a route's Lossless override.
        recorder.isListening = true
        recorder.listeningRecordingQualityOverride = .lossless

        // Another one-shot start keeps the session's override...
        XCTAssertTrue(recorder.startListening(persistPreference: false))
        XCTAssertEqual(recorder.listeningRecordingQualityOverride, .lossless)

        // ...but turning on Keyboard Listening returns to the app-wide quality.
        XCTAssertTrue(recorder.startListening(persistPreference: true))
        XCTAssertNil(recorder.listeningRecordingQualityOverride)
    }

    /// Turning on Keyboard Listening (app-wide Speech) mid-take must not cut
    /// a High route's kept file; the pre-roll returns to Speech once it closes.
    @MainActor
    func test_highRouteTakeKeepsRecordingUntilItsFileCloses() throws {
        let recorder = PersistentRecorder(
            transcriptStore: TranscriptStore(),
            usageTracker: UsageTracker(defaults: try XCTUnwrap(UserDefaults(suiteName: "RouteQualityTake-\(UUID().uuidString)"))),
            transcriptionService: AppTranscriptionServices.shared,
            captureDraftEventHandler: { _ in false }
        )
        let defaults = AppConstants.sharedDefaults
        let savedQuality = defaults?.object(forKey: RecordingQuality.defaultsKey)
        let savedAutoListen = defaults?.object(forKey: AppConstants.autoListenEnabledKey)
        defer {
            recorder.isListening = false
            for (key, value) in [(RecordingQuality.defaultsKey, savedQuality), (AppConstants.autoListenEnabledKey, savedAutoListen)] {
                if let value { defaults?.set(value, forKey: key) } else { defaults?.removeObject(forKey: key) }
            }
        }
        RecordingQuality.save(.speech, to: defaults)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("route-quality-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try KeptAudioFileWriter(url: url, quality: .high)
        recorder.isListening = true
        recorder.listeningRecordingQualityOverride = .high
        recorder.installKeptAudioWriterForTesting(writer, inputSampleRate: 48_000)
        XCTAssertTrue(recorder.keptAudioStateForTesting.preRollActive)

        XCTAssertTrue(recorder.startListening(persistPreference: true))
        XCTAssertNil(recorder.listeningRecordingQualityOverride)
        let during = recorder.keptAudioStateForTesting
        XCTAssertTrue(during.writerOpen, "the take in progress keeps its kept file")
        XCTAssertTrue(during.preRollActive, "the tap feeds the kept file only while the pre-roll exists")

        recorder.discardKeptAudioForTesting()
        let after = recorder.keptAudioStateForTesting
        XCTAssertFalse(after.writerOpen)
        XCTAssertFalse(after.preRollActive, "idle listening goes back to Speech, which keeps no pre-roll")
    }

    func test_keyboardDictationHasNoOverride() {
        XCTAssertNil(PersistentRecorder.segmentRecordingQualityOverride(
            completionMode: .keyboardTranscription,
            presetSnapshot: preset(quality: .lossless),
            draftRoute: preset(quality: .lossless)
        ))
        XCTAssertNil(PersistentRecorder.segmentRecordingQualityOverride(
            completionMode: nil,
            presetSnapshot: preset(quality: .lossless)
        ))
    }
}
