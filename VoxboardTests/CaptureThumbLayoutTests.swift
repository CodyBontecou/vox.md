import SwiftUI
import XCTest
@testable import Voxboard

@MainActor
final class CaptureThumbLayoutTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "CaptureThumbLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testOnByDefaultAndTurnsOff() {
        let defaults = makeDefaults()
        XCTAssertTrue(CaptureThumbLayout.isEnabled(in: defaults))
        defaults.set(false, forKey: CapturePreferenceKeys.thumbLayout)
        XCTAssertFalse(CaptureThumbLayout.isEnabled(in: defaults))
    }

    func testOnlyOnTheIPhoneLayout() {
        XCTAssertTrue(QuickCaptureView.usesThumbLayout(
            enabled: true, layout: .compact, isCoverScreen: false, isLocalizationScreenshot: false
        ))
        XCTAssertFalse(QuickCaptureView.usesThumbLayout(
            enabled: false, layout: .compact, isCoverScreen: false, isLocalizationScreenshot: false
        ))
        XCTAssertFalse(QuickCaptureView.usesThumbLayout(
            enabled: true, layout: .regularPane, isCoverScreen: false, isLocalizationScreenshot: false
        ))
        XCTAssertFalse(QuickCaptureView.usesThumbLayout(
            enabled: true, layout: .regularSidebar, isCoverScreen: false, isLocalizationScreenshot: false
        ))
        XCTAssertFalse(QuickCaptureView.usesThumbLayout(
            enabled: true, layout: .compact, isCoverScreen: true, isLocalizationScreenshot: false
        ))
        XCTAssertFalse(QuickCaptureView.usesThumbLayout(
            enabled: true, layout: .compact, isCoverScreen: false, isLocalizationScreenshot: true
        ))
    }

    func testRailAlwaysHasAnEdge() {
        XCTAssertEqual(CaptureThumbLayout.railPlacement(for: .off), .right)
        XCTAssertEqual(CaptureThumbLayout.railPlacement(for: .right), .right)
        XCTAssertEqual(CaptureThumbLayout.railPlacement(for: .left), .left)
    }

    /// The rail measures the routes whole before it lets them scroll (#239).
    func testRoutesContentHeightCountsEveryTileAndTheName() {
        let tile = CaptureThumbRail.tileHitHeight
        let name = CaptureThumbRail.selectedNameHeight
        XCTAssertEqual(CaptureThumbRail.routesContentHeight(routeCount: 4, showsRouteName: true), 4 * tile + name)
        XCTAssertEqual(CaptureThumbRail.routesContentHeight(routeCount: 4, showsRouteName: false), 4 * tile)
    }
}
