package md.vox.android

import android.app.Activity
import android.os.Bundle
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.nio.charset.StandardCharsets
import md.vox.android.corebridge.CoreResult
import md.vox.android.corebridge.productionCoreBridge

/**
 * Debug-only core binding probe: `<applicationId>://debug-core-probe`.
 *
 * Runs the production core bridge (generated UniFFI Kotlin binding plus the native library) once:
 * buildInfo, readiness against the governed sample versions document, prepare on the governed
 * sample request, and prepare on a request with an unknown field (a typed core error). Each
 * outcome is shown as one line `CORE <name>: <result>` so an e2e test can assert it. It uses only
 * the repository's synthetic contract fixtures and writes nothing. It is not in release builds.
 */
class DebugCoreProbeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val bridge = productionCoreBridge()
        val lines = mutableListOf<String>()

        val build = bridge.buildInfo()
        lines += "CORE buildInfo: " + when (build) {
            is CoreResult.Success -> "ok api=${build.value.coreApiVersion} version=${build.value.coreVersion}"
            is CoreResult.Failure -> "failure ${build.code}"
        }

        val expected = assets.open("valid-expected-versions.json").use { it.readBytes() }
        lines += "CORE readiness: " + when (val r = bridge.readiness(expected)) {
            // The synthetic document carries a zero toolchain digest, so a live core must reject it.
            is CoreResult.Success -> r.value.status
            is CoreResult.Failure -> "failure ${r.code}"
        }

        val request = assets.open("valid-android-m3-text-link.json").use { it.readBytes() }
        lines += "CORE prepare: " + when (val r = bridge.prepare(request)) {
            is CoreResult.Success -> {
                val text = r.value.toString(StandardCharsets.UTF_8)
                if (text.contains("\"candidateOccupancy\"")) "ok" else "unexpected output"
            }
            is CoreResult.Failure -> "failure ${r.code}"
        }

        val invalid = assets.open("invalid-unknown-payload-field.json").use { it.readBytes() }
        lines += "CORE error: " + when (val r = bridge.prepare(invalid)) {
            is CoreResult.Success -> "unexpected success"
            is CoreResult.Failure -> "failure ${r.code}"
        }

        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 48, 48, 48)
        }
        lines.forEach { line -> column.addView(TextView(this).apply { text = line; textSize = 16f }) }
        // Android 15 draws apps edge-to-edge; keep the lines clear of the status bar and taskbar.
        val root = FrameLayout(this).apply { fitsSystemWindows = true }
        root.addView(column)
        setContentView(root)
    }
}
