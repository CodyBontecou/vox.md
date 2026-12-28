package md.vox.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.lang.reflect.Proxy
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.capturedomain.CaptureSubmitResult
import md.vox.android.capturedomain.CaptureWatchOutputMode
import md.vox.android.capturedomain.CustomVocabulary
import md.vox.android.capturedomain.CustomVocabularyEntry
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.PendingVocabularyStore
import md.vox.android.platformservices.RecordingPresetSnapshotCodec
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.RecordingTranscriptionState
import md.vox.android.platformservices.TranscriptMetadata
import md.vox.android.platformservices.TranscriptionSource
import md.vox.android.platformservices.TranscriptionUsageState
import md.vox.android.platformservices.VocabularyTranscriptionClient
import md.vox.android.platformservices.UnlimitedAccessRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The Wear route, the voice keyboard and its Routes deliver what [VocabularyTranscriptionClient] shows them. */
@RunWith(AndroidJUnit4::class)
class VocabularyDeliveryInstrumentationTest {
    @get:Rule val paidAccess = PaidAccessRule()

    private val context: Context get() = ApplicationProvider.getApplicationContext()
    private val audio get() = AudioCaptureClient(context)
    private val source = RecognizedText("open Fox MD")

    @After
    fun cleanUp() {
        PendingVoiceTextStore.clear(context)
        audio.deleteRecording(SESSION_ID)
    }

    @Test
    fun wearDeliverySubmitsTheCorrectedTranscript() {
        assertEquals("open vox.md", deliverFromWear(VOCABULARY))
    }

    @Test
    fun wearDeliveryWithAnEmptyVocabularySubmitsTheRecognizedText() {
        assertEquals("open Fox MD", deliverFromWear(CustomVocabulary.EMPTY))
    }

    /** Watch capture is part of the paid plans: without one nothing is transcribed or submitted. */
    @Test
    fun wearDeliveryWaitsForPaidAccessAndKeepsTheAudio() {
        UnlimitedAccessRegistry.update(hasUnlimitedAccess = false)
        var result: WearTranscriptDeliveryResult? = null
        val submitted = submittedText { repository ->
            result = WearTranscriptDelivery(context, repository, audio, client(VOCABULARY)).deliver(SESSION_ID, 1)
        }
        assertNull(submitted)
        assertEquals(WearTranscriptDeliveryResult.Failed("paidAccessRequired"), result)
        assertTrue(source.states.value.isEmpty())
        assertTrue(audio.recordings().any { it.sessionID == SESSION_ID })
        // Paid: the same recording delivers.
        UnlimitedAccessRegistry.update(hasUnlimitedAccess = true)
        assertEquals("open vox.md", deliverFromWear(VOCABULARY))
    }

    @Test
    fun keyboardInsertsAndPreservesTheCorrectedTranscript() {
        val client = client(VOCABULARY)
        client.process(SESSION_ID)
        val text = client.states.value.getValue(SESSION_ID).preferredTranscript.orEmpty()
        var inserted: String? = null
        KeyboardVoiceCommitPolicy.commitOrPreserve(context, audio, client, SESSION_ID, text) { inserted = it; false }
        assertEquals("open vox.md", inserted)
        assertEquals("open vox.md", PendingVoiceTextStore.read(context))
    }

    @Test
    fun keyboardRouteDeliverySubmitsTheCorrectedTranscript() {
        val submitted = submittedText { repository ->
            KeyboardRouteDelivery(context, repository, audio, client(VOCABULARY)).deliver(SESSION_ID)
        }
        assertEquals("open vox.md", submitted)
    }

    private fun deliverFromWear(vocabulary: CustomVocabulary) = submittedText { repository ->
        WearTranscriptDelivery(context, repository, audio, client(vocabulary)).deliver(SESSION_ID, 1)
    }

    /** What [deliver] hands to the capture pipeline for a finished one-chunk recording. */
    private fun submittedText(deliver: suspend (CaptureRepository) -> Unit): String? {
        val chunks = File(context.cacheDir, "vocabulary-wear").apply { deleteRecursively(); mkdirs() }
        File(chunks, "chunk-000000.pcm").writeBytes(ByteArray(3_200))
        assertTrue(
            audio.importWearRecording(
                SESSION_ID, 1_700_000_000_000, 100, 1, chunks,
                RecordingPresetSnapshotCodec.encode(preset()).toByteArray(),
            ),
        )
        chunks.deleteRecursively()
        var submitted: String? = null
        val repository = Proxy.newProxyInstance(
            CaptureRepository::class.java.classLoader, arrayOf(CaptureRepository::class.java),
        ) { _, method, arguments ->
            if (method.name == "entryTemplates") return@newProxyInstance emptyList<Any>()
            check(method.name == "submitRecording") { method.name }
            submitted = arguments[0] as String
            CaptureSubmitResult.SavedForRetry(SESSION_ID, "test")
        } as CaptureRepository
        runBlocking { deliver(repository) }
        return submitted
    }

    private fun client(vocabulary: CustomVocabulary) = VocabularyTranscriptionClient(
        source = source,
        pendingStore = object : PendingVocabularyStore {
            override fun load() = emptySet<String>()
            override fun save(sessionIDs: Set<String>) = Unit
        },
        vocabulary = { vocabulary },
        cleanup = { _, _ -> null },
        usage = MutableStateFlow(TranscriptionUsageState(0)),
        scope = CoroutineScope(Dispatchers.Unconfined),
    )

    private fun preset() = CapturePreset(
        id = "94949494-9494-4949-8949-949494949494",
        name = "Watch transcript",
        symbol = "waveform",
        revision = 1,
        logicalFolder = "Watch",
        noteNameTemplate = "watch-{id}.md",
        metadataFields = emptyList(),
        audioSaveMode = CaptureAudioSaveMode.OFF,
        watchOutputMode = CaptureWatchOutputMode.TRANSCRIBE_AND_CAPTURE,
    )

    /** Stands in for speech recognition: every session completes with [text]. */
    private class RecognizedText(private val text: String) : TranscriptionSource {
        override val states = MutableStateFlow(emptyMap<String, RecordingTranscriptionState>())
        override fun process(sessionID: String, forceTranscription: Boolean) {
            states.value += sessionID to RecordingTranscriptionState(sessionID, RecordingTranscriptionPhase.COMPLETED, transcript = text)
        }
        override fun cancel(sessionID: String) = Unit
        override fun clear(sessionID: String) { states.value -= sessionID }
        override fun markAddedToDraft(sessionID: String) = Unit
        override fun save(sessionID: String, transcript: String, cleaned: String, metadata: TranscriptMetadata): Boolean {
            states.value += sessionID to states.value.getValue(sessionID).copy(transcript = transcript)
            return true
        }
    }

    private companion object {
        const val SESSION_ID = "95959595-9595-4959-8959-959595959595"
        val VOCABULARY = CustomVocabulary(listOf(CustomVocabularyEntry(term = "vox.md", variants = listOf("Fox MD"))))
    }
}
