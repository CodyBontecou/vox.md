package md.vox.android

import android.content.Intent
import org.junit.Assert.assertFalse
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
}
