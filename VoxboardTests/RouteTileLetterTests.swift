import XCTest
import VoxboardShared
@testable import Voxboard

final class RouteTileLetterTests: XCTestCase {
    func testEmojiWinsOverNameInitial() {
        let route = CapturePresetProfile(id: "a", name: "Meetings", symbolName: "waveform", emoji: "🎙")
        XCTAssertEqual(route.routeTileLetter, "🎙")
    }

    func testNamedRouteWithoutEmojiUsesName() {
        let route = CapturePresetProfile(id: "b", name: "Meetings", symbolName: "waveform")
        XCTAssertEqual(route.routeTileLetter, "Meetings")
    }

    func testIconOnlyRouteWithoutEmojiFallsBackToDot() {
        let route = CapturePresetProfile(id: "c", name: "", symbolName: "waveform")
        XCTAssertEqual(route.routeTileLetter, "•")
    }
}
