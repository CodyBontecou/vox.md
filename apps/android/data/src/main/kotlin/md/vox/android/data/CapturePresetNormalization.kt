package md.vox.android.data

import android.net.Uri
import md.vox.android.capturedomain.CURRENT_LOCATION_LABEL_CONSENT_VERSION
import md.vox.android.capturedomain.CaptureLocationField
import md.vox.android.capturedomain.CaptureLocationLabelLookupClass
import md.vox.android.capturedomain.CaptureMetadataField
import md.vox.android.capturedomain.CaptureNoteTargetKind
import md.vox.android.capturedomain.CapturePlacementKind
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetEmoji
import md.vox.android.capturedomain.CapturePresetLimits
import md.vox.android.capturedomain.CapturePresetPaths
import md.vox.android.capturedomain.isBuiltIn
import md.vox.android.capturedomain.normalizedTranscriptProperty

internal const val MAX_CAPTURE_PRESETS = 24
internal val PRESET_UUID_PATTERN = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
private val LOCATION_KEY_PATTERN = Regex("^[A-Za-z0-9_-]{1,64}$")

/** The form of [preset] the store keeps, or IllegalArgumentException when it can't be stored. */
internal fun normalizeCapturePreset(preset: CapturePreset): CapturePreset {
    require(preset.transcriptPropertyName.isBlank() || normalizedTranscriptProperty(preset.transcriptPropertyName) != null) { "invalidTranscriptProperty" }
    preset.destination?.let {
        require(PRESET_UUID_PATTERN.matches(it.id) && it.displayName.length <= 128 && it.treeUri.length <= 2_048 && Uri.parse(it.treeUri).scheme == "content") { "invalidDestination" }
    }
    require(preset.urlDelivery.maxAttempts in 1..10) { "invalidURLAttempts" }
    require(!preset.urlDelivery.enabled || preset.urlDelivery.credentialID?.let(PRESET_UUID_PATTERN::matches) == true) { "urlCredentialsRequired" }
    require(PRESET_UUID_PATTERN.matches(preset.id)) { "invalidPresetID" }
    val name = preset.name.trim()
    require(name.length in 1..CapturePresetLimits.NAME_LENGTH) { "invalidPresetName" }
    val symbol = preset.symbol.trim()
    // An empty symbol means "no icon": emoji wins first, then the symbol,
    // then surfaces fall back to the preset's initial.
    require(symbol.codePointCount(0, symbol.length) in 0..32 && symbol.length <= 64) { "invalidPresetSymbol" }
    require(preset.emoji === null || preset.emoji!!.length <= 64) { "invalidPresetEmoji" }
    val logicalFolder = requireNotNull(CapturePresetPaths.folder(preset.logicalFolder)) { "invalidPresetFolder" }
    val noteNameTemplate = requireNotNull(CapturePresetPaths.filename(preset.noteNameTemplate)) { "invalidNoteNameTemplate" }
    require(preset.metadataFields.size <= CapturePresetLimits.METADATA_FIELDS) { "metadataFieldLimit" }
    val fields = preset.metadataFields.map { field ->
        val fieldName = field.name.trim()
        require(CapturePresetLimits.isMetadataName(fieldName)) { "invalidMetadataName" }
        require(field.value.length <= CapturePresetLimits.METADATA_VALUE_LENGTH) { "invalidMetadataValue" }
        CaptureMetadataField(fieldName, field.value)
    }
    require(fields.map { it.name.lowercase() }.distinct().size == fields.size) { "duplicateMetadataName" }
    val existingNotePath = if (preset.noteTargetKind == CaptureNoteTargetKind.EXISTING_NOTE) {
        requireNotNull(CapturePresetPaths.existingNote(preset.existingNotePath)) { "invalidExistingNotePath" }
    } else preset.existingNotePath.split('/').map(String::trim).filter(String::isNotEmpty).joinToString("/")
    require(preset.headingLevel in 1..6) { "invalidHeadingLevel" }
    if (preset.placement == CapturePlacementKind.BENEATH_HEADING) {
        require(preset.headingTitle.trim().isNotEmpty() && preset.headingTitle.length <= 256) { "invalidHeadingTitle" }
    }
    require(preset.audioFilenameTemplate.length <= 1_024) { "invalidAudioFilenameTemplate" }
    require(preset.entryPrefix.length <= 16_384 && preset.entrySuffix.length <= 16_384) { "entryFormattingLimit" }
    require(preset.entryTemplateID?.let(PRESET_UUID_PATTERN::matches) != false) { "invalidEntryTemplateID" }
    val attachmentsFolder = requireNotNull(CapturePresetPaths.folder(preset.attachmentsFolder, allowEmpty = true)) {
        "invalidAttachmentsFolder"
    }
    require(
        preset.customProcessingInstruction.length <= CapturePresetLimits.INSTRUCTION_LENGTH &&
            preset.capturePrompt.length <= CapturePresetLimits.CAPTURE_PROMPT_LENGTH,
    ) { "processingConfigurationLimit" }
    require(preset.locationPolicy.collectionKey.matches(LOCATION_KEY_PATTERN)) { "invalidLocationCollectionKey" }
    require(preset.locationPolicy.advancedTemplate.length <= 8_192) { "locationTemplateLimit" }
    require(
        preset.locationPolicy.labelLookupClass != CaptureLocationLabelLookupClass.SYSTEM_MAY_USE_NETWORK ||
            preset.locationPolicy.labelConsentVersion == CURRENT_LOCATION_LABEL_CONSENT_VERSION,
    ) { "locationLabelConsent" }
    require(
        preset.locationPolicy.labelLookupClass == CaptureLocationLabelLookupClass.SYSTEM_MAY_USE_NETWORK ||
            preset.locationPolicy.labelConsentVersion == null,
    ) { "locationLabelConsent" }
    val structuredLocationFields = preset.locationPolicy.structuredFields.map { selection ->
        selection.copy(outputKey = selection.outputKey.trim())
    }
    require(structuredLocationFields.size <= CaptureLocationField.entries.size) { "locationStructuredFieldLimit" }
    require(structuredLocationFields.map { it.field }.distinct().size == structuredLocationFields.size) {
        "duplicateLocationStructuredField"
    }
    require(structuredLocationFields.map { it.outputKey }.distinct().size == structuredLocationFields.size) {
        "duplicateLocationOutputKey"
    }
    require(structuredLocationFields.all { selection ->
        selection.outputKey.matches(Regex("^[A-Za-z_][A-Za-z0-9_-]{0,63}$")) &&
            if (selection.field == CaptureLocationField.ID) selection.outputKey == "id" else selection.outputKey != "id"
    }) { "invalidLocationOutputKey" }
    val export = preset.exportSettings
    val destinationTreeUri = export.destinationTreeUri?.trim()?.takeIf(String::isNotEmpty)
    val markdownTemplateUri = export.markdownTemplateUri?.trim()?.takeIf(String::isNotEmpty)
    require(destinationTreeUri == null || (destinationTreeUri.length <= 4_096 && Uri.parse(destinationTreeUri).scheme == "content")) {
        "invalidExportDestination"
    }
    require(markdownTemplateUri == null || (markdownTemplateUri.length <= 4_096 && Uri.parse(markdownTemplateUri).scheme == "content")) {
        "invalidExportTemplate"
    }
    require(export.destinationName.length <= 256 && export.markdownTemplateName.length <= 256) { "exportDisplayNameLimit" }
    require(export.newFileNameTemplate.length in 1..256 && export.appendFileName.length in 1..256) { "exportFilenameLimit" }
    require(export.yamlProperties.isNotEmpty()) { "exportYAMLPropertiesEmpty" }
    return preset.copy(
        name = name,
        symbol = symbol,
        emoji = CapturePresetEmoji.normalized(preset.emoji),
        revision = preset.revision.coerceAtLeast(1),
        logicalFolder = logicalFolder,
        noteNameTemplate = noteNameTemplate,
        metadataFields = fields,
        existingNotePath = existingNotePath,
        headingTitle = preset.headingTitle.trim(),
        attachmentsFolder = attachmentsFolder,
        locationPolicy = preset.locationPolicy.copy(structuredFields = structuredLocationFields),
        isEnabled = if (preset.isBuiltIn) true else preset.isEnabled,
        exportSettings = export.copy(
            destinationTreeUri = destinationTreeUri,
            destinationName = export.destinationName.trim(),
            newFileNameTemplate = export.newFileNameTemplate.trim(),
            appendFileName = export.appendFileName.trim(),
            markdownTemplateUri = markdownTemplateUri,
            markdownTemplateName = export.markdownTemplateName.trim(),
        ),
    )
}
