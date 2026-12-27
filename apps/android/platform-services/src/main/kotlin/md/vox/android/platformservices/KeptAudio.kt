package md.vox.android.platformservices

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import kotlin.math.abs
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

/**
 * The single kept file of a recording, if any. It is written as `kept-NNN.<ext>.part` and gets its final
 * name only once the encoder closed it, so a file left behind by a killed process is never exported.
 * Two files are not joined: the WAV is used.
 */
object KeptAudioFiles {
    private const val PARTIAL_SUFFIX = ".part"

    fun find(directory: File): File? =
        all(directory).singleOrNull()?.takeIf { it.isFile && it.length() > 0 && !it.name.endsWith(PARTIAL_SUFFIX) }

    /** Where [file] is written until it is complete. */
    fun partial(file: File): File = File(file.path + PARTIAL_SUFFIX)

    /** Runs [pump] to its end: a usable file gets its final name, a failed or silent one is deleted. */
    fun keep(pump: KeptAudioPump, file: File): Boolean {
        val usable = pump.run()
        return synchronized(this) {
            val partial = partial(file)
            (usable && partial.renameTo(file)).also { kept -> if (!kept) partial.delete() }
        }
    }

    /** Deletes every kept file, finished or not. Synchronized with [keep] so a file cannot appear afterwards. */
    fun delete(directory: File): Boolean = synchronized(this) { all(directory).map(File::delete).all { it } }

    private fun all(directory: File): List<File> =
        directory.listFiles { file -> file.name.startsWith("kept-") }.orEmpty().toList()

    fun find(context: Context, sessionID: String): File? {
        if (!Regex("^[0-9a-f-]{36}$").matches(sessionID)) return null
        return find(File(context.noBackupFilesDir, "recordings/$sessionID"))
    }
}

/** [AudioCaptureClient.deleteRetainedAudio] plus the High or Lossless file, which that call does not know about. */
fun AudioCaptureClient.deleteRetainedAndKeptAudio(context: Context, sessionID: String): Boolean =
    deleteRetainedAudio(sessionID) && KeptAudioFiles.delete(File(context.noBackupFilesDir, "recordings/$sessionID"))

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
    private val file: File,
) : KeptAudioSink {
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    private var samples = 0L

    override fun write(pcm: ByteArray, count: Int) {
        var offset = 0
        while (offset < count) {
            val index = codec.dequeueInputBuffer(20_000)
            if (index < 0) { drain(); continue }
            val buffer = checkNotNull(codec.getInputBuffer(index)) { "No encoder input buffer" }
            buffer.clear()
            val chunk = minOf(buffer.remaining(), count - offset)
            buffer.put(pcm, offset, chunk)
            codec.queueInputBuffer(index, 0, chunk, samples * 1_000_000L / SAMPLE_RATE, 0)
            samples += chunk / (2 * channelCount)
            offset += chunk
            drain()
        }
    }

    /** Releases everything whatever fails, then throws the first failure: a file that was not completed must not replace the WAV. */
    override fun finish() {
        var failure: Throwable? = null
        fun step(block: () -> Unit) { runCatching(block).onFailure { if (failure == null) failure = it } }
        step {
            var queued = false
            while (!queued) {
                val index = codec.dequeueInputBuffer(50_000)
                if (index >= 0) {
                    codec.queueInputBuffer(index, 0, 0, samples * 1_000_000L / SAMPLE_RATE, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    queued = true
                } else drain()
            }
            drain(untilEnd = true)
        }
        // All encoded audio has been read by now, so a codec that fails to shut down does not harm the file.
        runCatching { codec.stop() }
        runCatching { codec.release() }
        if (muxer != null) {
            step { check(track >= 0) { "No audio track" }; muxer.stop() }
            step { muxer.release() }
            step { checkM4aIsComplete() }
        }
        if (flacStream != null) {
            step { flacStream.flush(); writeFlacLength(); flacStream.fd.sync() }
            step { flacStream.close() }
        }
        failure?.let { throw it }
    }

    /**
     * MediaMuxer only logs a write that fails while it closes the file (full storage, I/O error) and reports success.
     * A complete file opens, has the recording's length and still has its last sample.
     */
    private fun checkM4aIsComplete() {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            extractor.selectTrack(0)
            val duration = extractor.getTrackFormat(0).getLong(MediaFormat.KEY_DURATION)
            check(abs(duration - samples * 1_000_000L / SAMPLE_RATE) < 1_000_000L) { "Wrong length" }
            extractor.seekTo(duration, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            check(extractor.readSampleData(ByteBuffer.allocate(65_536), 0) > 0) { "The end is missing" }
        } finally {
            extractor.release()
        }
    }

    /** The platform encoder writes the header before it knows the length, so players would show 0:00 and could not seek. */
    private fun writeFlacLength() {
        check(RandomAccessFile(file, "rw").use { FlacHeader.writeTotalSamples(it, samples) }) { "No FLAC header" }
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
                    if (info.size > 0) {
                        checkNotNull(buffer) { "No encoder output buffer" }
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        if (muxer != null) {
                            if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) muxer.writeSampleData(track, buffer, info)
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
                KeptAudioEncoder(codec!!, muxer, stream, channelCount, file)
            }.onFailure {
                runCatching { codec?.release() }
                runCatching { muxer?.release() }
                runCatching { stream?.close() }
                file.delete()
            }.getOrNull()
        }
    }
}

/** The STREAMINFO block every FLAC file starts with ("fLaC", a 4-byte block header, then 34 bytes). */
internal object FlacHeader {
    /** Byte 21: the last bits of the sample size, then the top 4 of the 36-bit sample count; bytes 22-25: the rest. */
    private const val TOTAL_SAMPLES_OFFSET = 21L

    /** Fills in the sample count (per channel) when [file] starts with a STREAMINFO block; otherwise leaves it alone and returns false. */
    fun writeTotalSamples(file: RandomAccessFile, samples: Long): Boolean {
        val start = ByteArray(5)
        if (file.length() < 42 || samples !in 1 until (1L shl 36)) return false
        file.seek(0)
        file.readFully(start)
        if (String(start, 0, 4, Charsets.US_ASCII) != "fLaC" || start[4].toInt() and 0x7F != 0) return false
        file.seek(TOTAL_SAMPLES_OFFSET)
        val shared = file.readUnsignedByte() and 0xF0
        file.seek(TOTAL_SAMPLES_OFFSET)
        file.writeByte(shared or (samples ushr 32).toInt())
        file.writeInt(samples.toInt())
        return true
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
    /** Bytes read, or <= 0 on a read error. A live microphone has no end of its own. */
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
 * any failure aborts the sink. [run] returns true only for a usable file; a failed file, one the microphone
 * cut short (it would be shorter than the 16 kHz recording), or one that is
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
                if (read <= 0) {
                    check(!running) { "The 48 kHz microphone stopped early: $read" }
                    break
                }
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
