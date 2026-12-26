package md.vox.android

import md.vox.android.capturedomain.CaptureEntryTemplate
import md.vox.android.capturedomain.CaptureLocationOutcome
import md.vox.android.capturedomain.CaptureLocationUnavailableReason
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetCollection
import md.vox.android.capturedomain.CapturePresetLocationPolicy
import md.vox.android.capturedomain.CaptureSubmitResult
import md.vox.android.platformservices.LiveSpeechPhase
import md.vox.android.platformservices.LiveSpeechState
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.RecordingTranscriptionState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyboardDestinationTest {
    @Test
    fun trailingPhraseEndsAtThePreviousSentenceBoundary() {
        // Same cases and rule as iOS VoiceKeyboardState.trailingPhraseLength.
        assertEquals(0, KeyboardPhrase.trailingPhraseLength(""))
        assertEquals("only phrase".length, KeyboardPhrase.trailingPhraseLength("only phrase"))
        assertEquals(" Second one.".length, KeyboardPhrase.trailingPhraseLength("First. Second one."))
        assertEquals(" Really?!  ".length, KeyboardPhrase.trailingPhraseLength("Done… Really?!  "))
        assertEquals("next line".length, KeyboardPhrase.trailingPhraseLength("first line\nnext line"))
        assertEquals("line\n".length, KeyboardPhrase.trailingPhraseLength("a\nline\n"))
        assertEquals("...".length, KeyboardPhrase.trailingPhraseLength("..."))
    }

    @Test
    fun dictatedPhraseIsRemovedWholeOnlyWhileItIsBeforeTheCursor() {
        val dictated = "One. Two."
        assertEquals(dictated.length, KeyboardPhrase.deletionLength("Typed $dictated", dictated))
        assertEquals(" and more".length, KeyboardPhrase.deletionLength("Typed $dictated and more", dictated))
    }

    @Test
    fun pickerOffersPinnedRoutesOrEveryEnabledOneAndAlwaysTheCurrentRoute() {
        val inbox = preset("inbox", pinned = true)
        val journal = preset("journal")
        val off = preset("off", pinned = true, enabled = false)
        fun ids(active: String, vararg presets: CapturePreset) =
            keyboardRoutes(CapturePresetCollection(active, presets.toList())).map { it.id }

        assertEquals(listOf("inbox"), ids("inbox", inbox, journal, off))
        assertEquals(listOf("journal", "inbox"), ids("journal", inbox, journal, off))
        assertEquals(listOf("inbox", "journal"), ids("journal", inbox.copy(isPinned = false), journal, off))
    }

    @Test
    fun submissionResultsMapToWhatTheKeyboardReports() {
        assertEquals(KeyboardRouteOutcome.DELIVERED, keyboardRouteOutcome(CaptureSubmitResult.Delivered("id")))
        assertEquals(KeyboardRouteOutcome.LIMIT_REACHED, keyboardRouteOutcome(CaptureSubmitResult.LimitReached("id")))
        assertEquals(KeyboardRouteOutcome.FOLDER_ACCESS, keyboardRouteOutcome(CaptureSubmitResult.NeedsPermission("id")))
        assertEquals(
            KeyboardRouteOutcome.DESTINATION_REQUIRED,
            keyboardRouteOutcome(CaptureSubmitResult.DestinationRequired),
        )
        assertEquals(KeyboardRouteOutcome.SAVED_FOR_RETRY, keyboardRouteOutcome(CaptureSubmitResult.SavedForRetry("id", "captureBusy")))
        // Nothing was stored: the worker tries again.
        assertNull(keyboardRouteOutcome(CaptureSubmitResult.SavedForRetry("id", "urlDeliveryPreparation", durablySaved = false)))
        assertEquals(
            KeyboardRouteOutcome.ACCESS_ENDED,
            keyboardRouteOutcome(CaptureSubmitResult.InvalidInput("New captures and edits need Vox.md.")),
        )
        assertEquals(KeyboardRouteOutcome.NOT_SENT, keyboardRouteOutcome(CaptureSubmitResult.InvalidInput("other")))
        // Only a queued take is taken off Capture's "Add to Draft" offer.
        assertEquals(
            setOf(
                KeyboardRouteOutcome.DELIVERED,
                KeyboardRouteOutcome.SAVED_FOR_RETRY,
                KeyboardRouteOutcome.LIMIT_REACHED,
                KeyboardRouteOutcome.FOLDER_ACCESS,
            ),
            KeyboardRouteOutcome.entries.filter { it.wasQueued }.toSet(),
        )
    }

    @Test
    fun sourceTokenReadsKeyboardInTheNoteNameAndEntryFormat() {
        val route = preset("a").copy(noteNameTemplate = "{date}-{source}.md", entryPrefix = "old", entryTemplateID = "t")
        val template = CaptureEntryTemplate("t", "Template", entryPrefix = "via {source}: ", entrySuffix = " ({source})")
        val sent = keyboardSourcePreset(route, listOf(template))
        assertEquals("{date}-keyboard.md", sent.noteNameTemplate)
        assertEquals("via keyboard: ", sent.entryPrefix)
        assertEquals(" (keyboard)", sent.entrySuffix)
        // Resolved already; resolving it again would bring the token back.
        assertNull(sent.entryTemplateID)
    }

    @Test
    fun routeWithLocationRecordsItAsUnavailable() {
        assertEquals(CaptureLocationOutcome.NotRequested, keyboardLocationOutcome(preset("a"), 7))
        val located = preset("a").copy(locationPolicy = CapturePresetLocationPolicy(isEnabled = true))
        val outcome = keyboardLocationOutcome(located, 7)
        assertTrue(outcome is CaptureLocationOutcome.Unavailable)
        assertEquals(CaptureLocationUnavailableReason.UNAVAILABLE, (outcome as CaptureLocationOutcome.Unavailable).reason)
    }

    @Test
    fun captureScreenSeesOnlyThatAClaimedTakeIsRecording() {
        val recording = RecordingStatus(sessionID = "s", phase = RecordingPhase.RECORDING)
        val completed = recording.copy(phase = RecordingPhase.COMPLETED)
        val transcript = RecordingTranscriptionState("s", RecordingTranscriptionPhase.COMPLETED, transcript = "words")
        val speech = LiveSpeechState("s", LiveSpeechPhase.LISTENING, partialText = "words")
        assertEquals(
            CaptureScreenRecording(recording, null, null),
            captureScreenRecording(recording, null, speech, setOf("s")),
        )
        assertEquals(
            CaptureScreenRecording(RecordingStatus(), null, null),
            captureScreenRecording(completed, transcript, speech, setOf("s")),
        )
        // Released, or another recording's claim: Capture works as usual.
        assertEquals(
            CaptureScreenRecording(completed, transcript, speech),
            captureScreenRecording(completed, transcript, speech, setOf("other")),
        )
    }

    private fun preset(id: String, pinned: Boolean = false, enabled: Boolean = true) = CapturePreset(
        id = id,
        name = id,
        symbol = "mic",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "{id}",
        metadataFields = emptyList(),
        isEnabled = enabled,
        isPinned = pinned,
    )
}
