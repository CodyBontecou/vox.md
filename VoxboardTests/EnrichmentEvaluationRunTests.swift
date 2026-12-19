import FoundationModels
import VoxboardShared
import XCTest
@testable import Voxboard

/// Baseline runner for the enrichment step (title, tags, category, cleaned text).
///
/// Skipped unless `VOX_ENRICHMENT_EVAL=1`, because it calls the real on-device model and
/// takes minutes. Run it with:
///
///     TEST_RUNNER_VOX_ENRICHMENT_EVAL=1 xcodebuild test -scheme Voxboard \
///       -only-testing:VoxboardTests/EnrichmentEvaluationRunTests -destination …
///
/// It runs every case in `evaluations/local-intelligence/v1/enrichment-corpus.json` twice
/// through `TranscriptEnricher`: `native` (the `@Generable` path in `FoundationModelsBackend`)
/// and `prompt` (native path disabled, so the JSON-prompt fallback runs). Reports are written
/// to `.perf/enrichment-eval/` (git-ignored), or `VOX_ENRICHMENT_EVAL_OUTPUT` when set.
@available(iOS 26, macOS 26, *)
final class EnrichmentEvaluationRunTests: XCTestCase {
    private struct Report: Codable {
        let corpusID: String
        let mode: String
        let systemVersion: String
        let aggregate: EnrichmentAggregate
        let cases: [EnrichmentCaseScore]
    }

    func test_nativeGuidedGenerationBaseline() async throws {
        try await run(mode: "native")
    }

    func test_promptFallbackBaseline() async throws {
        try await run(mode: "prompt")
    }

    private func run(mode: String) async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["VOX_ENRICHMENT_EVAL"] == "1", "set TEST_RUNNER_VOX_ENRICHMENT_EVAL=1 to run the model evaluation")
        try XCTSkipUnless(SystemLanguageModel.default.isAvailable, "Apple Intelligence model unavailable")

        var root = URL(fileURLWithPath: #filePath)
        root.deleteLastPathComponent(); root.deleteLastPathComponent()
        let corpus = try JSONDecoder().decode(EnrichmentEvaluationCorpus.self, from: Data(contentsOf:
            root.appendingPathComponent("evaluations/local-intelligence/v1/enrichment-corpus.json")))

        let recorder = RecordingBackend(base: FoundationModelsBackend(), nativeEnabled: mode == "native")
        let enricher = TranscriptEnricher(backend: recorder)
        var scores: [EnrichmentCaseScore] = []
        for test in corpus.cases {
            let started = Date()
            recorder.reset()
            do {
                let result = try await enricher.enrich(rawText: test.source)
                // A native-mode row is only valid when the guided path produced it.
                // Short captures skip the model by design, so there is no native call to check.
                let skippedShort = TranscriptEnricher.isShortCapture(
                    test.source.trimmingCharacters(in: .whitespacesAndNewlines))
                let fellBack = mode == "native" && !skippedShort && !recorder.nativeSucceeded(for: test.source)
                scores.append(EnrichmentEvaluation.score(
                    test, mode: mode, promptExamples: corpus.promptExamples, title: result.title, tags: result.tags,
                    category: result.category, cleanedText: result.cleanedText,
                    elapsedSeconds: Date().timeIntervalSince(started),
                    error: fellBack ? "native path did not produce the result (fell back to prompt)" : nil,
                    modelCleanedText: recorder.modelCleanedText))
            } catch {
                scores.append(EnrichmentEvaluation.score(
                    test, mode: mode, promptExamples: corpus.promptExamples, title: "", tags: [], category: "",
                    cleanedText: "", elapsedSeconds: Date().timeIntervalSince(started), error: "\(error)"))
            }
        }

        let report = Report(corpusID: corpus.corpusID, mode: mode,
                            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                            aggregate: EnrichmentEvaluation.aggregate(mode: mode, scores: scores), cases: scores)
        let output = env["VOX_ENRICHMENT_EVAL_OUTPUT"].map { URL(fileURLWithPath: $0) }
            ?? root.appendingPathComponent(".perf/enrichment-eval")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: output.appendingPathComponent("\(mode).json"), options: .atomic)

        let a = report.aggregate
        print("ENRICHMENT-EVAL \(mode): cases=\(a.cases) failures=\(a.failures) leakageRate=\(a.leakageRate as Any) "
              + "shortInventedTitleRate=\(a.shortInventedTitleRate as Any) categoryAccuracy=\(a.categoryAccuracy as Any) "
              + "fidelityPassRate=\(a.fidelityPassRate as Any) medianLatency=\(a.medianLatencySeconds as Any) p95Latency=\(a.p95LatencySeconds as Any)")
        for s in scores {
            print("ENRICHMENT-EVAL \(mode) \(s.id): title=\(s.title) tags=\(s.tags) category=\(s.category) "
                  + "leaked=\(s.leakedExamples as Any) invented=\(s.inventedTitleWords as Any) error=\(s.error as Any)")
        }
        XCTAssertEqual(scores.count, corpus.cases.count)
    }
}

/// Forwards to the real backend; in `prompt` mode hides the native path so the fallback runs.
@available(iOS 26, macOS 26, *)
private final class RecordingBackend: LLMBackend, @unchecked Sendable {
    private let base: FoundationModelsBackend
    private let nativeEnabled: Bool
    private let lock = NSLock()
    private var nativeSucceededSources: Set<String> = []

    init(base: FoundationModelsBackend, nativeEnabled: Bool) {
        self.base = base
        self.nativeEnabled = nativeEnabled
    }

    /// The model's own cleaned text for the current case, before source-structure guarding.
    private(set) var modelCleanedText: String?

    func reset() {
        lock.lock(); modelCleanedText = nil; lock.unlock()
    }

    func nativeSucceeded(for source: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return nativeSucceededSources.contains(source.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func complete(prompt: String) async throws -> String {
        let response = try await base.complete(prompt: prompt)
        if let open = response.firstIndex(of: "{"), let close = response.lastIndex(of: "}"), open < close,
           let data = String(response[open...close]).data(using: .utf8),
           let decoded = try? JSONDecoder().decode(CleanedOnly.self, from: data) {
            lock.lock(); modelCleanedText = decoded.cleanedText; lock.unlock()
        }
        return response
    }

    private struct CleanedOnly: Decodable { let cleanedText: String }

    func enrichNative(rawText: String) async throws -> TranscriptEnrichment? {
        try await enrichNative(rawText: rawText, profile: nil)
    }

    func enrichNative(rawText: String, profile: CapturePresetProfile?) async throws -> TranscriptEnrichment? {
        guard nativeEnabled else { return nil }
        let result = try await base.enrichNative(rawText: rawText, profile: profile)
        if result != nil {
            lock.lock(); nativeSucceededSources.insert(rawText); modelCleanedText = result?.cleanedText; lock.unlock()
        }
        return result
    }
}
