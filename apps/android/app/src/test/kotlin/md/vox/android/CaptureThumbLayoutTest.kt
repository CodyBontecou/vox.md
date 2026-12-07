package md.vox.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import md.vox.android.capturedomain.LiveNoteStatus
import org.junit.Test

/** Ports of iOS `CaptureThumbLayoutTests` and `CaptureThumbRailLayoutTests`. */
class CaptureThumbLayoutTest {
    private val format = CaptureThumbRailButton.FORMAT
    private val settings = CaptureThumbRailButton.SETTINGS
    private val activity = CaptureThumbRailButton.ACTIVITY
    private val files = CaptureThumbRailButton.FILES
    private val attach = CaptureThumbRailButton.ATTACH

    @Test
    fun thumbLayoutIsOnByDefaultAndOnlyOnPhones() {
        assertTrue(CaptureThumbLayout.DEFAULT_VALUE)
        assertTrue(usesThumbLayout(enabled = true, isPhone = true))
        assertFalse(usesThumbLayout(enabled = true, isPhone = false))
        assertFalse(usesThumbLayout(enabled = false, isPhone = true))
    }

    @Test
    fun thumbLayoutAlwaysHasASideAndOffMeansRight() {
        assertEquals(CaptureRouteRailPlacement.RIGHT, CaptureRouteRailPlacement.OFF.thumbSide)
        assertEquals(CaptureRouteRailPlacement.RIGHT, CaptureRouteRailPlacement.RIGHT.thumbSide)
        assertEquals(CaptureRouteRailPlacement.LEFT, CaptureRouteRailPlacement.LEFT.thumbSide)
        assertTrue(CaptureRouteRailPlacement.LEFT.thumbSide.isLeft)
        assertFalse(CaptureRouteRailPlacement.OFF.thumbSide.isLeft)
    }

    @Test
    fun defaultRailOrderShowsEveryButton() {
        val layout = CaptureThumbRailLayout.parse("")
        assertEquals(listOf(format, settings, activity, files, attach), layout.shown)
        assertEquals(CaptureThumbRailLayout.DEFAULT, layout)
        assertEquals(CaptureThumbRailLayout.DEFAULT, CaptureThumbRailLayout.parse(null))
    }

    @Test
    fun parsingDropsUnknownAndRepeatedTokensAndAppendsMissingButtons() {
        val layout = CaptureThumbRailLayout.parse("future,attach,attach,-files")
        assertEquals(listOf(attach, format, settings, activity), layout.shown)
        assertEquals(listOf(files), layout.removed)
        assertEquals("attach,-files,format,settings,activity", layout.serialized())
    }

    @Test
    fun settingsCanMoveButNeverLeaveTheRail() {
        assertFalse(settings.isRemovable)
        assertEquals(CaptureThumbRailLayout.DEFAULT, CaptureThumbRailLayout.DEFAULT.removing(settings))
        assertTrue(CaptureThumbRailLayout.parse("-settings").shown.contains(settings))
        assertTrue(CaptureThumbRailLayout.DEFAULT.canMove(settings, -1))
    }

    @Test
    fun removeAndRestoreKeepThePlace() {
        val removed = CaptureThumbRailLayout.DEFAULT.removing(activity)
        assertEquals(listOf(format, settings, files, attach), removed.shown)
        assertEquals(listOf(activity), removed.removed)
        assertEquals("format,settings,-activity,files,attach", removed.serialized())
        assertEquals(CaptureThumbRailLayout.DEFAULT, removed.restoring(activity))
    }

    @Test
    fun movesSkipRemovedButtonsAndStopAtTheEnds() {
        val layout = CaptureThumbRailLayout.DEFAULT.removing(activity)
        val moved = layout.moving(files, -1)
        assertEquals(listOf(format, files, settings, attach), moved.shown)
        assertFalse(layout.canMove(format, -1))
        assertEquals(layout, layout.moving(format, -1))
        assertFalse(layout.canMove(attach, 1))
        assertEquals(layout, layout.moving(attach, 1))
        assertFalse(layout.canMove(activity, 1))
    }

    @Test
    fun railLayoutRoundTrips() {
        val layout = CaptureThumbRailLayout.DEFAULT.moving(attach, -1).removing(format)
        assertEquals(layout, CaptureThumbRailLayout.parse(layout.serialized()))
    }

    @Test
    fun railButtonsFollowRestTypingAndRecording() {
        fun visible(typing: Boolean, recording: Boolean) = CaptureThumbRailButton.entries.filter {
            thumbRailButtonVisible(it, typing, recording, hasActivity = true, hasFiles = true)
        }
        assertEquals(listOf(format, settings, activity, files, attach), visible(typing = false, recording = false))
        assertEquals(listOf(format, attach), visible(typing = true, recording = false))
        assertEquals(listOf(attach), visible(typing = false, recording = true))
        assertFalse(thumbRailButtonVisible(files, typing = false, recording = false, hasActivity = true, hasFiles = false))
    }

    @Test
    fun captionsFollowTheMasterSwitchHiddenLabelsAndTyping() {
        val all = CaptureButtonLabelSettings()
        assertTrue(all.showsCaption(CaptureButtonLabel.SPEAK, typing = false))
        assertFalse(all.showsCaption(CaptureButtonLabel.SPEAK, typing = true))
        val off = CaptureButtonLabelSettings(showsLabels = false)
        assertFalse(off.showsCaption(CaptureButtonLabel.SPEAK, typing = false))
        val someHidden = CaptureButtonLabelSettings(hidden = setOf(CaptureButtonLabel.ROUTE))
        assertFalse(someHidden.showsCaption(CaptureButtonLabel.ROUTE, typing = false))
        // Unlike iOS #239, hiding the route name leaves the action captions alone.
        assertTrue(someHidden.showsCaption(CaptureButtonLabel.FILES, typing = false))
    }

    @Test
    fun hiddenLabelsUseTheIosRawValuesInEnumOrder() {
        val settings = CaptureButtonLabelSettings(hidden = setOf(CaptureButtonLabel.SPEAK, CaptureButtonLabel.NEW_NOTE))
        assertEquals("newNote,speak", settings.serializedHidden())
        assertEquals(settings.hidden, CaptureButtonLabelSettings.parseHidden("speak, newNote,unknown"))
    }

    @Test
    fun bottomBarStripMirrorsWithTheHand() {
        val fromLeft = listOf(CaptureThumbBarSlot.SPEAK, CaptureThumbBarSlot.RECORD_NEW, CaptureThumbBarSlot.PINS, CaptureThumbBarSlot.MORE)
        assertEquals(fromLeft, thumbBarSlots(railIsLeft = true))
        assertEquals(fromLeft.reversed(), thumbBarSlots(railIsLeft = false))
    }

    @Test
    fun speakShrinksWhileTyping() {
        assertEquals(56f, thumbSpeakDiameter(typing = false).value)
        assertEquals(48f, thumbSpeakDiameter(typing = true).value)
    }

    @Test
    fun activityBadgeIsADotForOneAndACountForMore() {
        assertNull(thumbActivityBadgeText(1))
        assertEquals("2", thumbActivityBadgeText(2))
        assertEquals("99+", thumbActivityBadgeText(120))
    }

    @Test
    fun pathLineShowsOnlyForStuckSavesAndAppends() {
        assertFalse(thumbShowsPathLine(LiveNoteStatus.BLANK, isAppending = false))
        assertFalse(thumbShowsPathLine(LiveNoteStatus.SAVING, isAppending = false))
        assertFalse(thumbShowsPathLine(LiveNoteStatus.SAVED, isAppending = false))
        assertTrue(thumbShowsPathLine(LiveNoteStatus.CONFLICT, isAppending = false))
        assertTrue(thumbShowsPathLine(LiveNoteStatus.OFFLINE, isAppending = false))
        assertTrue(thumbShowsPathLine(LiveNoteStatus.SAVED, isAppending = true))
    }
}
