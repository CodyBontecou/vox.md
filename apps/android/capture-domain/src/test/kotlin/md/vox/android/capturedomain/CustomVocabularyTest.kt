package md.vox.android.capturedomain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Ports iOS CustomVocabularyTests; expected strings are the iOS outputs, byte for byte. */
class CustomVocabularyTest {
    private val voxMD = CustomVocabulary(listOf(CustomVocabularyEntry(term = "vox.md", variants = listOf("Fox MD", "box dot"))))

    @Test fun replacesEachVariantCaseInsensitively() {
        assertEquals("I love vox.md.", voxMD.apply("I love Fox MD."))
        assertEquals("open vox.md and vox.md", voxMD.apply("open fox md and BOX DOT"))
    }

    @Test fun toleratesAnyWhitespaceBetweenVariantWords() {
        assertEquals("vox.md works", voxMD.apply("Fox \n MD works"))
    }

    @Test fun onlyReplacesWholeWords() {
        val v = CustomVocabulary(listOf(CustomVocabularyEntry(term = "Kubernetes", variants = listOf("cooper"))))
        assertEquals("Coopers and cooper's Kubernetes", v.apply("Coopers and cooper's cooper"))
    }

    @Test fun longestVariantWinsAndReplacementsAreNotReapplied() {
        val v = CustomVocabulary(listOf(
            CustomVocabularyEntry(term = "Obsidian", variants = listOf("obsidian")),
            CustomVocabularyEntry(term = "Obsidian Sync", variants = listOf("obsidian sink")),
            CustomVocabularyEntry(term = "the sink", variants = listOf("thesync")),
        ))
        assertEquals("Obsidian Sync and Obsidian", v.apply("obsidian sink and obsidian"))
        assertEquals("the sink", v.apply("thesync"))
    }

    @Test fun variantsWithRegexCharactersAreLiteral() {
        val v = CustomVocabulary(listOf(CustomVocabularyEntry(term = "C#", variants = listOf("see sharp", "c.sharp"))))
        assertEquals("I write C#, not cXsharp", v.apply("I write see sharp, not cXsharp"))
        assertEquals("C#", v.apply("c.sharp"))
    }

    @Test fun emptyVocabularyLeavesTextUnchanged() {
        assertTrue(CustomVocabulary.EMPTY.isEmpty)
        assertEquals("Fox MD", CustomVocabulary.EMPTY.apply("Fox MD"))
        val blank = CustomVocabulary(listOf(CustomVocabularyEntry(term = "  ", variants = listOf("Fox MD"))))
        assertTrue(blank.isEmpty)
        assertEquals("Fox MD", blank.apply("Fox MD"))
    }

    @Test fun normalizationCollapsesWhitespaceDedupesAndDropsTerm() {
        val e = CustomVocabularyEntry(term = "vox.md", variants = listOf("  Fox   MD ", "fox md", "vox.md", "", "x".repeat(121)))
        assertEquals(listOf("Fox MD"), e.normalizedVariants)
        assertEquals(listOf("vox.md"), CustomVocabularyEntry(term = "Vox.md", variants = listOf("vox.md")).normalizedVariants)
    }

    @Test fun mergeCombinesVariantsForTheSameTerm() {
        val merged = voxMD.merge(listOf(
            CustomVocabularyEntry(term = "VOX.MD", variants = listOf("fox md", "Vox MD", "vox.md")),
            CustomVocabularyEntry(term = "Parakeet", variants = listOf("parrot kit")),
        )).vocabulary
        assertEquals(2, merged.entries.size)
        assertEquals("vox.md", merged.entries[0].term)
        assertEquals(listOf("Fox MD", "box dot", "Vox MD"), merged.entries[0].variants)
        assertEquals("Parakeet", merged.entries[1].term)
    }

    @Test fun mergeReportsAddedUpdatedAndSkippedAtTheLimit() {
        val first = voxMD.merge(listOf(
            CustomVocabularyEntry(term = "vox.md", variants = listOf("Vox MD")),
            CustomVocabularyEntry(term = "Parakeet", variants = listOf("parrot kit")),
        ))
        assertEquals(CustomVocabularyMergeSummary(added = 1, updated = 1, skippedAtLimit = 0), first.summary)

        val full = CustomVocabulary((0 until CustomVocabulary.MAXIMUM_ENTRY_COUNT).map {
            CustomVocabularyEntry(term = "term$it", variants = listOf("variant$it"))
        })
        val atLimit = full.merge(listOf(
            CustomVocabularyEntry(term = "TERM0", variants = listOf("another")),
            CustomVocabularyEntry(term = "new one", variants = listOf("new")),
            CustomVocabularyEntry(term = "new two", variants = listOf("two")),
        ))
        assertEquals(CustomVocabularyMergeSummary(added = 0, updated = 1, skippedAtLimit = 2), atLimit.summary)
        assertEquals(CustomVocabulary.MAXIMUM_ENTRY_COUNT, atLimit.vocabulary.entries.size)
    }

    @Test fun replacerIsNullWhenEmptyAndMatchesApplyWhenReused() {
        assertNull(CustomVocabulary.EMPTY.replacer())
        val replacer = voxMD.replacer()!!
        for (text in listOf("I love Fox MD.", "box dot and fox md", "nothing here", "")) {
            assertEquals(voxMD.apply(text), replacer.apply(text))
        }
        assertEquals("open Fox", replacer.apply("open Fox"))
        assertEquals("open vox.md", replacer.apply("open Fox MD"))
    }

    @Test fun exportedCSVRoundTrips() {
        val v = CustomVocabulary(listOf(
            CustomVocabularyEntry(term = "vox.md", variants = listOf("Fox MD", "box dot")),
            CustomVocabularyEntry(term = "Smith, Jones & Co", variants = listOf("smith jones", "say \"hi\"")),
            CustomVocabularyEntry(term = "https://vox.md", variants = listOf("vox md dot com")),
            CustomVocabularyEntry(term = "A -> B", variants = listOf("a to b")),
        ))
        val csv = v.exportCSV()
        assertTrue(csv.startsWith("term,heard as\nvox.md,Fox MD,box dot\n"))
        assertEquals(
            "term,heard as\nvox.md,Fox MD,box dot\n\"Smith, Jones & Co\",smith jones,\"say \"\"hi\"\"\"\n" +
                "\"https://vox.md\",vox md dot com\n\"A -> B\",a to b\n",
            csv,
        )
        val parsed = CustomVocabulary.parse(csv)
        assertEquals(v.entries.map { it.term }, parsed.map { it.term })
        assertEquals(v.entries.map { it.variants }, parsed.map { it.variants })
    }

    @Test fun parsesHandWrittenPlainText() {
        val text = "﻿# My words\nvox.md: Fox MD, box dot\n\nFox M D, voks -> vox.md\nParakeet,parrot kit\nhttps://example.com,example dot com"
        val parsed = CustomVocabulary.parse(text)
        assertEquals(listOf("vox.md", "vox.md", "Parakeet", "https://example.com"), parsed.map { it.term })
        assertEquals(
            listOf(listOf("Fox MD", "box dot"), listOf("Fox M D", "voks"), listOf("parrot kit"), listOf("example dot com")),
            parsed.map { it.variants },
        )
    }

    @Test fun importDecodesUtf8AndFallsBackToLatin1() {
        val text = "Café,caffay\nMüller,miller"
        for (charset in listOf(Charsets.UTF_8, Charsets.ISO_8859_1)) {
            val parsed = CustomVocabulary.parse(CustomVocabulary.decode(text.toByteArray(charset)))
            assertEquals(charset.name(), listOf("Café", "Müller"), parsed.map { it.term })
        }
    }
}
