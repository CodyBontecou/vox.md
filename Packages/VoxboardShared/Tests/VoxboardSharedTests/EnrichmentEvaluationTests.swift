import XCTest
@testable import VoxboardShared

final class EnrichmentEvaluationTests: XCTestCase {
    func test_leakageFlagsCopiedExamplesOnlyWhenSourceLacksThem() {
        XCTAssertEqual(EnrichmentEvaluation.leakedExamples(source: "Buy milk.", title: "Milk", tags: ["app-dev", "shopping"], examples: ["app-dev", "ideas"]), ["app-dev"])
        XCTAssertEqual(EnrichmentEvaluation.leakedExamples(source: "Buy milk.", title: "Meeting Notes", tags: [], examples: ["meeting-notes"]), ["meeting-notes"])
        XCTAssertEqual(EnrichmentEvaluation.leakedExamples(source: "Buy milk.", title: "Budget Meeting Notes", tags: ["budget"], examples: ["meeting-notes", "ideas"]), [])
        XCTAssertEqual(EnrichmentEvaluation.leakedExamples(source: "App dev standup", title: "x", tags: ["app-dev"], examples: ["app-dev"]), [])
    }

    func test_inventedWordsIgnoresStopwordsAndInflections() {
        XCTAssertEqual(EnrichmentEvaluation.inventedWords(title: "Call the Dentist", source: "Call the dentist tomorrow morning."), [])
        XCTAssertEqual(EnrichmentEvaluation.inventedWords(title: "Dentist Appointment Reminder", source: "Call the dentist tomorrow."), ["appointment", "reminder"])
    }

    func test_aggregateRatesAndLatency() {
        let leak = EnrichmentEvaluationCase(id: "a", source: "Buy milk.", groups: ["leakage", "short"], expectedCategory: "task", mustPreserve: nil)
        let bad = EnrichmentEvaluation.score(leak, mode: "native", promptExamples: ["app-dev"], title: "Buy Milk", tags: ["app-dev"], category: "note", cleanedText: "Buy milk.", elapsedSeconds: 1)
        let good = EnrichmentEvaluation.score(leak, mode: "native", promptExamples: ["app-dev"], title: "Buy Milk", tags: ["shopping"], category: "task", cleanedText: "Buy milk.", elapsedSeconds: 3)
        let failed = EnrichmentEvaluation.score(leak, mode: "native", promptExamples: [], title: "", tags: [], category: "", cleanedText: "", elapsedSeconds: 9, error: "boom")
        let total = EnrichmentEvaluation.aggregate(mode: "native", scores: [bad, good, failed])
        XCTAssertEqual(total.leakageRate, 0.5)
        XCTAssertEqual(total.shortInventedTitleRate, 0)
        XCTAssertEqual(total.categoryAccuracy, 0.5)
        XCTAssertEqual(total.failures, 1)
        XCTAssertEqual(total.medianLatencySeconds, 1)
        XCTAssertEqual(total.p95LatencySeconds, 3)
    }

    func test_fidelityScoresTheModelTextNotTheRestoredSource() {
        let t = EnrichmentEvaluationCase(id: "f", source: "see [[A]]", groups: ["fidelity"], expectedCategory: nil, mustPreserve: ["[[A]]"])
        let s = EnrichmentEvaluation.score(t, mode: "native", promptExamples: [], title: "t", tags: [], category: "note",
                                           cleanedText: "see [[A]]", elapsedSeconds: 0, modelCleanedText: "see A")
        XCTAssertEqual(s.missingLiterals, ["[[A]]"])
    }

    func test_fidelityReportsMissingLiterals() {
        let t = EnrichmentEvaluationCase(id: "f", source: "x", groups: ["fidelity"], expectedCategory: nil, mustPreserve: ["[[A]]", "`b`"])
        let s = EnrichmentEvaluation.score(t, mode: "prompt", promptExamples: [], title: "t", tags: [], category: "note", cleanedText: "see [[A]]", elapsedSeconds: 0)
        XCTAssertEqual(s.missingLiterals, ["`b`"])
    }

    func test_committedCorpusCoversEveryCategoryAndGroup() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        url.appendPathComponent("evaluations/local-intelligence/v1/enrichment-corpus.json")
        let corpus = try JSONDecoder().decode(EnrichmentEvaluationCorpus.self, from: Data(contentsOf: url))
        XCTAssertEqual(Set(corpus.cases.compactMap(\.expectedCategory)), Set(TranscriptEnricher.allowedCategories))
        for group in ["leakage", "short", "category", "fidelity"] {
            XCTAssertTrue(corpus.cases.contains { $0.groups.contains(group) }, group)
        }
        XCTAssertEqual(Set(corpus.cases.map(\.id)).count, corpus.cases.count)
        for test in corpus.cases where test.groups.contains("short") {
            XCTAssertTrue((3...8).contains(test.source.split(separator: " ").count), test.id)
        }
    }
}
