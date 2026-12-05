package md.vox.android

import md.vox.android.capturedomain.CaptureDrainSummary
import md.vox.android.capturedomain.CaptureHistoryItem
import md.vox.android.capturedomain.CaptureState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureDrainWorkerTest {
    @Test
    fun retriesOnlyForTransientPendingWork() {
        assertTrue(shouldRetryCaptureDrain(CaptureDrainSummary(1, 0, 1, 0, 0)))
        assertFalse(shouldRetryCaptureDrain(CaptureDrainSummary(2, 0, 0, 1, 1)))
        assertFalse(shouldRetryCaptureDrain(CaptureDrainSummary(1, 1, 0, 0, 0)))
    }

    @Test
    fun queueStillNonEmptyAfterDrainIsCountedAsResumable() {
        fun item(state: CaptureState) = CaptureHistoryItem(
            requestID = state.name, createdAtEpochMillis = 0, updatedAtEpochMillis = 0,
            state = state, attemptCount = 0, title = null, snippet = null, logicalPath = null,
        )
        assertEquals(0, resumableCaptureCount(listOf(item(CaptureState.COMPLETED), item(CaptureState.NEEDS_PERMISSION))))
        assertEquals(2, resumableCaptureCount(listOf(item(CaptureState.QUEUED), item(CaptureState.PREPARING), item(CaptureState.COMPLETED))))
    }
}
