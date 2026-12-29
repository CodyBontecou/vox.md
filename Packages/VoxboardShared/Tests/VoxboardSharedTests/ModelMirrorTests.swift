import CryptoKit
import Foundation
import XCTest
@testable import VoxboardShared

final class ModelMirrorTests: XCTestCase {
    private let base = URL(string: "https://mirror.test")!

    func testCatalogPinsEveryWhisperModelAtItsExpectedSize() throws {
        let whisper = WhisperModelInfo.availableModels.filter { !$0.engine.isParakeet }
        XCTAssertFalse(whisper.isEmpty)
        for model in whisper {
            let file = try XCTUnwrap(ModelMirrorRepository.whisper.file(model.fileName), model.id)
            XCTAssertEqual(file.byteCount, model.downloadSizeBytes, model.id)
        }
    }

    func testCatalogCoversTheFilesParakeetNeeds() throws {
        for (engine, repository) in [
            (ModelEngine.parakeetV2, ModelMirrorRepository.parakeetV2),
            (.parakeetV3, .parakeetV3),
        ] {
            let sizes = Dictionary(uniqueKeysWithValues: repository.files.map { ($0.path, $0.byteCount) })
            for (path, size) in try XCTUnwrap(engine.parakeetExpectedArtifactSizes) {
                XCTAssertEqual(sizes[path], size, path)
            }
            if let joint = engine.parakeetJointArtifactAlternatives.first {
                for (path, size) in joint { XCTAssertEqual(sizes[path], size, path) }
            }
        }
    }

    func testCatalogHashesAndPathsAreWellFormed() {
        let repositories: [ModelMirrorRepository] = [.whisper, .parakeetV2, .parakeetV3, .voiceActivity]
        for file in repositories.flatMap(\.files) {
            XCTAssertNotNil(file.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression), file.path)
            XCTAssertFalse(file.path.contains("..") || file.path.hasPrefix("/"), file.path)
            XCTAssertGreaterThan(file.byteCount, 0)
        }
    }

    func testOnlyUnreachableHostsFallBack() {
        for code in [URLError.timedOut, .cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .secureConnectionFailed] {
            XCTAssertTrue(ModelDownloadNetwork.isHostUnreachable(URLError(code)), "\(code)")
        }
        XCTAssertFalse(ModelDownloadNetwork.isHostUnreachable(URLError(.notConnectedToInternet)))
        XCTAssertFalse(ModelDownloadNetwork.isHostUnreachable(CancellationError()))
        XCTAssertFalse(ModelDownloadNetwork.isHostUnreachable(WhisperModelDownloadValidationError.httpStatus(503)))
        XCTAssertFalse(ModelDownloadNetwork.isHostUnreachable(WhisperModelDownloadValidationError.contentMismatch))
        let wrapped = NSError(domain: "x", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.timedOut)])
        XCTAssertTrue(ModelDownloadNetwork.isHostUnreachable(wrapped))
    }

    func testProbeTellsABlockedHostFromAnHTTPError() async throws {
        let blocked = try await ModelDownloadNetwork.isHuggingFaceUnreachable(configuration: stub { _ in .failure(URLError(.timedOut)) })
        XCTAssertTrue(blocked)
        let busy = try await ModelDownloadNetwork.isHuggingFaceUnreachable(configuration: stub { _ in .success((503, Data())) })
        XCTAssertFalse(busy)
    }

    func testInstallWritesVerifiedFilesAndSkipsTheOnesAlreadyThere() async throws {
        let folder = try temporaryFolder()
        let repository = ModelMirrorRepository(directory: "m/rev", files: [file("a.json", "alpha"), file("w/weight.bin", "beta")])
        try Data("alpha".utf8).write(to: folder.appendingPathComponent("a.json"))
        let requested = Requests()
        try await ModelMirrorDownloader.install(
            repository, into: folder, stagingDirectory: folder.appendingPathComponent(".downloads"), baseURL: base,
            configuration: stub { url in requested.add(url.path); return .success((200, Data("beta".utf8))) }
        ) { _, _ in }
        XCTAssertEqual(requested.all, ["/m/rev/w/weight.bin"])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("w/weight.bin")), Data("beta".utf8))
    }

    func testAChangedFileOfTheSameSizeIsRejectedAndNotInstalled() async throws {
        let folder = try temporaryFolder()
        let repository = ModelMirrorRepository(directory: "m/rev", files: [file("weight.bin", "beta")])
        do {
            try await ModelMirrorDownloader.install(
                repository, into: folder, stagingDirectory: folder.appendingPathComponent(".downloads"), baseURL: base,
                configuration: stub { _ in .success((200, Data("evil".utf8))) }
            ) { _, _ in }
            XCTFail("Expected the SHA-256 check to reject the file")
        } catch {
            XCTAssertEqual(error as? WhisperModelDownloadValidationError, .contentMismatch)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("weight.bin").path))
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(".downloads").path)) ?? []
        XCTAssertEqual(staged, [])
    }

    func testWhisperUsesOurCopyOnlyWhenHuggingFaceIsUnreachable() async throws {
        let source = URL(string: "https://huggingface.co/x/ggml-test.bin")!
        let pinned = file("ggml-test.bin", "model")
        let repository = ModelMirrorRepository(directory: "whisper/rev", files: [pinned])
        func run(_ huggingFace: Result<(Int, Data), URLError>) async throws -> [String] {
            let hosts = Requests()
            let staging = try temporaryFolder().appendingPathComponent("x.partial")
            do {
                let result = try await ModelMirrorDownloader.downloadPreferringHuggingFace(
                    from: source, pinnedFile: pinned, in: repository, to: staging,
                    configuration: stub { url in
                        hosts.add(url.host() ?? "")
                        return url.host() == "huggingface.co" ? huggingFace : .success((200, Data("model".utf8)))
                    }
                ) { _, _ in }
                XCTAssertEqual(try Data(contentsOf: result.fileURL), Data("model".utf8))
            } catch { hosts.add("failed") }
            return hosts.all
        }
        let working = try await run(.success((200, Data("model".utf8))))
        XCTAssertEqual(working, ["huggingface.co"])
        let blocked = try await run(.failure(URLError(.timedOut)))
        XCTAssertEqual(blocked, ["huggingface.co", "vox-models.isolated.tech"])
        let offline = try await run(.failure(URLError(.notConnectedToInternet)))
        XCTAssertEqual(offline, ["huggingface.co", "failed"])
        let serverError = try await run(.success((503, Data())))
        XCTAssertEqual(serverError, ["huggingface.co", "failed"])
        let changed = try await run(.success((200, Data("other".utf8))))
        XCTAssertEqual(changed, ["huggingface.co", "failed"])
    }

    /// Downloads the smallest hosted model from the real server. Run with
    /// VOX_LIVE_MODEL_MIRROR=1.
    func testLiveMirrorServesTheVoicePauseModel() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["VOX_LIVE_MODEL_MIRROR"] == "1")
        let folder = try temporaryFolder()
        try await ModelMirrorDownloader.install(
            .voiceActivity,
            into: folder.appendingPathComponent(VoiceActivityModelAsset.repositoryFolderName),
            stagingDirectory: folder.appendingPathComponent(".downloads")
        ) { _, _ in }
        XCTAssertTrue(VoiceActivityModelAsset.isInstalled(in: folder))
    }

    // MARK: - Helpers

    private func file(_ path: String, _ contents: String) -> ModelMirrorFile {
        let data = Data(contents.utf8)
        return ModelMirrorFile(path, Int64(data.count), SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func stub(_ answer: @escaping MirrorStubProtocol.Answer) -> URLSessionConfiguration {
        MirrorStubProtocol.set(answer)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MirrorStubProtocol.self]
        return configuration
    }
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    var all: [String] { lock.withLock { paths } }
    func add(_ path: String) { lock.withLock { paths.append(path) } }
}

private final class MirrorStubProtocol: URLProtocol, @unchecked Sendable {
    typealias Answer = @Sendable (URL) -> Result<(Int, Data), URLError>
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answer: Answer?

    static func set(_ new: @escaping Answer) { lock.withLock { answer = new } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let answer = Self.lock.withLock({ Self.answer }) else { return }
        switch answer(url) {
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .success(let (status, body)):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Length": String(body.count)])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
