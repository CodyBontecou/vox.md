import MapKit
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

    func testMapLinkLinesBecomeMaps() throws {
        let note = """
        Met here:
        [Civic Center](https://www.google.com/maps?q=37.774929,-122.419416)
        - https://maps.apple.com/?ll=48.8584,2.2945&q=Eiffel%20Tower
        geo:51.5007,-0.1246;u=8.5
        <https://www.openstreetmap.org/?mlat=40.6892&mlon=-74.0445#map=16/40.6892/-74.0445>
        [A \\[quiet\\] place](https://www.google.com/maps?q=21.306900,-157.858300)
        See [the cafe](https://www.google.com/maps?q=1.5,2.5) on the way.
        [Docs](https://example.com/maps/guide)
        """
        let maps = MarkdownRichBlocks.embeds(in: note as NSString).filter { $0.kind == .map }
        XCTAssertEqual(maps.count, 5, "only lines holding nothing but a map link")
        XCTAssertEqual(maps[0].locations, [.init(latitude: 37.774929, longitude: -122.419416, label: "Civic Center")])
        XCTAssertEqual(maps[1].locations.first?.latitude, 48.8584)
        XCTAssertEqual(maps[1].locations.first?.label, "Eiffel Tower")
        XCTAssertEqual(maps[2].locations.first?.longitude, -0.1246)
        XCTAssertEqual(maps[3].locations.first?.latitude, 40.6892)
        XCTAssertEqual(maps[4].locations.first?.label, "A [quiet] place")
        XCTAssertEqual((note as NSString).substring(with: maps[0].range), "[Civic Center](https://www.google.com/maps?q=37.774929,-122.419416)")
        XCTAssertEqual(MarkdownRichBlocks.coordinates(fromMapURL: "https://www.google.com/maps/search/?api=1&query=37.7749%2C-122.4194")?.latitude, 37.7749)
        XCTAssertEqual(MarkdownRichBlocks.coordinates(fromMapURL: "https://www.google.com/maps/place/X/@35.6586,139.7454,17z")?.longitude, 139.7454)
        XCTAssertNil(MarkdownRichBlocks.coordinates(fromMapURL: "https://maps.apple.com/?q=Coffee"))
    }

    func testFrontmatterLocationsAreFound() throws {
        let presets = """
        ---
        title: Day
        locations:
          - id: "11111111-2222-3333-4444-555555555555"
            place: Civic Center
            coordinates: "37.774929, -122.419416"
            apple_maps: "https://maps.apple.com/?ll=37.774929%2C-122.419416&q=Civic%20Center"
          - id: "22222222-2222-3333-4444-555555555555"
            latitude: 37.8199
            longitude: -122.4783
            city: San Francisco
          - https://www.google.com/maps?q=1.5,2.5
        tags: [walk]
        ---
        Body
        """ as NSString
        let frontmatter = try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: presets))
        XCTAssertEqual(MarkdownRichBlocks.locations(inFrontmatter: presets, frontmatter), [
            .init(latitude: 37.774929, longitude: -122.419416, label: "Civic Center"),
            .init(latitude: 37.8199, longitude: -122.4783, label: "San Francisco"),
            .init(latitude: 1.5, longitude: 2.5, label: nil),
        ])

        let flat = "---\nlatitude: 48.8584\nlongitude: 2.2945\nplace: Eiffel Tower\nversion: 1.2\n---\n" as NSString
        let flatFrontmatter = try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: flat))
        XCTAssertEqual(MarkdownRichBlocks.locations(inFrontmatter: flat, flatFrontmatter),
                       [.init(latitude: 48.8584, longitude: 2.2945, label: "Eiffel Tower")])

        let none = "---\ntitle: Plain\nscore: 3.5, 4.5\nblock: 3.5, 4.5\n---\n" as NSString
        XCTAssertEqual(MarkdownRichBlocks.locations(inFrontmatter: none, try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: none))), [],
                       "a decimal pair under an unrelated key is not a place")
    }

    func testMapCardOpensMapsWithEveryPlace() {
        let items = MarkdownMapEmbedView.mapItems(for: [
            .init(latitude: 37.7955, longitude: -122.3937, label: "Ferry Building"),
            .init(latitude: 37.7793, longitude: -122.4192, label: nil),
        ])
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].name, "Ferry Building")
        XCTAssertEqual(items[0].placemark.coordinate.latitude, 37.7955, accuracy: 1e-6)
        XCTAssertEqual(items[1].placemark.coordinate.longitude, -122.4192, accuracy: 1e-6)
        XCTAssertTrue(MarkdownMapEmbedView.mapItems(for: []).isEmpty)
    }

    @MainActor
    func testImageCardOpensItsFileOnTapAndNotWhenMissing() throws {
        let card = MarkdownImageEmbedView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        var opened: [URL] = []
        card.onOpen = { opened.append($0) }
        let button = try XCTUnwrap(card.subviews.compactMap { $0 as? UIButton }.first)
        XCTAssertEqual(button.accessibilityIdentifier, "markdown_image_embed")

        card.configure(target: "attachments/Image memo.png", url: nil)
        XCTAssertTrue(button.isHidden, "a missing image has nothing to open")
        button.sendActions(for: .touchUpInside)
        XCTAssertTrue(opened.isEmpty)

        let url = URL(fileURLWithPath: "/tmp/Image memo.png")
        card.configure(target: "attachments/Image memo.png", url: url)
        card.layoutIfNeeded()
        XCTAssertFalse(button.isHidden)
        XCTAssertEqual(button.accessibilityLabel, "Image memo.png")
        XCTAssertEqual(button.frame, card.bounds, "the button covers the whole card")
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened, [url])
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
