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
            openNotePath: nil, noteTarget: .rollingNote(pathTemplate: "Daily/{date}.md", period: .daily),
            notePathOverride: nil, resolvedPreview: nil
        ) == .appending(nil), "an unreadable vault never shows the raw {date} template")
        #expect(QuickCaptureViewModel.noteMode(
            openNotePath: "Inbox/Ideas.md", noteTarget: .existingNote(relativePath: "Inbox/Tasks.md"),
            notePathOverride: nil, resolvedPreview: nil
        ) == .editing("Ideas"), "the open note wins over the preset")
    }

    @Test func eachLaunchRequestsAFreshCaptureView() {
        let router = FreshCaptureLaunchRouter()
        #expect(router.requestFreshCapture())
        #expect(router.requestFreshCapture())
        #expect(router.generation == 2)
    }

    @Test func anOpenEditorBlocksTheReset() {
        let router = FreshCaptureLaunchRouter()
        let editor = UUID()
        router.editorDidAppear(editor)
        #expect(router.hasOpenEditor)
        #expect(!router.requestFreshCapture(), "unsaved Save / Cancel edits stay on screen")
        #expect(router.generation == 0)
        router.editorDidDisappear(editor)
        #expect(router.requestFreshCapture())
        #expect(router.generation == 1)
    }

    @Test func onlyTheQuickCaptureControlResetsTheScreen() {
        #expect(FreshCaptureLaunchRouter.quickCaptureResets(source: .widget))
        #expect(!FreshCaptureLaunchRouter.quickCaptureResets(source: .shortcut))
        #expect(!FreshCaptureLaunchRouter.quickCaptureResets(source: .deepLink))
        #expect(!FreshCaptureLaunchRouter.quickCaptureResets(source: nil))
    }

    @Test func onlyAControlOrWidgetRecordPressResetsTheScreen() throws {
        let suite = "FreshCaptureRecordPress-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let pressedAt = Date()

        // A Shortcut or Siri Record / Stop clears the mark.
        PendingQuickRecordingRequest.markStartsNewRecording(false, defaults: defaults)
        #expect(!PendingQuickRecordingRequest.isControlPressPending(defaults: defaults, now: pressedAt))

        PendingQuickRecordingRequest.markStartsNewRecording(true, defaults: defaults, now: pressedAt)
        #expect(PendingQuickRecordingRequest.isControlPressPending(defaults: defaults, now: pressedAt))
        #expect(
            PendingQuickRecordingRequest.isControlPressPending(defaults: defaults, now: pressedAt),
            "reading it doesn't consume it: the recording launch still sees the press"
        )
        #expect(PendingQuickRecordingRequest.consume(defaults: defaults, now: pressedAt).startsNewRecording)
        #expect(!PendingQuickRecordingRequest.isControlPressPending(defaults: defaults, now: pressedAt))

        // A stale mark (the press never reached the app) doesn't count.
        PendingQuickRecordingRequest.markStartsNewRecording(true, defaults: defaults, now: pressedAt)
        #expect(!PendingQuickRecordingRequest.isControlPressPending(
            defaults: defaults,
            now: pressedAt.addingTimeInterval(PendingQuickRecordingRequest.startsNewRecordingLifetime + 1)
        ))
    }
}
