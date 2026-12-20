package md.vox.android

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.coroutines.runBlocking
import md.vox.android.platformservices.LocalTextRecognition
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Runs the bundled ML Kit models through the production wrappers inside the app process.
 *
 * ML Kit's image labeling pulls in okhttp, which the build raises to a fixed 5.x release (#225).
 * A linkage problem between ML Kit and that okhttp would fail here, on device, rather than in
 * a user's capture.
 */
@RunWith(AndroidJUnit4::class)
class MlKitOnDeviceInstrumentationTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun bundledTextRecognitionReadsRenderedText() = runBlocking {
        val png = renderText("VOX MARKDOWN")
        val file = File(context.cacheDir, "capture-imports/mlkit-ocr-test.png").apply {
            parentFile?.mkdirs()
            writeBytes(png)
        }
        try {
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
            val text = LocalTextRecognition(context).recognize(listOf(uri))
            assertTrue("OCR returned: $text", text.contains("VOX MARKDOWN"))
        } finally {
            file.delete()
        }
    }

    @Test
    fun bundledImageLabelingCompletes() = runBlocking {
        // A synthetic image may legitimately get no confident label (null); the model must still
        // load and run without a linkage or runtime error.
        val description = LocalImageAltTextGenerator.get().describe(renderText("VOX"), "image/png")
        assertTrue("Unexpected description: $description", description == null || description.startsWith("Image may contain: "))
    }

    @Test
    fun okHttpOnTheAppClasspathIsTheFixedRelease() {
        // okhttp3.OkHttp.VERSION exists from 4.x on; ML Kit's 3.0.0 has no such class. The build
        // raises okhttp to 5.5.1.
        val version = Class.forName("okhttp3.OkHttp").getField("VERSION").get(null) as String
        val (major, minor, patch) = version.split('.').map { it.takeWhile(Char::isDigit).toInt() }
        assertTrue("okhttp $version", major > 5 || (major == 5 && (minor > 5 || (minor == 5 && patch >= 1))))
    }

    private fun renderText(text: String): ByteArray {
        val bitmap = Bitmap.createBitmap(1_200, 400, Bitmap.Config.ARGB_8888)
        Canvas(bitmap).apply {
            drawColor(Color.WHITE)
            drawText(text, 60f, 250f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; textSize = 120f })
        }
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }
}
