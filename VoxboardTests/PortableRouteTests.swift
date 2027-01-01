import Foundation
import VoxboardShared
import XCTest
@testable import Voxboard

/// Shareable Route links (#300): the encoder leaks nothing device-local, a
/// link round-trips to an equivalent Route with fresh IDs, the decoder rejects
/// anything it doesn't know, and an import waits for its folder.
@MainActor
final class PortableRouteTests: XCTestCase {
    private let secretBookmark = Data("/Users/sender/Library/Mobile Documents/com~apple~CloudDocs/Team Notes".utf8)

    private func configuredPreset() -> (CapturePreset, CaptureDestination, CaptureEntryTemplate) {
        let template = CaptureEntryTemplate(name: "Standup", entryPrefix: "### {time}\n", entrySuffix: "\n---")
        let destination = CaptureDestination(
            name: "Standup",
            rootBookmark: secretBookmark,
            rootName: "Team Notes",
            noteTarget: .rollingNote(pathTemplate: "Standups/{period}.md", period: .daily),
            placement: .beneathHeading(
                CaptureHeadingSelector(title: "Notes", level: 2),
                missingHeadingBehavior: .create,
                headingPosition: .bottom
            ),
            entryTemplateID: template.id,
            markdownTemplatePath: nil,
            attachmentsFolderName: "Standups/attachments",
            retryProtectionEnabled: true
        )
        var preset = CapturePresetStore.makeCustomFlow()
        preset.name = "Standup"
        preset.emoji = "📋"
        preset.staticFrontmatter = ["type": "standup", "team": "core"]
        preset.postProcessingMode = .meetingNotes
        preset.captureProcessingEnabled = true
        preset.customPostProcessingInstruction = "Summarize blockers first."
        preset.speakerDiarizationEnabled = true
        preset.recordingQuality = .high
        preset.captureDestinationID = destination.id
        preset.locationPolicy.isEnabled = true
        preset.exportSettings.folderBookmark = secretBookmark
        preset.exportSettings.folderName = "Private Export"
        preset.exportSettings.audioFolderBookmark = secretBookmark
        preset.exportSettings.markdownTemplateBookmark = secretBookmark
        preset.exportSettings.urlDelivery.enabled = true
        preset.exportSettings.urlDelivery.urlString = "https://hooks.example.invalid/secret-path"
        preset.watchRecordingSettings.folderBookmark = secretBookmark
        preset.transcriptionModelID = "ggml-large"
        return (preset, destination, template)
    }

    private func payloadJSON(of url: URL) throws -> String {
        let payload = try XCTUnwrap(PortableRouteLink.payload(from: url))
        var base64 = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    // MARK: Encoder

    func testShareLinkHasNoBookmarksAbsolutePathsOrEndpoint() throws {
        let (preset, destination, template) = configuredPreset()
        let url = try PortableRouteLink.shareURL(
            for: PortableRoute(preset: preset, destination: destination, entryTemplates: [template])
        )
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "vox.isolated.tech")
        XCTAssertEqual(url.path, "/r")
        XCTAssertNil(url.query, "The payload must stay in the fragment, never reach the server")
        XCTAssertNotNil(url.fragment)

        let json = try payloadJSON(of: url)
        let bookmarkBase64 = secretBookmark.base64EncodedString()
        for forbidden in [
            "ookmark", bookmarkBase64, "/Users", "Mobile Documents", "Private Export",
            "hooks.example.invalid", "urlDelivery", "locationPolicy", "captureDestinationID",
            "rootName", "ggml-large", destination.id.uuidString, template.id.uuidString,
        ] {
            XCTAssertFalse(json.contains(forbidden), "Share payload leaks \(forbidden)")
        }
        XCTAssertTrue(json.contains("\"folderHint\":\"Team Notes\""))
        XCTAssertTrue(json.contains("Standups\\/{period}.md") || json.contains("Standups/{period}.md"))
    }

    // MARK: Round trip

    func testRoundTripYieldsEquivalentRouteWithFreshIDsAndNoBookmark() throws {
        let (preset, destination, template) = configuredPreset()
        let url = try PortableRouteLink.shareURL(
            for: PortableRoute(preset: preset, destination: destination, entryTemplates: [template])
        )
        let decoded = try PortableRouteCodec.decode(try XCTUnwrap(PortableRouteLink.payload(from: url)))
        XCTAssertEqual(decoded.folderHint, "Team Notes")
        XCTAssertEqual(decoded.originID, preset.id)

        let imported = decoded.makePreset()
        XCTAssertNotEqual(imported.id, preset.id)
        XCTAssertTrue(imported.id.hasPrefix("custom-"))
        XCTAssertNil(imported.captureDestinationID)
        XCTAssertFalse(imported.isBuiltIn)
        XCTAssertEqual(imported.name, preset.name)
        XCTAssertEqual(imported.emoji, preset.emoji)
        XCTAssertEqual(imported.staticFrontmatter, preset.staticFrontmatter)
        XCTAssertEqual(imported.postProcessingMode, .meetingNotes)
        XCTAssertTrue(imported.captureProcessingEnabled)
        XCTAssertEqual(imported.customPostProcessingInstruction, preset.customPostProcessingInstruction)
        XCTAssertTrue(imported.speakerDiarizationEnabled)
        XCTAssertEqual(imported.recordingQuality, .high)
        XCTAssertFalse(imported.locationPolicy.isEnabled, "Location stays opt-in on the receiving device")
        XCTAssertNil(imported.exportSettings.folderBookmark)
        XCTAssertNil(imported.exportSettings.markdownTemplateBookmark)
        XCTAssertNil(imported.watchRecordingSettings.folderBookmark)
        XCTAssertFalse(imported.exportSettings.urlDelivery.enabled)
        XCTAssertEqual(imported.exportSettings.urlDelivery.urlString, "")
        XCTAssertNil(imported.transcriptionModelID)

        let shared = try XCTUnwrap(decoded.destination)
        let rebuilt = shared.makeDestination(name: "Standup", rootBookmark: Data(), rootName: "")
        XCTAssertTrue(rebuilt.rootBookmark.isEmpty)
        XCTAssertNotEqual(rebuilt.id, destination.id)
        XCTAssertEqual(rebuilt.noteTarget, destination.noteTarget)
        XCTAssertEqual(rebuilt.placement, destination.placement)
        XCTAssertEqual(rebuilt.entryPrefix, template.entryPrefix, "Template IDs are local; the text travels")
        XCTAssertEqual(rebuilt.entrySuffix, template.entrySuffix)
        XCTAssertNil(rebuilt.entryTemplateID)
        XCTAssertEqual(rebuilt.attachmentsFolderName, destination.attachmentsFolderName)
        XCTAssertTrue(rebuilt.retryProtectionEnabled)
    }

    // MARK: Validation

    private func payload(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object)
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func validObject() throws -> [String: Any] {
        let (preset, destination, template) = configuredPreset()
        let encoded = try PortableRouteCodec.encode(
            PortableRoute(preset: preset, destination: destination, entryTemplates: [template])
        )
        var base64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testDecoderAcceptsItsOwnPayload() throws {
        XCTAssertNoThrow(try PortableRouteCodec.decode(try payload(validObject())))
    }

    func testDecoderRejectsUnknownFields() throws {
        var object = try validObject()
        object["rootBookmark"] = "AAAA"
        XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object))) { error in
            XCTAssertEqual(error as? PortableRouteError, .unknownField("rootBookmark"))
        }

        object = try validObject()
        var route = try XCTUnwrap(object["route"] as? [String: Any])
        route["urlDelivery"] = ["urlString": "https://example.invalid"]
        object["route"] = route
        XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object))) { error in
            XCTAssertEqual(error as? PortableRouteError, .unknownField("route.urlDelivery"))
        }
    }

    func testDecoderRejectsOtherSchemaVersions() throws {
        var object = try validObject()
        object["schemaVersion"] = 2
        XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object))) { error in
            XCTAssertEqual(error as? PortableRouteError, .unsupportedVersion(2))
        }
    }

    func testDecoderRejectsOversizedPayloadsAndGarbage() {
        let huge = String(repeating: "A", count: PortableRouteCodec.maximumPayloadLength + 1)
        XCTAssertThrowsError(try PortableRouteCodec.decode(huge)) { error in
            XCTAssertEqual(error as? PortableRouteError, .tooLarge)
        }
        for garbage in ["", "not*base64", "e30", "W10"] {
            XCTAssertThrowsError(try PortableRouteCodec.decode(garbage), garbage)
        }
    }

    func testDecoderRejectsOverlongCustomInstruction() throws {
        var object = try validObject()
        var route = try XCTUnwrap(object["route"] as? [String: Any])
        route["customPostProcessingInstruction"] = String(
            repeating: "x",
            count: PortableRouteCodec.maximumInstructionLength + 1
        )
        object["route"] = route
        XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object))) { error in
            XCTAssertEqual(error as? PortableRouteError, .invalidField("route.customPostProcessingInstruction"))
        }
    }

    func testDecoderRejectsAbsoluteOrEscapingPaths() throws {
        for path in ["/Users/someone/Notes/{date}.md", "../outside.md", "~/Notes.md"] {
            var object = try validObject()
            var destination = try XCTUnwrap(object["destination"] as? [String: Any])
            destination["noteTarget"] = ["kind": "newNote", "pathTemplate": path]
            object["destination"] = destination
            XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object)), path)
        }
        var object = try validObject()
        object["folderHint"] = "/Users/someone/Notes"
        XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object))) { error in
            XCTAssertEqual(error as? PortableRouteError, .invalidField("folderHint"))
        }
    }

    func testDecoderRejectsHiddenAndNonMarkdownNoteTargets() throws {
        let rejected: [[String: Any]] = [
            ["kind": "existingNote", "relativePath": ".obsidian/plugins/x/main.js"],
            ["kind": "newNote", "pathTemplate": "a/b.js"],
            ["kind": "rollingNote", "pathTemplate": ".trash/{date}.md", "period": "daily"],
            ["kind": "newNote", "pathTemplate": "Inbox/{title}.json"],
        ]
        for target in rejected {
            var object = try validObject()
            var destination = try XCTUnwrap(object["destination"] as? [String: Any])
            destination["noteTarget"] = target
            object["destination"] = destination
            XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object)), "\(target)") { error in
                XCTAssertEqual(error as? PortableRouteError, .invalidField("destination.noteTarget"))
            }
        }
        var object = try validObject()
        var destination = try XCTUnwrap(object["destination"] as? [String: Any])
        destination["attachmentsFolderName"] = ".obsidian"
        object["destination"] = destination
        XCTAssertThrowsError(try PortableRouteCodec.decode(try payload(object))) { error in
            XCTAssertEqual(error as? PortableRouteError, .invalidField("destination.attachmentsFolderName"))
        }

        let accepted: [[String: Any]] = [
            ["kind": "newNote", "pathTemplate": "Meetings/{date}.md"],
            ["kind": "newNote", "pathTemplate": "Inbox/{title}"],
            ["kind": "existingNote", "relativePath": "Tasks.md"],
        ]
        for target in accepted {
            var object = try validObject()
            var destination = try XCTUnwrap(object["destination"] as? [String: Any])
            destination["noteTarget"] = target
            object["destination"] = destination
            XCTAssertNoThrow(try PortableRouteCodec.decode(try payload(object)), "\(target)")
        }
    }

    func testEncoderRefusesRoutesOverTheLimits() {
        var (preset, destination, _) = configuredPreset()
        preset.customPostProcessingInstruction = String(
            repeating: "y",
            count: PortableRouteCodec.maximumInstructionLength + 1
        )
        XCTAssertThrowsError(try PortableRouteLink.shareURL(for: PortableRoute(preset: preset, destination: destination)))
    }

    // MARK: Links

    func testLinkParsing() throws {
        let https = try XCTUnwrap(URL(string: "https://vox.isolated.tech/r#abc_DEF-123&code=FREE1"))
        XCTAssertEqual(PortableRouteLink.payload(from: https), "abc_DEF-123")
        let explicit = try XCTUnwrap(URL(string: "https://vox.isolated.tech/r/#code=FREE1&d=xyz"))
        XCTAssertEqual(PortableRouteLink.payload(from: explicit), "xyz")
        let app = try XCTUnwrap(PortableRouteLink.importURL(payload: "abc"))
        XCTAssertEqual(app.absoluteString, "voxboard://route-import?d=abc")
        XCTAssertEqual(PortableRouteLink.payload(from: app), "abc")
        XCTAssertTrue(PortableRouteLink.isRouteLink(try XCTUnwrap(URL(string: "VOXBOARD://Route-Import?d=a"))))

        for other in ["https://vox.isolated.tech/docs/#abc", "https://example.com/r#abc", "voxboard://capture?preset=a"] {
            XCTAssertNil(PortableRouteLink.payload(from: try XCTUnwrap(URL(string: other))), other)
        }
        XCTAssertNil(PortableRouteLink.payload(from: try XCTUnwrap(URL(string: "https://vox.isolated.tech/r"))))
    }

    // MARK: Import

    private func withImportStorage(
        _ body: (UserDefaults, URL, URL) async throws -> Void
    ) async throws {
        let suite = "PortableRouteTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PortableRouteTests-\(UUID().uuidString)", isDirectory: true)
        let folder = directory.appendingPathComponent("Team Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let previousLockDirectory = CapturePresetStore.writeLockDirectoryOverride
        CapturePresetStore.writeLockDirectoryOverride = directory
        defer {
            CapturePresetStore.writeLockDirectoryOverride = previousLockDirectory
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        try await body(defaults, directory.appendingPathComponent("capture-library.json"), folder)
    }

    func testImportWaitsForFolderThenWritesDestinationWithoutCopies() async throws {
        let (preset, destination, template) = configuredPreset()
        let route = PortableRoute(preset: preset, destination: destination, entryTemplates: [template])
        try await withImportStorage { defaults, libraryURL, folder in
            CapturePresetStore.saveFlows(CapturePresetStore.defaultFlows, defaults: defaults)

            let added = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertTrue(added.needsFolder)
            XCTAssertNotEqual(added.presetID, preset.id)
            var saved = try XCTUnwrap(CapturePresetStore.flow(id: added.presetID, defaults: defaults))
            XCTAssertNil(saved.captureDestinationID, "Starts as Destination Not Configured")
            let pending = try XCTUnwrap(
                PortableRouteImportStore.pendingDestination(presetID: added.presetID, defaults: defaults)
            )
            XCTAssertEqual(pending.folderHint, "Team Notes")
            let seed = try XCTUnwrap(RouteImportDestinationSeed.editorSeed(presetID: added.presetID, defaults: defaults))
            XCTAssertTrue(seed.destination.rootBookmark.isEmpty)
            XCTAssertEqual(seed.destination.noteTarget, destination.noteTarget)

            // Opening the same link again replaces the Route instead of copying it.
            let again = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertEqual(again.presetID, added.presetID)
            XCTAssertEqual(
                CapturePresetStore.loadFlows(defaults: defaults).filter { $0.name == "Standup" }.count,
                1
            )

            let attached = try await RouteImporter.attachFolder(
                folder,
                presetID: added.presetID,
                defaults: defaults,
                libraryURL: libraryURL
            )
            XCTAssertFalse(attached.rootBookmark.isEmpty)
            XCTAssertEqual(attached.rootName, "Team Notes")
            XCTAssertEqual(attached.noteTarget, destination.noteTarget)
            XCTAssertEqual(attached.entryPrefix, template.entryPrefix)
            saved = try XCTUnwrap(CapturePresetStore.flow(id: added.presetID, defaults: defaults))
            XCTAssertEqual(saved.captureDestinationID, attached.id)
            XCTAssertNil(PortableRouteImportStore.pendingDestination(presetID: added.presetID, defaults: defaults))
            let library = try await CaptureLibraryStore(fileURL: libraryURL).load()
            XCTAssertEqual(library.destinations.map(\.id), [attached.id])

            // A later import of the same Route keeps the picked folder.
            let replaced = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertEqual(replaced.presetID, added.presetID)
            XCTAssertFalse(replaced.needsFolder)
            let reloaded = try await CaptureLibraryStore(fileURL: libraryURL).load()
            XCTAssertEqual(reloaded.destinations.first?.rootBookmark, attached.rootBookmark)
        }
    }

    /// #498: an imported Route keeps its emoji through add, attach folder,
    /// Replace Route and a reload of the stored Routes.
    func testImportedRouteKeepsItsEmojiThroughFolderReplaceAndReload() async throws {
        var (preset, destination, template) = configuredPreset()
        preset.symbolName = "tray"
        preset.emoji = "📥"
        let route = PortableRoute(preset: preset, destination: destination, entryTemplates: [template])
        try await withImportStorage { defaults, libraryURL, folder in
            CapturePresetStore.saveFlows(CapturePresetStore.defaultFlows, defaults: defaults)

            let added = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertEqual(CapturePresetStore.flow(id: added.presetID, defaults: defaults)?.emoji, "📥")

            _ = try await RouteImporter.attachFolder(
                folder, presetID: added.presetID, defaults: defaults, libraryURL: libraryURL
            )
            var saved = try XCTUnwrap(CapturePresetStore.flow(id: added.presetID, defaults: defaults))
            XCTAssertEqual(saved.emoji, "📥")
            XCTAssertEqual(saved.symbolName, "tray")

            let replaced = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertEqual(replaced.presetID, added.presetID)
            saved = try XCTUnwrap(CapturePresetStore.loadFlows(defaults: defaults).first { $0.id == added.presetID })
            XCTAssertEqual(saved.emoji, "📥")
            XCTAssertEqual(saved.symbolName, "tray")
        }
    }

    /// The reporter's link (#498): `route` carries `"emoji":"📥"` and
    /// `"symbolName":"tray"` together, and the originID is "example-catch-all".
    /// The issue text doesn't include the original base64url string, so this is
    /// a literal payload (not built from a preset) with exactly those three
    /// values and the same schema, decoded through the link path.
    private static let reporterPayload =
        "eyJkZXN0aW5hdGlvbiI6eyJhdHRhY2htZW50c0ZvbGRlck5hbWUiOiJhdHRhY2htZW50cyIsImVudHJ5UHJlZml4IjoiIiwiZW50cnlTdWZmaXgiOiIiLCJub3RlVGFyZ2V0Ijp7ImtpbmQiOiJuZXdOb3RlIiwicGF0aFRlbXBsYXRlIjoiSW5ib3gve3RpdGxlfS5tZCJ9LCJwbGFjZW1lbnQiOnsia2luZCI6ImFwcGVuZCJ9LCJyZXRyeVByb3RlY3Rpb25FbmFibGVkIjpmYWxzZX0sImZvbGRlckhpbnQiOiJSb3V0ZSBJbXBvcnQgUUEiLCJvcmlnaW5JRCI6ImV4YW1wbGUtY2F0Y2gtYWxsIiwicm91dGUiOnsiYXR0YWNobWVudHNGb2xkZXJOYW1lIjoiYXR0YWNobWVudHMiLCJhdWRpb0VtYmVkUGxhY2VtZW50IjoiYm90dG9tIiwiYXVkaW9GaWxlbmFtZVRlbXBsYXRlIjoiIiwiYXVkaW9TYXZlTW9kZSI6Im9mZiIsImNhcHR1cmVQcm9jZXNzaW5nRW5hYmxlZCI6ZmFsc2UsImNhcHR1cmVQcm9jZXNzaW5nU2NvcGUiOiJib3RoIiwiY2FwdHVyZVByb21wdCI6IiIsImN1c3RvbVBvc3RQcm9jZXNzaW5nSW5zdHJ1Y3Rpb24iOiIiLCJlbWJlZEF1ZGlvSW5NYXJrZG93biI6ZmFsc2UsImVtb2ppIjoi8J-TpSIsImdlbmVyYXRlSW1hZ2VBbHRUZXh0IjpmYWxzZSwiaW5jbHVkZVRyYW5zY3JpcHRJbkJvZHkiOnRydWUsIm1ldGFkYXRhU2NvcGUiOiJkb2N1bWVudCIsIm5hbWUiOiJDYXRjaC1hbGwiLCJwb3N0UHJvY2Vzc2luZ01vZGUiOiJjbGVhbiIsInNwZWFrZXJEaWFyaXphdGlvbkVuYWJsZWQiOmZhbHNlLCJzdGF0aWNGcm9udG1hdHRlciI6eyJ0eXBlIjoiaW5ib3gifSwic3ltYm9sTmFtZSI6InRyYXkiLCJ0cmFuc2NyaXB0UHJvcGVydHlOYW1lIjoiIiwidHJhbnNjcmlwdGlvbkVuYWJsZWQiOnRydWUsInlhbWxQcm9wZXJ0aWVzIjpbXX0sInNjaGVtYVZlcnNpb24iOjF9"

    func testReporterLinkKeepsEmojiAndSymbolThroughFolderBatchReplaceAndReload() async throws {
        let url = try XCTUnwrap(PortableRouteLink.importURL(payload: Self.reporterPayload))
        let route = try PortableRouteCodec.decode(try XCTUnwrap(PortableRouteLink.payload(from: url)))
        XCTAssertEqual(route.originID, "example-catch-all")
        XCTAssertEqual(route.route.emoji, "📥")
        XCTAssertEqual(route.route.symbolName, "tray")

        // A second Route in the same batch (the reporter imported eight).
        var other = route
        other.originID = "example-other"
        other.route.name = "Other"
        other.route.emoji = "🎯"

        try await withImportStorage { defaults, libraryURL, folder in
            CapturePresetStore.saveFlows(CapturePresetStore.defaultFlows, defaults: defaults)
            let first = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            let second = try await RouteImporter.add(other, defaults: defaults, libraryURL: libraryURL)
            _ = try await RouteImporter.attachFolder(folder, presetID: first.presetID, defaults: defaults, libraryURL: libraryURL)
            let again = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertEqual(again.presetID, first.presetID)

            let reloaded = CapturePresetStore.loadFlows(defaults: defaults)
            let one = try XCTUnwrap(reloaded.first { $0.id == first.presetID })
            XCTAssertEqual(one.emoji, "📥")
            XCTAssertEqual(one.symbolName, "tray")
            XCTAssertEqual(reloaded.first { $0.id == second.presetID }?.emoji, "🎯")
        }
    }

    /// The Mac sheet reads `existingPreset` to choose "Add" or "Replace" and
    /// must not change anything until the person confirms.
    func testExistingPresetIsOnlyFoundAfterAnImport() async throws {
        let (preset, destination, template) = configuredPreset()
        let route = PortableRoute(preset: preset, destination: destination, entryTemplates: [template])
        try await withImportStorage { defaults, libraryURL, _ in
            CapturePresetStore.saveFlows(CapturePresetStore.defaultFlows, defaults: defaults)
            let before = CapturePresetStore.loadFlows(defaults: defaults)
            XCTAssertNil(RouteImporter.existingPreset(for: route, defaults: defaults))
            XCTAssertEqual(CapturePresetStore.loadFlows(defaults: defaults), before, "Looking must not import")

            let added = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            XCTAssertEqual(RouteImporter.existingPreset(for: route, defaults: defaults)?.id, added.presetID)
        }
    }

    func testExistingNoteRouteNeedsTheNoteInThePickedFolder() async throws {
        var (preset, destination, _) = configuredPreset()
        destination.noteTarget = .existingNote(relativePath: "Tasks.md")
        destination.placement = .append
        preset.captureEntryTemplateID = nil
        let route = PortableRoute(preset: preset, destination: destination)
        try await withImportStorage { defaults, libraryURL, folder in
            let added = try await RouteImporter.add(route, defaults: defaults, libraryURL: libraryURL)
            do {
                _ = try await RouteImporter.attachFolder(folder, presetID: added.presetID, defaults: defaults, libraryURL: libraryURL)
                XCTFail("A folder without Tasks.md must be refused")
            } catch {
                XCTAssertEqual(error as? RouteImportError, .existingNoteMissing("Tasks.md"))
            }
            XCTAssertNotNil(PortableRouteImportStore.pendingDestination(presetID: added.presetID, defaults: defaults))
            try Data("# Tasks\n".utf8).write(to: folder.appendingPathComponent("Tasks.md"))
            let attached = try await RouteImporter.attachFolder(
                folder, presetID: added.presetID, defaults: defaults, libraryURL: libraryURL
            )
            XCTAssertEqual(attached.noteTarget, .existingNote(relativePath: "Tasks.md"))
        }
    }

    func testPendingPayloadSurvivesForTheAccessGate() throws {
        let suite = "PortableRouteTests.pending.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PortableRouteImportStore.setPendingPayload("abc", defaults: defaults)
        XCTAssertEqual(PortableRouteImportStore.pendingPayload(defaults: defaults), "abc")
        PortableRouteImportStore.setPendingPayload(nil, defaults: defaults)
        XCTAssertNil(PortableRouteImportStore.pendingPayload(defaults: defaults))
    }
}
