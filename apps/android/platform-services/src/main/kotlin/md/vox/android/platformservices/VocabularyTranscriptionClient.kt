package md.vox.android.platformservices

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import md.vox.android.capturedomain.CustomVocabulary

/** The parts of [RecordingTranscriptionClient] that vocabulary correction builds on. */
interface TranscriptionSource {
    val states: StateFlow<Map<String, RecordingTranscriptionState>>
    fun process(sessionID: String, forceTranscription: Boolean)
    fun cancel(sessionID: String)
    fun clear(sessionID: String)
    fun markAddedToDraft(sessionID: String)
    fun save(sessionID: String, transcript: String, cleaned: String, metadata: TranscriptMetadata): Boolean
}

/** Session IDs whose transcript has not been through the vocabulary yet; survives process death. */
interface PendingVocabularyStore {
    fun load(): Set<String>
    fun save(sessionIDs: Set<String>)
}

/**
 * The transcription client the app uses. It applies the user's [CustomVocabulary] to each new
 * transcript exactly once and saves the result, so text already in history never changes when the
 * word list is edited.
 *
 * [RecordingTranscriptionClient] runs cleanup and enrichment itself, without a hook in between.
 * When a correction changes its transcript, both run again here on the corrected text and replace
 * the first result. Until that is saved the session stays FINALIZING without any text, so no
 * caller can deliver an uncorrected transcript.
 */
class VocabularyTranscriptionClient(
    private val source: TranscriptionSource,
    private val pendingStore: PendingVocabularyStore,
    private val vocabulary: () -> CustomVocabulary,
    private val cleanup: suspend (sessionID: String, transcript: String) -> String?,
    val usage: StateFlow<TranscriptionUsageState>,
    private val scope: CoroutineScope,
) {
    private val lock = Any()
    private var pending = pendingStore.load().intersect(source.states.value.keys)
    private val corrections = HashMap<String, Job>()
    private val mutableStates = MutableStateFlow(visibleStates())
    val states: StateFlow<Map<String, RecordingTranscriptionState>> = mutableStates.asStateFlow()

    init {
        scope.launch {
            source.states.collect { states ->
                publish()
                states.values.forEach { state ->
                    when (state.phase) {
                        RecordingTranscriptionPhase.COMPLETED -> correct(state)
                        RecordingTranscriptionPhase.DISCARDED -> setPending(state.sessionID, false)
                        else -> Unit
                    }
                }
            }
        }
    }

    /** [forceTranscription] transcribes even when the recording's Route keeps only the audio. */
    fun process(sessionID: String, forceTranscription: Boolean = false) {
        synchronized(lock) {
            if (source.states.value[sessionID]?.phase?.isTerminal != true) setPending(sessionID, true)
        }
        source.process(sessionID, forceTranscription)
        publish()
    }

    fun retryAll(sessionIDs: Collection<String>) = sessionIDs.forEach { process(it) }

    /** Stops recognition. A correction that already started still finishes. */
    fun cancel(sessionID: String) = source.cancel(sessionID)

    fun clear(sessionID: String): Unit = synchronized(lock) {
        corrections.remove(sessionID)?.cancel()
        source.clear(sessionID)
        setPending(sessionID, false)
    }

    fun markAddedToDraft(sessionID: String) = source.markAddedToDraft(sessionID)

    fun updateTranscriptDetails(
        sessionID: String,
        transcript: String,
        cleanedTranscript: String,
        title: String,
        tags: List<String>,
        category: String,
    ): Boolean = source.save(sessionID, transcript, cleanedTranscript, TranscriptMetadata(title, tags, category))

    private fun correct(state: RecordingTranscriptionState): Unit = synchronized(lock) {
        val sessionID = state.sessionID
        if (sessionID !in pending || sessionID in corrections) return
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                saveCorrection(state)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                // Show the transcript as recognized rather than hide it.
            }
            val current = currentCoroutineContext().job
            synchronized(lock) {
                // clear() may have dropped this correction and started the session over.
                if (corrections[sessionID] === current) {
                    corrections.remove(sessionID)
                    setPending(sessionID, false)
                }
            }
        }
        corrections[sessionID] = job
        job.start()
    }

    private suspend fun saveCorrection(state: RecordingTranscriptionState) {
        val recognized = state.transcript ?: return
        val transcript = vocabulary().apply(recognized)
        if (transcript == recognized) return
        val cleaned = cleanup(state.sessionID, transcript)?.takeIf { it.isNotBlank() && it != transcript }
        // As in the first pass, speaker labels never become a title or tag.
        val plain = if (state.speakerCount > 0) transcript.replace(SPEAKER_LABEL, "") else transcript
        currentCoroutineContext().ensureActive()
        source.save(state.sessionID, transcript, cleaned.orEmpty(), DeterministicTranscriptEnrichment.enrich(cleaned ?: plain))
    }

    private fun setPending(sessionID: String, isPending: Boolean) = synchronized(lock) {
        val next = if (isPending) pending + sessionID else pending - sessionID
        if (next != pending) {
            pending = next
            pendingStore.save(next)
        }
        publish()
    }

    private fun publish() = synchronized(lock) { mutableStates.value = visibleStates() }

    private fun visibleStates() = source.states.value.mapValues { (sessionID, state) ->
        if (sessionID !in pending || state.phase !in UNCORRECTED_PHASES) return@mapValues state
        state.copy(
            phase = RecordingTranscriptionPhase.FINALIZING,
            completedAtEpochMillis = null,
            transcript = null,
            cleanedTranscript = null,
            title = null,
            tags = emptyList(),
            category = null,
        )
    }

    companion object {
        private val UNCORRECTED_PHASES = setOf(RecordingTranscriptionPhase.FINALIZING, RecordingTranscriptionPhase.COMPLETED)
        private val SPEAKER_LABEL = Regex("(?m)^Speaker \\d+: ")

        @Volatile private var shared: VocabularyTranscriptionClient? = null

        fun get(context: Context): VocabularyTranscriptionClient = shared ?: synchronized(this) {
            shared ?: create(context.applicationContext).also { shared = it }
        }

        private fun create(context: Context): VocabularyTranscriptionClient {
            val client = RecordingTranscriptionClient.get(context)
            val audio = AudioCaptureClient(context)
            return VocabularyTranscriptionClient(
                source = RecordingTranscriptionSource(client),
                pendingStore = CustomVocabularyStore.pendingSessions(context),
                vocabulary = { CustomVocabularyStore.load(context) },
                cleanup = { sessionID, transcript ->
                    audio.frozenPreset(sessionID)?.let { preset ->
                        LocalIntelligenceProcessor.get(context).process(transcript, preset, isVoiceCapture = true)
                    }?.processedText
                },
                usage = client.usage,
                scope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
            )
        }
    }
}

private class RecordingTranscriptionSource(private val client: RecordingTranscriptionClient) : TranscriptionSource {
    override val states get() = client.states
    override fun process(sessionID: String, forceTranscription: Boolean) = client.process(sessionID, forceTranscription)
    override fun cancel(sessionID: String) = client.cancel(sessionID)
    override fun clear(sessionID: String) = client.clear(sessionID)
    override fun markAddedToDraft(sessionID: String) = client.markAddedToDraft(sessionID)
    override fun save(sessionID: String, transcript: String, cleaned: String, metadata: TranscriptMetadata) =
        client.updateTranscriptDetails(sessionID, transcript, cleaned, metadata.title, metadata.tags, metadata.category)
}
