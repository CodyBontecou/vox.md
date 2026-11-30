import XCTest
@testable import Voxboard

final class DebugLogEntryTests: XCTestCase {
    func testParsesTimestampMemoryFunctionAndComponentTag() {
        let entries = DebugLogEntry.parse(
            "[11:36:38.114] [used: 177 MB | avail: 3288 MB] [handleStopSegment(_:trigger:)] [PersistentRecorder] Extracted 1138963 samples (71.2s)\n"
        )

        XCTAssertEqual(entries.count, 1)
        let entry = entries[0]
        XCTAssertEqual(entry.time, "11:36:38.114")
        XCTAssertEqual(entry.usedMB, 177)
        XCTAssertEqual(entry.availableMB, 3288)
        XCTAssertEqual(entry.function, "handleStopSegment(_:trigger:)")
        XCTAssertEqual(entry.shortFunction, "handleStopSegment(…)")
        XCTAssertEqual(entry.tag, "PersistentRecorder")
        XCTAssertEqual(entry.message, "Extracted 1138963 samples (71.2s)")
    }

    func testKeepsArgumentlessFunctionAndUntaggedMessage() {
        let entries = DebugLogEntry.parse(
            "[11:35:27.409] [used: -1 MB | avail: 0 MB] [prepareTranscriptionBackend()] ✅ Transcription backend ready: automatic"
        )

        XCTAssertEqual(entries.first?.shortFunction, "prepareTranscriptionBackend()")
        XCTAssertEqual(entries.first?.usedMB, -1)
        XCTAssertNil(entries.first?.tag)
        XCTAssertEqual(entries.first?.message, "✅ Transcription backend ready: automatic")
    }

    func testContinuationLinesJoinThePreviousEntry() {
        let entries = DebugLogEntry.parse("""
        orphan line
        [11:36:38.205] [used: 179 MB | avail: 3286 MB] [stopListening(endLiveActivity:)] [PersistentRecorder] Stopping listening…
        second line
        [11:36:38.311] [used: 179 MB | avail: 3286 MB] [stopListening(endLiveActivity:)] [PersistentRecorder] Listening stopped
        """)

        XCTAssertEqual(entries.map(\.id), [0, 1, 2])
        XCTAssertNil(entries[0].time)
        XCTAssertEqual(entries[0].message, "orphan line")
        XCTAssertEqual(entries[1].message, "Stopping listening…\nsecond line")
        XCTAssertEqual(entries[2].message, "Listening stopped")
    }
}
