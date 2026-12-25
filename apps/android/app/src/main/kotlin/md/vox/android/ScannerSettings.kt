package md.vox.android

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.RectF
import android.graphics.pdf.PdfDocument
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import java.io.ByteArrayOutputStream
import kotlin.math.min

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
    private const val PREFERENCES = "vox_capture_composer"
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
        preferences(context).edit()
            .putString(PAGE_SIZE_KEY, value.pageSize.persistedName)
            .putInt(JPEG_QUALITY_KEY, value.jpegQualityPercent)
            .putBoolean(RECOGNIZES_TEXT_KEY, value.recognizesText)
            .apply()
    }
}

/** Pages re-encoded at the chosen quality plus the PDF built from them. */
internal data class ProcessedDocumentScan(
    val pages: List<GeneratedCaptureAsset>,
    val pdf: GeneratedCaptureAsset,
)

/**
 * Re-encodes the scanner's JPEG pages at [DocumentScanOptions.jpegQualityPercent] and builds the PDF
 * with [PdfDocument]. One page is decoded at a time so a 20 page scan stays within memory.
 * Names match the scanner's own: "Scanned page NN.jpg" and "Scanned document.pdf".
 */
internal fun processDocumentScan(
    context: Context,
    pageUris: List<String>,
    options: DocumentScanOptions,
): ProcessedDocumentScan {
    val names = documentScanAssetSpecs(pageUris, null)
    val sources = pageUris.map(String::trim).filter(String::isNotEmpty).distinct().take(names.size)
    val token = java.util.UUID.randomUUID().toString().lowercase(java.util.Locale.ROOT)
    val pdf = PdfDocument()
    val pages = ArrayList<GeneratedCaptureAsset>()
    try {
        sources.forEachIndexed { index, source ->
            val original = context.contentResolver.openInputStream(android.net.Uri.parse(source))?.use {
                BitmapFactory.decodeStream(it)
            } ?: error("scanPageDecode")
            val jpeg = try {
                ByteArrayOutputStream().also {
                    check(original.compress(Bitmap.CompressFormat.JPEG, options.jpegQualityPercent, it)) { "scanPageEncode" }
                }.toByteArray()
            } finally {
                original.recycle()
            }
            val file = createCaptureImportFile(context, "$token-scan-${index + 1}.jpg") { it.write(jpeg) }
            pages += GeneratedCaptureAsset(captureImportUri(context, file), names[index].displayName, "image/jpeg")

            val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size) ?: error("scanPageDecode")
            try {
                val layout = scanPdfPageLayout(bitmap.width, bitmap.height, options.pageSize)
                val page = pdf.startPage(PdfDocument.PageInfo.Builder(layout.pageWidth, layout.pageHeight, index + 1).create())
                val r = layout.imageRect
                page.canvas.drawBitmap(bitmap, null, RectF(r.left, r.top, r.right, r.bottom), null)
                pdf.finishPage(page)
            } finally {
                bitmap.recycle()
            }
        }
        check(pages.isNotEmpty()) { "scanNoPages" }
        val pdfFile = createCaptureImportFile(context, "$token-scan.pdf") { pdf.writeTo(it) }
        return ProcessedDocumentScan(
            pages = pages,
            pdf = GeneratedCaptureAsset(captureImportUri(context, pdfFile), "Scanned document.pdf", "application/pdf"),
        )
    } finally {
        pdf.close()
    }
}
