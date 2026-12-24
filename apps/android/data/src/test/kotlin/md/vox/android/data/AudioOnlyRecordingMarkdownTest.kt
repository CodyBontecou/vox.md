package md.vox.android.data

import md.vox.android.capturedomain.CaptureAttachment
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.forAudioOnlyDelivery
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * An audio-only Route ("Transcribe Recordings" off) delivers an empty body with the recording
 * attached. iOS writes the same note: the body is just the audio embed `![[<path>|<name>]]`.
 */
class AudioOnlyRecordingMarkdownTest {
    private val audio = CaptureAttachment(
        id = "8e6aa44e-0a19-4976-9cb2-d909f8b6649e",
        displayName = "Recording.m4a",
        vaultFileName = "8e6aa44e-Recording.m4a",
        mediaType = "audio/mp4",
        byteCount = 84,
        sha256 = "1".repeat(64),
        isRecordingSource = true,
    )
    private val route = CapturePreset(
        id = "33333333-3333-4333-8333-333333333333",
        name = "Audio",
        symbol = "mic",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "capture-{id}.md",
        metadataFields = emptyList(),
        attachmentsFolder = "Attachments",
        audioSaveMode = CaptureAudioSaveMode.OFF,
        transcriptionEnabled = false,
    )

    @Test fun emptyBodyNoteHoldsOnlyTheAudioEmbedEvenWhenSaveModeIsOff() {
        val delivered = route.forAudioOnlyDelivery()
        val policy = recordingAudioArtifactPolicy(delivered)

        assertTrue(policy.retainsSourceAudio)
        assertTrue(policy.includesMarkdownReference)
        assertEquals(
            "![[Attachments/8e6aa44e-Recording.m4a|Recording.m4a]]",
            composeCaptureRequestText("", listOf(audio), delivered),
        )
    }
}
