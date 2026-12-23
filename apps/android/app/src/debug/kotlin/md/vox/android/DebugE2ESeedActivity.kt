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
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        )
        finish()
    }

    private suspend fun seedVoiceQuality() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        val documents = File(filesDir, "vox-test-documents")
        File(documents, VAULT).deleteRecursively()
        File(documents, VAULT).mkdirs()
        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT)
        repository.saveDestination(tree.toString(), "Vox QA Notes")

        val starter = repository.capturePresets().presets.firstOrNull { it.name == "Inbox" }
            ?: StarterRoute.INBOX.preset("Inbox")
        val inbox = starter.copy(audioSaveMode = CaptureAudioSaveMode.ATTACHMENTS_FOLDER, embedAudioInMarkdown = true)
        repository.saveCapturePreset(inbox)
        RecordingQualityOverrides.set(this, inbox.id, null)
        repository.selectCapturePreset(inbox.id)
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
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
        const val VOICE_QUALITY = "voice-quality"
        const val VAULT = "vault"
        const val FIXTURE_FOLDER = "fixtures"
        const val FIXTURE_NAME = "vox-label-sunflower.jpg"
    }
}
