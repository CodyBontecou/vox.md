package md.vox.android.platformservices

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.core.content.ContextCompat
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import md.vox.android.capturedomain.RecordingChannelLayout
import md.vox.android.capturedomain.RecordingQualityStorageGuard

/**
 * Keeps a 48 kHz copy of a recording (High = AAC .m4a, Lossless = FLAC) beside the unchanged
 * 16 kHz mono stream that transcription reads. It follows [RecordingStatusRegistry], so the
 * foreground recorder itself is untouched: a failure here can never affect the transcript.
 * The file is `kept-000.<ext>` inside the recording's directory and spans pauses. It always covers the
 * whole recording: a recording resumed after an interruption keeps only its 16 kHz audio.
 */
object KeptAudioRecorder {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var started = false
    private var active: Active? = null
    private val finishing = HashMap<String, Thread>()

    /** The 48 kHz microphone. Only the debug-only e2e seed replaces it: an emulator's microphone can be completely silent. */
    @Volatile var openMicrophone: (channelCount: Int) -> KeptAudioSource? = { AudioRecordSource.open(it) }

    private class Active(val sessionID: String, val pump: KeptAudioPump, val thread: Thread)

    @Synchronized
    fun install(context: Context) {
        if (started) return
        started = true
        val app = context.applicationContext
        scope.launch {
            RecordingStatusRegistry.status.collect { status ->
                val id = status.sessionID
                val recording = status.phase == RecordingPhase.RECORDING && id != null
                // Never let a kept-audio problem escape into the recorder or end this collector.
                runCatching {
                    synchronized(this@KeptAudioRecorder) {
                        val paused = status.phase == RecordingPhase.PAUSED && id != null && active?.sessionID == id
                        when {
                            // One kept file spans pauses: the mic stops, the encoder stays open.
                            paused -> active?.pump?.pause()
                            recording && active?.sessionID == id -> active?.pump?.resume()
                            else -> {
                                stop()
                                if (recording && id != null) start(app, id, status.chunkCount)
                            }
                        }
                    }
                }
            }
        }
    }

    private fun start(context: Context, sessionID: String, recordedChunks: Int) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
        val directory = File(context.noBackupFilesDir, "recordings/$sessionID")
        if (!directory.isDirectory) return
        // Finished 16 kHz chunks mean part of this recording is already over (it was interrupted and resumed).
        // A kept file starting here, or one that ended there, would miss that part.
        if (recordedChunks > 0) { KeptAudioFiles.delete(directory); return }
        val presetID = runCatching { AudioCaptureClient(context).frozenPreset(sessionID)?.id }.getOrNull()
        val stereoMic = StereoMicrophone.isAvailable(context)
        val requested = RecordingQualityOverrides.resolve(context, presetID)
        val layout = RecordingChannelLayoutStore.get(context)
        val channels = RecordingChannelLayout.effectiveChannelCount(requested, layout, stereoMic)
        val quality = RecordingQualityStorageGuard.effectiveQuality(
            requested,
            runCatching { directory.usableSpace }.getOrNull(),
            channels,
        )
        if (!quality.recordsSeparateKeptAudio) return
        val file = File(directory, "kept-000.${quality.fileExtension}")
        val partial = KeptAudioFiles.partial(file)
        val setup = openKeptAudio(
            channels,
            openSource = openMicrophone,
            openSink = { count -> KeptAudioEncoder.create(quality, partial, count) },
        )
        if (setup == null) { partial.delete(); return }
        val pump = KeptAudioPump(setup)
        // A failed or silent kept file is discarded; the 16 kHz recording and transcript are unaffected.
        val thread = Thread({ KeptAudioFiles.keep(pump, file) }, "kept-audio")
        active = Active(sessionID, pump, thread)
        thread.start()
    }

    private fun stop() {
        val current = active ?: return
        active = null
        finishing[current.sessionID] = current.thread
        current.pump.stop()
        runCatching { current.thread.join(3_000) }
    }

    /**
     * Ends this session's kept file and waits until the encoder has finalized it. Call before reading
     * the file (export): a stopped recording's status can reach the app before the encoder has written
     * its last frames and closed the container. Returns false only if it did not finish in time.
     */
    fun awaitFinalized(sessionID: String, timeoutMillis: Long = 10_000): Boolean {
        synchronized(this) { if (active?.sessionID == sessionID) stop() }
        val thread = synchronized(this) { finishing[sessionID] } ?: return true
        runCatching { thread.join(timeoutMillis) }
        return !thread.isAlive
    }
}

/** A 48 kHz [AudioRecord] as a [KeptAudioSource]; null when the device cannot open it. */
class AudioRecordSource private constructor(private val audio: AudioRecord) : KeptAudioSource {
    /** `startRecording` reports a failed start only through the recording state; without this check it looks like a silent microphone. */
    override fun start() {
        audio.startRecording()
        check(audio.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "The 48 kHz microphone did not start" }
    }
    override fun read(buffer: ByteArray): Int = audio.read(buffer, 0, buffer.size, AudioRecord.READ_BLOCKING)
    override fun stop() { audio.stop() }
    override fun release() = audio.release()

    companion object {
        fun open(channelCount: Int): AudioRecordSource? {
            val config = if (channelCount >= 2) AudioFormat.CHANNEL_IN_STEREO else AudioFormat.CHANNEL_IN_MONO
            val rate = KeptAudioEncoder.SAMPLE_RATE
            val minimum = AudioRecord.getMinBufferSize(rate, config, AudioFormat.ENCODING_PCM_16BIT)
            if (minimum <= 0) return null
            // The service checks the microphone permission before a session starts, but it can be revoked since.
            val audio = try {
                AudioRecord(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, config,
                    AudioFormat.ENCODING_PCM_16BIT, maxOf(minimum, 131_072 * channelCount),
                )
            } catch (_: SecurityException) {
                return null
            }
            if (audio.state != AudioRecord.STATE_INITIALIZED) { audio.release(); return null }
            return AudioRecordSource(audio)
        }
    }
}
