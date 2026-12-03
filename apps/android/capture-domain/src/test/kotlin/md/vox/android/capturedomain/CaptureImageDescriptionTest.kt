package md.vox.android.capturedomain

import java.util.concurrent.CancellationException
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class CaptureImageDescriptionTest {
    private val photo = attachment("9f7bb55f-1b2a-4bb0-8e8a-a727b983f747", "photo.jpg", "image/jpeg")
    private val audio = attachment("8e6aa44e-0a19-4976-9cb2-d909f8b6649e", "Recording.wav", "audio/wav")
    private val pdf = attachment("7d599f3d-8f08-4865-8f43-c8e1e9b0e0a1", "scan.pdf", "application/pdf")

    /** Starter Inbox: Clean processing on, Image Alt Text off. */
    private val processing = CapturePreset(
        id = "33333333-3333-4333-8333-333333333333",
        name = "Inbox",
        symbol = "description",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "{timestamp}.md",
        metadataFields = emptyList(),
        processingEnabled = true,
        processingMode = CaptureProcessingMode.CLEAN,
    )

    @Test
    fun `image only means images and no words`() {
        assertTrue(CaptureImageOnlyContent.isImageOnly("", null, listOf(photo)))
        assertTrue(CaptureImageOnlyContent.isImageOnly("  \n", null, listOf(photo)))
        // Retained audio with an empty transcript, and file attachments, are ignored.
        assertTrue(CaptureImageOnlyContent.isImageOnly("", null, listOf(photo, audio, pdf)))
    }

    @Test
    fun `words a link or no image make it not image only`() {
        assertFalse(CaptureImageOnlyContent.isImageOnly("Receipt from lunch", null, listOf(photo)))
        assertFalse(CaptureImageOnlyContent.isImageOnly("", "https://example.com", listOf(photo)))
        assertFalse(CaptureImageOnlyContent.isImageOnly("", null, listOf(audio, pdf)))
        assertFalse(CaptureImageOnlyContent.isImageOnly("", null, emptyList()))
        // An image kept out of the Markdown has nothing to describe in the note.
        assertFalse(CaptureImageOnlyContent.isImageOnly("", null, listOf(photo.copy(includeInMarkdown = false))))
    }

    @Test
    fun `an image only capture is described on a processing route with alt text off`() = immediate {
        val calls = mutableListOf<String>()
        val result = describe(processing, isImageOnly = true) { _, type -> calls += type; "Image may contain: Sky, Plant." }

        assertEquals(mapOf(photo.id to "Image may contain: Sky, Plant.", audio.id to null), result)
        assertEquals(listOf("image/jpeg"), calls)
    }

    @Test
    fun `captures with words keep following the alt text switch`() = immediate {
        assertEquals(emptyMap<String, String?>(), describe(processing, isImageOnly = false) { _, _ -> "described" })
        assertEquals(
            mapOf(photo.id to "described", audio.id to null),
            describe(processing.copy(generateImageAltText = true), isImageOnly = false) { _, _ -> "described" },
        )
    }

    @Test
    fun `routes without processing are left alone`() = immediate {
        val off = processing.copy(processingEnabled = false)
        val keepOriginal = processing.copy(processingMode = CaptureProcessingMode.NONE)
        assertFalse(off.processesText)
        assertFalse(keepOriginal.processesText)
        assertEquals(emptyMap<String, String?>(), describe(off, isImageOnly = true) { _, _ -> error("not called") })
        assertEquals(emptyMap<String, String?>(), describe(keepOriginal, isImageOnly = true) { _, _ -> error("not called") })
    }

    @Test
    fun `voice only routes leave an image only capture alone`() = immediate {
        val voiceOnly = processing.copy(processingScope = CaptureProcessingScope.VOICE_ONLY)
        assertFalse(voiceOnly.describesImageOnlyCaptures)
        assertEquals(emptyMap<String, String?>(), describe(voiceOnly, isImageOnly = true) { _, _ -> error("not called") })
        val textOnly = processing.copy(processingScope = CaptureProcessingScope.TEXT_ONLY)
        assertEquals(mapOf(photo.id to "described", audio.id to null), describe(textOnly, isImageOnly = true) { _, _ -> "described" })
    }

    @Test
    fun `a photo added to an open note stays a raw embed`() = immediate {
        val result = describe(processing, isImageOnly = true, targetsNote = true) { _, _ -> error("not called") }
        assertEquals(emptyMap<String, String?>(), result)
    }

    @Test
    fun `a failed or empty description still delivers with the filename alias`() = immediate {
        assertEquals(mapOf(photo.id to null, audio.id to null), describe(processing, isImageOnly = true) { _, _ -> error("model failed") })
        assertEquals(mapOf(photo.id to null, audio.id to null), describe(processing, isImageOnly = true) { _, _ -> null })
        assertEquals(mapOf(photo.id to null, audio.id to null), describe(processing, isImageOnly = true) { _, _ -> "  " })
    }

    @Test
    fun `cancellation is not swallowed as a failed description`() {
        try {
            immediate { describe(processing, isImageOnly = true) { _, _ -> throw CancellationException() } }
            fail()
        } catch (_: CancellationException) {
        }
    }

    private suspend fun describe(
        preset: CapturePreset,
        isImageOnly: Boolean,
        targetsNote: Boolean = false,
        describer: suspend (ByteArray, String) -> String?,
    ): Map<String, String?> = describeCaptureImages(
        attachments = listOf(photo, audio),
        preset = preset,
        isImageOnly = isImageOnly,
        targetsNote = targetsNote,
        imageBytes = { ByteArray(4) },
        describe = describer,
    )

    private fun attachment(id: String, name: String, type: String) = CaptureAttachment(
        id = id,
        displayName = name,
        vaultFileName = "${id.take(8)}-$name",
        mediaType = type,
        byteCount = 42,
        sha256 = "0".repeat(64),
    )

    private fun <T> immediate(block: suspend () -> T): T {
        var outcome: Result<T>? = null
        block.startCoroutine(object : Continuation<T> {
            override val context = EmptyCoroutineContext
            override fun resumeWith(result: Result<T>) { outcome = result }
        })
        return requireNotNull(outcome).getOrThrow()
    }
}
