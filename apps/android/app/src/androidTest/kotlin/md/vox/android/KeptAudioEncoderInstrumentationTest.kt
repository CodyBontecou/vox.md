package md.vox.android

import android.media.MediaCodec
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
    private companion object { const val LEFT_HZ = 440; const val RIGHT_HZ = 1_320 }

    private fun tone(seconds: Int, channels: Int): ByteArray {
        val frames = 48_000 * seconds
        val buffer = ByteBuffer.allocate(frames * channels * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until frames) repeat(channels) { buffer.putShort((sin(2 * PI * 440 * i / 48_000) * 8_000).toInt().toShort()) }
        return buffer.array()
    }

    private fun keep(quality: RecordingQuality, channels: Int): File = encode(quality, channels, tone(2, channels))

    private fun encode(quality: RecordingQuality, channels: Int, pcm: ByteArray): File {
        val dir = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir
        val file = File(dir, "kept-test-$channels.${quality.fileExtension}").also { it.delete() }
        val encoder = checkNotNull(KeptAudioEncoder.create(quality, file, channels))
        var offset = 0
        while (offset < pcm.size) { val n = minOf(8_192, pcm.size - offset); encoder.write(pcm.copyOfRange(offset, offset + n), n); offset += n }
        encoder.finish()
        return file
    }

    private fun format(file: File): MediaFormat {
        val extractor = MediaExtractor()
        try { extractor.setDataSource(file.absolutePath); return extractor.getTrackFormat(0) } finally { extractor.release() }
    }

    /** Left 440 Hz, right 1,320 Hz at a lower level: a swap or a downmix changes every measurement below. */
    private fun stereoTones(seconds: Int): ByteArray {
        val frames = 48_000 * seconds
        val buffer = ByteBuffer.allocate(frames * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until frames) {
            buffer.putShort((sin(2 * PI * LEFT_HZ * i / 48_000) * 12_000).toInt().toShort())
            buffer.putShort((sin(2 * PI * RIGHT_HZ * i / 48_000) * 6_000).toInt().toShort())
        }
        return buffer.array()
    }

    /** Decodes [file] with the platform decoder and returns interleaved 16-bit samples. */
    private fun decode(file: File): ShortArray {
        val extractor = MediaExtractor()
        extractor.setDataSource(file.absolutePath)
        extractor.selectTrack(0)
        val format = extractor.getTrackFormat(0)
        val out = java.io.ByteArrayOutputStream()
        fun append(buffer: ByteBuffer, size: Int) { val bytes = ByteArray(size); buffer.get(bytes); out.write(bytes) }
        if (format.getString(MediaFormat.KEY_MIME) == "audio/raw") {
            val buffer = ByteBuffer.allocate(1 shl 20)
            while (true) {
                buffer.clear()
                val size = extractor.readSampleData(buffer, 0)
                if (size < 0) break
                buffer.position(0)
                append(buffer, size)
                extractor.advance()
            }
        } else {
            val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            val deadline = System.nanoTime() + 30_000_000_000L
            while (true) {
                check(System.nanoTime() < deadline) { "decoder did not finish" }
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                        inputDone = size < 0
                        codec.queueInputBuffer(index, 0, maxOf(size, 0), maxOf(extractor.sampleTime, 0),
                            if (inputDone) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                        extractor.advance()
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 10_000)
                if (index >= 0) {
                    codec.getOutputBuffer(index)!!.let { it.position(info.offset); append(it, info.size) }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            codec.stop()
            codec.release()
        }
        extractor.release()
        val bytes = ByteBuffer.wrap(out.toByteArray()).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        return ShortArray(bytes.remaining()).also(bytes::get)
    }

    /** Amplitude of [hz] in one channel over the middle second (Goertzel). */
    private fun level(samples: ShortArray, channel: Int, hz: Int): Double {
        val start = samples.size / 4 - 24_000
        var re = 0.0
        var im = 0.0
        for (i in 0 until 48_000) {
            val value = samples[(start + i) * 2 + channel].toDouble()
            re += value * kotlin.math.cos(2 * PI * hz * i / 48_000)
            im += value * sin(2 * PI * hz * i / 48_000)
        }
        return kotlin.math.hypot(re, im) * 2 / 48_000
    }

    @Test fun stereoKeepsLeftAndRightApartInHighAndLossless() {
        val pcm = stereoTones(2)
        for (quality in listOf(RecordingQuality.HIGH, RecordingQuality.LOSSLESS)) {
            val file = encode(quality, 2, pcm)
            val magic = file.inputStream().use { it.readNBytes(12) }
            if (quality == RecordingQuality.HIGH) assertEquals("ftyp", String(magic, 4, 4, Charsets.US_ASCII))
            else assertEquals("fLaC", String(magic, 0, 4, Charsets.US_ASCII))
            val f = format(file)
            assertEquals(48_000, f.getInteger(MediaFormat.KEY_SAMPLE_RATE))
            assertEquals(2, f.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
            val samples = decode(file)
            assertEquals("$quality left", 12_000.0, level(samples, 0, LEFT_HZ), 1_200.0)
            assertEquals("$quality right", 6_000.0, level(samples, 1, RIGHT_HZ), 600.0)
            assertTrue("$quality right leaked into left", level(samples, 0, RIGHT_HZ) < 200)
            assertTrue("$quality left leaked into right", level(samples, 1, LEFT_HZ) < 200)
            if (quality == RecordingQuality.LOSSLESS) {
                val source = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                org.junit.Assert.assertArrayEquals(ShortArray(source.remaining()).also(source::get), samples)
            }
        }
    }

    /** Players show the length and seek from it, so it must be in the file. */
    @Test fun keptFilesCarryTheirDuration() {
        for (quality in listOf(RecordingQuality.HIGH, RecordingQuality.LOSSLESS)) {
            val f = format(keep(quality, 1))
            assertTrue("$quality has no duration", f.containsKey(MediaFormat.KEY_DURATION))
            assertEquals("$quality", 2_000_000.0, f.getLong(MediaFormat.KEY_DURATION).toDouble(), 100_000.0)
        }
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
