package md.vox.android.platformservices

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import md.vox.android.capturedomain.RecordingQuality

/** Settings › Recording Quality: the quality every Route without its own override keeps. */
object RecordingQualityStore {
    private const val PREFERENCES = "recording-quality-v1"
    private const val KEY = "quality"

    fun get(context: Context): RecordingQuality =
        RecordingQuality.fromStorageValue(
            context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getString(KEY, null),
        ) ?: RecordingQuality.DEFAULT

    fun set(context: Context, quality: RecordingQuality) {
        context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .edit().putString(KEY, quality.storageValue).apply()
    }
}

/** Lowpass + 3:1 decimation of 48 kHz mono PCM16 into the 16 kHz stream used for transcription. */
internal class Decimate3 {
    private val taps = 21
    private val coefficients = FloatArray(taps) { i ->
        val m = i - (taps - 1) / 2
        val cutoff = 7_000f / 48_000f
        val sinc = if (m == 0) 2 * cutoff else (sin(2 * PI * cutoff * m) / (PI * m)).toFloat()
        sinc * (0.54f - 0.46f * cos(2 * PI * i / (taps - 1)).toFloat())
    }
    private var history = ShortArray(taps - 1)

    /** Converts [inputBytes] of little-endian PCM16 in [input]; returns the number of bytes written to [output]. */
    fun process(input: ByteArray, inputBytes: Int, output: ByteArray): Int {
        val fresh = inputBytes / 2
        val samples = ShortArray(history.size + fresh)
        System.arraycopy(history, 0, samples, 0, history.size)
        val view = ByteBuffer.wrap(input, 0, inputBytes).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until fresh) samples[history.size + i] = view.getShort(i * 2)
        val out = ByteBuffer.wrap(output).order(ByteOrder.LITTLE_ENDIAN)
        var written = 0
        var position = 0
        while (position + taps <= samples.size && written + 2 <= output.size) {
            var sum = 0f
            for (k in 0 until taps) sum += samples[position + k] * coefficients[k]
            out.putShort(written, sum.toInt().coerceIn(-32768, 32767).toShort())
            written += 2
            position += 3
        }
        // Keep what the next window still needs, aligned to the decimation phase.
        history = samples.copyOfRange(position, samples.size)
        return written
    }
}

/**
 * Writes the kept 48 kHz mono recording: High = AAC ~64 kbps in .m4a, Lossless = FLAC.
 * Failures never reach the 16 kHz transcription stream; the caller drops the encoder.
 */
internal class KeptAudioEncoder private constructor(
    private val codec: MediaCodec,
    private val muxer: MediaMuxer?,
    private val flacStream: FileOutputStream?,
) {
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    private var samples = 0L

    fun write(pcm: ByteArray, count: Int) {
        var offset = 0
        while (offset < count) {
            val index = codec.dequeueInputBuffer(20_000)
            if (index < 0) { drain(); continue }
            val buffer = codec.getInputBuffer(index) ?: return
            buffer.clear()
            val chunk = minOf(buffer.remaining(), count - offset)
            buffer.put(pcm, offset, chunk)
            codec.queueInputBuffer(index, 0, chunk, samples * 1_000_000L / SAMPLE_RATE, 0)
            samples += chunk / 2
            offset += chunk
            drain()
        }
    }

    fun finish() {
        try {
            var queued = false
            while (!queued) {
                val index = codec.dequeueInputBuffer(50_000)
                if (index >= 0) {
                    codec.queueInputBuffer(index, 0, 0, samples * 1_000_000L / SAMPLE_RATE, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    queued = true
                } else drain()
            }
            drain(untilEnd = true)
        } finally {
            runCatching { codec.stop() }
            codec.release()
            runCatching { if (track >= 0) muxer?.stop() }
            runCatching { muxer?.release() }
            runCatching { flacStream?.run { flush(); fd.sync(); close() } }
        }
    }

    fun abort() {
        runCatching { codec.stop() }
        runCatching { codec.release() }
        runCatching { muxer?.release() }
        runCatching { flacStream?.close() }
    }

    private fun drain(untilEnd: Boolean = false) {
        while (true) {
            val index = codec.dequeueOutputBuffer(info, if (untilEnd) 50_000 else 0)
            when {
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> if (muxer != null && track < 0) {
                    track = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                }
                index >= 0 -> {
                    val buffer = codec.getOutputBuffer(index)
                    if (buffer != null && info.size > 0) {
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        if (muxer != null) {
                            if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && track >= 0) muxer.writeSampleData(track, buffer, info)
                        } else {
                            val bytes = ByteArray(info.size)
                            buffer.get(bytes)
                            flacStream?.write(bytes)
                        }
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
                else -> if (!untilEnd) return
            }
        }
    }

    companion object {
        const val SAMPLE_RATE = 48_000

        /** Null when the device cannot encode [quality]; the recording then keeps only the 16 kHz audio. */
        fun create(quality: RecordingQuality, file: File): KeptAudioEncoder? {
            if (!quality.recordsSeparateKeptAudio) return null
            var codec: MediaCodec? = null
            var muxer: MediaMuxer? = null
            var stream: FileOutputStream? = null
            return runCatching {
                if (quality == RecordingQuality.HIGH) {
                    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, 1).apply {
                        setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                        setInteger(MediaFormat.KEY_BIT_RATE, quality.encoderBitRate() ?: 64_000)
                    }
                    codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).also {
                        it.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); it.start()
                    }
                    muxer = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                } else {
                    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_FLAC, SAMPLE_RATE, 1).apply {
                        setInteger(MediaFormat.KEY_FLAC_COMPRESSION_LEVEL, 5)
                    }
                    codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC).also {
                        it.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); it.start()
                    }
                    stream = FileOutputStream(file)
                }
                KeptAudioEncoder(codec!!, muxer, stream)
            }.onFailure {
                runCatching { codec?.release() }
                runCatching { muxer?.release() }
                runCatching { stream?.close() }
                file.delete()
            }.getOrNull()
        }
    }
}
