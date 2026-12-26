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

/**
 * Recordings that belong to a Route picked in the keyboard, from the moment they start.
 * [KeyboardRouteDelivery] is their only consumer: without the claim an open Capture screen would
 * take the finished transcript as its own and write it a second time. A claim is released only
 * when nothing was queued, and it survives the process so [resume] can finish the take.
 */
internal class KeyboardRouteClaims private constructor(context: Context) {
    private val appContext = context.applicationContext
    private val preferences =
        appContext.getSharedPreferences(VoxInputMethodService.SETTINGS_FILE, Context.MODE_PRIVATE)
    private val mutableSessionIDs = MutableStateFlow(preferences.getStringSet(KEY, null).orEmpty().toSet())
    val sessionIDs: StateFlow<Set<String>> = mutableSessionIDs.asStateFlow()

    fun claim(sessionID: String) = store { it + sessionID }

    fun release(sessionID: String) = store { it - sessionID }

    /** Delivers takes whose keyboard went away before handing them over, and forgets settled ones. */
    fun resume() {
        if (sessionIDs.value.isEmpty()) return
        val recordings = AudioCaptureClient(appContext).recordings().mapNotNull { it.sessionID }.toSet()
        val transcriptions = RecordingTranscriptionClient.get(appContext).states.value
        val recording = RecordingStatusRegistry.status.value.takeIf { it.isActive }?.sessionID
        for (sessionID in sessionIDs.value) when {
            sessionID == recording -> Unit
            sessionID !in recordings || transcriptions[sessionID]?.addedToDraft == true -> release(sessionID)
            else -> KeyboardRouteDeliveryWorker.enqueue(appContext, sessionID)
        }
    }

    @Synchronized
    private fun store(change: (Set<String>) -> Set<String>) {
        val next = change(mutableSessionIDs.value)
        if (next == mutableSessionIDs.value) return
        // commit: the claim has to be on disk before the recording can finish.
        preferences.edit().putStringSet(KEY, next).commit()
        mutableSessionIDs.value = next
    }

    companion object {
        private const val KEY = "keyboard.voice.routeTakes.v1"

        @Volatile private var shared: KeyboardRouteClaims? = null

        fun get(context: Context): KeyboardRouteClaims = shared ?: synchronized(this) {
            shared ?: KeyboardRouteClaims(context).also { shared = it }
        }
    }
}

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
