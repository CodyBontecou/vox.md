package md.vox.android

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.platformservices.RecordingPresetSnapshotCodec

/**
 * Debug-only e2e setup: `<applicationId>://debug-e2e-seed?scenario=image-only-capture`.
 *
 * `launch:` cannot pass Android intent extras, so argent tests open this link instead. It makes a
 * freshly installed app ready without onboarding or any system picker, using only sample data:
 *  - the notes folder is a directory inside the app's own container, served by
 *    [TestDocumentsProvider] and emptied on every run;
 *  - onboarding counts as finished and What's New as seen;
 *  - the starter Inbox route (Inbox/{timestamp}.md, Clean processing, Image Alt Text off) is the
 *    active route;
 *  - the draft holds only the bundled sunflower photo (a copy of the googlesamples/mlkit sample,
 *    Apache-2.0) and no text or link.
 * Then it restarts [MainActivity] so it loads that state. It is not in release builds.
 */
class DebugE2ESeedActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val scenario = intent?.data?.getQueryParameter("scenario")
        if (scenario == IMAGE_ONLY_CAPTURE || scenario == AUDIO_ONLY_ROUTE || scenario == AUDIO_ONLY_RECORDING) {
            runBlocking {
                when (scenario) {
                    IMAGE_ONLY_CAPTURE -> seedImageOnlyCapture()
                    AUDIO_ONLY_ROUTE -> seedAudioOnlyRoute()
                    else -> seedAudioOnlyRecording()
                }
            }
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        }
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        )
        finish()
    }

    /**
     * `scenario=audio-only-route`: an empty draft on a Route named "Audio Only" with "Transcribe
     * Recordings" off and audio save mode OFF, next to the starter Inbox route, which transcribes.
     */
    private suspend fun seedAudioOnlyRoute(): CapturePreset {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        seedNotesFolder(repository)
        if (repository.capturePresets().presets.none { it.name == "Inbox" }) {
            repository.saveCapturePreset(StarterRoute.INBOX.preset("Inbox"))
        }
        // Every other Route transcribes again, so a run stopped midway leaves nothing behind.
        repository.capturePresets().presets
            .filter { it.name != AUDIO_ONLY_NAME && !it.transcriptionEnabled }
            .forEach { repository.saveCapturePreset(it.copy(transcriptionEnabled = true)) }
        val existing = repository.capturePresets().presets.firstOrNull { it.name == AUDIO_ONLY_NAME }
        val base = existing ?: StarterRoute.INBOX.preset(AUDIO_ONLY_NAME)
        val route = base.copy(
            noteNameTemplate = AUDIO_ONLY_NOTE,
            transcriptionEnabled = false,
            audioSaveMode = CaptureAudioSaveMode.OFF,
        )
        repository.saveCapturePreset(route)
        repository.selectCapturePreset(route.id)
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
        return route
    }

    /**
     * `scenario=audio-only-recording`: the audio-only Route above plus a finished 5 s phone
     * recording made on it (silence). Emulators have no usable microphone input, so the recording
     * is staged on disk exactly as the recorder leaves it; delivery then runs through the app.
     */
    private suspend fun seedAudioOnlyRecording() {
        val route = seedAudioOnlyRoute()
        val recordings = File(noBackupFilesDir, "recordings")
        recordings.deleteRecursively()
        val sessionID = UUID.randomUUID().toString().lowercase()
        val directory = File(recordings, sessionID).apply { mkdirs() }
        File(directory, "session.properties").writeText(
            """version=1
sessionID=$sessionID
phase=COMPLETED
createdAtEpochMillis=${System.currentTimeMillis() - 5_000}
elapsedMillis=5000
chunkCount=1
failureCode=
sampleRate=16000
channelCount=1
encoding=pcm16le
""",
        )
        File(directory, "chunk-000000.pcm").writeBytes(ByteArray(16_000 * 2 * 5))
        File(directory, "preset-snapshot.json").writeText(RecordingPresetSnapshotCodec.encode(route))
        File(recordings, "latest-session-id").writeText(sessionID)
    }

    private suspend fun seedNotesFolder(repository: CaptureRepository) {
        val documents = File(filesDir, "vox-test-documents")
        File(documents, VAULT).deleteRecursively()
        File(documents, VAULT).mkdirs()
        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT)
        repository.saveDestination(tree.toString(), "Vox QA Notes")
    }

    private suspend fun seedImageOnlyCapture() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository

        val documents = File(filesDir, "vox-test-documents")
        File(documents, VAULT).deleteRecursively()
        File(documents, VAULT).mkdirs()
        val fixture = File(documents, "$FIXTURE_FOLDER/$FIXTURE_NAME")
        fixture.parentFile?.mkdirs()
        assets.open(FIXTURE_NAME).use { input -> fixture.outputStream().use(input::copyTo) }

        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT)
        repository.saveDestination(tree.toString(), "Vox QA Notes")

        val inbox = repository.capturePresets().presets.firstOrNull { it.name == "Inbox" }
            ?: StarterRoute.INBOX.preset("Inbox").also { repository.saveCapturePreset(it) }
        repository.selectCapturePreset(inbox.id)

        // Start from an empty draft, then stage only the photo.
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
        val photo: Uri = DocumentsContract.buildDocumentUri(TestDocumentsProvider.AUTHORITY, "$FIXTURE_FOLDER/$FIXTURE_NAME")
        repository.addDraftAttachment(photo.toString(), FIXTURE_NAME, "image/jpeg", true)
    }

    private companion object {
        const val IMAGE_ONLY_CAPTURE = "image-only-capture"
        const val AUDIO_ONLY_ROUTE = "audio-only-route"
        const val AUDIO_ONLY_RECORDING = "audio-only-recording"
        const val AUDIO_ONLY_NAME = "Audio Only"
        const val AUDIO_ONLY_NOTE = "audio-only-take.md"
        const val VAULT = "vault"
        const val FIXTURE_FOLDER = "fixtures"
        const val FIXTURE_NAME = "vox-label-sunflower.jpg"
    }
}
