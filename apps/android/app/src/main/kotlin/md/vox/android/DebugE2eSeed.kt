package md.vox.android

import android.content.Context
import android.content.pm.ApplicationInfo
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

/**
 * Debug builds only: puts a fresh install into a known state for argent e2e tests, through
 * `<applicationId>://debug-changelog?seed=e2e` (the link `launch:` cannot replace, since it
 * passes no intent extras). It skips first-run setup, points the vault at the debug test
 * documents provider (a folder inside the app's own files directory, so no system picker and no
 * personal data) and resets the composer settings (hand, rail layout, thumb layout) to defaults.
 */
internal object DebugE2eSeed {
    const val VALUE = "e2e"
    private const val SAVE_TIMEOUT_MILLIS = 4_000L

    /** Returns true when the seed ran. Release builds ignore it. */
    fun apply(context: Context, app: VoxApplication): Boolean {
        if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return false
        context.getSharedPreferences(COMPOSER_PREFERENCES, Context.MODE_PRIVATE).edit().clear().commit()
        // A composer already on screen has read these into memory, and each keeps its first read.
        CaptureThumbLayout.set(context, CaptureThumbLayout.DEFAULT_VALUE)
        CaptureThumbRailButtons.set(context, CaptureThumbRailLayout.DEFAULT)
        CaptureButtonLabels.set(context, CaptureButtonLabelSettings())
        CaptureRouteRail.set(context, CaptureRouteRailPlacement.OFF)
        OnboardingPreferences.markCompleted(context)
        VoxReleaseNotes.markSeen(context, VoxReleaseNotes.currentVersion(context))
        val tree = "content://${context.packageName}.test.documents/tree/root"
        // Blocks on purpose: the stores must be written before the caller restarts the content on them.
        // Debug builds only (checked above), one local write, and bounded so it can't hang the app.
        runBlocking {
            withTimeout(SAVE_TIMEOUT_MILLIS) { app.compositionRoot.captureRepository.saveDestination(tree, "Vox Test Documents") }
        }
        return true
    }
}
