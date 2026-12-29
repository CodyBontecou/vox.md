import SwiftUI
import UIKit
import XCTest
@testable import Voxboard

/// #679: the "This file was moved or deleted" banner sits in the capture
/// header, inside a 20pt horizontal padding. With the thumb rail on a side,
/// `liveNoteBannerSection` adds the rail's side insets so the card ends before
/// the rail. These tests check that arithmetic, for a left rail, a right rail
/// and right-to-left, on a 393pt-wide screen.
///
/// What this does not cover: it does not host the capture view, so it does not
/// read real frames of `capture_settings` / `capture_markdown_mode`, and it
/// does not render at AX5. The insets are horizontal and do not depend on the
/// text size, so a larger banner grows downward only; the e2e flow covers the
/// real taps at the default size.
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

    func testBannerClearsRailOnEitherSideInBothDirections() {
        for placement in [CaptureRouteRailPlacement.left, .right] {
            for isRTL in [false, true] {
                let gutter = QuickCaptureView.sideRailGutter(
                    railWidth: CaptureThumbRail.width, placement: placement
                )
                let insets = QuickCaptureView.sideRailContentInsets(gutter: gutter, isRTL: isRTL)
                let banner = bannerXRange(insets: insets, isRTL: isRTL)
                let rail = railXRange(placement)
                XCTAssertTrue(
                    banner.upperBound < rail.lowerBound || banner.lowerBound > rail.upperBound,
                    "banner \(banner) overlaps \(placement) rail \(rail) (RTL: \(isRTL))"
                )
            }
        }
    }

    /// Without the inset (the bug), the banner reaches the rail.
    func testBannerWithoutInsetOverlapsRail() {
        let banner = bannerXRange(insets: EdgeInsets(), isRTL: false)
        XCTAssertTrue(banner.overlaps(railXRange(.left)))
        XCTAssertTrue(banner.overlaps(railXRange(.right)))
    }
}
