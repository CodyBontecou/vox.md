import XCTest
import VoxboardShared
@testable import Voxboard

/// A Watch recording whose Capture export threw is handed off to the shared
/// Capture queue when its request is durably pending there, instead of being
/// shown as "Watch recording needs attention" with a manual Retry (#240).
final class WatchCaptureExportFailureTests: XCTestCase {
    func testPendingOrProcessingCaptureRequestIsHandedOffToTheCaptureQueue() {
        XCTAssertEqual(WatchCaptureExportFailure.outcome(for: .pending), .queuedInCapture)
        XCTAssertEqual(WatchCaptureExportFailure.outcome(for: .processing), .queuedInCapture)
    }

    func testCompletedCaptureRequestCountsAsDelivered() {
        XCTAssertEqual(WatchCaptureExportFailure.outcome(for: .completed), .delivered)
    }

    func testRequestThatNeverReachedTheCaptureQueueStaysFailed() {
        XCTAssertEqual(WatchCaptureExportFailure.outcome(for: nil), .failed)
        XCTAssertEqual(WatchCaptureExportFailure.outcome(for: .failed), .failed)
    }

    func testFailureMessageIncludesTheActualReason() {
        XCTAssertEqual(
            WatchCaptureExportFailure.transcriptMessage(
                for: ConfiguredTranscriptCaptureError.storageUnavailable
            ),
            "Capture could not be delivered: Shared capture storage is unavailable. The transcript and audio are saved for retry."
        )
    }

    func testFailureMessageEndsReasonWithASentence() {
        let error = NSError(
            domain: "WatchCaptureExportFailureTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "The folder is gone"]
        )
        XCTAssertEqual(
            WatchCaptureExportFailure.transcriptMessage(for: error),
            "Capture could not be delivered: The folder is gone. The transcript and audio are saved for retry."
        )
    }
}
