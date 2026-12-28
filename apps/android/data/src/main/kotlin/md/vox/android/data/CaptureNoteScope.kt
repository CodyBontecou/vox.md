package md.vox.android.data

import kotlinx.coroutines.asContextElement
import kotlinx.coroutines.withContext
import md.vox.android.capturedomain.CaptureNoteIdentity

/**
 * Names the note that captures submitted inside [within] belong to. The package store saves it
 * with each capture, so a retry after process death still knows the note is already charged.
 */
object CaptureNoteScope {
    private val current = ThreadLocal<CaptureNoteIdentity?>()

    suspend fun <T> within(note: CaptureNoteIdentity, submit: suspend () -> T): T =
        withContext(current.asContextElement(note)) { submit() }

    internal fun note(): CaptureNoteIdentity? = current.get()
}
