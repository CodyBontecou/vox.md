import XCTest
@testable import VoxboardCaptureCore

/// Shared with the Rust core (ADR-0002): the same corpus must give the same
/// prepend bytes on Apple and Android. See Packages/contracts/parity.
final class MarkdownPrependParityTests: XCTestCase {
    func test_prependMatchesSharedParityCorpus() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("contracts/parity/prepend-placement-v1.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let entry = try XCTUnwrap(root["entryText"] as? String)
        let cases = try XCTUnwrap(root["cases"] as? [[String: String]])
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let result = try MarkdownDocumentEditor().applying(
                .init(
                    requestID: UUID(),
                    entry: entry,
                    placement: .prepend,
                    entryPrefix: item["entryPrefix"] ?? ""
                ),
                to: item["existing"] ?? ""
            )
            XCTAssertEqual(result, item["expected"], item["id"] ?? "")
        }
    }
}
