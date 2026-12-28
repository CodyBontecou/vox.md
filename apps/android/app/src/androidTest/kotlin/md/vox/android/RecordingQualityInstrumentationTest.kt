package md.vox.android

import android.Manifest
import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock
import android.provider.DocumentsContract
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.system.Os
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureSubmitResult
import md.vox.android.capturedomain.RecordingQuality
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.KeptAudioEncoder
import md.vox.android.platformservices.KeptAudioFiles
import md.vox.android.platformservices.KeptAudioPump
import md.vox.android.platformservices.KeptAudioSetup
import md.vox.android.platformservices.KeptAudioSink
import md.vox.android.platformservices.KeptAudioSource
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingPresetSnapshotCodec
import md.vox.android.platformservices.RecordingQualityOverrides
import md.vox.android.platformservices.RecordingStatusRegistry
import md.vox.android.platformservices.RecordingTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.RecordingTranscriptionState
import md.vox.android.platformservices.SpeechModelManager
import md.vox.android.platformservices.VoiceAutoStopSettings
import md.vox.android.platformservices.VoiceAutoStopSettingsStore
import md.vox.android.platformservices.deleteRetainedAndKeptAudio
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Which audio of a recording is exported, delivered, transcribed and deleted at each Recording Quality. */
@RunWith(AndroidJUnit4::class)
class RecordingQualityInstrumentationTest {
    @get:Rule val paidAccess = PaidAccessRule()

    private val context: Context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val audio get() = AudioCaptureClient(context)
    private val sessions = mutableListOf<String>()

    @After fun cleanUp() {
        val transcription = RecordingTranscriptionClient.get(context)
        sessions.forEach { transcription.clear(it); audio.deleteRecording(it) }
    }

    private fun route(audioFilenameTemplate: String = "") = CapturePreset(
        id = UUID.randomUUID().toString(), name = "Quality", symbol = "mic", revision = 1,
        logicalFolder = "Inbox", noteNameTemplate = "quality-{id}.md", metadataFields = emptyList(),
        audioSaveMode = CaptureAudioSaveMode.ATTACHMENTS_FOLDER,
        attachmentsFolder = "Attachments", embedAudioInMarkdown = true, audioFilenameTemplate = audioFilenameTemplate,
    )

    private fun tone(rate: Int, seconds: Int): ByteArray = ByteBuffer.allocate(rate * seconds * 2).order(ByteOrder.LITTLE_ENDIAN)
        .also { buffer -> repeat(rate * seconds) { buffer.putShort((sin(2 * PI * 440 * it / rate) * 8_000).toInt().toShort()) } }.array()

    /** A finished recording: its 16 kHz chunk, plus the kept file the recorder leaves at [quality]. */
    private fun recording(quality: RecordingQuality, pcm: ByteArray = tone(16_000, 1), keptSeconds: Int = 1): String {
        val id = UUID.randomUUID().toString()
        val source = File(context.cacheDir, "quality-source").apply { deleteRecursively(); mkdirs() }
        File(source, "chunk-000000.pcm").writeBytes(pcm)
        assertTrue(audio.importWearRecording(id, 1_700_000_000_000, pcm.size / 32L, 1, source, RecordingPresetSnapshotCodec.encode(route()).toByteArray()))
        source.deleteRecursively()
        sessions += id
        if (quality.recordsSeparateKeptAudio) {
            val encoder = checkNotNull(KeptAudioEncoder.create(quality, File(directory(id), "kept-000.${quality.fileExtension}")))
            tone(48_000, keptSeconds).let { encoder.write(it, it.size) }
            encoder.finish()
        }
        return id
    }

    private fun directory(id: String) = File(context.noBackupFilesDir, "recordings/$id")
    private fun wav(id: String) = ByteArrayOutputStream().also { assertTrue(audio.exportWav(id, it)) }.toByteArray()
    private fun read(uri: String) = context.contentResolver.openInputStream(Uri.parse(uri))!!.use { it.readBytes() }
    private fun export(id: String): Pair<String, ByteArray> = runBlocking {
        val uri = checkNotNull(exportRecordingForCapture(context, audio, id))
        recordingAudioDisplayName(id, uri).substringAfterLast('.') to read(uri)
    }

    private fun exportedExtension(id: String) =
        recordingAudioDisplayName(id, runBlocking { exportRecordingForCapture(context, audio, id) }).substringAfterLast('.')

    private fun assertWav16kMono(bytes: ByteArray) {
        assertEquals("RIFF", String(bytes, 0, 4, Charsets.US_ASCII))
        val header = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(1, header.getShort(22).toInt())
        assertEquals(16_000, header.getInt(24))
    }

    @Test fun theSingleKeptFileIsExportedAndSpeechExportsTheWav() {
        for (quality in RecordingQuality.entries) {
            val id = recording(quality)
            val (extension, bytes) = export(id)
            assertEquals(quality.fileExtension, extension)
            if (quality.recordsSeparateKeptAudio) assertArrayEquals(KeptAudioFiles.find(context, id)!!.readBytes(), bytes)
            else assertWav16kMono(bytes)
            // Whatever is kept, the 16 kHz mono audio stays available and complete.
            assertWav16kMono(wav(id))
            assertEquals(44 + 32_000, wav(id).size)
        }
    }

    @Test fun anythingButOneFinishedKeptFileExportsTheWavUnderAWavName() {
        val leftovers = mapOf<String, (File) -> Unit>(
            "none (the second microphone was refused)" to { it.delete() },
            "two files" to { it.copyTo(File(it.parentFile, "kept-001.m4a")) },
            "empty" to { it.writeBytes(ByteArray(0)) },
            "unfinished (the process was killed)" to { it.renameTo(KeptAudioFiles.partial(it)) },
        )
        for ((name, leave) in leftovers) {
            val id = recording(RecordingQuality.HIGH)
            leave(File(directory(id), "kept-000.m4a"))
            val (extension, bytes) = export(id)
            assertEquals(name, "wav", extension)
            assertArrayEquals(name, wav(id), bytes)
        }
    }

    /** The real encoder, on a file that can no longer be written when the recording ends (as on full storage or an I/O error). */
    @Test fun aKeptFileThatCannotBeCompletedIsReplacedByTheWav() {
        for (quality in listOf(RecordingQuality.HIGH, RecordingQuality.LOSSLESS)) for (writesFail in listOf(false, true)) {
            val name = "$quality, writes fail: $writesFail"
            val id = recording(RecordingQuality.SPEECH)
            val file = File(directory(id), "kept-000.${quality.fileExtension}")
            val partial = KeptAudioFiles.partial(file)
            val encoder = checkNotNull(KeptAudioEncoder.create(quality, partial))
            val sink = object : KeptAudioSink by encoder {
                override fun finish() {
                    if (writesFail) {
                        // FLAC: its length is written through a new descriptor. M4A: the muxer writes through its open one,
                        // and its stop() reports success, so only reading the file back finds this.
                        if (quality == RecordingQuality.LOSSLESS) assertTrue(partial.setReadOnly())
                        else assertTrue(failWritesTo(partial) > 0)
                    }
                    encoder.finish()
                }
            }
            assertEquals(name, !writesFail, KeptAudioFiles.keep(pump(sink), file))
            assertEquals(name, if (writesFail) null else file, KeptAudioFiles.find(context, id))
            assertEquals(name, !writesFail, directory(id).listFiles().orEmpty().any { it.name.startsWith("kept-") })
            val (extension, bytes) = export(id)
            assertEquals(name, if (writesFail) "wav" else quality.fileExtension, extension)
            if (writesFail) assertArrayEquals(name, wav(id), bytes)
        }
    }

    /**
     * Makes every later write to [file] through a descriptor this process has open fail, and only the writes: each
     * becomes a file in memory that is sealed against writing. Returns how many descriptors there were.
     */
    private fun failWritesTo(file: File): Int {
        val open = File("/proc/self/fd").list().orEmpty().filter { number ->
            runCatching { Os.readlink("/proc/self/fd/$number") }.getOrNull()?.endsWith(file.path.substringAfter("no_backup")) == true
        }
        // linux/memfd.h and linux/fcntl.h: MFD_ALLOW_SEALING, F_ADD_SEALS, F_SEAL_WRITE.
        val sealed = Os.memfd_create("sealed", 2)
        Os.fcntlInt(sealed, 1033, 8)
        open.forEach { Os.dup2(sealed, it.toInt()) }
        Os.close(sealed)
        return open.size
    }

    /** Feeds [sink] one second of tone, then stops as the recorder does. */
    private fun pump(sink: KeptAudioSink): KeptAudioPump {
        val pcm = ByteArrayInputStream(tone(48_000, 1))
        lateinit var pump: KeptAudioPump
        val source = object : KeptAudioSource {
            override fun start() = Unit
            override fun read(buffer: ByteArray) = pcm.read(buffer).also { if (it <= 0) pump.stop() }
            override fun stop() = Unit
            override fun release() = Unit
        }
        return KeptAudioPump(KeptAudioSetup(source, sink, 1)).also { pump = it }
    }

    /** Lossless passes the 100 MB delivery limit in about 36 minutes, long before the WAV of the same take does. */
    @Test fun aKeptFileTooLargeToDeliverIsReplacedByTheWavInTheNote() {
        val id = recording(RecordingQuality.LOSSLESS)
        val kept = File(directory(id), "kept-000.flac")
        RandomAccessFile(kept, "rw").use { it.setLength(MAX_DELIVERED_AUDIO_BYTES) }
        assertEquals("flac", exportedExtension(id))
        RandomAccessFile(kept, "rw").use { it.setLength(MAX_DELIVERED_AUDIO_BYTES + 1) }
        val (extension, bytes) = export(id)
        assertEquals("wav", extension)
        assertArrayEquals(wav(id), bytes)
        assertEquals("wav", runBlocking { configuredTranscriptAudioSource(context, audio, id, route()) }!!.displayName.substringAfterLast('.'))
        val (name, delivered) = deliver(route(), id)
        assertTrue(name, name.endsWith(".wav"))
        assertArrayEquals(wav(id), delivered)
        // The user can still get the full-quality file from the Recording Queue.
        assertEquals("flac", recordingAudioExtension(context, id))
    }

    /** Recording Queue: Export Audio and Share Audio give the kept file, under its own name and type. */
    @Test fun theQueueExportsAndSharesTheKeptFileOrTheWav() {
        val types = mapOf("wav" to "audio/wav", "m4a" to "audio/mp4", "flac" to "audio/flac")
        for (quality in RecordingQuality.entries) {
            val id = recording(quality)
            val expected = KeptAudioFiles.find(context, id)?.readBytes() ?: wav(id)
            val extension = recordingAudioExtension(context, id)
            assertEquals(quality.fileExtension, extension)
            val exported = ByteArrayOutputStream()
            assertTrue(writeRecordingAudio(context, audio, id, extension, exported))
            assertArrayEquals(expected, exported.toByteArray())

            val share = checkNotNull(runBlocking { prepareRecordingAudioShare(context, audio, id) })
            assertEquals(types.getValue(extension), share.type)
            val shared = checkNotNull(share.clipData).getItemAt(0).uri
            assertTrue("$shared", shared.path!!.endsWith("vox-recording-${id.take(8)}.$extension"))
            assertArrayEquals(expected, read(shared.toString()))
        }
        // Deleted between choosing the file name and writing it: a failed export, never a WAV named .flac.
        val gone = recording(RecordingQuality.LOSSLESS)
        assertTrue(KeptAudioFiles.delete(directory(gone)))
        assertFalse(writeRecordingAudio(context, audio, gone, "flac", ByteArrayOutputStream()))
    }

    @Test fun deletingTheAudioOfARecordingDeletesItsKeptFileToo() {
        for (quality in RecordingQuality.entries) {
            val id = recording(quality)
            assertTrue(audio.deleteRetainedAndKeptAudio(context, id))
            assertNull(KeptAudioFiles.find(context, id))
            assertTrue(directory(id).listFiles().orEmpty().none { it.name.startsWith("kept-") || it.name.startsWith("chunk-") })
            assertNull(runBlocking { exportRecordingForCapture(context, audio, id) })
        }
    }

    /** Through the production repository: the note embeds the kept file and the vault holds its exact bytes. */
    @Test fun theDeliveredNoteEmbedsTheKeptFile() {
        for (quality in RecordingQuality.entries) for (template in listOf("", "{preset}-{id8}")) {
            val id = recording(quality)
            val (name, delivered) = deliver(route(template), id)
            assertTrue("$quality: $name", name.endsWith(".${quality.fileExtension}"))
            if (template.isNotEmpty()) assertEquals("Quality-${id.take(8)}.${quality.fileExtension}", name)
            assertArrayEquals(export(id).second, delivered)
        }
    }

    /** Two recordings of one day on a Route that names its audio {date}: the second name changes, its format's extension does not. */
    @Test fun aRepeatedAudioNameKeepsTheExtensionOfItsFormat() {
        for (quality in RecordingQuality.entries) {
            val ids = listOf(recording(quality), recording(quality, keptSeconds = 2, pcm = tone(16_000, 2)))
            val (first, second) = deliver(route("{date}"), ids)
            val extension = Regex.escape(quality.fileExtension)
            assertTrue("$quality: ${first.first}", Regex("""\d{4}-\d{2}-\d{2}\.$extension""").matches(first.first))
            val base = Regex.escape(first.first.substringBeforeLast('.'))
            assertTrue("$quality: ${second.first}", Regex("""$base-[0-9a-f]{8}\.$extension""").matches(second.first))
            // Read after both deliveries: neither recording replaced the other.
            assertArrayEquals("$quality", export(ids[0]).second, first.second)
            assertArrayEquals("$quality", export(ids[1]).second, second.second)
        }
    }

    private fun deliver(route: CapturePreset, id: String): Pair<String, ByteArray> = deliver(route, listOf(id)).single()

    /** Delivers [ids] in order on [route] into one empty test vault; returns each note's embedded attachment name and bytes. */
    private fun deliver(route: CapturePreset, ids: List<String>): List<Pair<String, ByteArray>> = runBlocking {
        val repository = (context.applicationContext as VoxApplication).compositionRoot.captureRepository
        val originalDestination = repository.currentDestination()
        val originalPresetID = repository.capturePresets().activePresetID
        val resolver = context.contentResolver
        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, TestDocumentsProvider.ROOT_ID)
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, TestDocumentsProvider.ROOT_ID)
        val folder = DocumentsContract.createDocument(resolver, root, DocumentsContract.Document.MIME_TYPE_DIR, "quality-${UUID.randomUUID()}")!!
        val folderID = DocumentsContract.getDocumentId(folder)
        val folderTree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, folderID)
        try {
            repository.saveCapturePreset(route.copy(destination = CaptureDestination(UUID.randomUUID().toString(), "Quality", folderTree.toString())))
            repository.selectCapturePreset(route.id)
            ids.map { id ->
                val uri = checkNotNull(exportRecordingForCapture(context, audio, id))
                repository.prepareVoiceDraft("Hello", null, id, uri, recordingAudioDisplayName(id, uri), repository.capturePresets().activePreset)
                val result = repository.submit("Hello", null)
                assertTrue("$result", result is CaptureSubmitResult.Delivered)
                val requestID = (result as CaptureSubmitResult.Delivered).requestID
                val note = read(DocumentsContract.buildDocumentUriUsingTree(folderTree, "$folderID/Inbox/quality-$requestID.md").toString()).decodeToString()
                checkNotNull(Regex("""Attachments/([^\]|)]+)""").find(note)) { note }.groupValues[1]
            }.map { name -> name to read(DocumentsContract.buildDocumentUriUsingTree(folderTree, "$folderID/Attachments/$name").toString()) }
        } finally {
            repository.selectCapturePreset(originalPresetID)
            if (repository.capturePresets().presets.any { it.id == route.id }) repository.deleteCapturePreset(route.id)
            if (originalDestination != null) repository.saveDestination(originalDestination.treeUri, originalDestination.displayName)
            DocumentsContract.deleteDocument(resolver, folder)
        }
    }

    /**
     * Speech in the 16 kHz audio, a tone of another length in the kept file: the transcript is the same at every
     * quality, and a recording with only a kept file has nothing to transcribe. Needs the default speech model,
     * which the app downloads on first start, and an English system voice; skipped without them, so it is left out
     * of the general suite, where the model gate accepts no skipped test. Run it with
     * `-Pandroid.testInstrumentationRunnerArguments.speechModelSeconds=600` to wait for that download.
     */
    @Test @ProvisionedModelTest fun transcriptionReadsTheSixteenKilohertzAudioAtEveryQuality() {
        val transcription = RecordingTranscriptionClient.get(context)
        assumeTrue("no speech model installed", awaitModel())
        val speech = synthesize("The quick brown fox jumps over the lazy dog.")
        assumeTrue("no system voice", speech != null)
        android.util.Log.i("RecordingQualityTest", "speech ${checkNotNull(speech).size / 32} ms")
        val transcripts = RecordingQuality.entries.associateWith { quality ->
            val id = recording(quality, checkNotNull(speech), keptSeconds = 9)
            transcription.process(id)
            val state = awaitEnd(transcription, id)
            assertEquals("$quality: ${state.failureCode}", RecordingTranscriptionPhase.COMPLETED, state.phase)
            state.transcript.orEmpty().trim()
        }
        android.util.Log.i("RecordingQualityTest", "transcripts $transcripts")
        assertTrue("$transcripts", transcripts.getValue(RecordingQuality.SPEECH).lowercase().contains("brown fox"))
        assertEquals("$transcripts", 1, transcripts.values.toSet().size)
        for (quality in listOf(RecordingQuality.HIGH, RecordingQuality.LOSSLESS)) {
            val id = recording(quality)
            assertTrue(File(directory(id), "chunk-000000.pcm").delete())
            assertNotNull(KeptAudioFiles.find(context, id))
            transcription.process(id)
            assertEquals("audioUnavailable", awaitEnd(transcription, id).failureCode)
        }
    }

    /**
     * Records through the foreground service at each quality, with a pause. Asserts format and length of what is
     * exported. A microphone that delivers only silence, or that cannot be opened twice, falls back to the WAV.
     */
    @Test fun recordingAtEachQualityKeepsThatFormatAndTheWav() {
        for (permission in listOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.POST_NOTIFICATIONS)) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("pm grant ${context.packageName} $permission")
                .use { FileInputStream(it.fileDescriptor).use { stream -> stream.readBytes() } }
        }
        val autoStop = VoiceAutoStopSettingsStore.get(context)
        val previous = autoStop.state.value
        autoStop.update(VoiceAutoStopSettings(enabled = false))
        val results = mutableListOf<String>()
        try {
            for (quality in RecordingQuality.entries) {
                val preset = route()
                RecordingQualityOverrides.set(context, preset.id, quality)
                try {
                    audio.dismissResult()
                    audio.start(preset)
                    val id = awaitPhase(RecordingPhase.RECORDING)
                    sessions += id
                    SystemClock.sleep(5_000)
                    audio.pause()
                    awaitPhase(RecordingPhase.PAUSED)
                    // Exporting from the queue while paused gives the audio so far and must not end the kept file.
                    assertEquals("wav", recordingAudioExtension(context, id))
                    SystemClock.sleep(1_000)
                    audio.resume()
                    awaitPhase(RecordingPhase.RECORDING)
                    SystemClock.sleep(5_000)
                    audio.stop()
                    awaitPhase(RecordingPhase.COMPLETED)
                    val (extension, bytes) = export(id)
                    val wav = wav(id)
                    assertWav16kMono(wav)
                    val wavMillis = (wav.size - 44) / 32.0
                    assertTrue("wav is $wavMillis ms", wavMillis in 8_000.0..13_000.0)
                    if (extension == "wav") {
                        assertArrayEquals(wav, bytes)
                        results += "$quality=wav"
                        continue
                    }
                    assertEquals(quality.fileExtension, extension)
                    val extractor = MediaExtractor()
                    val format = try {
                        extractor.setDataSource(KeptAudioFiles.find(context, id)!!.path); extractor.getTrackFormat(0)
                    } finally { extractor.release() }
                    assertEquals(48_000, format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
                    assertEquals(1, format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                    val keptMillis = format.getLong(MediaFormat.KEY_DURATION) / 1_000.0
                    assertEquals("$quality length", wavMillis, keptMillis, 1_000.0)
                    results += "$quality=$extension ${keptMillis.toInt()} ms, wav ${wavMillis.toInt()} ms"
                } finally {
                    RecordingQualityOverrides.set(context, preset.id, null)
                }
            }
        } finally {
            autoStop.update(previous)
            audio.dismissResult()
            android.util.Log.i("RecordingQualityTest", results.joinToString())
        }
        assertFalse(results.isEmpty())
    }

    private fun awaitPhase(phase: RecordingPhase): String {
        val deadline = SystemClock.uptimeMillis() + 10_000
        while (SystemClock.uptimeMillis() < deadline) {
            val status = RecordingStatusRegistry.status.value
            if (status.phase == phase) return requireNotNull(status.sessionID)
            SystemClock.sleep(50)
        }
        error("timed out waiting for $phase; last=${RecordingStatusRegistry.status.value}")
    }

    private fun awaitModel(): Boolean {
        val seconds = InstrumentationRegistry.getArguments().getString("speechModelSeconds")?.toLong() ?: 5
        val deadline = SystemClock.uptimeMillis() + seconds * 1_000
        while (SystemClock.uptimeMillis() < deadline) {
            if (SpeechModelManager.get(context).selectedModelID() != null) return true
            SystemClock.sleep(250)
        }
        return false
    }

    private fun awaitEnd(client: RecordingTranscriptionClient, id: String): RecordingTranscriptionState {
        val deadline = SystemClock.uptimeMillis() + 180_000
        while (SystemClock.uptimeMillis() < deadline) {
            client.states.value[id]?.takeIf {
                it.phase == RecordingTranscriptionPhase.COMPLETED || it.phase == RecordingTranscriptionPhase.FAILED
            }?.let { return it }
            SystemClock.sleep(200)
        }
        error("transcription did not finish: ${client.states.value[id]}")
    }

    /** [text] spoken by the system voice as 16 kHz mono PCM, or null without a voice. */
    private fun synthesize(text: String): ByteArray? {
        val ready = CountDownLatch(1)
        var status = TextToSpeech.ERROR
        val voice = TextToSpeech(context) { status = it; ready.countDown() }
        val file = File(context.cacheDir, "quality-speech.wav")
        try {
            if (!ready.await(20, TimeUnit.SECONDS) || status != TextToSpeech.SUCCESS) return null
            if (voice.setLanguage(java.util.Locale.US) < TextToSpeech.LANG_AVAILABLE) return null
            val done = CountDownLatch(1)
            var ok = false
            voice.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) = Unit
                override fun onDone(id: String?) { ok = true; done.countDown() }
                @Deprecated("Deprecated in Java") override fun onError(id: String?) = done.countDown()
            })
            if (voice.synthesizeToFile(text, null, file, "quality") != TextToSpeech.SUCCESS) return null
            if (!done.await(40, TimeUnit.SECONDS) || !ok) return null
            val bytes = file.readBytes()
            val header = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val rate = header.getInt(24)
            var offset = 12
            while (String(bytes, offset, 4, Charsets.US_ASCII) != "data") offset += 8 + header.getInt(offset + 4)
            val samples = header.apply { position(offset + 8) }.slice().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            val frames = (samples.remaining().toLong() * 16_000 / rate).toInt()
            val out = ByteBuffer.allocate(frames * 2).order(ByteOrder.LITTLE_ENDIAN)
            repeat(frames) { out.putShort(samples.get((it.toLong() * rate / 16_000).toInt())) }
            return out.array()
        } finally {
            voice.shutdown()
            file.delete()
        }
    }
}
