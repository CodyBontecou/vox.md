package md.vox.android.capturedomain

/**
 * Quality of the audio Vox.md keeps after a recording. Port of iOS `RecordingQuality`.
 * Transcription always runs on the 16 kHz mono PCM stream, whatever is chosen here.
 */
enum class RecordingQuality(val storageValue: String) {
    /** 16 kHz mono; the transcription format and the existing behaviour. */
    SPEECH("speech"),
    /** 48 kHz AAC at about 64 kbps per channel, in .m4a. */
    HIGH("high"),
    /** 48 kHz 16-bit FLAC. */
    LOSSLESS("lossless");

    val sampleRate: Int get() = if (this == SPEECH) 16_000 else 48_000

    /** True when the kept audio is encoded separately from the 16 kHz stream. */
    val recordsSeparateKeptAudio: Boolean get() = this != SPEECH

    val fileExtension: String get() = when (this) {
        SPEECH -> "wav"
        HIGH -> "m4a"
        LOSSLESS -> "flac"
    }

    /** AAC bit rate for [channelCount] channels, null when the format has none. */
    fun encoderBitRate(channelCount: Int = 1): Int? =
        if (this == HIGH) 64_000 * maxOf(1, channelCount) else null

    /** Same estimates as iOS, used for the storage hint and the storage guard. */
    fun approximateBytesPerMinute(channelCount: Int = 1): Int {
        val channels = if (recordsSeparateKeptAudio) maxOf(1, channelCount) else 1
        return when (this) {
            SPEECH -> 240_000
            HIGH -> 480_000 * channels
            LOSSLESS -> 2_900_000 * channels
        }
    }

    /** "0.5" or "3": megabytes per minute for the "≈ … MB/min" hint. */
    fun approximateMegabytesPerMinuteText(
        locale: java.util.Locale = java.util.Locale.getDefault(),
        channelCount: Int = 1,
    ): String {
        val megabytes = approximateBytesPerMinute(channelCount) / 1_000_000.0
        val digits = if (Math.round(megabytes * 10) / 10.0 >= 1.0) 0 else 1
        return String.format(locale, "%.${digits}f", megabytes)
    }

    companion object {
        val DEFAULT = SPEECH

        fun fromStorageValue(value: String?): RecordingQuality? = entries.firstOrNull { it.storageValue == value }
    }
}

/**
 * Channels of the kept High/Lossless file. Transcription always uses the 16 kHz mono stream.
 * Stereo is only offered, and only used, when the device reports a stereo microphone.
 */
enum class RecordingChannelLayout(val storageValue: String, val channelCount: Int) {
    MONO("mono", 1),
    STEREO("stereo", 2);

    companion object {
        val DEFAULT = MONO

        fun fromStorageValue(value: String?): RecordingChannelLayout? = entries.firstOrNull { it.storageValue == value }

        /** Channels actually recorded: Stereo needs a stereo microphone and a kept (non-Speech) quality. */
        fun effectiveChannelCount(quality: RecordingQuality, layout: RecordingChannelLayout, hasStereoMic: Boolean): Int =
            if (quality.recordsSeparateKeptAudio && layout == STEREO && hasStereoMic) 2 else 1
    }
}

/**
 * Steps the requested quality down (Lossless → High → Speech) when free space cannot hold
 * [RESERVED_RECORDING_MINUTES] of audio plus [MINIMUM_FREE_BYTES]. Port of iOS
 * `RecordingQualityStorageGuard`.
 */
object RecordingQualityStorageGuard {
    const val RESERVED_RECORDING_MINUTES = 90
    const val MINIMUM_FREE_BYTES = 200_000_000L

    fun requiredFreeBytes(quality: RecordingQuality, channelCount: Int = 1): Long =
        MINIMUM_FREE_BYTES + quality.approximateBytesPerMinute(channelCount).toLong() * RESERVED_RECORDING_MINUTES

    /** Unknown free space keeps the request; Speech is never downgraded. */
    fun effectiveQuality(requested: RecordingQuality, availableBytes: Long?, channelCount: Int = 1): RecordingQuality {
        if (requested == RecordingQuality.SPEECH || availableBytes == null) return requested
        val candidates = if (requested == RecordingQuality.LOSSLESS) {
            listOf(RecordingQuality.LOSSLESS, RecordingQuality.HIGH)
        } else listOf(RecordingQuality.HIGH)
        return candidates.firstOrNull { availableBytes >= requiredFreeBytes(it, channelCount) } ?: RecordingQuality.SPEECH
    }
}
