package md.vox.android

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

/** Runs the production scan processing on two sample pages and lists what Android's PdfRenderer reads back. */
@Composable
internal fun ScanOutputStory() {
    val context = LocalContext.current
    val lines by produceState(emptyList<Pair<String, String>>()) {
        val pages = listOf(sampleScanPage(context, "a", 1200, 1600), sampleScanPage(context, "b", 1600, 1000))
        value = ScanPageSize.entries.map { size ->
            val names = mutableListOf<String>()
            val pdf = processDocumentScan(context, pages, DocumentScanOptions(pageSize = size)) { names += it.displayName }
            val sizes = pdf?.let { asset ->
                PdfRenderer(checkNotNull(context.contentResolver.openFileDescriptor(asset.uri, "r"))).use { renderer ->
                    (0 until renderer.pageCount).map { index -> renderer.openPage(index).use { "${it.width}x${it.height}" } }
                }
            }
            "scan-output-${size.persistedName}" to "${(names + pdf?.displayName).joinToString()}: ${sizes?.joinToString()}"
        }
    }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 64.dp)) {
        lines.forEach { (tag, line) -> Text(line, Modifier.testTag(tag).padding(vertical = 8.dp)) }
    }
}

/** A plain sample page saved the way the scanner hands pages over: a JPEG behind a content URI. */
internal fun sampleScanPage(context: Context, name: String, width: Int, height: Int): Uri {
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    Canvas(bitmap).apply {
        drawColor(Color.WHITE)
        drawText("Sample page $name", 80f, 200f, Paint().apply { textSize = 96f })
    }
    val file = createCaptureImportFile(context, "sample-scan-$name.jpg") { bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it) }
    bitmap.recycle()
    return captureImportUri(context, file)
}
