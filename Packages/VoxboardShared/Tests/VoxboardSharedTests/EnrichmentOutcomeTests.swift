import Foundation
import Testing
import VoxboardCaptureCore
@testable import VoxboardShared

private struct FakeBackend: LLMBackend {
    enum Behavior: Sendable {
        case succeed
        case fail(LLMBackendFailure)
        case hang
    }

    let behavior: Behavior

    func complete(prompt: String) async throws -> String { "{}" }

    func enrichNative(rawText: String) async throws -> TranscriptEnrichment? {
        switch behavior {
        case .succeed:
            return TranscriptEnrichment(title: "T", tags: ["a"], category: "note", cleanedText: "Cleaned.")
        case .fail(let failure):
            throw failure
        case .hang:
            while !Task.isCancelled { try await Task.sleep(nanoseconds: 20_000_000) }
            throw CancellationError()
        }
    }
}

@Suite("Enrichment outcomes")
struct EnrichmentOutcomeTests {
    private func run(
        _ behavior: FakeBackend.Behavior,
        text: String = "this is a raw voice transcript about the plan",
        timeout: TimeInterval = 30
    ) async -> (EnrichmentOutcome, Transcript) {
        let enricher = TranscriptEnricher(backend: FakeBackend(behavior: behavior))
        let store = TranscriptStore(fileURL: nil)
        let original = Transcript(text: text, duration: 3, modelUsed: "tiny", language: "en")
        store.add(original)
        let outcome = await enricher.enrichAndUpdate(transcript: original, into: store, timeout: timeout)
        return (outcome, store.transcripts[0])
    }

    @Test("Applied outcome is returned and stored with the enriched fields")
    func applied() async {
        let (outcome, stored) = await run(.succeed)
        #expect(outcome == .applied)
        #expect(stored.enrichmentOutcome == .applied)
        #expect(stored.cleanedText == "Cleaned.")
        #expect(stored.enrichmentOutcome?.displayText == nil)
    }

    @Test("Each backend failure is recorded as a skip reason; the raw text is kept")
    func skipped() async {
        let cases: [(LLMBackendFailure, EnrichmentSkipReason)] = [
            (.unavailable, .unavailable),
            (.unsupportedLanguage, .unsupportedLanguage),
            (.inputTooLarge, .inputTooLarge),
            (.refusal, .refusal),
            (.busy, .busy),
            (.failed, .failed),
        ]
        for (failure, reason) in cases {
            let (outcome, stored) = await run(.fail(failure))
            #expect(outcome == .skipped(reason))
            #expect(stored.enrichmentOutcome == .skipped(reason))
            #expect(stored.text == "this is a raw voice transcript about the plan")
            #expect(stored.cleanedText == nil)
            #expect(stored.enrichmentOutcome?.displayText?.isEmpty == false)
        }
    }

    @Test("A short capture skips the model: no title or category, cleanup kept, not a failure")
    func shortCapture() async {
        let (outcome, stored) = await run(.fail(.unavailable), text: "buy milk")
        #expect(outcome == .applied)
        #expect(stored.title == nil)
        #expect(stored.category == nil)
        #expect(stored.cleanedText == "buy milk")
        #expect(stored.text == "buy milk")
    }

    @Test("Unavailable shows the short saved-without-processing reason")
    func unavailableText() {
        #expect(EnrichmentOutcome.skipped(.unavailable).displayText
            == "Apple Intelligence unavailable — saved without processing")
    }

    @Test("Empty input is skipped")
    func emptyInput() async {
        let (outcome, stored) = await run(.succeed, text: "   ")
        #expect(outcome == .skipped(.emptyInput))
        #expect(stored.enrichmentOutcome == .skipped(.emptyInput))
    }

    @Test("A stalled model records timedOut without blocking")
    func timedOut() async {
        let started = Date()
        let (outcome, stored) = await run(.hang, timeout: 0.2)
        #expect(outcome == .timedOut)
        #expect(stored.enrichmentOutcome == .timedOut)
        #expect(stored.cleanedText == nil)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test("A failed pass keeps edits made to the record while it ran")
    func failedPassKeepsConcurrentEdits() async {
        let enricher = TranscriptEnricher(backend: FakeBackend(behavior: .fail(.unavailable)))
        let store = TranscriptStore(fileURL: nil)
        let original = Transcript(text: "this is a raw voice transcript about the plan", duration: 1, modelUsed: "m", language: "en")
        store.add(original)
        store.update(original.withEdits(text: "edited", title: "My title", tags: nil, category: nil, cleanedText: nil))
        let outcome = await enricher.enrichAndUpdate(transcript: original, into: store, timeout: 5)
        #expect(outcome == .skipped(.unavailable))
        #expect(store.transcripts[0].text == "edited")
        #expect(store.transcripts[0].title == "My title")
        #expect(store.transcripts[0].enrichmentOutcome == .skipped(.unavailable))
    }

    @Test("Outcome survives Codable and old records decode without it")
    func codable() throws {
        let t = Transcript(text: "x", duration: 1, modelUsed: "m", language: "en")
            .withEnrichmentOutcome(.skipped(.busy))
        let data = try JSONEncoder().encode(t)
        #expect(try JSONDecoder().decode(Transcript.self, from: data).enrichmentOutcome == .skipped(.busy))

        let legacy = Transcript(text: "x", duration: 1, modelUsed: "m", language: "en")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as! [String: Any]
        json.removeValue(forKey: "enrichmentOutcome")
        let old = try JSONDecoder().decode(Transcript.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.enrichmentOutcome == nil)
    }

    @Test("Capture request processor records the outcome on the request")
    func requestOutcome() async {
        let profile = CapturePresetProfile(
            id: "t", name: "T", symbolName: "note.text",
            postProcessingMode: .clean, captureProcessingEnabled: true
        )
        func process(_ behavior: FakeBackend.Behavior, timeout: TimeInterval) async -> CaptureRequest {
            let processor = CapturePresetRequestProcessor(
                textProcessor: EnrichedCapturePresetTextProcessor(
                    enricher: TranscriptEnricher(backend: FakeBackend(behavior: behavior)),
                    timeout: timeout
                )
            )
            let request = CaptureRequest(
                source: .app, destinationID: UUID(), payloads: [.text("this is a longer spoken note about the plan")],
                voxProfile: profile, voxProcessingState: .pending
            )
            return await processor.process(request)
        }
        #expect(await process(.succeed, timeout: 30).voxEnrichmentOutcome == .applied)
        #expect(await process(.fail(.unavailable), timeout: 30).voxEnrichmentOutcome == .skipped(.unavailable))
        let timedOut = await process(.hang, timeout: 0.2)
        #expect(timedOut.voxEnrichmentOutcome == .timedOut)
        #expect(timedOut.voxProcessingState == .applied)
        guard case .text(let text) = timedOut.payloads[0] else {
            Issue.record("expected text")
            return
        }
        #expect(text == "this is a longer spoken note about the plan")
    }
}
