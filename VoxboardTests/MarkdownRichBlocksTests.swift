import XCTest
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

    func testAttachmentsGetFileCardsAndNotesDoNot() {
        let note = "![[Quarterly report.pdf]]\n![[budget.xlsx]]\n![[Some Note]]\n![[notes.md]]\n![[Release v1.2]]"
        let embeds = MarkdownRichBlocks.embeds(in: note as NSString)
        XCTAssertEqual(embeds.map(\.target), ["Quarterly report.pdf", "budget.xlsx"])
        XCTAssertEqual(embeds.map(\.kind), [.pdf, .file])
    }

    func testMapLinkLinesBecomeMaps() throws {
        let note = """
        Met here:
        [Civic Center](https://www.google.com/maps?q=37.774929,-122.419416)
        - https://maps.apple.com/?ll=48.8584,2.2945&q=Eiffel%20Tower
        geo:51.5007,-0.1246;u=8.5
        <https://www.openstreetmap.org/?mlat=40.6892&mlon=-74.0445#map=16/40.6892/-74.0445>
        See [the cafe](https://www.google.com/maps?q=1.5,2.5) on the way.
        [Docs](https://example.com/maps/guide)
        """
        let maps = MarkdownRichBlocks.embeds(in: note as NSString).filter { $0.kind == .map }
        XCTAssertEqual(maps.count, 4, "only lines holding nothing but a map link")
        XCTAssertEqual(maps[0].locations, [.init(latitude: 37.774929, longitude: -122.419416, label: "Civic Center")])
        XCTAssertEqual(maps[1].locations.first?.latitude, 48.8584)
        XCTAssertEqual(maps[1].locations.first?.label, "Eiffel Tower")
        XCTAssertEqual(maps[2].locations.first?.longitude, -0.1246)
        XCTAssertEqual(maps[3].locations.first?.latitude, 40.6892)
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
        tags: [walk]
        ---
        Body
        """ as NSString
        let frontmatter = try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: presets))
        XCTAssertEqual(MarkdownRichBlocks.locations(inFrontmatter: presets, frontmatter), [
            .init(latitude: 37.774929, longitude: -122.419416, label: "Civic Center"),
            .init(latitude: 37.8199, longitude: -122.4783, label: "San Francisco"),
        ])

        let flat = "---\nlatitude: 48.8584\nlongitude: 2.2945\nplace: Eiffel Tower\nversion: 1.2\n---\n" as NSString
        let flatFrontmatter = try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: flat))
        XCTAssertEqual(MarkdownRichBlocks.locations(inFrontmatter: flat, flatFrontmatter).map(\.latitude), [48.8584])

        let none = "---\ntitle: Plain\nscore: 3.5, 4.5\n---\n" as NSString
        XCTAssertEqual(MarkdownRichBlocks.locations(inFrontmatter: none, try XCTUnwrap(MarkdownRichBlocks.frontmatter(in: none))), [],
                       "a decimal pair under an unrelated key is not a place")
    }

    func testFileCardDetailNamesKindPagesAndSize() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data(count: 2048).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let detail = MarkdownFileEmbedView.detail(for: url, pages: 3)
        XCTAssertTrue(detail.hasPrefix("PDF · 3 pages · "), detail)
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
}
