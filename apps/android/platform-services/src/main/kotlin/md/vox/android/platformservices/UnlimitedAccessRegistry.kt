package md.vox.android.platformservices

import md.vox.android.capturedomain.FreeAllowanceState

/**
 * Process-local bridge from the phone app's billing owner to shared capture services.
 * The phone application installs the last verified value before any transcription work starts.
 * Wear never grants unlimited access and does not depend on Play Billing.
 */
object UnlimitedAccessRegistry {
    @Volatile private var unlimited = false
    @Volatile private var hadPaidAccess = false

    fun update(hasUnlimitedAccess: Boolean, hasHadPaidAccess: Boolean = hasUnlimitedAccess) {
        hadPaidAccess = hasHadPaidAccess
        unlimited = hasUnlimitedAccess
        FreeAllowanceState.updateAccess(hasUnlimitedAccess, hasHadPaidAccess)
    }

    fun hasUnlimitedAccess(): Boolean = unlimited

    /** True for an install that has, or once had, paid access: it never gets free notes. */
    fun hasHadPaidAccess(): Boolean = hadPaidAccess
}
