package md.vox.android

import md.vox.android.platformservices.LiveSpeechPhase
import md.vox.android.platformservices.LiveSpeechState
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.RecordingTranscriptionState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyboardClaimsTest {
    private class FakeStorage(initial: Map<String, Set<String>> = emptyMap()) : KeyboardClaimStorage {
        val values = initial.toMutableMap()
        val writes = mutableListOf<String>()
        override fun read(key: String) = values[key].orEmpty()
        override fun write(key: String, value: Set<String>) {
            values[key] = value
            writes += key
        }
    }

    private val storage = FakeStorage()
    private val delivered = mutableListOf<String>()
    private var takes = KeyboardTakes()
    private val claims = KeyboardRouteClaims(storage, delivered::add) { takes }

    @Test
    fun typeHereClaimJoinsRouteClaimsUnderItsOwnKey() {
        claims.claim("route")
        claims.claimTypeHere("typed")
        assertEquals(setOf("route", "typed"), claims.sessionIDs.value)
        assertEquals(setOf("route"), storage.values[KeyboardRouteClaims.KEY])
        assertEquals(setOf("typed"), storage.values[KeyboardRouteClaims.TYPE_HERE_KEY])
        // Claiming a "Type here" take does not rewrite the Route claims.
        assertEquals(listOf(KeyboardRouteClaims.KEY, KeyboardRouteClaims.TYPE_HERE_KEY), storage.writes)
    }

    @Test
    fun captureRejectsATypeHereTakeAndStillAcceptsAnOrdinaryRecording() {
        claims.claimTypeHere("typed")
        val speech = LiveSpeechState("typed", LiveSpeechPhase.LISTENING, partialText = "oat milk")
        val recording = RecordingStatus(sessionID = "typed", phase = RecordingPhase.RECORDING)
        val completed = recording.copy(phase = RecordingPhase.COMPLETED)
        val transcript = RecordingTranscriptionState("typed", RecordingTranscriptionPhase.COMPLETED, transcript = "oat milk")
        val claimed = claims.sessionIDs.value
        // No streamed words while recording, and no finished take to add to the draft or send afterwards.
        assertEquals(CaptureScreenRecording(recording, null, null), captureScreenRecording(recording, null, speech, claimed))
        assertEquals(CaptureScreenRecording(RecordingStatus(), null, null), captureScreenRecording(completed, transcript, speech, claimed))
        // The recovery list does not offer "Add to Draft" for it (RecoveryScreens: canAddToDraft).
        assertTrue("typed" in claimed)

        val other = RecordingStatus(sessionID = "plain", phase = RecordingPhase.COMPLETED)
        val otherTranscript = RecordingTranscriptionState("plain", RecordingTranscriptionPhase.COMPLETED, transcript = "words")
        val otherSpeech = LiveSpeechState("plain", LiveSpeechPhase.LISTENING, partialText = "words")
        assertEquals(CaptureScreenRecording(other, otherTranscript, otherSpeech), captureScreenRecording(other, otherTranscript, otherSpeech, claimed))
        assertTrue("plain" !in claimed)
    }

    @Test
    fun releasingATypeHereTakeLeavesTheOthersAlone() {
        claims.claim("route")
        claims.claimTypeHere("typed")
        claims.claimTypeHere("other")
        claims.release("typed")
        assertEquals(setOf("route", "other"), claims.sessionIDs.value)
        assertEquals(setOf("route"), storage.values[KeyboardRouteClaims.KEY])
        assertEquals(setOf("other"), storage.values[KeyboardRouteClaims.TYPE_HERE_KEY])
    }

    @Test
    fun typeHereTakeIsReleasedOnlyAfterItsTextIsCommitted() {
        claims.claimTypeHere("typed")
        val seenDuringCommit = mutableListOf<Boolean>()
        val inserted = KeyboardVoiceCommitPolicy.finishTypeHereTake(claims, "typed") {
            seenDuringCommit += "typed" in claims.sessionIDs.value
            true
        }
        assertTrue(inserted)
        assertEquals(listOf(true), seenDuringCommit)
        assertFalse("typed" in claims.sessionIDs.value)
    }

    @Test
    fun typeHereTakeWhoseTextWasOnlyKeptStaysClaimedSoCaptureDoesNotAddItAgain() {
        claims.claimTypeHere("typed")
        assertFalse(KeyboardVoiceCommitPolicy.finishTypeHereTake(claims, "typed") { false })
        assertEquals(setOf("typed"), claims.sessionIDs.value)
    }

    @Test
    fun resumeLeavesATypeHereTakeAloneWhileTheKeyboardStillTranscribesIt() {
        // The recording has stopped (nothing is recording) but the keyboard has not typed its words yet.
        claims.claim("route")
        claims.claim("settled")
        claims.claimTypeHere("typed")
        takes = KeyboardTakes(recordings = setOf("route", "typed"), addedToDraft = setOf("settled"))
        claims.resume()
        assertEquals(setOf("route", "typed"), claims.sessionIDs.value)
        assertEquals(setOf("typed"), storage.values[KeyboardRouteClaims.TYPE_HERE_KEY])
        assertEquals(listOf("route"), delivered)
        assertEquals(setOf("route"), storage.values[KeyboardRouteClaims.KEY])
    }

    @Test
    fun aRestartedProcessStartsWithoutTheOldTypeHereClaimsButKeepsRouteClaims() {
        val old = FakeStorage(mapOf(KeyboardRouteClaims.TYPE_HERE_KEY to setOf("old"), KeyboardRouteClaims.KEY to setOf("route")))
        val restarted = KeyboardRouteClaims(old, delivered::add) { KeyboardTakes(recordings = setOf("route", "old")) }
        assertEquals(setOf("route"), restarted.sessionIDs.value)
        assertEquals(emptySet<String>(), old.values[KeyboardRouteClaims.TYPE_HERE_KEY])
        assertEquals(setOf("route"), old.values[KeyboardRouteClaims.KEY])
    }
}
