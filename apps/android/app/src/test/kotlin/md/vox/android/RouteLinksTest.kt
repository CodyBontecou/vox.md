package md.vox.android

import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    /** An imported Route stays editable: the editor accepts the metadata the store accepted. */
    @Test fun theEditorReadsMetadataAtTheImportLimits() {
        val fields = (1..40).joinToString("\n") { "key $it=value" }
        assertEquals(40, parseMetadataFields(fields)?.size)
        assertNull(parseMetadataFields("$fields\nkey 41=value"))
        assertEquals("v".repeat(1_000), parseMetadataFields("título=" + "v".repeat(1_000))?.single()?.value)
        assertNull(parseMetadataFields("a: b=c"))
    }
}
