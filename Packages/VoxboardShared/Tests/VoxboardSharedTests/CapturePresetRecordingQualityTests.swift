import XCTest
@testable import VoxboardShared

/// Per-route Recording Quality override (#163).
final class CapturePresetRecordingQualityTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        CapturePresetTestLock.install()
    }

    func test_legacyPayloadUsesDefaultAndOmitsKey() throws {
        let data = Data(#"{"id":"journal","name":"Journal","symbolName":"book"}"#.utf8)
        let preset = try JSONDecoder().decode(CapturePreset.self, from: data)
        XCTAssertNil(preset.recordingQuality)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preset)) as? [String: Any]
        XCTAssertNil(object?["recordingQuality"], "Use Default must not change existing payloads")
    }

    func test_overrideRoundTripsAsRawValue() throws {
        var preset = CapturePreset(id: "field-audio", name: "Field Audio", symbolName: "waveform")
        preset.recordingQuality = .lossless
        let data = try JSONEncoder().encode(preset)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?["recordingQuality"] as? String, "lossless")
        XCTAssertEqual(try JSONDecoder().decode(CapturePreset.self, from: data).recordingQuality, .lossless)
    }

    func test_unknownValueFallsBackToDefaultWithoutFailingTheRoute() throws {
        let data = Data(#"{"id":"journal","name":"Journal","symbolName":"book","recordingQuality":"studio"}"#.utf8)
        let preset = try JSONDecoder().decode(CapturePreset.self, from: data)
        XCTAssertNil(preset.recordingQuality)
        XCTAssertEqual(preset.name, "Journal")
    }

    func test_resolvedQualityPrefersRouteOverrideThenAppSetting() throws {
        let suite = "CapturePresetRecordingQualityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var meetings = CapturePreset(id: "meeting-notes", name: "Meetings", symbolName: "person.2")
        meetings.recordingQuality = .high
        CapturePresetStore.saveFlows(
            [meetings, CapturePreset(id: "plain", name: "Plain", symbolName: "doc")],
            defaults: defaults
        )

        XCTAssertEqual(CapturePresetStore.resolvedRecordingQuality(flowID: "meeting-notes", defaults: defaults), .high)
        XCTAssertEqual(CapturePresetStore.resolvedRecordingQuality(flowID: "plain", defaults: defaults), .speech)

        RecordingQuality.save(.lossless, to: defaults)
        XCTAssertEqual(CapturePresetStore.resolvedRecordingQuality(flowID: "meeting-notes", defaults: defaults), .high)
        XCTAssertEqual(CapturePresetStore.resolvedRecordingQuality(flowID: "plain", defaults: defaults), .lossless)
        XCTAssertEqual(CapturePresetStore.resolvedRecordingQuality(flowID: "missing", defaults: defaults), .lossless)
        XCTAssertEqual(CapturePresetStore.resolvedRecordingQuality(flowID: nil, defaults: defaults), .lossless)
    }
}
