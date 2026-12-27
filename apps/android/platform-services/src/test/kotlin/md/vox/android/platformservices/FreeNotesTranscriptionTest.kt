package md.vox.android.platformservices

import md.vox.android.capturedomain.CaptureQuotaPlanner
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FreeNotesTranscriptionTest {
    @Test fun freeInstallsTranscribeWhileAFreeNoteIsLeft() {
        assertTrue(transcriptionAllowed(hasHadPaidAccess = false, freeNotesUsed = 0))
        assertTrue(transcriptionAllowed(hasHadPaidAccess = false, freeNotesUsed = CaptureQuotaPlanner.FREE_CAPACITY - 1))
        assertFalse(transcriptionAllowed(hasHadPaidAccess = false, freeNotesUsed = CaptureQuotaPlanner.FREE_CAPACITY))
        // Counts from the earlier ten-capture allowance are simply used up.
        assertFalse(transcriptionAllowed(hasHadPaidAccess = false, freeNotesUsed = 10))
    }

    @Test fun anUnreadCountIsLeftToTheDeliveryCheck() {
        assertTrue(transcriptionAllowed(hasHadPaidAccess = false, freeNotesUsed = null))
    }

    @Test fun paidAndFormerlyPaidInstallsAreNeverHeldBack() {
        assertTrue(transcriptionAllowed(hasHadPaidAccess = true, freeNotesUsed = 10))
    }
}
