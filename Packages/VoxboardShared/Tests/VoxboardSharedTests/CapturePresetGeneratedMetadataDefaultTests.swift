import XCTest
import VoxboardCaptureCore
@testable import VoxboardShared

final class CapturePresetGeneratedMetadataDefaultTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        CapturePresetTestLock.install()
    }

    private func route(_ target: CaptureNoteTarget) -> CaptureDestination {
        CaptureDestination(name: "R", rootBookmark: Data([1]), rootName: "Vault", noteTarget: target, placement: .prepend)
    }

    private func legacyPreset() throws -> CapturePreset {
        let json = #"{"id":"journal","name":"Journal","symbolName":"book"}"#.data(using: .utf8)!
        return try JSONDecoder().decode(CapturePreset.self, from: json)
    }

    func test_legacyPrependRouteResolvesToOff() throws {
        var preset = try legacyPreset()
        XCTAssertNil(preset.writesGeneratedMetadataSetting)
        preset.resolveGeneratedMetadataDefault(for: route(.rollingNote(pathTemplate: "Week.md", period: .weekly)))
        XCTAssertEqual(preset.writesGeneratedMetadataSetting, false)
        XCTAssertFalse(preset.writesGeneratedMetadata)
    }

    func test_legacyNewNoteRouteResolvesToOn() throws {
        var preset = try legacyPreset()
        preset.resolveGeneratedMetadataDefault(for: route(.newNote(pathTemplate: "Notes/{{title}}.md")))
        XCTAssertEqual(preset.writesGeneratedMetadataSetting, true)
    }

    func test_storedChoiceSurvivesResolution() throws {
        var preset = try legacyPreset()
        preset.writesGeneratedMetadata = true
        preset.resolveGeneratedMetadataDefault(for: route(.existingNote(relativePath: "Inbox.md")))
        XCTAssertEqual(preset.writesGeneratedMetadataSetting, true)
    }
}
