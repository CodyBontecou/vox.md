import XCTest
import UIKit
@testable import Voxboard

final class MarkdownRichBlocksTests: XCTestCase {
    func testFrontmatterBecomesProperties() throws {
        let note = "---\ntitle: \"Embeds demo\"\ntags: [meeting, design]\nstatus: draft\npeople:\n  - Sam\n  - 'Priya'\n---\n\n# Body"
        let frontmatter = try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: note as NSString))
        XCTAssertEqual(frontmatter.properties, [
            .init(key: "title", values: ["Embeds demo"]),
            .init(key: "tags", values: ["meeting", "design"]),
            .init(key: "status", values: ["draft"]),
            .init(key: "people", values: ["Sam", "Priya"]),
        ])
        XCTAssertEqual((note as NSString).substring(with: frontmatter.range).hasSuffix("---"), true)
        XCTAssertEqual((note as NSString).substring(with: frontmatter.closingLineRange), "---")
    }

    func testNoFrontmatterWithoutAClosingFenceOrNotAtTheTop() {
        XCTAssertNil(MarkdownRichBlocks.frontmatter(in: "---\ntitle: open" as NSString))
        XCTAssertNil(MarkdownRichBlocks.frontmatter(in: "# Title\n---\na: b\n---" as NSString))
    }

    func testEmbedLinesAreDetectedAndClassified() {
        let note = """
        Intro ![[inline.wav]] stays text
        ![[standup-clip.wav]]
          ![[whiteboard.png|300]]
        ![photo](attachments/My%20Photo.jpg)
        ![[demo.mp4]]
        ![[notes.md]]
        """
        let embeds = MarkdownRichBlocks.embeds(in: note as NSString)
        XCTAssertEqual(embeds.map(\.target), ["standup-clip.wav", "whiteboard.png", "attachments/My Photo.jpg", "demo.mp4"])
        XCTAssertEqual(embeds.map(\.kind), [.audio, .image, .image, .video])
        XCTAssertEqual((note as NSString).substring(with: embeds[0].range), "![[standup-clip.wav]]")
    }

    func testDocumentEmbedsGetFileCardsAndNoteTransclusionsDoNot() {
        let note = """
        ![[report.pdf]]
        ![[Budget.XLSX|400]]
        ![Backup](files/backup.zip)
        ![[Meeting notes]]
        ![[notes.md]]
        Inline ![[skip.pdf]] stays text
        """
        let embeds = MarkdownRichBlocks.embeds(in: note as NSString)
        XCTAssertEqual(embeds.map(\.target), ["report.pdf", "Budget.XLSX", "files/backup.zip"])
        XCTAssertEqual(embeds.map(\.kind), [.file, .file, .file])
        XCTAssertTrue(NoteRecordingPlayer.recordingTargets(in: note).isEmpty)
    }

    func testFileCardSummaryNamesKindPagesAndSize() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)).pdfData { context in
            context.beginPage()
            context.beginPage()
        }
        try data.write(to: url)
        let summary = MarkdownFileEmbedView.summary(of: url)
        XCTAssertTrue(summary.hasPrefix("PDF · 2 pages · "), summary)
    }

    func testAudioCardFormatsTimes() {
        XCTAssertEqual(MarkdownAudioEmbedView.format(0), "0:00")
        XCTAssertEqual(MarkdownAudioEmbedView.format(65.9), "1:05")
        XCTAssertEqual(MarkdownAudioEmbedView.format(.nan), "0:00")
    }

    func testABlockShowsItsSourceOnlyWhileTheCaretIsInside() {
        let block = NSRange(location: 10, length: 20)
        XCTAssertTrue(MarkdownRichBlocks.isRevealed(block, by: NSRange(location: 15, length: 0)))
        XCTAssertTrue(MarkdownRichBlocks.isRevealed(block, by: NSRange(location: 30, length: 0)), "caret at line end")
        XCTAssertFalse(MarkdownRichBlocks.isRevealed(block, by: NSRange(location: 31, length: 0)))
        XCTAssertFalse(MarkdownRichBlocks.isRevealed(block, by: NSRange(location: 0, length: 5)))
        XCTAssertTrue(MarkdownRichBlocks.isRevealed(block, by: NSRange(location: 0, length: 12)))
    }

    func testEmbedsResolveLikeObsidian() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("attachments"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Deep/Media"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent("attachments/clip.wav"))
        try Data([1]).write(to: root.appendingPathComponent("Inbox/clip.wav"))
        try Data([1]).write(to: root.appendingPathComponent("Inbox/local.png"))
        try Data([1]).write(to: root.appendingPathComponent("Deep/Media/far.mp4"))
        try Data([1]).write(to: root.appendingPathComponent("attachments/My Photo.jpg"))

        func resolve(_ target: String) -> String? {
            QuickCaptureViewModel.resolveEmbed(target, noteRelativePath: "Inbox/Note.md", rootURL: root, attachmentsFolder: "attachments")?
                .path.replacingOccurrences(of: root.path + "/", with: "")
        }
        XCTAssertEqual(resolve("clip.wav"), "attachments/clip.wav", "the attachments folder wins")
        XCTAssertEqual(resolve("local.png"), "Inbox/local.png", "then the note's folder")
        XCTAssertEqual(resolve("far.mp4"), "Deep/Media/far.mp4", "then anywhere in the vault by name")
        XCTAssertNil(resolve("missing.wav"))
        // `![…](attachments/My%20Photo.jpg)`, as described images are written: the target is decoded first.
        let encoded = MarkdownRichBlocks.embeds(in: "![A photo](attachments/My%20Photo.jpg)" as NSString)
        XCTAssertEqual(encoded.first.flatMap { resolve($0.target) }, "attachments/My Photo.jpg")
        XCTAssertNil(resolve("../outside.wav"))
    }

    func testEscapedBracketInEmbedAliasStillDetected() {
        let embeds = MarkdownRichBlocks.embeds(in: "![[a.png|x\\]y]]" as NSString)
        XCTAssertEqual(embeds.count, 1)
        XCTAssertEqual(embeds.first?.target, "a.png")
    }
}
