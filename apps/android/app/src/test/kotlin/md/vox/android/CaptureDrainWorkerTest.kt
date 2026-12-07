package md.vox.android

import md.vox.android.capturedomain.CaptureDrainSummary
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureDrainWorkerTest {
    private fun ids(count: Int, prefix: String = "capture") = (1..count).map { "$prefix-$it" }.toSet()

    @Test
    fun retriesOnlyForTransientPendingWork() {
        assertTrue(shouldRetryCaptureDrain(CaptureDrainSummary(1, 0, 1, 0, 0), ids(1), ids(1)))
        // Waiting on folder access or blocked: the person has to act, so no retry.
        assertFalse(shouldRetryCaptureDrain(CaptureDrainSummary(2, 0, 0, 1, 1), ids(2), ids(1)))
        assertFalse(shouldRetryCaptureDrain(CaptureDrainSummary(1, 1, 0, 0, 0), ids(1), emptySet()))
    }

    @Test
    fun retriesWhileTheQueueIsStillNonEmptyAfterAPass() {
        // Every inspected capture settled, but 4 more were past the per-run limit.
        assertTrue(shouldRetryCaptureDrain(CaptureDrainSummary(16, 16, 0, 0, 0), ids(20), ids(4)))
        // A capture admitted while the pass ran is still queued.
        assertTrue(shouldRetryCaptureDrain(CaptureDrainSummary(0, 0, 0, 0, 0), emptySet(), ids(1, "new")))
        assertTrue(shouldRetryCaptureDrain(CaptureDrainSummary(2, 2, 0, 0, 0), ids(2), ids(1, "new")))
    }
}
