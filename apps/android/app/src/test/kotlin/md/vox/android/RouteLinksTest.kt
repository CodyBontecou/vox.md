package md.vox.android

import android.content.Intent
import md.vox.android.capturedomain.CaptureNoteTargetKind
import md.vox.android.capturedomain.CapturePlacementKind
import md.vox.android.capturedomain.CapturePreset
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RouteLinksTest {
    @Test fun aFreshLaunchTakesTheLink() {
        assertTrue(RouteLinks.shouldAcceptOnCreate(intentFlags = Intent.FLAG_ACTIVITY_NEW_TASK, isRestored = false))
    }

    @Test fun reopeningFromRecentsDoesNotImportAUsedLinkAgain() {
        assertFalse(
            RouteLinks.shouldAcceptOnCreate(
                intentFlags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY,
                isRestored = false,
            ),
        )
    }

    @Test fun aRecreatedActivityDoesNotImportAUsedLinkAgain() {
        assertFalse(RouteLinks.shouldAcceptOnCreate(intentFlags = 0, isRestored = true))
    }

    /** The editor hides Share when there is no link, so these must be null rather than fail on tap. */
    @Test fun aRouteThatCannotBeALinkHasNoneToShare() {
        val route = StarterRoute.INBOX.preset("Inbox")
        fun url(preset: CapturePreset) = RouteLinks.shareUrl(preset, emptyList(), "Notes")
        assertNotNull(url(route))
        assertNotNull(url(route.copy(customProcessingInstruction = "i".repeat(2_000))))
        val over = mapOf(
            "instruction" to route.copy(customProcessingInstruction = "i".repeat(2_001)),
            "entry prefix" to route.copy(entryPrefix = "p".repeat(4_001)),
            "audio file name" to route.copy(audioFilenameTemplate = "a".repeat(513)),
            "prompt" to route.copy(capturePrompt = "p".repeat(501)),
            "heading" to route.copy(placement = CapturePlacementKind.BENEATH_HEADING, headingTitle = "h".repeat(121)),
            "whole link" to route.copy(entryPrefix = "p".repeat(4_000), entrySuffix = "s".repeat(4_000), customProcessingInstruction = "i".repeat(2_000)),
            "blank existing note" to route.copy(noteTargetKind = CaptureNoteTargetKind.EXISTING_NOTE, existingNotePath = ""),
        )
        for ((label, preset) in over) assertNull(label, url(preset))
    }
}
