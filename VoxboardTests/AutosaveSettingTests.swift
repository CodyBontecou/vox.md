import Foundation
import Testing
import VoxboardShared
@testable import Voxboard

/// The Autosave setting switches the iOS composer between Live Notes and the
/// classic Send-and-clear flow at runtime.
@MainActor
struct AutosaveSettingTests {
    private struct Fixture {
        let root: URL
        let vault: URL
        let defaults: UserDefaults
        let suite: String
        let destination: CaptureDestination
        let model: QuickCaptureViewModel

        func tearDown() {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: vault.appendingPathComponent("Inbox").path
            )
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeFixture(twoPresets: Bool = false) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("Inbox"), withIntermediateDirectories: true
        )
        try "# Earlier note\n".write(
            to: vault.appendingPathComponent("Inbox/Earlier.md"), atomically: true, encoding: .utf8
        )
        let destination = CaptureDestination(
            name: "Inbox", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .newNote(pathTemplate: "Inbox/{title}.md")
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "AutosaveSetting-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        if twoPresets {
            var first = CapturePresetStore.makeCustomFlow()
            first.id = "first"
            first.name = "First"
            var second = CapturePresetStore.makeCustomFlow()
            second.id = "second"
            second.name = "Second"
            defaults.set(try JSONEncoder().encode([first, second]), forKey: CapturePresetProfileStore.profilesKey)
            defaults.set(1, forKey: CapturePresetProfileStore.ownedRouteMigrationVersionKey)
            defaults.set("first", forKey: CapturePresetProfileStore.selectedCaptureProfileIDKey)
        }
        let model = QuickCaptureViewModel(captureRootURL: root, defaults: defaults, pipeline: CapturePipeline())
        model.liveNotesEnabled = true
        await model.load()
        return Fixture(
            root: root, vault: vault, defaults: defaults, suite: suite,
            destination: destination, model: model
        )
    }

    private func openEarlierNote(_ fixture: Fixture) async {
        await fixture.model.openLiveNote(binding: LiveNoteBinding(
            destinationID: fixture.destination.id,
            relativePath: "Inbox/Earlier.md",
            savedVersion: VaultNoteVersion(sha256: ""),
            entryRequestID: nil,
            presetID: nil
        ))
    }

    @Test func turningOffClosesTheOpenNoteAndLeavesABlankComposer() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        #expect(model.liveNote != nil)
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()

        #expect(await model.setLiveNotesEnabled(false))

        #expect(!model.liveNotesEnabled)
        #expect(model.liveNote == nil)
        #expect(model.lastClosedNote == nil, "no Reopen into a file while autosave is off")
        #expect(model.draft.text.isEmpty)
        let saved = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        #expect(saved.contains("Radiator Tuesday"), "the edit is flushed before the note closes")
    }

    /// Found replaying ios-autosave-toggle after a preset switch: the switch
    /// left its finished flush marked as running, so turning Autosave off was
    /// refused (and retried) until the app relaunched.
    @Test func turningOffWorksAfterAPresetSwitchClosedANote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        model.closeLiveNoteForPresetSwitch()
        await openEarlierNote(fixture)
        #expect(model.liveNote != nil)

        var switched = false
        for _ in 0..<20 where !switched {
            switched = await model.setLiveNotesEnabled(false)
            if !switched { try await Task.sleep(for: .milliseconds(50)) }
        }

        #expect(switched, "the preset switch's close finished; nothing is in flight")
        #expect(model.liveNote == nil)
        #expect(!model.liveNotesEnabled)
    }

    @Test func offTypingDoesNotWriteUntilSend() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        #expect(await model.setLiveNotesEnabled(false))

        model.draft.text = "Buy oat milk"
        model.liveNoteTextDidChange()
        try await Task.sleep(for: .seconds(2))

        #expect(model.liveNote == nil)
        #expect(model.draft.text == "Buy oat milk", "words wait in the draft for Send")
        let files = try FileManager.default.contentsOfDirectory(atPath: fixture.vault.appendingPathComponent("Inbox").path)
        #expect(files == ["Earlier.md"])
    }

    @Test func turningBackOnSavesWordsTypedWhileOff() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        #expect(await model.setLiveNotesEnabled(false))
        model.draft.text = "Call the plumber"

        #expect(await model.setLiveNotesEnabled(true))
        #expect(model.liveNotesEnabled)

        for _ in 0..<50 where model.liveNote == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.liveNote != nil, "the waiting words get their first save")
    }

    @Test func settingTheCurrentModeIsANoOp() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        await openEarlierNote(fixture)
        #expect(await fixture.model.setLiveNotesEnabled(true))
        #expect(fixture.model.liveNote != nil)
    }

    /// Off then on before the off has finished flushing (#296 review): the
    /// older call must not turn Autosave off after the newer one kept it on.
    @Test func quickOffThenOnEndsOn() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()

        let turningOff = Task { await model.setLiveNotesEnabled(false) }
        // Let the off call reach its flush (the close in flight blocks switching).
        for _ in 0..<200 where model.canSwitchLiveNotesMode {
            await Task.yield()
        }
        #expect(await model.setLiveNotesEnabled(true))
        _ = await turningOff.value

        #expect(model.liveNotesEnabled, "the newer setting (on) wins")
    }

    /// Autosave off at launch with a note still bound from the last run: the
    /// note is saved and closed during load, and its text is not left in the
    /// composer for Send to add to the note again.
    @Test func launchWithAutosaveOffClosesTheBoundNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        await openEarlierNote(fixture)
        #expect(fixture.model.liveNote != nil)
        await fixture.model.liveNote?.flush()

        let relaunched = QuickCaptureViewModel(
            captureRootURL: fixture.root, defaults: fixture.defaults, pipeline: CapturePipeline()
        )
        relaunched.liveNotesSupported = true
        relaunched.liveNotesEnabled = false
        await relaunched.load()

        #expect(!relaunched.liveNotesEnabled)
        #expect(relaunched.liveNote == nil)
        #expect(relaunched.lastClosedNote == nil, "no Reopen while autosave is off")
        #expect(!relaunched.draft.text.contains("Earlier note"), "the note's text is not waiting to be sent again")
        let saved = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        #expect(saved == "# Earlier note\n")

        // The binding is gone: turning Autosave on later does not reopen it.
        #expect(await relaunched.setLiveNotesEnabled(true))
        #expect(relaunched.liveNote == nil)
    }

    /// The setting waits for the state that blocks a switch instead of polling.
    @Test func waitingWakesWhenTheCloseFinishes() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        model.closeLiveNoteForPresetSwitch()

        let waited = Task { await model.waitUntilLiveNotesModeCanSwitch() }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            waited.cancel()
        }
        await waited.value
        timeout.cancel()
        #expect(model.canSwitchLiveNotesMode)
    }

    /// A preset switch's close followed at once by New note: the first
    /// flush finishing must not mark the second as done, and switching is
    /// allowed only once both have finished.
    @Test func backToBackClosesBothFinishBeforeSwitching() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        try "# Other note\n".write(
            to: fixture.vault.appendingPathComponent("Inbox/Other.md"), atomically: true, encoding: .utf8
        )
        await openEarlierNote(fixture)
        model.draft.text += "First close\n"
        model.liveNoteTextDidChange()
        model.closeLiveNoteForPresetSwitch()
        await model.openLiveNote(binding: LiveNoteBinding(
            destinationID: fixture.destination.id,
            relativePath: "Inbox/Other.md",
            savedVersion: VaultNoteVersion(sha256: ""),
            entryRequestID: nil,
            presetID: nil
        ))
        model.draft.text += "Second close\n"
        model.liveNoteTextDidChange()

        await model.startNewNote()
        await model.waitUntilLiveNotesModeCanSwitch()

        #expect(model.canSwitchLiveNotesMode)
        #expect(await model.setLiveNotesEnabled(false))
        let first = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        let second = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Other.md"), encoding: .utf8)
        #expect(first.contains("First close"), "the preset switch's flush finished before switching")
        #expect(second.contains("Second close"))
    }

    // MARK: A save that doesn't go through keeps the note (#296 review)

    /// The vault folder can't be written: turning Autosave off must not
    /// close the note and drop the words that never reached the file.
    @Test func turningOffWithAnUnwritableVaultKeepsTheNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: fixture.vault.appendingPathComponent("Inbox").path
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()

        #expect(await model.setLiveNotesEnabled(false) == false, "the switch waits for the save")

        #expect(model.liveNotesEnabled)
        #expect(model.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the note stays bound")
        #expect(model.liveNote?.status.needsAttention == true)
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
        #expect(!model.canSwitchLiveNotesMode, "the setting waits until the note saves")
    }

    /// Another app changed the file while the editor had unsaved words: the
    /// conflict keeps the note open instead of closing it.
    @Test func turningOffWithAConflictKeepsTheNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try "# Earlier note\nEdited in another app\n".write(
            to: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), atomically: true, encoding: .utf8
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()

        #expect(await model.setLiveNotesEnabled(false) == false, "the switch waits for the conflict")

        for _ in 0..<50 where model.liveNote?.status.needsAttention != true {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.liveNotesEnabled)
        #expect(model.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the note stays bound")
        if case .conflict = model.liveNote?.status {} else {
            Issue.record("expected a conflict, got \(String(describing: model.liveNote?.status))")
        }
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
        #expect(!model.canSwitchLiveNotesMode)
        #expect(await model.setLiveNotesEnabled(false) == false)
        #expect(model.liveNote != nil)
    }

    /// Autosave off at launch while the bound note's vault can't be reached
    /// yet: the note stays open with its binding and words, in Live Notes,
    /// instead of being closed and its unsaved edits dropped.
    @Test func launchWithAutosaveOffAndAnUnreachableVaultKeepsTheNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        await openEarlierNote(fixture)
        await fixture.model.liveNote?.flush()
        fixture.model.draft.text += "Radiator Tuesday\n"
        await fixture.model.saveDraftNow()
        try FileManager.default.removeItem(at: fixture.vault)

        let relaunched = QuickCaptureViewModel(
            captureRootURL: fixture.root, defaults: fixture.defaults, pipeline: CapturePipeline()
        )
        relaunched.liveNotesSupported = true
        relaunched.liveNotesEnabled = false
        await relaunched.load()

        #expect(relaunched.liveNotesEnabled, "stays in Live Notes until the note can save")
        #expect(relaunched.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the binding survives")
        #expect(relaunched.liveNote?.status.needsAttention == true)
        #expect(relaunched.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
        #expect(await relaunched.setLiveNotesEnabled(false) == false)
        #expect(relaunched.liveNote != nil)
    }

    // MARK: New note keeps a note whose save doesn't go through (#311)

    /// The vault folder can't be written: New note must not close the note
    /// and complete its draft, dropping the words that never reached the file.
    @Test func newNoteWithAnUnwritableVaultKeepsTheNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: fixture.vault.appendingPathComponent("Inbox").path
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()
        let draftID = model.draft.id

        await model.startNewNote()

        #expect(model.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the note stays bound")
        #expect(model.liveNote?.status.needsAttention == true)
        #expect(model.lastClosedNote == nil, "nothing was closed")
        #expect(model.draft.id == draftID, "the draft is not completed")
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")

        // Once the vault is writable again, New note saves and closes it.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: fixture.vault.appendingPathComponent("Inbox").path
        )
        await model.startNewNote()
        #expect(model.liveNote == nil)
        #expect(model.lastClosedNote?.binding.relativePath == "Inbox/Earlier.md")
        let saved = try String(contentsOf: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        #expect(saved.contains("Radiator Tuesday"))
    }

    /// Another app changed the file while the editor had unsaved words: New
    /// note leaves the conflict open instead of closing the note.
    @Test func newNoteWithAConflictKeepsTheNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try "# Earlier note\nEdited in another app\n".write(
            to: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), atomically: true, encoding: .utf8
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()

        await model.startNewNote()

        #expect(model.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the note stays bound")
        if case .conflict = model.liveNote?.status {} else {
            Issue.record("expected a conflict, got \(String(describing: model.liveNote?.status))")
        }
        #expect(model.lastClosedNote == nil)
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
    }

    /// Switching Routes closes the open note: when the note can't save,
    /// the switch is refused instead of dropping the unsaved words.
    @Test func presetSwitchWithAConflictKeepsTheNote() async throws {
        let fixture = try await makeFixture(twoPresets: true)
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try "# Earlier note\nEdited in another app\n".write(
            to: fixture.vault.appendingPathComponent("Inbox/Earlier.md"), atomically: true, encoding: .utf8
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()
        await model.liveNote?.flush()
        await model.liveNote?.checkDisk()
        let other = try #require(model.voxProfiles.first { $0.id != model.draft.voxID })
        let draftID = model.draft.id

        #expect(model.selectVox(other.id) == false)

        #expect(model.liveNote != nil, "the note stays open")
        #expect(model.draft.id == draftID, "the draft is not completed")
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
    }

    /// Typing and switching Routes before the save ran, in an unwritable
    /// vault: the switch is refused, so the words can't be dropped.
    @Test func presetSwitchWithPendingTextAndAnUnwritableVaultKeepsTheNote() async throws {
        let fixture = try await makeFixture(twoPresets: true)
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: fixture.vault.appendingPathComponent("Inbox").path
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()
        let other = try #require(model.voxProfiles.first { $0.id != model.draft.voxID })
        let draftID = model.draft.id

        #expect(model.selectVox(other.id) == false)
        await model.liveNote?.flush()

        #expect(model.liveNote != nil, "the note stays open")
        #expect(model.draft.id == draftID, "the draft is not completed")
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: fixture.vault.appendingPathComponent("Inbox").path
        )
    }

    /// A saved note closes as before when the Route changes.
    @Test func presetSwitchWithASavedNoteStillWorks() async throws {
        let fixture = try await makeFixture(twoPresets: true)
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()
        await model.liveNote?.flush()
        let other = try #require(model.voxProfiles.first { $0.id != model.draft.voxID })

        #expect(model.selectVox(other.id))
        #expect(model.liveNote == nil)
    }

    /// Opening another file closes the open one first; when that save fails,
    /// the open note stays instead of being replaced.
    @Test func openingAnotherFileWithAnUnwritableVaultKeepsTheOpenNote() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        try "# Other note\n".write(
            to: fixture.vault.appendingPathComponent("Inbox/Other.md"), atomically: true, encoding: .utf8
        )
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: fixture.vault.appendingPathComponent("Inbox").path
        )
        model.draft.text += "Radiator Tuesday\n"
        model.liveNoteTextDidChange()

        await model.openLiveNote(binding: LiveNoteBinding(
            destinationID: fixture.destination.id,
            relativePath: "Inbox/Other.md",
            savedVersion: VaultNoteVersion(sha256: ""),
            entryRequestID: nil,
            presetID: nil
        ))

        #expect(model.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the open note stays")
        #expect(model.draft.text.contains("Radiator Tuesday"), "the unsaved words survive")
    }

    /// A first save is writing and the caller is cancelled: New note stops
    /// waiting at once instead of spinning on the main actor (#311).
    @Test func newNoteCancelledWhileAFirstSaveWritesReturnsAndChangesNothing() async throws {
        let fixture = try await makeFixture()
        defer { fixture.tearDown() }
        let model = fixture.model
        await openEarlierNote(fixture)
        await model.liveNote?.flush()
        model.isSubmitting = true
        model.isAutoFirstSaveInFlight = true
        let draftID = model.draft.id

        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            await model.startNewNote()
        }
        await task.value

        #expect(model.liveNote?.binding.relativePath == "Inbox/Earlier.md", "the note stays open")
        #expect(model.draft.id == draftID)
        #expect(model.lastClosedNote == nil)
        model.isSubmitting = false
        model.isAutoFirstSaveInFlight = false
    }
}
