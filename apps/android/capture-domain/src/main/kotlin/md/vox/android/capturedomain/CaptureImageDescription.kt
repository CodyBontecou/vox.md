package md.vox.android.capturedomain

/**
 * A capture with images and no words: a photo with no typed text, link or transcript. An empty
 * transcript (silence, a failed recording) counts as no words. Retained audio and file
 * attachments are ignored. Mirrors iOS `CaptureImageOnlyContent` (VoxboardCaptureCore).
 */
object CaptureImageOnlyContent {
    fun isImageOnly(text: String, url: String?, attachments: List<CaptureAttachment>): Boolean =
        text.isBlank() && url.isNullOrBlank() && attachments.any { it.isImage && it.includeInMarkdown }
}

/** On-device processing is on and the mode is not "Keep original". Mirrors iOS `processesText`. */
val CapturePreset.processesText: Boolean
    get() = processingEnabled && processingMode != CaptureProcessingMode.NONE

/**
 * Whether an image-only capture is described with Image Alt Text off. The description stands in
 * for typed text, so a Route that processes voice only leaves it alone. Mirrors iOS
 * `describesImageOnlyCaptures`.
 */
val CapturePreset.describesImageOnlyCaptures: Boolean
    get() = processesText && processingScope != CaptureProcessingScope.VOICE_ONLY

/**
 * Whether a capture's images are described on device. With Image Alt Text off, a capture that
 * has only images is still described when the Route processes text: the description is the only
 * text the note can be found by. A capture sent to a specific note ([targetsNote]: a photo added
 * to the open note, or a note picked in the route picker) stays a raw embed.
 */
fun CapturePreset.describesImages(isImageOnly: Boolean, targetsNote: Boolean = false): Boolean =
    generateImageAltText || (describesImageOnlyCaptures && isImageOnly && !targetsNote)

/**
 * Describes each image attachment that should be described, keyed by attachment ID. A failed or
 * empty description yields null, and the capture is still delivered with the filename alias.
 */
suspend fun describeCaptureImages(
    attachments: List<CaptureAttachment>,
    preset: CapturePreset,
    isImageOnly: Boolean,
    targetsNote: Boolean,
    imageBytes: (Int) -> ByteArray,
    describe: suspend (ByteArray, String) -> String?,
): Map<String, String?> {
    if (!preset.describesImages(isImageOnly, targetsNote)) return emptyMap()
    return attachments.withIndex().associate { (index, attachment) ->
        attachment.id to if (attachment.isImage) {
            try {
                describe(imageBytes(index), attachment.mediaType)?.takeIf(String::isNotBlank)
            } catch (cancelled: java.util.concurrent.CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                null
            }
        } else null
    }
}
