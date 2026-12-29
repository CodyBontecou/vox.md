package md.vox.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScannerSettingsTest {
    @Test
    fun letterPageIs612By792WithA24PointInsetAndScanCentered() {
        // A square 1000x1000 scan is limited by the 564 pt available width.
        val layout = scanPdfPageLayout(1000, 1000, ScanPageSize.LETTER)
        assertEquals(612, layout.pageWidth)
        assertEquals(792, layout.pageHeight)
        assertEquals(24f, layout.imageRect.left, 0.001f)
        assertEquals(588f, layout.imageRect.right, 0.001f)
        assertEquals(396f - 282f, layout.imageRect.top, 0.001f)
        assertEquals(396f + 282f, layout.imageRect.bottom, 0.001f)
    }

    @Test
    fun a4PageIs595By842() {
        val layout = scanPdfPageLayout(2000, 4000, ScanPageSize.A4)
        assertEquals(595, layout.pageWidth)
        assertEquals(842, layout.pageHeight)
        // Tall scan: limited by the 794 pt available height, centered horizontally.
        assertEquals(24f, layout.imageRect.top, 0.001f)
        assertEquals(818f, layout.imageRect.bottom, 0.001f)
        assertEquals(595f / 2, (layout.imageRect.left + layout.imageRect.right) / 2, 0.001f)
    }

    @Test
    fun smallScansAreScaledUpToFitLikeIos() {
        val layout = scanPdfPageLayout(100, 100, ScanPageSize.LETTER)
        assertEquals(564f, layout.imageRect.width(), 0.001f)
    }

    @Test
    fun exactSizePageMatchesTheImageWithNoBorder() {
        val layout = scanPdfPageLayout(1234, 987, ScanPageSize.EXACT)
        assertEquals(1234, layout.pageWidth)
        assertEquals(987, layout.pageHeight)
        assertEquals(0f, layout.imageRect.left, 0f)
        assertEquals(0f, layout.imageRect.top, 0f)
        assertEquals(1234f, layout.imageRect.right, 0f)
        assertEquals(987f, layout.imageRect.bottom, 0f)
    }

    @Test
    fun defaultsAreLetterNinetyPercentAndTextRecognitionOn() {
        val options = DocumentScanOptions()
        assertEquals(ScanPageSize.LETTER, options.pageSize)
        assertEquals(90, options.jpegQualityPercent)
        assertTrue(options.recognizesText)
        assertEquals(listOf(75, 90, 100), DocumentScanOptions.JPEG_QUALITY_CHOICES)
        assertEquals(ScanPageSize.LETTER, ScanPageSize.fromPersistedName("unknown"))
    }

    @Test
    fun textRecognitionIsSkippedWhenRecognizeTextIsOff() {
        assertTrue(shouldRecognizeScanText(DocumentScanOptions()))
        assertFalse(shouldRecognizeScanText(DocumentScanOptions(recognizesText = false)))
    }
}
