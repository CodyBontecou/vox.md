package md.vox.android

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.IntBuffer
import java.util.Random

/** The real scan output: re-encoded pages plus a PDF that Android's own renderer can open. */
class ScanProcessingInstrumentationTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun pdfHasOnePagePerScanAtTheChosenSize() {
        val pages = listOf(solidPage("tall", 600, 800), solidPage("wide", 1000, 500))
        val expected = mapOf(
            ScanPageSize.LETTER to listOf(612 to 792, 612 to 792),
            ScanPageSize.A4 to listOf(595 to 842, 595 to 842),
            ScanPageSize.EXACT to listOf(600 to 800, 1000 to 500),
        )
        for ((pageSize, sizes) in expected) {
            val (attached, pdf) = process(pages, DocumentScanOptions(pageSize = pageSize))
            assertEquals(listOf("Scanned page 01.jpg", "Scanned page 02.jpg"), attached.map { it.displayName })
            assertEquals("Scanned document.pdf", pdf?.displayName)
            assertEquals(sizes, pageSizes(checkNotNull(pdf).uri))
        }
    }

    @Test fun pageShowsTheScanInsideAWhiteMargin() {
        val pdf = process(listOf(solidPage("margin", 600, 800)), DocumentScanOptions()).second
        openPdf(checkNotNull(pdf).uri) { renderer ->
            renderer.openPage(0).use { page ->
                val image = Bitmap.createBitmap(page.width, page.height, Bitmap.Config.ARGB_8888)
                image.eraseColor(Color.WHITE)
                page.render(image, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                // 600x800 fits Letter at 558x744: x 27..585, y 24..768.
                assertEquals(Color.WHITE, image.getPixel(306, 20))
                assertEquals(Color.WHITE, image.getPixel(20, 396))
                for ((x, y) in listOf(306 to 396, 31 to 28, 581 to 764)) {
                    val color = image.getPixel(x, y)
                    assertTrue("$x,$y is ${Integer.toHexString(color)}", Color.red(color) > 180 && Color.blue(color) < 60)
                }
            }
        }
    }

    @Test fun qualityChangesThePdfSize() {
        val pages = listOf(noisePage("quality", 1200, 1600))
        fun size(quality: Int) = bytes(checkNotNull(process(pages, DocumentScanOptions(jpegQualityPercent = quality)).second).uri)
        val sizes = DocumentScanOptions.JPEG_QUALITY_CHOICES.map(::size)
        assertEquals(sizes.sorted().distinct(), sizes)
    }

    /** Noise is the worst case for JPEG: at 100% these 20 pages are far over the attachment limit. */
    @Test fun twentyLargePagesStayUnderTheAttachmentLimit() {
        val first = noisePage("large", 3000, 4000)
        val pages = List(20) { index ->
            val copy = createCaptureImportFile(context, "scan-test-large-$index.jpg") { output ->
                context.contentResolver.openInputStream(first)!!.use { it.copyTo(output) }
            }
            captureImportUri(context, copy)
        }
        var pageBytes = 0L
        val pdf = runBlocking {
            processDocumentScan(context, pages, DocumentScanOptions(ScanPageSize.EXACT, 100)) {
                pageBytes += bytes(it.uri)
            }
        }
        assertTrue("the pages alone are $pageBytes bytes", pageBytes > ATTACHMENT_LIMIT)
        assertTrue(bytes(checkNotNull(pdf).uri) < ATTACHMENT_LIMIT)
        assertEquals(List(20) { 3000 to 4000 }, pageSizes(pdf.uri))
    }

    @Test fun anUnreadablePageIsKeptAsItIsAndNoPdfIsMade() {
        val broken = captureImportUri(context, createCaptureImportFile(context, "scan-test-broken.jpg") { it.write(1) })
        val (attached, pdf) = process(listOf(solidPage("good", 600, 800), broken), DocumentScanOptions())
        assertNull(pdf)
        assertEquals(listOf("Scanned page 01.jpg", "Scanned page 02.jpg"), attached.map { it.displayName })
        assertEquals(broken, attached.last().uri)
    }

    private fun process(pages: List<Uri>, options: DocumentScanOptions): Pair<List<GeneratedCaptureAsset>, GeneratedCaptureAsset?> {
        val attached = mutableListOf<GeneratedCaptureAsset>()
        val pdf = runBlocking { processDocumentScan(context, pages, options) { attached += it } }
        return attached to pdf
    }

    private fun bytes(uri: Uri): Long = context.contentResolver.openFileDescriptor(uri, "r")!!.use { it.statSize }

    private fun <T> openPdf(uri: Uri, block: (PdfRenderer) -> T): T =
        PdfRenderer(context.contentResolver.openFileDescriptor(uri, "r")!!).use(block)

    private fun pageSizes(uri: Uri) = openPdf(uri) { renderer ->
        (0 until renderer.pageCount).map { index -> renderer.openPage(index).use { it.width to it.height } }
    }

    private fun solidPage(name: String, width: Int, height: Int) =
        page(name, Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.rgb(220, 20, 20)) })

    private fun noisePage(name: String, width: Int, height: Int): Uri {
        val random = Random(586)
        val pixels = IntArray(width * height) { random.nextInt() or (0xFF shl 24) }
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        bitmap.copyPixelsFromBuffer(IntBuffer.wrap(pixels))
        return page(name, bitmap)
    }

    private fun page(name: String, bitmap: Bitmap): Uri {
        val file = createCaptureImportFile(context, "scan-test-$name.jpg") { bitmap.compress(Bitmap.CompressFormat.JPEG, 100, it) }
        bitmap.recycle()
        return captureImportUri(context, file)
    }

    private companion object {
        const val ATTACHMENT_LIMIT = 100L * 1024 * 1024
    }
}
