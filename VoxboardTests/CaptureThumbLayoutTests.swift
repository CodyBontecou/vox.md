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

    /// The recording dock's Stop follows Speak's corner, under the rail.
    func testRecordingDockStopFollowsTheRail() {
        XCTAssertTrue(QuickCaptureView.dockPlacesStopLeading(usesThumbLayout: true, railIsTrailing: false))
        XCTAssertFalse(QuickCaptureView.dockPlacesStopLeading(usesThumbLayout: true, railIsTrailing: true))
        // The classic bar keeps Stop trailing whatever the rail does.
        XCTAssertFalse(QuickCaptureView.dockPlacesStopLeading(usesThumbLayout: false, railIsTrailing: false))
    }

    /// "•••" and Hide keyboard sit beside Speak's corner, so the quick-actions
    /// row mirrors when the rail is on the leading edge.
    func testQuickActionsControlsFollowTheRail() {
        XCTAssertTrue(QuickCaptureView.quickActionsPlaceControlsLeading(usesThumbLayout: true, railIsTrailing: false))
        XCTAssertFalse(QuickCaptureView.quickActionsPlaceControlsLeading(usesThumbLayout: true, railIsTrailing: true))
        // The classic bar keeps its order whatever the rail does.
        XCTAssertFalse(QuickCaptureView.quickActionsPlaceControlsLeading(usesThumbLayout: false, railIsTrailing: false))
    }

    /// #244: "•••" opens the full-height Quick actions sheet only in the
    /// thumb layout at rest; typing keeps the keyboard-area panel, the classic
    /// bar its inline panel and the iPad header its popover.
    func testQuickActionsSheetOnlyInTheThumbLayoutAtRest() {
        XCTAssertTrue(CaptureEditorToolbar.usesFullScreenPanel(
            usesRingedControls: true, isResting: true, isInline: false
        ))
        XCTAssertFalse(CaptureEditorToolbar.usesFullScreenPanel(
            usesRingedControls: true, isResting: false, isInline: false
        ))
        XCTAssertFalse(CaptureEditorToolbar.usesFullScreenPanel(
            usesRingedControls: false, isResting: true, isInline: false
        ))
        XCTAssertFalse(CaptureEditorToolbar.usesFullScreenPanel(
            usesRingedControls: false, isResting: false, isInline: false
        ))
        XCTAssertFalse(CaptureEditorToolbar.usesFullScreenPanel(
            usesRingedControls: false, isResting: true, isInline: true
        ))
        XCTAssertFalse(CaptureEditorToolbar.usesFullScreenPanel(
            usesRingedControls: true, isResting: true, isInline: true
        ))
    }

    /// #254: the thumb layout drops "New note" / "Editing <note>" (the file
    /// name says which note is open) but keeps "Appending to <note>".
    func testThumbLayoutKeepsOnlyTheAppendingNoteMode() {
        XCTAssertFalse(QuickCaptureView.thumbLayoutShowsNoteMode(.newNote))
        XCTAssertFalse(QuickCaptureView.thumbLayoutShowsNoteMode(.editing("2026-11-29")))
        XCTAssertTrue(QuickCaptureView.thumbLayoutShowsNoteMode(.appending("Meetings")))
        XCTAssertTrue(QuickCaptureView.thumbLayoutShowsNoteMode(.appending(nil)))
    }

    /// #254: no idle "Saves as you go" pill in the thumb layout; saving, saved
    /// and problems still show. The classic layout keeps every state.
    func testThumbLayoutHidesOnlyTheIdleSaveStatus() {
        XCTAssertFalse(QuickCaptureView.pathLineShowsLiveNoteStatus(.idle, usesThumbLayout: true))
        XCTAssertTrue(QuickCaptureView.pathLineShowsLiveNoteStatus(.saving, usesThumbLayout: true))
        XCTAssertTrue(QuickCaptureView.pathLineShowsLiveNoteStatus(.saved, usesThumbLayout: true))
        XCTAssertTrue(QuickCaptureView.pathLineShowsLiveNoteStatus(.failed("disk full"), usesThumbLayout: true))
        XCTAssertTrue(QuickCaptureView.pathLineShowsLiveNoteStatus(.idle, usesThumbLayout: false))
    }
}
