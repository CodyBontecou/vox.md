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
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeFixture() async throws -> Fixture {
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
}
