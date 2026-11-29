import Foundation
import XCTest
@testable import VoxboardShared

/// Custom vocabulary: a user word list that fixes how words get transcribed (#202).
final class CustomVocabularyTests: XCTestCase {
    private let voxMD = CustomVocabulary(entries: [
        CustomVocabularyEntry(term: "vox.md", variants: ["Fox MD", "box dot"]),
    ])

    // MARK: - Replacement

    func test_replacesEachVariantCaseInsensitively() {
        XCTAssertEqual(voxMD.apply(to: "I love Fox MD."), "I love vox.md.")
        XCTAssertEqual(voxMD.apply(to: "open fox md and BOX DOT"), "open vox.md and vox.md")
    }

    func test_toleratesAnyWhitespaceBetweenVariantWords() {
        XCTAssertEqual(voxMD.apply(to: "Fox \n MD works"), "vox.md works")
    }

    func test_onlyReplacesWholeWords() {
        let vocabulary = CustomVocabulary(entries: [
            CustomVocabularyEntry(term: "Kubernetes", variants: ["cooper"]),
        ])
        XCTAssertEqual(vocabulary.apply(to: "Coopers and cooper's cooper"), "Coopers and cooper's Kubernetes")
    }

    func test_longestVariantWinsAndReplacementsAreNotReapplied() {
        let vocabulary = CustomVocabulary(entries: [
            CustomVocabularyEntry(term: "Obsidian", variants: ["obsidian"]),
            CustomVocabularyEntry(term: "Obsidian Sync", variants: ["obsidian sink"]),
            // Its term contains another entry's variant; it must not cascade.
            CustomVocabularyEntry(term: "the sink", variants: ["thesync"]),
        ])
        XCTAssertEqual(vocabulary.apply(to: "obsidian sink and obsidian"), "Obsidian Sync and Obsidian")
        XCTAssertEqual(vocabulary.apply(to: "thesync"), "the sink")
    }

    func test_variantsWithRegexCharactersAreLiteral() {
        let vocabulary = CustomVocabulary(entries: [
            CustomVocabularyEntry(term: "C#", variants: ["see sharp", "c.sharp"]),
        ])
        XCTAssertEqual(vocabulary.apply(to: "I write see sharp, not cXsharp"), "I write C#, not cXsharp")
        XCTAssertEqual(vocabulary.apply(to: "c.sharp"), "C#")
    }

    func test_emptyVocabularyLeavesTextUnchanged() {
        XCTAssertTrue(CustomVocabulary.empty.isEmpty)
        XCTAssertEqual(CustomVocabulary.empty.apply(to: "Fox MD"), "Fox MD")
        let blank = CustomVocabulary(entries: [CustomVocabularyEntry(term: "  ", variants: ["Fox MD"])])
        XCTAssertTrue(blank.isEmpty)
        XCTAssertEqual(blank.apply(to: "Fox MD"), "Fox MD")
    }

    func test_appliesToResultTextAndSegmentsAndKeepsMetadata() {
        let result = OnDeviceTranscriptionResult(
            text: "Fox MD rocks",
            backendID: "whisper-base",
            backendName: "Whisper Base",
            backendKind: .whisper,
            language: "en",
            segments: [TimedTranscriptionSegment(text: "box dot", startTime: 1, endTime: 2)]
        )
        let corrected = voxMD.apply(to: result)
        XCTAssertEqual(corrected.text, "vox.md rocks")
        XCTAssertEqual(corrected.segments, [TimedTranscriptionSegment(text: "vox.md", startTime: 1, endTime: 2)])
        XCTAssertEqual(corrected.backendID, "whisper-base")
        XCTAssertEqual(corrected.backendKind, .whisper)
        XCTAssertEqual(corrected.language, "en")
    }

    // MARK: - Editing

    func test_mergeCombinesVariantsForTheSameTerm() {
        var vocabulary = voxMD
        vocabulary.merge([
            CustomVocabularyEntry(term: "VOX.MD", variants: ["fox md", "Vox MD", "vox.md"]),
            CustomVocabularyEntry(term: "Parakeet", variants: ["parrot kit"]),
        ])
        XCTAssertEqual(vocabulary.entries.count, 2)
        XCTAssertEqual(vocabulary.entries[0].term, "vox.md")
        XCTAssertEqual(vocabulary.entries[0].variants, ["Fox MD", "box dot", "Vox MD"])
        XCTAssertEqual(vocabulary.entries[1].term, "Parakeet")
    }

    func test_mergeReportsAddedUpdatedAndSkippedAtTheLimit() {
        var vocabulary = voxMD
        let summary = vocabulary.merge([
            CustomVocabularyEntry(term: "vox.md", variants: ["Vox MD"]),
            CustomVocabularyEntry(term: "Parakeet", variants: ["parrot kit"]),
        ])
        XCTAssertEqual(summary, CustomVocabulary.MergeSummary(added: 1, updated: 1, skippedAtLimit: 0))

        var full = CustomVocabulary(entries: (0..<CustomVocabulary.maximumEntryCount).map {
            CustomVocabularyEntry(term: "term\($0)", variants: ["variant\($0)"])
        })
        let atLimit = full.merge([
            CustomVocabularyEntry(term: "TERM0", variants: ["another"]),
            CustomVocabularyEntry(term: "new one", variants: ["new"]),
            CustomVocabularyEntry(term: "new two", variants: ["two"]),
        ])
        XCTAssertEqual(atLimit, CustomVocabulary.MergeSummary(added: 0, updated: 1, skippedAtLimit: 2))
        XCTAssertEqual(full.entries.count, CustomVocabulary.maximumEntryCount)
    }

    // MARK: - Compiled replacer

    func test_replacerIsNilWhenEmptyAndMatchesApplyWhenReused() throws {
        XCTAssertNil(CustomVocabulary.empty.replacer())
        let replacer = try XCTUnwrap(voxMD.replacer())
        for text in ["I love Fox MD.", "box dot and fox md", "nothing here", ""] {
            XCTAssertEqual(replacer.apply(to: text), voxMD.apply(to: text))
        }
        let update = replacer.apply(to: SystemTranscriptionUpdate(
            revision: 3,
            finalizedText: "open Fox MD",
            volatileText: "and box dot"
        ))
        XCTAssertEqual(update, SystemTranscriptionUpdate(revision: 3, finalizedText: "open vox.md", volatileText: "and vox.md"))
    }

    func test_liveUpdateSplitAcrossFinalizedAndVolatileIsLeftForTheFinalOutput() throws {
        // Documented limitation: each part is corrected on its own.
        let replacer = try XCTUnwrap(voxMD.replacer())
        let update = replacer.apply(to: SystemTranscriptionUpdate(revision: 1, finalizedText: "open Fox", volatileText: " MD"))
        XCTAssertEqual(update.finalizedText, "open Fox")
        XCTAssertEqual(update.volatileText, " MD")
        XCTAssertEqual(replacer.apply(to: "open Fox MD"), "open vox.md")
    }

    // MARK: - Import / export

    func test_exportedCSVRoundTrips() {
        let vocabulary = CustomVocabulary(entries: [
            CustomVocabularyEntry(term: "vox.md", variants: ["Fox MD", "box dot"]),
            CustomVocabularyEntry(term: "Smith, Jones & Co", variants: ["smith jones", "say \"hi\""]),
            CustomVocabularyEntry(term: "https://vox.md", variants: ["vox md dot com"]),
            CustomVocabularyEntry(term: "A -> B", variants: ["a to b"]),
        ])
        let csv = vocabulary.exportCSV()
        XCTAssertTrue(csv.hasPrefix("term,heard as\nvox.md,Fox MD,box dot\n"))

        let parsed = CustomVocabulary.parse(csv)
        XCTAssertEqual(parsed.map(\.term), vocabulary.entries.map(\.term))
        XCTAssertEqual(parsed.map(\.variants), vocabulary.entries.map(\.variants))
    }

    func test_parsesHandWrittenPlainText() {
        let text = """
        \u{FEFF}# My words
        vox.md: Fox MD, box dot

        Fox M D, voks -> vox.md
        Parakeet,parrot kit
        https://example.com,example dot com
        """
        let parsed = CustomVocabulary.parse(text)
        XCTAssertEqual(parsed.map(\.term), ["vox.md", "vox.md", "Parakeet", "https://example.com"])
        XCTAssertEqual(parsed.map(\.variants), [
            ["Fox MD", "box dot"],
            ["Fox M D", "voks"],
            ["parrot kit"],
            ["example dot com"],
        ])
    }

    func test_storeRoundTripsAndClearsWhenEmpty() throws {
        let suite = "CustomVocabularyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(CustomVocabularyStore.load(from: defaults), .empty)
        CustomVocabularyStore.save(voxMD, to: defaults)
        XCTAssertEqual(CustomVocabularyStore.load(from: defaults), voxMD)
        CustomVocabularyStore.save(.empty, to: defaults)
        XCTAssertNil(defaults.object(forKey: CustomVocabularyStore.defaultsKey))
    }

    // MARK: - Transcription service

    func test_serviceAppliesVocabularyToBatchTranscripts() async throws {
        let backend = VocabularyFakeBackend(output: SystemTranscriptionOutput(
            text: "Dictated in Fox MD",
            language: "en-US",
            segments: [TimedTranscriptionSegment(text: "Fox MD", startTime: 0, endTime: 1)]
        ))
        let vocabulary = voxMD
        let service = OnDeviceTranscriptionService(
            systemBackend: backend,
            usesDownloadedLocalFallbacks: false,
            vocabularyProvider: { vocabulary }
        )

        let result = try await service.transcribeResult(
            audioURL: URL(fileURLWithPath: "/tmp/ignored.wav"),
            modelID: TranscriptionBackendID.automatic
        )
        XCTAssertEqual(result.text, "Dictated in vox.md")
        XCTAssertEqual(result.segments.map(\.text), ["vox.md"])
        XCTAssertEqual(result.backendKind, .appleSpeech)
    }

    func test_serviceAppliesVocabularyToLiveUpdatesAndFinalOutput() async throws {
        let backend = VocabularyFakeBackend(output: SystemTranscriptionOutput(
            text: "Fox MD is live",
            language: "en-US"
        ))
        let vocabulary = voxMD
        let service = OnDeviceTranscriptionService(
            systemBackend: backend,
            usesDownloadedLocalFallbacks: false,
            vocabularyProvider: { vocabulary }
        )
        let updates = UpdateRecorder()

        let session = try await service.startLiveTranscription(
            modelID: TranscriptionBackendID.automatic,
            language: "en-US",
            onUpdate: { update in await updates.append(update) }
        )
        await backend.emit(SystemTranscriptionUpdate(revision: 1, finalizedText: "Fox MD", volatileText: "box dot"))
        let output = try await XCTUnwrap(session).finish()

        let recorded = await updates.values
        XCTAssertEqual(recorded, [SystemTranscriptionUpdate(revision: 1, finalizedText: "vox.md", volatileText: "vox.md")])
        XCTAssertEqual(output.text, "vox.md is live")
    }
}

private actor UpdateRecorder {
    var values: [SystemTranscriptionUpdate] = []
    func append(_ update: SystemTranscriptionUpdate) { values.append(update) }
}

private actor VocabularyFakeBackend: SystemTranscriptionBackend {
    let output: SystemTranscriptionOutput
    private var onUpdate: (@concurrent @Sendable (SystemTranscriptionUpdate) async -> Void)?

    init(output: SystemTranscriptionOutput) {
        self.output = output
    }

    func availability(language: String) async -> SystemTranscriptionAvailability { .ready }
    func prepare(language: String) async throws {}
    func transcribe(audioURL: URL, language: String) async throws -> SystemTranscriptionOutput { output }

    func startLiveTranscription(
        language: String,
        onUpdate: @escaping @concurrent @Sendable (SystemTranscriptionUpdate) async -> Void
    ) async throws -> any SystemLiveTranscriptionSession {
        self.onUpdate = onUpdate
        return VocabularyFakeLiveSession(output: output)
    }

    func emit(_ update: SystemTranscriptionUpdate) async {
        await onUpdate?(update)
    }
}

private struct VocabularyFakeLiveSession: SystemLiveTranscriptionSession {
    let output: SystemTranscriptionOutput
    func append(_ chunk: SystemTranscriptionAudioChunk) async throws {}
    func finish() async throws -> SystemTranscriptionOutput { output }
    func cancel() async {}
}
