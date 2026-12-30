import XCTest
@testable import VoxboardCaptureCore

final class GeneratedMetadataSettingTests: XCTestCase {
    func test_legacyProfileDecodesWithGeneratedMetadataOn() throws {
        let json = #"{"id":"a","name":"A"}"#.data(using: .utf8)!
        XCTAssertTrue(try JSONDecoder().decode(CapturePresetProfile.self, from: json).writesGeneratedMetadata)
    }

    func test_destinationReportsWhetherItModifiesAnExistingNote() {
        XCTAssertFalse(destination(.newNote(pathTemplate: "Notes/{{title}}.md"), .append).modifiesExistingNote)
        XCTAssertTrue(destination(.existingNote(relativePath: "Inbox.md"), .prepend).modifiesExistingNote)
        XCTAssertTrue(destination(.rollingNote(pathTemplate: "Daily.md", period: .daily), .append).modifiesExistingNote)
    }

    func test_processorOffKeepsCleanupButOnlyStaticFields() async throws {
        let processed = await process(writesGeneratedMetadata: false, scope: .document)
        XCTAssertEqual(processed.frontmatter, ["project": "vox"])
        guard case .text(let text) = processed.payloads[0] else { return XCTFail("Expected text") }
        XCTAssertEqual(text, "PROCESSED: reminder")
    }

    func test_processorOnAddsGeneratedFields() async throws {
        let processed = await process(writesGeneratedMetadata: true, scope: .document)
        XCTAssertEqual(processed.frontmatter["title"], "Generated Title")
        XCTAssertEqual(processed.frontmatter["category"], "idea")
        XCTAssertEqual(processed.frontmatter["tags"], "[ai]")
    }

    func test_newNoteRouteRendersGeneratedFrontmatterOnlyWhenOn() async throws {
        let on = try await deliver(.newNote(pathTemplate: "Note.md"), .append, scope: .document, writes: true)
        XCTAssertTrue(on.contains("title:"))
        XCTAssertTrue(on.contains("Generated Title"))
        let off = try await deliver(.newNote(pathTemplate: "Note.md"), .append, scope: .document, writes: false)
        XCTAssertTrue(off.contains("project:"))
        XCTAssertFalse(off.contains("Generated Title"))
        XCTAssertFalse(off.contains("category"))
        XCTAssertTrue(off.contains("PROCESSED: reminder"))
    }

    func test_prependRouteEntryFieldsOnlyWhenOn() async throws {
        let on = try await deliver(.existingNote(relativePath: "Inbox.md"), .prepend, scope: .entry, writes: true)
        XCTAssertTrue(on.contains("title:: Generated Title"))
        XCTAssertTrue(on.contains("category:: idea"))
        let off = try await deliver(.existingNote(relativePath: "Inbox.md"), .prepend, scope: .entry, writes: false)
        XCTAssertTrue(off.contains("project::"))
        XCTAssertFalse(off.contains("title::"))
        XCTAssertFalse(off.contains("category::"))
        XCTAssertFalse(off.contains("tags::"))
        XCTAssertTrue(off.contains("PROCESSED: reminder"))
    }

    func test_prependRouteDocumentFrontmatterOnlyWhenOn() async throws {
        let on = try await deliver(.existingNote(relativePath: "Inbox.md"), .prepend, scope: .document, writes: true)
        XCTAssertTrue(on.contains("Generated Title"))
        let off = try await deliver(.existingNote(relativePath: "Inbox.md"), .prepend, scope: .document, writes: false)
        XCTAssertFalse(off.contains("Generated Title"))
        XCTAssertTrue(off.contains("PROCESSED: reminder"))
    }

    // MARK: Helpers

    private func profile(
        writes: Bool,
        scope: CapturePresetMetadataScope
    ) -> CapturePresetProfile {
        CapturePresetProfile(
            id: "r",
            name: "R",
            symbolName: "bolt",
            staticFrontmatter: ["project": "vox"],
            metadataScope: scope,
            captureProcessingEnabled: true,
            writesGeneratedMetadata: writes
        )
    }

    private func process(
        writesGeneratedMetadata: Bool,
        scope: CapturePresetMetadataScope
    ) async -> CaptureRequest {
        let profile = profile(writes: writesGeneratedMetadata, scope: scope)
        let request = CaptureRequest(
            source: .app,
            destinationID: UUID(),
            payloads: [.text("reminder")],
            frontmatter: profile.staticFrontmatter,
            voxProfile: profile,
            voxProcessingState: .pending
        )
        return await CapturePresetRequestProcessor(textProcessor: GeneratingProcessor()).process(request)
    }

    private func deliver(
        _ target: CaptureNoteTarget,
        _ placement: CapturePlacement,
        scope: CapturePresetMetadataScope,
        writes: Bool
    ) async throws -> String {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("GeneratedMetadata-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = destination(target, placement)
        let processed = await process(writesGeneratedMetadata: writes, scope: scope)
        var request = processed
        request.destinationID = destination.id
        let receipt = try await CapturePipeline().capture(request, destination: destination, rootURL: root)
        return try String(contentsOf: receipt.noteURL, encoding: .utf8)
    }

    private func destination(_ target: CaptureNoteTarget, _ placement: CapturePlacement) -> CaptureDestination {
        CaptureDestination(
            name: "Inbox",
            rootBookmark: Data([1]),
            rootName: "Vault",
            noteTarget: target,
            placement: placement
        )
    }
}

private struct GeneratingProcessor: CapturePresetTextProcessing {
    func process(text: String, profile: CapturePresetProfile) async throws -> CapturePresetTextProcessingResult {
        CapturePresetTextProcessingResult(
            text: "PROCESSED: \(text)",
            title: "Generated Title",
            tags: ["ai"],
            category: "idea"
        )
    }
}
