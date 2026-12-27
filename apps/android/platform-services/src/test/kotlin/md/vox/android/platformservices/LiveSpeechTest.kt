package md.vox.android.platformservices

import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CustomVocabulary
import md.vox.android.capturedomain.CustomVocabularyEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveSpeechTest {
    @Test fun mergesCommittedAndPartialTextWithoutSyntheticContent() {
        assertEquals("already final still speaking", mergeLiveSpeechText("already final", "still speaking"))
        assertEquals("still speaking", mergeLiveSpeechText("", "still speaking"))
        assertEquals("already final", mergeLiveSpeechText("already final", ""))
    }

    @Test fun vocabularyCorrectsCommittedAndPartialPreviewText() {
        val state = LiveSpeechState("s", LiveSpeechPhase.LISTENING, committedText = "open fox md", partialText = "then Fox MD")
        val vocabulary = CustomVocabulary(listOf(CustomVocabularyEntry(term = "vox.md", variants = listOf("Fox MD"))))
        assertEquals("open vox.md then vox.md", state.corrected(vocabulary.replacer()).displayText)
        assertSame(state, state.corrected(CustomVocabulary.EMPTY.replacer()))
    }

    @Test fun anAudioOnlyRouteGetsNoLiveTranscript() {
        val route = CapturePreset(id = "r", name = "Test", symbol = "sparkles", revision = 1, logicalFolder = "Inbox",
            noteNameTemplate = "capture-{id}", metadataFields = emptyList())
        assertTrue(allowsLiveSpeech(route))
        assertTrue(allowsLiveSpeech(null))
        assertFalse(allowsLiveSpeech(route.copy(transcriptionEnabled = false)))
    }
}
