package md.vox.android

import android.content.Context
import md.vox.android.capturedomain.CaptureQuotaPlanner

/**
 * The free notes of an install that never had paid access (iOS `UsageTracker`): one allowance
 * that voice, typed and shared captures all use. Everyone else has nothing to count: paid
 * access is unlimited, and access that ended leaves the app read-only instead.
 */
internal data class FreeNotes(
    /** Null until the durable count was read in this process. */
    val used: Int?,
    val isEligible: Boolean,
) {
    val remaining: Int get() = (LIMIT - (used ?: 0)).coerceAtLeast(0)

    /** Every free note is used: the plans replace Capture. */
    val isSpent: Boolean get() = isEligible && used != null && remaining == 0

    /** Notes to name in "Your N free notes are saved."; null when there is nothing to say yet. */
    val savedNotes: Int? get() = used?.takeIf { isEligible && it > 0 }?.coerceAtMost(LIMIT)

    companion object {
        const val LIMIT = CaptureQuotaPlanner.FREE_CAPACITY
    }
}

internal fun BillingUiState.freeNotes(used: Int?): FreeNotes =
    FreeNotes(used, isEligible = !hasUnlimitedAccess && !hasAccessEnded)

/**
 * Whether the plans replace Capture. An install that opens with nothing left sees them at once.
 * When the last free note is saved while its author is still in it (a live note saves while
 * typing), they wait until that note is closed, the app is left, or another capture is started.
 */
internal fun showsFreeNotesGate(
    notes: FreeNotes,
    hadFreeNoteThisVisit: Boolean,
    startedAnotherCapture: Boolean,
    isInOpenNote: Boolean,
    isRecordingOrSending: Boolean,
): Boolean = notes.isSpent && !isRecordingOrSending &&
    (!hadFreeNoteThisVisit || startedAnotherCapture || !isInOpenNote)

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
