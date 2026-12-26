package md.vox.android

import android.content.Context
import android.os.SystemClock
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.mapNotNull
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CaptureEntryTemplate
import md.vox.android.capturedomain.CaptureLocationOutcome
import md.vox.android.capturedomain.CaptureLocationUnavailableReason
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.capturedomain.CaptureSubmitResult
import md.vox.android.capturedomain.forAudioOnlyDelivery
import md.vox.android.capturedomain.resolvingEntryTemplate
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.VocabularyTranscriptionClient

/** How a "Send to <Route>" take ended. The recording stays in Vox.md in every case. */
internal enum class KeyboardRouteOutcome {
    DELIVERED,
    /** Durably queued; [CaptureDrainWorker] finishes it. */
    SAVED_FOR_RETRY,
    /** Durably queued until the person unlocks more captures. */
    LIMIT_REACHED,
    /** Durably queued until the person picks the folder again. */
    FOLDER_ACCESS,
    DESTINATION_REQUIRED,
    ACCESS_ENDED,
    /** Nothing was queued; the recording can be sent from Vox.md. */
    NOT_SENT,
    ;

    val wasQueued: Boolean get() = this in setOf(DELIVERED, SAVED_FOR_RETRY, LIMIT_REACHED, FOLDER_ACCESS)
}

/**
 * Transcribes a finished keyboard take and submits it through the capture pipeline with the Route
 * frozen when recording started. The recording ID is the capture's request ID, so running it
 * again never writes a second note.
 */
internal class KeyboardRouteDelivery(
    context: Context,
    private val repository: CaptureRepository,
    private val audioClient: AudioCaptureClient = AudioCaptureClient(context),
    private val transcriptionClient: VocabularyTranscriptionClient = VocabularyTranscriptionClient.get(context),
) {
    private val appContext = context.applicationContext

    /** Null when nothing could be stored yet and another attempt may work. */
    suspend fun deliver(recordingID: String): KeyboardRouteOutcome? {
        if (!awaitRecording(recordingID)) return KeyboardRouteOutcome.NOT_SENT
        val frozen = audioClient.frozenPreset(recordingID) ?: return KeyboardRouteOutcome.NOT_SENT
        // A Route that keeps only the audio gets the recording without a transcript, as on iOS.
        val transcription = transcriptionClient.awaitCompleted(recordingID) ?: return KeyboardRouteOutcome.NOT_SENT
        val transcript = transcription.preferredTranscript.orEmpty()
        if (transcript.isBlank() && !transcription.audioOnly) return KeyboardRouteOutcome.NOT_SENT
        val preset = if (transcription.audioOnly) frozen.forAudioOnlyDelivery() else frozen
        val audioUri = if (preset.audioSaveMode == CaptureAudioSaveMode.OFF) null
        else exportRecordingForCapture(appContext, audioClient, recordingID) ?: return null
        val result = repository.submitRecording(
            text = transcript,
            url = null,
            originRecordingID = recordingID,
            audioContentUri = audioUri,
            audioDisplayName = "Recording-${recordingID.take(8)}.${recordingAudioExtension(appContext, recordingID)}",
            frozenPreset = keyboardSourcePreset(preset, repository.entryTemplates()),
            // submitRecording takes no "keyboard" source, so History counts the take as App.
            captureSource = "app",
            locationOutcome = keyboardLocationOutcome(preset, System.currentTimeMillis()),
        )
        val outcome = keyboardRouteOutcome(result)
        // Capture would otherwise offer the finished recording for a second note.
        if (outcome?.wasQueued == true) transcriptionClient.markAddedToDraft(recordingID)
        return outcome
    }

    /** The keyboard can go away before the recorder has written its last chunk. */
    private suspend fun awaitRecording(recordingID: String): Boolean {
        val deadline = SystemClock.uptimeMillis() + RECORDING_TIMEOUT_MILLIS
        while (true) {
            when (audioClient.recordings().firstOrNull { it.sessionID == recordingID }?.phase) {
                RecordingPhase.COMPLETED -> return true
                RecordingPhase.RECORDING, RecordingPhase.PAUSED -> Unit
                else -> return false
            }
            if (SystemClock.uptimeMillis() >= deadline) return false
            delay(100)
        }
    }

    private companion object {
        const val RECORDING_TIMEOUT_MILLIS = 10_000L
    }
}

/**
 * Writes `{source}` as `keyboard`, the value iOS gives a keyboard take, in the fields whose tokens
 * end up in the vault: the note name and the entry format. The Route's entry template is resolved
 * here because it carries the token too.
 */
internal fun keyboardSourcePreset(preset: CapturePreset, templates: List<CaptureEntryTemplate>): CapturePreset {
    fun String.withSource() = replace("{source}", "keyboard")
    val resolved = preset.resolvingEntryTemplate(templates)
    return resolved.copy(
        noteNameTemplate = resolved.noteNameTemplate.withSource(),
        entryPrefix = resolved.entryPrefix.withSource(),
        entrySuffix = resolved.entrySuffix.withSource(),
        entryTemplateID = null,
    )
}

/** A keyboard can't ask for the location, so a Route that wants one records it as unavailable (as on iOS). */
internal fun keyboardLocationOutcome(preset: CapturePreset, nowEpochMillis: Long): CaptureLocationOutcome =
    if (preset.locationPolicy.isEnabled) {
        CaptureLocationOutcome.Unavailable(CaptureLocationUnavailableReason.UNAVAILABLE, nowEpochMillis)
    } else CaptureLocationOutcome.NotRequested

/** Null when the submission stored nothing but may work on another attempt. */
internal fun keyboardRouteOutcome(result: CaptureSubmitResult): KeyboardRouteOutcome? = when (result) {
    is CaptureSubmitResult.Delivered -> KeyboardRouteOutcome.DELIVERED
    is CaptureSubmitResult.SavedForRetry -> KeyboardRouteOutcome.SAVED_FOR_RETRY.takeIf { result.durablySaved }
    is CaptureSubmitResult.LimitReached -> KeyboardRouteOutcome.LIMIT_REACHED
    is CaptureSubmitResult.NeedsPermission -> KeyboardRouteOutcome.FOLDER_ACCESS
    CaptureSubmitResult.DestinationRequired -> KeyboardRouteOutcome.DESTINATION_REQUIRED
    is CaptureSubmitResult.InvalidInput ->
        if (result.reason == ACCESS_ENDED_REASON) KeyboardRouteOutcome.ACCESS_ENDED else KeyboardRouteOutcome.NOT_SENT
}

/** The keyboard's status line for a take that wasn't delivered right away. */
internal fun keyboardRouteProblem(outcome: KeyboardRouteOutcome): String = when (outcome) {
    KeyboardRouteOutcome.SAVED_FOR_RETRY -> "Capture is saved locally and can be retried."
    KeyboardRouteOutcome.LIMIT_REACHED -> "The free Capture limit has been reached. Your capture is saved locally."
    KeyboardRouteOutcome.FOLDER_ACCESS ->
        "Folder access changed. Your capture is saved locally; choose the folder again to continue."
    KeyboardRouteOutcome.DESTINATION_REQUIRED -> "Choose a Markdown folder before sending."
    KeyboardRouteOutcome.ACCESS_ENDED -> ACCESS_ENDED_REASON
    KeyboardRouteOutcome.DELIVERED, KeyboardRouteOutcome.NOT_SENT -> "Voice recording saved in Vox.md"
}

private const val ACCESS_ENDED_REASON = "New captures and edits need Vox.md."

/** Runs outside the keyboard, which the system may close while a take is still transcribing. */
class KeyboardRouteDeliveryWorker(
    appContext: Context,
    params: WorkerParameters,
    private val repository: CaptureRepository,
) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        val recordingID = inputData.getString(KEY_RECORDING_ID) ?: return Result.failure()
        val outcome = KeyboardRouteDelivery(applicationContext, repository).deliver(recordingID)
            ?: if (runAttemptCount + 1 < MAX_ATTEMPTS) return Result.retry() else KeyboardRouteOutcome.NOT_SENT
        // Nothing was queued, so Capture may offer the take. Otherwise it stays claimed.
        if (!outcome.wasQueued) KeyboardRouteClaims.get(applicationContext).release(recordingID)
        if (outcome == KeyboardRouteOutcome.SAVED_FOR_RETRY) CaptureDrainWorker.schedule(applicationContext)
        return Result.success(Data.Builder().putString(KEY_OUTCOME, outcome.name).build())
    }

    companion object {
        private const val KEY_RECORDING_ID = "recordingID"
        private const val KEY_OUTCOME = "outcome"
        private const val MAX_ATTEMPTS = 3

        private fun uniqueName(recordingID: String) = "keyboard-route-delivery-$recordingID"

        fun enqueue(context: Context, recordingID: String) {
            val request = OneTimeWorkRequestBuilder<KeyboardRouteDeliveryWorker>()
                .setInputData(Data.Builder().putString(KEY_RECORDING_ID, recordingID).build())
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork(uniqueName(recordingID), ExistingWorkPolicy.KEEP, request)
        }

        /** Suspends until the take is settled. One waiting for another attempt counts as not sent yet. */
        internal suspend fun awaitOutcome(context: Context, recordingID: String): KeyboardRouteOutcome =
            WorkManager.getInstance(context).getWorkInfosForUniqueWorkFlow(uniqueName(recordingID))
                .mapNotNull { infos ->
                    val info = infos.firstOrNull() ?: return@mapNotNull null
                    when {
                        info.state == WorkInfo.State.SUCCEEDED -> info.outputData.getString(KEY_OUTCOME)
                            ?.let { name -> KeyboardRouteOutcome.entries.firstOrNull { it.name == name } }
                            ?: KeyboardRouteOutcome.NOT_SENT
                        info.state.isFinished -> KeyboardRouteOutcome.NOT_SENT
                        info.state == WorkInfo.State.ENQUEUED && info.runAttemptCount > 0 -> KeyboardRouteOutcome.NOT_SENT
                        else -> null
                    }
                }
                .first()
    }
}
