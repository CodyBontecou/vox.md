import XCTest
@testable import Voxboard
@testable import VoxboardShared

/// The import message reports what the merge did, not how many lines were read (#202).
final class CustomVocabularyImportMessageTests: XCTestCase {
    func test_reportsAddedAndUpdatedWords() {
        var vocabulary = CustomVocabulary(entries: [
            CustomVocabularyEntry(term: "vox.md", variants: ["Fox MD"]),
        ])
        let summary = vocabulary.merge([
            CustomVocabularyEntry(term: "vox.md", variants: ["box dot"]),
            CustomVocabularyEntry(term: "Parakeet", variants: ["parrot kit"]),
            CustomVocabularyEntry(term: "Obsidian", variants: ["obsidian"]),
        ])
        XCTAssertEqual(
            CustomVocabularySettingsView.importMessage(summary),
            "Added 2 new words · Updated 1 word"
        )
    }

    func test_reportsWordsSkippedBecauseTheListIsFull() {
        var vocabulary = CustomVocabulary(entries: (0..<CustomVocabulary.maximumEntryCount).map {
            CustomVocabularyEntry(term: "term\($0)", variants: ["variant\($0)"])
        })
        let summary = vocabulary.merge([
            CustomVocabularyEntry(term: "new", variants: ["knew"]),
        ])
        XCTAssertEqual(
            CustomVocabularySettingsView.importMessage(summary),
            "1 skipped: the list is full (500 words)"
        )
    }
}
