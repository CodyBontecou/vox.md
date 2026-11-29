import XCTest
import VoxboardShared
@testable import Voxboard

@MainActor
final class QuickCaptureRecognizedTextTests: XCTestCase {
    func test_appendRecognizedTextPersistsEditableMarkdownWithoutAttachments() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickCaptureRecognizedTextTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: rootURL,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let viewModel = QuickCaptureViewModel(captureRootURL: rootURL)
        await viewModel.load()

        let didAppend = await viewModel.appendRecognizedText(
            "First journal line\r\nSecond journal line"
        )

        XCTAssertTrue(didAppend)
        XCTAssertEqual(
            viewModel.draft.text,
            "First journal line\nSecond journal line"
        )
        XCTAssertTrue(viewModel.draft.additionalPayloads.isEmpty)

        let store = CaptureDraftStore(rootDirectoryURL: rootURL)
        let persisted = try await store.load(id: viewModel.draft.id)
        XCTAssertEqual(persisted?.text, viewModel.draft.text)
        XCTAssertTrue(persisted?.additionalPayloads.isEmpty == true)

        let stagingURL = rootURL.appendingPathComponent("staging", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingURL.path))
    }

    func test_cancelledLiveTranscriptSessionRejectsStaleCallbacksWithoutClearingNewSession() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickCaptureLiveTranscriptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let viewModel = QuickCaptureViewModel(captureRootURL: rootURL)
        await viewModel.load()
        let cancelledSessionID = UUID()
        await viewModel.updateLiveRecordedTranscript(
            sessionID: cancelledSessionID,
            finalizedText: "Old session",
            volatileText: nil
        )
        XCTAssertEqual(viewModel.draft.text, "Old session")

        await viewModel.cancelLiveRecordedTranscript(sessionID: cancelledSessionID)
        XCTAssertEqual(viewModel.draft.text, "")
        await viewModel.updateLiveRecordedTranscript(
            sessionID: cancelledSessionID,
            finalizedText: "Stale callback",
            volatileText: nil
        )
        XCTAssertEqual(viewModel.draft.text, "")

        let currentSessionID = UUID()
        await viewModel.updateLiveRecordedTranscript(
            sessionID: currentSessionID,
            finalizedText: "Current session",
            volatileText: nil
        )
        await viewModel.cancelLiveRecordedTranscript(sessionID: cancelledSessionID)
        XCTAssertEqual(viewModel.draft.text, "Current session")
    }

    func test_restartLiveTranscriptRemovesTheTakeAndAimsTheNextTakeAtTheSameSpot() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickCaptureLiveTranscriptRestartTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let viewModel = QuickCaptureViewModel(captureRootURL: rootURL)
        await viewModel.load()
        viewModel.draft.text = "Before\nAfter"
        viewModel.beginRecordedTranscriptInsertion(atUTF16Offset: 7)
        let firstTake = UUID()
        await viewModel.updateLiveRecordedTranscript(
            sessionID: firstTake,
            finalizedText: "Fumbled words",
            volatileText: "and more"
        )
        XCTAssertTrue(viewModel.draft.text.contains("Fumbled words"))

        viewModel.restartLiveRecordedTranscript()

        XCTAssertEqual(viewModel.draft.text, "Before\nAfter", "the discarded take's words leave the draft")
        XCTAssertFalse(viewModel.hasLiveRecordedTranscriptPreview)

        // The recorder's own cancel for the old take arrives later and must not
        // touch the new take, and stale callbacks from it stay out.
        await viewModel.cancelLiveRecordedTranscript(sessionID: firstTake)
        await viewModel.updateLiveRecordedTranscript(
            sessionID: firstTake,
            finalizedText: "Stale callback",
            volatileText: nil
        )
        XCTAssertEqual(viewModel.draft.text, "Before\nAfter")

        let secondTake = UUID()
        await viewModel.updateLiveRecordedTranscript(
            sessionID: secondTake,
            finalizedText: "Clean take",
            volatileText: nil
        )
        let freshDraft = viewModel.draft.text
        XCTAssertTrue(freshDraft.hasPrefix("Before\n"), freshDraft)
        XCTAssertTrue(freshDraft.contains("Clean take"), freshDraft)
        XCTAssertFalse(freshDraft.contains("Fumbled"), freshDraft)
        XCTAssertTrue(freshDraft.hasSuffix("After"), freshDraft)
        await viewModel.cancelLiveRecordedTranscript(sessionID: secondTake)
        XCTAssertEqual(viewModel.draft.text, "Before\nAfter")
    }
}
