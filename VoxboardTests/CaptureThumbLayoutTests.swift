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

    /// The thumb layout drops the file name and "Saved" (#403); the line
    /// returns for a new note's Save button (#303) or a stuck save.
    func testThumbPathLineShowsOnlyWhenItNeedsAction() {
        XCTAssertFalse(QuickCaptureView.thumbShowsPathLine(status: .idle, needsSaveNow: false))
        XCTAssertFalse(QuickCaptureView.thumbShowsPathLine(status: .saving, needsSaveNow: false))
        XCTAssertFalse(QuickCaptureView.thumbShowsPathLine(status: .saved, needsSaveNow: false))
        XCTAssertTrue(QuickCaptureView.thumbShowsPathLine(status: .idle, needsSaveNow: true))
        XCTAssertTrue(QuickCaptureView.thumbShowsPathLine(status: .unreachable, needsSaveNow: false))
        XCTAssertTrue(QuickCaptureView.thumbShowsPathLine(status: .missing, needsSaveNow: false))
        XCTAssertTrue(QuickCaptureView.thumbShowsPathLine(status: .failed("disk full"), needsSaveNow: false))
        XCTAssertTrue(QuickCaptureView.thumbShowsPathLine(status: .idle, needsSaveNow: false, isAppending: true))
    }

    /// #239: a route tile cut by the scroll window, or a tile drawn over the
    /// divider or a caption, is a layout problem; whole tiles stacked under
    /// the divider are not.
    func testRailLayoutCheckFindsCutTilesAndOverlaps() {
        typealias Frame = CaptureThumbRailFrame
        let controls = [
            Frame(kind: .control, name: "New note", rect: CGRect(x: 3, y: 0, width: 46, height: 46)),
            Frame(kind: .caption, name: "New note caption", rect: CGRect(x: -6, y: 48, width: 64, height: 13)),
            Frame(kind: .divider, name: "divider", rect: CGRect(x: 12, y: 69, width: 28, height: 1)),
        ]
        func tiles(viewportTop: CGFloat, viewportHeight: CGFloat) -> [Frame] {
            [
                Frame(kind: .routesViewport, name: "routes", rect: CGRect(x: 0, y: viewportTop, width: 52, height: viewportHeight)),
                // Laid out from the bottom of the window up, as the rail scrolls.
                Frame(kind: .tile, name: "Inbox", rect: CGRect(x: 0, y: viewportTop + viewportHeight - 46, width: 52, height: 46)),
                Frame(kind: .tile, name: "Journal", rect: CGRect(x: 0, y: viewportTop + viewportHeight - 92, width: 52, height: 46)),
                Frame(kind: .tile, name: "Tasks", rect: CGRect(x: 0, y: viewportTop + viewportHeight - 138, width: 52, height: 46)),
            ]
        }

        // Two whole tiles in the window; Tasks is scrolled out entirely.
        XCTAssertEqual(CaptureThumbRailLayoutCheck.problems(in: controls + tiles(viewportTop: 78, viewportHeight: 92)), [])
        // The old layout: the window took whatever room was left.
        XCTAssertEqual(
            CaptureThumbRailLayoutCheck.problems(in: controls + tiles(viewportTop: 78, viewportHeight: 109)),
            ["Tasks tile is cut off"]
        )
        // Without a window, a tile drawn over the caption and divider.
        let unclipped = [Frame(kind: .tile, name: "Tasks", rect: CGRect(x: 0, y: 55, width: 52, height: 46))]
        XCTAssertEqual(
            CaptureThumbRailLayoutCheck.problems(in: controls + unclipped),
            ["New note caption overlaps Tasks", "divider overlaps Tasks"]
        )
        // The routes squeezed to no height at all.
        XCTAssertEqual(
            CaptureThumbRailLayoutCheck.problems(in: controls + tiles(viewportTop: 78, viewportHeight: 0)),
            ["no route tile shows"]
        )
    }

    /// #502: the selected route rests above the strip Speak covers; a route
    /// scrolled under Speak by hand is not flagged.
    func testRailLayoutCheckFlagsSelectedRouteUnderSpeak() {
        typealias Frame = CaptureThumbRailFrame
        let viewport = Frame(kind: .routesViewport, name: "routes", rect: CGRect(x: 0, y: 0, width: 52, height: 300))
        let speak = Frame(kind: .speakClearance, name: "Speak", rect: CGRect(x: 0, y: 220, width: 52, height: 80))
        let clear = Frame(kind: .selectedTile, name: "Catch-all", rect: CGRect(x: 0, y: 170, width: 52, height: 46))
        let covered = Frame(kind: .selectedTile, name: "Catch-all", rect: CGRect(x: 0, y: 250, width: 52, height: 46))
        let other = Frame(kind: .tile, name: "Ideas", rect: CGRect(x: 0, y: 250, width: 52, height: 46))
        XCTAssertEqual(CaptureThumbRailLayoutCheck.selectedRouteUnderSpeak(in: [viewport, speak, clear, other]), [])
        XCTAssertEqual(
            CaptureThumbRailLayoutCheck.selectedRouteUnderSpeak(in: [viewport, speak, covered]),
            ["Catch-all tile is under Speak"]
        )
        // Scrolled out of the routes' window (above Hide keyboard): clipped, not drawn.
        let shortViewport = Frame(kind: .routesViewport, name: "routes", rect: CGRect(x: 0, y: 0, width: 52, height: 180))
        XCTAssertEqual(CaptureThumbRailLayoutCheck.selectedRouteUnderSpeak(in: [shortViewport, speak, covered]), [])
    }

    /// #280 on #236: Speak and Record new stay pinned in the thumb's corner
    /// (#312) while the pins scroll, and "•••" holds the far end, away from
    /// the thumb, with no divider (#403). The order mirrors with the rail.
    func testBottomBarStripOrderFollowsTheRail() {
        XCTAssertEqual(
            QuickCaptureView.thumbStripOrder(railIsTrailing: false),
            [.speak, .recordNew, .pins, .more]
        )
        XCTAssertEqual(
            QuickCaptureView.thumbStripOrder(railIsTrailing: true),
            [.more, .pins, .recordNew, .speak]
        )
        XCTAssertEqual(
            CaptureEditorToolbar.wholeRowSlots(placesControlsLeading: true),
            [.corner, .companion, .pins, .more]
        )
        XCTAssertEqual(
            CaptureEditorToolbar.wholeRowSlots(placesControlsLeading: false),
            [.more, .pins, .companion, .corner]
        )
    }

    /// #280, #312: only the pins scroll. Speak, Record new and "•••" stay
    /// pinned at the ends, always on screen.
    func testOnlyThePinsOfTheBottomBarScroll() {
        let all: [CaptureEditorToolbar.WholeRowSlot] = [.corner, .companion, .pins, .more]
        XCTAssertEqual(all.filter(CaptureEditorToolbar.wholeRowSlotScrolls), [.pins])
    }

    /// #312: every slot but the pins is fixed, one by one.
    func testWholeRowSlotScrollsIsFalseExceptForPins() {
        XCTAssertFalse(CaptureEditorToolbar.wholeRowSlotScrolls(.corner))
        XCTAssertFalse(CaptureEditorToolbar.wholeRowSlotScrolls(.companion))
        XCTAssertFalse(CaptureEditorToolbar.wholeRowSlotScrolls(.more))
        XCTAssertTrue(CaptureEditorToolbar.wholeRowSlotScrolls(.pins))
    }

    /// #312: Speak and Record new live in the fixed corner, so nothing shows
    /// up twice and they never ride in the scrolling slots.
    func testPinnedCornerControlsNeverAppearInScrollingSlots() {
        for railIsTrailing in [false, true] {
            let order = QuickCaptureView.thumbStripOrder(railIsTrailing: railIsTrailing)
            XCTAssertEqual(order.filter { $0 == .speak }.count, 1)
            XCTAssertEqual(order.filter { $0 == .recordNew }.count, 1)
            XCTAssertEqual(order.count, Set(order).count, "an item shows twice")

            let placesLeading = QuickCaptureView.quickActionsPlaceControlsLeading(
                usesThumbLayout: true, railIsTrailing: railIsTrailing
            )
            let slots = CaptureEditorToolbar.wholeRowSlots(placesControlsLeading: placesLeading)
            XCTAssertEqual(slots.count, Set(slots).count)
            let scrolling = slots.filter(CaptureEditorToolbar.wholeRowSlotScrolls)
            XCTAssertEqual(scrolling, [.pins])
            XCTAssertFalse(scrolling.contains(.corner))
            XCTAssertFalse(scrolling.contains(.companion))
        }
    }

    /// "•••" holds the end away from the thumb, the corner the thumb's end,
    /// for both rail sides, with the pins between them.
    func testMorePlacementHoldsForBothRailSides() {
        for placesLeading in [true, false] {
            let slots = CaptureEditorToolbar.wholeRowSlots(placesControlsLeading: placesLeading)
            XCTAssertEqual(slots.count, 4)
            XCTAssertEqual(slots.first, placesLeading ? .corner : .more)
            XCTAssertEqual(slots.last, placesLeading ? .more : .corner)
            let corner = slots.firstIndex(of: .corner)!
            let companion = slots.firstIndex(of: .companion)!
            let pins = slots.firstIndex(of: .pins)!
            let more = slots.firstIndex(of: .more)!
            // Pins sit between the pinned corner and "•••".
            XCTAssertTrue(min(corner, more) < pins && pins < max(corner, more))
            // Record new sits right beside Speak.
            XCTAssertEqual(abs(corner - companion), 1)
        }
        XCTAssertEqual(QuickCaptureView.thumbStripOrder(railIsTrailing: false).last, .more)
        XCTAssertEqual(QuickCaptureView.thumbStripOrder(railIsTrailing: true).first, .more)
    }

    /// #303: the rail comes down to the bottom bar, past the attachments and
    /// path line, instead of stopping above them.
    func testRailComesDownToTheBottomBar() {
        // Bar starts 90pt above the canvas bottom: the rail stops 4pt above it.
        XCTAssertEqual(QuickCaptureView.thumbRailBottomInset(canvasHeight: 500, floorY: 410), 94)
        // Not measured yet: the rail keeps its old small inset.
        XCTAssertEqual(QuickCaptureView.thumbRailBottomInset(canvasHeight: 500, floorY: nil), Geist.Spacing.one)
        XCTAssertEqual(QuickCaptureView.thumbRailBottomInset(canvasHeight: 0, floorY: 410), Geist.Spacing.one)
        // A floor below the canvas never pushes the rail past its bottom.
        XCTAssertEqual(QuickCaptureView.thumbRailBottomInset(canvasHeight: 500, floorY: 520), Geist.Spacing.one)
    }
}
