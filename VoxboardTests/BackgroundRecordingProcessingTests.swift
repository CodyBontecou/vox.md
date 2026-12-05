import VoxboardShared
import XCTest
@testable import Voxboard

/// #207: with Live Notes, Speak is ready again right after Stop. Earlier
/// recordings keep transcribing and saving in the durable queue, and each
/// transcript still lands where its recording started.
@MainActor
final class BackgroundRecordingProcessingTests: XCTestCase {
    private var root: URL!
    private var vault: URL!
    private var destination: CaptureDestination!
    private var suite: String!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        try "# Meeting\nAgenda\n".write(to: vault.appendingPathComponent("Inbox/Meeting.md"), atomically: true, encoding: .utf8)
        destination = CaptureDestination(
            name: "Inbox", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .newNote(pathTemplate: "Inbox/{title}.md")
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        suite = "BackgroundRecording." + UUID().uuidString
    }

    override func tearDown() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel(liveNotes: Bool = true) async throws -> QuickCaptureViewModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = QuickCaptureViewModel(captureRootURL: root, defaults: defaults, pipeline: CapturePipeline())
        model.liveNotesEnabled = liveNotes
        await model.load()
        return model
    }

    private func openMeetingNote(in model: QuickCaptureViewModel) async {
        await model.openLiveNote(binding: LiveNoteBinding(
            destinationID: destination.id, relativePath: "Inbox/Meeting.md",
            savedVersion: VaultNoteVersion(sha256: ""), entryRequestID: nil, presetID: nil
        ))
    }

    /// Starts a recording into the composer the way Speak does.
    private func startRecording(_ model: QuickCaptureViewModel, session: UUID, at offset: Int? = nil) {
        XCTAssertTrue(model.canStartDraftRecording, "Speak must not wait for the previous recording")
        model.beginRecordedTranscriptInsertion(atUTF16Offset: offset)
        model.bindRecordedTranscriptSession(session)
    }

    private func deliver(
        _ text: String,
        session: UUID,
        draftRequestID: UUID?,
        deliveryID: UUID = UUID(),
        to model: QuickCaptureViewModel
    ) async -> Bool {
        await CaptureDraftRecordingEventDelivery.deliver(
            .transcript(text, draftRequestID: draftRequestID, liveSessionID: session, deliveryID: deliveryID),
            to: model
        )
    }

    func testRecordingAgainWhileTheFirstStillTranscribesKeepsBothTranscriptsInOrder() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let requestID = model.draft.requestID
        let first = UUID(), second = UUID()

        startRecording(model, session: first)
        await model.updateLiveRecordedTranscript(sessionID: first, finalizedText: "First thot", volatileText: nil)
        // Stop: the first recording is now queued; its live words stay.
        startRecording(model, session: second)
        await model.updateLiveRecordedTranscript(sessionID: second, finalizedText: "Second", volatileText: "thou")
        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\nFirst thot Second thou")
        XCTAssertEqual(model.pendingRecordedTranscriptCount, 1)

        let firstDelivered = await deliver("First thought.", session: first, draftRequestID: requestID, to: model)
        XCTAssertTrue(firstDelivered)
        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\nFirst thought. Second thou")
        XCTAssertEqual(model.pendingRecordedTranscriptCount, 0)

        let secondDelivered = await deliver("Second thought.", session: second, draftRequestID: requestID, to: model)
        XCTAssertTrue(secondDelivered)
        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\nFirst thought. Second thought.")
        XCTAssertFalse(model.hasLiveRecordedTranscriptPreview)
    }

    func testThreeRecordingsWithoutLivePreviewLandInRecordingOrder() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let requestID = model.draft.requestID
        let sessions = [UUID(), UUID(), UUID()]

        for session in sessions { startRecording(model, session: session) }
        XCTAssertEqual(model.pendingRecordedTranscriptCount, 2)

        for (index, session) in sessions.enumerated() {
            let delivered = await deliver("Take \(index + 1).", session: session, draftRequestID: requestID, to: model)
            XCTAssertTrue(delivered)
        }
        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\nTake 1. Take 2. Take 3.")
    }

    func testEarlierTranscriptAtTheSameCaretGoesBeforeTheNextRecording() async throws {
        let model = try await makeModel()
        model.draft.text = "Intro. Outro"
        let requestID = model.draft.requestID
        let first = UUID(), second = UUID()

        startRecording(model, session: first, at: 6)
        startRecording(model, session: second, at: 6)
        _ = await deliver("One.", session: first, draftRequestID: requestID, to: model)
        _ = await deliver("Two.", session: second, draftRequestID: requestID, to: model)

        XCTAssertEqual(model.draft.text, "Intro. One. Two. Outro")
    }

    func testAFailedEarlierRecordingTakesOnlyItsOwnLiveWordsBack() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let first = UUID(), second = UUID()

        startRecording(model, session: first)
        await model.updateLiveRecordedTranscript(sessionID: first, finalizedText: "Lost words", volatileText: nil)
        startRecording(model, session: second)
        await model.updateLiveRecordedTranscript(sessionID: second, finalizedText: "Kept words", volatileText: nil)

        await model.cancelLiveRecordedTranscript(sessionID: first)

        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\nKept words")
        XCTAssertTrue(model.hasLiveRecordedTranscriptPreview, "the running recording keeps its preview")
        await model.cancelLiveRecordedTranscript(sessionID: second)
        XCTAssertFalse(model.hasLiveRecordedTranscriptPreview)
    }

    func testAFailedSaveKeepsTheRunningTakesWordsAndTheRetryPersistsTheTranscript() async throws {
        let model = try await makeModel()
        model.draft.text = "Intro."
        await model.saveDraftNow()
        let requestID = model.draft.requestID
        let first = UUID(), second = UUID(), delivery = UUID()
        startRecording(model, session: first)
        startRecording(model, session: second)
        await model.updateLiveRecordedTranscript(sessionID: second, finalizedText: "Still talking", volatileText: nil)

        let drafts = root.appendingPathComponent("drafts", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: drafts.path)
        let failed = await deliver("First take.", session: first, draftRequestID: requestID, deliveryID: delivery, to: model)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: drafts.path)

        XCTAssertFalse(failed, "the queue keeps the job retryable")
        XCTAssertEqual(
            model.draft.text, "Intro. First take. Still talking",
            "nothing is rolled back: neither the transcript nor the running take's live words"
        )
        XCTAssertTrue(model.hasLiveRecordedTranscriptPreview)

        let retried = await deliver("First take.", session: first, draftRequestID: requestID, deliveryID: delivery, to: model)
        XCTAssertTrue(retried)
        XCTAssertEqual(model.draft.text, "Intro. First take. Still talking", "the retry does not add it twice")
        let stored = try await CaptureDraftStore(rootDirectoryURL: root).load(id: model.draft.id)
        XCTAssertEqual(stored?.text, "Intro. First take.", "on disk now, without the running take's unfinished words")
        await model.cancelLiveRecordedTranscript(sessionID: second)
    }

    func testLiveWordsOfPendingRecordingsAreNeverSavedDurably() async throws {
        let model = try await makeModel()
        model.draft.text = "Typed."
        let first = UUID(), second = UUID()
        startRecording(model, session: first)
        await model.updateLiveRecordedTranscript(sessionID: first, finalizedText: "Volatile one", volatileText: nil)
        startRecording(model, session: second)
        await model.updateLiveRecordedTranscript(sessionID: second, finalizedText: "Volatile two", volatileText: nil)

        await model.saveDraftNow()

        let stored = try await CaptureDraftStore(rootDirectoryURL: root).load(id: model.draft.id)
        XCTAssertEqual(stored?.text, "Typed.", "a crash now must not keep unfinished words; the queue redelivers them")
        await model.cancelLiveRecordedTranscript(sessionID: first)
        await model.cancelLiveRecordedTranscript(sessionID: second)
    }

    func testARecordingStartedBeforeTheFirstSaveStillLandsInTheSavedNote() async throws {
        let model = try await makeModel()
        model.draft.text = "Quick idea"
        let firstDraftRequestID = model.draft.requestID
        let session = UUID()
        // A Whisper recording (no live words) is still transcribing while
        // the note's first save writes the file.
        startRecording(model, session: session)

        await model.submit()

        XCTAssertNotNil(model.liveNote, "the first save bound the note")
        XCTAssertNotEqual(model.draft.requestID, firstDraftRequestID)
        XCTAssertTrue(model.acceptsRecordingDelivery(forDraftRequestID: firstDraftRequestID))

        let delivered = await deliver("More detail.", session: session, draftRequestID: firstDraftRequestID, to: model)
        XCTAssertTrue(delivered, "the transcript must not be rejected because the draft was swapped")
        XCTAssertTrue(model.draft.text.hasSuffix("More detail."), model.draft.text)
        XCTAssertEqual(model.draft.text.components(separatedBy: "Quick idea").count, 2, "saved words are not duplicated")
    }

    func testUnrelatedDraftsStillRejectLateTranscripts() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let delivered = await deliver("Elsewhere", session: UUID(), draftRequestID: UUID(), to: model)
        XCTAssertFalse(delivered)
        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\n")
    }

    func testWithoutLiveNotesSpeakStillWaitsForTheRoute() async throws {
        let model = try await makeModel(liveNotes: false)
        model.configureCaptureRouteOwnership({ true }, draftRecordingIsBlocked: { false })
        XCTAssertFalse(model.canStartDraftRecording)
    }

    func testHostWorkThatCannotOverlapStillBlocksSpeak() async throws {
        let model = try await makeModel()
        model.configureCaptureRouteOwnership({ true }, draftRecordingIsBlocked: { false })
        XCTAssertTrue(model.canStartDraftRecording, "queued transcription and saving no longer block Speak")
        model.configureCaptureRouteOwnership({ true }, draftRecordingIsBlocked: { true })
        XCTAssertFalse(model.canStartDraftRecording, "keyboard dictation or an import still does")
    }

    func testContinuedRequestIDsSurviveARelaunch() throws {
        let earlier = UUID()
        let draft = CaptureDraft(text: "Saved", continuedRequestIDs: [earlier])
        let decoded = try JSONDecoder().decode(CaptureDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertTrue(decoded.acceptsRecordingDelivery(forDraftRequestID: earlier))
        XCTAssertTrue(decoded.acceptsRecordingDelivery(forDraftRequestID: draft.requestID))
        XCTAssertFalse(decoded.acceptsRecordingDelivery(forDraftRequestID: UUID()))
    }

    // MARK: Closing a note while takes are still processing (#207 review)

    private var meetingNote: URL { vault.appendingPathComponent("Inbox/Meeting.md") }

    private func meetingText() throws -> String {
        try String(contentsOf: meetingNote, encoding: .utf8)
    }

    /// Records a take into the composer and stops it, as Speak then Stop do.
    private func recordAndStop(_ model: QuickCaptureViewModel, session: UUID, keepsAudio: Bool = false) {
        XCTAssertTrue(model.canStartDraftRecording)
        model.beginRecordedTranscriptInsertion(atUTF16Offset: nil)
        model.bindRecordedTranscriptSession(session, keepsAudio: keepsAudio)
        model.recordedTranscriptRecordingDidStop()
    }

    func testNewNoteWhileTakesWithoutLiveWordsProcessSendsThemToTheClosedNote() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let first = UUID(), second = UUID()
        recordAndStop(model, session: first)
        recordAndStop(model, session: second)
        XCTAssertTrue(model.canRecordNewNote, "Record new stays available while takes process")
        XCTAssertTrue(model.canCloseNoteForNewNote, "New note stays available too")

        await model.startNewNote()
        XCTAssertNil(model.liveNote)
        XCTAssertFalse(model.draft.hasCaptureContent)

        let firstDelivered = await deliver("Take 1.", session: first, draftRequestID: noteRequestID, to: model)
        let secondDelivered = await deliver("Take 2.", session: second, draftRequestID: noteRequestID, to: model)
        XCTAssertTrue(firstDelivered)
        XCTAssertTrue(secondDelivered)
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nTake 1. Take 2.")
        XCTAssertFalse(model.draft.hasCaptureContent, "nothing leaks into the next note")
    }

    func testThreeRoutedTakesAtOneSpotKeepTheirOrder() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let sessions = [UUID(), UUID(), UUID()]
        for session in sessions { recordAndStop(model, session: session) }
        await model.startNewNote()

        for (index, session) in sessions.enumerated() {
            let delivered = await deliver("Take \(index + 1).", session: session, draftRequestID: noteRequestID, to: model)
            XCTAssertTrue(delivered)
        }
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nTake 1. Take 2. Take 3.")
    }

    func testARoutedTakeReplacesItsLiveWordsInTheClosedNote() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let take = UUID()
        recordAndStop(model, session: take)
        await model.updateLiveRecordedTranscript(sessionID: take, finalizedText: "rough words", volatileText: nil)
        model.recordedTranscriptRecordingDidStop()

        await model.startNewNote()
        XCTAssertEqual(
            try meetingText(), "# Meeting\nAgenda\n",
            "the closing save leaves out words that are not final yet"
        )

        let delivered = await deliver("Final words.", session: take, draftRequestID: noteRequestID, to: model)
        XCTAssertTrue(delivered)
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nFinal words.", "the transcript lands where they were")
    }

    /// #311: the closing save can't go through, so the note stays open, and
    /// its take still processing stays with it: not routed to the file
    /// behind the open editor, its live words kept in the composer.
    func testNewNoteThatCantSaveKeepsItsProcessingTakeInTheOpenNote() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let take = UUID()
        recordAndStop(model, session: take)
        await model.updateLiveRecordedTranscript(sessionID: take, finalizedText: "rough words", volatileText: nil)
        model.recordedTranscriptRecordingDidStop()
        model.liveNoteTextDidChange()
        await model.liveNote?.flush()
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nrough words", "live words reach the file while talking")
        let inbox = vault.appendingPathComponent("Inbox").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: inbox)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inbox) }

        await model.startNewNote()

        XCTAssertEqual(model.liveNote?.binding.relativePath, "Inbox/Meeting.md", "the note stays open")
        XCTAssertNil(model.lastClosedNote)
        XCTAssertTrue(model.draft.text.contains("rough words"), "the take's live words stay in the editor")
        XCTAssertEqual(model.liveNote?.text, model.draft.text, "the editor and the open note agree")

        let delivered = await deliver("Final words.", session: take, draftRequestID: noteRequestID, to: model)
        XCTAssertTrue(delivered)
        XCTAssertEqual(model.draft.text, "# Meeting\nAgenda\nFinal words.", "the take lands in the open note")
        XCTAssertEqual(
            try meetingText(), "# Meeting\nAgenda\nrough words", "nothing wrote the file behind the open editor"
        )

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inbox)
        await model.startNewNote()
        XCTAssertNil(model.liveNote)
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nFinal words.")
    }

    func testAfterARelaunchARoutedTakeWithLiveWordsIsNotDoubled() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let take = UUID()
        recordAndStop(model, session: take)
        await model.updateLiveRecordedTranscript(sessionID: take, finalizedText: "rough words", volatileText: nil)
        model.recordedTranscriptRecordingDidStop()
        await model.startNewNote()

        // Killed before the take finished; the queue delivers it after the relaunch.
        let relaunched = try await makeModel()
        let delivered = await deliver("Final words.", session: take, draftRequestID: noteRequestID, to: relaunched)

        XCTAssertTrue(delivered)
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nFinal words.")
    }

    func testAClosedNoteRouteIsDroppedOnceItsTakesLanded() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let first = UUID(), second = UUID()
        recordAndStop(model, session: first)
        recordAndStop(model, session: second)
        await model.startNewNote()
        let routes = root.appendingPathComponent("closed-note-routes.json")

        _ = await deliver("Take 1.", session: first, draftRequestID: noteRequestID, to: model)
        XCTAssertTrue(FileManager.default.fileExists(atPath: routes.path), "still waiting for take 2")
        _ = await deliver("Take 2.", session: second, draftRequestID: noteRequestID, to: model)
        XCTAssertFalse(FileManager.default.fileExists(atPath: routes.path), "nothing left to route")

        let relaunched = try await makeModel()
        let stray = await deliver("Much later.", session: UUID(), draftRequestID: noteRequestID, to: relaunched)
        XCTAssertFalse(stray, "an old request ID no longer reaches the note")
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nTake 1. Take 2.")
    }

    func testAFailedRoutedTakeTakesItsLiveWordsOutOfTheClosedNote() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let take = UUID()
        recordAndStop(model, session: take)
        await model.updateLiveRecordedTranscript(sessionID: take, finalizedText: "lost words", volatileText: nil)
        model.recordedTranscriptRecordingDidStop()
        await model.startNewNote()

        await model.cancelLiveRecordedTranscript(sessionID: take)

        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\n")
    }

    func testARetriedRoutedTakeIsWrittenOnce() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let take = UUID(), delivery = UUID()
        recordAndStop(model, session: take)
        await model.startNewNote()

        _ = await deliver("Once.", session: take, draftRequestID: noteRequestID, deliveryID: delivery, to: model)
        let retried = await deliver("Once.", session: take, draftRequestID: noteRequestID, deliveryID: delivery, to: model)

        XCTAssertTrue(retried)
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nOnce.")
    }

    func testRoutesSurviveARelaunch() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let take = UUID()
        recordAndStop(model, session: take)
        await model.startNewNote()

        let relaunched = try await makeModel()
        let delivered = await deliver("After relaunch.", session: take, draftRequestID: noteRequestID, to: relaunched)

        XCTAssertTrue(delivered)
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nAfter relaunch.")
    }

    func testARunningRecordingStillHoldsTheNoteOpen() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        model.beginRecordedTranscriptInsertion(atUTF16Offset: nil)
        model.bindRecordedTranscriptSession(UUID())
        XCTAssertFalse(model.canCloseNoteForNewNote)
        XCTAssertFalse(model.canRecordNewNote)

        model.recordedTranscriptRecordingDidStop()
        XCTAssertTrue(model.canCloseNoteForNewNote)
    }

    func testATakeThatKeepsItsAudioHoldsTheNoteUntilItLands() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let requestID = model.draft.requestID
        let take = UUID()
        recordAndStop(model, session: take, keepsAudio: true)
        XCTAssertFalse(model.canCloseNoteForNewNote, "its audio can only be staged into this draft")

        _ = await deliver("With audio.", session: take, draftRequestID: requestID, to: model)
        XCTAssertTrue(model.canCloseNoteForNewNote)
    }

    func testATakeDeliveredWhileTheFirstSaveSwapsTheDraftNeverRevivesTheCompletedDraft() async throws {
        let model = try await makeModel()
        model.draft.text = "Quick idea"
        await model.saveDraftNow()
        let firstDraftID = model.draft.id
        let firstRequestID = model.draft.requestID
        let take = UUID()
        recordAndStop(model, session: take)
        let store = CaptureDraftStore(rootDirectoryURL: root)

        // Deliver in the window where the submitted draft is already
        // completed but the saved note has not replaced it yet. The delivery
        // waits for the swap, so it runs in a task the hook doesn't await.
        var lateDelivery: Task<Bool, Never>?
        model.duringFirstSaveDraftSwapForTesting = { [unowned self] in
            lateDelivery = Task { await self.deliver("Landed late.", session: take, draftRequestID: firstRequestID, to: model) }
            // A slow (iCloud) vault read: the take lands meanwhile.
            try? await Task.sleep(for: .milliseconds(300))
        }
        await model.submit()
        let deliveredInWindow = await lateDelivery?.value ?? false

        XCTAssertTrue(deliveredInWindow)
        XCTAssertNotNil(model.liveNote)
        let revived = try await store.load(id: firstDraftID)
        XCTAssertNil(revived, "the completed draft must stay deleted, or a relaunch saves it again")
        XCTAssertTrue(model.draft.text.contains("Landed late."), model.draft.text)
        let stored = try await store.load(id: model.draft.id)
        XCTAssertTrue(stored?.text.contains("Landed late.") == true, "the take is durable in the note's draft")
    }

    func testARetryAfterARelaunchOfATakeAlreadyWrittenIsRecognisedAsDone() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let take = UUID(), delivery = UUID()
        recordAndStop(model, session: take)
        await model.startNewNote()
        // Written, and the route dropped (its only take landed); then killed
        // before the queue marked the job done.
        _ = await deliver("Once.", session: take, draftRequestID: noteRequestID, deliveryID: delivery, to: model)

        let relaunched = try await makeModel()
        let retried = await deliver("Once.", session: take, draftRequestID: noteRequestID, deliveryID: delivery, to: relaunched)

        XCTAssertTrue(retried, "the queue job completes instead of failing for good")
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nOnce.")
    }

    func testADiscardedTakeNoLongerKeepsItsClosedNoteRoute() async throws {
        let model = try await makeModel()
        await openMeetingNote(in: model)
        let noteRequestID = model.draft.requestID
        let kept = UUID(), discarded = UUID()
        recordAndStop(model, session: kept)
        recordAndStop(model, session: discarded)
        await model.startNewNote()
        let routes = root.appendingPathComponent("closed-note-routes.json")

        model.forgetClosedNoteTake(sessionID: discarded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: routes.path), "still waiting for the other take")
        _ = await deliver("Kept.", session: kept, draftRequestID: noteRequestID, to: model)

        XCTAssertFalse(FileManager.default.fileExists(atPath: routes.path), "nothing left to wait for")
        XCTAssertEqual(try meetingText(), "# Meeting\nAgenda\nKept.")
    }
}
