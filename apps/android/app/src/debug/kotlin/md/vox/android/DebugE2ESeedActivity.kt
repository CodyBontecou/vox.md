package md.vox.android

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import java.io.File
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.capturedomain.RecordingQuality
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
        }
        if (scenario == IMAGE_ONLY_CAPTURE) {
            runBlocking { seedImageOnlyCapture() }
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
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        )
        finish()
    }

    private suspend fun seedVoiceQuality() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        seedVault(repository)

        val starter = repository.capturePresets().presets.firstOrNull { it.name == "Inbox" }
            ?: StarterRoute.INBOX.preset("Inbox")
        val inbox = starter.copy(audioSaveMode = CaptureAudioSaveMode.ATTACHMENTS_FOLDER, embedAudioInMarkdown = true)
        repository.saveCapturePreset(inbox)
        RecordingQualityOverrides.set(this, inbox.id, null)
        repository.selectCapturePreset(inbox.id)
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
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
        const val KEYBOARD_MODELS_PREFIX = "keyboard-models-"

        /** Forgets the scanner choices, as on a fresh install. Relaunch the app: it caches them. */
        const val SCANNER_SETTINGS_UNSET = "scanner-settings-unset"

        const val KEYBOARD_ROUTES = "keyboard-routes"
        const val IMAGE_ONLY_CAPTURE = "image-only-capture"
        const val VOICE_QUALITY = "voice-quality"
        const val VAULT = "vault"
        const val FIXTURE_FOLDER = "fixtures"
        const val FIXTURE_NAME = "vox-label-sunflower.jpg"
    }
}
