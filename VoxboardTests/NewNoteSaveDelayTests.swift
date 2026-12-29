import Foundation
import Testing
import VoxboardShared
@testable import Voxboard

/// Settings → Autosave → Save new notes after (#605): the chosen pause before
/// a new note's first save, its countdown, and saving when the app is left.
@MainActor
struct NewNoteSaveDelayTests {
    private struct Fixture {
        let root: URL
        let inbox: URL
        let defaults: UserDefaults
        let suite: String
        let model: QuickCaptureViewModel

        var files: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []
        }

        func tearDown() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeFixture(delay: Duration?, addsLocation: Bool = false) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        let inbox = vault.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let destination = CaptureDestination(
            name: "Inbox", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .newNote(pathTemplate: "Inbox/{title}.md")
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "NewNoteSaveDelay-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        if addsLocation {
            var flow = try #require(CapturePresetStore.loadFlows(defaults: defaults).first)
            flow.captureDestinationID = destination.id
            flow.locationPolicy = CapturePresetLocationPolicy(isEnabled: true, unavailableBehavior: .ask)
            CapturePresetStore.saveFlows([flow], defaults: defaults, widgetRefresh: .disabled)
            CapturePresetStore.selectFlow(id: flow.id, defaults: defaults)
        }
        let model = QuickCaptureViewModel(captureRootURL: root, defaults: defaults, pipeline: CapturePipeline())
        model.liveNotesEnabled = true
        model.chosenNewNoteSaveDelay = { delay }
        await model.load()
        return Fixture(root: root, inbox: inbox, defaults: defaults, suite: suite, model: model)
    }

    private func type(_ text: String, into model: QuickCaptureViewModel) {
        model.draft.text = text
        model.liveNoteTextDidChange()
    }

    @Test func storedChoiceDefaultsToAutomatic() throws {
        let suite = "NewNoteSaveDelay-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(NewNoteSaveDelay.load(from: defaults) == .automatic)
        #expect(NewNoteSaveDelay.automatic.duration == nil)
        defaults.set(10, forKey: CapturePreferenceKeys.newNoteSaveDelay)
        #expect(NewNoteSaveDelay.load(from: defaults).duration == .seconds(10))
        defaults.set(7, forKey: CapturePreferenceKeys.newNoteSaveDelay)
        #expect(NewNoteSaveDelay.load(from: defaults) == .automatic, "an unknown value is safe")
    }

    @Test func aChosenDelayHoldsTheFirstSaveAndTypingRestartsIt() async throws {
        let fixture = try await makeFixture(delay: .seconds(4))
        defer { fixture.tearDown() }
        let model = fixture.model
        type("Move the herbs", into: model)
        let first = try #require(model.newNoteSaveDeadline)
        // Longer than the automatic 1.5 s pause.
        try await Task.sleep(for: .milliseconds(2500))
        #expect(model.liveNote == nil)
        #expect(fixture.files.isEmpty)

        type("Move the herbs next to the door", into: model)
        #expect(try #require(model.newNoteSaveDeadline) > first)
        try await Task.sleep(for: .milliseconds(2500))
        #expect(model.liveNote == nil, "typing restarted the wait")

        for _ in 0..<60 where model.liveNote == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(model.liveNote != nil)
        #expect(model.newNoteSaveDeadline == nil, "the countdown ends with the save")
    }

    @Test func automaticKeepsTodaysPauseAndShowsNoCountdown() async throws {
        let fixture = try await makeFixture(delay: nil)
        defer { fixture.tearDown() }
        type("Buy oat milk", into: fixture.model)
        #expect(fixture.model.newNoteSaveDeadline == nil)
        for _ in 0..<50 where fixture.model.liveNote == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(fixture.model.liveNote != nil)
    }

    @Test func aChosenDelayAppliesToAttachmentsToo() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        fixture.model.draft.text = "Photo"
        fixture.model.scheduleAttachmentFirstSave()
        let left = try #require(fixture.model.newNoteSaveDeadline).timeIntervalSinceNow
        #expect(left > 25)
    }

    @Test func leavingTheAppSavesTheWaitingNote() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        type("Call the plumber", into: fixture.model)

        await fixture.model.liveNoteSceneDidEnterBackground()

        #expect(fixture.model.liveNote != nil)
        #expect(fixture.files.count == 1)
        #expect(fixture.model.newNoteSaveDeadline == nil)
    }

    @Test func leavingAnEmptyComposerWritesNothing() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        await fixture.model.liveNoteSceneDidEnterBackground()
        #expect(fixture.files.isEmpty)
    }

    /// Location can't be looked up from the background, so the note waits in
    /// the draft instead of losing it, and saves again once back.
    @Test func leavingARouteThatAddsLocationKeepsTheDraftUntilReturn() async throws {
        let fixture = try await makeFixture(delay: .seconds(30), addsLocation: true)
        defer { fixture.tearDown() }
        let model = fixture.model
        #expect(model.selectedVoxProfile?.locationPolicy.isEnabled == true)
        type("Trailhead parking", into: model)

        await model.liveNoteSceneDidEnterBackground()

        #expect(model.liveNote == nil)
        #expect(model.locationDecision == nil, "no question left behind")
        #expect(model.draft.text == "Trailhead parking")
        #expect(fixture.files.isEmpty)
    }

    /// Leaving the app and swiping it away can kill it between the two writes
    /// that open the saved note. The file's binding must be on disk before the
    /// draft holds the whole file, or the next launch adds the file to itself.
    @Test func theBindingIsStoredBeforeTheDraftHoldsTheWholeFile() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        let model = fixture.model
        let store = LiveNoteBindingStore(fileURL: fixture.root.appendingPathComponent("live-note-binding.json"))
        type("Call the plumber", into: model)
        let submittedID = model.draft.id
        let seen = BindingAtSwap()
        observeSwap(of: model, from: submittedID, store: store, into: seen)

        await model.liveNoteSceneDidEnterBackground()

        #expect(seen.binding != nil)
        #expect(seen.binding?.draftID == model.draft.id)
    }

    private final class BindingAtSwap: @unchecked Sendable { var binding: LiveNoteBinding? }

    /// `onChange` runs just before the draft changes; keeps the binding stored
    /// at the last change, which is the swap (or an edit after it).
    private func observeSwap(
        of model: QuickCaptureViewModel, from id: UUID, store: LiveNoteBindingStore, into seen: BindingAtSwap
    ) {
        withObservationTracking { _ = model.draft } onChange: {
            MainActor.assumeIsolated {
                seen.binding = store.load()
                guard model.draft.id == id else { return }
                Task { @MainActor in
                    if model.draft.id == id { observeSwap(of: model, from: id, store: store, into: seen) }
                }
            }
        }
    }

    /// Killed after the binding, before the draft: the next launch must not
    /// attach the file to the blank draft it finds, which would empty it.
    @Test func aBindingWhoseDraftWasNeverSavedLeavesTheFileAlone() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        type("Call the plumber", into: fixture.model)
        await fixture.model.liveNoteSceneDidEnterBackground()
        let file = fixture.inbox.appendingPathComponent(try #require(fixture.files.first))
        let saved = try String(contentsOf: file, encoding: .utf8)
        try FileManager.default.removeItem(at: fixture.root.appendingPathComponent("drafts"))

        let relaunched = QuickCaptureViewModel(
            captureRootURL: fixture.root, defaults: fixture.defaults, pipeline: CapturePipeline()
        )
        relaunched.liveNotesEnabled = true
        await relaunched.load()
        await relaunched.liveNote?.flush()

        #expect(relaunched.liveNote == nil)
        #expect(relaunched.draft.text.isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == saved)
    }

    @Test func aRelaunchReopensTheSavedNote() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        type("Call the plumber", into: fixture.model)
        await fixture.model.liveNoteSceneDidEnterBackground()

        let relaunched = QuickCaptureViewModel(
            captureRootURL: fixture.root, defaults: fixture.defaults, pipeline: CapturePipeline()
        )
        relaunched.liveNotesEnabled = true
        await relaunched.load()

        #expect(relaunched.liveNote != nil)
        #expect(relaunched.newNoteSaveDeadline == nil)
        #expect(fixture.files.count == 1)
    }

    /// Control Center or a permission prompt only makes the scene inactive.
    @Test func becomingActiveDoesNotCutTheWaitShort() async throws {
        let fixture = try await makeFixture(delay: .seconds(30))
        defer { fixture.tearDown() }
        type("Half a thought", into: fixture.model)
        let deadline = fixture.model.newNoteSaveDeadline

        await fixture.model.liveNoteSceneDidBecomeActive()

        #expect(fixture.model.newNoteSaveDeadline == deadline)
        try await Task.sleep(for: .seconds(2))
        #expect(fixture.model.liveNote == nil)
    }

    @Test func countdownRoundsUpAndNeverReachesZero() {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        func text(_ left: TimeInterval) -> String {
            LiveNoteSaveNowButton.remaining(until: now.addingTimeInterval(left), at: now)
        }
        #expect(text(4.2).contains("5"))
        #expect(text(4).contains("4"))
        #expect(text(-1).contains("1"))
    }
}
