package md.vox.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/** Mirrors the iOS `ChangelogParserTests` so both platforms read `CHANGELOG.md` the same way. */
class ChangelogParserTest {
    @Test fun `parses versions dates and sections in display order`() {
        val changelog = ChangelogParser.parse(
            """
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
            """.trimIndent(),
        )
        assertEquals(listOf("4.1.0", "4.0.2", "4.0.1"), changelog.releases.map { it.version })
        assertEquals("2026-11-30", changelog.releases[0].date)
        assertEquals(
            listOf("Added", "Changed", "Fixed", "Removed", "Security"),
            changelog.releases[0].sections.map { it.kind.label },
        )
        assertEquals(ChangelogSection.Kind.Added, changelog.releases[1].sections.first().kind)
        assertNull(changelog.releases[2].date)
        assertEquals("Undated.", changelog.releases[2].sections.first().entries.first().text)
    }

    @Test fun `unreleased is skipped`() {
        val changelog = ChangelogParser.parse(
            """
            ## [Unreleased]
            ### Added
            - Secret.

            ## [1.0] - 2026-01-01
            ### Added
            - Public.
            """.trimIndent(),
        )
        assertEquals(listOf("1.0"), changelog.releases.map { it.version })
        assertEquals(listOf("Public."), changelog.releases[0].sections[0].entries.map { it.text })
    }

    @Test fun `wrapped bullet lines join into one entry`() {
        val changelog = ChangelogParser.parse(
            """
            ## [1.0] - 2026-01-01
            ### Changed
            - First line of a long entry
              that wraps onto a second line.
            - Second entry.
            * Star bullet.
            """.trimIndent(),
        )
        assertEquals(
            listOf("First line of a long entry that wraps onto a second line.", "Second entry.", "Star bullet."),
            changelog.releases[0].sections[0].entries.map { it.text },
        )
    }

    @Test fun `media flags`() {
        val changelog = ChangelogParser.parse(
            """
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
            """.trimIndent(),
        )
        val entries = changelog.releases[0].sections[0].entries
        assertEquals(
            ChangelogMedia(
                ChangelogMedia.Type.VIDEO, "changelog-media/1.0-on.mp4", "Turning it on",
                collapsed = true, aspect = 9.0 / 16.0, duration = "0:14",
            ),
            entries[0].media,
        )
        assertEquals("Video entry.", entries[0].text)
        assertEquals(ChangelogMedia.Type.GIF, entries[1].media?.type)
        assertEquals(false, entries[1].media?.collapsed)
        assertEquals(1.6, entries[1].media?.aspect ?: 0.0, 0.0001)
        assertEquals(ChangelogMedia.Type.IMAGE, entries[2].media?.type)
        assertNull(entries[2].media?.aspect)
        assertEquals(ChangelogMedia.Type.GIF, entries[3].media?.type)
        assertEquals(true, entries[3].media?.collapsed)
    }

    @Test fun `display text strips references links and code`() {
        assertEquals("Fixed the thing", ChangelogParser.displayText("Fixed the thing (#452)"))
        assertEquals("Two refs here", ChangelogParser.displayText("Two refs (#1, #22) here"))
        assertEquals("Linked ref", ChangelogParser.displayText("Linked ref ([#452](https://github.com/x/y/pull/452))"))
        assertEquals("See the docs now", ChangelogParser.displayText("See [the docs](https://example.com) now"))
        assertEquals("The {location} token", ChangelogParser.displayText("The `{location}` token"))
        assertEquals("Bold text", ChangelogParser.displayText("**Bold** text"))
    }

    @Test fun `malformed input does not crash`() {
        val inputs = listOf(
            "",
            "## [",
            "## []",
            "## [1.0\n### Added\n- x",
            "### Added\n- orphan bullet",
            "- orphan\n  ![](\n  ![alt](\"only flags\")",
            "## [1.0] - 2026-01-01\n- bullet before section\n### \n- empty heading",
            "## [1.0] - 2026-01-01\n### Added\n```\n## [2.0]\n- fenced\n```\n- real",
            "## [1.0]\n### Added\n- \n".repeat(200),
            "## [1.0] - 2026-01-01\n### Added\n- x\n  ![alt](file.mp4 \"aspect=0:0 aspect=abc duration=\")",
        )
        inputs.forEach { ChangelogParser.parse(it) }
        val fenced = ChangelogParser.parse(inputs[7])
        assertEquals(listOf("1.0"), fenced.releases.map { it.version })
        assertEquals(listOf("real"), fenced.releases[0].sections[0].entries.map { it.text })
        val badAspect = ChangelogParser.parse(inputs[9])
        assertNull(badAspect.releases[0].sections[0].entries[0].media?.aspect)
        assertNull(badAspect.releases[0].sections[0].entries[0].media?.duration)
    }

    @Test fun `version comparison`() {
        assertTrue(ChangelogVersion.compare("2.10", "2.8") > 0)
        assertEquals(0, ChangelogVersion.compare("3.0", "3.0.0"))
        assertTrue(ChangelogVersion.compare("3.0.4", "3.0.5") < 0)
        assertTrue(ChangelogVersion.compare("1.9.5", "1.9") > 0)
    }

    @Test fun `launch releases are those after the last seen version`() {
        val changelog = ChangelogParser.parse(
            """
            ## [3.1] - 2026-12-01
            ### Added
            - Future.
            ## [3.0.4] - 2026-11-21
            ### Added
            - Current.
            ## [3.0] - 2026-11-14
            ### Added
            - Previous.
            ## [2.14] - 2026-10-30
            ### Added
            - Older.
            """.trimIndent(),
        )
        assertEquals(listOf("3.0.4", "3.0"), changelog.releasesAfter("2.14", "3.0.4").map { it.version })
        assertEquals(listOf("3.0.4"), changelog.releasesAfter(null, "3.0.4").map { it.version })
        assertEquals(emptyList<String>(), changelog.releasesAfter("3.0.4", "3.0.4").map { it.version })
        assertEquals(listOf("3.0.4", "3.0", "2.14"), changelog.releasesUpTo("3.0.4").map { it.version })
    }

    @Test fun `launch sheet and full history never show versions newer than the running one`() {
        val changelog = ChangelogParser.parse(
            """
            ## [3.1] - 2026-12-01
            ### Added
            - Future.
            ## [3.0.4] - 2026-11-21
            ### Added
            - Current.
            ## [3.0] - 2026-11-14
            ### Added
            - Previous.
            """.trimIndent(),
        )
        // Running 3.0.4, last saw 3.0: only 3.0.4 (3.1 is written ahead of its release).
        assertEquals(listOf("3.0.4"), VoxReleaseNotes.releasesForLaunch(changelog, "3.0.4", "3.0").map { it.version })
        assertEquals(listOf("3.0.4", "3.0"), VoxReleaseNotes.releasesForHistory(changelog, "3.0.4").map { it.version })
        // Seen already, or a downgrade: nothing on launch.
        assertEquals(emptyList<String>(), VoxReleaseNotes.releasesForLaunch(changelog, "3.0.4", "3.0.4").map { it.version })
        assertEquals(emptyList<String>(), VoxReleaseNotes.releasesForLaunch(changelog, "3.0", "3.1").map { it.version })
        // Running a version between entries: the history stops at the last one at or below it.
        assertEquals(listOf("3.0"), VoxReleaseNotes.releasesForHistory(changelog, "3.0.2").map { it.version })
    }

    @Test fun `localized resource names fall back to English`() {
        assertEquals(
            listOf("CHANGELOG.de-DE", "CHANGELOG.de", "CHANGELOG.fr", "CHANGELOG"),
            ChangelogFiles.resourceNames(listOf("de-DE", "fr")),
        )
        assertEquals(listOf("CHANGELOG"), ChangelogFiles.resourceNames(listOf("en-US", "de")))
        assertEquals(
            listOf("CHANGELOG.zh-Hans-CN", "CHANGELOG.zh-Hans", "CHANGELOG.zh", "CHANGELOG"),
            ChangelogFiles.resourceNames(listOf("zh-Hans-CN")),
        )
    }

    @Test fun `display date`() {
        val release = ChangelogRelease("1.0", "2026-11-30", emptyList())
        assertEquals("Nov 30, 2026", release.displayDate(Locale.US))
        assertEquals("soon", ChangelogRelease("1.0", "soon", emptyList()).displayDate(Locale.US))
    }

    @Test fun `shipped Android changelog parses and is Android only`() {
        val file = generateSequence(java.io.File("").absoluteFile) { it.parentFile }
            .map { it.resolve("apps/android/CHANGELOG.android.md") }
            .firstOrNull { it.isFile } ?: error("apps/android/CHANGELOG.android.md not found")
        val changelog = ChangelogParser.parse(file.readText())
        assertTrue(changelog.releases.isNotEmpty())
        assertTrue(changelog.releases.none { it.version.equals("unreleased", ignoreCase = true) })
        val text = changelog.releases.flatMap { it.sections }.flatMap { it.entries }.joinToString("\n") { it.text }
        for (appleOnly in listOf("iPhone", "iPad", "Apple Watch", "Lock Screen", "Dynamic Island", "Shortcuts", "Mac")) {
            assertTrue("Android changelog mentions $appleOnly", !text.contains(appleOnly))
        }
    }
}
