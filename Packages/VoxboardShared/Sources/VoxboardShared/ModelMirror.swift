import CryptoKit
import Foundation

struct ModelMirrorFile: Equatable, Sendable {
    let path: String
    let byteCount: Int64
    let sha256: String

    init(_ path: String, _ byteCount: Int64, _ sha256: String) {
        self.path = path
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

/// Our own copy of the model files, used only when Hugging Face can't be
/// reached (it is blocked in mainland China, for example).
struct ModelMirrorRepository: Sendable {
    static let baseURL = URL(string: "https://vox-models.isolated.tech")!

    let directory: String
    let files: [ModelMirrorFile]

    func url(for file: ModelMirrorFile, baseURL: URL = Self.baseURL) -> URL {
        baseURL.appendingPathComponent(directory).appendingPathComponent(file.path)
    }

    func file(_ path: String) -> ModelMirrorFile? {
        files.first { $0.path == path }
    }
}

enum ModelDownloadNetwork {
    /// Longest wait without a single byte before a transfer counts as failed.
    static let idleTimeout: TimeInterval = 30
    static let probeTimeout: TimeInterval = 15

    /// True when the host itself couldn't be reached. An offline device is
    /// excluded, because the second host would fail the same way, and so is any
    /// HTTP answer, because then the host was reached.
    static func isHostUnreachable(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSURLErrorDomain {
            switch URLError.Code(rawValue: error.code) {
            case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
                 .dnsLookupFailed, .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid:
                return true
            default:
                return false
            }
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error {
            return isHostUnreachable(underlying)
        }
        return false
    }

    /// A small request to Hugging Face. FluidAudio lists files with a 30-minute
    /// timeout, so a blocked network has to be noticed before it starts.
    static func isHuggingFaceUnreachable(
        configuration: URLSessionConfiguration = .ephemeral
    ) async throws -> Bool {
        var request = URLRequest(
            url: URL(string: "https://huggingface.co/api/models/ggerganov/whisper.cpp/revision/main")!,
            timeoutInterval: probeTimeout
        )
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            _ = try await session.data(for: request)
            return false
        } catch {
            try Task.checkCancellation()
            return isHostUnreachable(error)
        }
    }

    static func failureMessage(modelName: String, error: Error) -> String {
        if isHostUnreachable(error) {
            return String(
                localized: "Could not download \(modelName). The model server can’t be reached from this network. Try again, or use another network.",
                bundle: .main
            )
        }
        return String(
            localized: "Could not download \(modelName). \(error.localizedDescription)",
            bundle: .main
        )
    }
}

enum ModelFileIntegrity {
    /// Streams the file, so a 1.6 GB model isn't loaded into memory. Call it off
    /// the main actor.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {
            try Task.checkCancellation()
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func matches(_ file: ModelMirrorFile, at url: URL) async throws -> Bool {
        let task = Task.detached(priority: .userInitiated) { () throws -> Bool in
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
            guard size?.int64Value == file.byteCount else { return false }
            return try sha256(of: url) == file.sha256
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

enum ModelMirrorDownloader {
    /// Downloads one pinned file to `stagingURL` and checks it. Nothing that
    /// fails the check is left behind.
    static func download(
        _ file: ModelMirrorFile,
        from repository: ModelMirrorRepository,
        to stagingURL: URL,
        baseURL: URL = ModelMirrorRepository.baseURL,
        configuration: URLSessionConfiguration = .default,
        onProgress: @escaping @Sendable (_ received: Int64, _ expected: Int64) -> Void = { _, _ in }
    ) async throws -> WhisperModelDownloadResult {
        var request = URLRequest(
            url: repository.url(for: file, baseURL: baseURL),
            timeoutInterval: ModelDownloadNetwork.idleTimeout
        )
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let result = try await WhisperModelDownloadTransport.download(
            request: request,
            stagingURL: stagingURL,
            configuration: configuration,
            onProgress: onProgress
        )
        do {
            _ = try WhisperModelDownloadValidator.validate(
                response: result.response,
                fileURL: result.fileURL,
                expectedByteCount: file.byteCount
            )
            guard try await ModelFileIntegrity.matches(file, at: result.fileURL) else {
                throw WhisperModelDownloadValidationError.contentMismatch
            }
        } catch {
            try? FileManager.default.removeItem(at: result.fileURL)
            throw error
        }
        return result
    }

    /// Downloads a single-file model from Hugging Face, or from our copy when
    /// Hugging Face can't be reached. A pinned file is checked by SHA-256
    /// whichever host it came from.
    static func downloadPreferringHuggingFace(
        from sourceURL: URL,
        pinnedFile: ModelMirrorFile?,
        in repository: ModelMirrorRepository,
        to stagingURL: URL,
        configuration: URLSessionConfiguration = .default,
        onProgress: @escaping @Sendable (_ received: Int64, _ expected: Int64) -> Void
    ) async throws -> WhisperModelDownloadResult {
        var request = URLRequest(
            url: sourceURL,
            timeoutInterval: ModelDownloadNetwork.idleTimeout
        )
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let result: WhisperModelDownloadResult
        do {
            result = try await WhisperModelDownloadTransport.download(
                request: request,
                stagingURL: stagingURL,
                configuration: configuration,
                onProgress: onProgress
            )
        } catch {
            guard let pinnedFile, ModelDownloadNetwork.isHostUnreachable(error) else { throw error }
            return try await download(
                pinnedFile,
                from: repository,
                to: stagingURL,
                configuration: configuration,
                onProgress: onProgress
            )
        }
        if let pinnedFile {
            _ = try WhisperModelDownloadValidator.validate(
                response: result.response,
                fileURL: result.fileURL,
                expectedByteCount: pinnedFile.byteCount
            )
            guard try await ModelFileIntegrity.matches(pinnedFile, at: result.fileURL) else {
                throw WhisperModelDownloadValidationError.contentMismatch
            }
        }
        return result
    }

    /// Installs every file of a multi-file model. Files that already match are
    /// kept, so a retry continues where the last one stopped.
    static func install(
        _ repository: ModelMirrorRepository,
        into destination: URL,
        stagingDirectory: URL,
        baseURL: URL = ModelMirrorRepository.baseURL,
        configuration: URLSessionConfiguration = .default,
        onFileCompleted: @escaping @Sendable (_ completed: Int, _ total: Int) -> Void
    ) async throws {
        let fileManager = FileManager.default
        let total = repository.files.count
        onFileCompleted(0, total)
        for (index, file) in repository.files.enumerated() {
            try Task.checkCancellation()
            let target = destination.appendingPathComponent(file.path)
            var isInstalled = false
            if fileManager.fileExists(atPath: target.path) {
                isInstalled = try await ModelFileIntegrity.matches(file, at: target)
            }
            if !isInstalled {
                let staging = stagingDirectory.appendingPathComponent("\(UUID().uuidString).partial")
                defer { try? fileManager.removeItem(at: staging) }
                _ = try await download(
                    file, from: repository, to: staging,
                    baseURL: baseURL, configuration: configuration
                )
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if fileManager.fileExists(atPath: target.path) {
                    try fileManager.removeItem(at: target)
                }
                do {
                    try fileManager.moveItem(at: staging, to: target)
                } catch {
                    // The move can report an error after the file is in place.
                    // Accept it only if what is there is the pinned file.
                    guard (try? await ModelFileIntegrity.matches(file, at: target)) == true else {
                        throw error
                    }
                }
            }
            onFileCompleted(index + 1, total)
        }
    }
}
