package md.vox.android.capturedomain

/** The ID of the one built-in Route. It is the same on every install. */
const val DEFAULT_CAPTURE_PRESET_ID = "33333333-3333-4333-8333-333333333333"

/** iOS `CapturePreset.isBuiltIn`: a built-in Route's ID says nothing about who made it. */
val CapturePreset.isBuiltIn: Boolean get() = id == DEFAULT_CAPTURE_PRESET_ID

/**
 * Size limits of a stored Route, shared by the preset store, the recording snapshot and the Route
 * editor so a Route one of them accepts is never refused by the next. They hold what an iOS Route
 * link may carry (`PortableRouteCodec`), counted in UTF-16 units, and stay inside the capture
 * package's own bounds (128 for a name, 8,192 for a value).
 */
object CapturePresetLimits {
    /** iOS allows 120 characters; the Wear bridge allows 128 units. */
    const val NAME_LENGTH = 128
    const val METADATA_FIELDS = 40
    /** iOS allows 1,000 characters. */
    const val METADATA_VALUE_LENGTH = 4_096
    const val INSTRUCTION_LENGTH = 8_192
    /** iOS allows 500 characters. */
    const val CAPTURE_PROMPT_LENGTH = 4_096
    private const val METADATA_NAME_LENGTH = 128

    /**
     * Any one-line key, like iOS: the Markdown core quotes keys that need it. `:` and `=` are the
     * separators of the editor's "key: value" lines, so a key can't contain them.
     */
    fun isMetadataName(name: String): Boolean =
        name.isNotBlank() && name == name.trim() && name.length <= METADATA_NAME_LENGTH &&
            name.none { it == ':' || it == '=' || it == '\u2028' || it == '\u2029' || it.isISOControl() }
}
