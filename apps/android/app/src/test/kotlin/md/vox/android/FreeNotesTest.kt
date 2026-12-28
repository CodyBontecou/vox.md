package md.vox.android

import md.vox.android.capturedomain.FreeAllowance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FreeNotesTest {
    private val free = BillingUiState()

    private fun BillingUiState.notes(used: Int?) = freeNotes(used, FreeAllowance.THREE_NOTES)
    private fun gate(notes: FreeNotes, session: CaptureSession = CaptureSession()) = showsFreeNotesGate(notes, session)

    @Test fun threeNotesAreFreeForAnInstallThatNeverPaid() {
        assertEquals(3, FreeNotes.LIMIT)
        assertEquals(listOf(3, 2, 1, 0, 0), listOf(0, 1, 2, 3, 10).map { free.notes(it).remaining })
        assertEquals(listOf(null, 1, 2, 3, 3), listOf(0, 1, 2, 3, 10).map { free.notes(it).savedNotes })
        assertFalse(free.notes(2).isSpent)
        assertTrue(free.notes(3).isSpent)
        assertTrue(free.notes(10).isSpent)
    }

    @Test fun anUnreadCountNeitherGatesNorOffers() {
        val unread = free.notes(null)
        assertFalse(unread.isSpent)
        assertNull(unread.savedNotes)
        assertFalse(gate(unread))
        assertFalse(isFreeNotesOfferDue(unread, alreadyShown = false))
    }

    @Test fun paidAndFormerlyPaidInstallsHaveNoFreeNotes() {
        val paid = free.copy(entitlement = VoxEntitlement.UNLIMITED, hasHadPaidAccess = true)
        val refunded = free.copy(hasHadPaidAccess = true)
        val lapsed = free.copy(hasSubscriptionAccessEnded = true)
        for (state in listOf(paid, refunded, lapsed)) {
            assertFalse(state.notes(3).isEligible)
            assertFalse(gate(state.notes(3)))
            assertFalse(isFreeNotesOfferDue(state.notes(1), alreadyShown = false))
        }
        assertFalse(paid.hasAccessEnded)
        assertTrue(refunded.hasAccessEnded)
        assertTrue(lapsed.hasAccessEnded)
        assertFalse(free.hasAccessEnded)
    }

    @Test fun aPendingPurchaseDoesNotLiftTheGate() {
        assertTrue(gate(free.copy(entitlement = VoxEntitlement.PENDING, hasPendingPurchase = true).notes(3)))
    }

    @Test fun theOfferComesOnceAndNeverForTheLastNote() {
        assertFalse(isFreeNotesOfferDue(free.notes(0), alreadyShown = false))
        assertTrue(isFreeNotesOfferDue(free.notes(1), alreadyShown = false))
        assertTrue(isFreeNotesOfferDue(free.notes(2), alreadyShown = false))
        assertFalse(isFreeNotesOfferDue(free.notes(3), alreadyShown = false))
        assertFalse(isFreeNotesOfferDue(free.notes(1), alreadyShown = true))
    }

    @Test fun installsFromBeforeTheFreeNotesAreNeverGated() {
        for (allowance in listOf(FreeAllowance.TEN_CAPTURES, null)) {
            val notes = free.freeNotes(10, allowance)
            assertFalse(notes.isEligible)
            assertNull(notes.savedNotes)
            assertFalse(gate(notes))
            assertFalse(isFreeNotesOfferDue(free.freeNotes(1, allowance), alreadyShown = false))
        }
    }

    @Test fun thePlansReplaceOnlyAnEmptyCapture() {
        val spent = free.notes(3)
        assertFalse(gate(free.notes(2)))
        // A cold start, a new note, or a closed one: Capture is empty.
        assertTrue(gate(spent))
        // Until the saved note is read back, it is unknown whether one is open.
        assertFalse(gate(spent, CaptureSession(isRestored = false)))
        // The note that used the last free one, before and after a restart.
        assertFalse(gate(spent, CaptureSession(hasOpenNote = true)))
    }

    @Test fun thePlansWaitForWhatTheOpenNoteIsWaitingFor() {
        val spent = free.notes(3)
        assertFalse(gate(spent, CaptureSession(awaitsInput = true)))
        assertFalse(gate(spent, CaptureSession(hasOpenNote = true, awaitsInput = true)))
        assertFalse(gate(spent, CaptureSession(isRecordingOrSending = true)))
    }

    @Test fun aDraftBegunWithAFreeNoteLeftMayBeFinished() {
        val spent = free.notes(3)
        assertFalse(gate(spent, CaptureSession(hasDraft = true, startedWithFreeNote = true)))
        assertTrue(gate(spent, CaptureSession(hasDraft = true)))
        assertTrue(gate(spent, CaptureSession(startedWithFreeNote = true)))
    }
}
