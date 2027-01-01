package md.vox.android

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.LiveSpeechState
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.platformservices.RecordingStatusRegistry
import md.vox.android.platformservices.RecordingTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionState

/** Where the claims are kept; a fake stands in for it in unit tests. */
internal interface KeyboardClaimStorage {
    fun read(key: String): Set<String>

    /** Returns once the set is on disk: a claim has to outlive the process before the recording can finish. */
    fun write(key: String, value: Set<String>)
}

private class PreferencesClaimStorage(context: Context) : KeyboardClaimStorage {
    private val preferences =
        context.getSharedPreferences(VoxInputMethodService.SETTINGS_FILE, Context.MODE_PRIVATE)

    override fun read(key: String): Set<String> = preferences.getStringSet(key, null).orEmpty().toSet()

    override fun write(key: String, value: Set<String>) {
        preferences.edit().putStringSet(key, value).commit()
    }
}

/**
 * Recordings the keyboard owns, from the moment they start: takes that belong to a Route picked in
 * the keyboard, and "Type here" takes whose words the keyboard commits into the text field itself.
 * [KeyboardRouteDelivery] is the only consumer of the first, the keyboard of the second: without a
 * claim an open Capture screen would take the finished transcript as its own and add or send the
 * same words a second time. A Route claim is released only when nothing was queued, and survives the
 * process so [resume] can finish the take. A "Type here" claim has no one to finish it once the
 * process is gone, so a new process starts without them. [resume] runs whenever a recording changes
 * phase, also while the keyboard is still transcribing, so it must leave them alone.
 */
internal class KeyboardRouteClaims internal constructor(
    private val storage: KeyboardClaimStorage,
    private val enqueueDelivery: (String) -> Unit = {},
    private val takes: () -> KeyboardTakes = { KeyboardTakes() },
) {
    private var route = storage.read(KEY)
    // A "Type here" take needs the keyboard of this process to finish it, so none outlives the process.
    private var typeHere = emptySet<String>().also { if (storage.read(TYPE_HERE_KEY).isNotEmpty()) storage.write(TYPE_HERE_KEY, it) }
    private val mutableSessionIDs = MutableStateFlow(route + typeHere)

    /** Every take the keyboard owns: Route takes and "Type here" takes. Capture must not touch them. */
    val sessionIDs: StateFlow<Set<String>> = mutableSessionIDs.asStateFlow()

    private constructor(context: Context) : this(
        PreferencesClaimStorage(context.applicationContext),
        { sessionID -> KeyboardRouteDeliveryWorker.enqueue(context.applicationContext, sessionID) },
        {
            val appContext = context.applicationContext
            KeyboardTakes(
                recordings = AudioCaptureClient(appContext).recordings().mapNotNull { it.sessionID }.toSet(),
                addedToDraft = RecordingTranscriptionClient.get(appContext).states.value
                    .filterValues { it.addedToDraft }.keys,
                recording = RecordingStatusRegistry.status.value.takeIf { it.isActive }?.sessionID,
            )
        },
    )

    fun claim(sessionID: String) = update { route = route + sessionID }

    /** A "Type here" take: the keyboard commits its text itself, so Capture must not add it again. */
    fun claimTypeHere(sessionID: String) = update { typeHere = typeHere + sessionID }

    fun release(sessionID: String) = update {
        route = route - sessionID
        typeHere = typeHere - sessionID
    }

    /** Delivers takes whose keyboard went away before handing them over, and forgets settled ones. */
    fun resume() {
        if (sessionIDs.value.isEmpty()) return
        val current = takes()
        for (sessionID in route) when {
            sessionID == current.recording -> Unit
            sessionID !in current.recordings || sessionID in current.addedToDraft -> release(sessionID)
            else -> enqueueDelivery(sessionID)
        }
    }

    @Synchronized
    private fun update(change: () -> Unit) {
        val (oldRoute, oldTypeHere) = route to typeHere
        change()
        if (route != oldRoute) storage.write(KEY, route)
        if (typeHere != oldTypeHere) storage.write(TYPE_HERE_KEY, typeHere)
        mutableSessionIDs.value = route + typeHere
    }

    companion object {
        internal const val KEY = "keyboard.voice.routeTakes.v1"
        internal const val TYPE_HERE_KEY = "keyboard.voice.typeHereTakes.v1"

        @Volatile private var shared: KeyboardRouteClaims? = null

        fun get(context: Context): KeyboardRouteClaims = shared ?: synchronized(this) {
            shared ?: KeyboardRouteClaims(context).also { shared = it }
        }
    }
}

/** What [KeyboardRouteClaims.resume] needs to know about the recordings on the device. */
internal data class KeyboardTakes(
    val recordings: Set<String> = emptySet(),
    val addedToDraft: Set<String> = emptySet(),
    val recording: String? = null,
)

/** What the Capture screen may see of the current recording. */
internal data class CaptureScreenRecording(
    val status: RecordingStatus,
    val transcription: RecordingTranscriptionState?,
    val liveSpeech: LiveSpeechState?,
)

/**
 * A claimed take shows only that it is recording, so it can be stopped. Its words and its result
 * stay out of the composer.
 */
internal fun captureScreenRecording(
    status: RecordingStatus,
    transcription: RecordingTranscriptionState?,
    liveSpeech: LiveSpeechState?,
    claimed: Set<String>,
): CaptureScreenRecording = if (status.sessionID in claimed) {
    CaptureScreenRecording(if (status.isActive) status else RecordingStatus(), null, null)
} else {
    CaptureScreenRecording(status, transcription, liveSpeech?.takeIf { it.sessionID == status.sessionID })
}
