package md.vox.android.data

import android.content.Context
import md.vox.android.capturedomain.FreeAllowance
import md.vox.android.capturedomain.FreeAllowanceState

/**
 * Which free allowance this install has, decided once and then kept. Every version before the free
 * notes created the capture database on its first launch, so an install without one is new.
 */
internal object FreeAllowanceStore {
    private const val FILE = "vox-free-allowance-v1"
    private const val KEY = "allowance"

    @Synchronized
    fun resolve(context: Context, databaseName: String): FreeAllowance {
        val app = context.applicationContext
        val preferences = app.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        val stored = preferences.getString(KEY, null)
        val allowance = FreeAllowance.decide(stored, hasEarlierCaptureData = app.getDatabasePath(databaseName).exists())
        // Before the database file exists: a crash in between must not turn a new install into an old one.
        if (stored != allowance.name) preferences.edit().putString(KEY, allowance.name).commit()
        FreeAllowanceState.install(allowance)
        return allowance
    }
}
