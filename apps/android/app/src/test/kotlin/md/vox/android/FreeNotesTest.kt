package md.vox.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FreeNotesTest {
    private val free = BillingUiState()

    private fun gate(
        notes: FreeNotes,
        hadFreeNoteThisVisit: Boolean = false,
        startedAnotherCapture: Boolean = false,
        isInOpenNote: Boolean = false,
        isRecordingOrSending: Boolean = false,
    ) = showsFreeNotesGate(notes, hadFreeNoteThisVisit, startedAnotherCapture, isInOpenNote, isRecordingOrSending)

    @Test fun threeNotesAreFreeForAnInstallThatNeverPaid() {
        assertEquals(3, FreeNotes.LIMIT)
        assertEquals(listOf(3, 2, 1, 0, 0), listOf(0, 1, 2, 3, 10).map { free.freeNotes(it).remaining })
        assertEquals(listOf(null, 1, 2, 3, 3), listOf(0, 1, 2, 3, 10).map { free.freeNotes(it).savedNotes })
        assertFalse(free.freeNotes(2).isSpent)
        assertTrue(free.freeNotes(3).isSpent)
        assertTrue(free.freeNotes(10).isSpent)
    }

    @Test fun anUnreadCountNeitherGatesNorOffers() {
        val unread = free.freeNotes(null)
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
            assertFalse(state.freeNotes(3).isEligible)
            assertFalse(gate(state.freeNotes(3)))
            assertFalse(isFreeNotesOfferDue(state.freeNotes(1), alreadyShown = false))
        }
        assertFalse(paid.hasAccessEnded)
        assertTrue(refunded.hasAccessEnded)
        assertTrue(lapsed.hasAccessEnded)
        assertFalse(free.hasAccessEnded)
    }

    @Test fun aPendingPurchaseDoesNotLiftTheGate() {
        assertTrue(gate(free.copy(entitlement = VoxEntitlement.PENDING, hasPendingPurchase = true).freeNotes(3)))
    }

    @Test fun theOfferComesOnceAndNeverForTheLastNote() {
        assertFalse(isFreeNotesOfferDue(free.freeNotes(0), alreadyShown = false))
        assertTrue(isFreeNotesOfferDue(free.freeNotes(1), alreadyShown = false))
        assertTrue(isFreeNotesOfferDue(free.freeNotes(2), alreadyShown = false))
        assertFalse(isFreeNotesOfferDue(free.freeNotes(3), alreadyShown = false))
        assertFalse(isFreeNotesOfferDue(free.freeNotes(1), alreadyShown = true))
    }

    @Test fun theGateWaitsForTheNoteThatUsedTheLastFreeOne() {
        val spent = free.freeNotes(3)
        assertFalse(gate(free.freeNotes(2)))
        // Opened with nothing left: at once, even with an earlier note still open.
        assertTrue(gate(spent, isInOpenNote = true))
        // Saved a moment ago while typing: not over the author's open note.
        assertFalse(gate(spent, hadFreeNoteThisVisit = true, isInOpenNote = true))
        assertTrue(gate(spent, hadFreeNoteThisVisit = true, isInOpenNote = false))
        assertTrue(gate(spent, hadFreeNoteThisVisit = true, isInOpenNote = true, startedAnotherCapture = true))
    }

    @Test fun theGateNeverCoversARecordingOrASend() {
        assertFalse(gate(free.freeNotes(3), startedAnotherCapture = true, isRecordingOrSending = true))
    }
}
