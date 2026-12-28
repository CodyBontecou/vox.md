package md.vox.android.capturedomain

/** What an install without paid access may do for free. Decided once per install, then kept. */
enum class FreeAllowance {
    /** Installs from before the free notes: 10 captures, and 15 minutes of transcription. */
    TEN_CAPTURES,

    /** New installs (iOS `UsageTracker.freeCaptureLimit`): 3 notes; voice, typed and shared all count. */
    THREE_NOTES,
    ;

    val captures: Int get() = when (this) {
        TEN_CAPTURES -> CaptureQuotaPlanner.LEGACY_FREE_CAPACITY
        THREE_NOTES -> CaptureQuotaPlanner.FREE_CAPACITY
    }

    companion object {
        /**
         * The allowance of an install on its first launch with free notes. [stored] is an earlier
         * decision and always wins; otherwise only an install that already ran keeps the old one.
         */
        fun decide(stored: String?, hasEarlierCaptureData: Boolean): FreeAllowance =
            entries.firstOrNull { it.name == stored }
                ?: if (hasEarlierCaptureData) TEN_CAPTURES else THREE_NOTES
    }
}

/**
 * The note a capture request belongs to. A request without one is its own note.
 * [isSaved] marks a note that is already in the vault, so the request only adds to it.
 */
data class CaptureNoteIdentity(val noteID: String, val isSaved: Boolean = false)

/** Process-local copy of the paid access and free allowance that every capture path checks. */
object FreeAllowanceState {
    /** Null until the capture database was opened in this process. */
    @Volatile var allowance: FreeAllowance? = null
        private set
    @Volatile var hasUnlimitedAccess = false
        private set
    /** This install has, or once had, paid access: it never gets free notes. */
    @Volatile var hasHadPaidAccess = false
        private set
    /** Notes charged so far; null until the ledger was read in this process. */
    @Volatile var used: Int? = null
        private set
    private val listeners = java.util.concurrent.CopyOnWriteArrayList<() -> Unit>()

    fun install(allowance: FreeAllowance) {
        this.allowance = allowance
        listeners.forEach { it() }
    }

    fun updateAccess(hasUnlimitedAccess: Boolean, hasHadPaidAccess: Boolean) {
        this.hasHadPaidAccess = hasHadPaidAccess
        this.hasUnlimitedAccess = hasUnlimitedAccess
    }

    /** Charges are never undone, so a late report of an older count is ignored. */
    @Synchronized
    fun reportUsed(count: Int) {
        used = maxOf(used ?: 0, count)
        listeners.forEach { it() }
    }

    fun addListener(listener: () -> Unit) {
        listeners += listener
    }
}

/** How many free units a new capture request takes. */
object CaptureChargePolicy {
    /**
     * Null refuses the request (it stays on the phone). [callerCharges] is the old allowance's rule,
     * which left voice notes to the transcription meter; with free notes a voice note counts too.
     */
    fun units(
        allowance: FreeAllowance,
        callerCharges: Boolean,
        hasUnlimitedAccess: Boolean,
        hasHadPaidAccess: Boolean,
        belongsToChargedNote: Boolean,
    ): Int? = when {
        hasUnlimitedAccess -> 0
        // Paid access that ended leaves the app read-only (iOS isAtLimit); there is no way back to free notes.
        allowance == FreeAllowance.THREE_NOTES && hasHadPaidAccess -> null
        belongsToChargedNote -> 0
        allowance == FreeAllowance.THREE_NOTES || callerCharges -> 1
        else -> 0
    }
}
