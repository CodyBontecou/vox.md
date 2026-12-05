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
        stored = CaptureThumbRailLayout.moving(.activity, by: -1, in: stored)
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: stored), [.activity, .format, .files, .attach])
        stored = CaptureThumbRailLayout.moving(.format, by: 1, in: stored)
        XCTAssertEqual(CaptureThumbRailLayout.shown(from: stored), [.activity, .files, .format, .attach])
    }

    func testMovingPastEndsDoesNothing() {
        XCTAssertFalse(CaptureThumbRailLayout.canMove(.format, by: -1, in: ""))
        XCTAssertFalse(CaptureThumbRailLayout.canMove(.attach, by: 1, in: ""))
        XCTAssertEqual(CaptureThumbRailLayout.moving(.format, by: -1, in: "attach,format"), "attach,format")
    }

    func testUnknownDuplicateAndMissingNames() {
        let shown = CaptureThumbRailLayout.shown(from: "future,attach,attach,-files")
        XCTAssertEqual(shown, [.attach, .format, .settings, .activity])
    }

    func testRoundTrip() {
        let stored = CaptureThumbRailLayout.removing(.files, from: "attach,format")
        XCTAssertEqual(CaptureThumbRailLayout.storedValue(for: CaptureThumbRailLayout.entries(from: stored)), stored)
    }
}
