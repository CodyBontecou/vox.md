package md.vox.android

import md.vox.android.platformservices.UnlimitedAccessRegistry
import org.junit.rules.ExternalResource

/**
 * Runs a test with paid access: keyboard dictation and Watch capture need it, and captures made
 * by other tests then leave this install's three free notes alone. Play is not involved.
 */
class PaidAccessRule : ExternalResource() {
    private var unlimited = false
    private var hadPaidAccess = false

    override fun before() {
        unlimited = UnlimitedAccessRegistry.hasUnlimitedAccess()
        hadPaidAccess = UnlimitedAccessRegistry.hasHadPaidAccess()
        UnlimitedAccessRegistry.update(hasUnlimitedAccess = true)
    }

    override fun after() = UnlimitedAccessRegistry.update(unlimited, hadPaidAccess)
}
