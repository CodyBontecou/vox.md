package md.vox.android.capturedomain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioOnlyDeliveryTest {
    private val route = CapturePreset(
        id = "11111111-1111-4111-8111-111111111111",
        name = "Audio",
        symbol = "mic",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "{date}",
        metadataFields = emptyList(),
        transcriptionEnabled = false,
    )

    @Test fun routesTranscribeByDefault() {
        assertTrue(route.copy(transcriptionEnabled = true).transcriptionEnabled)
        assertTrue(CapturePreset("i", "n", "s", revision = 1, logicalFolder = "", noteNameTemplate = "", metadataFields = emptyList()).transcriptionEnabled)
    }

    @Test fun audioIsKeptAndEmbeddedEvenWhenSaveModeIsOff() {
        val delivered = route.forAudioOnlyDelivery()
        assertEquals(CaptureAudioSaveMode.ALONGSIDE_NOTE, delivered.audioSaveMode)
        assertTrue(delivered.embedAudioInMarkdown)
    }

    @Test fun configuredAudioSettingsAreKept() {
        val configured = route.copy(audioSaveMode = CaptureAudioSaveMode.ATTACHMENTS_FOLDER, embedAudioInMarkdown = false)
        assertSame(configured, configured.forAudioOnlyDelivery())
    }
}
