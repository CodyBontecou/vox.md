package md.vox.android.data

import java.nio.file.Files
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import md.vox.android.capturedomain.*
import org.junit.Assert.*
import org.junit.Test

class CaptureNoteScopeTest {
    private val requestID = "11111111-1111-4111-8111-111111111111"
    private val note = CaptureNoteIdentity("99999999-9999-4999-8999-999999999999", isSaved = true)
    private val fixture get() = javaClass.classLoader!!.getResourceAsStream("contracts/v1/fixtures/capture-preparation-input/valid-android-m3-text-link.json")!!.use { it.readBytes() }
    private val index = NoteIndex()
    private val store = DurableCapturePackageStore(Files.createTempDirectory("note-scope").toFile(), index, DurableCaptureStorePhase5Test.JvmOps())

    @Test fun aCaptureSubmittedForANoteIsStoredWithIt() = runBlocking {
        // The repository submits on its own dispatcher.
        CaptureNoteScope.within(note) { withContext(Dispatchers.IO) { assertTrue(store.enqueue(fixture, 10) is EnqueueResult.SavedLocally) } }
        assertEquals(mapOf(requestID to note), index.notes)
        assertNull(CaptureNoteScope.note())
    }

    @Test fun aCaptureOfItsOwnIsItsOwnNote() {
        assertTrue(store.enqueue(fixture, 10) is EnqueueResult.SavedLocally)
        assertTrue(index.notes.isEmpty())
    }

    @Test fun aRedeliveryKeepsTheNoteOfTheFirstAttempt() = runBlocking {
        CaptureNoteScope.within(note) { store.enqueue(fixture, 10) }
        store.enqueue(fixture, 20)
        CaptureNoteScope.within(CaptureNoteIdentity(requestID)) { store.enqueue(fixture, 30) }
        assertEquals(mapOf(requestID to note), index.notes)
    }

    @Test fun aReplacementStaysInTheNoteOfTheCaptureItReplaces() {
        val replacement = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        store.keepNote(requestID, replacement)
        assertEquals(CaptureNoteIdentity(requestID), index.notes[replacement])
        index.notes.clear()
        index.recordNote(requestID, note)
        store.keepNote(requestID, replacement)
        assertEquals(note, index.notes[replacement])
    }

    private class NoteIndex(private val rows: CaptureIndex = DurableCaptureStorePhase5Test.MemoryIndex()) : CaptureIndex by rows {
        val notes = linkedMapOf<String, CaptureNoteIdentity>()
        override fun recordNote(requestID: String, note: CaptureNoteIdentity) { notes.putIfAbsent(requestID, note) }
        override fun note(requestID: String): CaptureNoteIdentity? = notes[requestID]
    }
}
