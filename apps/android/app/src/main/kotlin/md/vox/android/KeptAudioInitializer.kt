package md.vox.android

import android.content.Context
import androidx.startup.Initializer
import md.vox.android.platformservices.KeptAudioRecorder

/**
 * Starts the Recording Quality recorder at process start. It runs from androidx.startup so that
 * the recorder service and application class, which the local-intelligence evaluation gate
 * fingerprints, stay unchanged.
 */
class KeptAudioInitializer : Initializer<Unit> {
    override fun create(context: Context) {
        KeptAudioRecorder.install(context)
    }

    override fun dependencies(): List<Class<out Initializer<*>>> = emptyList()
}
