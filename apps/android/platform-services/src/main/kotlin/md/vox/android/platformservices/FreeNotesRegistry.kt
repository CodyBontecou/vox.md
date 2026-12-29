package md.vox.android.platformservices

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.vox.android.capturedomain.FreeAllowance
import md.vox.android.capturedomain.FreeAllowanceState

/** The free allowance as the screens, the recorder, the keyboard and Wear see it. */
object FreeNotesRegistry {
    private val mutableUsed = MutableStateFlow(FreeAllowanceState.used)

    /** Null until the ledger was read in this process. */
    val used: StateFlow<Int?> = mutableUsed.asStateFlow()

    /** Null until the capture database was opened in this process. */
    val allowance: FreeAllowance? get() = FreeAllowanceState.allowance

    init {
        FreeAllowanceState.addListener { mutableUsed.value = FreeAllowanceState.used }
        mutableUsed.value = FreeAllowanceState.used
    }

    /**
     * Whether a recording may be transcribed on the free notes; null when this install has the
     * older allowance, whose 15 minutes are metered instead.
     */
    fun allowsTranscription(unlimited: Boolean): Boolean? =
        freeNotesAllowTranscription(allowance, unlimited, FreeAllowanceState.hasHadPaidAccess, used.value)

    /** Keyboard dictation and Watch capture: paid, except where the older allowance included them. */
    fun allowsKeyboardAndWatch(): Boolean =
        keyboardAndWatchAllowed(allowance, FreeAllowanceState.hasUnlimitedAccess, FreeAllowanceState.hasHadPaidAccess)
}

/** An unread count is let through, because delivery checks the ledger itself. */
internal fun freeNotesAllowTranscription(
    allowance: FreeAllowance?,
    unlimited: Boolean,
    hasHadPaidAccess: Boolean,
    used: Int?,
): Boolean? = when {
    allowance != FreeAllowance.THREE_NOTES -> null
    unlimited -> true
    hasHadPaidAccess -> false
    else -> (used ?: 0) < allowance.captures
}

internal fun keyboardAndWatchAllowed(allowance: FreeAllowance?, unlimited: Boolean, hasHadPaidAccess: Boolean): Boolean =
    unlimited || (allowance == FreeAllowance.TEN_CAPTURES && !hasHadPaidAccess)
