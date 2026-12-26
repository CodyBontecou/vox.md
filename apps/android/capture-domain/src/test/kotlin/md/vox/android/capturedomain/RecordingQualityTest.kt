package md.vox.android.capturedomain

import java.util.Locale
import org.junit.Test
import org.junit.Assert.assertEquals

class RecordingQualityTest {
    @Test fun formatsMatchIOS() {
        assertEquals(16_000, RecordingQuality.SPEECH.sampleRate)
        assertEquals(48_000, RecordingQuality.HIGH.sampleRate)
        assertEquals(48_000, RecordingQuality.LOSSLESS.sampleRate)
        assertEquals(64_000, RecordingQuality.HIGH.encoderBitRate())
        assertEquals(128_000, RecordingQuality.HIGH.encoderBitRate(2))
        assertEquals(null, RecordingQuality.LOSSLESS.encoderBitRate())
        assertEquals("m4a", RecordingQuality.HIGH.fileExtension)
    }

    @Test fun storageHintMatchesIOS() {
        assertEquals("0.2", RecordingQuality.SPEECH.approximateMegabytesPerMinuteText(Locale.US))
        assertEquals("0.5", RecordingQuality.HIGH.approximateMegabytesPerMinuteText(Locale.US))
        assertEquals("3", RecordingQuality.LOSSLESS.approximateMegabytesPerMinuteText(Locale.US))
    }

    @Test fun storageValuesRoundTrip() {
        RecordingQuality.entries.forEach { assertEquals(it, RecordingQuality.fromStorageValue(it.storageValue)) }
        assertEquals(null, RecordingQuality.fromStorageValue("bogus"))
    }

    @Test fun guardStepsDown() {
        val lossless = RecordingQualityStorageGuard.requiredFreeBytes(RecordingQuality.LOSSLESS)
        val high = RecordingQualityStorageGuard.requiredFreeBytes(RecordingQuality.HIGH)
        assertEquals(200_000_000L + 2_900_000L * 90, lossless)
        assertEquals(200_000_000L + 480_000L * 90, high)
        val g = RecordingQualityStorageGuard::effectiveQuality
        assertEquals(RecordingQuality.LOSSLESS, g(RecordingQuality.LOSSLESS, lossless, 1))
        assertEquals(RecordingQuality.HIGH, g(RecordingQuality.LOSSLESS, lossless - 1, 1))
        assertEquals(RecordingQuality.SPEECH, g(RecordingQuality.LOSSLESS, high - 1, 1))
        assertEquals(RecordingQuality.HIGH, g(RecordingQuality.HIGH, high, 1))
        assertEquals(RecordingQuality.SPEECH, g(RecordingQuality.HIGH, high - 1, 1))
        assertEquals(RecordingQuality.LOSSLESS, g(RecordingQuality.LOSSLESS, null, 1))
        assertEquals(RecordingQuality.SPEECH, g(RecordingQuality.SPEECH, 0, 1))
    }

    @Test fun channelLayoutNeedsStereoMicAndKeptQuality() {
        val e = RecordingChannelLayout::effectiveChannelCount
        assertEquals(2, e(RecordingQuality.HIGH, RecordingChannelLayout.STEREO, true))
        assertEquals(2, e(RecordingQuality.LOSSLESS, RecordingChannelLayout.STEREO, true))
        assertEquals(1, e(RecordingQuality.HIGH, RecordingChannelLayout.STEREO, false))
        assertEquals(1, e(RecordingQuality.SPEECH, RecordingChannelLayout.STEREO, true))
        assertEquals(1, e(RecordingQuality.HIGH, RecordingChannelLayout.MONO, true))
        assertEquals(RecordingChannelLayout.STEREO, RecordingChannelLayout.fromStorageValue("stereo"))
        assertEquals("6", RecordingQuality.LOSSLESS.approximateMegabytesPerMinuteText(Locale.US, 2))
    }
}
