import XCTest
@testable import Voxboard

final class CaptureThumbRailLayoutTests: XCTestCase {
    func testDefaultShowsEveryButtonInOrder() {
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: ""), [.format, .settings, .activity, .files, .attach])
        XCTAssertTrue(CaptureThumbRailLayout.removed(from: "").isEmpty)
    }

    func testRemovingAndRestoring() {
        let removed = CaptureThumbRailLayout.removing(.activity, from: "")
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: removed), [.format, .settings, .files, .attach])
        XCTAssertEqual(CaptureThumbRailLayout.removed(from: removed), [.activity])
        let restored = CaptureThumbRailLayout.restoring(.activity, in: removed)
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: restored), [.format, .settings, .activity, .files, .attach])
    }

    func testMovingSkipsRemovedButtons() {
        var stored = CaptureThumbRailLayout.removing(.settings, from: "")
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: stored).count, 5)
        stored = CaptureThumbRailLayout.removing(.activity, from: "")
        stored = CaptureThumbRailLayout.moving(.files, by: -1, in: stored)
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: stored), [.format, .settings, .files, .attach])
        stored = CaptureThumbRailLayout.moving(.format, by: 1, in: stored)
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: stored), [.settings, .format, .files, .attach])
    }

    func testMovingPastEndsDoesNothing() {
        XCTAssertFalse(CaptureThumbRailLayout.canMove(.format, by: -1, in: ""))
        XCTAssertFalse(CaptureThumbRailLayout.canMove(.attach, by: 1, in: ""))
        XCTAssertEqual(CaptureThumbRailLayout.moving(.format, by: -1, in: ""), "")
    }

    func testUnknownDuplicateAndMissingNames() {
        let shown = CaptureThumbRailLayout.shown(from: "future,attach,attach,-files")
        XCTAssertEqual(shown, [.attach, .format, .settings, .activity])
    }

    func testSettingsCanMoveButNeverLeaveTheRail() {
        XCTAssertFalse(CaptureThumbRailButton.settings.isRemovable)
        XCTAssertEqual(CaptureThumbRailLayout.removing(.settings, from: ""), "")
        // A stored string that hides it (hand-edited, older build) still shows it.
        XCTAssertTrue(CaptureThumbRailLayout.shown(from: "-settings,format").contains(.settings))
        XCTAssertTrue(CaptureThumbRailLayout.removed(from: "-settings").isEmpty)
        let moved = CaptureThumbRailLayout.moving(.settings, by: 1, in: "")
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: moved).first, .format)
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: moved)[1], .activity)
    }

    func testRoundTrip() {
        let stored = CaptureThumbRailLayout.removing(.files, from: "attach,format")
        XCTAssertEqual(CaptureThumbRailLayout.storedValue(for: CaptureThumbRailLayout.entries(from: stored)), stored)
    }
}
