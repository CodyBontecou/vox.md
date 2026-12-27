package md.vox.android

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.capturedomain.RecordingQuality
import md.vox.android.platformservices.RecordingPresetSnapshotCodec
import md.vox.android.platformservices.RecordingQualityOverrides
import md.vox.android.platformservices.RecordingQualityStore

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
 *
 * `scenario=voice-quality&quality=speech|high|lossless` is the same setup for Recording Quality: an
 * empty draft, the Inbox route keeping its audio in the notes folder's Attachments and embedding it
 * in the note, no per-Route quality override, and Settings › Recording Quality set to `quality`.
 * Adding `&folder=picker` puts the notes folder on Android's real storage provider instead: it
 * creates Download/[PICKED_FOLDER], opens the system folder picker there, and empties and uses that
 * folder once it is granted (any other pick is refused). The audio is then named [PICKED_AUDIO_NAME],
 * so a test can compare the name on disk with the name in the note.
 *
 * Then it restarts [MainActivity] so it loads that state. It is not in release builds.
 */
class DebugE2ESeedActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val scenario = intent?.data?.getQueryParameter("scenario")
        if (scenario == VOICE_QUALITY) {
            val quality = RecordingQuality.fromStorageValue(intent?.data?.getQueryParameter("quality")) ?: RecordingQuality.DEFAULT
            runBlocking { seedVoiceQuality() }
            RecordingQualityStore.set(this, quality)
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
            if (intent?.data?.getQueryParameter("folder") == "picker") {
                if (savedInstanceState == null) pickRealFolder()
                return
            }
        }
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
        if (scenario != null && scenario.startsWith(KEYBOARD_MODELS_PREFIX)) {
            seedKeyboardModels(scenario.removePrefix(KEYBOARD_MODELS_PREFIX).toIntOrNull() ?: 0)
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        }
        if (scenario == SCANNER_SETTINGS_UNSET) {
            runBlocking { seedVault((application as VoxApplication).compositionRoot.captureRepository) }
            getSharedPreferences(ScannerSettings.PREFERENCES, MODE_PRIVATE).edit()
                .remove(ScannerSettings.PAGE_SIZE_KEY)
                .remove(ScannerSettings.JPEG_QUALITY_KEY)
                .remove(ScannerSettings.RECOGNIZES_TEXT_KEY)
                .commit()
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        }
        if (scenario == KEYBOARD_ROUTES) {
            runBlocking { seedKeyboardRoutes() }
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        }
        openApp()
    }

    private fun openApp() {
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        )
        finish()
    }

    private fun pickRealFolder() {
        // Apps may create folders in Download without a permission; reading them still needs the grant.
        File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), PICKED_FOLDER).mkdirs()
        @Suppress("DEPRECATION")
        startActivityForResult(
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).putExtra(
                DocumentsContract.EXTRA_INITIAL_URI,
                DocumentsContract.buildDocumentUri(EXTERNAL_STORAGE_AUTHORITY, PICKED_DOCUMENT_ID),
            ),
            PICK_FOLDER_REQUEST,
        )
    }

    @Deprecated("Platform activity result used by the debug-only seed")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        val tree = data?.data
        if (requestCode != PICK_FOLDER_REQUEST || resultCode != RESULT_OK || tree == null) return finish()
        // The folder is emptied below, so nothing but the test's own folder is accepted.
        check(tree.authority == EXTERNAL_STORAGE_AUTHORITY && DocumentsContract.getTreeDocumentId(tree) == PICKED_DOCUMENT_ID) {
            "Pick Download/$PICKED_FOLDER"
        }
        contentResolver.takePersistableUriPermission(
            tree,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
        contentResolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(tree, PICKED_DOCUMENT_ID),
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
            null,
            null,
            null,
        )?.use { children ->
            while (children.moveToNext()) {
                DocumentsContract.deleteDocument(contentResolver, DocumentsContract.buildDocumentUriUsingTree(tree, children.getString(0)))
            }
        }
        runBlocking {
            val repository = (application as VoxApplication).compositionRoot.captureRepository
            repository.saveDestination(tree.toString(), PICKED_FOLDER)
            repository.saveCapturePreset(
                repository.capturePresets().activePreset.copy(audioFilenameTemplate = PICKED_AUDIO_NAME),
            )
        }
        openApp()
    }

    private suspend fun seedVoiceQuality() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        seedVault(repository)

        val starter = repository.capturePresets().presets.firstOrNull { it.name == "Inbox" }
            ?: StarterRoute.INBOX.preset("Inbox")
        val inbox = starter.copy(audioSaveMode = CaptureAudioSaveMode.ATTACHMENTS_FOLDER, embedAudioInMarkdown = true, audioFilenameTemplate = "")
        repository.saveCapturePreset(inbox)
        RecordingQualityOverrides.set(this, inbox.id, null)
        repository.selectCapturePreset(inbox.id)
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
    }

    /**
     * `scenario=audio-only-route`: an empty draft on a Route named "Audio Only" with "Transcribe
     * Recordings" off and audio save mode OFF, next to the starter Inbox route, which transcribes.
     */
    private suspend fun seedAudioOnlyRoute(): CapturePreset {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        seedVault(repository)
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

    /** An empty notes folder inside the app's own container; returns the folder that holds it. */
    private suspend fun seedVault(repository: CaptureRepository): File {
        val documents = File(filesDir, "vox-test-documents")
        File(documents, VAULT).deleteRecursively()
        File(documents, VAULT).mkdirs()
        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT)
        repository.saveDestination(tree.toString(), "Vox QA Notes")
        return documents
    }

    private suspend fun seedImageOnlyCapture() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository

        val documents = seedVault(repository)
        val fixture = File(documents, "$FIXTURE_FOLDER/$FIXTURE_NAME")
        fixture.parentFile?.mkdirs()
        assets.open(FIXTURE_NAME).use { input -> fixture.outputStream().use(input::copyTo) }

        val inbox = repository.capturePresets().presets.firstOrNull { it.name == "Inbox" }
            ?: StarterRoute.INBOX.preset("Inbox").also { repository.saveCapturePreset(it) }
        repository.selectCapturePreset(inbox.id)

        // Start from an empty draft, then stage only the photo.
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
        val photo: Uri = DocumentsContract.buildDocumentUri(TestDocumentsProvider.AUTHORITY, "$FIXTURE_FOLDER/$FIXTURE_NAME")
        repository.addDraftAttachment(photo.toString(), FIXTURE_NAME, "image/jpeg", true)
    }

    /**
     * `keyboard-routes`: Inbox (active) and Meeting Notes are pinned, Journal is enabled but not
     * pinned, and the keyboard is back on "Type here". Every other Route is removed, except the
     * undeletable default one, which is disabled.
     */
    private suspend fun seedKeyboardRoutes() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        val documents = File(filesDir, "vox-test-documents")
        File(documents, VAULT).deleteRecursively()
        File(documents, VAULT).mkdirs()
        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT)
        repository.saveDestination(tree.toString(), "Vox QA Notes")

        val previous = repository.capturePresets().presets
        val inbox = StarterRoute.INBOX.preset("Inbox").copy(isPinned = true)
        repository.saveCapturePreset(inbox)
        repository.saveCapturePreset(StarterRoute.MEETING_NOTES.preset("Meeting Notes").copy(isPinned = true))
        repository.saveCapturePreset(StarterRoute.JOURNAL.preset("Journal"))
        repository.selectCapturePreset(inbox.id)
        previous.forEach { route ->
            runCatching { repository.deleteCapturePreset(route.id) }
                .onFailure { repository.saveCapturePreset(route.copy(isEnabled = false, isPinned = false)) }
        }
        KeyboardDestinationStore.write(this, KeyboardDestination.TYPE_HERE)
    }

    /**
     * `keyboard-models-N`: exactly N sample Vosk models count as installed (N = 0, 1 or 2) and the
     * first is selected. Each is a stub directory with the files the installer checks for, so it is
     * ready for selection without a download. Every other installed model directory, the bundled
     * Whisper included, is removed so the count is exact.
     */
    private fun seedKeyboardModels(count: Int) {
        val root = File(noBackupFilesDir, "speech-models-v1").apply { mkdirs() }
        val sample = listOf("vosk-small-en-us-0.15", "vosk-small-de-0.15")
        root.listFiles()?.filter { it.isDirectory }?.forEach { it.deleteRecursively() }
        sample.take(count).forEach { id ->
            File(root, "$id/conf").mkdirs()
            File(root, "$id/am").mkdirs()
            File(root, "$id/conf/model.conf").writeText("--sample\n")
            File(root, "$id/am/final.mdl").writeText("sample")
            File(root, "$id/vox-model.properties").writeText("id=$id\n")
        }
        val manager = md.vox.android.platformservices.SpeechModelManager.get(this)
        manager.refresh()
        if (count > 0) manager.select(sample.first()) else manager.selectAutomatic()
    }

    private companion object {
        const val EXTERNAL_STORAGE_AUTHORITY = "com.android.externalstorage.documents"
        const val PICKED_FOLDER = "vox-e2e-real-folder"
        const val PICKED_DOCUMENT_ID = "primary:Download/$PICKED_FOLDER"
        const val PICKED_AUDIO_NAME = "real-folder-take"
        const val PICK_FOLDER_REQUEST = 1

        const val KEYBOARD_MODELS_PREFIX = "keyboard-models-"

        /** Forgets the scanner choices, as on a fresh install. Relaunch the app: it caches them. */
        const val SCANNER_SETTINGS_UNSET = "scanner-settings-unset"

        const val KEYBOARD_ROUTES = "keyboard-routes"
        const val IMAGE_ONLY_CAPTURE = "image-only-capture"
        const val VOICE_QUALITY = "voice-quality"
        const val AUDIO_ONLY_ROUTE = "audio-only-route"
        const val AUDIO_ONLY_RECORDING = "audio-only-recording"
        const val AUDIO_ONLY_NAME = "Audio Only"
        const val AUDIO_ONLY_NOTE = "audio-only-take.md"
        const val VAULT = "vault"
        const val FIXTURE_FOLDER = "fixtures"
        const val FIXTURE_NAME = "vox-label-sunflower.jpg"
    }
}
