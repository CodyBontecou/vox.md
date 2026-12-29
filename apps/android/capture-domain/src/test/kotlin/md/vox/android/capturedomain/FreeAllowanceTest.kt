package md.vox.android.capturedomain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FreeAllowanceTest {
    private fun units(
        allowance: FreeAllowance = FreeAllowance.THREE_NOTES,
        callerCharges: Boolean = true,
        unlimited: Boolean = false,
        hadPaid: Boolean = false,
        charged: Boolean = false,
    ) = CaptureChargePolicy.units(allowance, callerCharges, unlimited, hadPaid, charged)

    @Test fun newInstallsGetThreeNotesAndExistingInstallsKeepTenCaptures() {
        assertEquals(FreeAllowance.THREE_NOTES, FreeAllowance.decide(null, hasEarlierCaptureData = false))
        assertEquals(FreeAllowance.TEN_CAPTURES, FreeAllowance.decide(null, hasEarlierCaptureData = true))
        assertEquals(3, FreeAllowance.THREE_NOTES.captures)
        assertEquals(10, FreeAllowance.TEN_CAPTURES.captures)
    }

    @Test fun theDecisionIsKeptOnEveryLaterLaunch() {
        // The second launch of a new install does have capture data.
        assertEquals(FreeAllowance.THREE_NOTES, FreeAllowance.decide("THREE_NOTES", hasEarlierCaptureData = true))
        assertEquals(FreeAllowance.TEN_CAPTURES, FreeAllowance.decide("TEN_CAPTURES", hasEarlierCaptureData = false))
        assertEquals(FreeAllowance.TEN_CAPTURES, FreeAllowance.decide("unreadable", hasEarlierCaptureData = true))
    }

    @Test fun voiceTypedAndSharedNotesEachTakeOneFreeNote() {
        // Callers mark typed and shared captures as charged and leave voice to the transcription meter.
        assertEquals(1, units(callerCharges = true))
        assertEquals(1, units(callerCharges = false))
        assertEquals(1, units(FreeAllowance.TEN_CAPTURES, callerCharges = true))
        assertEquals(0, units(FreeAllowance.TEN_CAPTURES, callerCharges = false))
    }

    @Test fun whatBelongsToAChargedNoteIsFree() {
        assertEquals(0, units(charged = true))
        assertEquals(0, units(FreeAllowance.TEN_CAPTURES, charged = true))
    }

    @Test fun paidAccessIsUnlimitedAndEndedAccessNeverFallsBackToFreeNotes() {
        assertEquals(0, units(unlimited = true, hadPaid = true))
        assertNull(units(hadPaid = true))
        assertNull(units(hadPaid = true, charged = true))
        assertEquals(1, units(FreeAllowance.TEN_CAPTURES, hadPaid = true))
    }
}
