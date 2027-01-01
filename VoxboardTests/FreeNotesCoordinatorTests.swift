import Foundation
import Testing
import VoxboardShared
@testable import Voxboard

/// The required plans wait for the note being written; the one-time offer waits
/// for a pause. Decisions live in `FreeNotesCoordinator`, driven here with the
/// real composer view model on a temporary vault.
@MainActor
struct FreeNotesCoordinatorTests {
    private struct Fixture {
        let root: URL
        let vault: URL
        let defaults: UserDefaults
        let suite: String
        let destination: CaptureDestination
        let model: QuickCaptureViewModel

        func tearDown() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeFixture(twoPresets: Bool = false) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        try "# Earlier note\n".write(to: vault.appendingPathComponent("Inbox/Earlier.md"), atomically: true, encoding: .utf8)
        let destination = CaptureDestination(
            name: "Inbox", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .newNote(pathTemplate: "Inbox/{title}.md")
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "FreeNotesCoordinator-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = QuickCaptureViewModel(
            captureRootURL: root, defaults: defaults, pipeline: CapturePipeline(), hasPaidCaptureAccess: { true }
        )
        model.liveNotesSupported = true
        model.liveNotesEnabled = true
        await model.load()
        return Fixture(root: root, vault: vault, defaults: defaults, suite: suite, destination: destination, model: model)
    }

    private func openEarlierNote(_ fixture: Fixture, on model: QuickCaptureViewModel? = nil) async {
        await (model ?? fixture.model).openLiveNote(binding: LiveNoteBinding(
            destinationID: fixture.destination.id, relativePath: "Inbox/Earlier.md",
            savedVersion: VaultNoteVersion(sha256: ""), entryRequestID: nil, presetID: nil
        ))
    }

    /// The composer's state as the root feeds it, with the last free note used.
    private func feed(
        _ coordinator: FreeNotesCoordinator, _ model: QuickCaptureViewModel,
        freeNotesLeft: Bool = false, edit: (inout FreeNotesInputs) -> Void = { _ in }
    ) {
        var inputs = FreeNotesInputs.app(usage: UsageTracker(), introductionCompleted: true, model: model)
        inputs.hasUnlocked = false
        inputs.hasAccessEnded = false
        inputs.eligibleForFreeNotes = true
        inputs.hasFreeNotesRemaining = freeNotesLeft
        edit(&inputs)
        coordinator.update { $0.applyApp(inputs) }
    }

    // MARK: The required plans

    @Test func newNoteWithNoFreeNoteLeftFlushesClosesTheNoteAndShowsThePlans() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model, coordinator = FreeNotesCoordinator()
        await openEarlierNote(fixture)
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()
        feed(coordinator, model)
        #expect(!coordinator.showsRequiredPlans, "the open note keeps the app open")

        await model.startNewNote()
        feed(coordinator, model)

        #expect(model.liveNote == nil)
        #expect(coordinator.showsRequiredPlans)
        let saved = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        #expect(saved.contains("Radiator Tuesday"), "the last edits are flushed before the plans appear")
    }

    @Test func aRouteSwitchClosesTheNoteAndShowsThePlans() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model, coordinator = FreeNotesCoordinator()
        await openEarlierNote(fixture)
        feed(coordinator, model)
        #expect(!coordinator.showsRequiredPlans)

        model.closeLiveNoteForPresetSwitch()
        feed(coordinator, model)

        #expect(model.liveNote == nil)
        #expect(coordinator.showsRequiredPlans)
    }

    @Test func turningAutosaveOffFlushesClosesTheNoteAndShowsThePlans() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model, coordinator = FreeNotesCoordinator()
        await openEarlierNote(fixture)
        model.draft.text += "Last words\n"
        model.liveNoteTextDidChange()
        feed(coordinator, model)
        #expect(!coordinator.showsRequiredPlans)

        #expect(await model.setLiveNotesEnabled(false))
        feed(coordinator, model)

        #expect(coordinator.showsRequiredPlans)
        let saved = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        #expect(saved.contains("Last words"))
    }

    @Test func anotherRecordingWithNoneLeftOpensAClosableSheetAndKeepsTheNoteOpen() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model, coordinator = FreeNotesCoordinator()
        await openEarlierNote(fixture)
        feed(coordinator, model)
        #expect(coordinator.opensPlansSheetForRecording, "the plans open as a sheet over the note")
        #expect(!coordinator.showsRequiredPlans, "not as the required layer")
        #expect(model.liveNote != nil)
    }

    @Test func theGateDoesNotFlashBetweenTheReceiptAndTheNoteBeingBound() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model, coordinator = FreeNotesCoordinator()
        model.draft.text = "Call the plumber"
        var samples: [(noteOpen: Bool, gate: Bool)] = []
        model.duringFirstSaveDraftSwapForTesting = { @MainActor in
            // The receipt is published and the last free note used; the note is not bound yet.
            self.feed(coordinator, model)
            samples.append((model.liveNote != nil, coordinator.showsRequiredPlans))
        }
        await model.submit()
        feed(coordinator, model)
        #expect(samples.count == 1)
        #expect(samples.first?.noteOpen == false)
        #expect(samples.first?.gate == false, "a first save in flight holds the app open")
        #expect(model.liveNote != nil)
        #expect(!coordinator.showsRequiredPlans)
    }

    @Test func relaunchWithAnOpenNoteRestoresItWithoutTheGateAndWithoutOneShowsTheGate() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        await openEarlierNote(fixture)
        await fixture.model.liveNote?.flush()

        let relaunched = QuickCaptureViewModel(
            captureRootURL: fixture.root, defaults: fixture.defaults, pipeline: CapturePipeline(), hasPaidCaptureAccess: { true }
        )
        relaunched.liveNotesSupported = true
        relaunched.liveNotesEnabled = true
        let coordinator = FreeNotesCoordinator()
        feed(coordinator, relaunched)
        #expect(coordinator.showsNeutral, "neutral content until the load ends")
        #expect(!coordinator.showsRequiredPlans)
        await relaunched.load()
        feed(coordinator, relaunched)
        #expect(relaunched.liveNote != nil)
        #expect(!coordinator.showsNeutral)
        #expect(!coordinator.showsRequiredPlans, "the restored note keeps the app open")

        // No note open at relaunch: the gate, as today.
        let closed = QuickCaptureViewModel(
            captureRootURL: fixture.root, defaults: fixture.defaults, pipeline: CapturePipeline(), hasPaidCaptureAccess: { true }
        )
        closed.liveNotesSupported = true
        closed.liveNotesEnabled = false
        let second = FreeNotesCoordinator()
        feed(second, closed)
        #expect(second.showsNeutral)
        await closed.load()
        feed(second, closed)
        #expect(second.showsRequiredPlans)
    }

    @Test func aFailedLoadStillEndsTheNeutralState() async {
        let failing = QuickCaptureViewModel(captureRootURL: nil)
        let coordinator = FreeNotesCoordinator()
        feed(coordinator, failing)
        #expect(coordinator.showsNeutral)
        await failing.load()
        feed(coordinator, failing)
        #expect(!coordinator.showsNeutral)
        #expect(coordinator.showsRequiredPlans)
    }

    @Test func unfinishedOnboardingEndedAccessAndPaidAccessBehaveAsOnMain() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        await fixture.model.load()
        let onboarding = FreeNotesCoordinator()
        feed(onboarding, fixture.model, freeNotesLeft: true) { $0.introductionCompleted = false }
        #expect(onboarding.replacesApp)
        #expect(!onboarding.showsRequiredPlans)

        let ended = FreeNotesCoordinator()
        feed(ended, fixture.model) { $0.hasAccessEnded = true }
        #expect(!ended.replacesApp && !ended.showsRequiredPlans && !ended.showsNeutral)

        let paid = FreeNotesCoordinator()
        feed(paid, fixture.model) { $0.hasUnlocked = true }
        #expect(!paid.replacesApp && !paid.showsRequiredPlans && !paid.showsNeutral)

        let freeNotesLeft = FreeNotesCoordinator()
        feed(freeNotesLeft, fixture.model, freeNotesLeft: true)
        #expect(!freeNotesLeft.showsRequiredPlans && !freeNotesLeft.showsNeutral)
    }

    @Test func anAttachmentThatIsStillLandingHoldsTheGateUntilItClears() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let coordinator = FreeNotesCoordinator()
        feed(coordinator, fixture.model) { $0.initialLoadFinished = true }
        coordinator.update { $0.attachmentFlowOpen = true }   // fed by the Capture view
        #expect(!coordinator.showsRequiredPlans)
        coordinator.update { $0.attachmentFlowOpen = false }
        #expect(coordinator.showsRequiredPlans, "it can't stay held once the result is delivered or cancelled")
    }

    // MARK: The one-time offer

    private func saved(_ coordinator: FreeNotesCoordinator, freeNotesLeft: Bool = true) {
        coordinator.update {
            $0.eligibleForFreeNotes = true
            $0.hasFreeNotesRemaining = freeNotesLeft
            $0.initialLoadFinished = true
        }
    }

    @Test func offerWaitsBehindTheChangelogThenIsPresentedOnceAndOnlyThenMarkedShown() async throws {
        var marked: [Bool] = []
        var presented = 0
        let coordinator = FreeNotesCoordinator(offerDelay: .milliseconds(40)) { marked.append($0) }
        coordinator.presentOffer = { presented += 1 }
        saved(coordinator)
        coordinator.update { $0.releaseNotesOpen = true }
        coordinator.noteSaved(usedCount: 1)   // first note saved while What's New is open
        try await Task.sleep(for: .milliseconds(150))
        #expect(presented == 0 && marked.isEmpty && !coordinator.offerShown, "held while the changelog is up")
        #expect(coordinator.offerPending)

        coordinator.update { $0.releaseNotesOpen = false }   // changelog dismissed
        try await Task.sleep(for: .milliseconds(20))
        #expect(presented == 0, "not before the short delay")
        try await Task.sleep(for: .milliseconds(150))
        #expect(presented == 1)
        #expect(marked == [true])
        #expect(coordinator.offerShown && !coordinator.offerPending)

        coordinator.noteSaved(usedCount: 2)
        coordinator.reevaluateOffer()
        try await Task.sleep(for: .milliseconds(120))
        #expect(presented == 1, "once only")
    }

    @Test func offerIsHeldWhileTypingThenShownOnceAfterTheKeyboardHides() async throws {
        var marked: [Bool] = []
        var presented = 0
        let coordinator = FreeNotesCoordinator(offerDelay: .milliseconds(40)) { marked.append($0) }
        coordinator.presentOffer = { presented += 1 }
        saved(coordinator)
        coordinator.update { $0.keyboardVisible = true; $0.hasText = true }
        coordinator.noteSaved(usedCount: 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(presented == 0 && marked.isEmpty, "not marked as shown while held")

        coordinator.update { $0.keyboardVisible = false }
        try await Task.sleep(for: .milliseconds(150))
        #expect(presented == 1 && marked == [true])
    }

    @Test func textChangesRestartTheDelayAndOtherBlockersHoldTheOffer() async throws {
        var presented = 0
        let coordinator = FreeNotesCoordinator(offerDelay: .milliseconds(120)) { _ in }
        coordinator.presentOffer = { presented += 1 }
        saved(coordinator)
        coordinator.noteSaved(usedCount: 1)
        for blocker in [
            { (i: inout FreeNotesInputs) in i.recording = true },
            { (i: inout FreeNotesInputs) in i.transcribing = true },
            { (i: inout FreeNotesInputs) in i.saving = true },
            { (i: inout FreeNotesInputs) in i.otherSheetOpen = true },
            { (i: inout FreeNotesInputs) in i.attachmentFlowOpen = true },
        ] {
            coordinator.update(blocker)
            try await Task.sleep(for: .milliseconds(30))
            coordinator.update { $0.recording = false; $0.transcribing = false; $0.saving = false; $0.otherSheetOpen = false; $0.attachmentFlowOpen = false }
        }
        #expect(presented == 0, "each blocker cancelled the delay and restarting began again")
        try await Task.sleep(for: .milliseconds(250))
        #expect(presented == 1)
    }

    @Test func offerIsReplacedByTheGateWhenTheFreeNotesRunOutFirst() async throws {
        var presented = 0
        let coordinator = FreeNotesCoordinator(offerDelay: .milliseconds(30)) { _ in }
        coordinator.presentOffer = { presented += 1 }
        saved(coordinator)
        coordinator.update { $0.keyboardVisible = true; $0.hasText = true }
        coordinator.noteSaved(usedCount: 1)
        coordinator.update { $0.hasFreeNotesRemaining = false; $0.keyboardVisible = false }
        try await Task.sleep(for: .milliseconds(150))
        #expect(presented == 0)
        #expect(!coordinator.offerShown)
    }
}
