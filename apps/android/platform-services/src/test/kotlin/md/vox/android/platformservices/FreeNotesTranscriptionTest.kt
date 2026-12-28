package md.vox.android.platformservices

import md.vox.android.capturedomain.FreeAllowance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FreeNotesTranscriptionTest {
    private fun allowed(used: Int?, unlimited: Boolean = false, hadPaid: Boolean = false) =
        freeNotesAllowTranscription(FreeAllowance.THREE_NOTES, unlimited, hadPaid, used)

    @Test fun newInstallsTranscribeWhileAFreeNoteIsLeft() {
        assertEquals(listOf(true, true, true, false, false), listOf(0, 1, 2, 3, 10).map { allowed(it) })
    }

    @Test fun anUnreadCountIsLeftToTheDeliveryCheck() {
        assertEquals(true, allowed(null))
    }

    @Test fun paidInstallsAreNeverHeldBackAndEndedAccessIs() {
        assertEquals(true, allowed(10, unlimited = true, hadPaid = true))
        assertEquals(false, allowed(0, hadPaid = true))
    }

    @Test fun existingInstallsStayOnTheFifteenMinuteMeter() {
        assertNull(freeNotesAllowTranscription(FreeAllowance.TEN_CAPTURES, false, false, 10))
        assertNull(freeNotesAllowTranscription(null, false, false, 0))
    }

    @Test fun keyboardAndWatchArePaidExceptForInstallsThatHadThem() {
        assertFalse(keyboardAndWatchAllowed(FreeAllowance.THREE_NOTES, unlimited = false, hasHadPaidAccess = false))
        assertFalse(keyboardAndWatchAllowed(null, unlimited = false, hasHadPaidAccess = false))
        assertTrue(keyboardAndWatchAllowed(FreeAllowance.TEN_CAPTURES, unlimited = false, hasHadPaidAccess = false))
        assertFalse(keyboardAndWatchAllowed(FreeAllowance.TEN_CAPTURES, unlimited = false, hasHadPaidAccess = true))
        assertTrue(keyboardAndWatchAllowed(FreeAllowance.THREE_NOTES, unlimited = true, hasHadPaidAccess = true))
    }
}
