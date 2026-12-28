package md.vox.android

import android.content.Context
import android.content.ContextWrapper
import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.provider.DocumentsContract
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.flow.first
import md.vox.android.capturedomain.*
import md.vox.android.corebridge.productionCoreBridge
import md.vox.android.data.AndroidCaptureRepository
import md.vox.android.platformservices.UnlimitedAccessRegistry
import md.vox.android.ui.CaptureUiState
import md.vox.android.ui.CaptureViewModel
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A new install writes real notes into a test folder through the app's capture pipeline and
 * composer. Its ledger lives in its own folder, so this device's free notes are left alone.
 */
@RunWith(AndroidJUnit4::class)
class FreeNotesDeliveryInstrumentationTest {
    private val app: Context get() = ApplicationProvider.getApplicationContext()
    private val install by lazy { NewInstall(app) }
    private val repository by lazy { AndroidCaptureRepository(install, productionCoreBridge()) }
    private val viewModels = ViewModelStore()
    private lateinit var folder: Uri
    private lateinit var route: CapturePreset
    private var previousDestination: CaptureDestination? = null
    private lateinit var previousRoute: String
    private val used = FreeAllowanceState.used
    private val allowance = FreeAllowanceState.allowance

    @Before fun setUp() = runBlocking {
        UnlimitedAccessRegistry.update(hasUnlimitedAccess = false)
        val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, TestDocumentsProvider.ROOT_ID)
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, TestDocumentsProvider.ROOT_ID)
        folder = DocumentsContract.createDocument(app.contentResolver, root, DocumentsContract.Document.MIME_TYPE_DIR, "free-notes-${UUID.randomUUID()}")!!
        previousDestination = repository.currentDestination()
        previousRoute = repository.capturePresets().activePresetID
        route = CapturePreset(UUID.randomUUID().toString(), "Free notes", "mic", revision = 1, logicalFolder = "Inbox",
            noteNameTemplate = "{source}-{id}.md", metadataFields = emptyList(),
            destination = CaptureDestination(UUID.randomUUID().toString(), "Free notes",
                DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, DocumentsContract.getDocumentId(folder)).toString()))
        repository.saveCapturePreset(route)
        repository.selectCapturePreset(route.id)
        repository.saveDraft("", null)
        Unit
    }

    @After fun tearDown() = runBlocking {
        InstrumentationRegistry.getInstrumentation().runOnMainSync { viewModels.clear() }
        repository.saveLiveNoteSession(LiveNoteSession())
        repository.setDraftRouteOverride(null)
        repository.saveDraft("", null)
        repository.selectCapturePreset(previousRoute)
        repository.deleteCapturePreset(route.id)
        previousDestination?.let { repository.saveDestination(it.treeUri, it.displayName) }
        DocumentsContract.deleteDocument(app.contentResolver, folder)
        restoreFreeAllowance()
    }

    @Test fun oneNoteWithTwoPhotosUsesExactlyOneFreeNote() = runBlocking {
        val model = model()
        onMain { model.startLiveNote("A walk by the river", null) }
        model.await { it.liveNote.isBound && !it.liveNote.isWriting }
        assertEquals(1, chargedNotes())
        onMain { model.addDraftAttachment(photo("river.jpg"), "river.jpg", "image/jpeg") }
        model.await { !it.isAttaching && it.liveNote.localText.contains("river") && it.draft.attachments.isEmpty() }
        onMain { model.addDraftAttachment(photo("bridge.jpg"), "bridge.jpg", "image/jpeg") }
        model.await { !it.isAttaching && it.draft.attachments.isEmpty() && it.liveNote.localText.contains("bridge") }
        assertEquals("both photos were delivered", 3, deliveredRequests())
        assertEquals("one note, one free note", 1, chargedNotes())
        assertEquals(1, FreeNotesDeliveryFiles.markdown(folder).size)
    }

    @Test fun aPhotoIsAddedToTheThirdNoteAfterItUsedTheLastFreeOne() = runBlocking {
        for (n in 1..2) assertTrue(repository.submit("Note $n", null) is CaptureSubmitResult.Delivered)
        val model = model()
        onMain { model.startLiveNote("The third note", null) }
        model.await { it.liveNote.isBound && !it.liveNote.isWriting }
        assertEquals(3, chargedNotes())
        onMain { model.addDraftAttachment(photo("third.jpg"), "third.jpg", "image/jpeg") }
        model.await { !it.isAttaching && it.draft.attachments.isEmpty() && it.liveNote.localText.contains("third.jpg") }
        assertEquals(3, chargedNotes())
        // The next note is refused and kept on the phone.
        assertTrue(repository.submit("The fourth note", null) is CaptureSubmitResult.LimitReached)
        assertEquals(3, chargedNotes())
        assertEquals(3, FreeNotesDeliveryFiles.markdown(folder).size)
    }

    @Test fun typedVoiceAndSharedNotesEachUseOneAndRetriesNone() = runBlocking {
        val typed = repository.submit("Typed", null) as CaptureSubmitResult.Delivered
        assertEquals(1, chargedNotes())
        val recordingID = UUID.randomUUID().toString()
        val spokenRoute = repository.capturePresets().activePreset.copy(audioSaveMode = CaptureAudioSaveMode.OFF)
        val spoken = repository.submitRecording("Spoken", null, recordingID, null, null, spokenRoute, "app")
        assertTrue("$spoken", spoken is CaptureSubmitResult.Delivered)
        assertEquals(2, chargedNotes())
        repository.saveDraft("Shared", null, "share")
        assertTrue(repository.submit("Shared", null) is CaptureSubmitResult.Delivered)
        assertEquals(3, chargedNotes())
        // Delivering the same recording or note again is not another note.
        assertTrue(repository.submitRecording("Spoken", null, recordingID, null, null, spokenRoute, "app") is CaptureSubmitResult.Delivered)
        assertTrue(repository.retry(typed.requestID) is CaptureSubmitResult.Delivered)
        assertEquals(3, chargedNotes())
        assertEquals(3, FreeNotesDeliveryFiles.markdown(folder).size)
    }

    private fun model(): CaptureViewModel {
        val root = (app.applicationContext as VoxApplication).compositionRoot
        lateinit var model: CaptureViewModel
        onMain {
            model = ViewModelProvider(viewModels, CaptureViewModel.factory(repository, root.liveNoteStore, root.liveNoteStore, root.liveNoteStore))[CaptureViewModel::class.java]
        }
        runBlocking { model.await { !it.isLoading && it.isLiveNoteRestored } }
        return model
    }

    private suspend fun CaptureViewModel.await(condition: (CaptureUiState) -> Boolean) {
        try {
            withTimeout(20_000) { state.first(condition) }
        } catch (error: kotlinx.coroutines.TimeoutCancellationException) {
            throw AssertionError("Capture stayed at ${state.value}", error)
        }
    }

    private fun onMain(action: () -> Unit) = InstrumentationRegistry.getInstrumentation().runOnMainSync(action)

    private fun photo(name: String): String {
        val file = File(app.cacheDir, "capture-imports/$name").apply { parentFile!!.mkdirs(); writeBytes(byteArrayOf(-1, -40, -1, -39)) }
        return Uri.fromFile(file).toString()
    }

    private fun chargedNotes() = read("SELECT COALESCE(SUM(quotaUnits),0) FROM capture_tombstone")
    private fun deliveredRequests() = read("SELECT COUNT(*) FROM capture_tombstone")
    private fun read(sql: String): Int = SQLiteDatabase.openDatabase(
        install.getDatabasePath("capture-index-v1.db").path, null, SQLiteDatabase.OPEN_READWRITE,
    ).use { database -> database.rawQuery(sql, null).use { it.moveToFirst(); it.getInt(0) } }

    /** The process-wide count only ever grows; put back what this device's own install has used. */
    private fun restoreFreeAllowance() {
        FreeAllowanceState::class.java.getDeclaredField("used").apply { isAccessible = true }.set(FreeAllowanceState, used)
        allowance?.let(FreeAllowanceState::install)
    }

    private class NewInstall(private val base: Context) : ContextWrapper(base) {
        private val id = "new-install-${UUID.randomUUID()}"
        private val root = File(base.cacheDir, id).apply { mkdirs() }
        override fun getApplicationContext(): Context = this
        override fun getNoBackupFilesDir(): File = File(root, "no-backup").apply { mkdirs() }
        override fun getDatabasePath(name: String): File = File(root, name)
        override fun openOrCreateDatabase(name: String, mode: Int, factory: SQLiteDatabase.CursorFactory?): SQLiteDatabase =
            base.openOrCreateDatabase(getDatabasePath(name).absolutePath, mode, factory)
        override fun openOrCreateDatabase(name: String, mode: Int, factory: SQLiteDatabase.CursorFactory?, errorHandler: DatabaseErrorHandler?): SQLiteDatabase =
            base.openOrCreateDatabase(getDatabasePath(name).absolutePath, mode, factory, errorHandler)
        override fun getSharedPreferences(name: String, mode: Int) = base.getSharedPreferences("$id-$name", mode)
    }
}

private object FreeNotesDeliveryFiles {
    fun markdown(folder: Uri): List<File> {
        val app = ApplicationProvider.getApplicationContext<Context>()
        return File(app.filesDir, "vox-test-documents").walkTopDown()
            .filter { it.isFile && it.extension == "md" && it.path.contains(DocumentsContract.getDocumentId(folder).substringAfterLast(':').substringAfterLast('/')) }.toList()
    }
}
