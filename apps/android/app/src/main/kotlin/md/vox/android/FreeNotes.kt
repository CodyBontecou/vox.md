package md.vox.android

import android.content.Context
import md.vox.android.capturedomain.CaptureQuotaPlanner
import md.vox.android.capturedomain.FreeAllowance
import md.vox.android.platformservices.FreeNotesRegistry
import md.vox.android.platformservices.TranscriptionUsageState

/**
 * The free notes of a new install that never had paid access (iOS `UsageTracker`): one allowance
 * that voice, typed and shared captures all use. Everyone else has nothing to count here: paid
 * access is unlimited, access that ended leaves the app read-only, and installs from before the
 * free notes keep their 10 captures and 15 minutes ([LegacyFreeUsage]).
 */
internal data class FreeNotes(
    /** Null until the durable count was read in this process. */
    val used: Int?,
    val isEligible: Boolean,
) {
    val remaining: Int get() = (LIMIT - (used ?: 0)).coerceAtLeast(0)

    /** Every free note is used: the plans replace an empty Capture. */
    val isSpent: Boolean get() = isEligible && used != null && remaining == 0

    /** Notes to name in "Your N free notes are saved."; null when there is nothing to say yet. */
    val savedNotes: Int? get() = used?.takeIf { isEligible && it > 0 }?.coerceAtMost(LIMIT)

    companion object {
        const val LIMIT = CaptureQuotaPlanner.FREE_CAPACITY
    }
}

/** Usage of an install that keeps the allowance from before the free notes. */
internal data class LegacyFreeUsage(val captures: Int, val transcription: TranscriptionUsageState) {
    companion object {
        const val CAPTURE_LIMIT = CaptureQuotaPlanner.LEGACY_FREE_CAPACITY
    }
}

internal fun BillingUiState.freeNotes(used: Int?, allowance: FreeAllowance? = FreeNotesRegistry.allowance): FreeNotes =
    FreeNotes(used, isEligible = allowance == FreeAllowance.THREE_NOTES && !hasUnlimitedAccess && !hasAccessEnded)

/**
 * What Capture is doing when the plans could replace it. The plans only ever replace an empty
 * Capture screen: one the app opened on, or came back to when a note was closed.
 */
internal data class CaptureSession(
    /** The saved open note was read back, so its absence means there is none. */
    val isRestored: Boolean = true,
    /** A note is open. It stays open, across restarts too, until its author closes it. */
    val hasOpenNote: Boolean = false,
    /** The camera, a picker, the scanner, a permission dialog or text recognition will report back. */
    val awaitsInput: Boolean = false,
    val isRecordingOrSending: Boolean = false,
    /** Words or files in the composer that are not a note yet. */
    val hasDraft: Boolean = false,
    /** The composer was opened while a free note was left, so its draft may be finished. */
    val startedWithFreeNote: Boolean = false,
)

/** Whether the plans replace Capture (iOS `showsPurchaseGate`). */
internal fun showsFreeNotesGate(notes: FreeNotes, session: CaptureSession): Boolean = notes.isSpent && session.isRestored &&
    !session.hasOpenNote && !session.awaitsInput && !session.isRecordingOrSending &&
    !(session.hasDraft && session.startedWithFreeNote)

/** Whether the one-time offer after the first saved note is due; the last note gates instead. */
internal fun isFreeNotesOfferDue(notes: FreeNotes, alreadyShown: Boolean): Boolean =
    !alreadyShown && notes.savedNotes != null && notes.remaining > 0

/** iOS `vox.freeNotesOfferShown.v1`, stored with the app's other local settings. */
internal object FreeNotesOfferPreferences {
    private const val FILE = "vox-settings"
    private const val SHOWN_KEY = "vox.freeNotesOfferShown.v1"

    fun wasShown(context: Context): Boolean =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getBoolean(SHOWN_KEY, false)

    fun markShown(context: Context) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putBoolean(SHOWN_KEY, true).apply()
    }
}

/** Lets the saved confirmation (or What's New closing) finish before the offer opens, as on iOS. */
internal const val FREE_NOTES_OFFER_DELAY_MILLIS = 1_200L
