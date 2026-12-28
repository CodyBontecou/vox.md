package md.vox.android

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContract
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import md.vox.android.ui.CaptureUiState

internal class CaptureInputLauncher<I>(private val awaitsInput: (Boolean) -> Unit, private val open: (I) -> Unit) {
    fun launch(input: I) {
        awaitsInput(true)
        try {
            open(input)
        } catch (error: RuntimeException) {
            awaitsInput(false)
            throw error
        }
    }
}

/** An activity-result launcher that reports through [awaitsInput] while its result is pending. */
@Composable
internal fun <I, O> rememberCaptureInputLauncher(
    contract: ActivityResultContract<I, O>,
    awaitsInput: (Boolean) -> Unit,
    onResult: (O) -> Unit,
): CaptureInputLauncher<I> {
    val launcher = rememberLauncherForActivityResult(contract) { result ->
        awaitsInput(false)
        onResult(result)
    }
    return CaptureInputLauncher(awaitsInput) { launcher.launch(it) }
}

internal class FreeNotesCaptureGate(
    /** The plans replace Capture. */
    val isShown: Boolean,
    /** Another screen, or work on its result, will still report back to Capture. */
    val awaitsInput: Boolean,
    val onAwaitsInput: (Boolean) -> Unit,
    val onReadsImageText: (Boolean) -> Unit,
)

/** Follows what Capture is doing and decides with [showsFreeNotesGate] whether the plans replace it. */
@Composable
internal fun rememberFreeNotesCaptureGate(
    freeNotes: FreeNotes,
    state: CaptureUiState,
    isRecordingOrSending: Boolean,
    startedWithFreeNote: Boolean,
    onStartedWithFreeNote: (Boolean) -> Unit,
): FreeNotesCaptureGate {
    // Saved with the activity, so it outlives recreation and process death exactly as long as the
    // pending result does.
    var awaitsResult by rememberSaveable { mutableStateOf(false) }
    // Not saved: recreation cancels the recognition.
    var readsImageText by remember { mutableStateOf(false) }
    val awaitsInput = awaitsResult || readsImageText || state.isAttaching || state.isProcessingScan
    val isShown = showsFreeNotesGate(
        freeNotes,
        CaptureSession(
            isRestored = state.isLiveNoteRestored,
            hasOpenNote = state.liveNote.isStarted || state.liveNote.isWriting,
            awaitsInput = awaitsInput,
            isRecordingOrSending = isRecordingOrSending,
            hasDraft = state.draft.text.isNotBlank() || state.draft.url != null || state.draft.attachments.isNotEmpty(),
            startedWithFreeNote = startedWithFreeNote,
        ),
    )
    LaunchedEffect(freeNotes, isShown) {
        if (isShown) onStartedWithFreeNote(false)
        else if (freeNotes.used != null && !freeNotes.isSpent) onStartedWithFreeNote(true)
    }
    return FreeNotesCaptureGate(isShown, awaitsInput, { awaitsResult = it }, { readsImageText = it })
}
