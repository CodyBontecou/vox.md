import Foundation

/// One labelled input for the enrichment step (title, tags, category, cleaned text).
/// `groups` selects which checks apply: `leakage`, `short`, `category`, `fidelity`.
public struct EnrichmentEvaluationCase: Codable, Sendable {
    public let id: String
    public let source: String
    public let groups: [String]
    public let expectedCategory: String?
    public let mustPreserve: [String]?
}

public struct EnrichmentEvaluationCorpus: Codable, Sendable {
    public let schemaVersion: Int
    public let corpusID: String
    /// Examples that appear in our prompts or `@Guide` descriptions. A title or tag that
    /// copies one of these for a source that does not contain it is leakage.
    public let promptExamples: [String]
    public let cases: [EnrichmentEvaluationCase]
}

public struct EnrichmentCaseScore: Codable, Sendable, Equatable {
    public let id: String
    public let mode: String
    public let title: String
    public let tags: [String]
    public let category: String
    public let cleanedText: String
    public let elapsedSeconds: Double
    public let error: String?
    /// Prompt-example strings copied into the title or tags. Nil when the case is not a leakage case.
    public let leakedExamples: [String]?
    /// Title words absent from the source. Nil when the case is not a short capture.
    public let inventedTitleWords: [String]?
    /// Nil when the case has no expected category.
    public let categoryCorrect: Bool?
    /// Protected literals missing from the model's own cleaned text, before
    /// `TranscriptEnricher.preservingSourceStructure` can restore the source. Nil when the case is not a fidelity case.
    public let missingLiterals: [String]?
}

public struct EnrichmentAggregate: Codable, Sendable, Equatable {
    public let mode: String
    public let cases: Int
    public let failures: Int
    public let leakageRate: Double?
    public let shortInventedTitleRate: Double?
    public let categoryAccuracy: Double?
    public let fidelityPassRate: Double?
    public let medianLatencySeconds: Double?
    public let p95LatencySeconds: Double?
}

public enum EnrichmentEvaluation {
    public static func score(
        _ test: EnrichmentEvaluationCase, mode: String, promptExamples: [String],
        title: String, tags: [String], category: String, cleanedText: String,
        elapsedSeconds: Double, error: String? = nil, modelCleanedText: String? = nil
    ) -> EnrichmentCaseScore {
        let failed = error != nil
        let leaked: [String]? = test.groups.contains("leakage") && !failed
            ? leakedExamples(source: test.source, title: title, tags: tags, examples: promptExamples) : nil
        let invented: [String]? = test.groups.contains("short") && !failed
            ? inventedWords(title: title, source: test.source) : nil
        let correct: Bool? = failed ? nil : test.expectedCategory.map { $0 == category }
        let missing: [String]? = test.groups.contains("fidelity") && !failed
            ? (test.mustPreserve ?? []).filter { !(modelCleanedText ?? cleanedText).contains($0) } : nil
        return EnrichmentCaseScore(id: test.id, mode: mode, title: title, tags: tags, category: category,
                                   cleanedText: cleanedText, elapsedSeconds: elapsedSeconds, error: error,
                                   leakedExamples: leaked, inventedTitleWords: invented,
                                   categoryCorrect: correct, missingLiterals: missing)
    }

    /// Examples copied verbatim as a tag, or as the whole title (hyphens read as spaces),
    /// unless the source itself uses that example. Partial matches inside a longer title
    /// ("Budget Meeting Notes") are legitimate and are not counted.
    public static func leakedExamples(source: String, title: String, tags: [String], examples: [String]) -> [String] {
        let src = source.lowercased()
        let titleText = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let tagSet = Set(tags.map { $0.lowercased() })
        return examples.filter { example in
            let e = example.lowercased()
            guard !src.contains(e), !src.contains(e.replacingOccurrences(of: "-", with: " ")) else { return false }
            return tagSet.contains(e) || titleText == e || titleText == e.replacingOccurrences(of: "-", with: " ")
        }
    }

    /// Content words in the title that are not in the source (case-insensitive; a shared
    /// 4-letter prefix counts as the same word so "reminder"/"remind" and plurals pass).
    public static func inventedWords(title: String, source: String) -> [String] {
        let sourceWords = words(source)
        return words(title).filter { word in
            guard !stopwords.contains(word) else { return false }
            return !sourceWords.contains { $0 == word || (min($0.count, word.count) >= 4 && $0.commonPrefix(with: word).count >= 4) }
        }
    }

    public static func aggregate(mode: String, scores: [EnrichmentCaseScore]) -> EnrichmentAggregate {
        func rate(_ values: [Bool]) -> Double? { values.isEmpty ? nil : Double(values.filter { $0 }.count) / Double(values.count) }
        let latencies = scores.filter { $0.error == nil }.map(\.elapsedSeconds).sorted()
        return EnrichmentAggregate(
            mode: mode, cases: scores.count, failures: scores.filter { $0.error != nil }.count,
            leakageRate: rate(scores.compactMap { $0.leakedExamples }.map { !$0.isEmpty }),
            shortInventedTitleRate: rate(scores.compactMap { $0.inventedTitleWords }.map { !$0.isEmpty }),
            categoryAccuracy: rate(scores.compactMap(\.categoryCorrect)),
            fidelityPassRate: rate(scores.compactMap { $0.missingLiterals }.map { $0.isEmpty }),
            medianLatencySeconds: percentile(latencies, 0.5), p95LatencySeconds: percentile(latencies, 0.95))
    }

    /// Nearest-rank percentile of an ascending list.
    public static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "to", "for", "in", "on", "at", "with", "about", "from", "is", "s",
    ]
}
