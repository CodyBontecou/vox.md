package md.vox.android.platformservices

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.vox.android.capturedomain.CaptureQuotaPlanner

/**
 * Process-local copy of the free notes used, installed by the capture repository that owns the
 * durable count. There is one allowance: transcription has no meter of its own, a voice note
 * uses a free note when it is delivered.
 */
object FreeNotesRegistry {
    private val mutableUsed = MutableStateFlow<Int?>(null)

    /** Null until the ledger was read in this process. */
    val used: StateFlow<Int?> = mutableUsed.asStateFlow()

    fun update(usedNotes: Int) {
        mutableUsed.value = usedNotes
    }

    /**
     * Whether a recording may be transcribed now. Only an install that never paid and has used
     * its free notes is held back; the recording stays on the phone. An unread count is let
     * through, because delivery checks the ledger itself.
     */
    fun allowsTranscription(): Boolean = transcriptionAllowed(
        hasHadPaidAccess = UnlimitedAccessRegistry.hasHadPaidAccess(),
        freeNotesUsed = used.value,
    )
}

internal fun transcriptionAllowed(hasHadPaidAccess: Boolean, freeNotesUsed: Int?): Boolean =
    hasHadPaidAccess || (freeNotesUsed ?: 0) < CaptureQuotaPlanner.FREE_CAPACITY
