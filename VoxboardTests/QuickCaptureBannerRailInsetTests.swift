import SwiftUI
import UIKit
import XCTest
@testable import Voxboard

/// #679: the "This file was moved or deleted" banner sits in the capture
/// header, inside a 20pt horizontal padding. `liveNoteBannerSection` pads it
/// with `QuickCaptureView.liveNoteBannerInsets` so the card ends before the
/// thumb rail. These tests call that same function for a left rail, a right
/// rail and right-to-left, and check on a 393pt-wide screen that the card's
/// physical x-range clears the rail column.
///
/// Limits: the view is not hosted, so these tests read no real frames and do
/// not render the largest text size; they would not notice if
/// `liveNoteBannerSection` stopped calling the function. The insets are
/// horizontal only, so they don't depend on text size. The real taps on
/// `capture_markdown_mode` and `capture_settings` with the banner showing are
/// covered by the e2e flows `ios-live-note-deleted-banner-thumb-rail*.yaml`
/// (right rail, left rail, RTL and AX5).
final class QuickCaptureBannerRailInsetTests: XCTestCase {
    private let screenWidth: CGFloat = 393
    private let headerPadding: CGFloat = 20

    /// The banner card's physical x-range, given the insets applied to it.
    private func bannerXRange(insets: EdgeInsets, isRTL: Bool) -> ClosedRange<CGFloat> {
        let physicalLeft = isRTL ? insets.trailing : insets.leading
        let physicalRight = isRTL ? insets.leading : insets.trailing
        return (headerPadding + physicalLeft)...(screenWidth - headerPadding - physicalRight)
    }

    private func railXRange(_ placement: CaptureRouteRailPlacement) -> ClosedRange<CGFloat> {
        placement == .left
            ? 0...CaptureThumbRail.width
            : (screenWidth - CaptureThumbRail.width)...screenWidth
    }

    func testBannerInsetsClearRailOnEitherSideInBothDirections() {
        for placement in [CaptureRouteRailPlacement.left, .right] {
            for isRTL in [false, true] {
                let insets = QuickCaptureView.liveNoteBannerInsets(
                    railWidth: CaptureThumbRail.width, placement: placement, isRTL: isRTL
                )
                let banner = bannerXRange(insets: insets, isRTL: isRTL)
                let rail = railXRange(placement)
                XCTAssertFalse(
                    banner.overlaps(rail),
                    "banner \(banner) overlaps \(placement) rail \(rail) (RTL: \(isRTL))"
                )
            }
        }
    }

    func testNoRailLeavesBannerUninset() {
        let insets = QuickCaptureView.liveNoteBannerInsets(railWidth: nil, placement: .right, isRTL: false)
        XCTAssertEqual(insets.leading, 0)
        XCTAssertEqual(insets.trailing, 0)
    }
}
