package md.vox.android

import android.app.Activity
import android.app.ActivityManager
import android.content.ContentValues
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import java.io.File
import java.util.UUID
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.capturedomain.FreeAllowance
import md.vox.android.capturedomain.FreeAllowanceState
import md.vox.android.capturedomain.LiveNoteSession
import md.vox.android.capturedomain.RecordingQuality
import md.vox.android.platformservices.AudioRecordSource
import md.vox.android.platformservices.KeptAudioRecorder
import md.vox.android.platformservices.KeptAudioSource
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
 * The install gets the allowance from before the free notes, so repeated recordings are never charged
 * and no plans screen opens.
 * Adding `&folder=picker` puts the notes folder on Android's real storage provider instead: it
 * creates Download/[PICKED_FOLDER], opens the system folder picker there, and empties and uses that
 * folder once it is granted (any other pick is refused). The audio is then named [PICKED_AUDIO_NAME],
 * so a test can compare the name on disk with the name in the note.
 *
 * Every scenario turns the phone thumb layout off, in storage and in the running app.
 *
 * Then it restarts [MainActivity] so it loads that state. It is not in release builds.
 */
class DebugE2ESeedActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val scenario = intent?.data?.getQueryParameter("scenario")
        // These tests read the classic header (path line, save status, route pills) and its pinned actions.
        // The thumb layout has its own tests, which turn it back on (DebugE2eSeed).
        if (scenario != null) CaptureThumbLayout.set(this, false)
        if (scenario == VOICE_QUALITY) {
            val quality = RecordingQuality.fromStorageValue(intent?.data?.getQueryParameter("quality")) ?: RecordingQuality.DEFAULT
            useEarlierAllowance()
            runBlocking { seedVoiceQuality() }
            KeptAudioRecorder.openMicrophone = ::audibleMicrophone
            RecordingQualityStore.set(this, quality)
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
            if (intent?.data?.getQueryParameter("folder") == "picker") {
                if (savedInstanceState == null) pickRealFolder()
                return
            }
        }
        if (scenario == CAPTURE_STATUS) {
            val status = showText("")
            status.post(object : Runnable {
                override fun run() {
                    status.text = runBlocking { captureStatus() }
                    if (!isDestroyed) status.postDelayed(this, 1_000)
                }
            })
            return
        }
        if (scenario == PREVIOUS_VERSION) {
            runBlocking { seedFreeNotes() }
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
            seedPreviousVersion()
            showText("Previous version ready")
            return
        }
        if (scenario == SLOW_FOLDER) {
            TestDocumentsProvider.listsSlowly = true
            finish()
            return
        }
        if (scenario == SHARE_TEXT) {
            // What the system share sheet sends when text is shared from another app.
            startActivity(
                Intent(Intent.ACTION_SEND)
                    .setClass(this, MainActivity::class.java)
                    .setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, SHARED_TEXT)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            finish()
            return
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
        if (scenario == FREE_NOTES) {
            runBlocking { seedFreeNotes() }
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        }
        if (scenario == KEYBOARD_ROUTES) {
            runBlocking { seedKeyboardRoutes() }
            OnboardingPreferences.markCompleted(this)
            VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        }
        if (scenario == ROUTE_LINKS || scenario == SAMPLE_PHOTO) {
            // Off the main thread: on a busy emulator the seed can take over 5 s, and Android then
            // puts "Vox.md isn't responding" over the test.
            thread {
                runBlocking { seedRouteLinks(altText = scenario == SAMPLE_PHOTO) }
                if (scenario == SAMPLE_PHOTO) {
                    seedSamplePhoto(if (intent?.data?.getQueryParameter("photo") == "text") TEXT_PHOTO_NAME else FIXTURE_NAME)
                }
                OnboardingPreferences.markCompleted(this)
                // On a new install the one-time plans offer would cover Capture after the first saved note.
                FreeNotesOfferPreferences.markShown(this)
                VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
                runOnUiThread { showRouteLinksReady() }
            }
            return
        }
        if (scenario == FRESH_INSTALL) {
            // Android deletes the app's data and grants, then stops it. Launch the app afterwards.
            getSystemService(ActivityManager::class.java).clearApplicationUserData()
            return
        }
        openApp()
    }

    /**
     * The test taps this once setup is done. Capture itself looks the same as after an earlier run,
     * so waiting for Capture could pass before the seed has finished.
     */
    private fun showRouteLinksReady() {
        setContentView(
            FrameLayout(this).apply {
                setBackgroundColor(Color.WHITE)
                addView(
                    Button(this@DebugE2ESeedActivity).apply {
                        text = ROUTE_LINKS_READY
                        setOnClickListener { openApp() }
                    },
                    FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.CENTER),
                )
            },
        )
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

    /**
     * The capture database reads the stored allowance when it opens, so it applies from the next launch. Until
     * then the screens follow it, and a new install's first process still has its three free notes to charge.
     */
    private fun useEarlierAllowance() {
        getSharedPreferences(ALLOWANCE_PREFERENCES, MODE_PRIVATE).edit()
            .putString("allowance", FreeAllowance.TEN_CAPTURES.name).commit()
        FreeAllowanceState.install(FreeAllowance.TEN_CAPTURES)
    }

    /**
     * The real 48 kHz microphone with one faint sample added to each read. An emulator's microphone is almost
     * silent and now and then returns only zeros, and a silent High or Lossless file is discarded for the WAV by design.
     */
    private fun audibleMicrophone(channelCount: Int): KeptAudioSource? = AudioRecordSource.open(channelCount)?.let { microphone ->
        object : KeptAudioSource by microphone {
            override fun read(buffer: ByteArray): Int = microphone.read(buffer).also { count ->
                if (count > 0) buffer[0] = 1
            }
        }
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

    private fun showText(value: String) = TextView(this).apply {
        setBackgroundColor(Color.WHITE)
        setTextColor(Color.BLACK)
        setPadding(48, 240, 48, 48)
        text = value
        setContentView(this)
    }

    /**
     * Earlier sample captures stop counting toward the free limit, as if made on Unlimited.
     * Tests share one install, and past the limit a capture is kept but its note is not written.
     */
    private fun resetFreeCaptures() {
        val file = getDatabasePath("capture-index-v1.db")
        if (!file.exists()) return
        SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.ENABLE_WRITE_AHEAD_LOGGING).use { database ->
            database.execSQL("UPDATE capture_tombstone SET quotaUnits = 0")
            database.execSQL("UPDATE quota_reservation SET quotaUnits = 0")
        }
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
        // A note an earlier test left open is gone with the folder's contents.
        repository.saveLiveNoteSession(LiveNoteSession())
        return documents
    }

    /**
     * `free-notes`: an empty notes folder, the Inbox route and an empty draft, as right after
     * onboarding. The free notes themselves come from the install: clear the app's data first.
     * Next to the folder is one sample file, for the system picker ("Vox Test Documents").
     */
    private suspend fun seedFreeNotes() {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        val documents = seedVault(repository)
        File(documents, SAMPLE_FILE).writeText("Sample agenda\n")
        val inbox = repository.capturePresets().presets.firstOrNull { it.name == "Inbox" }
            ?: StarterRoute.INBOX.preset("Inbox").also { repository.saveCapturePreset(it) }
        repository.selectCapturePreset(inbox.id)
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
    }

    /**
     * `previous-version`: what 3.0.12, the last version without free notes, leaves on disk after
     * [PREVIOUS_CAPTURES] captures and 5 transcribed minutes: capture database version 5 and no
     * stored allowance. Relaunch the app afterwards: that launch upgrades the install.
     */
    private fun seedPreviousVersion() {
        SQLiteDatabase.openDatabase(getDatabasePath(CAPTURE_DATABASE).path, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
            db.beginTransaction()
            try {
                // Version 6 only added this table (CaptureDatabase.MIGRATION_5_6).
                db.execSQL("DROP TABLE capture_note_member")
                db.execSQL("UPDATE room_master_table SET identity_hash = ?", arrayOf(DATABASE_5_IDENTITY))
                db.version = 5
                repeat(PREVIOUS_CAPTURES) {
                    val requestID = UUID.randomUUID().toString()
                    val completedAt = System.currentTimeMillis() - (it + 1) * 3_600_000L
                    db.execSQL(
                        "INSERT INTO capture_tombstone VALUES (?, 'sample', 'COMPLETED', ?, 'sample', 'sample', 1, 1, 1, 1, '1', '1', 'sample', 1, 1)",
                        arrayOf<Any>(requestID, completedAt),
                    )
                    db.execSQL("INSERT INTO capture_activity VALUES (?, ?, 'app', 0)", arrayOf<Any>(requestID, completedAt))
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }
        getSharedPreferences("vox-transcription-quota-v1", MODE_PRIVATE).edit()
            .putStringSet("completed-session-duration", setOf("${UUID.randomUUID()}=${5 * 60_000}")).commit()
        getSharedPreferences(ALLOWANCE_PREFERENCES, MODE_PRIVATE).edit().clear().commit()
    }

    /**
     * `capture-status`: shows the stored draft, the notes and files in the seeded folder and the
     * charged captures, read back from storage every second. Changes nothing; stays open until the
     * next launch or Back.
     */
    private suspend fun captureStatus(): String {
        val draft = (application as VoxApplication).compositionRoot.captureRepository.currentDraft()
        val (notes, files) = File(filesDir, "vox-test-documents/$VAULT").walkTopDown().filter(File::isFile).sortedBy(File::getName)
            .partition { it.extension == "md" }
        val withSharedText = notes.count { SHARED_TEXT in it.readText() }
        val charged = SQLiteDatabase.openDatabase(getDatabasePath(CAPTURE_DATABASE).path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery("SELECT COALESCE(SUM(quotaUnits), 0) FROM capture_tombstone", null).use { it.moveToFirst(); it.getInt(0) }
        }
        return buildString {
            append("Draft: ${draft.text}\nNotes in vault: ${notes.size}\nNotes with the shared text: $withSharedText")
            append("\nFree captures used: $charged")
            notes.forEach { append("\nNote: ${it.readText().trim().replace(Regex("\\s+"), " ")}") }
            files.forEach { append("\nFile: ${it.name}, ${it.length()} bytes") }
        }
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
     * `route-links`: an empty draft on Inbox, an empty "Team Notes" folder inside the notes folder,
     * all free captures left, and a Route named "Long Instruction" whose custom instruction (2,001 characters) is one over
     * what a Route link can hold. Every other Route but the undeletable default one is removed.
     */
    private suspend fun seedRouteLinks(altText: Boolean) {
        val repository: CaptureRepository = (application as VoxApplication).compositionRoot.captureRepository
        File(seedVault(repository), "$VAULT/Team Notes").mkdirs()
        val previous = repository.capturePresets().presets
        val inbox = StarterRoute.INBOX.preset("Inbox").copy(generateImageAltText = altText)
        repository.saveCapturePreset(inbox)
        repository.saveCapturePreset(StarterRoute.INBOX.preset("Long Instruction").copy(customProcessingInstruction = "a".repeat(2_001)))
        repository.selectCapturePreset(inbox.id)
        previous.forEach { route -> runCatching { repository.deleteCapturePreset(route.id) } }
        repository.currentDraft().attachments.forEach { repository.removeDraftAttachment(it.id) }
        repository.saveDraft("", null)
        resetFreeCaptures()
    }

    /**
     * `sample-photo&photo=label|text`: the `route-links` setup with Image Alt Text on for Inbox, and that
     * bundled sample as the newest photo on the device. Samples this app added earlier are removed.
     */
    private fun seedSamplePhoto(name: String) {
        val images = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        contentResolver.delete(images, "${MediaStore.MediaColumns.RELATIVE_PATH} = ?", arrayOf(PHOTO_FOLDER))
        val photo = contentResolver.insert(
            images,
            ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, if (name.endsWith(".png")) "image/png" else "image/jpeg")
                put(MediaStore.MediaColumns.RELATIVE_PATH, PHOTO_FOLDER)
            },
        )
        contentResolver.openOutputStream(checkNotNull(photo))!!.use { output -> assets.open(name).use { it.copyTo(output) } }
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

        /** Clears the app's data, as on a fresh install. */
        const val FRESH_INSTALL = "fresh-install"
        const val ROUTE_LINKS = "route-links"
        const val SAMPLE_PHOTO = "sample-photo"
        const val TEXT_PHOTO_NAME = "vox-ocr-sample.png"
        const val PHOTO_FOLDER = "Pictures/VoxSampleQA/"
        const val ROUTE_LINKS_READY = "Route links sample ready"
        const val KEYBOARD_ROUTES = "keyboard-routes"
        const val FREE_NOTES = "free-notes"
        const val SAMPLE_FILE = "Sample agenda.txt"
        const val PREVIOUS_VERSION = "previous-version"
        const val PREVIOUS_CAPTURES = 9
        const val ALLOWANCE_PREFERENCES = "vox-free-allowance-v1"
        const val CAPTURE_DATABASE = "capture-index-v1.db"

        /** `identityHash` in data/schemas/md.vox.android.data.CaptureDatabase/5.json. */
        const val DATABASE_5_IDENTITY = "639ca74830af4c5d98d157a236ba1aed"

        /**
         * Listing the seeded folder takes 30 s until the app is stopped, so a save can be cut off
         * halfway. Returns to the open app; the next process is fast again.
         */
        const val SLOW_FOLDER = "slow-folder"
        const val SHARE_TEXT = "share-text"
        const val SHARED_TEXT = "Shared after the last free note"
        const val CAPTURE_STATUS = "capture-status"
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
