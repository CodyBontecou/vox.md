package md.vox.android

import android.media.MediaExtractor
import android.media.MediaFormat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.sin
import md.vox.android.capturedomain.RecordingQuality
import md.vox.android.platformservices.KeptAudioEncoder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Encodes synthetic PCM (no microphone) and reads the kept file's container, rate and channels back. */
@RunWith(AndroidJUnit4::class)
class KeptAudioEncoderInstrumentationTest {
    private fun tone(seconds: Int, channels: Int): ByteArray {
        val frames = 48_000 * seconds
        val buffer = ByteBuffer.allocate(frames * channels * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until frames) repeat(channels) { buffer.putShort((sin(2 * PI * 440 * i / 48_000) * 8_000).toInt().toShort()) }
        return buffer.array()
    }

    private fun keep(quality: RecordingQuality, channels: Int): File {
        val dir = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir
        val file = File(dir, "kept-test-$channels.${quality.fileExtension}").also { it.delete() }
        val encoder = checkNotNull(KeptAudioEncoder.create(quality, file, channels))
        val pcm = tone(2, channels)
        var offset = 0
        while (offset < pcm.size) { val n = minOf(8_192, pcm.size - offset); encoder.write(pcm.copyOfRange(offset, offset + n), n); offset += n }
        encoder.finish()
        return file
    }

    private fun format(file: File): MediaFormat {
        val extractor = MediaExtractor()
        try { extractor.setDataSource(file.absolutePath); return extractor.getTrackFormat(0) } finally { extractor.release() }
    }

    @Test fun highIsAacInAnM4aContainer() {
        for (channels in 1..2) {
            val file = keep(RecordingQuality.HIGH, channels)
            val header = file.inputStream().use { it.readNBytes(12) }
            assertEquals("ftyp", String(header, 4, 4, Charsets.US_ASCII))
            val f = format(file)
            assertEquals("audio/mp4a-latm", f.getString(MediaFormat.KEY_MIME))
            assertEquals(48_000, f.getInteger(MediaFormat.KEY_SAMPLE_RATE))
            assertEquals(channels, f.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
            assertTrue(file.length() > 8_000)
        }
    }

    @Test fun losslessIsFlac() {
        for (channels in 1..2) {
            val file = keep(RecordingQuality.LOSSLESS, channels)
            val header = file.inputStream().use { it.readNBytes(4) }
            assertEquals("fLaC", String(header, Charsets.US_ASCII))
            val f = format(file)
            // The platform FLAC extractor decodes internally and reports raw PCM; the "fLaC" magic above
            // is what proves the container.
            assertTrue(f.getString(MediaFormat.KEY_MIME) in setOf("audio/flac", "audio/raw"))
            assertEquals(48_000, f.getInteger(MediaFormat.KEY_SAMPLE_RATE))
            assertEquals(channels, f.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
        }
    }
}
