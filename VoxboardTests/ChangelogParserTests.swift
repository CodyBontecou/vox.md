import XCTest
@testable import Voxboard

final class ChangelogParserTests: XCTestCase {
    func testParsesVersionsDatesAndSectionsInDisplayOrder() {
        let changelog = ChangelogParser.parse("""
        # Changelog

        Intro text that is not part of any release.

        ## [4.1.0] - 2026-11-30
        ### Fixed
        - A fix.
        ### Added
        - A feature.
        ### Security
        - A security note.
        ### Changed
        - A change.
        ### Removed
        - A removal.

        ## 4.0.2 - 2026-11-29
        ### New Features
        - Treated as Added.

        ## [v4.0.1]
        ### Changed
        - Undated.
        """)
        XCTAssertEqual(changelog.releases.map(\.version), ["4.1.0", "4.0.2", "4.0.1"])
        XCTAssertEqual(changelog.releases[0].date, "2026-11-30")
        XCTAssertEqual(changelog.releases[0].sections.map(\.kind.label), ["Added", "Changed", "Fixed", "Removed", "Security"])
        XCTAssertEqual(changelog.releases[1].sections.first?.kind, .added)
        XCTAssertNil(changelog.releases[2].date)
        XCTAssertEqual(changelog.releases[2].sections.first?.entries.first?.text, "Undated.")
    }

    func testUnreleasedIsSkipped() {
        let changelog = ChangelogParser.parse("""
        ## [Unreleased]
        ### Added
        - Secret.

        ## [1.0] - 2026-01-01
        ### Added
        - Public.
        """)
        XCTAssertEqual(changelog.releases.map(\.version), ["1.0"])
        XCTAssertEqual(changelog.releases[0].sections[0].entries.map(\.text), ["Public."])
    }

    func testWrappedBulletLinesJoinIntoOneEntry() {
        let changelog = ChangelogParser.parse("""
        ## [1.0] - 2026-01-01
        ### Changed
        - First line of a long entry
          that wraps onto a second line.
        - Second entry.
        * Star bullet.
        """)
        XCTAssertEqual(changelog.releases[0].sections[0].entries.map(\.text), [
            "First line of a long entry that wraps onto a second line.",
            "Second entry.",
            "Star bullet.",
        ])
    }

    func testMediaFlags() {
        let changelog = ChangelogParser.parse("""
        ## [1.0] - 2026-01-01
        ### Added
        - Video entry.
          ![Turning it on](changelog-media/1.0-on.mp4 "video collapsed aspect=9:16 duration=0:14")
          ![Second media is ignored](other.png)
        - GIF entry.
          ![Typing a pattern](media/pattern.mp4 "gif aspect=16:10")
        - Inferred image.
          ![A switch](media/switch.png)
        - Inferred gif.
          ![Loop](media/loop.gif "collapsed")
        """)
        let entries = changelog.releases[0].sections[0].entries
        XCTAssertEqual(entries[0].media, ChangelogMedia(
            type: .video, path: "changelog-media/1.0-on.mp4", alt: "Turning it on",
            collapsed: true, aspect: 9.0 / 16.0, duration: "0:14"
        ))
        XCTAssertEqual(entries[0].text, "Video entry.")
        XCTAssertEqual(entries[1].media?.type, .gif)
        XCTAssertEqual(entries[1].media?.collapsed, false)
        XCTAssertEqual(entries[1].media?.aspect ?? 0, 1.6, accuracy: 0.0001)
        XCTAssertEqual(entries[2].media?.type, .image)
        XCTAssertNil(entries[2].media?.aspect)
        XCTAssertEqual(entries[3].media?.type, .gif)
        XCTAssertEqual(entries[3].media?.collapsed, true)
    }

    func testDisplayTextStripsReferencesLinksAndCode() {
        XCTAssertEqual(ChangelogParser.displayText("Fixed the thing (#452)"), "Fixed the thing")
        XCTAssertEqual(ChangelogParser.displayText("Two refs (#1, #22) here"), "Two refs here")
        XCTAssertEqual(ChangelogParser.displayText("Linked ref ([#452](https://github.com/x/y/pull/452))"), "Linked ref")
        XCTAssertEqual(ChangelogParser.displayText("See [the docs](https://example.com) now"), "See the docs now")
        XCTAssertEqual(ChangelogParser.displayText("The `{location}` token"), "The {location} token")
        XCTAssertEqual(ChangelogParser.displayText("**Bold** text"), "Bold text")
    }

    func testMalformedInputDoesNotCrash() {
        let inputs = [
            "",
            "## [",
            "## []",
            "## [1.0\n### Added\n- x",
            "### Added\n- orphan bullet",
            "- orphan\n  ![](\n  ![alt](\"only flags\")",
            "## [1.0] - 2026-01-01\n- bullet before section\n### \n- empty heading",
            "## [1.0] - 2026-01-01\n### Added\n```\n## [2.0]\n- fenced\n```\n- real",
            String(repeating: "## [1.0]\n### Added\n- \n", count: 200),
            "## [1.0] - 2026-01-01\n### Added\n- x\n  ![alt](file.mp4 \"aspect=0:0 aspect=abc duration=\")",
        ]
        for input in inputs {
            _ = ChangelogParser.parse(input)
        }
        let fenced = ChangelogParser.parse(inputs[7])
        XCTAssertEqual(fenced.releases.map(\.version), ["1.0"])
        XCTAssertEqual(fenced.releases[0].sections[0].entries.map(\.text), ["real"])
        let badAspect = ChangelogParser.parse(inputs[9])
        XCTAssertNil(badAspect.releases[0].sections[0].entries[0].media?.aspect)
        XCTAssertNil(badAspect.releases[0].sections[0].entries[0].media?.duration)
    }

    func testVersionComparison() {
        XCTAssertEqual(ChangelogVersion.compare("2.10", "2.8"), .orderedDescending)
        XCTAssertEqual(ChangelogVersion.compare("3.0", "3.0.0"), .orderedSame)
        XCTAssertEqual(ChangelogVersion.compare("3.0.4", "3.0.5"), .orderedAscending)
        XCTAssertEqual(ChangelogVersion.compare("1.9.5", "1.9"), .orderedDescending)
    }

    func testLocalizedResourceNamesFallBackToEnglish() {
        XCTAssertEqual(ChangelogLoader.resourceNames(preferredLanguages: ["de-DE", "fr"]),
                       ["CHANGELOG.de-DE", "CHANGELOG.de", "CHANGELOG.fr", "CHANGELOG"])
        XCTAssertEqual(ChangelogLoader.resourceNames(preferredLanguages: ["en-US", "de"]), ["CHANGELOG"])
        XCTAssertEqual(ChangelogLoader.resourceNames(preferredLanguages: ["zh-Hans-CN"]),
                       ["CHANGELOG.zh-Hans-CN", "CHANGELOG.zh-Hans", "CHANGELOG.zh", "CHANGELOG"])
    }

    func testDisplayDate() {
        let release = ChangelogRelease(version: "1.0", date: "2026-11-30", sections: [])
        XCTAssertEqual(release.displayDate?.contains("2026"), true)
        XCTAssertEqual(ChangelogRelease(version: "1.0", date: "soon", sections: []).displayDate, "soon")
    }
}
