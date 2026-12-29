import XCTest
#if os(iOS) || os(macOS)
import FluidAudio
#endif
@testable import VoxboardShared

final class WhisperModelInfoTests: XCTestCase {

    func test_parakeetFolderNames_matchFluidAudioCacheLayout() {
        XCTAssertEqual(ModelEngine.parakeetV2.parakeetRepoFolderName, "parakeet-tdt-0.6b-v2")
        XCTAssertEqual(ModelEngine.parakeetV3.parakeetRepoFolderName, "parakeet-tdt-0.6b-v3")
        #if os(iOS) || os(macOS)
        // The folders ModelHub.download(.parakeetV2/.parakeetV3) writes to.
        XCTAssertEqual(Repo.parakeetV2.folderName, ModelEngine.parakeetV2.parakeetRepoFolderName)
        XCTAssertEqual(Repo.parakeetV3.folderName, ModelEngine.parakeetV3.parakeetRepoFolderName)
        #endif
    }

    func test_parakeetModelFileNames_useLocalCacheFolders() throws {
        let parakeetV2 = try XCTUnwrap(WhisperModelInfo.availableModels.first { $0.id == "parakeet-v2" })
        let parakeetV3 = try XCTUnwrap(WhisperModelInfo.availableModels.first { $0.id == "parakeet-v3" })

        XCTAssertEqual(parakeetV2.fileName, parakeetV2.engine.parakeetRepoFolderName)
        XCTAssertEqual(parakeetV3.fileName, parakeetV3.engine.parakeetRepoFolderName)
    }

    func test_parakeetCompleteness_requiresVocabularyFile() {
        XCTAssertEqual(ModelEngine.parakeetVocabularyFile, "parakeet_vocab.json")
    }

    func test_allLocalModelsRequireExplicitDownload() {
        XCTAssertTrue(WhisperModelInfo.availableModels.allSatisfy { !$0.isBundled })
    }

    func test_whisperExternalInstallationRequiresTrustedByteCount() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("renamed-existing-model.bin")
        let model = testWhisperModel(expectedBytes: 4)

        try Data([0, 1, 2, 3]).write(to: file)
        XCTAssertTrue(model.isValidInstallation(at: file))

        try Data([0, 1, 2]).write(to: file)
        XCTAssertFalse(model.isValidInstallation(at: file))
        XCTAssertFalse(model.isValidInstallation(at: directory))
    }

    func test_parakeetExternalInstallationRequiresEveryTrustedArtifact() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try XCTUnwrap(
            WhisperModelInfo.availableModels.first { $0.id == "parakeet-v3" }
        )
        let expectedArtifacts = try XCTUnwrap(model.engine.parakeetExpectedArtifactSizes)

        let currentJoint = try XCTUnwrap(model.engine.parakeetJointArtifactAlternatives.first)

        for (relativePath, expectedByteCount) in expectedArtifacts.merging(currentJoint, uniquingKeysWith: { current, _ in current }) {
            try createFixtureArtifact(
                at: directory.appendingPathComponent(relativePath),
                relativePath: relativePath,
                byteCount: expectedByteCount
            )
        }

        XCTAssertTrue(model.isValidInstallation(at: directory))
        try FileManager.default.removeItem(
            at: directory.appendingPathComponent(ModelEngine.parakeetVocabularyFile)
        )
        XCTAssertFalse(model.isValidInstallation(at: directory))
    }

    /// An install made with FluidAudio 0.13.4 has the legacy JointDecision and
    /// must keep counting as downloaded; a missing joint model must not.
    func test_parakeetV3AcceptsLegacyOrCurrentJointModel() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try XCTUnwrap(
            WhisperModelInfo.availableModels.first { $0.id == "parakeet-v3" }
        )
        let joints = model.engine.parakeetJointArtifactAlternatives
        XCTAssertEqual(joints.count, 2)
        for (relativePath, expectedByteCount) in try XCTUnwrap(model.engine.parakeetExpectedArtifactSizes) {
            try createFixtureArtifact(
                at: directory.appendingPathComponent(relativePath),
                relativePath: relativePath,
                byteCount: expectedByteCount
            )
        }
        XCTAssertFalse(model.isValidInstallation(at: directory), "no joint model")

        func install(_ joint: [String: Int64]) throws {
            for (relativePath, byteCount) in joint {
                try createFixtureArtifact(
                    at: directory.appendingPathComponent(relativePath),
                    relativePath: relativePath,
                    byteCount: byteCount
                )
            }
        }
        func remove(_ joint: [String: Int64]) throws {
            for relativePath in joint.keys {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(relativePath))
            }
        }

        try install(joints[1])
        XCTAssertTrue(model.isValidInstallation(at: directory), "legacy JointDecision")
        try remove(joints[1])
        try install(joints[0])
        XCTAssertTrue(model.isValidInstallation(at: directory), "JointDecisionv3")
        // A truncated joint file is invalid.
        try Data([0]).write(to: directory.appendingPathComponent("JointDecisionv3.mlmodelc/weights/weight.bin"))
        XCTAssertFalse(model.isValidInstallation(at: directory))
    }

    #if os(macOS)
    @MainActor
    func test_useExistingModelPersistsSelectionAcrossManagers() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try XCTUnwrap(
            WhisperModelInfo.availableModels.first { $0.id == "ggml-tiny" }
        )
        let file = directory.appendingPathComponent("existing-tiny.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(try XCTUnwrap(model.downloadSizeBytes)))
        XCTAssertFalse(model.isValidInstallation(at: file))
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: try XCTUnwrap(model.trustedFileHeader))
        try handle.close()
        XCTAssertTrue(model.isValidInstallation(at: file))

        let suiteName = "WhisperModelInfoTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = ModelManager(defaults: defaults)
        XCTAssertTrue(manager.useExistingModel(model, at: file))
        XCTAssertEqual(manager.selectedModelId, model.id)
        XCTAssertEqual(manager.installationSource(for: model), .external)

        let relaunchedManager = ModelManager(defaults: defaults)
        XCTAssertEqual(relaunchedManager.selectedModelId, model.id)
        XCTAssertTrue(relaunchedManager.isModelDownloaded(model))
        XCTAssertEqual(relaunchedManager.installationSource(for: model), .external)
    }

    /// The save and reload half of the test above. An ordinary bookmark needs no
    /// login session, so this one also runs on the Mac mini's CI runner.
    @MainActor
    func test_existingModelSelectionSurvivesRelaunchWithoutSecurityScope() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try XCTUnwrap(
            WhisperModelInfo.availableModels.first { $0.id == "ggml-tiny" }
        )
        let file = directory.appendingPathComponent("existing-tiny.bin")
        XCTAssertTrue(FileManager.default.createFile(
            atPath: file.path,
            contents: try XCTUnwrap(model.trustedFileHeader)
        ))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(try XCTUnwrap(model.downloadSizeBytes)))
        try handle.close()

        let suiteName = "WhisperModelInfoTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        ExternalModelBookmarkStore.save(
            bookmarkData: try file.bookmarkData(),
            for: model.id,
            defaults: defaults
        )
        ModelManager(defaults: defaults).selectModel(model)

        let relaunchedManager = ModelManager(defaults: defaults)
        XCTAssertEqual(relaunchedManager.selectedModelId, model.id)
        XCTAssertTrue(relaunchedManager.isModelDownloaded(model))
        XCTAssertEqual(relaunchedManager.installationSource(for: model), .external)
        XCTAssertEqual(
            model.installedModelAccess(defaults: defaults)?.url.resolvingSymlinksInPath(),
            file.resolvingSymlinksInPath()
        )
    }

    func test_externalInstallationTakesPrecedenceThenFallsBackToAppCopy() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let appModelsDirectory = directory.appendingPathComponent("app-models", isDirectory: true)
        let externalFile = directory.appendingPathComponent("external-model.bin")
        try FileManager.default.createDirectory(
            at: appModelsDirectory,
            withIntermediateDirectories: true
        )
        let model = testWhisperModel(expectedBytes: 4)
        try Data([0, 1, 2, 3]).write(
            to: appModelsDirectory.appendingPathComponent(model.fileName)
        )
        try Data([3, 2, 1, 0]).write(to: externalFile)

        let suiteName = "WhisperModelInfoTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let bookmark = try externalFile.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        ExternalModelBookmarkStore.save(
            bookmarkData: bookmark,
            for: model.id,
            defaults: defaults
        )

        var access = try XCTUnwrap(model.installedModelAccess(
            defaults: defaults,
            modelsDirectory: appModelsDirectory
        ))
        XCTAssertEqual(access.source, .external)
        XCTAssertEqual(access.url.standardizedFileURL, externalFile.standardizedFileURL)

        ExternalModelBookmarkStore.removeBookmark(for: model.id, defaults: defaults)
        access = try XCTUnwrap(model.installedModelAccess(
            defaults: defaults,
            modelsDirectory: appModelsDirectory
        ))
        XCTAssertEqual(access.source, .appManaged)
        XCTAssertEqual(
            access.url.standardizedFileURL,
            appModelsDirectory.appendingPathComponent(model.fileName).standardizedFileURL
        )
    }

    @MainActor
    func test_externalBookmarkIsResolvedAndDeleteOnlyForgetsReference() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("shared-model.bin")
        try Data([0, 1, 2, 3]).write(to: file)

        let suiteName = "WhisperModelInfoTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = testWhisperModel(expectedBytes: 4)
        let bookmark = try file.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        ExternalModelBookmarkStore.save(
            bookmarkData: bookmark,
            for: model.id,
            defaults: defaults
        )

        let manager = ModelManager(defaults: defaults)
        XCTAssertTrue(manager.isModelDownloaded(model))
        XCTAssertEqual(manager.installationSource(for: model), .external)

        XCTAssertTrue(manager.deleteModel(model))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(manager.hasExternalModelReference(model))
        XCTAssertFalse(manager.isModelDownloaded(model))
    }
    #endif

    private func testWhisperModel(expectedBytes: Int64) -> WhisperModelInfo {
        WhisperModelInfo(
            id: "test-whisper-\(UUID().uuidString)",
            name: "Test Whisper",
            fileName: "missing-app-managed-model.bin",
            sizeLabel: "4 bytes",
            downloadSizeBytes: expectedBytes,
            downloadURL: URL(string: "https://example.com/model.bin")!,
            isBundled: false
        )
    }

    private func createFixtureArtifact(
        at url: URL,
        relativePath: String,
        byteCount: Int64
    ) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if URL(fileURLWithPath: relativePath).pathExtension.lowercased() == "json" {
            let json = relativePath.hasSuffix(ModelEngine.parakeetVocabularyFile)
                ? "{\"0\":\"fixture\"}"
                : "[{\"fixture\":true}]"
            var data = Data(json.utf8)
            data.append(Data(repeating: 0x20, count: Int(byteCount) - data.count))
            try data.write(to: url)
            return
        }

        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(byteCount))
        try handle.close()
    }

    private func temporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("whisper-model-info-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
