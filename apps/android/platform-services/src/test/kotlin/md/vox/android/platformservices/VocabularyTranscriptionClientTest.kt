package md.vox.android.platformservices

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import md.vox.android.capturedomain.CustomVocabulary
import md.vox.android.capturedomain.CustomVocabularyEntry
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureProcessingMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class VocabularyTranscriptionClientTest {
    private val id = "abababab-abab-4bab-8bab-abababababab"
    private val source = FakeSource()
    private val pending = FakePending()
    private var vocabulary = words("vox.md" to "Fox MD")
    private val cleanupInputs = mutableListOf<String>()
    private var cleanup: suspend (String) -> String? = { null }

    private fun client() = VocabularyTranscriptionClient(
        source = source,
        pendingStore = pending,
        vocabulary = { vocabulary },
        cleanup = { _, text -> cleanupInputs += text; cleanup(text) },
        usage = MutableStateFlow(TranscriptionUsageState(0)),
        scope = CoroutineScope(Dispatchers.Unconfined),
    )

    @Test fun correctsTheTranscriptBeforeCleanupAndEnrichmentAndSavesItOnce() {
        cleanup = { "$it Cleaned." }
        val client = client()
        client.process(id)
        source.complete(id, "Fox MD deadline", cleaned = "Fox MD deadline Cleaned.")

        assertEquals(listOf("vox.md deadline"), cleanupInputs)
        val state = client.states.value.getValue(id)
        assertEquals(RecordingTranscriptionPhase.COMPLETED, state.phase)
        assertEquals("vox.md deadline", state.transcript)
        assertEquals("vox.md deadline Cleaned.", state.preferredTranscript)
        assertEquals("vox.md deadline Cleaned.", state.title)
        assertEquals("Tasks", state.category)
        assertEquals(1, source.saves)
        assertEquals(state, source.states.value.getValue(id))
        assertTrue(pending.ids.isEmpty())
    }

    @Test fun savedCorrectionIsReusedWhenTheReviewedTextIsSent() {
        cleanup = { "$it Cleaned." }
        val client = client()
        client.process(id)
        source.complete(id, "open Fox MD", cleaned = "open Fox MD Cleaned.")
        val preset = CapturePreset(id = id, name = "Test", symbol = "sparkles", revision = 1, logicalFolder = "Inbox",
            noteNameTemplate = "capture-{id}", metadataFields = emptyList(), processingEnabled = true,
            processingMode = CaptureProcessingMode.CUSTOM, customProcessingInstruction = "Clean up")
        val submitted = client.states.value.getValue(id).preferredTranscript!!
        // The repository reads the unwrapped client's state.
        assertNotNull(reusableRecordingProcessing(source.states.value[id], preset, submitted, preset))
    }

    @Test fun staysFinalizingWithoutTextUntilTheCorrectionIsSaved() {
        val gate = CompletableDeferred<String?>()
        cleanup = { gate.await() }
        val client = client()
        client.process(id)
        source.complete(id, "Fox MD")

        val held = client.states.value.getValue(id)
        assertEquals(RecordingTranscriptionPhase.FINALIZING, held.phase)
        assertNull(held.preferredTranscript)
        assertNull(held.title)
        gate.complete(null)
        assertEquals("vox.md", client.states.value.getValue(id).preferredTranscript)
    }

    @Test fun emptyVocabularyLeavesTheResultUntouched() {
        vocabulary = CustomVocabulary.EMPTY
        val client = client()
        client.process(id)
        source.complete(id, "Fox MD", cleaned = "Fox MD.")
        assertSame(source.states.value.getValue(id), client.states.value.getValue(id))
        assertEquals("Fox MD.", client.states.value.getValue(id).preferredTranscript)
        assertEquals(0, source.saves)
        assertTrue(cleanupInputs.isEmpty())
    }

    @Test fun editingTheWordListNeverChangesFinishedTranscripts() {
        source.complete(id, "Fox MD from last week")
        val client = client()
        vocabulary = words("vox.md" to "Fox MD", "last month" to "last week")
        client.process(id)
        client.markAddedToDraft(id)
        assertEquals("Fox MD from last week", client.states.value.getValue(id).transcript)
        assertEquals(0, source.saves)
    }

    @Test fun aCorrectedTranscriptIsNotCorrectedAgain() {
        // The output of the first entry is what the second one listens for.
        vocabulary = words("alpha" to "beta", "gamma" to "alpha")
        val client = client()
        client.process(id)
        source.complete(id, "beta")
        client.markAddedToDraft(id)
        client.process(id)
        assertEquals("alpha", client().states.value.getValue(id).transcript)
        assertEquals("alpha", client.states.value.getValue(id).transcript)
        assertEquals(1, source.saves)
    }

    @Test fun finishesACorrectionInterruptedByProcessDeath() {
        source.complete(id, "Fox MD")
        pending.ids = setOf(id, "gone")
        assertEquals("vox.md", client().states.value.getValue(id).transcript)
        assertTrue(pending.ids.isEmpty() || pending.ids == setOf("gone"))
    }

    @Test fun failedCleanupStillShowsTheTranscript() {
        cleanup = { error("model") }
        val client = client()
        client.process(id)
        source.complete(id, "Fox MD")
        assertEquals(RecordingTranscriptionPhase.COMPLETED, client.states.value.getValue(id).phase)
    }

    @Test fun passesForcedTranscriptionToTheRecognizer() {
        val client = client()
        client.process(id)
        assertFalse(source.forced)
        client.process(id, forceTranscription = true)
        assertTrue(source.forced)
    }

    @Test fun anAudioOnlyRecordingCompletesWithoutATranscript() {
        val client = client()
        client.process(id)
        source.completeAudioOnly(id)
        val state = client.states.value.getValue(id)
        assertEquals(RecordingTranscriptionPhase.COMPLETED, state.phase)
        assertTrue(state.audioOnly)
        assertNull(state.transcript)
        assertEquals(0, source.saves)
        assertTrue(pending.ids.isEmpty())
    }

    @Test fun clearingDuringACorrectionDropsIt() {
        val gate = CompletableDeferred<String?>()
        cleanup = { gate.await() }
        val client = client()
        client.process(id)
        source.complete(id, "Fox MD")
        client.clear(id)
        gate.complete(null)
        assertNull(client.states.value[id])
        assertEquals(0, source.saves)
        assertTrue(pending.ids.isEmpty())
    }

    @Test fun speakerLabelsStayInTheTranscriptButOutOfTheTitle() {
        val client = client()
        client.process(id)
        source.complete(id, "Speaker 1: Fox MD\n\nSpeaker 2: yes", speakers = 2)
        val state = client.states.value.getValue(id)
        assertEquals("Speaker 1: vox.md\n\nSpeaker 2: yes", state.transcript)
        assertEquals("vox.md", state.title)
    }

    private fun words(vararg pairs: Pair<String, String>) =
        CustomVocabulary(pairs.map { (term, variant) -> CustomVocabularyEntry(term = term, variants = listOf(variant)) })

    private class FakePending : PendingVocabularyStore {
        var ids = emptySet<String>()
        override fun load() = ids
        override fun save(sessionIDs: Set<String>) { ids = sessionIDs }
    }

    private class FakeSource : TranscriptionSource {
        override val states = MutableStateFlow(emptyMap<String, RecordingTranscriptionState>())
        var saves = 0
        fun complete(id: String, transcript: String, cleaned: String? = null, speakers: Int = 0) = put(
            RecordingTranscriptionState(id, RecordingTranscriptionPhase.COMPLETED, transcript = transcript,
                cleanedTranscript = cleaned, title = transcript, speakerCount = speakers),
        )
        private fun put(state: RecordingTranscriptionState) { states.value += state.sessionID to state }
        var forced = false
        fun completeAudioOnly(id: String) =
            put(RecordingTranscriptionState(id, RecordingTranscriptionPhase.COMPLETED, audioOnly = true))
        override fun process(sessionID: String, forceTranscription: Boolean) {
            forced = forceTranscription
            if (states.value[sessionID]?.phase?.isTerminal != true) put(RecordingTranscriptionState(sessionID))
        }
        override fun cancel(sessionID: String) = Unit
        override fun clear(sessionID: String) { states.value -= sessionID }
        override fun markAddedToDraft(sessionID: String) = put(states.value.getValue(sessionID).copy(addedToDraft = true))
        override fun save(sessionID: String, transcript: String, cleaned: String, metadata: TranscriptMetadata): Boolean {
            val present = states.value[sessionID] ?: return false
            saves++
            put(present.copy(transcript = transcript, cleanedTranscript = cleaned.takeIf(String::isNotBlank),
                title = metadata.title, tags = metadata.tags, category = metadata.category))
            return true
        }
    }
}
