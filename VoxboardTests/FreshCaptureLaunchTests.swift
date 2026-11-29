import Foundation
import Testing
import VoxboardShared
@testable import Voxboard

/// Quick Capture and the Lock Screen control land on a fresh capture view
/// that says what the next words do: start a new note, edit the open note, or
/// append to the preset's note (#201).
@MainActor
struct FreshCaptureLaunchTests {
    private struct Fixture {
        let root: URL
        let defaults: UserDefaults
        let suite: String
        let destination: CaptureDestination
        let model: QuickCaptureViewModel

        func tearDown() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeFixture(noteTarget: CaptureNoteTarget) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("Inbox"), withIntermediateDirectories: true
        )
        try "# Tasks\n".write(
            to: vault.appendingPathComponent("Inbox/Tasks.md"), atomically: true, encoding: .utf8
        )
        let destination = CaptureDestination(
            name: "Inbox", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: noteTarget
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "FreshCaptureLaunch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = QuickCaptureViewModel(captureRootURL: root, defaults: defaults, pipeline: CapturePipeline())
        model.liveNotesEnabled = true
        await model.load()
        return Fixture(root: root, defaults: defaults, suite: suite, destination: destination, model: model)
    }

    private func openTasksNote(_ fixture: Fixture) async {
        await fixture.model.openLiveNote(binding: LiveNoteBinding(
            destinationID: fixture.destination.id,
            relativePath: "Inbox/Tasks.md",
            savedVersion: VaultNoteVersion(sha256: ""),
            entryRequestID: nil,
            presetID: nil
        ))
    }

    @Test func newNotePresetShowsNewNote() async throws {
        let fixture = try await makeFixture(noteTarget: .newNote(pathTemplate: "Inbox/{title}.md"))
        defer { fixture.tearDown() }
        #expect(fixture.model.noteMode == .newNote)
    }

    @Test func existingNotePresetShowsAppendingToThatNote() async throws {
        let fixture = try await makeFixture(noteTarget: .existingNote(relativePath: "Inbox/Tasks.md"))
        defer { fixture.tearDown() }
        #expect(fixture.model.noteMode == .appending("Tasks"))
    }

    @Test func rollingPresetShowsAppendingToTodaysNote() async throws {
        let fixture = try await makeFixture(
            noteTarget: .rollingNote(pathTemplate: "Inbox/Daily.md", period: .daily)
        )
        defer { fixture.tearDown() }
        #expect(fixture.model.noteMode == .appending("Daily"))
    }

    @Test func openNoteShowsEditing() async throws {
        let fixture = try await makeFixture(noteTarget: .newNote(pathTemplate: "Inbox/{title}.md"))
        defer { fixture.tearDown() }
        await openTasksNote(fixture)
        #expect(fixture.model.noteMode == .editing("Tasks"))
    }

    @Test func quickCaptureLeavesTheOpenNoteAndShowsThePresetMode() async throws {
        let fixture = try await makeFixture(noteTarget: .newNote(pathTemplate: "Inbox/{title}.md"))
        defer { fixture.tearDown() }
        await openTasksNote(fixture)
        await fixture.model.handleDeepLink(.openComposer(CaptureDeepLinkDraft(source: .widget)))
        #expect(fixture.model.liveNote == nil)
        #expect(fixture.model.noteMode == .newNote)
    }

    @Test func modeRules() {
        #expect(QuickCaptureViewModel.noteMode(
            openNotePath: nil, noteTarget: nil, notePathOverride: nil, resolvedPreview: nil
        ) == nil, "a route with no vault file has no mode")
        #expect(QuickCaptureViewModel.noteMode(
            openNotePath: nil, noteTarget: .newNote(pathTemplate: "{date}.md"),
            notePathOverride: "Projects/Plan.md", resolvedPreview: nil
        ) == .appending("Plan"), "a one-off note override appends to that note")
        #expect(QuickCaptureViewModel.noteMode(
            openNotePath: nil, noteTarget: .rollingNote(pathTemplate: "Daily/{date}.md", period: .daily),
            notePathOverride: nil, resolvedPreview: "Vault / Daily/2026-11-29.md"
        ) == .appending("2026-11-29"))
        #expect(QuickCaptureViewModel.noteMode(
            openNotePath: "Inbox/Ideas.md", noteTarget: .existingNote(relativePath: "Inbox/Tasks.md"),
            notePathOverride: nil, resolvedPreview: nil
        ) == .editing("Ideas"), "the open note wins over the preset")
    }

    @Test func eachLaunchRequestsAFreshCaptureView() {
        let router = FreshCaptureLaunchRouter.shared
        let before = router.generation
        router.requestFreshCapture()
        router.requestFreshCapture()
        #expect(router.generation == before &+ 2)
    }
}
