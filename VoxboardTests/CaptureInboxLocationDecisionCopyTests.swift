import XCTest
import VoxboardShared
@testable import Voxboard

/// Issue #243: the location prompt for a queued Watch recording read
/// "Send Capture Without Location? Default. Location is unavailable. Open
/// Vox.md to send …" while the user was already in Vox.md, and never said the
/// Capture came from Apple Watch.
final class CaptureInboxLocationDecisionCopyTests: XCTestCase {
    private func decision(
        source: CaptureSource,
        reason: CaptureLocationUnavailableReason?,
        presetName: String? = "Default"
    ) -> CaptureInboxLocationDecision {
        CaptureInboxLocationDecision(
            requestID: UUID(),
            reason: reason,
            source: source,
            presetID: "default",
            presetName: presetName
        )
    }

    func testWatchRecordingSaysItCameFromAppleWatchAndWhy() {
        let copy = decision(source: .watch, reason: .timeout)

        XCTAssertEqual(copy.promptTitle, "Location Needed for Default")
        XCTAssertEqual(
            copy.promptMessage,
            "Your Apple Watch couldn’t get a location when this recording ended. Finding the location took too long. It’s saved and waiting: send it without location or discard it."
        )
    }

    func testPromptNeverAsksToOpenTheAppItIsShownIn() {
        for source in CaptureSource.allCases {
            for reason in CaptureLocationUnavailableReason.allCases.map(Optional.some) + [nil] {
                let message = decision(source: source, reason: reason).promptMessage
                XCTAssertFalse(message.contains("Open Vox.md"), message)
                XCTAssertFalse(message.contains("Default"), "Route name belongs in the title only: \(message)")
            }
        }
    }

    func testOtherSourcesUseGenericOriginAndSkipUnknownReason() {
        XCTAssertEqual(
            decision(source: .shareExtension, reason: .unavailable).promptMessage,
            "Vox.md couldn’t get a location when this Capture was made. It’s saved and waiting: send it without location or discard it."
        )
    }

    func testPermissionReasonsAreExplained() {
        XCTAssertTrue(decision(source: .watch, reason: .permissionDenied).promptMessage
            .contains("Location access wasn’t allowed."))
        XCTAssertTrue(decision(source: .watch, reason: .notDetermined).promptMessage
            .contains("Location access wasn’t allowed."))
        XCTAssertTrue(decision(source: .watch, reason: .reducedAccuracy).promptMessage
            .contains("Precise Location is off."))
    }

    func testMissingRouteNameFallsBackToUnknownRoute() {
        XCTAssertEqual(
            decision(source: .watch, reason: nil, presetName: nil).promptTitle,
            "Location Needed for Unknown Route"
        )
        XCTAssertEqual(
            decision(source: .watch, reason: nil, presetName: "").promptTitle,
            "Location Needed for Unknown Route"
        )
    }
}
