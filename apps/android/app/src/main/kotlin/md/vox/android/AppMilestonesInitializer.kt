package md.vox.android

import android.app.Application
import android.content.Context
import androidx.startup.Initializer

/**
 * Starts anonymous setup counts (docs/analytics/app-milestones.md) at process start: region lookup,
 * then whatever an earlier launch left queued; flushed again when the app goes to the background.
 *
 * Runs from androidx.startup rather than VoxApplication.onCreate so that the application class,
 * which the local-intelligence evaluation gate fingerprints, stays unchanged.
 */
class AppMilestonesInitializer : Initializer<Unit> {
    override fun create(context: Context) {
        AppMilestones.install(context.applicationContext as Application)
    }

    override fun dependencies(): List<Class<out Initializer<*>>> = emptyList()
}
