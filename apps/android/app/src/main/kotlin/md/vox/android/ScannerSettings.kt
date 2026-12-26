package md.vox.android

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import java.io.File
import java.io.OutputStream
import java.util.Locale
import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** PDF page format for scans (iOS `DocumentScanPageSize`, #352). */
internal enum class ScanPageSize(val persistedName: String, val fixedPoints: Pair<Int, Int>?) {
    /** US Letter with a 24 pt margin, scan centered (the default). */
    LETTER("letter", 612 to 792),
    A4("a4", 595 to 842),

    /** Each page matches its scanned image, with no border. */
    EXACT("exact", null),
    ;

    companion object {
        fun fromPersistedName(value: String?): ScanPageSize =
            entries.firstOrNull { it.persistedName == value } ?: LETTER
    }
}

/** User-chosen scan output settings (iOS `DocumentScanOptions`). Defaults match the iOS defaults. */
internal data class DocumentScanOptions(
    val pageSize: ScanPageSize = ScanPageSize.LETTER,
    /** JPEG quality in percent: one of [JPEG_QUALITY_CHOICES]. */
    val jpegQualityPercent: Int = DEFAULT_JPEG_QUALITY_PERCENT,
    val recognizesText: Boolean = true,
) {
    companion object {
        const val DEFAULT_JPEG_QUALITY_PERCENT = 90
        val JPEG_QUALITY_CHOICES = listOf(75, 90, 100)
    }
}

/** Where a page lands in the PDF: its size in points and the rectangle the image fills. */
internal data class ScanPdfPageLayout(
    val pageWidth: Int,
    val pageHeight: Int,
    val imageRect: ScanRect,
)

/** Plain rectangle so layout math stays unit-testable without Android framework classes. */
internal data class ScanRect(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    fun width() = right - left
}

private const val SCAN_PAGE_MARGIN_POINTS = 24f

/**
 * Letter and A4 pages inset the image by 24 pt, scale it to fit and center it; Exact Size makes
 * the page the image's own size with no border (same math as iOS `DocumentScanProcessor.makePDF`).
 */
internal fun scanPdfPageLayout(imageWidth: Int, imageHeight: Int, pageSize: ScanPageSize): ScanPdfPageLayout {
    val fixed = pageSize.fixedPoints
        ?: return ScanPdfPageLayout(imageWidth, imageHeight, ScanRect(0f, 0f, imageWidth.toFloat(), imageHeight.toFloat()))
    val (pageWidth, pageHeight) = fixed
    val availableWidth = pageWidth - 2 * SCAN_PAGE_MARGIN_POINTS
    val availableHeight = pageHeight - 2 * SCAN_PAGE_MARGIN_POINTS
    val scale = min(availableWidth / imageWidth, availableHeight / imageHeight)
    val width = imageWidth * scale
    val height = imageHeight * scale
    val left = pageWidth / 2f - width / 2f
    val top = pageHeight / 2f - height / 2f
    return ScanPdfPageLayout(pageWidth, pageHeight, ScanRect(left, top, left + width, top + height))
}

/** Text recognition (and its OCR asset) runs only when Recognize Text is on. */
internal fun shouldRecognizeScanText(options: DocumentScanOptions): Boolean = options.recognizesText

/** Settings > Capture > Scanner, remembered on this phone. */
internal object ScannerSettings {
    internal const val PREFERENCES = "vox_capture_composer"
    internal const val PAGE_SIZE_KEY = "scan_page_size"
    internal const val JPEG_QUALITY_KEY = "scan_jpeg_quality_percent"
    internal const val RECOGNIZES_TEXT_KEY = "scan_recognizes_text"

    private var loaded = false
    private var options by mutableStateOf(DocumentScanOptions())

    fun read(preferences: SharedPreferences): DocumentScanOptions {
        val quality = if (preferences.contains(JPEG_QUALITY_KEY)) preferences.getInt(JPEG_QUALITY_KEY, 0) else 0
        return DocumentScanOptions(
            pageSize = ScanPageSize.fromPersistedName(preferences.getString(PAGE_SIZE_KEY, null)),
            jpegQualityPercent = quality.takeIf { it in DocumentScanOptions.JPEG_QUALITY_CHOICES }
                ?: DocumentScanOptions.DEFAULT_JPEG_QUALITY_PERCENT,
            recognizesText = preferences.getBoolean(RECOGNIZES_TEXT_KEY, true),
        )
    }

    private fun preferences(context: Context) = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)

    /** Current options, read once from disk. Safe to call from non-composable code. */
    fun current(context: Context): DocumentScanOptions {
        if (!loaded) {
            options = read(preferences(context))
            loaded = true
        }
        return options
    }

    @Composable
    fun options(): DocumentScanOptions = current(LocalContext.current)

    fun set(context: Context, value: DocumentScanOptions) {
        options = value
        loaded = true
        // Not apply(): its deferred write is lost when the app is stopped right after the tap.
        preferences(context).edit()
            .putString(PAGE_SIZE_KEY, value.pageSize.persistedName)
            .putInt(JPEG_QUALITY_KEY, value.jpegQualityPercent)
            .putBoolean(RECOGNIZES_TEXT_KEY, value.recognizesText)
            .commit()
    }
}

/**
 * Drafts reject attachments over 100 MB, so each embedded page gets an equal share of this budget
 * and the PDF always fits (20 pages at 100% can be larger than that).
 */
private const val SCAN_PDF_BUDGET_BYTES = 95L * 1024 * 1024

/** One JPEG to embed in the PDF; [width] and [height] are the scan's own size for the layout. */
private class ScanPdfImage(val file: File, val width: Int, val height: Int, val pixelWidth: Int, val pixelHeight: Int)

/**
 * Re-encodes the scanner's JPEG pages at [DocumentScanOptions.jpegQualityPercent], hands each one to
 * [onPage] as soon as it is ready, then returns the PDF built from the same JPEGs. Only one page is
 * decoded at a time. A page that can't be re-encoded is handed over as the scanner's own file; then
 * there is no complete PDF to make and the result is null.
 * Names match the scanner's own: "Scanned page NN.jpg" and "Scanned document.pdf".
 */
internal suspend fun processDocumentScan(
    context: Context,
    pageUris: List<Uri>,
    options: DocumentScanOptions,
    onPage: suspend (GeneratedCaptureAsset) -> Unit,
): GeneratedCaptureAsset? {
    val specs = documentScanAssetSpecs(pageUris.map(Uri::toString), null)
    if (specs.isEmpty()) return null
    val token = UUID.randomUUID().toString().lowercase(Locale.ROOT)
    val pageBudget = SCAN_PDF_BUDGET_BYTES / specs.size
    val images = ArrayList<ScanPdfImage>()
    specs.forEachIndexed { index, spec ->
        val source = Uri.parse(spec.sourceUri)
        val page = withContext(Dispatchers.IO) {
            // Not a suspending block, so this can't swallow a cancellation. It covers running out of memory.
            runCatching { encodeScanPage(context, source, "$token-scan-${index + 1}", options.jpegQualityPercent, pageBudget) }.getOrNull()
        }
        page?.let { images += it.second }
        val uri = page?.let { captureImportUri(context, it.first) } ?: source
        onPage(GeneratedCaptureAsset(uri, spec.displayName, spec.mediaType, spec.includeInMarkdown))
    }
    if (images.size != specs.size) return null
    return withContext(Dispatchers.IO) {
        runCatching {
            val file = createCaptureImportFile(context, "$token-scan.pdf") { writeScanPdf(it, images, options.pageSize) }
            GeneratedCaptureAsset(captureImportUri(context, file), "Scanned document.pdf", "application/pdf")
        }.getOrNull()
    }
}

/** The page's JPEG, and the image its PDF page embeds: the same file unless it is over [pdfBudget]. */
private fun encodeScanPage(context: Context, source: Uri, name: String, quality: Int, pdfBudget: Long): Pair<File, ScanPdfImage> {
    var bitmap = context.contentResolver.openInputStream(source)?.use(BitmapFactory::decodeStream) ?: error("scanPageDecode")
    fun encode(fileName: String) = createCaptureImportFile(context, fileName) {
        check(bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it)) { "scanPageEncode" }
    }
    try {
        val width = bitmap.width
        val height = bitmap.height
        val page = encode("$name.jpg")
        var embedded = page
        while (embedded.length() > pdfBudget) {
            val smaller = Bitmap.createScaledBitmap(bitmap, max(1, bitmap.width * 3 / 4), max(1, bitmap.height * 3 / 4), true)
            bitmap.recycle()
            bitmap = smaller
            embedded = encode("$name-pdf.jpg")
        }
        return page to ScanPdfImage(embedded, width, height, bitmap.width, bitmap.height)
    } finally {
        bitmap.recycle()
    }
}

/**
 * Writes a PDF with one JPEG per page, copied as is (DCTDecode). `PdfDocument` would keep every
 * decoded page in memory until the end and store the pixels losslessly, ignoring the JPEG quality.
 */
private fun writeScanPdf(output: OutputStream, images: List<ScanPdfImage>, pageSize: ScanPageSize) {
    var position = 0L
    val offsets = ArrayList<Long>()
    fun write(text: String) {
        val bytes = text.toByteArray(Charsets.ISO_8859_1)
        output.write(bytes)
        position += bytes.size
    }
    fun beginObject() {
        offsets += position
        write("${offsets.size} 0 obj\n")
    }
    fun number(value: Float) = String.format(Locale.ROOT, "%.3f", value)

    // Objects 1 and 2 are the catalog and page tree; each page then takes three.
    fun pageObject(index: Int) = 3 + index * 3
    write("%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n")
    beginObject()
    write("<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    beginObject()
    write("<< /Type /Pages /Count ${images.size} /Kids [${images.indices.joinToString(" ") { "${pageObject(it)} 0 R" }}] >>\nendobj\n")
    images.forEachIndexed { index, image ->
        val layout = scanPdfPageLayout(image.width, image.height, pageSize)
        val rect = layout.imageRect
        val id = pageObject(index)
        beginObject()
        write(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${layout.pageWidth} ${layout.pageHeight}] " +
                "/Resources << /XObject << /Scan ${id + 2} 0 R >> >> /Contents ${id + 1} 0 R >>\nendobj\n",
        )
        // PDF coordinates start at the bottom left.
        val content = "q ${number(rect.width())} 0 0 ${number(rect.bottom - rect.top)} " +
            "${number(rect.left)} ${number(layout.pageHeight - rect.bottom)} cm /Scan Do Q"
        beginObject()
        write("<< /Length ${content.length} >>\nstream\n$content\nendstream\nendobj\n")
        beginObject()
        write(
            "<< /Type /XObject /Subtype /Image /Width ${image.pixelWidth} /Height ${image.pixelHeight} " +
                "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${image.file.length()} >>\nstream\n",
        )
        position += image.file.inputStream().use { it.copyTo(output) }
        write("\nendstream\nendobj\n")
    }
    val crossReference = position
    write("xref\n0 ${offsets.size + 1}\n0000000000 65535 f \n")
    offsets.forEach { write(String.format(Locale.ROOT, "%010d 00000 n \n", it)) }
    write("trailer\n<< /Size ${offsets.size + 1} /Root 1 0 R >>\nstartxref\n$crossReference\n%%EOF\n")
}
