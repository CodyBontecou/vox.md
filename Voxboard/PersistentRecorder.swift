import AVFoundation
import Foundation
import os.log
import UIKit
import VoxboardShared
import WidgetKit

private let log = KeyboardDebugLog.shared
private let osLog = Logger(subsystem: "bontecou.Voxboard", category: "PersistentRecorder")

/// Emitted when a configured transcript export succeeds or fails.
struct FileExportEvent: Equatable {
    enum Result: Equatable {
        case success(URL)
        case failure(String)
    }

    let id = UUID()
    let result: Result
}

private enum ConfiguredRecordingDeliveryResult: Sendable, Equatable {
    case delivered
    case deferred
    case failed

    var completedRecordingJob: Bool {
        self != .failed
    }

    var offersSentUndo: Bool {
        self == .delivered
    }
}

enum RecordingCompletionMode: Equatable, Sendable {
    /// Return text to the Vox.md keyboard without running a Capture Preset.
    case keyboardTranscription
    case captureDraft(attachAudio: Bool)
    case runVox(flowID: String)

    var flowID: String? {
        guard case .runVox(let flowID) = self else { return nil }
        return flowID
    }

    /// Pure display projection; unlike delivery resolution, this must never
    /// look up today's preset or substitute the composer's selected name.
    func originDisplay(presetSnapshot: CapturePreset?) -> QuickCapturePresetRecordingDisplay? {
        switch self {
        case .keyboardTranscription: return nil
        case .captureDraft: return .draft
        case .runVox:
            return .preset(id: presetSnapshot?.id, name: presetSnapshot?.visibleName)
        }
    }

    var recordingJobDelivery: RecordingJobDelivery {
        switch self {
        case .keyboardTranscription:
            return .keyboard(requestID: "")
        case .captureDraft(let attachAudio):
            return .captureDraft(attachAudio: attachAudio)
        case .runVox(let flowID):
            return .preset(CapturePresetStore.flow(id: flowID) ?? CapturePresetStore.selectedFlow())
        }
    }

    init?(jobDelivery: RecordingJobDelivery) {
        switch jobDelivery {
        case .keyboard:
            self = .keyboardTranscription
        case .captureDraft(let attachAudio):
            self = .captureDraft(attachAudio: attachAudio)
        case .preset(let flow):
            self = .runVox(flowID: flow.id)
        case .clipboard, .recovery:
            return nil
        }
    }

    /// Only immutable Preset delivery can release the composer's preset while
    /// processing. Draft delivery still writes into that composer, and keyboard
    /// work remains an interactive owner rather than a background Preset run.
    var blocksCapturePresetSelectionDuringProcessing: Bool {
        if case .runVox = self { return false }
        return true
    }

    var defaultCommandOrigin: RecordingCommand.Origin {
        switch self {
        case .keyboardTranscription:
            return .keyboardExtension
        case .captureDraft:
            return .inAppDraft
        case .runVox:
            return .inAppImmediate
        }
    }

    func commandOrigin(
        overriding requestedOrigin: RecordingCommand.Origin?
    ) -> RecordingCommand.Origin {
        requestedOrigin ?? defaultCommandOrigin
    }

    /// Draft recordings always render live speech in the composer. Immediate
    /// Preset recordings do so only when started from the visible in-app UI;
    /// Watch, widget, Shortcut, Live Activity, and keyboard captures must not
    /// temporarily rewrite an unrelated open draft.
    func previewsLiveTranscriptInComposer(
        commandOrigin: RecordingCommand.Origin?
    ) -> Bool {
        switch self {
        case .captureDraft:
            return true
        case .runVox:
            return commandOrigin == .inAppImmediate
        case .keyboardTranscription:
            return false
        }
    }

    /// IPC segments do not have an app-owned completion mode assigned before
    /// their start command arrives. Modern keyboard commands carry the selected
    /// Preset explicitly; older commands remain transcription-only.
    static func completionMode(
        forExternalCommand command: RecordingCommand,
        fallbackFlowID: String
    ) -> RecordingCompletionMode {
        switch command.origin {
        case .keyboardExtension:
            guard let flowID = command.flowId, !flowID.isEmpty else {
                return .keyboardTranscription
            }
            return .runVox(flowID: flowID)
        case nil:
            // Commands from keyboard builds predating `origin` remain insertion-only.
            return .keyboardTranscription
        case .inAppDraft, .inAppImmediate, .quickRecord, .liveActivity, .watch:
            return .runVox(flowID: command.flowId ?? fallbackFlowID)
        }
    }

    static func presetSnapshot(
        for completionMode: RecordingCompletionMode,
        lookup: (String) -> CapturePreset?,
        fallback: () -> CapturePreset
    ) -> CapturePreset? {
        guard let flowID = completionMode.flowID else { return nil }
        return lookup(flowID) ?? fallback()
    }

    static func voiceProcessingConfiguration(
        for completionMode: RecordingCompletionMode,
        selectedPreset: CapturePreset?
    ) -> RecordingVoiceProcessingConfiguration? {
        switch completionMode {
        case .keyboardTranscription:
            return nil
        case .captureDraft:
            return selectedPreset.map(RecordingVoiceProcessingConfiguration.init(preset:))
        case .runVox:
            // Preset delivery derives from its immutable delivery snapshot.
            return nil
        }
    }
}

enum CaptureDraftRecordingEvent: Sendable {
    case origin(
        source: CaptureSource,
        locationOutcome: CaptureLocationOutcome?,
        profileSnapshot: CapturePresetProfile
    )
    case clearOrigin(profileID: String)
    /// `recordingStartedAt` names the staged file's `{timestamp}`; nil for
    /// imports, which fall back to the staging time.
    case audio(URL, draftRequestID: UUID?, deliveryID: UUID, recordingStartedAt: Date?)
    case liveTranscript(sessionID: UUID, finalizedText: String, volatileText: String?)
    case cancelLiveTranscript(sessionID: UUID)
    case transcript(String, draftRequestID: UUID?, liveSessionID: UUID?, deliveryID: UUID)
}

typealias CaptureDraftRecordingEventHandler = @MainActor @Sendable (CaptureDraftRecordingEvent) async -> Bool

struct RecordingSegmentHandoffSnapshot: Equatable, Sendable {
    let draftRequestID: UUID?
    let liveSessionID: UUID?
    let presetSnapshot: CapturePreset?
    let voiceProcessingConfiguration: RecordingVoiceProcessingConfiguration?
}

/// iOS's legacy direct voice-note route. Unified Capture stages its own named
/// asset earlier; imported user media deliberately keeps its existing naming.
enum IOSLegacyVoiceAudioDelivery {
    /// `{timestamp}` is the recording start; the transcript date (when
    /// transcription finished) is only the fallback for legacy queued jobs.
    static func audioFilenameContext(
        transcript: Transcript,
        flowSnapshot: CapturePreset,
        originalAudioFilename: String,
        captureSource: CaptureSource,
        recordingStartedAt: Date? = nil
    ) -> CapturePresetAudioFilenameContext? {
        guard captureSource != .fileImport else { return nil }
        return CapturePresetAudioFilenameContext(
            identifier: transcript.id.uuidString,
            createdAt: recordingStartedAt ?? transcript.date,
            presetName: flowSnapshot.visibleName ?? "",
            originalFilename: originalAudioFilename
        )
    }

    @discardableResult
    static func deliver(
        sourceAudioURL: URL,
        transcriptFileURL: URL,
        flowSnapshot: CapturePreset,
        transcript: Transcript,
        originalAudioFilename: String,
        captureSource: CaptureSource,
        recordingStartedAt: Date? = nil,
        transcriptFolderScopeURL: URL? = nil,
        previouslyExportedURL: URL? = nil,
        audioReferenceAlreadyAttached: Bool = false,
        audioDeliveryTransactionDirectoryURL: URL? = nil,
        audioReferenceDeliveryTransactionDirectoryURL: URL? = nil,
        checkpointExport: @escaping CheckpointedAudioDelivery.ExportCheckpoint,
        checkpointReference: @escaping CheckpointedAudioDelivery.ReferenceCheckpoint
    ) async throws -> URL? {
        try await CheckpointedAudioDelivery.deliver(
            sourceAudioURL: sourceAudioURL,
            transcriptFileURL: transcriptFileURL,
            flow: flowSnapshot,
            transcriptFolderScopeURL: transcriptFolderScopeURL,
            previouslyExportedURL: previouslyExportedURL,
            audioReferenceAlreadyAttached: audioReferenceAlreadyAttached,
            audioDeliveryTransactionDirectoryURL: audioDeliveryTransactionDirectoryURL,
            audioReferenceDeliveryTransactionDirectoryURL: audioReferenceDeliveryTransactionDirectoryURL,
            audioFilenameContext: audioFilenameContext(
                transcript: transcript,
                flowSnapshot: flowSnapshot,
                originalAudioFilename: originalAudioFilename,
                captureSource: captureSource,
                recordingStartedAt: recordingStartedAt
            ),
            checkpointExport: checkpointExport,
            checkpointReference: checkpointReference
        )
    }
}

/// Always-on audio recorder that captures microphone input into a circular buffer.
///
/// The keyboard extension controls transcription segments via IPC commands:
/// - `startSegment`: marks the beginning of a transcription segment
/// - `pauseInAppSegment` / `resumeInAppSegment`: exclude a paused interval
///   from the journal, live transcription, VAD, duration, and extraction
/// - `stopSegment`: extracts the recorded ranges (pauses excluded), transcribes them
///
/// The app only needs to be opened once to start listening. After that, the user
/// never leaves their current app — everything is controlled from the keyboard.
@Observable
final class PersistentRecorder {

    /// The recorder instance owned by the running app scene. App Intents such
    /// as the recording toggle (Shortcuts, Apple Pencil squeeze, Action Button)
    /// perform inside the app process and use this reference to start or stop
    /// a segment in place — without activating the scene. Weak so a replaced
    /// instance from a scene rebuild never leaks through this handle.
    static weak var active: PersistentRecorder?

    /// Deadline for the optional on-device model routing calls during export
    /// (Smart Folders, Auto-Organize). Routing must never hang delivery behind
    /// a stalled FoundationModels session; on timeout the export proceeds with
    /// the configured folder (#11).
    private static let exportRoutingTimeout: TimeInterval = 30

    #if DEBUG
    private static let runtimeQueuePauseAfterClaimArgument =
        "--runtime-queue-pause-after-claim"
    /// UI tests on a simulator without speech recognition (#207): each
    /// claimed draft job takes 3 s, then delivers "Background take <n>."
    /// through the regular draft delivery path.
    private static let runtimeQueueSyntheticTranscriptsArgument =
        "--runtime-queue-synthetic-transcripts"
    private var syntheticTranscriptCount = 0
    #endif

    // MARK: - Public State

    var isListening: Bool = false
    var isSegmentActive: Bool = false
    var isTranscribing: Bool = false
    var isResolvingLocation: Bool = false
    /// Includes import conversion/handoff before transcription flags turn on.
    /// Observed live by the composer, including App-level external launches.
    /// An unclaimed queue drain is intentionally excluded: the app schedules an
    /// empty drain during launch, before a pending Lock Screen recording runs.
    var ownsCaptureRoute: Bool {
        isSegmentActive || isTranscribing || isResolvingLocation
            || recordingQueue.ownsCaptureRoute
    }

    /// Whether the composer can start the next in-app recording now (#207).
    /// Earlier app recordings keep transcribing and saving in the durable
    /// queue meanwhile, several at once if needed; their transcripts find
    /// their own place in the note. Keyboard dictation, file imports and
    /// origin lookups still run one at a time.
    var canStartAppRecording: Bool {
        !isSegmentActive && !isResolvingLocation
            && !(isTranscribing && !isAppRecordingTranscribing)
            && !recordingQueue.hasCaptureLease
    }

    /// The running in-app recording's capture session: the ID its queued
    /// transcript is delivered with.
    var appRecordingSessionID: UUID? {
        isAppRecordingSegmentActive ? liveCaptureSessionID : nil
    }

    /// A finished Quick Record no longer owns the composer's preset after its
    /// immutable queue job is durable. Keep broader capture actions serialized
    /// through `ownsCaptureRoute`, while allowing the user to choose the preset
    /// for their next capture during independent transcription and export.
    var blocksCapturePresetSelection: Bool {
        if isSegmentActive || isResolvingLocation
            || recordingQueue.blocksCapturePresetSelection {
            return true
        }
        guard isTranscribing else { return false }
        return transcribingCompletionMode?.blocksCapturePresetSelectionDuringProcessing ?? true
    }
    var segmentDuration: TimeInterval = 0
    /// Backend-reported progress for the active ASR request. Preparing and
    /// unsupported backends intentionally have no exact fraction.
    var transcriptionProgress: TranscriptionProgress?
    var lastError: String?
    /// Set by `startListening` when a Stereo or Spatial Audio take can't
    /// record the layout that was chosen; shown when the take starts.
    private var pendingInputNotice: String?
    /// The backend-preparation failure that `startListening` reports in the
    /// background. It concerns transcribing *this* recording, so discarding
    /// the recording also clears it instead of surfacing a stale
    /// "Apple Speech is unavailable" banner on the composer afterwards.
    private var lastBackendPreparationError: String?
    private var discardedSegmentCount = 0

    /// Keyboard recordings share this recorder but are not app-owned Capture
    /// recordings. Keep the app mic UI independent from the keyboard mic UI.
    var isAppRecordingSegmentActive: Bool {
        isSegmentActive
            && segmentOrigin != .keyboardExtension
            && segmentCompletionMode != .keyboardTranscription
    }

    /// Whether the running take will be transcribed. False on a route with
    /// "Transcribe Recordings" off, so the composer can say it records audio only.
    var activeSegmentTranscribes: Bool {
        Self.segmentTranscribes(
            completionMode: segmentCompletionMode,
            presetSnapshot: segmentPresetSnapshot,
            draftRoute: Self.draftRoute(for: segmentVoiceProcessingConfiguration)
        )
    }

    var isAppRecordingTranscribing: Bool {
        isTranscribing
            && transcribingCommandOrigin != .keyboardExtension
            && transcribingCompletionMode != .keyboardTranscription
    }

    /// Read-only identity for the recording that actually owns the subtitle.
    /// Segment identity disappears on cancel/clear; transcription retains its
    /// own origin through stop/queue handoff and drops it when processing ends.
    var appRecordingOriginDisplay: QuickCapturePresetRecordingDisplay? {
        if isAppRecordingSegmentActive {
            return segmentCompletionMode?.originDisplay(presetSnapshot: segmentPresetSnapshot)
        }
        return isTranscribing ? transcribingOriginDisplay : nil
    }

    /// Last transcription result from an in-app recording. Observable for UI display.
    var lastTranscriptionResult: String?
    var lastSpeakerDiarizationSkipReason: SpeakerDiarizationSkipReason?

    // MARK: Live recording surface

    /// Finalized live Apple Speech phrases for the active app recording (both
    /// result modes), each stamped with its approximate recording offset.
    private(set) var liveTranscriptLines: [CaptureLiveTranscriptLine] = []
    /// Tentative words still being recognized after the last finalized phrase.
    private(set) var liveTranscriptVolatileText = ""
    /// Distinct speakers found by the incremental on-device pass, when the
    /// Route opted in to speaker identification.
    private(set) var liveSpeakerCount = 0
    /// True once the live Apple Speech session has delivered an update.
    private(set) var isLiveTranscriptionStreaming = false
    private var liveTranscriptConsumedFinalized = ""
    private var liveTranscriptPendingStart: TimeInterval?
    private var liveSpeakerSpans: [LiveSpeakerSpan] = []
    private var liveSpeakerDiarizationTask: Task<Void, Never>?
    /// Set when a Route's optional on-device processing could not run and the
    /// raw transcript was delivered instead (Signal "Offline processing").
    var lastRouteProgress: CaptureRouteProgress?
    /// Guards `processPendingRouteSummaries` against overlapping runs.
    var isProcessingPendingRouteSummaries = false

    /// Updated every time a configured transcript export succeeds or fails.
    var lastFileExportEvent: FileExportEvent?

    /// Updated every time an opt-in URL delivery succeeds or fails. Independent
    /// of `lastFileExportEvent`: a URL failure never marks the recording failed.
    var lastURLDeliveryEvent: URLDeliveryEvent?

    /// A successful in-app immediate recording can be restored into the
    /// composer for the same five-second window as a regular Capture send.
    private(set) var lastSentAudioUndoSnapshot: SentCaptureUndoSnapshot?

    /// Changes when a voice note recorded in the app reached its destination
    /// while the app was frontmost: a success the user saw, which the capture
    /// screen may follow with the App Store review prompt.
    private(set) var lastInAppVoiceNoteDeliveryID: UUID?

    /// Transfers cache cleanup to the visible Capture UI. If no UI consumes
    /// the event, the recorder expires it independently.
    @MainActor
    func consumeSentAudioUndoSnapshot(id: UUID) -> SentCaptureUndoSnapshot? {
        guard lastSentAudioUndoSnapshot?.id == id else { return nil }
        let snapshot = lastSentAudioUndoSnapshot
        lastSentAudioUndoSnapshot = nil
        return snapshot
    }

    // MARK: - Audio Engine

    private var audioEngine: AVAudioEngine?

    /// Circular buffer: 10 minutes at 16 kHz mono = 9,600,000 samples ≈ 38 MB
    private let circularBuffer: CircularAudioBuffer

    /// Target sample rate for whisper.cpp
    private let whisperSampleRate: Double = 16_000

    // MARK: - Cached Model

    /// Preparation state for the shared system/local transcription dispatcher.
    private var isPreloadingModel: Bool = false

    /// True once this listening session has started preparing speech. A
    /// session an audio-only take opened stays false (#233).
    private(set) var hasPreparedSpeechForListening = false

    // MARK: - Segment Tracking

    /// Absolute sample index where the current segment starts (in the circular buffer).
    private var segmentStartIndex: Int64 = 0
    private var segmentRequestId: String?
    private var segmentModelId: String?
    private var segmentLanguage: String?
    private var segmentFlowId: String?
    private var segmentCompletionMode: RecordingCompletionMode?
    private var segmentPresetSnapshot: CapturePreset?
    private var segmentVoiceProcessingConfiguration: RecordingVoiceProcessingConfiguration?
    /// The route's Recording Quality override for the one-shot recording that
    /// started this listening session (nil uses Settings › Recording Quality).
    /// Chosen before listening starts so the session, stereo and pre-roll
    /// match the route; cleared when listening stops.
    /// Internal (not private) only so tests can seed a session's override.
    var listeningRecordingQualityOverride: RecordingQuality?
    private var segmentOrigin: RecordingCommand.Origin?
    private var transcribingCompletionMode: RecordingCompletionMode? {
        didSet {
            if transcribingCompletionMode == nil { transcribingOriginDisplay = nil }
        }
    }
    private var transcribingCommandOrigin: RecordingCommand.Origin?
    private var transcribingOriginDisplay: QuickCapturePresetRecordingDisplay?
    private var segmentDraftRequestID: UUID?
    /// True while the active in-app segment is paused. Paused intervals are
    /// excluded from the journal, the live transcription feed, the duration
    /// clock, and the extracted audio so one note can be gathered in pieces.
    var isSegmentPaused = false
    private var segmentPauseStartIndex: Int64?
    private var segmentPausedRanges: [(start: Int64, end: Int64)] = []
    /// Recording time accumulated before the current pause; the duration
    /// timer adds the running interval on top of this base.
    private var segmentElapsedBeforePause: TimeInterval = 0
    private let segmentJournalLock = NSLock()
    private let segmentJournalWriteQueue = DispatchQueue(
        label: "bontecou.Voxboard.active-recording-journal",
        qos: .utility
    )
    /// Journal gate for paused segments. Guarded by `segmentJournalLock` so
    /// the real-time tap never journals paused audio.
    private var journalPaused = false
    private var segmentJournalWriter: IncrementalWAVWriter?
    /// Kept recording at the user's Recording quality (High / Lossless).
    /// Guarded by `segmentJournalLock`; nil for Speech, where the 16 kHz
    /// journal is the kept audio as before.
    private var keptAudioWriter: KeptAudioFileWriter?
    /// Spatial Audio capture (#133), non-nil while a one-shot High/Lossless
    /// take records through AVCaptureSession instead of the engine tap. It
    /// feeds the same 16 kHz journal and writes its own kept `.mp4`.
    private var spatialRecording: SpatialTakeRecording?
    /// True when the running Spatial capture set up the audio session itself.
    /// The segment re-assert then leaves the category alone: re-applying the
    /// app's own would put the mics back in their single-mic setup.
    private var spatialSessionAutoConfigured = false
    /// Raw (hardware-rate, channel 0) microphone history so the kept file gets
    /// the same pre-roll as the 16 kHz journal. Guarded by `segmentJournalLock`.
    /// nil while Speech is selected. While idle the tap only copies samples
    /// into this fixed ring: no resampling, no allocation. 48 kHz conversion
    /// runs on the write queue, and only while a take is recording.
    private var keptAudioPreRoll: CircularAudioBuffer?
    /// Sample rate of `keptAudioPreRoll` (the input node's rate).
    private var keptAudioPreRollSampleRate: Double = 0
    /// Channels in `keptAudioPreRoll` and the kept file: 2 while the tap
    /// captures stereo from the built-in mics (samples interleaved L R), else 1.
    private var keptAudioPreRollChannelCount = 1
    /// True when the current tap was installed with stereo built-in mic input.
    private var stereoInputActive = false
    /// Session configuration chosen when listening started (standard, or a
    /// High/Lossless recording's AirPods and Natural options). Re-applied at
    /// each segment start so the re-assert doesn't drop those options.
    private var activeSessionConfiguration = RecordingAudioSessionConfiguration.standard
    /// The stereo tap's scratch buffer, kept to report dual-mono frames.
    private var activeStereoScratch: StereoInterleaveScratch?
    /// Pre-roll plus headroom for the main-queue hop before the journal opens.
    private var keptAudioPreRollSeconds: Double { preRollSeconds + 2 }
    private var segmentStartedAt: TimeInterval = 0
    /// Wall-clock moment the current take began. Unlike `segmentStartedAt`,
    /// which restarts on every resume to drive the elapsed timer, pause and
    /// resume never touch this: it is the single source of every app
    /// recording's `{timestamp}` audio filename token.
    var recordingTakeStartedAt: TimeInterval = 0

    /// The take's start as a date, or nil when no take has started.
    var recordingTakeStartDate: Date? { Self.recordingStartDate(recordingTakeStartedAt) }

    /// Converts a recording-start clock to a date; nil when unset.
    nonisolated static func recordingStartDate(_ startedAt: TimeInterval?) -> Date? {
        guard let startedAt, startedAt > 0 else { return nil }
        return Date(timeIntervalSince1970: startedAt)
    }
    private var liveTranscriptionSetupTask: Task<LiveSegmentTranscriptionCoordinator?, Never>?
    private var endOfSpeechSetupTask: Task<VoiceAutoStopCoordinator?, Never>?
    /// Non-nil while end-of-speech commits segments instead of ending the
    /// session (continuous dictation). Owns the wall-clock budget and the
    /// per-segment delivery identities for the commit-and-rearm loop.
    private var continuousDictationSession: ContinuousDictationSession?
    /// The start command whose identity (model, language, flow, origin)
    /// re-arms reuse, so a fresh auto-stop coordinator resolves the same
    /// capture path and end-of-speech action as the original arm.
    private var continuousDictationCommand: RecordingCommand?
    private var liveCaptureRequestId: String?
    private var liveCaptureComposerRequestId: String?
    private var liveCaptureSessionID: UUID?
    /// Retained after segment state is cleared so competing manual/VAD stop
    /// commands for the same request can be ignored while transcription runs.
    private var processingRequestId: String?
    private var progressRequestId: String?
    private var lastPublishedTranscriptionPercent: Int?

    /// Pre-roll: capture this many seconds before the user tapped Start.
    private let preRollSeconds: TimeInterval = 2.0

    // MARK: - Audio Level Metering

    /// Throttle audio level writes to ~12 times per second max.
    private var lastLevelWriteTime: TimeInterval = 0
    private let levelWriteInterval: TimeInterval = 1.0 / 12.0

    // MARK: - Timers

    private var durationTimer: Timer?
    private var listeningHeartbeatTimer: Timer?
    private var commandPollTimer: Timer?
    private var listeningStartedAt: TimeInterval?

    #if DEBUG
    /// Supplies a stable, microphone-free state for localized simulator screenshots.
    /// The launch argument is absent from production launches, so normal recording
    /// behavior and persisted user data are untouched.
    func configureLocalizationScreenshot(story: String?) {
        if story == "capture-states-c" {
            // Capture states C: a voice capture delivered as raw transcript
            // because its route's processing paused (no Apple Intelligence).
            lastRouteProgress = CaptureRouteProgress(
                transcriptID: UUID(),
                flowID: CapturePresetStore.selectedFlowId(),
                audioDuration: 119,
                engineName: "Parakeet",
                processingName: "Meeting summary",
                placementLabel: "## Notes"
            )
            return
        }
        guard story == "02-live-recording" || story == "05-live-recording" else { return }
        isListening = true
        isSegmentActive = true
        isTranscribing = false
        segmentDuration = 42
        segmentCompletionMode = .captureDraft(attachAudio: false)
        let requestID = "inapp-localization-preview"
        let sessionID = UUID()
        liveCaptureRequestId = requestID
        liveCaptureComposerRequestId = requestID
        liveCaptureSessionID = sessionID
        // The full-screen recording surface reads the recorder's own live
        // lines, so feed them too (not only the composer draft).
        // Store screenshots pass the frame's translated lines via -VoxSeedSamples.
        let finalized = SeedSamples.current.liveFinalized ?? String(localized: "Capture ideas as they arrive.")
        let volatile = SeedSamples.current.liveVolatile ?? String(localized: "Everything stays on this device.")
        recordLiveTranscript(finalized: finalized, volatile: volatile)
        guard let captureDraftEventHandler else { return }
        Task { @MainActor in
            _ = await captureDraftEventHandler(.liveTranscript(
                sessionID: sessionID,
                finalizedText: finalized,
                volatileText: volatile
            ))
        }
    }
    #endif

    /// Shared transcript store — injected so saved transcripts appear in the UI immediately.
    private let transcriptStore: TranscriptStore

    /// Shared Apple-first dispatcher used by recordings, imports, Quick Capture,
    /// Watch imports, and keyboard requests.
    private let transcriptionService: OnDeviceTranscriptionService

    /// Optional second pass for app-owned presets that identify speakers.
    /// Keyboard and draft transcription never invoke this service.
    private let speakerDiarizationService: SpeakerDiarizationService

    /// Offline-only loader for the explicitly downloaded Silero companion model.
    private let voiceActivityDetectionService: VoiceActivityDetectionService

    /// Delivers app-owned draft recordings and the ephemeral live preview for
    /// direct in-app immediate recordings into the Capture composer. Keyboard,
    /// Widget, Watch, and other external Preset runs bypass this callback.
    private let captureDraftEventHandler: CaptureDraftRecordingEventHandler?

    /// On-device LLM post-processor. Nil when the feature is disabled or the
    /// model hasn't been downloaded. When set, runs asynchronously after save
    /// to populate title/tags/category/cleanedText on the just-saved transcript.
    private let transcriptEnricher: TranscriptEnricher?

    /// Durable source-audio queue shared with the macOS implementation.
    private(set) var recordingQueue: RecordingJobQueue!

    /// Tracks cumulative usage for the free-tier paywall.
    private let usageTracker: UsageTracker

    /// Set to true when a transcription is blocked because the user has hit the free limit.
    /// Observed by Capture's inline recording controls to present the PaywallView.
    var needsUnlock: Bool = false

    // MARK: - One-shot recording sessions

    /// True when the current in-app/widget/shortcut recording started the audio
    /// engine only for this segment. When the segment stops, audio capture is
    /// torn down immediately so system haptics recover while transcription runs.
    private var shouldAutoStopListeningAfterCurrentRecording = false

    /// True after a one-shot recording has stopped capture but keeps the Live
    /// Activity around in a lightweight processing state until transcription ends.
    private var shouldEndLiveActivityAfterCurrentTranscription = false

    // MARK: - Init

    init(
        transcriptStore: TranscriptStore,
        usageTracker: UsageTracker,
        transcriptionService: OnDeviceTranscriptionService,
        speakerDiarizationService: SpeakerDiarizationService = SpeakerDiarizationService(),
        voiceActivityDetectionService: VoiceActivityDetectionService = VoiceActivityDetectionService(),
        captureDraftEventHandler: CaptureDraftRecordingEventHandler? = nil,
        transcriptEnricher: TranscriptEnricher? = nil,
        recordingJobStore: RecordingJobStore? = nil,
        circularBuffer: CircularAudioBuffer = CircularAudioBuffer(capacity: 16_000 * 60 * 10)
    ) {
        self.transcriptStore = transcriptStore
        self.usageTracker = usageTracker
        self.transcriptionService = transcriptionService
        self.speakerDiarizationService = speakerDiarizationService
        self.voiceActivityDetectionService = voiceActivityDetectionService
        self.captureDraftEventHandler = captureDraftEventHandler
        self.transcriptEnricher = transcriptEnricher
        self.circularBuffer = circularBuffer
        Self.active = self
        ensureRecordingsDirectory()

        let queueRoot = AppConstants.recordingJobsDirectoryURL
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("VoxboardRecordingJobs", isDirectory: true)
        let jobStore = recordingJobStore ?? RecordingJobStore(rootDirectoryURL: queueRoot)
        self.recordingQueue = RecordingJobQueue(store: jobStore) { [weak self] job, audioURL, progress in
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(
                PersistentRecorder.runtimeQueuePauseAfterClaimArgument
            ) {
                try await Task.sleep(for: .seconds(30))
                return RecordingJobExecutionResult()
            }
            if ProcessInfo.processInfo.arguments.contains(
                PersistentRecorder.runtimeQueueSyntheticTranscriptsArgument
            ) {
                try await Task.sleep(for: .seconds(3))
                guard let self else { throw CancellationError() }
                return try await self.deliverSyntheticTranscript(for: job)
            }
            #endif
            guard let self else { throw CancellationError() }
            return try await self.executeQueuedJob(job, audioURL: audioURL, onProgress: progress)
        }

        // Clear any stale listening state left over from a previous session.
        // If the app was killed/crashed while listening, the IPC file still says
        // isListening=true. Clearing it here ensures the keyboard extension won't
        // try to record against a non-existent recorder and time out after 30s.
        TranscriptionIPC.writeListeningState(ListeningState(
            isListening: false,
            lastHeartbeatAt: Date().timeIntervalSince1970
        ))
        TranscriptionIPC.clearStatus()
        TranscriptionIPC.clearCommand()
        TranscriptionIPC.clearAudioLevel()
        TranscriptionIPC.clearLiveTranscriptionState()
        TranscriptionIPC.postListeningStateNotification()
        WidgetCenter.shared.reloadTimelines(ofKind: "VoxboardRecordWidget")

        // A new recorder instance cannot own audio from the previous process.
        // Dismiss any orphaned/duplicate lock-screen activities before this
        // session optionally starts one fresh monitor.
        LiveActivityController.shared.end()
    }

    deinit {
        if Self.active === self {
            Self.active = nil
        }
        stopListening()
        unregisterCommandObserver()
    }

    // MARK: - Start / Stop Listening

    /// Start microphone capture.
    ///
    /// Persistent keyboard-listening sessions save the auto-listen preference so
    /// the recorder can restart when the app is reopened. One-shot recordings pass
    /// `persistPreference: false` so the app returns to a fully idle audio session.
    ///
    /// `stereoEligible` is true only for a one-shot recording that can keep its
    /// audio (not keyboard dictation or continuous dictation). Only those get
    /// stereo, high-quality AirPods recording and Natural sound. Everything
    /// else, including persistent keyboard listening, keeps today's mono input
    /// so dictation transcripts are unchanged.
    @discardableResult
    ///
    /// `recordingQuality` is the route's Recording Quality override for that
    /// one-shot recording; nil uses Settings › Recording Quality.
    ///
    /// `transcribes` is false for a one-shot recording on a route with
    /// "Transcribe Recordings" off: listening then prepares no speech
    /// recognition, so an audio-only take loads no model and shows no
    /// speech errors (#233).
    func startListening(
        persistPreference: Bool = true,
        stereoEligible: Bool = false,
        recordingQuality: RecordingQuality? = nil,
        transcribes: Bool = true
    ) -> Bool {
        guard !isListening else {
            log.log("[PersistentRecorder] Already listening")
            if persistPreference {
                shouldAutoStopListeningAfterCurrentRecording = false
                AppConstants.sharedDefaults?.set(true, forKey: AppConstants.autoListenEnabledKey)
                // Keyboard Listening takes over a one-shot route's session:
                // later takes follow Settings › Recording Quality again. The
                // take in progress keeps its route's writer.
                if listeningRecordingQualityOverride != nil {
                    listeningRecordingQualityOverride = nil
                    recordingQualityDidChange()
                }
                // Keyboard dictation always transcribes, so a session an
                // audio-only take opened prepares speech now.
                prepareSpeechForListening(transcribes: true)
            }
            return true
        }

        let session = AVAudioSession.sharedInstance()

        // Check permission
        let perm = session.recordPermission
        log.log("[PersistentRecorder] startListening — permission=\(perm == .granted ? "granted" : "other"), inputAvailable=\(session.isInputAvailable)")

        guard perm == .granted else {
            log.log("[PersistentRecorder] ❌ Mic permission not granted")
            lastError = String(localized: "Microphone permission required")
            return false
        }

        pendingInputNotice = nil
        listeningRecordingQualityOverride = recordingQuality
        let keptQuality = listeningRecordingQuality
        let stereoRequested = stereoEligible && StereoRecordingPreference.requestsStereo(
            quality: keptQuality,
            enabled: StereoRecordingPreference.load(from: AppConstants.sharedDefaults)
        )
        let requestedSession = RecordingAudioSessionConfiguration(KeptAudioInputOptions.forRecording(
            quality: keptQuality,
            eligible: stereoEligible,
            naturalEnabled: NaturalRecordingPreference.load(from: AppConstants.sharedDefaults),
            layout: RecordingChannelLayout.load(from: AppConstants.sharedDefaults)
        ))
        var stereoOutcome = StereoRecordingInput.Outcome.notRequested
        do {
            activeSessionConfiguration = try requestedSession.apply(to: session) { log.log($0) }
            try session.setActive(true)
            log.log("[PersistentRecorder] Session input: \(activeSessionConfiguration.describe()), bluetoothHighQuality=\(RecordingAudioSessionConfiguration.highQualityBluetoothActive(on: session).map(String.init) ?? "n/a")")
            // Stereo and Spatial Audio record from the built-in mics, also
            // with AirPods or a headset connected (they keep playing audio).
            if activeSessionConfiguration.prefersBuiltInMicrophone,
               let change = StereoRecordingInput.preferBuiltInMicrophone(session: session) {
                log.log("[PersistentRecorder] Built-in microphone: \(change)")
            }
            // Stereo from the built-in mics for High/Lossless. Falls back to
            // mono (never fails listening) on other inputs or devices.
            stereoOutcome = StereoRecordingInput.configure(session: session, requested: stereoRequested)
            log.log("[PersistentRecorder] Stereo input: \(stereoOutcome)")
            log.log("[PersistentRecorder] Audio session active — inputs=\(session.currentRoute.inputs.map { $0.portType.rawValue }), sampleRate=\(session.sampleRate), inputGain=\(session.inputGain)")
            if #available(iOS 17.0, *) {
                log.log("[PersistentRecorder] Input muted=\(AVAudioApplication.shared.isInputMuted)")
            }
        } catch {
            log.log("[PersistentRecorder] ❌ Session setup failed: \(error)")
            lastError = String(localized: "Audio session error")
            return false
        }

        // Spatial Audio (#133): only for a one-shot take that keeps its audio.
        // It records through AVCaptureSession instead of the engine; if it
        // can't start, the take records Stereo from the engine instead.
        var spatialFellBack = false
        var layoutRequested = stereoRequested
        if stereoEligible, keptQuality.supportsStereo,
           RecordingChannelLayout.load(from: AppConstants.sharedDefaults) == .spatial {
            if startSpatialListening() {
                return completeListeningStart(persistPreference: persistPreference, transcribes: transcribes)
            }
            layoutRequested = true
            // Only a device that can record Spatial Audio says it fell back
            // (a stored choice restored onto an older iPhone records Stereo).
            spatialFellBack = SpatialAudioCaptureSupport.current == .supported
            stereoOutcome = StereoRecordingInput.configure(session: session, requested: true)
            log.log("[PersistentRecorder] Stereo input (Spatial Audio fallback): \(stereoOutcome)")
        }

        // Set up AVAudioEngine
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        log.log("[PersistentRecorder] Input format: \(hwFormat.sampleRate) Hz, \(hwFormat.channelCount) ch")

        // Stereo only when it was configured and the input node really
        // delivers two channels; otherwise the take is mono as before.
        let keptChannelCount = StereoRecordingInput.keptChannelCount(
            outcome: stereoOutcome,
            inputNodeChannels: hwFormat.channelCount
        )
        if stereoOutcome.isStereo, keptChannelCount == 1 {
            log.log("[PersistentRecorder] Stereo input reported \(hwFormat.channelCount) ch; keeping mono")
        }
        pendingInputNotice = Self.channelLayoutNotice(
            layoutRequested: layoutRequested,
            spatialFellBack: spatialFellBack,
            keptChannelCount: keptChannelCount
        )

        // Create converter if needed (hardware format → 16kHz mono)
        let needsConversion = hwFormat.sampleRate != whisperSampleRate || hwFormat.channelCount != 1

        var converter: AVAudioConverter?
        var targetFormat: AVAudioFormat?

        if needsConversion {
            targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: whisperSampleRate,
                channels: 1,
                interleaved: false
            )
            if let tf = targetFormat {
                converter = AVAudioConverter(from: hwFormat, to: tf)
                // Stereo takes: the 16 kHz transcription stream averages both
                // channels. Any other multichannel input (USB, line in) keeps
                // the first-channel conversion it has always had.
                if keptChannelCount == 2 { converter?.downmix = true }
                log.log("[PersistentRecorder] Converter created: \(hwFormat.sampleRate)Hz → \(whisperSampleRate)Hz")
            }
        }

        // Reset buffer
        circularBuffer.reset()
        stereoInputActive = keptChannelCount == 2
        // Reused by the tap for interleaved stereo; no per-buffer allocation.
        let stereoScratch = keptChannelCount == 2 ? StereoInterleaveScratch() : nil
        activeStereoScratch = stereoScratch
        configureKeptAudioPreRoll(
            keptQuality,
            inputSampleRate: hwFormat.sampleRate,
            channelCount: keptChannelCount
        )
        let inputSampleRate = hwFormat.sampleRate

        // Install tap — capture audio and write to circular buffer
        let bufferSize: AVAudioFrameCount = 4096
        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }

            // Raw channel 0 for High/Lossless; in stereo, left and right
            // interleaved into a reused scratch buffer (a mono buffer after a
            // route change is duplicated to both sides so the take continues).
            // Only copied on if a kept recording or its pre-roll history is
            // active (see appendToSegmentJournal).
            let rawInput: UnsafeBufferPointer<Float>?
            let rawChannelCount: Int
            if let stereoScratch, let data = buffer.floatChannelData {
                let frames = Int(buffer.frameLength)
                rawInput = buffer.format.channelCount >= 2
                    ? stereoScratch.interleave(left: data[0], right: data[1], frames: frames)
                    : stereoScratch.duplicateMono(data[0], frames: frames)
                rawChannelCount = 2
            } else {
                rawInput = buffer.floatChannelData.map {
                    UnsafeBufferPointer(start: $0[0], count: Int(buffer.frameLength))
                }
                rawChannelCount = 1
            }
            func appendRaw(_ ptr: UnsafeBufferPointer<Float>) {
                self.appendToSegmentJournal(
                    ptr, rawInput: rawInput, rawSampleRate: inputSampleRate, rawChannelCount: rawChannelCount
                )
            }

            if let converter, let targetFormat {
                // Convert to 16kHz mono
                let ratio = self.whisperSampleRate / hwFormat.sampleRate
                let estimatedFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
                guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) else { return }

                var consumed = false
                converter.convert(to: outputBuffer, error: nil) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }

                if let floatData = outputBuffer.floatChannelData?[0], outputBuffer.frameLength > 0 {
                    let ptr = UnsafeBufferPointer(start: floatData, count: Int(outputBuffer.frameLength))
                    appendRaw(ptr)
                    self.writeAudioLevelIfNeeded(floatData, frameCount: Int(outputBuffer.frameLength))
                }
            } else {
                // Already 16kHz mono — direct append
                if let floatData = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                    let ptr = UnsafeBufferPointer(start: floatData, count: Int(buffer.frameLength))
                    appendRaw(ptr)
                    self.writeAudioLevelIfNeeded(floatData, frameCount: Int(buffer.frameLength))
                }
            }
        }

        do {
            try engine.start()
            log.log("[PersistentRecorder] ✅ AVAudioEngine started — always-on listening active")
        } catch {
            log.log("[PersistentRecorder] ❌ Engine start failed: \(error)")
            inputNode.removeTap(onBus: 0)
            // A background launch that cannot start input can leave the session
            // half-activated; deactivate so a later foreground attempt starts
            // from a clean state instead of surfacing a stale Microphone error.
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            lastError = String(localized: "Microphone error")
            return false
        }

        audioEngine = engine
        return completeListeningStart(persistPreference: persistPreference, transcribes: transcribes)
    }

    /// What to tell the person when a take won't record the chosen layout.
    /// nil when it records what was asked for (or Mono was asked for).
    static func channelLayoutNotice(
        layoutRequested: Bool,
        spatialFellBack: Bool,
        keptChannelCount: Int
    ) -> String? {
        guard layoutRequested else { return nil }
        if keptChannelCount < 2 {
            return String(localized: "Recording in mono: Stereo and Spatial Audio need the iPhone's built-in microphones.")
        }
        if spatialFellBack {
            return String(localized: "Recording in stereo: Spatial Audio couldn't start.")
        }
        return nil
    }

    /// Spatial Audio capture in place of the engine tap. False (and nothing
    /// left running) when it can't start; the reason is logged.
    private func startSpatialListening() -> Bool {
        let support = SpatialAudioCaptureSupport.current
        guard support == .supported else {
            log.log("[PersistentRecorder] Spatial Audio unavailable (\(support)); falling back to Stereo")
            return false
        }
        let session = AVAudioSession.sharedInstance()
        for autoConfigures in SpatialAudioRecording.sessionSetupAttempts() {
            if !autoConfigures {
                // The app's session, with the built-in mics' stereo polar
                // pattern selected (the capture session leaves it as is).
                let stereo = StereoRecordingInput.configure(session: session, requested: true)
                log.log("[PersistentRecorder] Spatial Audio on the app's session, stereo input: \(stereo)")
            }
            circularBuffer.reset()
            let started = SpatialAudioRecording.start(
                preRollSeconds: keptAudioPreRollSeconds,
                autoConfiguresSession: autoConfigures,
                onTranscriptionSamples: { [weak self] samples in
                    guard let self, let base = samples.baseAddress else { return }
                    self.appendToSegmentJournal(samples)
                    self.writeAudioLevelIfNeeded(base, frameCount: samples.count)
                },
                onInterruption: { [weak self] reason in
                    self?.handleSpatialCaptureInterruption(reason)
                }
            )
            switch started {
            case .success(let recording):
                spatialRecording = recording
                spatialSessionAutoConfigured = autoConfigures
                // The engine's kept-audio path stays off for this session.
                stereoInputActive = false
                activeStereoScratch = nil
                configureKeptAudioPreRoll(.speech, inputSampleRate: 0)
                log.log("[PersistentRecorder] ✅ Spatial Audio capture started (FOA + stereo, \(autoConfigures ? "capture session configured audio" : "app audio session"))")
                return true
            case .failure(let failure):
                circularBuffer.reset()
                log.log("[PersistentRecorder] Spatial Audio capture failed (\(autoConfigures ? "capture session configured audio" : "app audio session")): \(failure)")
                // Put the app's session back (category, options, built-in
                // mic) before the next attempt or the Stereo fallback.
                if autoConfigures {
                    do {
                        activeSessionConfiguration = try activeSessionConfiguration.apply(to: session) { log.log($0) }
                        try session.setActive(true)
                    } catch {
                        log.log("[PersistentRecorder] ⚠️ Could not restore the audio session after Spatial Audio: \(error)")
                    }
                    if activeSessionConfiguration.prefersBuiltInMicrophone,
                       let change = StereoRecordingInput.preferBuiltInMicrophone(session: session) {
                        log.log("[PersistentRecorder] Built-in microphone: \(change)")
                    }
                }
            }
        }
        log.log("[PersistentRecorder] Spatial Audio unavailable; falling back to Stereo")
        return false
    }

    /// Capture stopped by itself mid-session (a call, another app taking the
    /// mic, a media services reset). Same as an audio interruption: the take
    /// keeps its 16 kHz journal for recovery.
    private func handleSpatialCaptureInterruption(_ reason: String) {
        guard spatialRecording != nil else { return }
        log.log("[PersistentRecorder] ⚠️ Spatial Audio capture stopped: \(reason)")
        if isSegmentActive {
            cancelSegment(preserveAudioForRecovery: true)
            lastError = String(localized: "Recording interrupted — please try again")
        }
        stopListening()
    }

    /// Marks listening as started and arms commands, heartbeats and
    /// observers. Shared by the engine and Spatial Audio capture paths.
    private func completeListeningStart(persistPreference: Bool, transcribes: Bool) -> Bool {
        isListening = true
        lastError = nil
        listeningStartedAt = Date().timeIntervalSince1970

        // Arm both command paths before advertising readiness. The keyboard can
        // react to the listening notification immediately; publishing first can
        // lose its start command in the few milliseconds before observer setup.
        registerCommandObserver()
        startCommandPolling()

        // Write listening state for the keyboard to read and keep it fresh with
        // a heartbeat while the recorder is actually alive. Without this, a
        // killed background app can leave behind `isListening=true`, causing the
        // keyboard mic to appear to record while no app is receiving commands.
        writeListeningHeartbeat(postNotification: true)
        startListeningHeartbeat()
        WidgetCenter.shared.reloadTimelines(ofKind: "VoxboardRecordWidget")
        WatchRecordingController.shared.publishState()
        LiveActivityController.shared.startIfNeeded()

        // Persist only explicit keyboard-listening sessions. One-shot recordings
        // should not re-open the microphone on the next app activation.
        AppConstants.sharedDefaults?.set(persistPreference, forKey: AppConstants.autoListenEnabledKey)

        // Pre-load the transcription backend so the first transcription is
        // fast. An audio-only take skips it.
        prepareSpeechForListening(transcribes: transcribes)

        // Observe audio session interruptions so we can auto-restart the engine
        registerInterruptionObserver()

        log.log("[PersistentRecorder] ✅ Listening started, waiting for keyboard commands")
        return true
    }

    private func startListeningHeartbeat() {
        stopListeningHeartbeat(resetStartedAt: false)

        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.isListening else { return }
            self.writeListeningHeartbeat(postNotification: false)
        }
        listeningHeartbeatTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopListeningHeartbeat(resetStartedAt: Bool = true) {
        listeningHeartbeatTimer?.invalidate()
        listeningHeartbeatTimer = nil
        if resetStartedAt {
            listeningStartedAt = nil
        }
    }

    private func writeListeningHeartbeat(postNotification: Bool) {
        let now = Date().timeIntervalSince1970
        let startedAt = listeningStartedAt ?? now
        listeningStartedAt = startedAt
        TranscriptionIPC.writeListeningState(ListeningState(
            isListening: true,
            startedAt: startedAt,
            lastHeartbeatAt: now
        ))
        if postNotification {
            TranscriptionIPC.postListeningStateNotification()
        }
    }

    /// Preloads the transcription backend when the listening session will
    /// transcribe, once per session. An audio-only session skips it, so a
    /// later takeover by Keyboard Listening still prepares speech.
    func prepareSpeechForListening(transcribes: Bool) {
        guard transcribes else {
            log.log("[PersistentRecorder] Transcription off for this recording; skipping speech preparation")
            return
        }
        guard !hasPreparedSpeechForListening else { return }
        hasPreparedSpeechForListening = true
        preloadModel()
    }

    /// Prepare Apple Speech (including its system-managed locale asset) or an
    /// explicitly downloaded local model before the first recording completes.
    private func preloadModel() {
        guard !isPreloadingModel else { return }
        isPreloadingModel = true

        Task { [weak self] in
            guard let self else { return }
            _ = await self.prepareTranscriptionBackend()
            self.isPreloadingModel = false
        }
    }

    /// Returns true when either Apple Speech or a user-downloaded local model is
    /// ready. Keyboard setup uses this to avoid declaring readiness too early.
    @discardableResult
    func prepareTranscriptionBackend() async -> Bool {
        let modelID = AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedModelKey)
            ?? AppConstants.defaultTranscriptionBackendID
        let fallbackModelID = AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedFallbackModelKey)
        let language = AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedLanguageKey) ?? "auto"

        log.log("[PersistentRecorder] Preparing transcription backend: \(modelID)…")
        let discardsAtStart = discardedSegmentCount
        if modelID == TranscriptionBackendID.automatic {
            AppConstants.sharedDefaults?.set(false, forKey: AppConstants.automaticBackendReadyKey)
        }
        do {
            try await transcriptionService.prepare(
                modelID: modelID,
                fallbackModelID: fallbackModelID,
                language: language
            )
            AppConstants.sharedDefaults?.set(true, forKey: AppConstants.automaticBackendReadyKey)
            log.log("[PersistentRecorder] ✅ Transcription backend ready: \(modelID)")
            return true
        } catch {
            let canTranscribe = await transcriptionService.canTranscribe(
                modelID: modelID,
                fallbackModelID: fallbackModelID,
                language: language
            )
            AppConstants.sharedDefaults?.set(canTranscribe, forKey: AppConstants.automaticBackendReadyKey)
            log.log("[PersistentRecorder] ⚠️ Backend preparation failed: \(error.localizedDescription)")
            // A recording discarded meanwhile no longer needs transcribing.
            if !canTranscribe, discardedSegmentCount == discardsAtStart {
                lastError = error.localizedDescription
                lastBackendPreparationError = error.localizedDescription
            }
            return canTranscribe
        }
    }
    // MARK: - Audio Interruption Handling

    private func registerInterruptionObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    private func removeInterruptionObserver() {
        NotificationCenter.default.removeObserver(
            self,
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
    }

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            log.log("[PersistentRecorder] ⚠️ Audio interruption began")
            if isSegmentActive {
                cancelSegment(preserveAudioForRecovery: true)
            }
            if shouldAutoStopListeningAfterCurrentRecording {
                lastError = String(localized: "Recording interrupted — please try again")
                stopListening()
            }

        case .ended:
            log.log("[PersistentRecorder] Audio interruption ended — restarting listening")
            let options = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .flatMap { AVAudioSession.InterruptionOptions(rawValue: $0) }

            if options?.contains(.shouldResume) ?? true {
                // Full restart: stopListening() tears down the tap and engine;
                // startListening() reinstalls both. iOS sometimes silently
                // disconnects audio taps during long interruptions (phone lock,
                // calls, headphone swaps), and `engine.start()` alone doesn't
                // reconnect the data flow — leaving isListening=true with a
                // dead tap that never delivers samples. A full restart is the
                // only way to reliably self-heal.
                stopListening()
                // The interrupted take was cancelled (audio kept for
                // recovery) when the interruption began, so this restart has
                // no take to continue: back to the mono listening input.
                startListening(stereoEligible: false)
            }

        @unknown default:
            break
        }
    }

    /// Stop microphone capture and end the Live Activity.
    func stopListening() {
        stopListening(endLiveActivity: true)
        shouldEndLiveActivityAfterCurrentTranscription = false
    }

    /// Stop microphone capture while optionally keeping the Live Activity alive.
    ///
    /// One-shot recordings use `endLiveActivity: false` after audio has been
    /// extracted so the UI can show a processing state without keeping the audio
    /// session active (which is what suppresses system haptics).
    private func stopListening(endLiveActivity: Bool) {
        guard isListening else {
            if endLiveActivity {
                LiveActivityController.shared.end()
            }
            return
        }

        log.log("[PersistentRecorder] Stopping listening…")

        // Cancel any active segment
        if isSegmentActive {
            cancelSegment()
        }

        shouldAutoStopListeningAfterCurrentRecording = false

        // Remove interruption observer
        removeInterruptionObserver()

        // Stop engine
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
        spatialRecording?.stop()
        spatialRecording = nil
        spatialSessionAutoConfigured = false

        isListening = false
        listeningRecordingQualityOverride = nil
        hasPreparedSpeechForListening = false
        stopListeningHeartbeat()
        stopCommandPolling()

        // Deactivate audio session. A stereo data source never outlives the
        // listening session that chose it.
        let session = AVAudioSession.sharedInstance()
        if stereoInputActive || StereoRecordingInput.hasStereoSelection {
            StereoRecordingInput.configure(session: session, requested: false)
        }
        StereoRecordingInput.releaseBuiltInMicrophone(session: session)
        stereoInputActive = false
        activeStereoScratch = nil
        if activeSessionConfiguration.prefersNoSystemAlertInterruptions {
            try? session.setPrefersNoInterruptionsFromSystemAlerts(false)
        }
        activeSessionConfiguration = .standard
        try? session.setActive(false, options: .notifyOthersOnDeactivation)

        // Update IPC
        TranscriptionIPC.writeListeningState(ListeningState(
            isListening: false,
            lastHeartbeatAt: Date().timeIntervalSince1970
        ))
        TranscriptionIPC.postListeningStateNotification()
        WidgetCenter.shared.reloadTimelines(ofKind: "VoxboardRecordWidget")
        WatchRecordingController.shared.publishState()
        if endLiveActivity {
            LiveActivityController.shared.end()
        }

        unregisterCommandObserver()

        log.log("[PersistentRecorder] ✅ Listening stopped")
    }

    // MARK: - In-App Recording

    /// Start a one-shot recording from the app, widget, or Shortcut.
    ///
    /// If the persistent keyboard-listening engine is already running, this simply
    /// marks a segment and leaves listening on afterward. Otherwise it starts the
    /// microphone only for this recording and automatically returns to idle once
    /// transcription has finished. External entry points pass an origin so their
    /// independent auto-stop preference can be applied.
    @discardableResult
    func startOneShotInAppSegment(
        flowId requestedFlowId: String? = nil,
        completionMode: RecordingCompletionMode? = nil,
        origin requestedOrigin: RecordingCommand.Origin? = nil,
        draftRequestID: UUID? = nil
    ) -> Bool {
        guard !isSegmentActive else {
            log.log("[PersistentRecorder] ⚠️ one-shot start skipped — segment already active")
            return false
        }
        if usageTracker.isAtLimit {
            needsUnlock = true
            lastError = String(localized: "Choose a Vox.md plan to begin recording")
            return false
        }

        // A background stop keeps temporary capture alive through delivery.
        // Starting again must acquire a fresh engine/tap rather than promoting
        // that old one-shot lease into persistent keyboard listening. iOS can
        // leave the old engine running while its input tap delivers silence.
        if isListening, shouldAutoStopListeningAfterCurrentRecording {
            stopListening(endLiveActivity: false)
            shouldEndLiveActivityAfterCurrentTranscription = false
        }
        let startedTemporaryListening = !isListening
        if startedTemporaryListening {
            shouldAutoStopListeningAfterCurrentRecording = true
            let stereoEligible = Self.oneShotMayKeepAudio(
                completionMode: completionMode,
                flowId: requestedFlowId,
                origin: requestedOrigin
            )
            guard startListening(
                persistPreference: false,
                stereoEligible: stereoEligible,
                recordingQuality: Self.oneShotRecordingQualityOverride(
                    completionMode: completionMode,
                    flowId: requestedFlowId
                ),
                transcribes: Self.oneShotTranscribes(
                    completionMode: completionMode,
                    flowId: requestedFlowId
                )
            ) else {
                shouldAutoStopListeningAfterCurrentRecording = false
                return false
            }
        } else {
            shouldAutoStopListeningAfterCurrentRecording = false
        }

        lastTranscriptionResult = nil
        lastError = nil
        let inputNotice = pendingInputNotice
        pendingInputNotice = nil
        startInAppSegment(
            flowId: requestedFlowId,
            completionMode: completionMode,
            origin: requestedOrigin,
            draftRequestID: draftRequestID
        )
        // A Stereo/Spatial take that can't record its layout says so instead
        // of quietly saving mono. Set after startInAppSegment, which clears
        // lastError.
        if isSegmentActive, lastError == nil, let inputNotice {
            lastError = inputNotice
        }

        if !isSegmentActive, startedTemporaryListening {
            stopListening()
        }
        return isSegmentActive
    }

    /// Start a recording segment directly from the app UI (no IPC needed).
    func startInAppSegment(
        flowId requestedFlowId: String? = nil,
        completionMode: RecordingCompletionMode? = nil,
        origin requestedOrigin: RecordingCommand.Origin? = nil,
        draftRequestID: UUID? = nil,
        includesPreRoll: Bool = true
    ) {
        guard isListening else {
            lastError = String(localized: "Start listening first")
            log.log("[PersistentRecorder] ❌ startInAppSegment but not listening")
            return
        }
        guard !isSegmentActive else {
            log.log("[PersistentRecorder] ⚠️ startInAppSegment skipped — segment already active")
            return
        }

        lastTranscriptionResult = nil
        lastSpeakerDiarizationSkipReason = nil
        lastError = nil

        // Honour the route's optional model override (falls back to the app-wide model).
        let modelId = CapturePresetStore.resolvedTranscriptionModelID(
            flowID: requestedFlowId ?? CapturePresetStore.selectedFlowId()
        )
        let language = AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedLanguageKey)
            ?? "auto"
        let requestId = "inapp-\(UUID().uuidString)"
        let flowId = requestedFlowId.flatMap { requested in
            guard let flow = CapturePresetStore.flow(id: requested), flow.isEnabled else { return nil }
            return flow.id
        } ?? CapturePresetStore.selectedFlowId()

        let resolvedCompletionMode = completionMode ?? .runVox(flowID: flowId)
        let command = RecordingCommand(
            requestId: requestId,
            action: .startSegment,
            modelId: modelId,
            language: language,
            flowId: flowId,
            origin: resolvedCompletionMode.commandOrigin(overriding: requestedOrigin)
        )
        segmentCompletionMode = resolvedCompletionMode
        segmentPresetSnapshot = RecordingCompletionMode.presetSnapshot(
            for: resolvedCompletionMode,
            lookup: { CapturePresetStore.flow(id: $0) },
            fallback: { CapturePresetStore.selectedFlow() }
        )
        segmentVoiceProcessingConfiguration = RecordingCompletionMode.voiceProcessingConfiguration(
            for: resolvedCompletionMode,
            selectedPreset: CapturePresetStore.flow(id: flowId) ?? CapturePresetStore.selectedFlow()
        )
        segmentOrigin = command.origin
        segmentDraftRequestID = draftRequestID

        log.log("[PersistentRecorder] 🎙 In-app segment start: \(requestId) flow=\(flowId)")
        handleStartSegment(command, includesPreRoll: includesPreRoll)
    }

    /// Stop the current in-app recording segment and transcribe.
    /// Live recording board: "Add to draft / Send on stop" stays switchable
    /// while recording. Only what Stop does changes — audio, the live
    /// transcript and the composer preview carry on untouched (both in-app
    /// modes preview in the composer). Keyboard dictation can't be switched.
    func setActiveSegmentCompletionMode(_ mode: RecordingCompletionMode) {
        guard isAppRecordingSegmentActive,
              let current = segmentCompletionMode,
              current != .keyboardTranscription,
              mode != .keyboardTranscription,
              current != mode else { return }
        segmentCompletionMode = mode
        segmentPresetSnapshot = RecordingCompletionMode.presetSnapshot(
            for: mode,
            lookup: { CapturePresetStore.flow(id: $0) },
            fallback: { CapturePresetStore.selectedFlow() }
        )
        let flowID = mode.flowID ?? segmentFlowId
        segmentVoiceProcessingConfiguration = RecordingCompletionMode.voiceProcessingConfiguration(
            for: mode,
            selectedPreset: flowID.flatMap { CapturePresetStore.flow(id: $0) } ?? CapturePresetStore.selectedFlow()
        )
        segmentOrigin = mode.defaultCommandOrigin
        log.log("[PersistentRecorder] Stop action switched while recording")
    }

    func stopInAppSegment() {
        guard isSegmentActive else {
            log.log("[PersistentRecorder] ⚠️ stopInAppSegment but no active segment")
            return
        }

        let requestId = segmentRequestId ?? "inapp-\(UUID().uuidString)"
        let command = RecordingCommand(requestId: requestId, action: .stopSegment)

        log.log("[PersistentRecorder] ⏹ In-app segment stop: \(requestId)")
        handleStopSegment(command)
    }

    /// Pause the active in-app recording segment. The listening engine keeps
    /// running (pre-roll and keyboard listening stay intact), but paused audio
    /// is excluded from the durable journal, live transcription, and the final
    /// recording.
    func pauseInAppSegment() {
        guard isAppRecordingSegmentActive, !isSegmentPaused else { return }
        let pauseStart = segmentJournalLock.withLock {
            journalPaused = true
            return circularBuffer.totalSamplesWritten
        }
        segmentPauseStartIndex = pauseStart
        segmentElapsedBeforePause += Date().timeIntervalSince1970 - segmentStartedAt
        isSegmentPaused = true
        segmentDuration = segmentElapsedBeforePause
        TranscriptionIPC.clearAudioLevel()
        setLiveConsumersPaused(true)
        WatchRecordingController.shared.publishState()
        log.log("[PersistentRecorder] ⏸ In-app segment paused at buffer index \(pauseStart) (recorded \(String(format: "%.1f", segmentElapsedBeforePause))s)")
    }

    /// Resume a paused in-app recording segment. Audio captured while paused
    /// is skipped so the final note has no ambient gap.
    func resumeInAppSegment() {
        guard isAppRecordingSegmentActive, isSegmentPaused else { return }
        let pauseStart = segmentPauseStartIndex
        let resumeIndex = segmentJournalLock.withLock {
            journalPaused = false
            return circularBuffer.totalSamplesWritten
        }
        if let pauseStart, resumeIndex > pauseStart {
            segmentPausedRanges.append((pauseStart, resumeIndex))
        }
        segmentPauseStartIndex = nil
        segmentStartedAt = Date().timeIntervalSince1970
        isSegmentPaused = false
        setLiveConsumersPaused(false)
        WatchRecordingController.shared.publishState()
        log.log("[PersistentRecorder] ▶️ In-app segment resumed at buffer index \(resumeIndex) (\(segmentPausedRanges.count) paused range(s) excluded)")
    }

    /// Discard the active in-app take and start a fresh one with the same
    /// route, Stop action, origin and draft target. Listening stays up, so the
    /// new take starts at once (no engine restart). Returns whether a new take
    /// is recording.
    @discardableResult
    func restartInAppSegment() -> Bool {
        guard isAppRecordingSegmentActive, let completionMode = segmentCompletionMode else { return false }
        let flowId = segmentFlowId
        let origin = segmentOrigin
        let draftRequestID = segmentDraftRequestID
        log.log("[PersistentRecorder] 🔁 In-app segment restart")
        cancelSegment()
        startInAppSegment(
            flowId: flowId,
            completionMode: completionMode,
            origin: origin,
            draftRequestID: draftRequestID,
            // The microphone kept running, so a pre-roll would replay the end
            // of the discarded take (or its paused stretch) into the new one.
            includesPreRoll: false
        )
        // A one-shot's temporary microphone lease must not outlive a failed restart.
        if !isSegmentActive, shouldAutoStopListeningAfterCurrentRecording {
            stopListening()
        }
        return isSegmentActive
    }

    func toggleInAppSegmentPause() {
        if isSegmentPaused {
            resumeInAppSegment()
        } else {
            pauseInAppSegment()
        }
    }

    /// Suspend or resume the live transcription and voice auto-stop feeders.
    /// On resume both coordinators skip ahead past the paused audio so ambient
    /// noise captured during the pause is neither transcribed nor mistaken
    /// for end-of-speech.
    private func setLiveConsumersPaused(_ paused: Bool) {
        spatialRecording?.setPaused(paused)
        let liveTask = liveTranscriptionSetupTask
        let autoStopTask = endOfSpeechSetupTask
        guard liveTask != nil || autoStopTask != nil else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isSegmentActive else { return }
            if let coordinator = await liveTask?.value {
                if paused {
                    await coordinator.pause()
                } else {
                    await coordinator.resume()
                }
            }
            if let coordinator = await autoStopTask?.value {
                if paused {
                    await coordinator.pause()
                } else {
                    await coordinator.resume()
                }
            }
        }
    }

    /// Import an existing audio file, normalize it to Whisper WAV, and run it
    /// through the same local transcription/history/export pipeline as live recordings.
    @discardableResult
    func importAudioFile(
        from url: URL,
        flowId requestedFlowID: String? = nil,
        completionMode requestedCompletionMode: RecordingCompletionMode? = nil,
        draftRequestID: UUID? = nil
    ) -> Bool {
        guard !isSegmentActive else {
            lastError = String(localized: "Finish the current recording before importing audio")
            return false
        }
        if usageTracker.isAtLimit {
            needsUnlock = true
            lastError = String(localized: "Choose a Vox.md plan to import audio")
            return false
        }
        guard let dir = AppConstants.recordingsDirectoryURL else {
            lastError = String(localized: "Could not access recordings folder")
            return false
        }

        let flowId = requestedFlowID ?? CapturePresetStore.selectedFlowId()
        let importFlow = CapturePresetStore.flow(id: flowId) ?? CapturePresetStore.selectedFlow()
        let completionMode = requestedCompletionMode ?? .runVox(flowID: importFlow.id)
        let immediatePresetSnapshot = RecordingCompletionMode.presetSnapshot(
            for: completionMode,
            lookup: { CapturePresetStore.flow(id: $0) },
            fallback: { importFlow }
        )
        let voiceProcessingConfiguration = RecordingCompletionMode.voiceProcessingConfiguration(
            for: completionMode,
            selectedPreset: importFlow
        )
        let modelId = CapturePresetStore.resolvedTranscriptionModelID(flowID: importFlow.id)
        let language = AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedLanguageKey)
            ?? "auto"
        let fallbackModelID = AppConstants.sharedDefaults?.string(
            forKey: AppConstants.selectedFallbackModelKey
        )
        let queueConfiguration = RecordingQueuePreferences.load()
        let requestId = "import-\(UUID().uuidString)"
        let jobID = UUID()
        let initialDelivery: RecordingJobDelivery = {
            if case .runVox = completionMode, let immediatePresetSnapshot {
                return .preset(immediatePresetSnapshot)
            }
            return completionMode.recordingJobDelivery
        }()
        lastTranscriptionResult = nil
        lastSpeakerDiarizationSkipReason = nil
        lastError = nil

        let didScope = url.startAccessingSecurityScopedResource()
        defer { if didScope { url.stopAccessingSecurityScopedResource() } }

        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let sourceExt = url.pathExtension.isEmpty ? "audio" : url.pathExtension
            let sourceCopy = dir
                .appendingPathComponent("import_source_\(UUID().uuidString)")
                .appendingPathExtension(sourceExt)
            try? FileManager.default.removeItem(at: sourceCopy)
            try FileManager.default.copyItem(at: url, to: sourceCopy)

            let wavURL = dir
                .appendingPathComponent("import_\(UUID().uuidString)")
                .appendingPathExtension("wav")
            do {
                try RecordingJobHandoffIntentStore(recordingsDirectoryURL: dir).save(
                    RecordingJobHandoffIntent(
                        jobID: jobID,
                        audioFilename: sourceCopy.lastPathComponent,
                        requestID: requestId,
                        draftRequestID: draftRequestID,
                        captureSource: .fileImport,
                        locationOutcome: importFlow.locationPolicy.isEnabled
                            ? .unavailable(.unavailable, attemptedAt: Date())
                            : nil,
                        duration: 0,
                        source: .importedAudio,
                        delivery: initialDelivery,
                        voiceProcessingConfiguration: voiceProcessingConfiguration,
                        modelID: modelId,
                        fallbackModelID: fallbackModelID,
                        language: language,
                        configuration: queueConfiguration
                    )
                )
            } catch {
                lastError = String(localized: "Could not preserve the imported recording handoff.")
                return false
            }
            recordingQueue.setCaptureActive(true)
            let originLocationTask = beginOriginLocationResolution(
                requestID: requestId,
                completionMode: completionMode,
                commandOrigin: .inAppImmediate,
                sourceOverride: .fileImport,
                flowOverrideID: importFlow.id,
                draftProfile: {
                    if case .captureDraft = completionMode { return importFlow.captureProfile }
                    return nil
                }(),
                presetOverride: immediatePresetSnapshot
            )
            let disabledLocationDraftJournalTask: Task<Bool, Never>? = {
                guard case .captureDraft = completionMode,
                      !importFlow.locationPolicy.isEnabled else { return nil }
                return Task { @MainActor [weak self] in
                    await self?.captureDraftEventHandler?(.origin(
                        source: .fileImport,
                        locationOutcome: nil,
                        profileSnapshot: importFlow.captureProfile
                    )) ?? false
                }
            }()

            Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    if let disabledLocationDraftJournalTask,
                       await disabledLocationDraftJournalTask.value == false {
                        throw NSError(
                            domain: "CaptureOriginMetadata",
                            code: 1,
                            userInfo: [
                                NSLocalizedDescriptionKey: String(
                                    localized: "Shared capture storage is unavailable."
                                )
                            ]
                        )
                    }
                    let originSnapshot = await originLocationTask?.value
                    if originLocationTask != nil, originSnapshot == nil {
                        throw NSError(
                            domain: "CaptureOriginMetadata",
                            code: 1,
                            userInfo: [
                                NSLocalizedDescriptionKey: String(
                                    localized: "Shared capture storage is unavailable."
                                )
                            ]
                        )
                    }
                    let workingURL = try AudioFileConverter.convertToWhisperWAV(
                        inputURL: sourceCopy,
                        outputURL: wavURL
                    )
                    let duration = AudioFileConverter.duration(of: workingURL)
                        ?? AudioFileConverter.duration(of: sourceCopy)
                        ?? 0
                    let stagedIntent = try RecordingJobHandoffIntentStore(
                        recordingsDirectoryURL: dir
                    ).load(jobID: jobID)
                    guard let stagedIntent else {
                        throw NSError(domain: "RecordingHandoff", code: 2)
                    }
                    try RecordingJobHandoffIntentStore(recordingsDirectoryURL: dir).save(
                        stagedIntent.finalized(
                            audioFilename: workingURL.lastPathComponent,
                            relatedAudioFilenames: workingURL == sourceCopy ? [] : [sourceCopy.lastPathComponent],
                            duration: duration,
                            captureSource: originSnapshot?.source ?? .fileImport,
                            locationOutcome: originSnapshot?.outcome
                        )
                    )
                    await MainActor.run {
                        self?.enqueueAppRecording(
                            audioURL: workingURL,
                            requestId: requestId,
                            modelId: modelId,
                            fallbackModelId: fallbackModelID,
                            language: language,
                            duration: duration,
                            completionMode: completionMode,
                            source: .importedAudio,
                            jobID: jobID,
                            draftRequestID: draftRequestID,
                            captureSource: originSnapshot?.source ?? .fileImport,
                            locationOutcome: originSnapshot?.outcome,
                            presetSnapshot: immediatePresetSnapshot,
                            voiceProcessingConfiguration: voiceProcessingConfiguration,
                            queueConfiguration: queueConfiguration,
                            finishCaptureHandoff: true
                        )
                    }
                } catch {
                    if case .captureDraft = completionMode {
                        _ = await self?.captureDraftEventHandler?(
                            .clearOrigin(profileID: importFlow.id)
                        )
                    }
                    await MainActor.run {
                        self?.discardOriginLocationResolution(originLocationTask, requestID: requestId)
                        self?.lastError = String(localized: "Could not import audio: \(error.localizedDescription). The imported source was preserved.")
                        self?.lastTranscriptionResult = nil
                        self?.recordingQueue.setCaptureActive(false)
                    }
                }
            }
            return true
        } catch {
            lastError = String(localized: "Could not import audio: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Segment Control

    /// Fast start segment handler — runs on the high-priority command queue.
    /// Marks the buffer position and writes IPC status immediately, then
    /// dispatches UI state updates to main thread.
    private func handleStartSegmentFast(_ command: RecordingCommand) {
        guard isListening else {
            log.log("[PersistentRecorder] ❌ startSegment but not listening")
            osLog.error("❌ startSegment but not listening!")
            return
        }

        guard !isSegmentActive else {
            log.log("[PersistentRecorder] ⚠️ startSegment but segment already active")
            osLog.warning("⚠️ startSegment but segment already active")
            return
        }

        log.log("[PersistentRecorder] 🎙 Starting segment (fast path): \(command.requestId)")
        osLog.notice("🎙 Starting segment: \(command.requestId)")

        // Paywall check (re-checked on main thread in the dispatch below, but do a quick
        // static check here too so we can bail early on the background queue).
        if UsageTracker.staticIsAtLimit {
            log.log("[PersistentRecorder] 🔒 Fast-path: Free limit reached — blocking segment")
            DispatchQueue.main.async { [weak self] in
                self?.writeErrorResponse(
                    requestId: command.requestId,
                    message: String(localized: "Open Vox.md to choose a plan and begin recording")
                )
                self?.needsUnlock = true
            }
            return
        }

        // CRITICAL: Mark buffer position immediately — this is the time-sensitive part.
        // The circular buffer is thread-safe, so reading indices off-main is safe.
        let preRollSamples = Int64(preRollSeconds * whisperSampleRate)
        let currentIndex = circularBuffer.totalSamplesWritten
        let earliest = circularBuffer.earliestAvailableIndex
        let startIdx = max(currentIndex - preRollSamples, earliest)
        let startedAt = Date().timeIntervalSince1970

        log.log("[PersistentRecorder] Buffer state: totalWritten=\(currentIndex) earliest=\(earliest) segmentStart=\(startIdx)")

        // Write IPC status immediately so the keyboard sees confirmation fast
        TranscriptionIPC.writeStatus(RecordingStatus(
            requestId: command.requestId,
            phase: .recording,
            recordingStartedAt: startedAt
        ))

        // Clear stale audio level and reset throttle
        TranscriptionIPC.clearAudioLevel()
        lastLevelWriteTime = 0

        log.log("[PersistentRecorder] ✅ Buffer position marked at index \(startIdx) (pre-roll: \(preRollSamples) samples)")

        // Update observable state on main thread
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.segmentStartIndex = startIdx
            self.segmentRequestId = command.requestId
            self.segmentModelId = command.modelId
            self.segmentLanguage = command.language
            self.segmentFlowId = command.flowId
            self.segmentCompletionMode = .completionMode(
                forExternalCommand: command,
                fallbackFlowID: command.flowId ?? CapturePresetStore.selectedFlowId()
            )
            self.segmentPresetSnapshot = self.segmentCompletionMode.flatMap {
                RecordingCompletionMode.presetSnapshot(
                    for: $0,
                    lookup: { CapturePresetStore.flow(id: $0) },
                    fallback: { CapturePresetStore.selectedFlow() }
                )
            }
            self.segmentVoiceProcessingConfiguration = self.segmentCompletionMode.flatMap {
                RecordingCompletionMode.voiceProcessingConfiguration(
                    for: $0,
                    selectedPreset: command.flowId.flatMap { CapturePresetStore.flow(id: $0) }
                )
            }
            self.segmentOrigin = command.origin
            self.segmentStartedAt = startedAt
            self.recordingTakeStartedAt = startedAt
            self.isSegmentActive = true
            self.segmentDuration = 0
            self.isSegmentPaused = false
            self.segmentPauseStartIndex = nil
            self.segmentPausedRanges = []
            self.segmentElapsedBeforePause = 0
            if self.segmentCompletionMode == .keyboardTranscription {
                self.recordingQueue.interruptForInteractiveWork()
            } else {
                self.recordingQueue.setCaptureActive(true)
            }
            self.startSegmentJournal(requestID: command.requestId)
            self.startDurationTimer()
            log.log("[PersistentRecorder] ✅ Segment UI state updated on main thread")
        }
    }

    /// Mark the start of a transcription segment (main-thread path, kept for direct calls).
    /// Where a new take starts in the rolling buffer. A normal start reaches
    /// back `preRollSamples` to catch the first word; a restart starts at the
    /// restart moment, so nothing from the discarded take carries over. The
    /// journal, live transcript, kept file and Spatial take all seed from here.
    nonisolated static func segmentStartIndex(
        currentIndex: Int64,
        earliestAvailableIndex: Int64,
        preRollSamples: Int64,
        includesPreRoll: Bool
    ) -> Int64 {
        guard includesPreRoll else { return currentIndex }
        return max(currentIndex - preRollSamples, earliestAvailableIndex)
    }

    /// Recordings that free notes don't cover: anything not started in the app.
    nonisolated static func requiresPaidAccess(origin: RecordingCommand.Origin?) -> Bool {
        switch origin {
        case .inAppDraft, .inAppImmediate, .quickRecord, .liveActivity: false
        case .keyboardExtension, .watch, nil: true
        }
    }

    private func handleStartSegment(_ command: RecordingCommand, includesPreRoll: Bool = true) {
        guard isListening else {
            log.log("[PersistentRecorder] ❌ startSegment but not listening")
            return
        }

        guard !isSegmentActive else {
            log.log("[PersistentRecorder] ⚠️ startSegment but another segment is active")
            writeErrorResponse(
                requestId: command.requestId,
                message: String(localized: "Finish the current recording first")
            )
            return
        }
        // Paywall check. Free notes are for recordings started in the app
        // (Speak, widgets, Quick Record); keyboard dictation, the Watch and
        // legacy commands without an origin need paid access.
        if Self.requiresPaidAccess(origin: command.origin) ? !usageTracker.hasUnlocked : usageTracker.isAtLimit {
            log.log("[PersistentRecorder] 🔒 Free limit reached — blocking segment")
            writeErrorResponse(
                requestId: command.requestId,
                message: String(localized: "Open Vox.md to choose a plan and begin recording")
            )
            needsUnlock = true
            return
        }

        log.log("[PersistentRecorder] 🎙 Starting segment: \(command.requestId)")

        // Re-assert the audio session category in case something (e.g. on-device
        // LLM inference, a notification sound, or a system service) reconfigured
        // it between startListening() and now. Without this, the tap can end up
        // delivering silence while the engine still appears to be running.
        let session = AVAudioSession.sharedInstance()
        log.log("[PersistentRecorder] Session category=\(session.category.rawValue) isInputAvailable=\(session.isInputAvailable)")
        do {
            if spatialRecording != nil, spatialSessionAutoConfigured {
                // Spatial capture owns the session setup (see the property).
                try session.setActive(true)
            } else {
                activeSessionConfiguration = try activeSessionConfiguration.apply(to: session) { log.log($0) }
                try session.setActive(true)
            }
            if stereoInputActive {
                // Keep the stereo image matched to how the phone is held now.
                StereoRecordingInput.updateOrientation(session: session)
            }
            log.log("[PersistentRecorder] ✅ Audio session re-asserted for segment")
        } catch {
            log.log("[PersistentRecorder] ⚠️ Audio session re-assert failed: \(error)")
        }

        // Calculate start index with pre-roll
        let preRollSamples = includesPreRoll ? Int64(preRollSeconds * whisperSampleRate) : 0
        let currentIndex = circularBuffer.totalSamplesWritten
        let earliest = circularBuffer.earliestAvailableIndex
        segmentStartIndex = Self.segmentStartIndex(
            currentIndex: currentIndex,
            earliestAvailableIndex: earliest,
            preRollSamples: preRollSamples,
            includesPreRoll: includesPreRoll
        )
        log.log("[PersistentRecorder] Buffer state: totalWritten=\(currentIndex) earliest=\(earliest) segmentStart=\(segmentStartIndex)")

        segmentRequestId = command.requestId
        segmentModelId = command.modelId
        segmentLanguage = command.language
        segmentFlowId = command.flowId
        segmentOrigin = command.origin ?? segmentOrigin
        if segmentCompletionMode == nil {
            segmentCompletionMode = .completionMode(
                forExternalCommand: command,
                fallbackFlowID: command.flowId ?? CapturePresetStore.selectedFlowId()
            )
        }
        if segmentPresetSnapshot == nil, let segmentCompletionMode {
            segmentPresetSnapshot = RecordingCompletionMode.presetSnapshot(
                for: segmentCompletionMode,
                lookup: { CapturePresetStore.flow(id: $0) },
                fallback: { CapturePresetStore.selectedFlow() }
            )
        }
        if segmentVoiceProcessingConfiguration == nil, let segmentCompletionMode {
            segmentVoiceProcessingConfiguration = RecordingCompletionMode.voiceProcessingConfiguration(
                for: segmentCompletionMode,
                selectedPreset: command.flowId.flatMap { CapturePresetStore.flow(id: $0) }
            )
        }
        if segmentCompletionMode == .keyboardTranscription {
            lastTranscriptionResult = nil
        }
        segmentStartedAt = Date().timeIntervalSince1970
        recordingTakeStartedAt = segmentStartedAt
        isSegmentActive = true
        segmentDuration = 0
        isSegmentPaused = false
        segmentPauseStartIndex = nil
        segmentPausedRanges = []
        segmentElapsedBeforePause = 0
        if segmentCompletionMode == .keyboardTranscription {
            recordingQueue.interruptForInteractiveWork()
        } else {
            recordingQueue.setCaptureActive(true)
        }
        startSegmentJournal(requestID: command.requestId)

        startLiveTranscriptionIfSupported(
            command: command,
            startIndex: segmentStartIndex,
            language: segmentLanguage ?? "auto"
        )
        startVoiceAutoStopIfSupported(
            command: command,
            startIndex: currentIndex
        )
        startLiveSpeakerDiarizationIfNeeded()

        // Start duration timer
        startDurationTimer()

        // Write status for keyboard
        TranscriptionIPC.writeStatus(RecordingStatus(
            requestId: command.requestId,
            phase: .recording,
            recordingStartedAt: segmentStartedAt
        ))

        LiveActivityController.shared.update(
            isSegmentActive: true,
            startedAt: segmentStartedAt,
            requestId: command.requestId
        )
        WatchRecordingController.shared.publishState()

        log.log("[PersistentRecorder] ✅ Segment started at buffer index \(segmentStartIndex) (pre-roll: \(preRollSamples) samples)")
    }

    /// Extract recorded audio, falling back to the durable journal when the
    /// rolling preview buffer no longer retains the complete segment.
    private func extractSegmentSamples(endIndex: Int64, journalURL: URL? = nil) -> [Float]? {
        let activeURL = segmentJournalLock.withLock { segmentJournalWriter?.url }
        // Drain accepted microphone writes before reading the journal snapshot.
        segmentJournalWriteQueue.sync {}
        return Self.extractSegmentSamples(
            from: circularBuffer,
            startIndex: segmentStartIndex,
            endIndex: endIndex,
            pausedRanges: segmentPausedRanges,
            journalURL: journalURL ?? activeURL
        )
    }

    /// Internal (testable) core of paused-range extraction: concatenates the
    /// non-paused spans between `startIndex` and `endIndex`.
    static func extractSegmentSamples(
        from buffer: CircularAudioBuffer,
        startIndex: Int64,
        endIndex: Int64,
        pausedRanges: [(start: Int64, end: Int64)],
        journalURL: URL? = nil
    ) -> [Float]? {
        RecordingAudioExtraction.samples(
            from: buffer,
            startIndex: startIndex,
            endIndex: endIndex,
            pausedRanges: pausedRanges,
            journalURL: journalURL
        )
    }

    private func startLiveTranscriptionIfSupported(
        command: RecordingCommand,
        startIndex: Int64,
        language: String
    ) {
        cancelLiveTranscription()
        TranscriptionIPC.clearLiveTranscriptionState()

        let publishesToKeyboard = command.origin == .keyboardExtension
        let publishesToCapture = command.requestId.hasPrefix("inapp-")
        let previewsInComposer = publishesToCapture
            && segmentCompletionMode?.previewsLiveTranscriptInComposer(
                commandOrigin: command.origin
            ) == true
        if publishesToCapture {
            liveCaptureRequestId = command.requestId
            liveCaptureComposerRequestId = previewsInComposer ? command.requestId : nil
            liveCaptureSessionID = UUID()
        }

        guard (publishesToKeyboard || publishesToCapture),
              command.modelId == TranscriptionBackendID.automatic else {
            return
        }
        // A route with transcription off records audio only: no live preview.
        if publishesToCapture,
           !Self.segmentTranscribes(
               completionMode: segmentCompletionMode,
               presetSnapshot: segmentPresetSnapshot,
               draftRoute: Self.draftRoute(for: segmentVoiceProcessingConfiguration)
           ) {
            return
        }

        let service = transcriptionService
        let buffer = circularBuffer
        let requestId = command.requestId
        let sampleRate = whisperSampleRate
        let captureSessionID = liveCaptureSessionID
        let composerEventHandler = previewsInComposer ? captureDraftEventHandler : nil

        liveTranscriptionSetupTask = Task.detached(priority: .userInitiated) {
            var startedSession: (any SystemLiveTranscriptionSession)?
            let progress = LiveTranscriptionProgress()
            do {
                guard let session = try await service.startLiveTranscription(
                    modelID: TranscriptionBackendID.automatic,
                    language: language,
                    onUpdate: { update in
                        await progress.record(update)
                        if publishesToKeyboard {
                            TranscriptionIPC.writeLiveSnapshot(LiveTranscriptionSnapshot(
                                requestId: requestId,
                                revision: update.revision,
                                finalizedText: update.finalizedText,
                                volatileText: update.volatileText
                            ))
                        } else if publishesToCapture {
                            let requestIsCurrent = await MainActor.run { [weak self] in
                                guard let self,
                                      self.liveCaptureRequestId == requestId,
                                      self.liveCaptureSessionID == captureSessionID else { return false }
                                self.recordLiveTranscript(
                                    finalized: update.finalizedText,
                                    volatile: update.volatileText
                                )
                                return true
                            }
                            guard requestIsCurrent else { return }
                            if let composerEventHandler, let captureSessionID {
                                _ = await composerEventHandler(.liveTranscript(
                                    sessionID: captureSessionID,
                                    finalizedText: update.finalizedText,
                                    volatileText: update.volatileText
                                ))
                            }
                        }
                    }
                ) else {
                    return nil
                }
                startedSession = session
                try Task.checkCancellation()

                let coordinator = LiveSegmentTranscriptionCoordinator(
                    session: session,
                    circularBuffer: buffer,
                    startIndex: startIndex,
                    sampleRate: sampleRate,
                    progress: progress
                )
                await coordinator.start()
                return coordinator
            } catch {
                if let startedSession {
                    await startedSession.cancel()
                }
                if publishesToCapture {
                    KeyboardDebugLog.shared.log("[PersistentRecorder] Live Apple Speech setup failed; using batch transcription: \(error.localizedDescription)")
                }
                return nil
            }
        }
    }

    private func cancelLiveTranscription() {
        guard let setupTask = liveTranscriptionSetupTask else { return }
        liveTranscriptionSetupTask = nil
        setupTask.cancel()
        Task.detached {
            if let coordinator = await setupTask.value {
                await coordinator.cancel()
            }
        }
    }

    private func startVoiceAutoStopIfSupported(
        command: RecordingCommand,
        startIndex: Int64
    ) {
        cancelEndOfSpeechDetection()

        guard let capturePath = VoiceAutoStopPolicy.capturePath(for: command),
              AppConstants.voiceAutoStopEnabled(for: capturePath),
              VoiceActivityModelAsset.isInstalled else {
            return
        }

        let requestID = command.requestId
        let service = voiceActivityDetectionService
        let buffer = circularBuffer
        let minimumSilenceDuration = AppConstants.voiceAutoStopPauseDuration
        let endOfSpeechAction = VoiceAutoStopPolicy.endOfSpeechAction(for: command) ?? .endRecording

        endOfSpeechSetupTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let session = try await service.makeStreamingSession(
                    minimumSilenceDuration: minimumSilenceDuration
                )
                try Task.checkCancellation()

                let isStillActive = await MainActor.run { [weak self] in
                    self?.isSegmentActive == true && self?.segmentRequestId == requestID
                }
                guard isStillActive else { return nil }

                let coordinator = VoiceAutoStopCoordinator(
                    requestID: requestID,
                    session: session,
                    circularBuffer: buffer,
                    startIndex: startIndex
                ) { [weak self] in
                    guard let self,
                          self.isSegmentActive,
                          self.segmentRequestId == requestID else { return }
                    switch endOfSpeechAction {
                    case .endRecording:
                        log.log("[PersistentRecorder] ⏹ Auto-stopping after voice pause: \(requestID.prefix(8))")
                        self.handleStopSegment(
                            RecordingCommand(requestId: requestID, action: .stopSegment),
                            trigger: .endOfSpeech
                        )
                    case .commitSegmentAndContinue:
                        log.log("[PersistentRecorder] 🔁 End of speech — committing dictation segment, session continues: \(requestID.prefix(8))")
                        Task { @MainActor [weak self] in
                            await self?.commitContinuousDictationSegment(requestId: requestID)
                        }
                    }
                }
                await coordinator.start()
                await MainActor.run { [weak self] in
                    log.log("[PersistentRecorder] Voice pause detection armed for \(requestID.prefix(8)) path=\(capturePath.rawValue) action=\(endOfSpeechAction)")
                    self?.prepareContinuousDictationSessionIfNeeded(
                        command: command,
                        requestId: requestID,
                        action: endOfSpeechAction
                    )
                }
                return coordinator
            } catch is CancellationError {
                return nil
            } catch {
                await MainActor.run {
                    log.log("[PersistentRecorder] Voice pause detection unavailable; manual stop remains active: \(error.localizedDescription)")
                }
                return nil
            }
        }
    }

    /// Track the continuous-session state after a successful arm. Runs on the
    /// main actor once the coordinator has started, while the armed request
    /// still owns the active segment.
    private func prepareContinuousDictationSessionIfNeeded(
        command: RecordingCommand,
        requestId: String,
        action: VoiceAutoStopEndOfSpeechAction
    ) {
        guard action == .commitSegmentAndContinue,
              isSegmentActive,
              segmentRequestId == requestId else { return }
        continuousDictationCommand = command
        guard continuousDictationSession == nil else { return }
        continuousDictationSession = ContinuousDictationSession()
        log.log("[PersistentRecorder] 🔁 Continuous dictation session armed")
    }

    private func cancelEndOfSpeechDetection() {
        guard let setupTask = endOfSpeechSetupTask else { return }
        endOfSpeechSetupTask = nil
        setupTask.cancel()
        Task.detached {
            if let coordinator = await setupTask.value {
                await coordinator.cancel()
            }
        }
    }

    // MARK: - Continuous Dictation (commit-and-rearm)

    /// Commit the finished dictation span through the standard delivery
    /// handoff and re-arm end-of-speech detection from the buffer cursor —
    /// without stopping the microphone, the duration timer, or the Live
    /// Activity. Only the finished span is closed out; the recording session
    /// stays alive for the next thought.
    private func commitContinuousDictationSegment(requestId: String) async {
        guard isSegmentActive, segmentRequestId == requestId else { return }
        // Manual pauses never commit: paused dictation keeps accumulating
        // into the next committed span once resumed (deliberate pause
        // behavior).
        guard !isSegmentPaused else { return }
        guard let command = continuousDictationCommand,
              let session = continuousDictationSession,
              let completionMode = segmentCompletionMode,
              completionMode != .keyboardTranscription else {
            // Missing continuation state must never strand a live session:
            // fall back to the classic end-of-speech stop.
            log.log("[PersistentRecorder] ⚠️ Continuous commit state unavailable — stopping instead")
            handleStopSegment(
                RecordingCommand(requestId: requestId, action: .stopSegment),
                trigger: .endOfSpeech
            )
            return
        }

        let endIndex = circularBuffer.totalSamplesWritten
        guard let samples = extractSegmentSamples(endIndex: endIndex) else {
            // Neither the preview buffer nor the durable journal could provide
            // the full span. End through the standard recovery path.
            log.log("[PersistentRecorder] ❌ Continuous span audio was overwritten — ending session")
            handleStopSegment(
                RecordingCommand(requestId: requestId, action: .stopSegment),
                trigger: .endOfSpeech
            )
            return
        }

        let maximumAmplitude = samples.reduce(Float(0)) { max($0, abs($1)) }
        guard ContinuousDictationSession.isDeliverableSpan(
            sampleCount: samples.count,
            maximumAmplitude: maximumAmplitude,
            sampleRate: whisperSampleRate
        ) else {
            // Only an empty span can be skipped. Keep any journal rather than
            // deleting a recovery source on the strength of an input heuristic.
            log.log("[PersistentRecorder] ⏭ Empty continuous span — skipping commit")
            _ = finalizeSegmentJournal()
            rearmContinuousDictation(command: command, fromIndex: endIndex)
            return
        }

        let commitID = UUID()
        let deliveryRequestId = session.nextDeliveryRequestID(for: requestId)
        guard let wavURL = writeWAV(samples: samples) else {
            // Keep the span anchored at its original start so the next commit
            // retries it together with the span that follows; the durable
            // journal and the live session keep appending in the meantime.
            // Only end-of-speech detection needs a fresh arm, because the
            // firing coordinator has finished itself.
            log.log("[PersistentRecorder] ⚠️ Continuous span could not be staged — will retry at the next commit")
            lastError = String(localized: "A dictation segment could not be saved and will be retried")
            startVoiceAutoStopIfSupported(command: command, startIndex: endIndex)
            return
        }
        session.recordCommittedSegment()

        // Finish the live Apple Speech session for this span. Its finalized
        // text can be delivered to the Capture draft immediately; the durable
        // queue re-uses the same commit ID so its later batch transcript is
        // de-duplicated instead of appended twice.
        let liveSetupTask = liveTranscriptionSetupTask
        let finishedLiveSessionID = liveCaptureSessionID
        var liveFinalText: String?
        if let liveSetupTask, let coordinator = await liveSetupTask.value {
            liveFinalText = (try? await coordinator.finish(through: endIndex))?.text
        }
        // The commit's assumptions were invalidated while the live finish was
        // suspended. If the segment was stopped, the standard stop path already
        // delivered the full span — drop this duplicate WAV. If it was merely
        // paused, end through the stop path as well: its paused-tail exclusion
        // keeps the extraction correct without corrupting pause bookkeeping.
        guard isSegmentActive, segmentRequestId == requestId else {
            try? FileManager.default.removeItem(at: wavURL)
            return
        }
        guard !isSegmentPaused else {
            try? FileManager.default.removeItem(at: wavURL)
            log.log("[PersistentRecorder] ⏸ Paused during dictation commit — ending session through the standard stop path")
            handleStopSegment(
                RecordingCommand(requestId: requestId, action: .stopSegment),
                trigger: .endOfSpeech
            )
            return
        }

        if let finishedLiveSessionID, let captureDraftEventHandler {
            if case .captureDraft = completionMode {
                let trimmedLiveText = liveFinalText?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmedLiveText.isEmpty {
                    let delivered = await captureDraftEventHandler(.transcript(
                        trimmedLiveText,
                        draftRequestID: segmentDraftRequestID,
                        liveSessionID: finishedLiveSessionID,
                        deliveryID: commitID
                    ))
                    liveFinalText = delivered ? trimmedLiveText : nil
                } else {
                    liveFinalText = nil
                }
                // The finished live session's preview must not linger: either the
                // delivered final text committed it, or the volatile preview is
                // dropped so the next span's session can take over cleanly.
                if liveFinalText == nil {
                    _ = await captureDraftEventHandler(.cancelLiveTranscript(sessionID: finishedLiveSessionID))
                }
            }
        }

        enqueueContinuousDictationSegment(
            audioURL: wavURL,
            journalURL: finalizeSegmentJournal(),
            deliveryRequestId: deliveryRequestId,
            commitID: commitID,
            samples: samples,
            completionMode: completionMode
        )
        if let finishedLiveSessionID,
           let captureDraftEventHandler,
           completionMode.previewsLiveTranscriptInComposer(commandOrigin: command.origin),
           case .runVox = completionMode {
            // Every immediate-mode span is sent independently. Remove its
            // UI-only composer text after handoff, before the next live session.
            _ = await captureDraftEventHandler(.cancelLiveTranscript(sessionID: finishedLiveSessionID))
        }

        rearmContinuousDictation(command: command, fromIndex: endIndex)
    }

    /// Continue the same recording session after a committed or skipped span:
    /// re-anchor the segment to the commit boundary, roll the durable journal,
    /// restart live transcription from the cursor, re-arm end-of-speech
    /// detection with a fresh VAD session, and re-anchor the duration clock
    /// to the new span. The microphone and
    /// the segment identity stay untouched.
    private func rearmContinuousDictation(
        command: RecordingCommand,
        fromIndex: Int64
    ) {
        segmentStartIndex = fromIndex
        segmentPausedRanges = []
        segmentPauseStartIndex = nil
        segmentElapsedBeforePause = 0
        segmentStartedAt = Date().timeIntervalSince1970
        // Each committed dictation span is its own file, named by its start.
        recordingTakeStartedAt = segmentStartedAt
        startSegmentJournal(requestID: command.requestId)
        startLiveTranscriptionIfSupported(
            command: command,
            startIndex: fromIndex,
            language: segmentLanguage ?? command.language ?? "auto"
        )
        startVoiceAutoStopIfSupported(command: command, startIndex: fromIndex)
        startDurationTimer()
    }

    /// Stage a committed continuous-dictation span through the same durable
    /// handoff the manual stop path uses, while the recorder stays live. The
    /// commit ID doubles as the job ID and the draft transcript delivery ID
    /// so the queue's later batch transcript de-duplicates against any text
    /// the live session already delivered.
    private func enqueueContinuousDictationSegment(
        audioURL: URL,
        journalURL: URL?,
        deliveryRequestId: String,
        commitID: UUID,
        samples: [Float],
        completionMode: RecordingCompletionMode
    ) {
        let presetSnapshot = segmentPresetSnapshot
            ?? RecordingCompletionMode.presetSnapshot(
                for: completionMode,
                lookup: { CapturePresetStore.flow(id: $0) },
                fallback: { CapturePresetStore.selectedFlow() }
            )
        let voiceProcessingConfiguration = segmentVoiceProcessingConfiguration
        let draftRequestID = segmentDraftRequestID
        let modelId = segmentModelId ?? AppConstants.defaultTranscriptionBackendID
        let language = segmentLanguage ?? "auto"
        let duration = TimeInterval(samples.count) / whisperSampleRate
        // Read before rearm resets the clock for the next span.
        let recordingStartedAt = recordingTakeStartDate
        let originLocationTask = beginOriginLocationResolution(
            requestID: deliveryRequestId,
            completionMode: completionMode,
            commandOrigin: segmentOrigin,
            presetOverride: presetSnapshot
        )
        let delivery: RecordingJobDelivery = {
            if case .runVox = completionMode, let presetSnapshot {
                return .preset(presetSnapshot)
            }
            return completionMode.recordingJobDelivery
        }()
        let fallbackModelID = AppConstants.sharedDefaults?.string(
            forKey: AppConstants.selectedFallbackModelKey
        )
        let queueConfiguration = RecordingQueuePreferences.load()
        guard let handoffIntentStore = AppConstants.recordingsDirectoryURL.map(
            RecordingJobHandoffIntentStore.init(recordingsDirectoryURL:)
        ) else {
            lastError = String(localized: "The recording handoff could not be preserved. The original audio was preserved.")
            discardOriginLocationResolution(originLocationTask, requestID: deliveryRequestId)
            return
        }
        do {
            try handoffIntentStore.save(RecordingJobHandoffIntent(
                jobID: commitID,
                audioFilename: audioURL.lastPathComponent,
                relatedAudioFilenames: [journalURL?.lastPathComponent].compactMap { $0 },
                requestID: deliveryRequestId,
                draftRequestID: draftRequestID,
                liveSessionID: nil,
                captureSource: CaptureSource.recordingSource(for: segmentOrigin),
                locationOutcome: presetSnapshot?.locationPolicy.isEnabled == true
                    ? .unavailable(.unavailable, attemptedAt: Date())
                    : nil,
                recordingStartedAt: recordingStartedAt,
                duration: duration,
                source: .iOSApp,
                delivery: delivery,
                voiceProcessingConfiguration: voiceProcessingConfiguration,
                modelID: modelId,
                fallbackModelID: fallbackModelID,
                language: language,
                configuration: queueConfiguration
            ))
        } catch {
            lastError = String(localized: "The recording handoff could not be preserved. The original audio was preserved.")
            discardOriginLocationResolution(originLocationTask, requestID: deliveryRequestId)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let originSnapshot = await originLocationTask?.value
            guard originLocationTask == nil || originSnapshot != nil else {
                self.lastError = String(localized: "Shared capture storage is unavailable. The recording was preserved.")
                return
            }
            do {
                guard let stagedIntent = try handoffIntentStore.load(jobID: commitID) else {
                    throw NSError(domain: "RecordingHandoff", code: 2)
                }
                try handoffIntentStore.save(stagedIntent.finalized(
                    audioFilename: audioURL.lastPathComponent,
                    relatedAudioFilenames: [journalURL?.lastPathComponent].compactMap { $0 },
                    duration: duration,
                    captureSource: originSnapshot?.source,
                    locationOutcome: originSnapshot?.outcome
                ))
            } catch {
                self.lastError = String(localized: "The recording handoff could not be preserved. The original audio was preserved.")
                return
            }
            self.enqueueAppRecording(
                audioURL: audioURL,
                requestId: deliveryRequestId,
                modelId: modelId,
                fallbackModelId: fallbackModelID,
                language: language,
                duration: duration,
                completionMode: completionMode,
                jobID: commitID,
                draftRequestID: draftRequestID,
                liveSessionID: nil,
                recordingStartedAt: recordingStartedAt,
                fallbackRecoveryURL: journalURL,
                captureSource: originSnapshot?.source,
                locationOutcome: originSnapshot?.outcome,
                presetSnapshot: presetSnapshot,
                voiceProcessingConfiguration: voiceProcessingConfiguration,
                queueConfiguration: queueConfiguration,
                finishCaptureHandoff: true
            )
        }
    }

    private func clearCaptureLiveTranscription(requestId: String?) {
        guard let requestId, liveCaptureRequestId == requestId else { return }
        let shouldCancelComposerPreview = liveCaptureComposerRequestId == requestId
        let cancelledSessionID = liveCaptureSessionID
        liveCaptureRequestId = nil
        liveCaptureComposerRequestId = nil
        liveCaptureSessionID = nil
        guard shouldCancelComposerPreview,
              let cancelledSessionID,
              let captureDraftEventHandler else { return }
        Task { @MainActor in
            _ = await captureDraftEventHandler(.cancelLiveTranscript(sessionID: cancelledSessionID))
        }
    }

    private enum SegmentStopTrigger: String {
        case manual
        case endOfSpeech
    }

    /// Mark the end of a segment — extract audio and transcribe.
    private func handleStopSegment(
        _ command: RecordingCommand,
        trigger: SegmentStopTrigger = .manual
    ) {
        osLog.notice("⏹ handleStopSegment called — trigger=\(trigger.rawValue) isSegmentActive=\(self.isSegmentActive) segmentRequestId=\(self.segmentRequestId ?? "nil") command.requestId=\(command.requestId)")
        guard isSegmentActive else {
            if processingRequestId == command.requestId {
                log.log("[PersistentRecorder] Ignoring duplicate stop for request already transcribing: \(command.requestId.prefix(8))")
                return
            }
            if command.origin == .liveActivity {
                log.log("[PersistentRecorder] Ignoring Live Activity stop because no segment is active")
                return
            }

            log.log("[PersistentRecorder] ⚠️ stopSegment but no active segment")
            osLog.error("❌ stopSegment but isSegmentActive=false! Writing error response.")
            // Write an error response so the keyboard doesn't get stuck in "Transcribing…" forever
            let requestId = segmentRequestId ?? command.requestId
            writeErrorResponse(
                requestId: requestId,
                message: String(localized: "Recording session expired — please try again")
            )
            clearCaptureLiveTranscription(requestId: requestId)
            return
        }

        guard let requestId = command.resolvedStopRequestId(activeRequestId: segmentRequestId) else {
            log.log("[PersistentRecorder] ⚠️ Ignoring stop for mismatched request \(command.requestId.prefix(8))")
            return
        }
        let flowId = segmentFlowId ?? command.flowId ?? CapturePresetStore.selectedFlowId()
        let completionMode = segmentCompletionMode
            ?? .completionMode(forExternalCommand: command, fallbackFlowID: flowId)
        let presetSnapshot = segmentPresetSnapshot
            ?? RecordingCompletionMode.presetSnapshot(
                for: completionMode,
                lookup: { CapturePresetStore.flow(id: $0) },
                fallback: { CapturePresetStore.selectedFlow() }
            )
        // Snapshot every identity needed by the asynchronous handoff before any
        // clearSegmentState call can reset the mutable recorder session.
        let handoffSnapshot = Self.handoffSnapshot(
            draftRequestID: segmentDraftRequestID,
            liveSessionID: liveCaptureSessionID,
            presetSnapshot: presetSnapshot,
            voiceProcessingConfiguration: segmentVoiceProcessingConfiguration
        )
        let draftRequestID = handoffSnapshot.draftRequestID
        let captureSessionID = handoffSnapshot.liveSessionID
        let voiceProcessingConfiguration = handoffSnapshot.voiceProcessingConfiguration
        // Start origin acquisition at the stop event, before audio extraction or
        // transcription. Legacy insertion-only keyboard and draft modes skip it.
        let originLocationTask = beginOriginLocationResolution(
            requestID: requestId,
            completionMode: completionMode,
            commandOrigin: command.origin ?? segmentOrigin,
            presetOverride: presetSnapshot
        )
        processingRequestId = requestId
        progressRequestId = requestId
        lastPublishedTranscriptionPercent = nil
        transcriptionProgress = nil
        transcribingCompletionMode = completionMode
        transcribingCommandOrigin = command.origin ?? segmentOrigin
        // Copy the origin-time segment value, not the stop-time fallback lookup.
        transcribingOriginDisplay = transcribingCommandOrigin == .keyboardExtension
            ? nil : completionMode.originDisplay(presetSnapshot: segmentPresetSnapshot)
        if completionMode == .keyboardTranscription {
            processingRequestId = requestId
            progressRequestId = requestId
            lastPublishedTranscriptionPercent = nil
            transcriptionProgress = nil
            transcribingCompletionMode = completionMode
        }
        log.log("[PersistentRecorder] ⏹ Stopping segment: \(requestId.prefix(8)) trigger=\(trigger.rawValue) (segmentRequestId=\(segmentRequestId?.prefix(8) ?? "nil"), command.requestId=\(command.requestId.prefix(8)))")
        osLog.notice("⏹ Stopping segment: \(requestId)")

        stopDurationTimer()
        isSegmentActive = false
        // Fix the stop cursor before detaching/draining the journal. The audio
        // tap can keep filling the preview ring while disk writes finish.
        let endIndex = segmentJournalLock.withLock { circularBuffer.totalSamplesWritten }
        let keptAudioURL = finalizeKeptAudio()
        let segmentJournalURL = finalizeSegmentJournal()
        // The kept High/Lossless file belongs to the queued job once the
        // app-recording handoff starts; every earlier exit removes it.
        var keptAudioHandedOff = false
        defer {
            if !keptAudioHandedOff, let keptAudioURL {
                try? FileManager.default.removeItem(at: keptAudioURL)
            }
        }
        cancelEndOfSpeechDetection()
        TranscriptionIPC.clearAudioLevel()

        // Close any in-flight pause so the final extraction and the live
        // transcription finish both exclude audio captured while paused.
        let pausedTailExclusionEnd: Int64?
        if isSegmentPaused {
            if let pauseStart = segmentPauseStartIndex, endIndex > pauseStart {
                segmentPausedRanges.append((pauseStart, endIndex))
            }
            segmentPauseStartIndex = nil
            isSegmentPaused = false
            pausedTailExclusionEnd = endIndex
        } else {
            pausedTailExclusionEnd = nil
        }

        // Extract audio from the circular buffer, excluding paused ranges
        guard let samples = extractSegmentSamples(endIndex: endIndex, journalURL: segmentJournalURL) else {
            // Two distinct failure modes land here. Distinguish them so the
            // log is actionable and we only self-heal when appropriate.
            if endIndex == segmentStartIndex {
                // The audio tap is not delivering samples — usually because
                // iOS disconnected it during an interruption that we never
                // saw an `.ended` event for (app was backgrounded during a
                // call, phone locked for hours, etc.). Recover by rebuilding
                // the engine + tap from scratch so the next recording works.
                log.log("[PersistentRecorder] ❌ Audio tap not delivering samples — restarting listening to recover")
                if shouldAutoStopListeningAfterCurrentRecording {
                    finishStoppedSegmentWithError(
                        requestId: requestId,
                        message: String(localized: "Microphone wasn't receiving audio — please try again"),
                        originLocationTask: originLocationTask
                    )
                } else {
                    writeErrorResponse(
                        requestId: requestId,
                        message: String(localized: "Microphone wasn't receiving audio — please try again")
                    )
                    clearCaptureLiveTranscription(requestId: requestId)
                    processingRequestId = nil
                    transcribingCompletionMode = nil
                    transcribingCommandOrigin = nil
                    discardOriginLocationResolution(originLocationTask, requestID: requestId)
                    clearSegmentState()
                    recordingQueue.setCaptureActive(false)
                    stopListening()
                    // The failed take has ended; restart the mono listening input.
                    startListening(stereoEligible: false)
                }
            } else {
                log.log("[PersistentRecorder] ❌ Could not extract audio — data was overwritten")
                finishStoppedSegmentWithError(
                    requestId: requestId,
                    message: String(localized: "Audio buffer overwritten — try a shorter recording"),
                    originLocationTask: originLocationTask
                )
            }
            return
        }

        let durationSec = Float(samples.count) / Float(whisperSampleRate)
        log.log("[PersistentRecorder] Extracted \(samples.count) samples (\(String(format: "%.1f", durationSec))s)")

        if completionMode == .keyboardTranscription,
           samples.count <= Int(whisperSampleRate * 0.3) {
            log.log("[PersistentRecorder] ⚠️ Segment too short (<0.3s)")
            finishStoppedSegmentWithError(
                requestId: requestId,
                message: String(localized: "Recording too short"),
                originLocationTask: originLocationTask
            )
            return
        }

        // Distinguish a muted/stalled input from quiet audio. None of these
        // preflight failures means a recognizer actually looked for speech.
        let maxAmp = samples.reduce(Float(0)) { max($0, abs($1)) }
        let isInputMuted: Bool
        if #available(iOS 17.0, *) {
            isInputMuted = AVAudioApplication.shared.isInputMuted
        } else {
            isInputMuted = false
        }
        log.log("[PersistentRecorder] Audio maxAmp=\(String(format: "%.7g", maxAmp)) inputMuted=\(isInputMuted)")
        if completionMode == .keyboardTranscription,
           let failure = RecordingInputValidation.failure(maxAmplitude: maxAmp, isInputMuted: isInputMuted) {
            log.log("[PersistentRecorder] ⚠️ Input validation failed: \(failure)")
            finishStoppedSegmentWithError(
                requestId: requestId,
                message: failure.message,
                originLocationTask: originLocationTask
            )
            return
        }

        // App recordings preserve every captured sample, including short,
        // quiet and silent audio. Speech eligibility must never gate storage.
        // Write WAV file
        guard let wavURL = writeWAV(samples: samples) else {
            finishStoppedSegmentWithError(
                requestId: requestId,
                message: String(localized: "Failed to save audio"),
                originLocationTask: originLocationTask
            )
            return
        }

        log.log("[PersistentRecorder] WAV written: \(wavURL.lastPathComponent)")

        if completionMode != .keyboardTranscription {
            let modelId = segmentModelId ?? command.modelId ?? AppConstants.defaultTranscriptionBackendID
            let language = segmentLanguage ?? command.language ?? "auto"
            let duration = TimeInterval(durationSec)
            // High/Lossless: the queued job owns the kept 48 kHz recording and
            // transcribes a 16 kHz copy of it. Speech keeps the 16 kHz WAV.
            keptAudioHandedOff = true
            let jobAudioURL = keptAudioURL ?? wavURL
            let jobRelatedAudioFilenames = [
                keptAudioURL == nil ? nil : wavURL.lastPathComponent,
                segmentJournalURL?.lastPathComponent,
            ].compactMap { $0 }

            if shouldAutoStopListeningAfterCurrentRecording {
                if UIApplication.shared.applicationState == .active {
                    stopListening()
                } else {
                    // Backgrounded one-shot (recording toggled from a shortcut
                    // or hardware trigger): keep the audio session active so
                    // iOS cannot suspend the process while the queued job
                    // transcribes and delivers — a suspended process strands
                    // the Live Activity in "Working" until the app is opened.
                    // executeQueuedJob tears the session down when done.
                    shouldEndLiveActivityAfterCurrentTranscription = true
                }
            } else {
                LiveActivityController.shared.update(
                    isSegmentActive: false,
                    isTranscribing: false,
                    startedAt: nil
                )
            }
            let jobID = captureSessionID ?? UUID()
            let recordingStartedAt = recordingTakeStartDate
            let delivery: RecordingJobDelivery = {
                if case .runVox = completionMode, let presetSnapshot {
                    return .preset(presetSnapshot)
                }
                return completionMode.recordingJobDelivery
            }()
            let fallbackModelID = AppConstants.sharedDefaults?.string(
                forKey: AppConstants.selectedFallbackModelKey
            )
            let queueConfiguration = RecordingQueuePreferences.load()
            let handoffIntentStore = AppConstants.recordingsDirectoryURL.map(
                RecordingJobHandoffIntentStore.init(recordingsDirectoryURL:)
            )
            guard let handoffIntentStore else {
                lastError = String(localized: "The recording handoff could not be preserved. The original audio was preserved.")
                discardOriginLocationResolution(originLocationTask, requestID: requestId)
                clearSegmentState()
                recordingQueue.setCaptureActive(false)
                return
            }
            do {
                try handoffIntentStore.save(RecordingJobHandoffIntent(
                    jobID: jobID,
                    audioFilename: jobAudioURL.lastPathComponent,
                    relatedAudioFilenames: jobRelatedAudioFilenames,
                    requestID: requestId,
                    draftRequestID: draftRequestID,
                    liveSessionID: captureSessionID,
                    captureSource: CaptureSource.recordingSource(for: command.origin ?? segmentOrigin),
                    locationOutcome: presetSnapshot?.locationPolicy.isEnabled == true
                        ? .unavailable(.unavailable, attemptedAt: Date())
                        : nil,
                    recordingStartedAt: recordingStartedAt,
                    duration: duration,
                    source: .iOSApp,
                    delivery: delivery,
                    voiceProcessingConfiguration: voiceProcessingConfiguration,
                    modelID: modelId,
                    fallbackModelID: fallbackModelID,
                    language: language,
                    configuration: queueConfiguration
                ))
            } catch {
                lastError = String(localized: "The recording handoff could not be preserved. The original audio was preserved.")
                discardOriginLocationResolution(originLocationTask, requestID: requestId)
                clearSegmentState()
                recordingQueue.setCaptureActive(false)
                return
            }
            if case .runVox = completionMode,
               completionMode.previewsLiveTranscriptInComposer(
                   commandOrigin: command.origin ?? segmentOrigin
               ) {
                // The queued Preset now owns the recording. Its composer text
                // was only a live preview and must not block a subsequent capture.
                clearCaptureLiveTranscription(requestId: requestId)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let originSnapshot = await originLocationTask?.value
                guard originLocationTask == nil || originSnapshot != nil else {
                    self.lastError = String(localized: "Shared capture storage is unavailable. The recording was preserved.")
                    self.endStopHandoffQueuePause()
                    return
                }
                do {
                    guard let stagedIntent = try handoffIntentStore.load(jobID: jobID) else {
                        throw NSError(domain: "RecordingHandoff", code: 2)
                    }
                    try handoffIntentStore.save(stagedIntent.finalized(
                        audioFilename: jobAudioURL.lastPathComponent,
                        relatedAudioFilenames: jobRelatedAudioFilenames,
                        duration: duration,
                        captureSource: originSnapshot?.source,
                        locationOutcome: originSnapshot?.outcome
                    ))
                } catch {
                    self.lastError = String(localized: "The recording handoff could not be preserved. The original audio was preserved.")
                    self.endStopHandoffQueuePause()
                    return
                }
                self.enqueueAppRecording(
                    audioURL: jobAudioURL,
                    requestId: requestId,
                    modelId: modelId,
                    fallbackModelId: fallbackModelID,
                    language: language,
                    duration: duration,
                    completionMode: completionMode,
                    jobID: jobID,
                    draftRequestID: draftRequestID,
                    liveSessionID: captureSessionID,
                    recordingStartedAt: recordingStartedAt,
                    fallbackRecoveryURL: segmentJournalURL,
                    captureSource: originSnapshot?.source,
                    locationOutcome: originSnapshot?.outcome,
                    presetSnapshot: presetSnapshot,
                    voiceProcessingConfiguration: voiceProcessingConfiguration,
                    queueConfiguration: queueConfiguration,
                    finishCaptureHandoff: true
                )
            }
            clearSegmentState()
            TranscriptionIPC.clearStatus()
            WatchRecordingController.shared.publishState()
            return
        }

        recordingQueue.interruptForInteractiveWork()

        // Update status to transcribing. If this was a one-shot recording,
        // tear down audio capture now (restoring system haptics) while leaving
        // the Live Activity visible in a lightweight processing state.
        isTranscribing = true
        let recordingStartedAt = segmentStartedAt
        let takeStartedAt = recordingTakeStartedAt
        let transcriptionStartedAt = Date().timeIntervalSince1970
        TranscriptionIPC.writeStatus(RecordingStatus(
            requestId: requestId,
            phase: .transcribing,
            recordingStartedAt: recordingStartedAt,
            recordingStoppedAt: transcriptionStartedAt
        ))
        LiveActivityController.shared.update(isSegmentActive: false, isTranscribing: true, startedAt: nil)
        WatchRecordingController.shared.publishState()

        // Request background time before deactivating the audio session. One-shot
        // recordings may be stopped from the Lock Screen/Dynamic Island while the
        // app is backgrounded, and transcription still needs time to finish.
        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            log.log("[PersistentRecorder] ⚠️ Background task expired")
            // Safety net when the session was kept alive through transcription:
            // tear it down rather than leaving the microphone running.
            if let self,
               self.shouldAutoStopListeningAfterCurrentRecording,
               !self.isSegmentActive {
                self.stopListening()
            }
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }

        if shouldAutoStopListeningAfterCurrentRecording {
            shouldEndLiveActivityAfterCurrentTranscription = true
            // Backgrounded one-shots (recording toggled from a shortcut or
            // hardware trigger) keep the audio session active through
            // transcription: a suspendable process freezes mid-processing and
            // strands the Live Activity in a "Working" state until the app is
            // reopened. The completion and error paths stop listening, and the
            // task-expiry handler above is the safety net. Foreground stops
            // keep the early teardown so system haptics recover immediately.
            if UIApplication.shared.applicationState == .active {
                stopListening(endLiveActivity: false)
            }
        }

        // Transcribe
        let modelId = segmentModelId ?? command.modelId ?? AppConstants.defaultTranscriptionBackendID
        let language = segmentLanguage ?? command.language ?? "auto"
        let duration = TimeInterval(durationSec)
        let liveSetupTask = liveTranscriptionSetupTask
        liveTranscriptionSetupTask = nil

        Task.detached(priority: .userInitiated) { [self] in
            var liveResult: OnDeviceTranscriptionResult?
            var usesLiveDelivery = false
            if let liveSetupTask,
               let coordinator = await liveSetupTask.value {
                do {
                    if let pausedTailExclusionEnd {
                        await coordinator.resume(until: pausedTailExclusionEnd)
                    }
                    let output = try await coordinator.finish(through: endIndex)
                    liveResult = OnDeviceTranscriptionResult(
                        text: output.text,
                        backendID: TranscriptionBackendID.appleSpeech,
                        backendName: "Apple Speech",
                        backendKind: .appleSpeech,
                        language: output.language
                    )
                } catch {
                    await coordinator.cancel()
                    await MainActor.run {
                        log.log("[PersistentRecorder] Live Apple Speech failed; using batch fallback: \(error.localizedDescription)")
                    }
                }
                usesLiveDelivery = await coordinator.hasPublishedFinalizedText()
            }

                do {
                let cleanupResult = try await KeyboardRecordingArtifactRetention.perform(
                    wavURL: wavURL,
                    journalURL: segmentJournalURL
                ) {
                    _ = try await self.transcribe(
                        audioURL: wavURL,
                        modelId: modelId,
                        language: language,
                        requestId: requestId,
                        duration: duration,
                        completionMode: completionMode,
                        sourceAudioURL: wavURL,
                        resolvedResult: liveResult,
                        usesLiveDelivery: usesLiveDelivery,
                        recordingStartedAt: takeStartedAt,
                        transcriptionStartedAt: transcriptionStartedAt,
                        originLocationTask: originLocationTask,
                        presetSnapshot: presetSnapshot,
                        cleanupWorkingAudio: false
                    )
                }
                if !cleanupResult.didRemoveAllArtifacts {
                    KeyboardDebugLog.shared.log(
                        "[PersistentRecorder] Keyboard delivery succeeded; "
                        + "retained \(cleanupResult.retainedArtifactCount) artifact(s) after cleanup failure; "
                        + "unprotected=\(cleanupResult.unprotectedRetainedArtifactCount)"
                    )
                }
            } catch {
                // The transcription method has already published the interactive
                // keyboard error. Keep the WAV so support/recovery tooling can
                // recover it instead of deleting the only source recording.
                KeyboardDebugLog.shared.log("[PersistentRecorder] Keyboard transcription preserved after failure: \(error.localizedDescription)")
            }

            await MainActor.run {
                self.isTranscribing = false
                self.transcribingCompletionMode = nil
                self.transcribingCommandOrigin = nil
                if self.processingRequestId == requestId {
                    self.processingRequestId = nil
                    self.progressRequestId = nil
                    self.transcriptionProgress = nil
                    self.lastPublishedTranscriptionPercent = nil
                }
                self.finishLiveActivityAfterTranscription()
                self.recordingQueue.finishInteractiveWork(includeIdle: true)
                WatchRecordingController.shared.publishState()
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
            }
        }

        // Clear segment state
        clearSegmentState()
    }

    private func finishStoppedSegmentWithError(
        requestId: String,
        message: String,
        originLocationTask: Task<CaptureRecordingOriginSnapshot?, Never>? = nil
    ) {
        writeErrorResponse(requestId: requestId, message: message)
        discardOriginLocationResolution(originLocationTask, requestID: requestId)
        clearCaptureLiveTranscription(requestId: requestId)
        isTranscribing = false
        transcribingCompletionMode = nil
        transcribingCommandOrigin = nil
        if processingRequestId == requestId {
            isTranscribing = false
            transcribingCompletionMode = nil
            processingRequestId = nil
            progressRequestId = nil
            transcriptionProgress = nil
            lastPublishedTranscriptionPercent = nil
        }
        clearSegmentState()
        recordingQueue.setCaptureActive(false)

        if shouldAutoStopListeningAfterCurrentRecording {
            stopListening()
        } else {
            LiveActivityController.shared.update(isSegmentActive: false, isTranscribing: false, startedAt: nil)
            WatchRecordingController.shared.publishState()
        }
    }

    private func finishLiveActivityAfterTranscription() {
        guard !isSegmentActive else { return }
        if shouldEndLiveActivityAfterCurrentTranscription {
            shouldEndLiveActivityAfterCurrentTranscription = false
            LiveActivityController.shared.end()
        } else if isListening {
            LiveActivityController.shared.update(isSegmentActive: false, isTranscribing: false, startedAt: nil)
        }
    }

    static func handoffSnapshot(
        draftRequestID: UUID?,
        liveSessionID: UUID?,
        presetSnapshot: CapturePreset?,
        voiceProcessingConfiguration: RecordingVoiceProcessingConfiguration? = nil
    ) -> RecordingSegmentHandoffSnapshot {
        RecordingSegmentHandoffSnapshot(
            draftRequestID: draftRequestID,
            liveSessionID: liveSessionID,
            presetSnapshot: presetSnapshot,
            voiceProcessingConfiguration: voiceProcessingConfiguration
        )
    }

    private func clearSegmentState() {
        cancelLiveTranscription()
        resetLiveRecordingSurface()
        cancelEndOfSpeechDetection()
        continuousDictationSession = nil
        continuousDictationCommand = nil
        segmentRequestId = nil
        segmentModelId = nil
        segmentLanguage = nil
        segmentFlowId = nil
        segmentCompletionMode = nil
        segmentPresetSnapshot = nil
        segmentVoiceProcessingConfiguration = nil
        segmentOrigin = nil
        segmentDraftRequestID = nil
        segmentDuration = 0
        isSegmentPaused = false
        segmentPauseStartIndex = nil
        segmentPausedRanges = []
        segmentElapsedBeforePause = 0
        segmentJournalLock.withLock { journalPaused = false }
    }

    /// Cancel an active segment without transcribing.
    func cancelSegment(preserveAudioForRecovery: Bool = false) {
        guard isSegmentActive else { return }
        log.log("[PersistentRecorder] Cancelling segment")

        stopDurationTimer()
        isSegmentActive = false
        TranscriptionIPC.clearAudioLevel()
        clearCaptureLiveTranscription(requestId: segmentRequestId)
        let recoveryURL = finalizeSegmentJournal()
        if !preserveAudioForRecovery, let recoveryURL {
            try? FileManager.default.removeItem(at: recoveryURL)
        }
        clearSegmentState()
        recordingQueue.setCaptureActive(false)
        if let preparationError = lastBackendPreparationError, lastError == preparationError {
            lastError = nil
        }
        lastBackendPreparationError = nil
        if !preserveAudioForRecovery { discardedSegmentCount &+= 1 }

        TranscriptionIPC.clearStatus()
        LiveActivityController.shared.update(isSegmentActive: false, isTranscribing: false, startedAt: nil)
        WatchRecordingController.shared.publishState()
    }

    // MARK: - Active Recording Journal

    private func startSegmentJournal(requestID: String) {
        let oldWriter = segmentJournalLock.withLock { () -> IncrementalWAVWriter? in
            let oldWriter = segmentJournalWriter
            segmentJournalWriter = nil
            journalPaused = false
            return oldWriter
        }
        if oldWriter != nil {
            segmentJournalWriteQueue.sync {}
            _ = try? oldWriter?.finalize()
        }
        discardKeptAudio()
        // Count dual-mono frames per take, not across idle listening.
        _ = activeStereoScratch?.takeDuplicatedFrameCount()

        guard let directory = AppConstants.recordingsDirectoryURL else { return }
        let keptWriter = makeKeptAudioWriter(requestID: requestID, directory: directory)
        let safeRequestID = requestID
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            .prefix(80)
        let url = directory
            .appendingPathComponent("segment_active_\(safeRequestID)_\(UUID().uuidString.lowercased())")
            .appendingPathExtension("wav")
        do {
            let writer = try IncrementalWAVWriter(url: url, sampleRate: whisperSampleRate)
            var journalSeedCount = 0
            defer {
                // Outside the journal lock: the capture queue takes that lock.
                beginSpatialTake(requestID: requestID, directory: directory, journalSeedCount: journalSeedCount)
            }
            segmentJournalLock.withLock {
                // Serialize pre-roll seeding with microphone appends. This also
                // captures audio arriving while a continuous span was delivered.
                let end = circularBuffer.totalSamplesWritten
                let seed = Self.extractSegmentSamples(
                    from: circularBuffer, startIndex: segmentStartIndex,
                    endIndex: end, pausedRanges: segmentPausedRanges
                ) ?? []
                journalSeedCount = seed.count
                segmentJournalWriteQueue.async {
                    do { try writer.append(samples: seed) }
                    catch { log.log("[PersistentRecorder] Could not seed recording journal: \(error)") }
                }
                segmentJournalWriter = writer
                if let keptWriter, let history = keptAudioPreRoll {
                    // Same instant and same duration as the journal's seed,
                    // taken from the raw history appended under this lock.
                    let rate = keptAudioPreRollSampleRate
                    let keptSeed = KeptAudioFileWriter.preRollSeed(
                        from: history,
                        historySampleRate: rate,
                        journalSeedCount: seed.count,
                        journalSampleRate: whisperSampleRate,
                        channelCount: keptAudioPreRollChannelCount
                    )
                    segmentJournalWriteQueue.async {
                        do { try keptWriter.append(samples: keptSeed, sourceSampleRate: rate) }
                        catch { log.log("[PersistentRecorder] Could not seed kept recording: \(error)") }
                    }
                    keptAudioWriter = keptWriter
                } else if let keptWriter {
                    keptWriter.discard()
                }
            }
        } catch {
            log.log("[PersistentRecorder] ⚠️ Could not start durable recording journal: \(error.localizedDescription)")
        }
    }

    private func appendToSegmentJournal(
        _ samples: UnsafeBufferPointer<Float>,
        rawInput: UnsafeBufferPointer<Float>? = nil,
        rawSampleRate: Double = 0,
        rawChannelCount: Int = 1
    ) {
        segmentJournalLock.withLock {
            // Keep the ring cursor and journal seed boundary in the same lock.
            circularBuffer.append(samples)
            if let rawInput, !rawInput.isEmpty, let history = keptAudioPreRoll,
               rawSampleRate == keptAudioPreRollSampleRate,
               rawChannelCount == keptAudioPreRollChannelCount {
                // Idle cost for High/Lossless: one copy into a fixed ring.
                history.append(rawInput)
                if let keptWriter = keptAudioWriter, !journalPaused {
                    let owned = Array(rawInput)
                    segmentJournalWriteQueue.async {
                        do {
                            try keptWriter.append(samples: owned, sourceSampleRate: rawSampleRate)
                        } catch {
                            KeyboardDebugLog.shared.log(
                                "[PersistentRecorder] ⚠️ Kept recording write failed: \(error.localizedDescription)"
                            )
                        }
                    }
                }
            }
            guard let writer = segmentJournalWriter, !journalPaused else { return }
            let ownedSamples = Array(samples)
            segmentJournalWriteQueue.async {
                do {
                    try writer.append(samples: ownedSamples)
                } catch {
                    KeyboardDebugLog.shared.log(
                        "[PersistentRecorder] ⚠️ Durable recording journal write failed: \(error.localizedDescription)"
                    )
                }
            }
        }
    }

    private func finalizeSegmentJournal() -> URL? {
        // Callers that keep the High/Lossless file take it first with
        // `finalizeKeptAudio()`; anything still open here is abandoned.
        discardKeptAudio()
        let writer = segmentJournalLock.withLock { () -> IncrementalWAVWriter? in
            let writer = segmentJournalWriter
            segmentJournalWriter = nil
            return writer
        }
        guard let writer else { return nil }
        segmentJournalWriteQueue.sync {}
        do {
            return try writer.finalize()
        } catch {
            log.log("[PersistentRecorder] ⚠️ Could not finalize durable recording journal: \(error.localizedDescription)")
            return writer.url
        }
    }

    // MARK: - Recording Quality (kept audio)

    /// True when a one-shot recording may keep its audio, so it may record
    /// stereo. Keyboard dictation never keeps audio, and continuous dictation
    /// (voice auto-stop commits segments) never does either; both keep the
    /// mono input their transcripts have always used.
    static func oneShotMayKeepAudio(
        completionMode: RecordingCompletionMode?,
        flowId: String?,
        origin: RecordingCommand.Origin?,
        endOfSpeechAction: (RecordingCommand) -> VoiceAutoStopEndOfSpeechAction? = {
            VoiceAutoStopPolicy.endOfSpeechAction(for: $0)
        }
    ) -> Bool {
        let mode = completionMode ?? .runVox(flowID: flowId ?? CapturePresetStore.selectedFlowId())
        guard mode != .keyboardTranscription else { return false }
        let probe = RecordingCommand(
            requestId: "stereo-eligibility",
            action: .startSegment,
            origin: mode.commandOrigin(overriding: origin)
        )
        return endOfSpeechAction(probe) != .commitSegmentAndContinue
    }

    /// Applies the current Recording quality to the live tap. Called when
    /// listening starts and when the setting changes; the next recording uses
    /// it. A recording already in progress keeps its own writer.
    func recordingQualityDidChange() {
        // Mono ↔ stereo is chosen when a one-shot recording starts listening,
        // so a settings change never restarts a running engine.
        let quality = listeningRecordingQuality
        let (rate, channels) = segmentJournalLock.withLock {
            (keptAudioPreRollSampleRate, keptAudioPreRollChannelCount)
        }
        guard rate > 0 else { return }
        configureKeptAudioPreRoll(quality, inputSampleRate: rate, channelCount: channels)
    }

    private func configureKeptAudioPreRoll(
        _ quality: RecordingQuality,
        inputSampleRate: Double,
        channelCount: Int = 1
    ) {
        segmentJournalLock.withLock {
            // The tap feeds an open kept file only while the pre-roll exists,
            // so a take in progress keeps its buffer until its file closes
            // (finalizeKeptAudio/discardKeptAudio reapply the quality then).
            guard keptAudioWriter == nil else { return }
            let layoutChanged = keptAudioPreRollSampleRate != inputSampleRate
                || keptAudioPreRollChannelCount != channelCount
            keptAudioPreRollSampleRate = inputSampleRate
            keptAudioPreRollChannelCount = channelCount
            guard quality.recordsSeparateKeptAudio, inputSampleRate > 0 else {
                keptAudioPreRoll = nil
                return
            }
            if keptAudioPreRoll == nil || layoutChanged {
                // Whole frames: interleaved stereo needs twice the samples.
                let frames = Int((inputSampleRate * keptAudioPreRollSeconds).rounded(.up))
                keptAudioPreRoll = CircularAudioBuffer(capacity: frames * channelCount)
            }
        }
    }

    /// Opens a kept-audio writer for a recording that keeps its audio.
    /// Keyboard dictation and continuous dictation never keep audio.
    private func makeKeptAudioWriter(requestID: String, directory: URL) -> KeptAudioFileWriter? {
        let channelCount = segmentJournalLock.withLock { keptAudioPreRollChannelCount }
        let requested = segmentRecordingQuality
        // A route that keeps more than the listening session was set up for
        // (Keyboard Listening already running at Speech) still gets its kept
        // file, without the pre-roll history.
        if requested.recordsSeparateKeptAudio {
            let rate = segmentJournalLock.withLock { keptAudioPreRollSampleRate }
            if rate > 0 { configureKeptAudioPreRoll(requested, inputSampleRate: rate, channelCount: channelCount) }
        }
        let quality = RecordingQualityStorageGuard.effectiveQuality(
            requested: requested,
            availableBytes: RecordingQualityStorageGuard.availableBytes(at: directory),
            channelCount: channelCount
        )
        guard quality.recordsSeparateKeptAudio,
              let mode = segmentCompletionMode,
              mode != .keyboardTranscription,
              continuousDictationSession == nil,
              segmentJournalLock.withLock({ keptAudioPreRoll != nil }) else { return nil }
        // `kept_` is not a recoverable prefix. The file keeps this name until
        // the queue copies it, and only the handoff intent can claim it, so a
        // crash never recovers one take twice (see KeptAudioArtifacts).
        let url = KeptAudioArtifacts.makeURL(in: directory, requestID: requestID, quality: quality)
        do {
            return try KeptAudioFileWriter(url: url, quality: quality, channelCount: channelCount)
        } catch {
            log.log("[PersistentRecorder] ⚠️ Could not start \(quality.rawValue) recording; keeping Speech quality: \(error.localizedDescription)")
            return nil
        }
    }

    /// Starts the Spatial Audio kept file for a take, on the same timeline
    /// as the 16 kHz journal. Same eligibility and storage rules as
    /// `makeKeptAudioWriter`; without it the journal is the take's audio.
    private func beginSpatialTake(requestID: String, directory: URL, journalSeedCount: Int) {
        guard let spatialRecording else { return }
        let quality = RecordingQualityStorageGuard.effectiveQuality(
            requested: segmentRecordingQuality,
            availableBytes: RecordingQualityStorageGuard.availableBytes(at: directory),
            layout: .spatial
        )
        guard quality.recordsSeparateKeptAudio,
              let mode = segmentCompletionMode,
              mode != .keyboardTranscription,
              continuousDictationSession == nil else { return }
        let url = KeptAudioArtifacts.makeURL(
            in: directory,
            requestID: requestID,
            fileExtension: SpatialAudioRecordingFormat.fileExtension
        )
        let started = spatialRecording.beginTake(
            url: url,
            quality: quality,
            seedDuration: Double(journalSeedCount) / whisperSampleRate
        )
        log.log("[PersistentRecorder] Spatial Audio take \(started ? "recording" : "not started") (\(quality.rawValue))")
    }

    /// Closes the kept recording. Returns nil when High/Lossless was not
    /// recording this segment. The file keeps its unrecoverable `kept_` name;
    /// the handoff intent saved next is what makes it recoverable.
    private func finalizeKeptAudio() -> URL? {
        if let spatialRecording { return spatialRecording.finishTake() }
        let writer = segmentJournalLock.withLock { () -> KeptAudioFileWriter? in
            let writer = keptAudioWriter
            keptAudioWriter = nil
            return writer
        }
        guard let writer else { return nil }
        // A route's High/Lossless take may have set up the pre-roll for
        // itself; idle listening goes back to the session's quality.
        defer { recordingQualityDidChange() }
        segmentJournalWriteQueue.sync {}
        if writer.channelCount == 2,
           let duplicated = activeStereoScratch?.takeDuplicatedFrameCount(), duplicated > 0 {
            log.log("[PersistentRecorder] ⚠️ Stereo take: \(duplicated) frames arrived mono after a route change and were kept as dual-mono")
        }
        return writer.finalize()
    }

    private func discardKeptAudio() {
        spatialRecording?.discardTake()
        let writer = segmentJournalLock.withLock { () -> KeptAudioFileWriter? in
            let writer = keptAudioWriter
            keptAudioWriter = nil
            return writer
        }
        guard let writer else { return }
        defer { recordingQualityDidChange() }
        segmentJournalWriteQueue.sync {}
        writer.discard()
    }

    #if DEBUG
    /// Test seam: an open kept file as `startSegmentJournal` leaves it.
    func installKeptAudioWriterForTesting(_ writer: KeptAudioFileWriter, inputSampleRate: Double) {
        configureKeptAudioPreRoll(writer.quality, inputSampleRate: inputSampleRate, channelCount: writer.channelCount)
        segmentJournalLock.withLock { keptAudioWriter = writer }
    }

    var keptAudioStateForTesting: (writerOpen: Bool, preRollActive: Bool) {
        segmentJournalLock.withLock { (keptAudioWriter != nil, keptAudioPreRoll != nil) }
    }

    func discardKeptAudioForTesting() { discardKeptAudio() }
    #endif

    // MARK: - Durable Recording Queue

    func resumeRecordingQueue(includeIdle: Bool = true) {
        recordingQueue.resume(includeIdle: includeIdle)
    }

    private func enqueueAppRecording(
        audioURL: URL,
        requestId: String,
        modelId: String,
        fallbackModelId: String? = nil,
        language: String,
        duration: TimeInterval,
        completionMode: RecordingCompletionMode,
        source: RecordingJobSource = .iOSApp,
        jobID: UUID = UUID(),
        draftRequestID: UUID? = nil,
        liveSessionID: UUID? = nil,
        recordingStartedAt: Date? = nil,
        fallbackRecoveryURL: URL? = nil,
        captureSource: CaptureSource? = nil,
        locationOutcome: CaptureLocationOutcome? = nil,
        presetSnapshot: CapturePreset? = nil,
        voiceProcessingConfiguration: RecordingVoiceProcessingConfiguration? = nil,
        queueConfiguration: RecordingQueueConfiguration? = nil,
        finishCaptureHandoff: Bool = false
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if finishCaptureHandoff {
                    self.endStopHandoffQueuePause()
                }
            }
            do {
                let delivery: RecordingJobDelivery
                if case .runVox = completionMode, let presetSnapshot {
                    delivery = .preset(presetSnapshot)
                } else {
                    delivery = completionMode.recordingJobDelivery
                }
                _ = try await self.recordingQueue.enqueue(
                    sourceURL: audioURL,
                    id: jobID,
                    requestID: requestId,
                    draftRequestID: draftRequestID,
                    liveSessionID: liveSessionID,
                    captureSource: captureSource,
                    locationOutcome: locationOutcome,
                    recordingStartedAt: recordingStartedAt,
                    duration: duration,
                    source: source,
                    delivery: delivery,
                    voiceProcessingConfiguration: voiceProcessingConfiguration,
                    modelID: modelId,
                    fallbackModelID: fallbackModelId,
                    language: language,
                    configuration: queueConfiguration
                )
                if let fallbackRecoveryURL {
                    try? FileManager.default.removeItem(at: fallbackRecoveryURL)
                }
            } catch {
                self.lastError = String(localized: "The recording could not be queued. \(error.localizedDescription) The original audio was preserved.")
            }
        }
    }

    #if DEBUG
    private func deliverSyntheticTranscript(for job: RecordingJob) async throws -> RecordingJobExecutionResult {
        guard case .captureDraft? = RecordingCompletionMode(jobDelivery: job.delivery) else {
            return RecordingJobExecutionResult()
        }
        syntheticTranscriptCount += 1
        let text = "Background take \(syntheticTranscriptCount)."
        let delivered = await captureDraftEventHandler?(.transcript(
            text,
            draftRequestID: job.draftRequestID,
            liveSessionID: job.liveSessionID,
            deliveryID: job.id
        )) ?? false
        guard delivered else { throw PersistentRecordingJobError.transcriptStagingFailed }
        return RecordingJobExecutionResult()
    }
    #endif

    /// A stopped take's handoff finished (or failed). It lifts the queue's
    /// capture pause only if no newer recording started meanwhile (#207):
    /// that recording set the same pause and lifts it when it stops or is
    /// cancelled, so the queue doesn't start new jobs under it.
    func endStopHandoffQueuePause() {
        if !isSegmentActive {
            recordingQueue.setCaptureActive(false)
        }
    }

    private func executeQueuedJob(
        _ job: RecordingJob,
        audioURL: URL,
        onProgress: @escaping RecordingJobProgressHandler
    ) async throws -> RecordingJobExecutionResult {
        guard let completionMode = RecordingCompletionMode(jobDelivery: job.delivery) else {
            throw PersistentRecordingJobError.recoveryRoutingRequired
        }
        guard !usageTracker.isAtLimit else {
            needsUnlock = true
            throw PersistentRecordingJobError.transcriptionLimitReached
        }
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "RecordingJob-\(job.id.uuidString)") { [weak self] in
            log.log("[PersistentRecorder] Recording queue background time expired for \(job.id.uuidString.prefix(8))")
            Task { @MainActor in
                self?.recordingQueue.interruptForSystemExpiration()
            }
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        defer {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        let requestId = job.requestID ?? "queued-\(job.id.uuidString)"
        let flowSnapshot: CapturePreset?
        if case .preset(let preset) = job.delivery {
            flowSnapshot = preset
        } else {
            flowSnapshot = nil
        }

        isTranscribing = true
        transcribingCompletionMode = completionMode
        // Queue deliveries (including imports/retries) already contain their
        // immutable preset. Do not inherit a previous segment's display identity.
        transcribingOriginDisplay = job.captureSource == .keyboard
            ? nil : completionMode.originDisplay(presetSnapshot: flowSnapshot)
        processingRequestId = requestId
        progressRequestId = requestId
        transcriptionProgress = nil
        lastPublishedTranscriptionPercent = nil
        // A job can start while a newer recording runs (#207); its error or
        // input notice (Stereo/Spatial) belongs to that take and stays.
        if !isSegmentActive {
            lastError = nil
        }
        lastSpeakerDiarizationSkipReason = nil
        defer {
            isTranscribing = false
            transcribingCompletionMode = nil
            if processingRequestId == requestId {
                processingRequestId = nil
                progressRequestId = nil
                transcriptionProgress = nil
                lastPublishedTranscriptionPercent = nil
            }
            finishLiveActivityAfterTranscription()
            WatchRecordingController.shared.publishState()
            // A backgrounded one-shot that kept its audio session alive for
            // this transcription ends its microphone lease here.
            if shouldAutoStopListeningAfterCurrentRecording, !isSegmentActive {
                stopListening()
            }
        }

        // High/Lossless app recordings keep 48 kHz audio. Hand the engine a
        // temporary 16 kHz copy so its input is identical to a Speech take;
        // the kept file stays the source for audio delivery.
        let transcriptionAudioURL: URL
        do {
            transcriptionAudioURL = try await Self.transcriptionAudio(for: audioURL, source: job.source)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            lastError = String(localized: "The recording could not be prepared for transcription. The recording was preserved in the queue.")
            throw error
        }
        defer {
            if transcriptionAudioURL != audioURL {
                try? FileManager.default.removeItem(at: transcriptionAudioURL)
            }
        }

        do {
            return try await transcribe(
                audioURL: transcriptionAudioURL,
                modelId: job.modelID,
                fallbackModelId: job.fallbackModelID,
                language: job.language,
                requestId: requestId,
                duration: job.duration,
                completionMode: completionMode,
                sourceAudioURL: audioURL,
                originalAudioFilename: job.originalFilename,
                recordingStartedAt: job.recordingStartedAt?.timeIntervalSince1970,
                captureSource: job.captureSource,
                selectedFlowOverride: flowSnapshot,
                voiceProcessingConfiguration: job.effectiveVoiceProcessingConfiguration,
                originLocationOutcomeOverride: job.locationOutcome,
                draftRequestID: job.draftRequestID,
                liveSessionID: job.liveSessionID,
                cleanupWorkingAudio: false,
                jobProgressHandler: onProgress,
                transcriptID: job.id,
                exportedNotePath: job.exportedNotePath,
                exportedAudioPath: job.exportedAudioPath,
                audioReferenceAttachedAt: job.audioReferenceAttachedAt
            )
        } catch is CancellationError {
            lastSpeakerDiarizationSkipReason = nil
            throw CancellationError()
        } catch {
            lastSpeakerDiarizationSkipReason = nil
            lastError = "\(error.localizedDescription) The recording was preserved in the queue."
            // A newer recording took over the live-transcript slot, so the
            // usual cleanup no longer reaches this one's live words (#207).
            if case .captureDraft = completionMode,
               let sessionID = job.liveSessionID,
               sessionID != liveCaptureSessionID,
               let captureDraftEventHandler {
                _ = await captureDraftEventHandler(.cancelLiveTranscript(sessionID: sessionID))
            }
            throw error
        }
    }

    /// Whether a recording made in `completionMode` runs speech-to-text.
    /// The route's "Transcribe Recordings" switch applies to recordings that
    /// keep their audio: route delivery and Add to Draft with the recording
    /// attached. Keyboard dictation and text-only drafts would produce
    /// nothing without a transcript, so they always transcribe.
    nonisolated static func segmentTranscribes(
        completionMode: RecordingCompletionMode?,
        presetSnapshot: CapturePreset?,
        draftRoute: CapturePreset? = nil
    ) -> Bool {
        switch completionMode {
        case .runVox:
            return presetSnapshot?.transcriptionEnabled ?? true
        case .captureDraft(attachAudio: true):
            return draftRoute?.transcriptionEnabled ?? true
        case .captureDraft(attachAudio: false), .keyboardTranscription, nil:
            return true
        }
    }

    /// The route's Recording Quality override for a recording made in
    /// `completionMode`; nil uses Settings › Recording Quality. Keyboard
    /// dictation never keeps audio, so it has none.
    nonisolated static func segmentRecordingQualityOverride(
        completionMode: RecordingCompletionMode?,
        presetSnapshot: CapturePreset?,
        draftRoute: CapturePreset? = nil
    ) -> RecordingQuality? {
        switch completionMode {
        case .runVox:
            return presetSnapshot?.recordingQuality
        case .captureDraft:
            return draftRoute?.recordingQuality
        case .keyboardTranscription, nil:
            return nil
        }
    }

    /// The override for a one-shot recording about to start listening,
    /// resolving its route the way `startInAppSegment` does.
    static func oneShotRecordingQualityOverride(
        completionMode: RecordingCompletionMode?,
        flowId requestedFlowId: String?
    ) -> RecordingQuality? {
        let (mode, route) = oneShotRoute(completionMode: completionMode, flowId: requestedFlowId)
        return segmentRecordingQualityOverride(completionMode: mode, presetSnapshot: route, draftRoute: route)
    }

    /// Whether a one-shot recording about to start listening runs
    /// speech-to-text, resolving its route the way `startInAppSegment` does.
    /// False only for an audio-only route ("Transcribe Recordings" off).
    static func oneShotTranscribes(
        completionMode: RecordingCompletionMode?,
        flowId requestedFlowId: String?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> Bool {
        let (mode, route) = oneShotRoute(completionMode: completionMode, flowId: requestedFlowId, defaults: defaults)
        return segmentTranscribes(completionMode: mode, presetSnapshot: route, draftRoute: route)
    }

    /// The completion mode and route a one-shot recording resolves to.
    private static func oneShotRoute(
        completionMode: RecordingCompletionMode?,
        flowId requestedFlowId: String?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> (mode: RecordingCompletionMode, route: CapturePreset?) {
        let flowId = requestedFlowId.flatMap { requested in
            guard let flow = CapturePresetStore.flow(id: requested, defaults: defaults), flow.isEnabled else { return nil }
            return flow.id
        } ?? CapturePresetStore.selectedFlowId(defaults: defaults)
        let mode = completionMode ?? .runVox(flowID: flowId)
        let route = mode.flowID.flatMap { CapturePresetStore.flow(id: $0, defaults: defaults) }
            ?? CapturePresetStore.flow(id: flowId, defaults: defaults)
            ?? CapturePresetStore.selectedFlow(defaults: defaults)
        return (mode, route)
    }

    /// Quality the listening session keeps audio at between recordings.
    private var listeningRecordingQuality: RecordingQuality {
        listeningRecordingQualityOverride ?? RecordingQuality.load(from: AppConstants.sharedDefaults)
    }

    /// Quality the current recording keeps its audio at: its route's
    /// override, else the listening session's (Settings › Recording Quality).
    private var segmentRecordingQuality: RecordingQuality {
        Self.segmentRecordingQualityOverride(
            completionMode: segmentCompletionMode,
            presetSnapshot: segmentPresetSnapshot,
            draftRoute: Self.draftRoute(for: segmentVoiceProcessingConfiguration)
        ) ?? listeningRecordingQuality
    }

    /// The route a draft recording belongs to, from the voice policy the job
    /// froze at record time. A draft's route can't change while it processes.
    static func draftRoute(for configuration: RecordingVoiceProcessingConfiguration?) -> CapturePreset? {
        configuration.flatMap { CapturePresetStore.flow(id: $0.presetID) }
    }

    /// The empty result an audio-only take is delivered with: no speech
    /// found, or a route with "Transcribe Recordings" off.
    nonisolated static func audioOnlyResult(modelId: String, language: String) -> OnDeviceTranscriptionResult {
        OnDeviceTranscriptionResult(
            text: "",
            backendID: modelId,
            backendName: "Audio recording",
            backendKind: .appleSpeech,
            language: language
        )
    }

    /// The 16 kHz file the transcription engine reads for a queued job.
    /// Returns `audioURL` itself unless it is a High/Lossless app recording,
    /// or a stereo one recovered after a crash. Those get a 16 kHz mono copy
    /// with stereo downmixed. Imported files and mono recovered files keep
    /// their existing path to the engine.
    nonisolated static func transcriptionAudio(
        for audioURL: URL,
        source: RecordingJobSource
    ) async throws -> URL {
        guard source == .iOSApp || source == .recovered else { return audioURL }
        let task = Task.detached(priority: .userInitiated) { () throws -> URL in
            guard KeptAudioInspector.needsTranscriptionCopy(audioURL),
                  source == .iOSApp || KeptAudioInspector.isKeptMultichannelRecording(audioURL) else {
                return audioURL
            }
            let copyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("vox-kept-transcription-\(UUID().uuidString.lowercased())")
                .appendingPathExtension("wav")
            do {
                return try KeptAudioInspector.makeTranscriptionCopy(of: audioURL, at: copyURL)
            } catch {
                try? FileManager.default.removeItem(at: copyURL)
                throw error
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    // MARK: - Transcription

    private func beginOriginLocationResolution(
        requestID: String,
        completionMode: RecordingCompletionMode,
        commandOrigin: RecordingCommand.Origin?,
        sourceOverride: CaptureSource? = nil,
        flowOverrideID: String? = nil,
        draftProfile: CapturePresetProfile? = nil,
        presetOverride: CapturePreset? = nil
    ) -> Task<CaptureRecordingOriginSnapshot?, Never>? {
        guard let source = CaptureSource.recordingSource(
                for: commandOrigin,
                overriding: sourceOverride
              ) else { return nil }
        let flow: CapturePreset
        if let presetOverride {
            flow = presetOverride
        } else { switch completionMode {
        case .runVox(let flowID):
            flow = CapturePresetStore.flow(id: flowID) ?? CapturePresetStore.selectedFlow()
        case .captureDraft:
            guard let flowOverrideID else { return nil }
            flow = CapturePresetStore.flow(id: flowOverrideID) ?? CapturePresetStore.selectedFlow()
        case .keyboardTranscription:
            return nil
        } }
        guard flow.locationPolicy.isEnabled else { return nil }
        let policy = flow.locationPolicy
        let presetID = flow.id
        guard let rootURL = AppConstants.captureDirectoryURL else {
            isResolvingLocation = true
            return Task { @MainActor [weak self] in
                defer { self?.isResolvingLocation = false }
                self?.lastError = String(localized: "Shared capture storage is unavailable.")
                return nil
            }
        }
        let store = CaptureRecordingOriginStore(rootDirectoryURL: rootURL)
        isResolvingLocation = true
        return Task { @MainActor [weak self] in
            defer { self?.isResolvingLocation = false }
            let attemptedAt = Date()
            let placeholder = CaptureRecordingOriginSnapshot(
                presetID: presetID,
                source: source,
                outcome: .unavailable(.unavailable, attemptedAt: attemptedAt)
            )
            // For draft imports, bind source, placeholder, and immutable policy
            // to the durable draft before Core Location or conversion begins.
            if let draftProfile,
               await self?.captureDraftEventHandler?(.origin(
                    source: source,
                    locationOutcome: placeholder.outcome,
                    profileSnapshot: draftProfile
               )) != true {
                self?.lastError = String(localized: "Shared capture storage is unavailable.")
                return nil
            }
            // Persist a typed stop/invocation boundary before Core Location or
            // transcription can suspend this process. If this first durable
            // write fails, do not continue with location or transcription.
            do {
                try await store.save(placeholder, recordingID: requestID)
            } catch {
                self?.lastError = String(localized: "Shared capture storage is unavailable.")
                return nil
            }
            let outcome = await CaptureLocationService().resolveLocation(
                policy: policy,
                source: source
            )
            let snapshot = CaptureRecordingOriginSnapshot(
                presetID: presetID,
                source: source,
                outcome: outcome
            )
            do {
                try await store.save(snapshot, recordingID: requestID)
                if let draftProfile,
                   await self?.captureDraftEventHandler?(.origin(
                        source: source,
                        locationOutcome: snapshot.outcome,
                        profileSnapshot: draftProfile
                   )) != true {
                    // The draft already owns the durable placeholder. Keep that
                    // origin boundary rather than allowing a later reacquisition.
                    self?.lastError = String(localized: "Shared capture storage is unavailable.")
                    return placeholder
                }
                return snapshot
            } catch {
                // The durable placeholder still fixes the origin boundary and
                // prevents a later retry from acquiring a newer location.
                self?.lastError = String(localized: "Shared capture storage is unavailable.")
                return placeholder
            }
        }
    }

    private func discardOriginLocationResolution(
        _ task: Task<CaptureRecordingOriginSnapshot?, Never>?,
        requestID: String
    ) {
        guard task != nil || AppConstants.captureDirectoryURL != nil else { return }
        task?.cancel()
        Task {
            _ = await task?.value
            guard let rootURL = AppConstants.captureDirectoryURL else { return }
            try? await CaptureRecordingOriginStore(rootDirectoryURL: rootURL)
                .remove(recordingID: requestID)
        }
    }

    private func removeOriginLocationSnapshot(requestID: String) async {
        guard let rootURL = AppConstants.captureDirectoryURL else { return }
        try? await CaptureRecordingOriginStore(rootDirectoryURL: rootURL)
            .remove(recordingID: requestID)
    }

    private func transcribe(
        audioURL: URL,
        modelId: String,
        fallbackModelId: String? = nil,
        language: String,
        requestId: String,
        duration: TimeInterval,
        completionMode: RecordingCompletionMode,
        sourceAudioURL: URL? = nil,
        originalAudioFilename: String? = nil,
        resolvedResult: OnDeviceTranscriptionResult? = nil,
        usesLiveDelivery: Bool = false,
        recordingStartedAt: TimeInterval? = nil,
        transcriptionStartedAt: TimeInterval? = nil,
        originLocationTask: Task<CaptureRecordingOriginSnapshot?, Never>? = nil,
        captureSource: CaptureSource? = nil,
        captureProfile: CapturePresetProfile? = nil,
        presetSnapshot: CapturePreset? = nil,
        selectedFlowOverride: CapturePreset? = nil,
        voiceProcessingConfiguration: RecordingVoiceProcessingConfiguration? = nil,
        originLocationOutcomeOverride: CaptureLocationOutcome? = nil,
        draftRequestID: UUID? = nil,
        liveSessionID: UUID? = nil,
        cleanupWorkingAudio: Bool = true,
        jobProgressHandler: RecordingJobProgressHandler? = nil,
        transcriptID: UUID? = nil,
        exportedNotePath: String? = nil,
        exportedAudioPath: String? = nil,
        audioReferenceAttachedAt: Date? = nil
    ) async throws -> RecordingJobExecutionResult {
        osLog.notice("🔄 Transcribing audio: \(audioURL.lastPathComponent) backend=\(modelId)")
        log.log("[PersistentRecorder] Transcribing with backend \(modelId)…")

        if case .captureDraft(let attachAudio) = completionMode, attachAudio {
            guard let transcriptID else {
                throw PersistentRecordingJobError.audioStagingFailed
            }
            let staged = await captureDraftEventHandler?(.audio(
                sourceAudioURL ?? audioURL,
                draftRequestID: draftRequestID,
                deliveryID: transcriptID,
                recordingStartedAt: Self.recordingStartDate(recordingStartedAt)
            )) ?? false
            guard staged else { throw PersistentRecordingJobError.audioStagingFailed }
        }

        let selectedFlow: CapturePreset?
        if let presetSnapshot {
            selectedFlow = presetSnapshot
        } else { switch completionMode {
        case .keyboardTranscription, .captureDraft:
            selectedFlow = nil
        case .runVox(let flowID):
            selectedFlow = selectedFlowOverride
                ?? CapturePresetStore.flow(id: flowID)
                ?? CapturePresetStore.selectedFlow()
        } }
        let originSnapshot: CaptureRecordingOriginSnapshot?
        if let originLocationTask {
            originSnapshot = await originLocationTask.value
        } else if let originLocationOutcomeOverride {
            originSnapshot = CaptureRecordingOriginSnapshot(
                presetID: selectedFlow?.id ?? "",
                source: captureSource ?? .voice,
                outcome: originLocationOutcomeOverride
            )
        } else if let rootURL = AppConstants.captureDirectoryURL {
            originSnapshot = try? await CaptureRecordingOriginStore(rootDirectoryURL: rootURL)
                .load(recordingID: requestId)
        } else {
            originSnapshot = nil
        }
        if originLocationTask != nil, originSnapshot == nil {
            if case .captureDraft = completionMode,
               captureSource == .fileImport,
               let captureProfile {
                _ = await captureDraftEventHandler?(.clearOrigin(profileID: captureProfile.id))
            }
            await MainActor.run {
                self.lastError = String(localized: "Shared capture storage is unavailable.")
            }
            throw PersistentRecordingJobError.originMetadataPersistenceFailed
        }
        let originLocationOutcome = originSnapshot?.outcome
        let originCaptureSource = originSnapshot?.source ?? captureSource ?? .voice

        if case .captureDraft = completionMode,
           captureSource == .fileImport,
           let captureProfile {
            guard await captureDraftEventHandler?(.origin(
                source: .fileImport,
                locationOutcome: originLocationOutcome,
                profileSnapshot: captureProfile
            )) == true else {
                await MainActor.run {
                    self.lastError = String(localized: "Shared capture storage is unavailable.")
                }
                throw PersistentRecordingJobError.originMetadataPersistenceFailed
            }
            // The draft now owns the exact outcome and policy; remove the
            // short-lived duplicate recording journal immediately.
            await removeOriginLocationSnapshot(requestID: requestId)
        }

        let effectiveVoiceProcessingConfiguration = voiceProcessingConfiguration
            ?? selectedFlow.map(RecordingVoiceProcessingConfiguration.init(preset:))
        let identifiesSpeakers = effectiveVoiceProcessingConfiguration?.speakerDiarizationEnabled == true
        let progressHandler: TranscriptionProgressHandler = { [weak self] progress in
            Task { @MainActor [weak self] in
                jobProgressHandler?(progress)
                self?.acceptTranscriptionProgress(
                    progress,
                    requestId: requestId,
                    completionMode: completionMode,
                    recordingStartedAt: recordingStartedAt,
                    transcriptionStartedAt: transcriptionStartedAt
                )
            }
        }

        let deliversAudioWithoutTranscript = completionMode == .captureDraft(attachAudio: true)
            || selectedFlow != nil
        // Route with "Transcribe Recordings" off: deliver exactly like a take
        // with no speech, through the same audio-only path and with no usage.
        let skipsRecognition = deliversAudioWithoutTranscript && !Self.segmentTranscribes(
            completionMode: completionMode,
            presetSnapshot: selectedFlow,
            draftRoute: Self.draftRoute(for: effectiveVoiceProcessingConfiguration)
        )
        let result: OnDeviceTranscriptionResult
        do {
            // Live Apple Speech returns text optimized for immediate insertion.
            // An opted-in speaker pass needs batch timestamps, so prefer batch
            // recognition but retain the valid live text if that optional pass
            // fails before diarization can begin.
            if skipsRecognition {
                log.log("[PersistentRecorder] Route transcription is off; saving audio only for \(requestId.prefix(8))")
                result = Self.audioOnlyResult(modelId: modelId, language: language)
            } else if let resolvedResult {
                if identifiesSpeakers {
                    do {
                        result = try await transcriptionService.transcribeResult(
                            audioURL: audioURL,
                            modelID: modelId,
                            fallbackModelID: fallbackModelId
                                ?? AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedFallbackModelKey),
                            language: language,
                            onProgress: progressHandler
                        )
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        log.log("[PersistentRecorder] ⚠️ Timestamped batch recognition failed; keeping live transcript: \(error.localizedDescription)")
                        result = resolvedResult
                    }
                } else {
                    result = resolvedResult
                }
            } else {
                result = try await transcriptionService.transcribeResult(
                    audioURL: audioURL,
                    modelID: modelId,
                    fallbackModelID: fallbackModelId
                        ?? AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedFallbackModelKey),
                    language: language,
                    onProgress: progressHandler
                )
            }
        } catch is CancellationError {
            await cancelTranscription(
                requestId: requestId,
                audioURL: audioURL,
                cleanupWorkingAudio: cleanupWorkingAudio
            )
            throw CancellationError()
        } catch OnDeviceTranscriptionError.noSpeechDetected where deliversAudioWithoutTranscript {
            // No speech is a valid audio-only recording. Reuse the configured
            // delivery/checkpoint path so its audio still reaches Files (or
            // the draft) and export failures remain retryable.
            result = Self.audioOnlyResult(modelId: modelId, language: language)
        } catch {
            log.log("[PersistentRecorder] ❌ Transcription failed: \(error.localizedDescription)")
            if case .captureDraft(let attachAudio) = completionMode,
               captureSource == .fileImport,
               !attachAudio,
               let captureProfile {
                _ = await captureDraftEventHandler?(.clearOrigin(profileID: captureProfile.id))
            }
            await MainActor.run {
                self.stopAcceptingTranscriptionProgress(requestId: requestId)
                self.clearCaptureLiveTranscription(requestId: requestId)
                self.lastTranscriptionResult = nil
                self.writeErrorResponse(requestId: requestId, message: error.localizedDescription)
            }
            if cleanupWorkingAudio {
                try? FileManager.default.removeItem(at: audioURL)
                await removeOriginLocationSnapshot(requestID: requestId)
            }
            throw error
        }

        // Percentage covers ASR only. Reject queued callbacks before optional
        // diarization, formatting, enrichment, delivery, or export begins.
        await MainActor.run {
            self.stopAcceptingTranscriptionProgress(requestId: requestId)
        }

        let speakerResolution: SpeakerDiarizationResolution
        do {
            speakerResolution = try await speakerDiarizationService.resolve(
                audioURL: audioURL,
                transcription: result,
                configuration: result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? nil : effectiveVoiceProcessingConfiguration
            )
        } catch is CancellationError {
            await cancelTranscription(
                requestId: requestId,
                audioURL: audioURL,
                cleanupWorkingAudio: cleanupWorkingAudio
            )
            throw CancellationError()
        }
        let resolvedText = speakerResolution.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let audioDeliveryFlow = selectedFlow.map { flow in
            var flow = flow
            // A text-only preset still needs to deliver the original sounds
            // when speech recognition has no text to put in its note.
            if resolvedText.isEmpty, flow.audioSaveMode == .off {
                flow.audioSaveMode = .alongsideTranscript
            }
            return flow
        }
        let speakerTurns = speakerResolution.turns
        let speakerDiarizationSkipReason = speakerResolution.skipReason
        if let speakerDiarizationSkipReason {
            log.log("[PersistentRecorder] ⚠️ Speaker identification skipped: \(speakerDiarizationSkipReason.rawValue)")
        } else if let speakerTurns {
            log.log("[PersistentRecorder] ✅ Identified \(Set(speakerTurns.map(\.speaker)).count) speakers")
        }
        await MainActor.run {
            self.lastSpeakerDiarizationSkipReason = speakerDiarizationSkipReason
        }

        let text: String? = resolvedText
        log.log("[PersistentRecorder] Result from \(result.backendName): \(resolvedText.count) chars")
        osLog.notice("✅ Transcription result: \(resolvedText.count) chars")

        // Checkpoint successful queued ASR before any requested external
        // delivery. TranscriptStore replaces by ID, and UsageTracker receipts by
        // ID, so retries are exactly-once even if delivery later fails.
        if let transcriptID, !resolvedText.isEmpty {
            try await MainActor.run {
                self.transcriptStore.add(Transcript(
                    id: transcriptID,
                    text: resolvedText,
                    date: Date(),
                    duration: duration,
                    modelUsed: result.backendName,
                    language: result.language,
                    speakerTurns: speakerTurns,
                    speakerDiarizationSkipReason: speakerDiarizationSkipReason
                ))
                if let persistenceError = self.transcriptStore.lastPersistenceError {
                    throw persistenceError
                }
                self.usageTracker.addUsage(seconds: duration, deliveryID: transcriptID)
            }
        }

        if case .captureDraft = completionMode, !resolvedText.isEmpty {
            guard let transcriptID else {
                throw PersistentRecordingJobError.transcriptStagingFailed
            }
            let saved = await captureDraftEventHandler?(.transcript(
                resolvedText,
                draftRequestID: draftRequestID,
                liveSessionID: liveSessionID,
                deliveryID: transcriptID
            )) ?? false
            guard saved else { throw PersistentRecordingJobError.transcriptStagingFailed }
        }

        let immediateSentUndoCandidate: SentCaptureUndoSnapshot? = {
            guard case .runVox = completionMode,
                  originCaptureSource == .voice || originCaptureSource == .fileImport,
                  let selectedFlow,
                  let cacheRootURL = SentCaptureUndo.audioCacheRootURL(
                    captureRootURL: AppConstants.captureDirectoryURL
                  ) else { return nil }
            return SentCaptureUndo.snapshot(
                requestID: transcriptID ?? UUID(),
                text: resolvedText,
                recordedAudioURL: sourceAudioURL ?? audioURL,
                originalFilename: originalAudioFilename,
                presetDisplayName: selectedFlow.accessibilityName,
                audioCacheRootURL: cacheRootURL
            )
        }()
        var publishedImmediateSentUndo = false
        defer {
            if !publishedImmediateSentUndo {
                immediateSentUndoCandidate?.discardCachedAudio()
            }
        }

        let urlDeliveryCancellation = URLDeliveryCancellation()
        let deliveryResult = try await urlDeliveryCancellation.valueOfMainActorTask {
            var deliveryTask: Task<ConfiguredRecordingDeliveryResult, Never>?
            self.clearCaptureLiveTranscription(requestId: requestId)
            if let text, !text.isEmpty || (selectedFlow != nil && deliversAudioWithoutTranscript) {
                // Only publish to the IPC channel for keyboard-initiated requests.
                // In-app recordings surface the result via `lastTranscriptionResult`;
                // writing response.json here would leave a stale file that the
                // keyboard later treats as an orphaned transcription and pastes
                // into the next text field that comes up.
                let shouldPublishToKeyboard = !requestId.hasPrefix("inapp-") && !requestId.hasPrefix("import-")
                if shouldPublishToKeyboard, !text.isEmpty {
                    let response = TranscriptionResponse(
                        requestId: requestId,
                        text: text,
                        usesLiveTranscription: usesLiveDelivery ? true : nil
                    )
                    do {
                        try TranscriptionIPC.writeResponse(response)
                        log.log("[PersistentRecorder] 📤 Response written (requestId=\(requestId.prefix(8)), chars=\(text.count))")
                    } catch {
                        log.log("[PersistentRecorder] ❌ writeResponse FAILED: \(error) — preserving keyboard audio")
                        throw PersistentRecordingJobError.keyboardDeliveryFailed
                    }
                    TranscriptionIPC.postResponseNotification()
                    osLog.notice("📤 Response written and notification posted for \(requestId)")

                    TranscriptionIPC.writeStatus(RecordingStatus(
                        requestId: requestId,
                        phase: .done
                    ))
                } else {
                    TranscriptionIPC.clearStatus()
                }

                // Save one record to the unified history. Draft recordings keep
                // the raw transcript editable; explicit Preset runs preserve their
                // formatting, enrichment, and configured export behavior.
                let rawTranscript = Transcript(
                    id: transcriptID ?? UUID(),
                    text: text,
                    date: Date(),
                    duration: duration,
                    modelUsed: result.backendName,
                    language: result.language,
                    speakerTurns: speakerTurns,
                    speakerDiarizationSkipReason: speakerDiarizationSkipReason
                )
                let transcript = selectedFlow.map { TranscriptFlowFormatter.apply(flow: $0, to: rawTranscript) }
                    ?? rawTranscript
                self.transcriptStore.add(transcript)
                if let persistenceError = self.transcriptStore.lastPersistenceError {
                    throw persistenceError
                }
                if !text.isEmpty {
                    self.usageTracker.addUsage(seconds: duration, deliveryID: transcriptID)
                }

                if let selectedFlow = audioDeliveryFlow {
                    // On-device LLM enrichment (title, tags, category, cleanedText).
                    // When enrichment is enabled, we defer the file export until
                    // the enricher finishes so the exported file reflects the
                    // enriched title/tags/cleaned text. On failure or timeout, we
                    // still export whatever is in the store (raw fields).
                    let store = self.transcriptStore
                    let savedId = transcript.id
                    let initialTranscript = transcript
                    let flowForExport = selectedFlow
                let originalAudioSourceURL = sourceAudioURL ?? audioURL
                let originalAudioFilenameForExport = originalAudioFilename
                    ?? originalAudioSourceURL.lastPathComponent
                let audioSourceForExport: URL? = {
                    guard flowForExport.audioSaveMode != .off else { return nil }
                    if !cleanupWorkingAudio { return originalAudioSourceURL }
                    guard let dir = AppConstants.recordingsDirectoryURL else { return nil }
                    let ext = originalAudioSourceURL.pathExtension.isEmpty
                        ? "wav" : originalAudioSourceURL.pathExtension
                    let retained = dir.appendingPathComponent("export_audio_\(UUID().uuidString)").appendingPathExtension(ext)
                    do {
                        try FileManager.default.copyItem(at: originalAudioSourceURL, to: retained)
                        return retained
                    } catch {
                        log.log("[PersistentRecorder] ⚠️ Could not retain audio for export: \(error)")
                        return nil
                    }
                }()
                let noteDeliveryTransactionURL = transcriptID.map {
                    self.recordingQueue.store.externalDeliveryTransactionDirectoryURL(
                        for: $0,
                        artifact: .note
                    )
                }
                let audioDeliveryTransactionURL = transcriptID.map {
                    self.recordingQueue.store.externalDeliveryTransactionDirectoryURL(
                        for: $0,
                        artifact: .audio
                    )
                }
                let audioReferenceDeliveryTransactionURL = transcriptID.map {
                    self.recordingQueue.store.externalDeliveryTransactionDirectoryURL(
                        for: $0,
                        artifact: .noteAudioReference
                    )
                }

                let runExport: @Sendable () async -> ConfiguredRecordingDeliveryResult = { [self] in
                    let captureDestinationID = await ConfiguredTranscriptCaptureDestinationExporter
                        .resolvedDestinationID(flow: flowForExport)
                    // Legacy exports consume this private working copy. Precise
                    // capture exports keep it until either delivery succeeds or
                    // an exact audio-bearing inbox request is durable.
                    let audioWasRequested = flowForExport.audioSaveMode != .off
                    var canRemoveRetainedAudio = !audioWasRequested
                    defer {
                        if cleanupWorkingAudio, canRemoveRetainedAudio, let audioSourceForExport {
                            try? FileManager.default.removeItem(at: audioSourceForExport)
                        }
                    }
                    let latest = await MainActor.run {
                        store.transcripts.first(where: { $0.id == savedId }) ?? initialTranscript
                    }

                    // Persist the additive HTTP handoff before completing this
                    // recording. Only local preparation can fail the job; the
                    // owned sender's network retries never block the note sink.
                    let urlDeliverySettings = flowForExport.exportSettings.urlDelivery
                    #if DEBUG
                    KeyboardDebugLog.shared.log(
                        "[PersistentRecorder] URL delivery check preset=\(flowForExport.id) enabled=\(urlDeliverySettings.enabled)"
                    )
                    #endif
                    guard !Task.isCancelled, !urlDeliveryCancellation.isCancelled else { return .failed }
                    if urlDeliverySettings.enabled {
                        let event = await URLDeliveryRuntime.coordinator.enqueueTranscript(
                            latest, settings: urlDeliverySettings
                        )
                        await MainActor.run { self.lastURLDeliveryEvent = event }
                        guard !Task.isCancelled else { return .failed }
                        if case .failed(let message, _) = event.result {
                            await MainActor.run {
                                self.lastError = message
                            }
                            return .failed
                        }
                        if case .queued = event.result {
                            await MainActor.run { URLDeliveryRuntime.coordinator.dispatch(id: latest.id, cancellation: urlDeliveryCancellation) }
                        }
                    }

                    if let captureDestinationID {
                        if let exportedNotePath {
                            let checkpointedURL = URL(fileURLWithPath: exportedNotePath)
                            if FileManager.default.fileExists(atPath: checkpointedURL.path) {
                                canRemoveRetainedAudio = true
                                await MainActor.run {
                                    self.lastFileExportEvent = FileExportEvent(result: .success(checkpointedURL))
                                }
                                return .delivered
                            }
                        }
                        do {
                            let receipt = try await ConfiguredTranscriptCaptureDestinationExporter.export(
                                transcript: latest,
                                flow: flowForExport,
                                destinationID: captureDestinationID,
                                audioSourceURL: audioSourceForExport,
                                locationOutcome: originLocationOutcome,
                                source: originCaptureSource,
                                audioFilenameContext: audioSourceForExport.flatMap { audioURL in
                                    IOSLegacyVoiceAudioDelivery.audioFilenameContext(
                                        transcript: latest,
                                        flowSnapshot: flowForExport,
                                        originalAudioFilename: audioURL.lastPathComponent,
                                        captureSource: originCaptureSource,
                                        recordingStartedAt: Self.recordingStartDate(recordingStartedAt)
                                    )
                                }
                            )
                            if let transcriptID {
                                try await self.recordingQueue.markExportedNote(
                                    id: transcriptID,
                                    url: receipt.noteURL
                                )
                            }
                            canRemoveRetainedAudio = true
                            if let rootURL = AppConstants.captureDirectoryURL {
                                try? await CaptureRecordingOriginStore(rootDirectoryURL: rootURL)
                                    .remove(recordingID: requestId)
                            }
                            await MainActor.run {
                                self.lastFileExportEvent = FileExportEvent(result: .success(receipt.noteURL))
                            }
                            return .delivered
                        } catch {
                            let queuedForRetry: Bool
                            if let configuredError = error as? ConfiguredTranscriptCaptureError {
                                switch configuredError {
                                case .queuedForRetry:
                                    // The inbox owns an exact staged audio copy and
                                    // the origin-bound request metadata.
                                    canRemoveRetainedAudio = true
                                    queuedForRetry = true
                                case .locationUnavailableCancelled:
                                    canRemoveRetainedAudio = true
                                    queuedForRetry = false
                                default:
                                    queuedForRetry = false
                                }
                                if canRemoveRetainedAudio,
                                   let rootURL = AppConstants.captureDirectoryURL {
                                    try? await CaptureRecordingOriginStore(rootDirectoryURL: rootURL)
                                        .remove(recordingID: requestId)
                                }
                            } else {
                                queuedForRetry = false
                            }
                            KeyboardDebugLog.shared.log("[PersistentRecorder] ❌ Precise capture routing failed: \(error)")
                            await MainActor.run {
                                self.lastFileExportEvent = FileExportEvent(result: .failure(error.localizedDescription))
                            }
                            return queuedForRetry ? .deferred : .failed
                        }
                    }

                    var folderOverride: URL? = nil
                    var autoOrganizeSubfolder: String? = nil

                    if #available(iOS 26, *), FoundationModelsBackend.isAvailable {
                        let router = FoundationModelsBackend()
                        let flowHasExplicitExportFolder = flowForExport.exportSettings.usesCustomExportSettings
                            && flowForExport.exportSettings.folderBookmark != nil

                        // 1. Legacy Smart Folders: route to a user-defined destination
                        // only when the selected flow does not already specify a folder.
                        // Routing is best-effort and deadline-bounded: a stalled model
                        // session must not hang the export behind it (#11).
                        if !flowHasExplicitExportFolder, AppConstants.smartFoldersEnabled {
                            let folders = AppConstants.loadSmartFolders()
                            if !folders.isEmpty,
                               let idx = try? await withRunningTask(timeout: Self.exportRoutingTimeout, operation: {
                                   try await router.routeToFolder(transcript: latest, folders: folders)
                               }) {
                                folderOverride = folders[idx].resolveURL()
                            }
                        }

                        // 2. Auto-Organize fallback: generate a subfolder under the base export folder.
                        if folderOverride == nil, AppConstants.autoOrganizeEnabled,
                           let baseURL = TranscriptFileExporter.resolveExportFolderURL(flow: flowForExport) {
                            let needsScoping = baseURL.startAccessingSecurityScopedResource()
                            let existingFolders = (try? FileManager.default.contentsOfDirectory(
                                at: baseURL,
                                includingPropertiesForKeys: [.isDirectoryKey],
                                options: .skipsHiddenFiles
                            ).filter { url in
                                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                            }.map { $0.lastPathComponent }) ?? []
                            if needsScoping { baseURL.stopAccessingSecurityScopedResource() }

                            autoOrganizeSubfolder = try? await withRunningTask(timeout: Self.exportRoutingTimeout, operation: {
                                try await router.generateFolderName(
                                    transcript: latest,
                                    existingFolders: existingFolders
                                )
                            })
                        }
                    }

                    let checkpointedNoteURL = exportedNotePath.map(URL.init(fileURLWithPath:))
                        .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                    let url: URL
                    do {
                        if let checkpointedNoteURL {
                            url = checkpointedNoteURL
                        } else {
                            switch try TranscriptFileExporter.exportConfigured(
                                latest,
                                folderURLOverride: folderOverride,
                                autoOrganizeSubfolder: autoOrganizeSubfolder,
                                flow: flowForExport,
                                deliveryTransactionDirectoryURL: noteDeliveryTransactionURL
                            ) {
                            case .disabled:
                                if audioWasRequested {
                                    await MainActor.run {
                                        self.lastFileExportEvent = FileExportEvent(
                                            result: .failure("Audio retention is enabled, but this Route has no export destination.")
                                        )
                                    }
                                    return .failed
                                }
                                return .delivered
                            case .exported(let exportedURL):
                                url = exportedURL
                                if let transcriptID {
                                    try await self.recordingQueue.markExportedNote(
                                        id: transcriptID,
                                        url: exportedURL
                                    )
                                }
                            }
                        }
                    } catch {
                        KeyboardDebugLog.shared.log("[PersistentRecorder] ❌ File export failed: \(error)")
                        await MainActor.run {
                            self.lastFileExportEvent = FileExportEvent(result: .failure(error.localizedDescription))
                        }
                        return .failed
                    }

                    if let audioSourceForExport {
                        let noteFolderScopeURL = folderOverride ?? TranscriptFileExporter.resolveExportFolderURL(flow: flowForExport)
                        do {
                            let checkpointedAudioURL = exportedAudioPath.map(URL.init(fileURLWithPath:))
                            if try await IOSLegacyVoiceAudioDelivery.deliver(
                                sourceAudioURL: audioSourceForExport,
                                transcriptFileURL: url,
                                flowSnapshot: flowForExport,
                                transcript: latest,
                                originalAudioFilename: originalAudioFilenameForExport,
                                captureSource: originCaptureSource,
                                recordingStartedAt: Self.recordingStartDate(recordingStartedAt),
                                transcriptFolderScopeURL: noteFolderScopeURL,
                                previouslyExportedURL: checkpointedAudioURL,
                                audioReferenceAlreadyAttached: audioReferenceAttachedAt != nil,
                                audioDeliveryTransactionDirectoryURL: audioDeliveryTransactionURL,
                                audioReferenceDeliveryTransactionDirectoryURL: audioReferenceDeliveryTransactionURL,
                                checkpointExport: { audioURL in
                                    if let transcriptID {
                                        try await self.recordingQueue.markExportedAudio(
                                            id: transcriptID,
                                            url: audioURL
                                        )
                                    }
                                },
                                checkpointReference: {
                                    if let transcriptID {
                                        try await self.recordingQueue.markAudioReferenceAttached(
                                            id: transcriptID
                                        )
                                    }
                                }
                            ) != nil {
                                canRemoveRetainedAudio = true
                            }
                        } catch {
                            KeyboardDebugLog.shared.log("[PersistentRecorder] ⚠️ Audio export failed: \(error)")
                            await MainActor.run {
                                self.lastFileExportEvent = FileExportEvent(
                                    result: .failure("The note was saved, but its audio attachment failed: \(error.localizedDescription)")
                                )
                            }
                            return .failed
                        }
                    }

                    if audioWasRequested && !canRemoveRetainedAudio {
                        await MainActor.run {
                            self.lastFileExportEvent = FileExportEvent(
                                result: .failure("The note was saved, but its requested audio could not be exported.")
                            )
                        }
                        return .failed
                    }
                    await MainActor.run {
                        self.lastFileExportEvent = FileExportEvent(result: .success(url))
                    }
                    return .delivered
                }

                    if !text.isEmpty, let enricher = self.transcriptEnricher, flowForExport.usesAIEnrichment {
                        let reportsRouteProgress = originCaptureSource != .keyboard
                            && completionMode != .keyboardTranscription
                        let progressDuration = duration
                        let progressEngine = result.backendName
                        deliveryTask = Task.detached(priority: .utility) {
                            await enricher.enrichAndUpdate(transcript: initialTranscript, flow: flowForExport, into: store)
                            let delivery = await runExport()
                            if reportsRouteProgress {
                                let progressHeading = await PersistentRecorder
                                    .routeProgressPlacementHeading(flow: flowForExport)
                                await MainActor.run {
                                    guard delivery.completedRecordingJob else { return }
                                    self.publishRouteProgressIfProcessingPaused(
                                        transcriptID: savedId,
                                        audioDuration: progressDuration,
                                        engineName: progressEngine,
                                        flow: flowForExport,
                                        placementHeading: progressHeading
                                    )
                                }
                            }
                            return delivery
                        }
                    } else {
                        deliveryTask = Task.detached(priority: .utility) { await runExport() }
                    }
                }

                // Keyboard requests return through IPC. Do not also surface them
                // as app-owned Capture results.
                if originCaptureSource != .keyboard,
                   completionMode != .keyboardTranscription {
                    self.lastTranscriptionResult = text
                }

                log.log("[PersistentRecorder] ✅ Transcription complete: \(text.count) chars")
            } else {
                self.lastTranscriptionResult = nil
                if !deliversAudioWithoutTranscript {
                    writeErrorResponse(requestId: requestId, message: "No speech detected")
                }
                Task { await self.removeOriginLocationSnapshot(requestID: requestId) }
            }
            return deliveryTask
        }

        try Task.checkCancellation()
        if let deliveryResult, !deliveryResult.completedRecordingJob {
            throw PersistentRecordingJobError.deliveryFailed
        }

        guard !resolvedText.isEmpty || deliversAudioWithoutTranscript else {
            throw PersistentRecordingJobError.noSpeechDetected
        }
        // App Store review prompt: count only voice notes that reached their
        // destination (and keyboard dictation returned to the keyboard). Only
        // an in-app recording finished while the app is frontmost offers the
        // capture screen a moment to ask; keyboard, widget, Watch, Shortcut and
        // Live Activity deliveries count but never ask, now or on a later launch.
        let deliveredVoiceNote = deliveryResult == .delivered
        let returnedKeyboardText = completionMode == .keyboardTranscription && !resolvedText.isEmpty
        if deliveredVoiceNote || returnedKeyboardText {
            let isInAppRecording: Bool = {
                guard deliveredVoiceNote, case .runVox = completionMode else { return false }
                return requestId.hasPrefix("inapp-") && originCaptureSource == .voice
            }()
            await MainActor.run {
                ReviewPromptManager.shared.recordDeliveredCapture()
                if isInAppRecording, UIApplication.shared.applicationState == .active {
                    self.lastInAppVoiceNoteDeliveryID = UUID()
                }
            }
        }
        if deliveryResult?.offersSentUndo == true,
           let immediateSentUndoCandidate,
           !immediateSentUndoCandidate.cachedAudioPayloads.isEmpty {
            await MainActor.run {
                self.lastSentAudioUndoSnapshot?.discardCachedAudio()
                self.lastSentAudioUndoSnapshot = immediateSentUndoCandidate
                self.scheduleSentAudioUndoExpiration(for: immediateSentUndoCandidate.id)
            }
            publishedImmediateSentUndo = true
        }
        if cleanupWorkingAudio {
            try? FileManager.default.removeItem(at: audioURL)
        }
        return RecordingJobExecutionResult(
            transcriptText: completionMode == .keyboardTranscription ? resolvedText : nil
        )
    }

    @MainActor
    private func scheduleSentAudioUndoExpiration(for snapshotID: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: SentCaptureUndo.toastWindow)
            guard let self,
                  self.lastSentAudioUndoSnapshot?.id == snapshotID else { return }
            self.lastSentAudioUndoSnapshot?.discardCachedAudio()
            self.lastSentAudioUndoSnapshot = nil
        }
    }

    @MainActor
    private func acceptTranscriptionProgress(
        _ progress: TranscriptionProgress,
        requestId: String,
        completionMode: RecordingCompletionMode,
        recordingStartedAt: TimeInterval?,
        transcriptionStartedAt: TimeInterval?
    ) {
        guard progressRequestId == requestId else { return }
        if let current = transcriptionProgress?.exactFractionCompleted {
            guard let incoming = progress.exactFractionCompleted,
                  incoming >= current else { return }
        }
        transcriptionProgress = progress

        guard let percent = progress.wholePercentCompleted,
              percent != lastPublishedTranscriptionPercent,
              let fraction = progress.exactFractionCompleted else { return }
        let previousPercent = lastPublishedTranscriptionPercent
        lastPublishedTranscriptionPercent = percent

        if completionMode == .keyboardTranscription {
            TranscriptionIPC.writeStatus(RecordingStatus(
                requestId: requestId,
                phase: .transcribing,
                recordingStartedAt: recordingStartedAt,
                recordingStoppedAt: transcriptionStartedAt,
                transcriptionProgress: fraction
            ))
        }
        // Every Live Activity update re-animates the Dynamic Island, so move
        // its percentage in 5% steps rather than on every whole percent (#180).
        let step = Self.liveActivityProgressStep
        if !isSegmentActive,
           previousPercent.map({ $0 / step != percent / step }) ?? true {
            LiveActivityController.shared.update(
                isSegmentActive: false,
                isTranscribing: true,
                startedAt: nil,
                transcriptionProgress: fraction
            )
        }
    }

    private static let liveActivityProgressStep = 5

    @MainActor
    private func stopAcceptingTranscriptionProgress(requestId: String) {
        guard progressRequestId == requestId else { return }
        progressRequestId = nil
        transcriptionProgress = nil
        lastPublishedTranscriptionPercent = nil
        if isTranscribing && !isSegmentActive {
            LiveActivityController.shared.update(
                isSegmentActive: false,
                isTranscribing: true,
                startedAt: nil,
                transcriptionProgress: nil
            )
        }
    }

    private func cancelTranscription(
        requestId: String,
        audioURL: URL,
        cleanupWorkingAudio: Bool
    ) async {
        await MainActor.run {
            self.stopAcceptingTranscriptionProgress(requestId: requestId)
            self.clearCaptureLiveTranscription(requestId: requestId)
            self.lastTranscriptionResult = nil
            self.lastSpeakerDiarizationSkipReason = nil
            TranscriptionIPC.clearStatus()
        }
        if cleanupWorkingAudio {
            try? FileManager.default.removeItem(at: audioURL)
            await removeOriginLocationSnapshot(requestID: requestId)
        }
    }

    // MARK: - WAV Writing

    private func writeWAV(samples: [Float]) -> URL? {
        guard let dir = AppConstants.recordingsDirectoryURL else { return nil }
        let url = dir.appendingPathComponent("segment_\(UUID().uuidString).wav")

        // Convert Float32 → Int16
        let int16Samples = samples.map { sample -> Int16 in
            let clamped = max(-1.0, min(1.0, sample))
            return Int16(clamped * 32767.0)
        }

        let dataSize = int16Samples.count * 2
        let fileSize = 36 + dataSize
        let sampleRate = UInt32(whisperSampleRate)

        var header = Data()
        header.append(contentsOf: "RIFF".utf8)
        header.appendUInt32LE(UInt32(fileSize))
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        header.appendUInt32LE(16)                    // fmt chunk size
        header.appendUInt16LE(1)                     // PCM format
        header.appendUInt16LE(1)                     // mono
        header.appendUInt32LE(sampleRate)            // sample rate
        header.appendUInt32LE(sampleRate * 2)        // byte rate
        header.appendUInt16LE(2)                     // block align
        header.appendUInt16LE(16)                    // bits per sample
        header.append(contentsOf: "data".utf8)
        header.appendUInt32LE(UInt32(dataSize))

        var fileData = header
        int16Samples.withUnsafeBufferPointer { buffer in
            fileData.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buffer.baseAddress!).assumingMemoryBound(to: UInt8.self),
                count: dataSize
            ))
        }

        do {
            try fileData.write(to: url, options: .atomic)
            return url
        } catch {
            log.log("[PersistentRecorder] ❌ WAV write failed: \(error)")
            return nil
        }
    }

    // MARK: - IPC Command Listener

    /// High-priority queue for processing IPC commands with minimal latency.
    /// Avoids waiting for the main thread run loop when the app is backgrounded.
    private static let commandQueue = DispatchQueue(label: "com.voxboard.commandProcessing", qos: .userInteractive)

    private func registerCommandObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        // Listen for new-style commands (startSegment, stopSegment)
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let recorder = Unmanaged<PersistentRecorder>
                    .fromOpaque(observer).takeUnretainedValue()
                // Use high-priority queue to avoid main thread latency when backgrounded
                PersistentRecorder.commandQueue.async { recorder.handleCommandFromBackground() }
            },
            TranscriptionIPC.commandNotificationName,
            nil,
            .deliverImmediately
        )

        // Also listen for legacy stop commands (backward compat)
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let recorder = Unmanaged<PersistentRecorder>
                    .fromOpaque(observer).takeUnretainedValue()
                PersistentRecorder.commandQueue.async { recorder.handleCommandFromBackground() }
            },
            TranscriptionIPC.stopCommandNotificationName,
            nil,
            .deliverImmediately
        )

        log.log("[PersistentRecorder] Registered command observers")
    }

    private func unregisterCommandObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        CFNotificationCenterRemoveObserver(
            center, observer,
            CFNotificationName(TranscriptionIPC.commandNotificationName),
            nil
        )
        CFNotificationCenterRemoveObserver(
            center, observer,
            CFNotificationName(TranscriptionIPC.stopCommandNotificationName),
            nil
        )
    }

    /// Darwin notifications are only a latency optimization. iOS can delay or
    /// drop them while the host is transitioning to the background, so poll the
    /// durable command file as the source of truth. The same serial queue handles
    /// notifications and polling to ensure a command is claimed only once.
    private func startCommandPolling() {
        stopCommandPolling()

        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.isListening else { return }
            PersistentRecorder.commandQueue.async { [weak self] in
                self?.handlePendingCommandFromPoll()
            }
        }
        commandPollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopCommandPolling() {
        commandPollTimer?.invalidate()
        commandPollTimer = nil
    }

    private func handlePendingCommandFromPoll() {
        guard TranscriptionIPC.readCommand() != nil else { return }
        handleCommandFromBackground()
    }

    /// Process command on the high-priority background queue.
    /// Reads the IPC command and marks the buffer position immediately,
    /// then dispatches UI state updates to main thread.
    private func handleCommandFromBackground() {
        guard let command = TranscriptionIPC.readCommand() else {
            osLog.warning("⚠️ Command notification received but no command file found")
            return
        }

        log.log("[PersistentRecorder] Received command: \(command.action.rawValue) (requestId=\(command.requestId))")
        osLog.notice("📩 Received command: \(command.action.rawValue) requestId=\(command.requestId)")
        TranscriptionIPC.clearCommand()

        switch command.action {
        case .startSegment:
            // Dispatch to main so we can safely check & cancel any stale active segment
            // before marking the new buffer position. The 2-second pre-roll makes the
            // extra ~few-ms dispatch latency negligible.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Never infer that another active capture is stale merely because
                // a new keyboard command arrived. Cancelling here used to delete
                // the app/widget recording and its journal. Preserve the owner and
                // ask the interactive caller to finish that capture first.
                if self.isSegmentActive {
                    log.log("[PersistentRecorder] ⚠️ Rejecting overlapping start; active request remains preserved")
                    self.writeErrorResponse(
                        requestId: command.requestId,
                        message: String(localized: "Finish the current recording first")
                    )
                    return
                }
                self.handleStartSegment(command)
            }

        case .stopSegment, .stop:
            // Stop and extract need main thread for UI + transcription kickoff
            DispatchQueue.main.async { [weak self] in
                self?.handleStopSegment(command)
            }
        }
    }

    @MainActor
    private func handleCommandIfNeeded() {
        guard let command = TranscriptionIPC.readCommand() else { return }

        log.log("[PersistentRecorder] Received command: \(command.action.rawValue) (requestId=\(command.requestId))")
        TranscriptionIPC.clearCommand()

        switch command.action {
        case .startSegment:
            handleStartSegment(command)

        case .stopSegment, .stop:
            handleStopSegment(command)
        }
    }

    // MARK: - Audio Level Computation

    /// Compute RMS level from raw float samples and write to IPC (throttled).
    /// Called from the audio tap callback — must be fast.
    private func writeAudioLevelIfNeeded(_ samples: UnsafePointer<Float>, frameCount: Int) {
        // Only write levels when a segment is actively recording
        guard isSegmentActive, !isSegmentPaused else { return }

        let now = CACurrentMediaTime()
        guard now - lastLevelWriteTime >= levelWriteInterval else { return }
        lastLevelWriteTime = now

        // Compute RMS
        var sumSquares: Float = 0
        let buf = UnsafeBufferPointer(start: samples, count: frameCount)
        for sample in buf {
            sumSquares += sample * sample
        }
        let rms = sqrt(sumSquares / Float(frameCount))

        // Normalize: typical speech RMS is 0.01–0.15, scale to 0–1 range
        // Use a gentle curve so quiet speech still shows movement
        let normalized = min(1.0, rms * 6.0)

        TranscriptionIPC.writeAudioLevel(normalized)
    }

    // MARK: - Duration Timer

    private func startDurationTimer() {
        stopDurationTimer()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startedAt = Optional(self.segmentStartedAt), self.isSegmentActive else { return }
                // Paused intervals are excluded: freeze at the accumulated
                // recording time until the segment resumes.
                self.segmentDuration = self.isSegmentPaused
                    ? self.segmentElapsedBeforePause
                    : self.segmentElapsedBeforePause + Date().timeIntervalSince1970 - startedAt
            }
        }
    }

    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }

    // MARK: - Helpers

    private func writeErrorResponse(requestId: String, message: String) {
        log.log("[PersistentRecorder] ❌ \(message)")
        // In-app errors don't go through IPC — surface via `lastError` instead.
        // Writing here would leave a stale response.json the keyboard would
        // later treat as a recoverable transcription/error.
        guard !requestId.hasPrefix("inapp-") else {
            TranscriptionIPC.clearStatus()
            lastError = message
            WatchRecordingController.shared.publishState()
            return
        }
        let response = TranscriptionResponse(requestId: requestId, error: message)
        try? TranscriptionIPC.writeResponse(response)
        TranscriptionIPC.postResponseNotification()
        TranscriptionIPC.writeStatus(RecordingStatus(
            requestId: requestId,
            phase: .error,
            message: message
        ))
        WatchRecordingController.shared.publishState()
    }

    private func ensureRecordingsDirectory() {
        guard let dir = AppConstants.recordingsDirectoryURL else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A new process owns no in-progress take. Kept files an intent
        // claims stay for recovery; the rest were never handed off.
        KeptAudioArtifacts.removeUnclaimed(in: dir)
    }
}

private enum PersistentRecordingJobError: LocalizedError, RecordingJobFailureClassifying {
    case noSpeechDetected
    case audioStagingFailed
    case transcriptStagingFailed
    case originMetadataPersistenceFailed
    case recoveryRoutingRequired
    case transcriptionLimitReached
    case deliveryFailed
    case keyboardDeliveryFailed

    var recordingJobFailureStage: RecordingJobFailureStage {
        switch self {
        case .audioStagingFailed, .transcriptStagingFailed, .deliveryFailed, .keyboardDeliveryFailed:
            return .delivery
        case .originMetadataPersistenceFailed, .recoveryRoutingRequired:
            return .storage
        case .noSpeechDetected, .transcriptionLimitReached:
            return .transcription
        }
    }

    var errorDescription: String? {
        switch self {
        case .noSpeechDetected:
            return String(localized: "No speech was detected in the recording.")
        case .audioStagingFailed:
            return String(localized: "The recording could not be attached to the Capture draft.")
        case .transcriptStagingFailed:
            return String(localized: "The transcript could not be attached to the Capture draft.")
        case .originMetadataPersistenceFailed:
            return String(localized: "Shared capture storage is unavailable.")
        case .recoveryRoutingRequired:
            return String(localized: "Choose a Route before retrying this recovered recording.")
        case .transcriptionLimitReached:
            return String(localized: "Choose a Vox.md plan to process this recording.")
        case .deliveryFailed:
            return String(localized: "The transcript was saved, but its configured destination did not finish. The source recording was preserved for retry.")
        case .keyboardDeliveryFailed:
            return String(localized: "The keyboard could not receive the transcript. The recording was preserved.")
        }
    }
}

// MARK: - Data Helpers for WAV Writing

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

// MARK: - Live Activity Context (read-only)

extension PersistentRecorder {
    /// Route, pause clock, and Pause availability for the Live Activity.
    /// Read-only: LiveActivityController polls this; it never mutates state.
    var liveActivitySegmentContext: LiveActivitySegmentContext? {
        guard isSegmentActive else { return nil }
        let isKeyboard = segmentOrigin == .keyboardExtension
            || segmentCompletionMode == .keyboardTranscription
        let flow = isKeyboard ? nil : (segmentPresetSnapshot ?? segmentFlowId.flatMap { CapturePresetStore.flow(id: $0) })
        let now = Date().timeIntervalSince1970
        let elapsed = isSegmentPaused
            ? segmentElapsedBeforePause
            : segmentElapsedBeforePause + max(0, now - segmentStartedAt)
        return LiveActivitySegmentContext(
            requestId: segmentRequestId,
            flow: flow,
            isPaused: isSegmentPaused,
            canPause: isAppRecordingSegmentActive,
            effectiveStartedAt: isSegmentPaused ? now - elapsed : segmentStartedAt - segmentElapsedBeforePause,
            elapsed: elapsed
        )
    }
}

// MARK: - Live recording surface

/// One finalized live phrase shown on the full-screen recording surface.
struct CaptureLiveTranscriptLine: Identifiable, Equatable {
    let id: Int
    let text: String
    /// Approximate offset from the start of the recording, in seconds.
    let start: TimeInterval
    /// Zero-based speaker index from the incremental on-device pass.
    var speaker: Int?

    var speakerLabel: String? { speaker.map { "S\($0 + 1)" } }
}

extension PersistentRecorder {
    /// True when the active recording's Route opted in to speaker identification.
    var segmentIdentifiesSpeakers: Bool {
        segmentVoiceProcessingConfiguration?.speakerDiarizationEnabled == true
    }

    /// Recognition engine shown under the live timer, for example
    /// "Apple Speech · live" or a downloaded local model's name.
    var segmentEngineLabel: String {
        let modelID = segmentModelId
            ?? AppConstants.sharedDefaults?.string(forKey: AppConstants.selectedModelKey)
            ?? AppConstants.defaultTranscriptionBackendID
        if modelID == TranscriptionBackendID.automatic || modelID == TranscriptionBackendID.appleSpeech {
            return isLiveTranscriptionStreaming
                ? String(localized: "Apple Speech · live")
                : String(localized: "Apple Speech")
        }
        return WhisperModelInfo.availableModels.first(where: { $0.id == modelID })?.name ?? modelID
    }

    /// Current recording offset in seconds, for timestamp markers.
    var segmentElapsedForMarkers: TimeInterval { segmentDuration }

    fileprivate func resetLiveRecordingSurface() {
        liveSpeakerDiarizationTask?.cancel()
        liveSpeakerDiarizationTask = nil
        liveTranscriptLines = []
        liveTranscriptVolatileText = ""
        liveTranscriptConsumedFinalized = ""
        liveTranscriptPendingStart = nil
        liveSpeakerSpans = []
        liveSpeakerCount = 0
        isLiveTranscriptionStreaming = false
    }

    /// Splits cumulative live recognition into stamped phrases so speaker
    /// spans found later can be attributed to the words spoken at that time.
    fileprivate func recordLiveTranscript(finalized: String, volatile: String?) {
        guard isSegmentActive else { return }
        isLiveTranscriptionStreaming = true
        let volatileText = (volatile ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !volatileText.isEmpty, liveTranscriptPendingStart == nil {
            liveTranscriptPendingStart = max(0, segmentDuration - 1)
        }
        if finalized != liveTranscriptConsumedFinalized {
            let delta: String
            if finalized.hasPrefix(liveTranscriptConsumedFinalized) {
                delta = String(finalized.dropFirst(liveTranscriptConsumedFinalized.count))
            } else {
                // Recognition revised earlier text: rebuild from the new total.
                liveTranscriptLines = []
                delta = finalized
            }
            let phrase = delta.trimmingCharacters(in: .whitespacesAndNewlines)
            if !phrase.isEmpty {
                let start = liveTranscriptPendingStart ?? max(0, segmentDuration - 2)
                liveTranscriptLines.append(CaptureLiveTranscriptLine(
                    id: liveTranscriptLines.count,
                    text: phrase,
                    start: start,
                    speaker: liveSpeaker(at: start)
                ))
            }
            liveTranscriptConsumedFinalized = finalized
            liveTranscriptPendingStart = volatileText.isEmpty ? nil : max(0, segmentDuration - 1)
        }
        liveTranscriptVolatileText = volatileText
    }

    /// Live speaker labels: Apple Speech has no streaming diarization, so the
    /// opted-in on-device diarizer re-runs on the buffered recording every few
    /// seconds and its spans are mapped onto the stamped live phrases.
    fileprivate func startLiveSpeakerDiarizationIfNeeded() {
        liveSpeakerDiarizationTask?.cancel()
        liveSpeakerDiarizationTask = nil
        guard isAppRecordingSegmentActive, segmentIdentifiesSpeakers else { return }
        let service = speakerDiarizationService
        liveSpeakerDiarizationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                guard let recorder = self, recorder.isSegmentActive else { return }
                // The buffered pass re-reads the whole take; stop refreshing
                // labels on very long recordings to protect the live UI.
                guard recorder.segmentDuration <= Self.liveDiarizationMaximumDuration else { return }
                if !recorder.isSegmentPaused,
                   recorder.segmentDuration >= 4,
                   let samples = recorder.extractSegmentSamples(
                       endIndex: recorder.circularBuffer.totalSamplesWritten
                   ),
                   let url = recorder.writeWAV(samples: samples) {
                    let spans = try? await service.liveSpeakerSpans(audioURL: url)
                    try? FileManager.default.removeItem(at: url)
                    guard !Task.isCancelled, recorder.isSegmentActive else { return }
                    if let spans { recorder.applyLiveSpeakerSpans(spans) }
                }
                try? await Task.sleep(for: .seconds(12))
            }
        }
    }

    fileprivate static var liveDiarizationMaximumDuration: TimeInterval { 10 * 60 }

    private func applyLiveSpeakerSpans(_ spans: [LiveSpeakerSpan]) {
        liveSpeakerSpans = spans
        liveSpeakerCount = Set(spans.map(\.speaker)).count
        liveTranscriptLines = liveTranscriptLines.map { line in
            var line = line
            line.speaker = liveSpeaker(at: line.start)
            return line
        }
    }

    private func liveSpeaker(at recordingOffset: TimeInterval) -> Int? {
        guard !liveSpeakerSpans.isEmpty else { return nil }
        // Extracted audio includes the pre-roll before the tap.
        let audioTime = recordingOffset + preRollSeconds + 0.3
        if let span = liveSpeakerSpans.first(where: { $0.startTime <= audioTime && audioTime <= $0.endTime }) {
            return span.speaker
        }
        return liveSpeakerSpans.min(by: {
            min(abs($0.startTime - audioTime), abs($0.endTime - audioTime))
                < min(abs($1.startTime - audioTime), abs($1.endTime - audioTime))
        })?.speaker
    }
}

// MARK: - Route progress (optional processing paused)

extension PersistentRecorder {
    fileprivate func publishRouteProgressIfProcessingPaused(
        transcriptID: UUID,
        audioDuration: TimeInterval,
        engineName: String,
        flow: CapturePreset,
        placementHeading: String? = nil
    ) {
        guard let stored = transcriptStore.transcripts.first(where: { $0.id == transcriptID }),
              stored.title == nil, stored.cleanedText == nil else { return }
        lastRouteProgress = CaptureRouteProgress(
            transcriptID: transcriptID,
            flowID: flow.id,
            audioDuration: audioDuration,
            engineName: engineName,
            // "Meeting summary · paused" / "Delivered · ## Notes".
            processingName: flow.postProcessingMode.displayName,
            placementLabel: placementHeading ?? flow.displayName
        )
        // Queue the summary so it is added under the delivered note once
        // processing is available (app foreground or "Retry summary").
        var notePath: String?
        if case .success(let url)? = lastFileExportEvent?.result { notePath = url.path }
        PendingRouteSummaryQueue.enqueue(PendingRouteSummaryJob(
            transcriptID: transcriptID,
            flowID: flow.id,
            notePath: notePath,
            createdAt: Date()
        ))
    }

    /// The Markdown heading (for example `## Notes`) a route delivers beneath,
    /// or nil when its placement is the top or bottom of the note.
    nonisolated static func routeProgressPlacementHeading(flow: CapturePreset) async -> String? {
        var placement = flow.capturePlacementOverride
        if placement == nil,
           let destinationID = await ConfiguredTranscriptCaptureDestinationExporter
               .resolvedDestinationID(flow: flow),
           let root = AppConstants.captureDirectoryURL {
            let store = CaptureLibraryStore(
                fileURL: root.appendingPathComponent(CaptureLibraryStore.defaultFilename)
            )
            placement = (try? await store.load())?
                .destinations.first { $0.id == destinationID }?
                .placement
        }
        guard case .beneathHeading(let selector, _, _)? = placement else { return nil }
        let title = selector.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return String(repeating: "#", count: max(1, min(6, selector.level ?? 2))) + " " + title
    }

    /// "Retry summary": runs the pending summary job for the card's
    /// transcript now.
    func retryRouteProcessing() async {
        guard var progress = lastRouteProgress, !progress.isRetrying else { return }
        if !PendingRouteSummaryQueue.load().contains(where: { $0.transcriptID == progress.transcriptID }) {
            PendingRouteSummaryQueue.enqueue(PendingRouteSummaryJob(
                transcriptID: progress.transcriptID,
                flowID: progress.flowID,
                notePath: nil,
                createdAt: Date()
            ))
        }
        progress.isRetrying = true
        lastRouteProgress = progress
        let completed = await processPendingRouteSummaries(only: progress.transcriptID)
        guard lastRouteProgress?.id == progress.id else { return }
        progress.isRetrying = false
        if completed.contains(progress.transcriptID) {
            progress.processingState = .done
        }
        lastRouteProgress = progress
    }

    /// Runs queued summary jobs: enriches the stored transcript on device and,
    /// when a summary comes back, adds it under the raw transcript in the
    /// delivered note and the Library copy. Jobs that still can't run stay
    /// queued for the next foreground. Returns the completed transcript IDs.
    @discardableResult
    func processPendingRouteSummaries(only transcriptID: UUID? = nil) async -> Set<UUID> {
        guard !isProcessingPendingRouteSummaries else { return [] }
        isProcessingPendingRouteSummaries = true
        defer { isProcessingPendingRouteSummaries = false }
        var completed = Set<UUID>()
        let jobs = PendingRouteSummaryQueue.load()
            .filter { transcriptID == nil || $0.transcriptID == transcriptID }
        for var job in jobs {
            guard let flow = CapturePresetStore.flow(id: job.flowID), flow.usesAIEnrichment,
                  let stored = transcriptStore.transcripts.first(where: { $0.id == job.transcriptID }) else {
                // Route deleted / processing turned off / transcript removed.
                PendingRouteSummaryQueue.remove(transcriptID: job.transcriptID)
                continue
            }
            var enriched = stored
            if stored.cleanedText == nil, stored.title == nil {
                guard let enricher = transcriptEnricher else { continue }
                await enricher.enrichAndUpdate(transcript: stored, flow: flow, into: transcriptStore)
                enriched = transcriptStore.transcripts.first(where: { $0.id == job.transcriptID }) ?? stored
            }
            let summary = enriched.cleanedText ?? enriched.title
            guard let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                job.attempts += 1
                job.lastAttemptAt = Date()
                PendingRouteSummaryQueue.update(job)
                continue
            }
            if let notePath = job.notePath {
                let block = DeliveredNoteSummaryWriter.block(
                    title: String(localized: "\(flow.displayName) summary"),
                    summary: summary
                )
                do {
                    try DeliveredNoteSummaryWriter.write(
                        block: block,
                        after: stored.text,
                        noteURL: URL(fileURLWithPath: notePath),
                        scopeURL: TranscriptFileExporter.resolveExportFolderURL(flow: flow)
                    )
                } catch {
                    KeyboardDebugLog.shared.log("[PersistentRecorder] ⚠️ Pending summary write failed: \(error.localizedDescription)")
                    job.attempts += 1
                    job.lastAttemptAt = Date()
                    PendingRouteSummaryQueue.update(job)
                    continue
                }
            }
            PendingRouteSummaryQueue.remove(transcriptID: job.transcriptID)
            completed.insert(job.transcriptID)
            if var progress = lastRouteProgress, progress.transcriptID == job.transcriptID, !progress.isRetrying {
                progress.processingState = .done
                lastRouteProgress = progress
            }
        }
        return completed
    }

    func dismissRouteProgress(keepTranscriptOnly: Bool) {
        guard var progress = lastRouteProgress else { return }
        if keepTranscriptOnly {
            // The user chose the raw transcript; drop the queued summary.
            PendingRouteSummaryQueue.remove(transcriptID: progress.transcriptID)
            progress.processingState = .skipped
            lastRouteProgress = progress
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if self?.lastRouteProgress?.id == progress.id { self?.lastRouteProgress = nil }
            }
        } else {
            lastRouteProgress = nil
        }
    }
}
