import XCTest
@testable import Voxboard

final class WatchTileInitialTests: XCTestCase {
    func testEmojiIsSentWhole() {
        for emoji in ["📝", "👍🏽", "🇨🇦", "👩‍💻"] {
            XCTAssertEqual(WatchRecordingController.watchTileInitial(emoji: emoji, visibleName: "Notes"), emoji)
        }
        XCTAssertEqual(WatchRecordingController.watchTileInitial(emoji: " 📝\n", visibleName: "Notes"), "📝")
    }

    func testNoEmojiFallsBackToUppercasedFirstLetter() {
        XCTAssertEqual(WatchRecordingController.watchTileInitial(emoji: nil, visibleName: " notes"), "N")
        XCTAssertNil(WatchRecordingController.watchTileInitial(emoji: nil, visibleName: ""))
        XCTAssertNil(WatchRecordingController.watchTileInitial(emoji: nil, visibleName: nil))
    }

    func testEmptyOrInvalidEmojiFallsBack() {
        for bad in ["", "  ", "a", "7", "📝📝", "x📝"] {
            XCTAssertEqual(WatchRecordingController.watchTileInitial(emoji: bad, visibleName: "journal"), "J")
        }
        XCTAssertNil(WatchRecordingController.watchTileInitial(emoji: "a", visibleName: nil))
    }
}
