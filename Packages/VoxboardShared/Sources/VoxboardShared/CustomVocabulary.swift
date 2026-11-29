import Foundation

/// One user-taught word: the spelling the user wants, plus the variants the
/// recognizer tends to produce instead (for example "Fox MD" → "vox.md").
public struct CustomVocabularyEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var term: String
    public var variants: [String]

    public init(id: UUID = UUID(), term: String, variants: [String]) {
        self.id = id
        self.term = term
        self.variants = variants
    }

    /// Trimmed, de-duplicated variants that can actually be replaced: empty
    /// strings and variants identical to the term are dropped. A variant that
    /// differs only in case is kept, so "obsidian" can become "Obsidian".
    public var normalizedVariants: [String] {
        var seen = Set<String>()
        var result: [String] = []
        let trimmedTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
        for variant in variants {
            let trimmed = CustomVocabulary.collapsingWhitespace(variant)
            guard !trimmed.isEmpty,
                  trimmed.count <= CustomVocabulary.maximumVariantLength,
                  trimmed != trimmedTerm,
                  seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

/// A user-configured word list applied to new transcripts after recognition,
/// independent of the engine (Apple Speech, Whisper or Parakeet).
///
/// Matching is case-insensitive, whole-word, and tolerant of any whitespace
/// between the words of a multi-word variant. Replacement runs in one pass,
/// longest variant first, so a replaced term is never re-matched.
public struct CustomVocabulary: Codable, Equatable, Sendable {
    public static let maximumEntryCount = 500
    public static let maximumVariantLength = 120

    public var entries: [CustomVocabularyEntry]

    public init(entries: [CustomVocabularyEntry] = []) {
        self.entries = entries
    }

    public static let empty = CustomVocabulary()

    public var isEmpty: Bool { replacements.isEmpty }

    /// (variant, term) pairs, longest variant first.
    var replacements: [(variant: String, term: String)] {
        var pairs: [(String, String)] = []
        var seenVariants = Set<String>()
        for entry in entries {
            let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            for variant in entry.normalizedVariants
            where seenVariants.insert(variant.lowercased()).inserted {
                pairs.append((variant, term))
            }
        }
        return pairs.sorted { $0.0.count > $1.0.count }
    }

    // MARK: - Applying

    /// Compiles the vocabulary once. Use the returned replacer for repeated
    /// calls (every segment of a result, every live update) instead of
    /// rebuilding the regex each time. `nil` when there is nothing to replace.
    public func replacer() -> CustomVocabularyReplacer? {
        CustomVocabularyReplacer(pairs: replacements)
    }

    public func apply(to text: String) -> String {
        replacer()?.apply(to: text) ?? text
    }

    public func apply(to result: OnDeviceTranscriptionResult) -> OnDeviceTranscriptionResult {
        replacer()?.apply(to: result) ?? result
    }

    public func apply(to output: SystemTranscriptionOutput) -> SystemTranscriptionOutput {
        replacer()?.apply(to: output) ?? output
    }

    static func matchKey(_ text: String) -> String {
        collapsingWhitespace(text).lowercased()
    }

    static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    // MARK: - Editing

    /// What `merge` did with each incoming entry.
    public struct MergeSummary: Equatable, Sendable {
        /// New words appended to the list.
        public var added = 0
        /// Words whose term was already in the list; their variants were merged.
        public var updated = 0
        /// Words dropped because the list already holds `maximumEntryCount`.
        public var skippedAtLimit = 0
    }

    /// Adds entries, merging variants into an existing entry with the same
    /// term (case-insensitive) instead of creating a duplicate.
    @discardableResult
    public mutating func merge(_ newEntries: [CustomVocabularyEntry]) -> MergeSummary {
        var summary = MergeSummary()
        for newEntry in newEntries {
            let term = newEntry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            if let index = entries.firstIndex(where: {
                $0.term.trimmingCharacters(in: .whitespacesAndNewlines)
                    .compare(term, options: [.caseInsensitive]) == .orderedSame
            }) {
                var merged = entries[index]
                merged.variants = CustomVocabularyEntry(
                    term: merged.term,
                    variants: merged.variants + newEntry.variants
                ).normalizedVariants
                entries[index] = merged
                summary.updated += 1
            } else if entries.count < Self.maximumEntryCount {
                entries.append(CustomVocabularyEntry(
                    term: term,
                    variants: newEntry.normalizedVariants
                ))
                summary.added += 1
            } else {
                summary.skippedAtLimit += 1
            }
        }
        return summary
    }

    // MARK: - Import / export

    static let csvHeader = ["term", "heard as"]

    /// CSV with one entry per row: the correct spelling, then each variant in
    /// its own column. Opens in spreadsheets and re-imports losslessly.
    public func exportCSV() -> String {
        var lines = [Self.csvRow(Self.csvHeader)]
        for entry in entries {
            let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            lines.append(Self.csvRow([term] + entry.normalizedVariants))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Parses an exported CSV or a hand-written plain text list. Each line is
    /// `term, variant, variant…`; a `term: variant, variant` or
    /// `variant -> term` line also works. Blank lines and `#` comments are
    /// skipped, as is the header row.
    public static func parse(_ text: String) -> [CustomVocabularyEntry] {
        var entries: [CustomVocabularyEntry] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
        for (index, rawLine) in lines.enumerated() {
            var line = String(rawLine)
            if index == 0, line.hasPrefix("\u{FEFF}") { line.removeFirst() }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }

            let fields: [String]
            if trimmed.contains("\"") {
                fields = splitFields(trimmed)
            } else if let arrow = trimmed.range(of: "->") ?? trimmed.range(of: "→") {
                let variants = splitFields(String(trimmed[..<arrow.lowerBound]))
                let term = String(trimmed[arrow.upperBound...])
                fields = [term] + variants
            } else if let colon = trimmed.firstIndex(of: ":"),
                      !trimmed[..<colon].contains(","),
                      trimmed[trimmed.index(after: colon)...].first?.isWhitespace ?? true {
                // "vox.md: Fox MD, box dot". A colon followed directly by
                // text ("https://…") is part of the term, not a separator.
                fields = [String(trimmed[..<colon])] + splitFields(String(trimmed[trimmed.index(after: colon)...]))
            } else {
                fields = splitFields(trimmed)
            }

            let cleaned = fields.map { $0.trimmingCharacters(in: .whitespaces) }
            guard let term = cleaned.first, !term.isEmpty else { continue }
            if index == 0, cleaned.map({ $0.lowercased() }) == csvHeader { continue }
            entries.append(CustomVocabularyEntry(term: term, variants: Array(cleaned.dropFirst())))
        }
        return entries
    }

    private static func csvRow(_ fields: [String]) -> String {
        fields.map { field in
            // Quote anything `parse` would otherwise read as a separator.
            guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == ":" || $0 == "→" })
                    || field.contains("->")
                    || field.first?.isWhitespace == true
                    || field.last?.isWhitespace == true else { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",")
    }

    /// Splits one CSV line, honoring double-quoted fields.
    private static func splitFields(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        let iterator = Array(line)
        var index = 0
        while index < iterator.count {
            let character = iterator[index]
            if inQuotes {
                if character == "\"" {
                    if index + 1 < iterator.count, iterator[index + 1] == "\"" {
                        current.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    current.append(character)
                }
            } else if character == "\"",
                      current.trimmingCharacters(in: .whitespaces).isEmpty {
                current = ""
                inQuotes = true
            } else if character == "," {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
            index += 1
        }
        fields.append(current)
        return fields
    }
}

/// A compiled `CustomVocabulary`: one regex and lookup table, reused for
/// every text it corrects.
public struct CustomVocabularyReplacer: @unchecked Sendable {
    // NSRegularExpression is immutable and documented as thread-safe.
    private let regex: NSRegularExpression
    private let termByVariant: [String: String]

    init?(pairs: [(variant: String, term: String)]) {
        guard !pairs.isEmpty else { return nil }
        let alternatives = pairs.map { pair in
            pair.variant.split(whereSeparator: { $0.isWhitespace })
                .map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: "\\s+")
        }
        // Letters, digits and apostrophes on either side mean the variant is
        // only part of a longer word ("Foxes", "isn't"), so leave it alone.
        let pattern = "(?<![\\p{L}\\p{N}'’])(?:\(alternatives.joined(separator: "|")))(?![\\p{L}\\p{N}'’])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        var termByVariant: [String: String] = [:]
        for pair in pairs {
            termByVariant[CustomVocabulary.matchKey(pair.variant)] = pair.term
        }
        self.regex = regex
        self.termByVariant = termByVariant
    }

    public func apply(to text: String) -> String {
        guard !text.isEmpty else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        var result = ""
        var cursor = 0
        for match in matches {
            let range = match.range
            result += nsText.substring(with: NSRange(location: cursor, length: range.location - cursor))
            let matched = nsText.substring(with: range)
            result += termByVariant[CustomVocabulary.matchKey(matched)] ?? matched
            cursor = range.location + range.length
        }
        result += nsText.substring(from: cursor)
        return result
    }

    public func apply(to segments: [TimedTranscriptionSegment]) -> [TimedTranscriptionSegment] {
        segments.map {
            TimedTranscriptionSegment(text: apply(to: $0.text), startTime: $0.startTime, endTime: $0.endTime)
        }
    }

    public func apply(to result: OnDeviceTranscriptionResult) -> OnDeviceTranscriptionResult {
        OnDeviceTranscriptionResult(
            text: apply(to: result.text),
            backendID: result.backendID,
            backendName: result.backendName,
            backendKind: result.backendKind,
            language: result.language,
            segments: apply(to: result.segments)
        )
    }

    public func apply(to output: SystemTranscriptionOutput) -> SystemTranscriptionOutput {
        SystemTranscriptionOutput(
            text: apply(to: output.text),
            language: output.language,
            segments: apply(to: output.segments)
        )
    }

    /// Corrects `finalizedText` and `volatileText` separately. A multi-word
    /// variant split across that boundary ("Fox" finalized, "MD" still
    /// volatile) stays uncorrected in the live preview; the session's final
    /// output is corrected as a whole when it finishes.
    public func apply(to update: SystemTranscriptionUpdate) -> SystemTranscriptionUpdate {
        SystemTranscriptionUpdate(
            revision: update.revision,
            finalizedText: apply(to: update.finalizedText),
            volatileText: update.volatileText.map { apply(to: $0) }
        )
    }
}

/// Persists the vocabulary in the App Group so every transcription path in
/// the app (Capture, keyboard requests, Watch recordings, the queue) uses it.
public enum CustomVocabularyStore {
    public static let defaultsKey = "customVocabulary.v1"

    public static func load(from defaults: UserDefaults? = AppConstants.sharedDefaults) -> CustomVocabulary {
        guard let data = defaults?.data(forKey: defaultsKey),
              let vocabulary = try? JSONDecoder().decode(CustomVocabulary.self, from: data) else {
            return .empty
        }
        return vocabulary
    }

    public static func save(_ vocabulary: CustomVocabulary, to defaults: UserDefaults? = AppConstants.sharedDefaults) {
        guard let defaults else { return }
        if vocabulary.entries.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        guard let data = try? JSONEncoder().encode(vocabulary) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
