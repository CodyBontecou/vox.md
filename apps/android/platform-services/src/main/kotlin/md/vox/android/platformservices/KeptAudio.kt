package md.vox.android.platformservices

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.io.FileOutputStream
import md.vox.android.capturedomain.RecordingChannelLayout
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

/** Settings › Recording Quality › Channels: the layout of the kept High/Lossless file. */
object RecordingChannelLayoutStore {
    private const val PREFERENCES = "recording-quality-v1"
    private const val KEY = "channels"

    fun get(context: Context): RecordingChannelLayout =
        RecordingChannelLayout.fromStorageValue(
            context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getString(KEY, null),
        ) ?: RecordingChannelLayout.DEFAULT

    fun set(context: Context, layout: RecordingChannelLayout) {
        context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .edit().putString(KEY, layout.storageValue).apply()
    }
}

/** True when the device reports two or more built-in microphones that can form a stereo pair. */
object StereoMicrophone {
    fun isAvailable(context: Context): Boolean = runCatching {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
        audioManager.microphones.count { it.type == android.media.AudioDeviceInfo.TYPE_BUILTIN_MIC } >= 2
    }.getOrDefault(false)
}

/** The single kept file of a recording, if any. Two files (an interrupted and resumed session) are not joined: the WAV is used. */
object KeptAudioFiles {
    fun find(directory: File): File? {
        val all = directory.listFiles { f -> f.name.startsWith("kept-") }.orEmpty()
        return all.singleOrNull()?.takeIf { it.isFile && it.length() > 0 }
    }

    fun find(context: Context, sessionID: String): File? {
        if (!Regex("^[0-9a-f-]{36}$").matches(sessionID)) return null
        return find(File(context.noBackupFilesDir, "recordings/$sessionID"))
    }
}

/** A Route's Recording Quality override ("App Default" = no entry), keyed by the Route's id. */
object RecordingQualityOverrides {
    private const val PREFERENCES = "recording-quality-route-overrides-v1"

    fun get(context: Context, presetID: String): RecordingQuality? =
        RecordingQuality.fromStorageValue(
            context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getString(presetID, null),
        )

    fun set(context: Context, presetID: String, quality: RecordingQuality?) {
        val editor = context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit()
        if (quality == null) editor.remove(presetID) else editor.putString(presetID, quality.storageValue)
        editor.apply()
    }

    /** Route override, else the Settings default. */
    fun resolve(context: Context, presetID: String?): RecordingQuality =
        presetID?.let { get(context, it) } ?: RecordingQualityStore.get(context)
}

/**
 * Writes the kept 48 kHz recording (mono or stereo): High = AAC ~64 kbps in .m4a, Lossless = FLAC.
 * Failures never reach the 16 kHz transcription stream; the caller drops the encoder.
 */
class KeptAudioEncoder private constructor(
    private val codec: MediaCodec,
    private val muxer: MediaMuxer?,
    private val flacStream: FileOutputStream?,
    private val channelCount: Int,
) : KeptAudioSink {
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    private var samples = 0L

    override fun write(pcm: ByteArray, count: Int) {
        var offset = 0
        while (offset < count) {
            val index = codec.dequeueInputBuffer(20_000)
            if (index < 0) { drain(); continue }
            val buffer = codec.getInputBuffer(index) ?: return
            buffer.clear()
            val chunk = minOf(buffer.remaining(), count - offset)
            buffer.put(pcm, offset, chunk)
            codec.queueInputBuffer(index, 0, chunk, samples * 1_000_000L / SAMPLE_RATE, 0)
            samples += chunk / (2 * channelCount)
            offset += chunk
            drain()
        }
    }

    override fun finish() {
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

    override fun abort() {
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
        fun create(quality: RecordingQuality, file: File, channelCount: Int = 1): KeptAudioEncoder? {
            if (!quality.recordsSeparateKeptAudio) return null
            var codec: MediaCodec? = null
            var muxer: MediaMuxer? = null
            var stream: FileOutputStream? = null
            return runCatching {
                if (quality == RecordingQuality.HIGH) {
                    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, channelCount).apply {
                        setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                        setInteger(MediaFormat.KEY_BIT_RATE, quality.encoderBitRate(channelCount) ?: 64_000)
                    }
                    codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).also {
                        it.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); it.start()
                    }
                    muxer = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                } else {
                    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_FLAC, SAMPLE_RATE, channelCount).apply {
                        setInteger(MediaFormat.KEY_FLAC_COMPRESSION_LEVEL, 5)
                    }
                    codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC).also {
                        it.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); it.start()
                    }
                    stream = FileOutputStream(file)
                }
                KeptAudioEncoder(codec!!, muxer, stream, channelCount)
            }.onFailure {
                runCatching { codec?.release() }
                runCatching { muxer?.release() }
                runCatching { stream?.close() }
                file.delete()
            }.getOrNull()
        }
    }
}

/** Where the kept file's PCM goes. Implementations may throw; [KeptAudioPump] contains it. */
interface KeptAudioSink {
    fun write(pcm: ByteArray, count: Int)
    fun finish()
    fun abort()
}

/** The 48 kHz microphone feeding the kept file. */
interface KeptAudioSource {
    fun start()
    /** Bytes read, or <= 0 at the end or on a read error. */
    fun read(buffer: ByteArray): Int
    fun stop()
    fun release()
}

/** What a [KeptAudioPump] needs: an already started source and a sink, with the channel count they agreed on. */
class KeptAudioSetup(val source: KeptAudioSource, val sink: KeptAudioSink, val channelCount: Int)

/**
 * Opens and starts the kept-audio source, then creates the sink. Stereo falls back to mono when the
 * stereo source cannot be opened or started. Any failure (no source, no encoder, exceptions) yields
 * null: the recording then keeps only its 16 kHz audio (Speech) and transcription is unaffected.
 * The microphone starts first: what it captures while the encoder is created waits in its buffer,
 * so the kept file does not miss the first moments of the recording.
 */
fun openKeptAudio(
    channelCount: Int,
    openSource: (channels: Int) -> KeptAudioSource?,
    openSink: (channels: Int) -> KeptAudioSink?,
    waitBeforeRetry: () -> Unit = { Thread.sleep(200) },
): KeptAudioSetup? {
    // Opening a second microphone client can fail for a moment while the first one starts, so mono is tried twice.
    val candidates = if (channelCount >= 2) listOf(2, 1, 1) else listOf(1, 1)
    for ((attempt, channels) in candidates.withIndex()) {
        if (attempt > 0 && candidates[attempt - 1] == channels) waitBeforeRetry()
        val source = runCatching { openSource(channels) }.getOrNull() ?: continue
        if (runCatching { source.start() }.isFailure) {
            runCatching { source.release() }
            continue
        }
        val sink = runCatching { openSink(channels) }.getOrNull()
        if (sink == null) {
            runCatching { source.stop() }
            runCatching { source.release() }
            return null
        }
        return KeptAudioSetup(source, sink, channels)
    }
    return null
}

/**
 * Runs the read → encode loop for one kept file, which spans pauses: [pause] stops the microphone but
 * keeps the encoder open, [resume] restarts it, so one file covers the whole recording. It never throws:
 * any failure aborts the sink. [run] returns true only for a usable file; a failed file, or one that is
 * entirely silent (a mic that was started but muted or shared away), returns false so the caller discards
 * it and the 16 kHz recording is used instead. [stop] ends the loop and finishes the file.
 */
class KeptAudioPump(private val setup: KeptAudioSetup, private val bufferBytes: Int = 8_192) {
    private val lock = Object()
    @Volatile private var running = true
    @Volatile private var paused = false

    fun stop() { running = false; synchronized(lock) { lock.notifyAll() } }
    fun pause() { paused = true }
    fun resume() { synchronized(lock) { paused = false; lock.notifyAll() } }

    fun run(): Boolean {
        val buffer = ByteArray(bufferBytes)
        var ok = true
        var hasSignal = false
        try {
            var sourceOn = true
            while (running) {
                if (paused) {
                    if (sourceOn) { setup.source.stop(); sourceOn = false }
                    synchronized(lock) { while (paused && running) lock.wait() }
                    if (running && !sourceOn) { setup.source.start(); sourceOn = true }
                    continue
                }
                val read = setup.source.read(buffer)
                if (read <= 0) break
                if (!hasSignal) hasSignal = (0 until read).any { buffer[it].toInt() != 0 }
                setup.sink.write(buffer, read)
            }
        } catch (_: Throwable) {
            ok = false
            runCatching { setup.sink.abort() }
        } finally {
            runCatching { setup.source.stop() }
            runCatching { setup.source.release() }
        }
        if (ok) ok = runCatching { setup.sink.finish() }.isSuccess
        return ok && hasSignal
    }
}
