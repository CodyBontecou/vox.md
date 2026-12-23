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
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import md.vox.android.capturedomain.RecordingQuality
import md.vox.android.capturedomain.RecordingQualityStorageGuard

/**
 * Keeps a 48 kHz copy of a recording (High = AAC .m4a, Lossless = FLAC) beside the unchanged
 * 16 kHz mono stream that transcription reads. It follows [RecordingStatusRegistry], so the
 * foreground recorder itself is untouched: a failure here can never affect the transcript.
 * Files are `kept-NNN.<ext>` inside the recording's directory, one per record/pause segment.
 */
object KeptAudioRecorder {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var started = false
    private var active: Active? = null

    private class Active(val sessionID: String, val audio: AudioRecord, val encoder: KeptAudioEncoder, val thread: Thread) {
        @Volatile var running = true
    }

    @Synchronized
    fun install(context: Context) {
        if (started) return
        started = true
        val app = context.applicationContext
        scope.launch {
            RecordingStatusRegistry.status.collect { status ->
                val recording = status.phase == RecordingPhase.RECORDING && status.sessionID != null
                synchronized(this@KeptAudioRecorder) {
                    if (!recording || active?.sessionID != status.sessionID) stop()
                    if (recording && active == null) start(app, status.sessionID!!)
                }
            }
        }
    }

    private fun start(context: Context, sessionID: String) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
        val directory = File(context.noBackupFilesDir, "recordings/$sessionID")
        if (!directory.isDirectory) return
        val presetID = runCatching { AudioCaptureClient(context).frozenPreset(sessionID)?.id }.getOrNull()
        val quality = RecordingQualityStorageGuard.effectiveQuality(
            RecordingQualityOverrides.resolve(context, presetID),
            runCatching { directory.usableSpace }.getOrNull(),
        )
        if (!quality.recordsSeparateKeptAudio) return
        val segment = directory.listFiles { file -> file.name.startsWith("kept-") }?.size ?: 0
        val file = File(directory, "kept-${segment.toString().padStart(3, '0')}.${quality.fileExtension}")
        val rate = KeptAudioEncoder.SAMPLE_RATE
        runCatching {
            val minimum = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            if (minimum <= 0) return
            val audio = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION, rate,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(minimum, 32_768),
            )
            if (audio.state != AudioRecord.STATE_INITIALIZED) { audio.release(); return }
            val encoder = KeptAudioEncoder.create(quality, file)
            if (encoder == null) { audio.release(); return }
            lateinit var holder: Active
            val thread = Thread({
                val buffer = ByteArray(8_192)
                try {
                    audio.startRecording()
                    while (holder.running) {
                        val read = audio.read(buffer, 0, buffer.size, AudioRecord.READ_BLOCKING)
                        if (read <= 0) break
                        encoder.write(buffer, read)
                    }
                } catch (_: Throwable) {
                    runCatching { encoder.abort() }
                    holder.running = false
                    return@Thread
                } finally {
                    runCatching { audio.stop() }
                    audio.release()
                }
                runCatching { encoder.finish() }
            }, "kept-audio")
            holder = Active(sessionID, audio, encoder, thread)
            active = holder
            thread.start()
        }
    }

    private fun stop() {
        val current = active ?: return
        active = null
        current.running = false
        runCatching { current.thread.join(3_000) }
    }
}
