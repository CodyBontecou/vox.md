package md.vox.android

import android.Manifest
import md.vox.android.capturedomain.CaptureWebLink
import md.vox.android.capturedomain.LiveNoteTextReplacement
import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.IntentSenderRequest
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.NoteAdd
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.Alarm
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.CheckBox
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Dashboard
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.DocumentScanner
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material.icons.outlined.Memory
import androidx.compose.material.icons.outlined.MicNone
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.WorkOutline
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.RESULT_FORMAT_JPEG
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.SCANNER_MODE_FULL
import md.vox.android.capturedomain.CaptureRouteOverride
import md.vox.android.capturedomain.forAudioOnlyDelivery
import md.vox.android.capturedomain.CaptureURLDeliverySettings
import md.vox.android.capturedomain.normalizedTranscriptProperty
import md.vox.android.capturedomain.CaptureHeadingPosition
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CaptureAttachment
import md.vox.android.ui.GeistFontFamily
import md.vox.android.ui.GeistMonoFontFamily
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalButton
import md.vox.android.ui.SignalButtonSize
import md.vox.android.ui.SignalButtonVariant
import md.vox.android.ui.SignalCard
import md.vox.android.ui.SignalCircleButton
import md.vox.android.ui.SignalDivider
import md.vox.android.ui.SignalFieldShape
import md.vox.android.ui.SignalIconTile
import md.vox.android.ui.SignalMetrics
import md.vox.android.ui.SignalNavRow
import md.vox.android.ui.SignalRouteTile
import md.vox.android.ui.SignalRouteTone
import md.vox.android.ui.SignalRowDivider
import md.vox.android.ui.SignalType
import md.vox.android.ui.signalTextFieldColors
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.KeyboardHide
import androidx.compose.material.icons.outlined.LocationOff
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MenuDefaults
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import md.vox.android.capturedomain.CaptureComposerCommand
import md.vox.android.capturedomain.CaptureInsertionFormatter
import md.vox.android.capturedomain.CaptureComposerTextEditor
import md.vox.android.capturedomain.CaptureBarAction
import md.vox.android.capturedomain.CaptureBarConfiguration
import md.vox.android.capturedomain.CaptureHistoryItem
import md.vox.android.capturedomain.CapturePresetQuickAccess
import md.vox.android.capturedomain.CapturePresetEmoji
import md.vox.android.capturedomain.CaptureMetadataField
import md.vox.android.capturedomain.CaptureMetadataScope
import md.vox.android.capturedomain.CaptureNoteTargetKind
import md.vox.android.capturedomain.CaptureRollingPeriod
import md.vox.android.capturedomain.CapturePlacementKind
import md.vox.android.capturedomain.CaptureMissingHeadingBehavior
import md.vox.android.capturedomain.CaptureProcessingMode
import md.vox.android.capturedomain.CaptureProcessingScope
import md.vox.android.capturedomain.CapturePresetLocationPolicy
import md.vox.android.capturedomain.CaptureLocationPrecision
import md.vox.android.capturedomain.CaptureLocationUnavailableBehavior
import md.vox.android.capturedomain.CaptureLocationUnavailableReason
import md.vox.android.capturedomain.CaptureLocationOutputMode
import md.vox.android.capturedomain.CaptureLocationField
import md.vox.android.capturedomain.CaptureLocationStructuredField
import md.vox.android.capturedomain.DEFAULT_CAPTURE_LOCATION_FIELDS
import md.vox.android.capturedomain.CaptureLocationOutcome
import md.vox.android.capturedomain.CaptureLocationLabel
import md.vox.android.capturedomain.CaptureLocationLabelLookupClass
import md.vox.android.capturedomain.CaptureLocationLabelObservation
import md.vox.android.capturedomain.CaptureLocationLabelOutcome
import md.vox.android.capturedomain.CaptureLocationSnapshot
import md.vox.android.capturedomain.CURRENT_LOCATION_LABEL_CONSENT_VERSION
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CaptureAudioEmbedPlacement
import md.vox.android.capturedomain.CaptureExportFileFormat
import md.vox.android.capturedomain.CaptureExportFileMode
import md.vox.android.capturedomain.CaptureExportYAMLProperty
import md.vox.android.capturedomain.CapturePresetExportSettings
import md.vox.android.capturedomain.CaptureWatchOutputMode
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.LiveNotePlan
import md.vox.android.capturedomain.LiveNoteStatus
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowLeft
import androidx.compose.material.icons.outlined.EditNote
import md.vox.android.capturedomain.CapturePresetCollection
import md.vox.android.capturedomain.CaptureEntryTemplate
import md.vox.android.capturedomain.resolvingEntryTemplate
import md.vox.android.capturedomain.CaptureState
import md.vox.android.capturedomain.CaptureSubmitResult
import md.vox.android.capturedomain.VoiceRecordingResult
import md.vox.android.capturedomain.WearRemoteRecordingPhase
import md.vox.android.capturedomain.ActivityStats
import md.vox.android.capturedomain.CompletedRecordingActivity
import md.vox.android.ui.CaptureUiState
import md.vox.android.ui.CaptureViewModel
import md.vox.android.ui.VoxColors
import md.vox.android.ui.VoxTheme
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.CurrentLocationResolver
import md.vox.android.platformservices.KeptAudioFiles
import md.vox.android.platformservices.KeptAudioRecorder
import md.vox.android.platformservices.CurrentLocationResult
import md.vox.android.platformservices.LocalTextRecognition
import md.vox.android.platformservices.LiveSpeechPhase
import md.vox.android.platformservices.LiveSpeechRegistry
import md.vox.android.platformservices.LiveSpeechState
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingJobPolicyStore
import md.vox.android.platformservices.RecordingProcessingPolicy
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.platformservices.RecordingStatusRegistry
import md.vox.android.platformservices.RecordingTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.RecordingTranscriptionState
import md.vox.android.platformservices.SpeechModelManager
import md.vox.android.platformservices.SpeechModelSelectionMode
import md.vox.android.platformservices.TranscriptionUsageState
import md.vox.android.platformservices.shouldDeleteRecordingAudio
import md.vox.android.platformservices.shouldProcessRecordingAutomatically
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.io.File
import java.util.Date
import java.util.Calendar
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToLong

internal data class PendingLocationSubmission(
    val text: String,
    val url: String?,
    val precision: CaptureLocationPrecision,
    val policy: CaptureLocationUnavailableBehavior,
    val requiresLabels: Boolean,
    val labelLookupClass: CaptureLocationLabelLookupClass,
    val labelConsentVersion: Int?,
    val originRecordingID: String? = null,
    val audioContentUri: String? = null,
    val audioDisplayName: String? = null,
    val frozenPreset: CapturePreset? = null,
)

internal data class PendingLocationDecision(
    val submission: PendingLocationSubmission,
    val outcome: CaptureLocationOutcome.Unavailable,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CaptureScreen(
    state: CaptureUiState,
    recordingStatus: RecordingStatus,
    recordingTranscription: RecordingTranscriptionState?,
    liveSpeech: LiveSpeechState?,
    onSubmit: (String, String?, CaptureLocationOutcome) -> Unit,
    onSubmitRecording: (String, String?, String, String?, String?, CapturePreset?, CaptureLocationOutcome) -> Unit,
    onDraftChanged: (String, String?) -> Unit,
    onEntryTemplateSelected: (String?) -> Unit,
    onRouteChanged: (CaptureRouteOverride?) -> Unit = {},
    /** Enabled presets in settings order: the header's route pills. */
    routePresets: List<CapturePreset> = emptyList(),
    onSelectPreset: (String) -> Unit = {},
    addDraftAttachment: (String, String?, String?, Boolean) -> Unit,
    /** Attaches the document scanner's pages; the caller owns the work, which outlives this screen. */
    importDocumentScan: (List<Uri>) -> Unit = {},
    consumeScannedText: () -> Unit = {},
    removeDraftAttachment: (String) -> Unit,
    presentNotice: (VoxUiText) -> Unit,
    persistLocationUnavailableBehavior: (CapturePreset, CaptureLocationUnavailableBehavior) -> Unit,
    consumeAcceptedCapture: () -> Unit,
    consumeExternalDraft: () -> Unit,
    openHistory: () -> Unit,
    openSettings: () -> Unit,
    openPresets: () -> Unit,
    /** Phones only: Activity button in the header. Null when a navigation rail carries it. */
    openActivity: (() -> Unit)? = null,
    activityBadge: Int = 0,
    startRecording: () -> Unit,
    pauseRecording: () -> Unit,
    resumeRecording: () -> Unit,
    stopRecording: () -> Unit,
    cancelRecording: () -> Unit,
    /** The dock's confirmed Discard: cancel and delete the audio ([ConfirmedRecordingDiscard]). */
    discardRecording: () -> Unit = cancelRecording,
    dismissRecording: () -> Unit,
    processRecording: () -> Unit,
    cancelRecordingProcessing: () -> Unit,
    markRecordingAdded: () -> Unit,
    exportRecordingAudio: suspend (String) -> String?,
    frozenRecordingPreset: (String) -> CapturePreset?,
    setVoiceRecordingResult: (md.vox.android.capturedomain.VoiceRecordingResult) -> Unit = {},
    requestEditorFocus: Boolean = true,
    initialShowsVoiceCaptureDetails: Boolean = false,
    microphoneBlocked: Boolean = false,
    hasVaultAccess: Boolean = true,
    regrantVaultAccess: (String?) -> Unit = {},
    initialShowsAttachSheet: Boolean = false,
    initialShowsAllQuickActions: Boolean = false,
    resolveLocation: (suspend (Boolean) -> CurrentLocationResult)? = null,
    /** Live Notes: first write of the composer note (after the location preflight). */
    onStartLiveNote: (String, String?, CaptureLocationOutcome) -> Unit = onSubmit,
    /** New note: release the bound file and open a blank composer. */
    onNewNote: () -> Unit = {},
    onResolveConflict: (md.vox.android.ui.LiveNoteConflictChoice) -> Unit = {},
    onReopenReleased: () -> Unit = {},
    onDismissReleased: () -> Unit = {},
    /** Set when the bound file was opened from Files: the header shows Back instead of the preset. */
    onCloseOpenedFile: (() -> Unit)? = null,
    /** Live preview: content URI for an embed in the bound note (null when it can't be found). */
    resolveEmbed: suspend (String) -> String? = { null },
    /** Phones: Files button in the header (iOS captureHeaderActions). Null when a rail carries it. */
    openFiles: (() -> Unit)? = null,
    /** True while another screen (camera, picker, scanner, permission dialog) will report back here. */
    onAwaitsInput: (Boolean) -> Unit = {},
    /** True while the text of picked images is being read for the composer. */
    onReadsImageText: (Boolean) -> Unit = {},
) {
    val liveNote = state.liveNote
    var editorValue by rememberSaveable(stateSaver = TextFieldValue.Saver) {
        val initial = if (liveNote.isStarted) liveNote.localText else state.draft.text
        mutableStateOf(TextFieldValue(initial, TextRange(initial.length)))
    }
    var appliedEditorRevision by rememberSaveable { mutableStateOf(state.liveNoteEditor?.revision ?: 0L) }
    var liveHighlight by remember { mutableStateOf(liveNote.highlight) }
    var nextSubmissionIsLive by remember { mutableStateOf(false) }
    // Live Notes recording: how long the recording behind the newest entry was (for "JUST ADDED · 0:21").
    var justAddedRecordingMillis by rememberSaveable { mutableStateOf<Long?>(null) }
    var capturedURL by rememberSaveable { mutableStateOf(state.draft.url) }
    var showsLinkDialog by rememberSaveable { mutableStateOf(false) }
    var showsDueDateDialog by rememberSaveable { mutableStateOf(false) }
    var showsAttachSheet by rememberSaveable { mutableStateOf(initialShowsAttachSheet) }
    var attachClipboardKind by remember { mutableStateOf<CaptureClipboardKind?>(null) }
    var showsSketchDialog by rememberSaveable { mutableStateOf(false) }
    var showsVoiceCaptureDetails by rememberSaveable { mutableStateOf(initialShowsVoiceCaptureDetails) }
    // The composition owns the lookup coroutine. Recreation cancels it, so its
    // busy flag must reset rather than restore a job that no longer exists.
    var isResolvingPresetLocation by remember { mutableStateOf(false) }
    val locationState = viewModel<CaptureLocationViewModel>()
    var pendingLocationSubmission by locationState.pendingSubmission
    var locationDecision by locationState.decision
    fun locationPreflightPending() = isResolvingPresetLocation ||
        pendingLocationSubmission != null || locationDecision != null
    val sendingCapture = state.isSending || state.isProcessingScan || locationPreflightPending()
    val canChangeCaptureRoute = !sendingCapture && !state.isSavingConfiguration
    var pendingCameraPath by rememberSaveable { mutableStateOf<String?>(null) }
    var pendingJournalCameraPath by rememberSaveable { mutableStateOf<String?>(null) }
    val undoStack = viewModel<CaptureUndoViewModel>().entries
    val editor = remember { CaptureComposerTextEditor() }
    val focusRequester = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val coroutineScope = rememberCoroutineScope()
    val textRecognition = remember(context) { LocalTextRecognition(context) }
    val locationResolver = remember(context) { CurrentLocationResolver(context) }
    val clipboard = remember(context) { context.getSystemService(ClipboardManager::class.java) }
    fun attach(
        contentUri: String,
        displayName: String? = null,
        mediaType: String? = null,
        includeInMarkdown: Boolean = true,
    ) = addDraftAttachment(contentUri, displayName, mediaType, includeInMarkdown)
    val filePicker = rememberCaptureInputLauncher(ActivityResultContracts.OpenMultipleDocuments(), onAwaitsInput) { uris ->
        uris.forEach { uri -> attach(uri.toString(), mediaType = context.contentResolver.getType(uri)) }
    }

    fun rememberUndo(value: TextFieldValue) {
        if (undoStack.lastOrNull() == value) return
        if (undoStack.size >= 100) undoStack.removeAt(0)
        undoStack += value
    }

    // Live speech renders into the editor at the cursor as a replaceable span. It is
    // never persisted or put on the undo stack: the durable recording owns those words
    // until the final transcript commits in their place.
    val liveTranscript = viewModel<CaptureLiveTranscriptState>()
    fun persistableText(text: String) = liveTranscript.preview?.withoutLiveSpan(text) ?: text
    // Live Notes: a bound note's file follows the editor including the live words, so the
    // status pill reads Saving…/Saved while speaking. A discarded recording removes the
    // span from the editor, and the next save drops it from the file again.
    fun savedText(text: String) = if (state.liveNote.isBound) text else persistableText(text)

    fun commitEditorValue(next: TextFieldValue, registerUndo: Boolean = true) {
        // A bound note is the whole file, which may be longer than a single capture.
        if (next.text.length > (if (state.liveNote.isStarted) 2_000_000 else 65_536)) return
        if (registerUndo && next.text != editorValue.text) rememberUndo(editorValue.copy(text = persistableText(editorValue.text)))
        if (next.text != editorValue.text) {
            liveHighlight = shiftLiveNoteHighlight(liveHighlight, editorValue.text, next.text, minOf(editorValue.selection.start, next.selection.start))
        }
        editorValue = next
        onDraftChanged(savedText(next.text), capturedURL)
    }

    fun applyCommand(command: CaptureComposerCommand) {
        val result = editor.apply(
            command,
            editorValue.text,
            md.vox.android.capturedomain.CaptureTextSelection(editorValue.selection.start, editorValue.selection.end),
        )
        commitEditorValue(
            TextFieldValue(result.text, TextRange(result.selection.start, result.selection.end)),
            registerUndo = result.text != editorValue.text,
        )
        focusRequester.requestFocus()
        keyboardController?.show()
    }

    val photoPicker = rememberCaptureInputLauncher(ActivityResultContracts.PickMultipleVisualMedia(32), onAwaitsInput) { uris ->
        uris.forEach { uri -> attach(uri.toString(), mediaType = context.contentResolver.getType(uri)) }
    }
    val screenshotPicker = rememberCaptureInputLauncher(ActivityResultContracts.PickMultipleVisualMedia(32), onAwaitsInput) { uris ->
        val screenshots = uris.filter { isScreenshotUri(context, it) }
        screenshots.forEach { uri -> attach(uri.toString(), mediaType = context.contentResolver.getType(uri)) }
        val rejected = uris.size - screenshots.size
        if (rejected > 0) {
            presentNotice(if (screenshots.isEmpty()) {
                voxUiText("No screenshots were added. Choose images from a Screenshots album.")
            } else {
                voxUiText("%lld non-screenshot images were skipped.", rejected.toLong())
            })
        }
    }
    val cameraLauncher = rememberCaptureInputLauncher(ActivityResultContracts.TakePicture(), onAwaitsInput) { captured ->
        val file = pendingCameraPath?.let(::File)
        pendingCameraPath = null
        if (captured && file != null) {
            attach(captureImportUri(context, file).toString(), "Camera photo.jpg", "image/jpeg")
        } else {
            file?.delete()
        }
    }
    val documentScannerLauncher = rememberCaptureInputLauncher(ActivityResultContracts.StartIntentSenderForResult(), onAwaitsInput) { result ->
        if (result.resultCode != Activity.RESULT_OK) return@rememberCaptureInputLauncher
        val scan = GmsDocumentScanningResult.fromActivityResultIntent(result.data)
        val pageUris = scan?.pages.orEmpty().map { it.imageUri }
        if (pageUris.isEmpty()) {
            presentNotice(voxUiText("The scanner did not return any pages or a PDF."))
            return@rememberCaptureInputLauncher
        }
        importDocumentScan(pageUris)
    }
    LaunchedEffect(state.scannedText) {
        val recognized = state.scannedText ?: return@LaunchedEffect
        applyCommand(CaptureComposerCommand.ReplaceSelection(recognized))
        consumeScannedText()
    }
    val ocrPicker = rememberCaptureInputLauncher(ActivityResultContracts.PickMultipleVisualMedia(20), onAwaitsInput) { uris ->
        if (uris.isEmpty()) return@rememberCaptureInputLauncher
        uris.forEach { uri -> attach(uri.toString(), mediaType = context.contentResolver.getType(uri)) }
        onReadsImageText(true)
        coroutineScope.launch {
            val recognized = runCatching { textRecognition.recognize(uris) }.getOrDefault("")
            if (recognized.isBlank()) {
                presentNotice(voxUiText("The original images are attached, but no readable text was found."))
            } else {
                applyCommand(CaptureComposerCommand.ReplaceSelection(recognized))
            }
            onReadsImageText(false)
        }
    }

    // Journal page from the camera: keep the photo, then read its text into the draft.
    val journalCameraLauncher = rememberCaptureInputLauncher(ActivityResultContracts.TakePicture(), onAwaitsInput) { captured ->
        val file = pendingJournalCameraPath?.let(::File)
        pendingJournalCameraPath = null
        if (!captured || file == null) {
            file?.delete()
            return@rememberCaptureInputLauncher
        }
        val uri = captureImportUri(context, file)
        attach(uri.toString(), "Journal page.jpg", "image/jpeg")
        onReadsImageText(true)
        coroutineScope.launch {
            val recognized = runCatching { textRecognition.recognize(listOf(uri)) }.getOrDefault("")
            if (recognized.isBlank()) {
                presentNotice(voxUiText("The original images are attached, but no readable text was found."))
            } else {
                applyCommand(CaptureComposerCommand.ReplaceSelection(recognized))
            }
            onReadsImageText(false)
        }
    }

    fun requestCurrentLocation() {
        coroutineScope.launch {
            when (val result = locationResolver.resolve()) {
                is CurrentLocationResult.Available -> {
                    applyCommand(
                        CaptureComposerCommand.ReplaceSelection(
                            CaptureInsertionFormatter.googleMapsLink(result.latitude, result.longitude),
                        ),
                    )
                }
                CurrentLocationResult.PermissionDenied,
                CurrentLocationResult.Restricted,
                -> presentNotice(voxUiText("Location permission is required to add your current location."))
                CurrentLocationResult.ReducedAccuracy -> presentNotice(voxUiText("Precise location is required for this action."))
                CurrentLocationResult.Timeout -> presentNotice(voxUiText("Location timed out. Try again when location services have a fix."))
                CurrentLocationResult.Unavailable -> presentNotice(voxUiText("Current location is unavailable. Try again when location services have a fix."))
            }
        }
    }
    val locationPermissionLauncher = rememberCaptureInputLauncher(ActivityResultContracts.RequestMultiplePermissions(), onAwaitsInput) { grants ->
        if (grants.values.any { it }) requestCurrentLocation()
        else presentNotice(voxUiText("Location permission was not granted."))
    }

    fun deliverPending(pending: PendingLocationSubmission, outcome: CaptureLocationOutcome) {
        val originRecordingID = pending.originRecordingID
        if (originRecordingID == null && nextSubmissionIsLive) {
            nextSubmissionIsLive = false
            onStartLiveNote(pending.text, pending.url, outcome)
        } else if (originRecordingID == null) {
            onSubmit(pending.text, pending.url, outcome)
        } else {
            onSubmitRecording(
                pending.text,
                pending.url,
                originRecordingID,
                pending.audioContentUri,
                pending.audioDisplayName,
                pending.frozenPreset,
                outcome,
            )
        }
    }

    fun submitWithUnavailableLocation(
        pending: PendingLocationSubmission,
        reason: CaptureLocationUnavailableReason,
        attemptedAtEpochMillis: Long = System.currentTimeMillis(),
    ) {
        isResolvingPresetLocation = false
        val labelObservation = if (pending.requiresLabels && pending.labelLookupClass != CaptureLocationLabelLookupClass.NONE) {
            CaptureLocationLabelObservation(
                requested = true,
                lookupClass = pending.labelLookupClass,
                consentVersion = pending.labelConsentVersion,
                outcome = CaptureLocationLabelOutcome.UNAVAILABLE,
            )
        } else {
            CaptureLocationLabelObservation.NOT_REQUESTED
        }
        val outcome = CaptureLocationOutcome.Unavailable(reason, attemptedAtEpochMillis, labelObservation)
        when (pending.policy) {
            CaptureLocationUnavailableBehavior.SEND_WITHOUT_LOCATION -> deliverPending(pending, outcome)
            CaptureLocationUnavailableBehavior.ASK -> locationDecision = PendingLocationDecision(pending, outcome)
            CaptureLocationUnavailableBehavior.CANCEL -> presentNotice(voxUiText("Capture cancelled because location was unavailable. Your draft is preserved."))
        }
    }

    fun resolvePresetLocation(pending: PendingLocationSubmission) {
        if (isResolvingPresetLocation) return
        // Admission must precede dispatch: another tap can arrive before a new frame.
        isResolvingPresetLocation = true
        coroutineScope.launch {
            when (val result = resolveLocation?.invoke(pending.precision == CaptureLocationPrecision.EXACT)
                ?: locationResolver.resolve(exactRequired = pending.precision == CaptureLocationPrecision.EXACT)) {
                is CurrentLocationResult.Available -> {
                    val city = pending.precision == CaptureLocationPrecision.CITY
                    val latitude = if (city) (result.latitude * 100.0).roundToLong() / 100.0 else result.latitude
                    val longitude = if (city) (result.longitude * 100.0).roundToLong() / 100.0 else result.longitude
                    val accuracyMillimeters = result.accuracyMeters
                        .takeIf { it.isFinite() && it >= 0f }
                        ?.let { (it.toDouble() * 1_000.0).roundToLong() }
                    val frozenLabel = when (pending.labelLookupClass) {
                        CaptureLocationLabelLookupClass.SYSTEM_MAY_USE_NETWORK -> if (
                            pending.requiresLabels &&
                            pending.labelConsentVersion == CURRENT_LOCATION_LABEL_CONSENT_VERSION
                        ) {
                            locationResolver.resolveLabel(latitude, longitude)?.let { label ->
                                CaptureLocationLabel(
                                    place = label.place.takeUnless { city },
                                    city = label.city,
                                    region = label.region,
                                    country = label.country,
                                ).takeUnless(CaptureLocationLabel::isEmpty)
                            }
                        } else null
                        // No vetted offline database ships in this build. Preserve the
                        // frozen class as unavailable without switching to the system geocoder.
                        CaptureLocationLabelLookupClass.OFFLINE,
                        CaptureLocationLabelLookupClass.NONE,
                        -> null
                    }
                    val labelWasRequested = pending.requiresLabels &&
                        pending.labelLookupClass != CaptureLocationLabelLookupClass.NONE
                    val labelObservation = if (labelWasRequested) {
                        CaptureLocationLabelObservation(
                            requested = true,
                            lookupClass = pending.labelLookupClass,
                            consentVersion = pending.labelConsentVersion,
                            outcome = if (frozenLabel == null) {
                                CaptureLocationLabelOutcome.UNAVAILABLE
                            } else {
                                CaptureLocationLabelOutcome.FROZEN
                            },
                        )
                    } else {
                        CaptureLocationLabelObservation.NOT_REQUESTED
                    }
                    isResolvingPresetLocation = false
                    deliverPending(
                        pending,
                        CaptureLocationOutcome.Available(
                            CaptureLocationSnapshot(
                                latitudeE6 = (latitude * 1_000_000.0).roundToLong(),
                                longitudeE6 = (longitude * 1_000_000.0).roundToLong(),
                                accuracyMillimeters = accuracyMillimeters,
                                capturedAtEpochMillis = System.currentTimeMillis(),
                                precision = pending.precision,
                                source = "app",
                                label = frozenLabel,
                            ),
                            labelObservation,
                        ),
                    )
                }
                CurrentLocationResult.PermissionDenied -> submitWithUnavailableLocation(
                    pending,
                    CaptureLocationUnavailableReason.PERMISSION_DENIED,
                )
                CurrentLocationResult.Restricted -> submitWithUnavailableLocation(
                    pending,
                    CaptureLocationUnavailableReason.RESTRICTED,
                )
                CurrentLocationResult.ReducedAccuracy -> submitWithUnavailableLocation(
                    pending,
                    CaptureLocationUnavailableReason.REDUCED_ACCURACY,
                )
                CurrentLocationResult.Timeout -> submitWithUnavailableLocation(
                    pending,
                    CaptureLocationUnavailableReason.TIMEOUT,
                )
                CurrentLocationResult.Unavailable -> submitWithUnavailableLocation(
                    pending,
                    CaptureLocationUnavailableReason.UNAVAILABLE,
                )
            }
        }
    }
    val presetLocationPermissionLauncher = rememberCaptureInputLauncher(ActivityResultContracts.RequestMultiplePermissions(), onAwaitsInput) { grants ->
        val pending = pendingLocationSubmission ?: return@rememberCaptureInputLauncher
        pendingLocationSubmission = null
        if (grants.values.any { it }) {
            resolvePresetLocation(pending)
        } else {
            submitWithUnavailableLocation(pending, CaptureLocationUnavailableReason.PERMISSION_DENIED)
        }
    }

    fun submitCapture(
        text: String,
        url: String?,
        originRecordingID: String? = null,
        audioContentUri: String? = null,
        audioDisplayName: String? = null,
        frozenPreset: CapturePreset? = null,
        live: Boolean = false,
    ) {
        if (state.isSending || state.isProcessingScan || locationPreflightPending()) return
        nextSubmissionIsLive = live && originRecordingID == null
        val policy = (frozenPreset ?: state.presetCollection?.activePreset)?.locationPolicy
        if (policy?.isEnabled != true) {
            deliverPending(
                PendingLocationSubmission(
                    text,
                    url,
                    CaptureLocationPrecision.EXACT,
                    CaptureLocationUnavailableBehavior.SEND_WITHOUT_LOCATION,
                    false,
                    CaptureLocationLabelLookupClass.NONE,
                    null,
                    originRecordingID,
                    audioContentUri,
                    audioDisplayName,
                    frozenPreset,
                ),
                CaptureLocationOutcome.NotRequested,
            )
            return
        }
        val pending = PendingLocationSubmission(
            text,
            url,
            policy.precision,
            policy.unavailableBehavior,
            policy.requiresLabels,
            policy.labelLookupClass,
            policy.labelConsentVersion,
            originRecordingID,
            audioContentUri,
            audioDisplayName,
            frozenPreset,
        )
        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fine || coarse) {
            resolvePresetLocation(pending)
        } else {
            pendingLocationSubmission = pending
            presetLocationPermissionLauncher.launch(
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
            )
        }
    }

    fun startCameraCapture() {
        val file = runCatching {
            createCaptureImportFile(context, "${UUID.randomUUID().toString().lowercase(Locale.ROOT)}-camera.jpg")
        }.getOrElse {
            presentNotice(voxUiText("A camera file could not be prepared."))
            return
        }
        pendingCameraPath = file.absolutePath
        cameraLauncher.launch(captureImportUri(context, file))
    }

    fun startJournalCameraCapture() {
        val file = runCatching {
            createCaptureImportFile(context, "${UUID.randomUUID().toString().lowercase(Locale.ROOT)}-journal.jpg")
        }.getOrElse {
            presentNotice(voxUiText("A camera file could not be prepared."))
            return
        }
        pendingJournalCameraPath = file.absolutePath
        journalCameraLauncher.launch(captureImportUri(context, file))
    }

    /** Attach sheet clipboard card: a copied image is attached, a copied web link becomes the capture link. */
    fun pasteFromClipboard() {
        val item = clipboard?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0) ?: return
        val uri = item.uri
        if (uri != null && uri.scheme == "content") {
            attach(uri.toString(), mediaType = context.contentResolver.getType(uri))
            return
        }
        val text = item.coerceToText(context)?.toString()?.trim().orEmpty()
        if (text.isEmpty()) return
        val link = CaptureWebLink.normalize(text)
        if (link != null) {
            capturedURL = link
            onDraftChanged(persistableText(editorValue.text), link)
        } else {
            applyCommand(CaptureComposerCommand.ReplaceSelection(text))
        }
    }

    fun startDocumentScan() {
        val host = activity
        if (host == null) {
            presentNotice(voxUiText("Document scanning is unavailable in this window."))
            return
        }
        val options = GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setPageLimit(20)
            .setResultFormats(RESULT_FORMAT_JPEG)
            .setScannerMode(SCANNER_MODE_FULL)
            .build()
        val unavailable = voxUiText("The on-device document scanner is unavailable. You can still attach a PDF from Files.")
        val request = documentScannerRequestOrNull { GmsDocumentScanning.getClient(options).getStartScanIntent(host) }
        if (request == null) {
            presentNotice(unavailable)
            return
        }
        request
            .addOnSuccessListener { sender ->
                documentScannerLauncher.launch(IntentSenderRequest.Builder(sender).build())
            }
            .addOnFailureListener { presentNotice(unavailable) }
    }

    fun addCurrentLocation() {
        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fine || coarse) requestCurrentLocation()
        else locationPermissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
    }

    // The composer takes focus once when Capture first opens and again when a recording
    // ends. Coming back from Activity, Library, Settings or Routes keeps the keyboard down
    // so the header's Activity and Settings stay visible (Signal Capture board).
    var initialEditorFocusDone by rememberSaveable { mutableStateOf(false) }
    var wasRecording by remember { mutableStateOf(recordingStatus.isActive) }
    // The launch What's New sheet holds the initial focus until it is dismissed (iOS parity).
    val defersFocusForReleaseNotes = LocalDefersCaptureFocusForReleaseNotes.current
    LaunchedEffect(requestEditorFocus, recordingStatus.isActive, defersFocusForReleaseNotes) {
        val recordingJustEnded = wasRecording && !recordingStatus.isActive
        wasRecording = recordingStatus.isActive
        if (recordingStatus.isActive) {
            focusManager.clearFocus()
            keyboardController?.hide()
        } else if (defersFocusForReleaseNotes) {
            // Hold the focus while the sheet is up and hand it back once it is dismissed.
            focusManager.clearFocus()
            keyboardController?.hide()
            initialEditorFocusDone = false
        } else if (requestEditorFocus && (!initialEditorFocusDone || recordingJustEnded)) {
            initialEditorFocusDone = true
            delay(180)
            focusRequester.requestFocus()
            keyboardController?.show()
        }
    }
    LaunchedEffect(state.acceptedRequestID) {
        if (state.acceptedRequestID != null) {
            editorValue = TextFieldValue("")
            capturedURL = null
            undoStack.clear()
            consumeAcceptedCapture()
        }
    }
    // Live Notes: the view model replaced the text (bound, reloaded, New note, opened a file).
    LaunchedEffect(state.liveNoteEditor?.revision) {
        val update = state.liveNoteEditor ?: return@LaunchedEffect
        if (update.revision == appliedEditorRevision) return@LaunchedEffect
        appliedEditorRevision = update.revision
        val range = update.entryRange
        val reloadedFrom = update.reloadedFrom
        editorValue = if (range == null && update.caret == null && reloadedFrom != null && reloadedFrom == editorValue.text) {
            // Reloaded from disk: keep the selection beside the same words.
            val (start, end) = LiveNoteTextReplacement.mapSelection(
                reloadedFrom, update.text, editorValue.selection.min, editorValue.selection.max,
            )
            TextFieldValue(update.text, TextRange(start.coerceIn(0, update.text.length), end.coerceIn(0, update.text.length)))
        } else {
            val cursor = range?.end ?: update.caret ?: editorValue.selection.end.coerceAtMost(update.text.length)
            TextFieldValue(update.text, TextRange(cursor.coerceIn(0, update.text.length)))
        }
        liveHighlight = range.takeIf { state.liveNote.binding?.isAppendTarget == true }
        // Undo must never step back across a whole-file replacement (it would write the old text over the file).
        undoStack.clear()
        if (update.text.isEmpty()) capturedURL = null
    }
    // Generate = save: the first words are written to the preset's file after a short idle.
    LaunchedEffect(editorValue.text, liveNote.isStarted, liveNote.isWriting, state.isSending, state.isProcessingScan) {
        if (liveNote.isStarted || liveNote.isWriting || state.isSending || state.isProcessingScan) return@LaunchedEffect
        if (editorValue.text.isBlank()) return@LaunchedEffect
        delay(md.vox.android.ui.CaptureViewModel.LIVE_SAVE_DEBOUNCE_MILLIS)
        submitCapture(editorValue.text, capturedURL, live = true)
    }
    val latestEditorText by rememberUpdatedState(editorValue.text)
    val latestURL by rememberUpdatedState(capturedURL)
    val latestLive by rememberUpdatedState(liveNote)
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            // Going to the background writes the first words now instead of after the idle delay.
            if (event == androidx.lifecycle.Lifecycle.Event.ON_STOP && !latestLive.isStarted && !latestLive.isWriting &&
                latestEditorText.isNotBlank() && (state.presetCollection?.activePreset?.locationPolicy?.isEnabled != true)
            ) {
                submitCapture(latestEditorText, latestURL, live = true)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    var showsShareSheet by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.pendingExternalDraftID) {
        if (state.pendingExternalDraftID != null) {
            editorValue = TextFieldValue(state.draft.text, TextRange(state.draft.text.length))
            capturedURL = state.draft.url
            undoStack.clear()
            if (state.draft.captureSource == "share") showsShareSheet = true
            consumeExternalDraft()
        }
    }

    if (showsShareSheet) {
        ShareCaptureSheet(
            sharedText = editorValue.text,
            sharedURL = capturedURL,
            attachmentCount = state.draft.attachments.size,
            presets = state.presetCollection?.presets.orEmpty(),
            activePresetID = state.presetCollection?.activePreset?.id,
            isSending = sendingCapture,
            selectPreset = onSelectPreset,
            send = { note ->
                val combined = listOf(editorValue.text.trim(), note).filter(String::isNotBlank).joinToString("\n\n")
                showsShareSheet = false
                submitCapture(combined, capturedURL)
            },
            dismiss = { showsShareSheet = false },
        )
    }

    if (showsLinkDialog) {
        LinkDialog(
            initialValue = capturedURL.orEmpty(),
            onDismiss = {
                showsLinkDialog = false
                focusRequester.requestFocus()
            },
            onSave = {
                capturedURL = it
                onDraftChanged(persistableText(editorValue.text), it)
                showsLinkDialog = false
                focusRequester.requestFocus()
            },
        )
    }
    if (showsDueDateDialog) {
        DueDateDialog(
            onDismiss = { showsDueDateDialog = false },
            onInsert = { value ->
                applyCommand(CaptureComposerCommand.ReplaceSelection(value))
                showsDueDateDialog = false
            },
        )
    }
    if (showsAttachSheet) {
        DisposableEffect(clipboard) {
            attachClipboardKind = detectCaptureClipboardKind(clipboard)
            val listener = ClipboardManager.OnPrimaryClipChangedListener {
                attachClipboardKind = detectCaptureClipboardKind(clipboard)
            }
            clipboard?.addPrimaryClipChangedListener(listener)
            onDispose { clipboard?.removePrimaryClipChangedListener(listener) }
        }
        val sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true)
        // Tools launch after the sheet has hidden so the next activity never races it.
        fun closeThen(action: () -> Unit) {
            coroutineScope.launch {
                runCatching { sheetState.hide() }
                showsAttachSheet = false
                action()
            }
        }
        CaptureAttachSheet(
            destinationLine = captureDestinationLine(
                state.draft.frozenPreset ?: state.presetCollection?.activePreset,
                state.draft.routeOverride,
            ),
            clipboard = attachClipboardKind,
            isBusy = sendingCapture,
            onDismiss = { showsAttachSheet = false },
            paste = { closeThen(::pasteFromClipboard) },
            choosePhotos = {
                closeThen {
                    photoPicker.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }
            },
            scanDocument = { closeThen(::startDocumentScan) },
            captureJournalPages = { closeThen(::startJournalCameraCapture) },
            chooseJournalPhotos = {
                closeThen {
                    ocrPicker.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }
            },
            choose = { tool ->
                closeThen {
                    when (tool) {
                        CaptureAttachTool.CAMERA -> startCameraCapture()
                        CaptureAttachTool.FILE -> filePicker.launch(arrayOf("*/*"))
                        CaptureAttachTool.SKETCH -> showsSketchDialog = true
                        CaptureAttachTool.LINK -> showsLinkDialog = true
                        CaptureAttachTool.LOCATION -> addCurrentLocation()
                        CaptureAttachTool.SCREENSHOT -> screenshotPicker.launch(
                            androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
                        )
                    }
                }
            },
            sheetState = sheetState,
        )
    }
    if (showsSketchDialog) {
        SketchDialog(
            onDismiss = { showsSketchDialog = false },
            onSave = { assets ->
                assets.forEach { asset ->
                    attach(asset.uri.toString(), asset.displayName, asset.mediaType, asset.includeInMarkdown)
                }
                showsSketchDialog = false
            },
            onFailure = {
                showsSketchDialog = false
                presentNotice(voxUiText("The sketch could not be saved."))
            },
        )
    }
    if (locationDecision != null) {
        val decision = requireNotNull(locationDecision)
        LocationUnavailableDialog(
            reason = decision.outcome.reason,
            canPersistPreference = (decision.submission.frozenPreset ?: state.presetCollection?.activePreset) != null,
            retry = {
                locationDecision = null
                resolvePresetLocation(decision.submission)
            },
            sendWithoutLocation = {
                locationDecision = null
                deliverPending(decision.submission, decision.outcome)
            },
            alwaysSendWithoutLocation = {
                locationDecision = null
                (decision.submission.frozenPreset ?: state.presetCollection?.activePreset)?.let { preset ->
                    persistLocationUnavailableBehavior(preset, CaptureLocationUnavailableBehavior.SEND_WITHOUT_LOCATION)
                }
                deliverPending(decision.submission, decision.outcome)
            },
            cancel = { locationDecision = null },
        )
    }

    /** The draft with [transcript] in place of the live span, or at the recording's cursor. */
    fun committingRecordingTranscript(transcript: String): TextFieldValue {
        val before = persistableText(editorValue.text)
        val (text, caret) = liveTranscript.commit(transcript, editorValue.text)
        rememberUndo(TextFieldValue(before, editorValue.selection))
        return TextFieldValue(text, TextRange(caret))
    }

    fun addRecordingTranscriptToDraft(transcript: String) {
        if (!state.liveNote.isStarted) justAddedRecordingMillis = recordingTranscription?.durationMillis?.takeIf { it > 0 }
        commitEditorValue(committingRecordingTranscript(transcript), registerUndo = false)
        markRecordingAdded()
        presentNotice(voxUiText("Transcript added to the current draft."))
    }

    fun discardLiveTranscript() {
        val restored = liveTranscript.cancel(editorValue.text) ?: return
        val caret = editorValue.selection.end.coerceAtMost(restored.length)
        commitEditorValue(TextFieldValue(restored, TextRange(caret)), registerUndo = false)
    }

    fun startRecordingAtCursor() {
        liveTranscript.begin(editorValue.selection.end)
        startRecording()
    }

    // Speak's record-new-note segment: close the note like New, then start
    // recording once the blank note's text has replaced the old one in the editor.
    var recordsIntoNewNoteAfterRevision by remember { mutableStateOf<Long?>(null) }
    fun recordIntoNewNote() {
        if (recordingStatus.isActive || recordsIntoNewNoteAfterRevision != null) return
        recordsIntoNewNoteAfterRevision = appliedEditorRevision
        onNewNote()
    }
    LaunchedEffect(recordsIntoNewNoteAfterRevision, appliedEditorRevision, liveNote.isStarted, liveNote.isWriting, recordingStatus.isActive) {
        val requestedAt = recordsIntoNewNoteAfterRevision ?: return@LaunchedEffect
        if (recordingStatus.isActive) {
            recordsIntoNewNoteAfterRevision = null
            return@LaunchedEffect
        }
        if (appliedEditorRevision == requestedAt || liveNote.isStarted || liveNote.isWriting || editorValue.text.isNotEmpty()) return@LaunchedEffect
        recordsIntoNewNoteAfterRevision = null
        startRecordingAtCursor()
    }
    // A release that never reaches a blank note must not start a recording later.
    LaunchedEffect(recordsIntoNewNoteAfterRevision) {
        if (recordsIntoNewNoteAfterRevision == null) return@LaunchedEffect
        delay(5_000)
        recordsIntoNewNoteAfterRevision = null
    }

    fun insertRecordingLine(line: String) {
        val (text, caret) = liveTranscript.insertLine(line, editorValue.text)
        val selection = if (caret != null) TextRange(caret) else editorValue.selection
        commitEditorValue(TextFieldValue(text, selection), registerUndo = false)
    }

    // A recording started elsewhere (widget, notification, watch) while a Live Note is open:
    // the note is the whole file, so its words go to the caret, not after the file's end.
    LaunchedEffect(recordingStatus.isActive) {
        if (recordingStatus.isActive && state.liveNote.isBound && !liveTranscript.hasInsertionPoint) {
            liveTranscript.begin(editorValue.selection.end)
        }
    }
    // Stream on-device live speech into the editor at the cursor.
    LaunchedEffect(liveSpeech?.sessionID, liveSpeech?.committedText, liveSpeech?.partialText, recordingStatus.sessionID) {
        val speech = liveSpeech ?: return@LaunchedEffect
        val sessionID = speech.sessionID ?: return@LaunchedEffect
        if (sessionID != recordingStatus.sessionID) return@LaunchedEffect
        val rendered = liveTranscript.render(sessionID, speech.committedText, speech.partialText, editorValue.text)
            ?: return@LaunchedEffect
        val (text, caret, spanStart) = rendered
        if (text == editorValue.text) return@LaunchedEffect
        // Keep a writer's own caret when it sits before the words; otherwise follow them.
        val selection = if (editorValue.selection.end <= spanStart) editorValue.selection else TextRange(caret)
        commitEditorValue(TextFieldValue(text, selection), registerUndo = false)
    }
    // A discarded or failed recording takes its live words with it; a retry inserts the
    // final transcript at the same cursor.
    LaunchedEffect(recordingTranscription?.phase, recordingStatus.phase) {
        val ended = recordingTranscription?.phase in setOf(
            RecordingTranscriptionPhase.DISCARDED,
            RecordingTranscriptionPhase.FAILED,
        ) || (recordingStatus.phase in setOf(RecordingPhase.IDLE, RecordingPhase.DISCARDED, RecordingPhase.FAILED) &&
            recordingTranscription == null)
        if (ended) discardLiveTranscript()
    }

    fun sendRecordingWithPreset(transcript: String) {
        // A live note is already the file: the transcript belongs in it, not in a second capture.
        if (state.liveNote.isStarted) {
            addRecordingTranscriptToDraft(transcript)
            return
        }
        coroutineScope.launch {
            val sessionID = recordingStatus.sessionID
            if (sessionID == null) {
                presentNotice(voxUiText("The recording is no longer available."))
                return@launch
            }
            val preset = (frozenRecordingPreset(sessionID) ?: state.presetCollection?.activePreset)
                ?.let { if (recordingTranscription?.audioOnly == true) it.forAudioOnlyDelivery() else it }
            val retainsAudio = preset?.audioSaveMode != null && preset.audioSaveMode != CaptureAudioSaveMode.OFF
            val audioUri = if (retainsAudio) exportRecordingAudio(sessionID) else null
            if (retainsAudio && audioUri == null) {
                presentNotice(voxUiText("The audio could not be prepared. The original recording is still safe."))
                return@launch
            }
            val combined = committingRecordingTranscript(transcript)
            commitEditorValue(combined, registerUndo = false)
            submitCapture(
                combined.text,
                capturedURL,
                originRecordingID = sessionID,
                audioContentUri = audioUri,
                audioDisplayName = recordingAudioDisplayName(sessionID, audioUri),
                frozenPreset = preset,
            )
        }
    }

    RecordingTranscriptCompletionEffect(
        transcription = recordingTranscription,
        confirmsVoiceNotesBeforeAdding = state.captureBar.confirmsVoiceNotesBeforeAdding,
        addToDraft = ::addRecordingTranscriptToDraft,
        voiceRecordingResult = state.captureBar.voiceRecordingResult,
        sendWithPreset = ::sendRecordingWithPreset,
        markRecordingAdded = markRecordingAdded,
    )
    LaunchedEffect(
        recordingStatus.phase,
        recordingTranscription?.phase,
        recordingTranscription?.addedToDraft,
        state.captureBar.confirmsVoiceNotesBeforeAdding,
    ) {
        val needsAttention = recordingStatus.phase in setOf(RecordingPhase.INTERRUPTED, RecordingPhase.FAILED) ||
            recordingTranscription?.phase == RecordingTranscriptionPhase.FAILED ||
            (state.captureBar.confirmsVoiceNotesBeforeAdding &&
                recordingTranscription?.phase == RecordingTranscriptionPhase.COMPLETED &&
                !recordingTranscription.addedToDraft)
        if (needsAttention) showsVoiceCaptureDetails = true
    }

    LaunchedEffect(liveNote.highlight == null && liveHighlight == null) {
        if (liveHighlight == null) justAddedRecordingMillis = null
    }
    val captureTextDescription = voxString("Capture Text")
    // An empty composer is just the caret; only microphone-off guidance earns copy.
    val composerPlaceholder = if (microphoneBlocked) {
        voxString("Type, paste or attach — or turn on the microphone to speak.")
    } else {
        null
    }
    val activePreset = state.draft.frozenPreset ?: state.presetCollection?.activePreset
    val routeDestination = activePreset?.destination ?: state.destination
    val vaultUnreachable = state.destination != null && captureVaultIsUnreachable(state.history, hasVaultAccess)
    val waitingCount = captureWaitingCount(state.history)
    val c = Signal.colors
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize()) {
    val compactHeight = maxWidth >= 600.dp && maxHeight < 480.dp
    // Phones record in place: Speak turns the footer into the recording dock and the
    // words stream into the editor. Larger windows keep the full-screen recording.
    val usesInlineRecordingDock = maxWidth < 600.dp || compactHeight
    val coversComposer = recordingStatus.isActive && !usesInlineRecordingDock
    val editorScroll = rememberScrollState()
    // Phones: the header floats over the note, which scrolls up beneath it and has the
    // header step aside while the writer scrolls (iOS QuickCaptureFloatingChrome). Banners
    // and the entry-template row sit above the editor, so those states keep the fixed header.
    val floatsHeader = maxWidth < 600.dp && !compactHeight && liveNote.conflict == null &&
        !liveNote.isUnreachable && !vaultUnreachable && state.entryTemplates.isEmpty()
    val noteTouch = remember { CaptureNoteTouch() }
    val floatingHeader = rememberCaptureFloatingHeaderState(editorScroll, noteTouch, enabled = floatsHeader)
    val statusBarTop = with(androidx.compose.ui.platform.LocalDensity.current) {
        androidx.compose.foundation.layout.WindowInsets.statusBars.getTop(this).toDp()
    }
    val layoutDirection = androidx.compose.ui.platform.LocalLayoutDirection.current
    // Phone route rail (Settings > Capture Bar > Route Rail): tiles on one edge above Speak.
    val railPlacement = CaptureRouteRail.placement()
    val railRoutes = captureRoutePills(state.presetCollection?.activePreset, routePresets)
    val isPhoneWindow = maxWidth < 600.dp && !compactHeight
    // Thumb layout (iOS #239…#403): routes and actions in one column on the Route Rail
    // edge, Speak round in the bottom corner, no header. Replaces the classic route rail.
    val thumb = usesThumbLayout(CaptureThumbLayout.enabled(), isPhone = isPhoneWindow)
    val thumbSide = railPlacement.thumbSide
    val buttonLabels = CaptureButtonLabels.settings()
    val railShown = !thumb && showsRouteRail(railPlacement, isPhone = isPhoneWindow, routeCount = railRoutes.size)
    val composerHasContent = liveNote.isStarted || editorValue.text.isNotBlank() || capturedURL != null || state.draft.attachments.isNotEmpty()
    val hideKeyboard: () -> Unit = {
        focusManager.clearFocus()
        keyboardController?.hide()
    }
    val liveBreadcrumb = liveNoteBreadcrumb(
        routeDestination?.displayName,
        liveNote.relativePath ?: LiveNotePlan.plannedPath(activePreset, state.draft.routeOverride),
        activePreset?.takeIf { !liveNote.isBound && it.placement == CapturePlacementKind.BENEATH_HEADING && it.headingTitle.isNotBlank() && state.draft.routeOverride == null }
            ?.let { "#".repeat(it.headingLevel.coerceIn(1, 6)) + " " + it.headingTitle },
    )
    val liveStatus = when {
        liveNote.isStarted -> liveNote.status
        editorValue.text.isNotBlank() -> liveNote.copy(localText = editorValue.text).status
        else -> LiveNoteStatus.BLANK
    }
    // Thumb layout: the screen is the note, so the path line only comes back when it says
    // something the screen doesn't (iOS `thumbShowsPathLine`, #403).
    val thumbPathLine: (@Composable () -> Unit)? = if (
        thumb &&
        thumbShowsPathLine(liveStatus, isAppending = liveNote.binding?.isAppendTarget == true)
    ) {
        { LiveNoteCrumb(breadcrumb = liveBreadcrumb, status = liveStatus, onPathClick = null) }
    } else null
    Scaffold(
        // While the full-screen live recording covers the composer, the covered
        // composer (and its inline recording card) must not be read, announced or
        // targeted by TalkBack and Switch Access a second time.
        modifier = if (coversComposer) Modifier.clearAndSetSemantics {} else Modifier,
        containerColor = c.bg,
        topBar = {
            CaptureFloatingHeader(floatingHeader) {
            CaptureTopControls(
                liveBreadcrumb = liveBreadcrumb,
                liveStatus = liveStatus,
                liveRouteEditable = !liveNote.isStarted && !liveNote.isWriting,
                onBack = onCloseOpenedFile,
                compactHeight = compactHeight,
                preset = state.presetCollection?.activePreset,
                destination = routeDestination,
                route = state.draft.routeOverride,
                onRouteChanged = { if (!state.isSending && !locationPreflightPending()) onRouteChanged(it) },
                canChangeRoute = canChangeCaptureRoute && !recordingStatus.isActive,
                routePresets = routePresets,
                selectPreset = { if (!state.isSending && !locationPreflightPending()) onSelectPreset(it) },
                openPresets = openPresets,
                openHistory = openHistory,
                openSettings = openSettings,
                openActivity = openActivity,
                openFiles = openFiles,
                activityBadge = activityBadge,
                routeRailShown = railShown,
                hideKeyboard = hideKeyboard,
                thumbLayout = thumb,
            )
            }
        },
        bottomBar = {
            CaptureBottomControls(
                compactHeight = compactHeight,
                // The route being typed into shows its own quick actions when it has them.
                captureBar = state.captureBar.forRoute(activePreset?.id),
                hasContent = composerHasContent,
                isSending = (sendingCapture && !liveNote.isStarted) || state.isProcessingScan,
                isProcessingScan = state.isProcessingScan,
                onSubmit = onNewNote,
                newNoteLabel = voxString(if (liveNote.binding?.isAppendTarget == true && onCloseOpenedFile == null) "Done" else "New"),
                recordIntoNewNote = ::recordIntoNewNote,
                toggleKeyboard = {
                    focusManager.clearFocus()
                    keyboardController?.hide()
                },
                addLink = { showsLinkDialog = true },
                addMedia = {
                    focusManager.clearFocus()
                    keyboardController?.hide()
                    showsAttachSheet = true
                },
                microphoneBlocked = microphoneBlocked,
                openMicrophoneSettings = { openAppDetailsSettings(context) },
                waitingLine = if (vaultUnreachable && waitingCount > 0) captureWaitingLine(waitingCount) else null,
                initialShowsAllQuickActions = initialShowsAllQuickActions,
                addFiles = { filePicker.launch(arrayOf("*/*")) },
                scanDocument = ::startDocumentScan,
                extractText = {
                    ocrPicker.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                },
                addSketch = { showsSketchDialog = true },
                addCurrentLocation = ::addCurrentLocation,
                canUndo = undoStack.isNotEmpty(),
                undo = {
                    val previous = undoStack.removeLastOrNull()
                    if (previous != null) commitEditorValue(previous, registerUndo = false)
                    focusRequester.requestFocus()
                },
                editorCommand = ::applyCommand,
                paste = {
                    clipboard?.primaryClip?.takeIf { it.itemCount > 0 }
                        ?.getItemAt(0)?.coerceToText(context)?.toString()?.takeIf(String::isNotEmpty)?.let {
                        applyCommand(CaptureComposerCommand.ReplaceSelection(it))
                    }
                },
                showDueDate = { showsDueDateDialog = true },
                recordingStatus = recordingStatus,
                recordingTranscription = recordingTranscription,
                liveSpeech = liveSpeech,
                showsVoiceCaptureDetails = showsVoiceCaptureDetails,
                toggleVoiceCaptureDetails = { showsVoiceCaptureDetails = !showsVoiceCaptureDetails },
                dismissVoiceCaptureDetails = { showsVoiceCaptureDetails = false },
                startRecording = ::startRecordingAtCursor,
                pauseRecording = pauseRecording,
                resumeRecording = resumeRecording,
                stopRecording = stopRecording,
                cancelRecording = cancelRecording,
                discardRecording = discardRecording,
                dismissRecording = dismissRecording,
                processRecording = processRecording,
                cancelRecordingProcessing = cancelRecordingProcessing,
                addRecordingToDraft = ::addRecordingTranscriptToDraft,
                sendRecordingWithPreset = ::sendRecordingWithPreset,
                usesInlineRecordingDock = usesInlineRecordingDock,
                recordingResult = state.captureBar.voiceRecordingResult,
                setRecordingResult = setVoiceRecordingResult,
                markRecordingMoment = { insertRecordingLine("⏱ ${formatRecordingElapsed(recordingStatus.elapsedMillis)} ") },
                addRecordingTask = { insertRecordingLine("- [ ] ") },
                thumbPathLine = thumbPathLine,
                thumb = if (thumb) CaptureThumbBar(railIsLeft = thumbSide.isLeft, labels = buttonLabels) else null,
            )
        },
    ) { padding ->
        // Floating: the note runs up to the status bar and makes room for the header
        // inside its own scroll, so text scrolls beneath it.
        val headerInset = if (floatsHeader) (padding.calculateTopPadding() - statusBarTop).coerceAtLeast(0.dp) else 0.dp
        val workspacePadding = if (floatsHeader) {
            PaddingValues(
                start = padding.calculateStartPadding(layoutDirection),
                top = statusBarTop,
                end = padding.calculateEndPadding(layoutDirection),
                bottom = padding.calculateBottomPadding(),
            )
        } else padding
        CaptureWorkspace(
            text = editorValue.text,
            preset = activePreset,
            destination = routeDestination,
            route = state.draft.routeOverride,
            attachmentCount = state.draft.attachments.size,
            modifier = Modifier.fillMaxSize().padding(workspacePadding),
        ) {
        Box(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                // The rail's side keeps a gutter so text, banners and chips never sit under it.
                .absolutePadding(
                    left = when {
                        thumb && thumbSide.isLeft -> ThumbRailGutter
                        railShown && railPlacement == CaptureRouteRailPlacement.LEFT -> RouteRailGutter
                        else -> SignalMetrics.PageGutter
                    },
                    right = when {
                        thumb && !thumbSide.isLeft -> ThumbRailGutter
                        railShown && railPlacement == CaptureRouteRailPlacement.RIGHT -> RouteRailGutter
                        else -> SignalMetrics.PageGutter
                    },
                )
                .padding(top = 4.dp, bottom = 8.dp),
        ) {
            val conflict = liveNote.conflict
            if (conflict != null) {
                LiveNoteConflictBanner(
                    conflict = conflict,
                    isBusy = liveNote.isWriting,
                    useTheirs = { onResolveConflict(md.vox.android.ui.LiveNoteConflictChoice.USE_THEIRS) },
                    keepMine = { onResolveConflict(md.vox.android.ui.LiveNoteConflictChoice.KEEP_MINE) },
                    saveCopy = { onResolveConflict(md.vox.android.ui.LiveNoteConflictChoice.SAVE_COPY) },
                    modifier = Modifier.padding(bottom = 12.dp),
                )
            } else if (liveNote.isUnreachable) {
                LiveNoteOfflineBanner(
                    folderName = routeDestination?.displayName ?: voxString("vault"),
                    relativePath = liveNote.relativePath?.takeUnless { it.contains('{') },
                    reconnect = { regrantVaultAccess(liveNote.pending?.requestID) },
                    modifier = Modifier.padding(bottom = 12.dp),
                )
            } else if (vaultUnreachable) {
                CaptureVaultUnreachableBanner(
                    regrantAccess = {
                        regrantVaultAccess(state.history.firstOrNull { it.state == CaptureState.NEEDS_PERMISSION }?.requestID)
                    },
                    modifier = Modifier.padding(bottom = 12.dp),
                )
            }
            if (state.entryTemplates.isNotEmpty()) {
                PresetChoiceRow(
                    title = voxString("Entry template"),
                    options = listOf("" to voxString("Preset Default")) + state.entryTemplates.map { it.id to it.name },
                    selected = state.draft.entryTemplateIDOverride.orEmpty(),
                    onSelected = { onEntryTemplateSelected(it.ifEmpty { null }) },
                )
                Spacer(Modifier.height(12.dp))
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
            ) {
                val showsRawMarkdown = MarkdownEditorMode.showsRaw()
                val entryHighlight = LiveNoteHighlightTransformation(
                    liveHighlight,
                    liveNoteHighlightColor(),
                    label = if (liveNote.binding?.isAppendTarget == true) liveNoteJustAddedLabel(justAddedRecordingMillis) else null,
                    labelStyle = liveNoteJustAddedStyle(),
                )
                val markdownColors = markdownEditorColors()
                // Live preview (formatted mode, bound note): frontmatter and embed lines are drawn
                // as panels/players over their hidden source, unless the caret is inside them.
                val density = androidx.compose.ui.platform.LocalDensity.current
                val previewBlocks = remember(editorValue.text, showsRawMarkdown, liveNote.isBound) {
                    if (showsRawMarkdown || !liveNote.isBound) emptyList() else LivePreview.blocks(editorValue.text)
                }
                val shownBlocks = previewBlocks.filterNot { LivePreview.isRevealed(it, editorValue.selection.start, editorValue.selection.end) }
                val hiddenBlocks = shownBlocks.map { HiddenPreviewBlock(it.start, it.end, with(density) { previewBlockHeight(it).toSp().value }) }
                val editorTransformation = if (showsRawMarkdown) {
                    MarkdownRawTransformation(entryHighlight)
                } else {
                    MarkdownFormattedTransformation(markdownColors, entryHighlight, hiddenBlocks)
                }
                var editorLayout by remember { mutableStateOf<androidx.compose.ui.text.TextLayoutResult?>(null) }
                val embedLookups = remember(liveNote.binding?.location) { mutableMapOf<String, String?>() }
                val resolveEmbedCached: suspend (String) -> String? = { target ->
                    if (embedLookups.containsKey(target)) embedLookups[target] else resolveEmbed(target).also { embedLookups[target] = it }
                }
                fun revealBlock(block: PreviewBlock) {
                    // Inside the block's first content line: "---\n" → first property, embeds → after "![[".
                    val inside = if (block is FrontmatterBlock) (block.start + 4).coerceAtMost(block.end) else (block.start + 3).coerceAtMost(block.end)
                    // Moving the caret is enough: the block re-lays out as its source, and a tap
                    // on that text edits it. (Requesting focus here lets the text field restore
                    // its own last caret, which would hide the block again.)
                    editorValue = editorValue.copy(selection = TextRange(inside))
                }
                androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize()) {
                val viewport = maxHeight - headerInset
                ProvideTopObscuredBringIntoView(headerInset) {
                Box(Modifier.fillMaxSize().trackCaptureNoteTouch(noteTouch).verticalScroll(editorScroll).padding(top = headerInset)) {
                BasicTextField(
                    value = editorValue,
                    onValueChange = { commitEditorValue(it) },
                    // Raw shows the file's Markdown source in mono; formatted styles it in
                    // place. Either way the characters, and so the file, are unchanged.
                    visualTransformation = editorTransformation,
                    onTextLayout = { editorLayout = it },
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = viewport)
                        .focusRequester(focusRequester)
                        .testTag("capture-editor")
                        .semantics { contentDescription = captureTextDescription },
                    textStyle = TextStyle(
                        color = c.text,
                        fontFamily = if (showsRawMarkdown) md.vox.android.ui.GeistMonoFontFamily else GeistFontFamily,
                        fontSize = if (showsRawMarkdown) 15.sp else 18.sp,
                        lineHeight = if (showsRawMarkdown) 23.sp else 27.sp,
                    ),
                    cursorBrush = SolidColor(c.tint),
                    decorationBox = { inner ->
                        Box(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                            val recordingLine = composerRecordingStatusUiText(editorValue.text, recordingStatus.phase)
                            if (recordingLine != null) {
                                // Recording into an empty draft: say so on the line where the
                                // live transcript starts; the words replace it.
                                Text(
                                    recordingLine.localized(),
                                    color = c.faint,
                                    style = TextStyle(fontFamily = GeistFontFamily, fontSize = 18.sp, lineHeight = 27.sp),
                                    modifier = Modifier.testTag("composer-recording-status"),
                                )
                            } else if (editorValue.text.isEmpty() && composerPlaceholder != null) {
                                // Microphone-off guidance only; otherwise the caret stands alone.
                                Text(
                                    composerPlaceholder,
                                    color = c.faint,
                                    style = TextStyle(fontFamily = GeistFontFamily, fontSize = 18.sp, lineHeight = 27.sp),
                                    modifier = Modifier.clearAndSetSemantics {},
                                )
                            }
                            inner()
                        }
                    },
                )
                val layout = editorLayout
                if (layout != null && shownBlocks.isNotEmpty()) {
                    val mapping = remember(editorValue.text, editorTransformation) {
                        editorTransformation.filter(androidx.compose.ui.text.AnnotatedString(editorValue.text)).offsetMapping
                    }
                    shownBlocks.forEach { block ->
                        val transformedLength = layout.layoutInput.text.length
                        val startOffset = mapping.originalToTransformed(block.start).coerceIn(0, transformedLength)
                        val endOffset = mapping.originalToTransformed(block.end).coerceIn(0, transformedLength)
                        val top = layout.getLineTop(layout.getLineForOffset(startOffset))
                        val bottom = layout.getLineBottom(layout.getLineForOffset(endOffset))
                        val height = with(density) { (bottom - top).toDp() } - 6.dp
                        val panel = Modifier
                            .padding(top = 8.dp + with(density) { top.toDp() } + 3.dp)
                            .height(height.coerceAtLeast(24.dp))
                        when (block) {
                            is FrontmatterBlock -> FrontmatterPanel(block, reveal = { revealBlock(block) }, modifier = panel)
                            is EmbedBlock -> EmbedPreview(block, resolve = resolveEmbedCached, reveal = { revealBlock(block) }, modifier = panel)
                        }
                    }
                }
                }
                }
                }
            }
            if (liveHighlight != null && liveNote.binding?.isAppendTarget == true) {
                LiveNoteWholeFileHint()
            }
            state.liveNoteReleased?.let { release ->
                Spacer(Modifier.height(8.dp))
                LiveNoteReleasedToast(release = release, reopen = onReopenReleased, dismiss = onDismissReleased)
            }
            if (capturedURL != null) {
                Spacer(Modifier.height(10.dp))
                LinkAttachment(
                    url = requireNotNull(capturedURL),
                    remove = {
                        capturedURL = null
                        onDraftChanged(persistableText(editorValue.text), null)
                    },
                )
            }
            if (state.draft.attachments.isNotEmpty()) {
                Spacer(Modifier.height(10.dp))
                LazyRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(state.draft.attachments, key = CaptureAttachment::id) { attachment ->
                        AttachmentChip(attachment, remove = { removeDraftAttachment(attachment.id) })
                    }
                }
            }
        }
        if (railShown) {
            CaptureRouteSideRail(
                routes = railRoutes,
                selectedID = state.presetCollection?.activePreset?.id ?: railRoutes.first().id,
                enabled = canChangeCaptureRoute && !recordingStatus.isActive && !state.isSending && !locationPreflightPending(),
                select = { if (!state.isSending && !locationPreflightPending()) onSelectPreset(it) },
                modifier = Modifier.align(railPlacement.alignment).padding(top = headerInset).padding(bottom = 4.dp),
            )
        }
        if (thumb) {
            CaptureThumbRailContent(
                isLeft = thumbSide.isLeft,
                routes = railRoutes,
                selectedID = state.presetCollection?.activePreset?.id ?: railRoutes.first().id,
                routesEnabled = canChangeCaptureRoute && !recordingStatus.isActive && !state.isSending && !locationPreflightPending(),
                selectRoute = { if (!state.isSending && !locationPreflightPending()) onSelectPreset(it) },
                labels = buttonLabels,
                isRecording = recordingStatus.isActive,
                openSettings = {
                    hideKeyboard()
                    openSettings()
                },
                openActivity = openActivity,
                activityBadge = activityBadge,
                openFiles = openFiles,
                attach = {
                    hideKeyboard()
                    showsAttachSheet = true
                },
                attachEnabled = !sendingCapture,
                // Live Notes is always on, so the primary action is New note (or Done).
                newNote = onNewNote,
                canStartNewNote = composerHasContent && !(sendingCapture && !liveNote.isStarted),
                hideKeyboard = hideKeyboard,
                modifier = Modifier.align(thumbSide.alignment).fillMaxHeight().padding(top = headerInset),
            )
        }
        }
    }
    }
    if (coversComposer) {
        LiveRecordingScreen(
            preset = recordingStatus.sessionID?.let(frozenRecordingPreset) ?: activePreset,
            status = recordingStatus,
            liveSpeech = liveSpeech,
            recordingResult = state.captureBar.voiceRecordingResult,
            setRecordingResult = setVoiceRecordingResult,
            pause = pauseRecording,
            resume = resumeRecording,
            stop = stopRecording,
            cancel = cancelRecording,
            writeLine = {
                val boundPath = liveNote.binding?.location?.relativePath
                val path = boundPath ?: liveNote.relativePath
                    ?: LiveNotePlan.plannedPath(activePreset, state.draft.routeOverride)
                if (path != null) LiveNoteRecordingLine(relativePath = path, isBound = boundPath != null, status = liveNote.status.takeIf { boundPath != null })
            },
        )
    }
    }
}

/**
 * Capture header (Signal Capture board): the route pills row (every enabled preset as
 * a letter tile, the selected one named), then on the trailing edge Activity and
 * Settings on phones, or the on-device indicator when a navigation rail carries them,
 * and Done while the keyboard is open; the mono route line sits underneath. One route
 * bar everywhere, resting or typing, so there is no menu or rail to open first.
 * Long-pressing a pill (or tapping the selected one) opens all presets.
 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
internal fun CaptureTopControls(
    preset: CapturePreset?,
    destination: CaptureDestination?,
    route: CaptureRouteOverride?,
    onRouteChanged: (CaptureRouteOverride?) -> Unit,
    routePresets: List<CapturePreset>,
    selectPreset: (String) -> Unit,
    openPresets: () -> Unit,
    openHistory: () -> Unit,
    openSettings: () -> Unit,
    hideKeyboard: () -> Unit = {},
    compactHeight: Boolean = false,
    canChangeRoute: Boolean = true,
    /** Phones only: opens Activity from the header. Null when a navigation rail carries it. */
    openActivity: (() -> Unit)? = null,
    activityBadge: Int = 0,
    /** Live Notes breadcrumb ("Vox Notes / Inbox / {title}.md") and its status pill. */
    liveBreadcrumb: String? = null,
    liveStatus: LiveNoteStatus = LiveNoteStatus.BLANK,
    /** Before the first write the path opens the route editor; afterwards it is fixed. */
    liveRouteEditable: Boolean = true,
    /** Files tab: Back replaces the preset selector. */
    onBack: (() -> Unit)? = null,
    /** Phones: Files, before Activity and Settings in the header. */
    openFiles: (() -> Unit)? = null,
    /** The phone route rail is drawn beside Speak; the header then names only the selected route. */
    routeRailShown: Boolean = false,
    /**
     * Thumb layout: routes, Files, Activity, Settings and Aa live in the rail, so the
     * header keeps only the status bar inset, and Back to Files for an opened file.
     */
    thumbLayout: Boolean = false,
) {
    val routeEditor = rememberCaptureRouteEditorState()
    val c = Signal.colors
    val imeVisible = androidx.compose.foundation.layout.WindowInsets.isImeVisible
    // The selected route always has a pill, even before the collection loads.
    val pills = captureRoutePills(preset, routePresets)
    if (thumbLayout) {
        Column(Modifier.fillMaxWidth().statusBarsPadding()) {
            if (onBack != null) {
                Row(
                    modifier = Modifier
                        .padding(start = 8.dp, top = 4.dp)
                        .heightIn(min = 40.dp)
                        .clip(CircleShape)
                        .background(c.bg)
                        .clickable(role = Role.Button, onClick = onBack)
                        .padding(end = 12.dp)
                        .testTag("live-note-back"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowLeft, contentDescription = null, tint = c.tint, modifier = Modifier.size(24.dp))
                    Text(voxString("Files"), style = MaterialTheme.typography.labelMedium, color = c.tint)
                }
            }
        }
        return
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(c.bg)
            .statusBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = if (compactHeight) 48.dp else 64.dp)
                .padding(start = 12.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (onBack != null) Box(Modifier.weight(1f)) {
                Row(
                    modifier = Modifier
                        .heightIn(min = 40.dp)
                        .clip(CircleShape)
                        .clickable(role = Role.Button, onClick = onBack)
                        .padding(end = 12.dp)
                        .testTag("live-note-back"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowLeft, contentDescription = null, tint = c.tint, modifier = Modifier.size(24.dp))
                    Text(voxString("Files"), style = MaterialTheme.typography.labelMedium, color = c.tint)
                }
            } else CaptureRoutePillsRow(
                presets = pills,
                selectedID = preset?.id ?: pills.first().id,
                enabled = canChangeRoute,
                select = selectPreset,
                openPresets = openPresets,
                modifier = Modifier.weight(1f),
                showsOnlySelected = routeRailReplacesHeaderPills(routeRailShown, pills.size),
            )
            if (compactHeight) {
                Box(Modifier.widthIn(max = 240.dp)) {
                    CaptureRouteControl(route = route, destination = destination, enabled = canChangeRoute, editor = routeEditor, onChanged = onRouteChanged)
                }
            }
            if (imeVisible) {
                androidx.compose.material3.TextButton(onClick = hideKeyboard) {
                    Text(voxString("Done"), style = MaterialTheme.typography.labelMedium, color = c.tint)
                }
            } else if (openActivity != null) {
                if (openFiles != null) {
                    SignalCircleButton(
                        icon = Icons.Outlined.Folder,
                        contentDescription = voxString("Files"),
                        onClick = openFiles,
                        modifier = Modifier.testTag("capture-files"),
                    )
                }
                val activityLabel = voxString("Activity")
                val activityDescription = if (activityBadge > 0) {
                    voxFormat("%@ · %@", activityLabel, activityBadge.toString())
                } else activityLabel
                Box {
                    SignalCircleButton(
                        icon = Icons.Outlined.Schedule,
                        contentDescription = activityDescription,
                        onClick = openActivity,
                        modifier = Modifier.testTag("capture-activity"),
                    )
                    if (activityBadge > 0) {
                        Box(
                            Modifier
                                .align(Alignment.TopEnd)
                                .padding(top = 10.dp, end = 10.dp)
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(c.warning),
                        )
                    }
                }
                SignalCircleButton(
                    icon = Icons.Outlined.Settings,
                    contentDescription = voxString("Settings"),
                    onClick = openSettings,
                    modifier = Modifier.testTag("capture-settings"),
                )
            } else {
                Row(
                    modifier = Modifier.heightIn(min = 32.dp).padding(horizontal = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(Icons.Outlined.Lock, contentDescription = null, tint = c.muted, modifier = Modifier.size(14.dp))
                    Text(voxString("On-device"), style = MaterialTheme.typography.labelSmall, color = c.muted, maxLines = 1)
                }
            }
        }
        if (!compactHeight) Box(Modifier.padding(horizontal = 16.dp)) {
            if (liveBreadcrumb != null) {
                LiveNoteCrumb(
                    breadcrumb = liveBreadcrumb,
                    status = liveStatus,
                    onPathClick = if (liveRouteEditable && canChangeRoute) ({ routeEditor.open(route) }) else null,
                    trailing = { MarkdownModeToggle() },
                )
                // The route editor dialog still belongs to CaptureRouteControl; keep it reachable.
                if (routeEditor.showsDialog) CaptureRouteControl(
                    route = route,
                    destination = destination,
                    enabled = canChangeRoute,
                    editor = routeEditor,
                    onChanged = onRouteChanged,
                    showsLabel = false,
                )
            } else {
                CaptureRouteControl(
                    route = route,
                    destination = destination,
                    enabled = canChangeRoute,
                    editor = routeEditor,
                    onChanged = onRouteChanged,
                )
            }
        }
    }
}

/** Material dialog chrome matched to Signal: white card, hairline-free, 22dp radius. */
@Composable
internal fun CaptureSignalDialog(
    onDismissRequest: () -> Unit,
    title: String,
    confirmButton: @Composable () -> Unit,
    dismissButton: (@Composable () -> Unit)? = null,
    text: @Composable () -> Unit,
) {
    val c = Signal.colors
    AlertDialog(
        onDismissRequest = onDismissRequest,
        containerColor = c.card,
        shape = RoundedCornerShape(SignalMetrics.CardRadius + 4.dp),
        tonalElevation = 0.dp,
        title = { Text(title, style = MaterialTheme.typography.titleLarge, color = c.text) },
        text = text,
        confirmButton = confirmButton,
        dismissButton = dismissButton,
    )
}

/** Bordered row group inside a dialog (the dialog itself is already a white card). */
@Composable
internal fun CaptureDialogGroup(content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    val c = Signal.colors
    val shape = RoundedCornerShape(SignalMetrics.GroupRadius)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(c.bg)
            .border(1.dp, c.border, shape),
        content = content,
    )
}

internal fun locationUnavailableMessage(reason: CaptureLocationUnavailableReason): String = when (reason) {
    CaptureLocationUnavailableReason.PERMISSION_DENIED -> "Location permission was denied. Your draft is preserved."
    CaptureLocationUnavailableReason.RESTRICTED -> "Location access is restricted on this device. Your draft is preserved."
    CaptureLocationUnavailableReason.NOT_DETERMINED -> "Location permission has not been decided. Your draft is preserved."
    CaptureLocationUnavailableReason.REDUCED_ACCURACY -> "Precise location is required by this preset, but only approximate location is available. Your draft is preserved."
    CaptureLocationUnavailableReason.TIMEOUT -> "The location request timed out. Your draft is preserved."
    CaptureLocationUnavailableReason.CANCELLED -> "The location request was cancelled. Your draft is preserved."
    CaptureLocationUnavailableReason.UNAVAILABLE -> "A current location is unavailable. Your draft is preserved."
}

internal fun locationUnavailableUiText(reason: CaptureLocationUnavailableReason): VoxUiText = when (reason) {
    CaptureLocationUnavailableReason.PERMISSION_DENIED -> voxUiText("Location permission was denied. Your draft is preserved.")
    CaptureLocationUnavailableReason.RESTRICTED -> voxUiText("Location access is restricted on this device. Your draft is preserved.")
    CaptureLocationUnavailableReason.NOT_DETERMINED -> voxUiText("Location permission has not been decided. Your draft is preserved.")
    CaptureLocationUnavailableReason.REDUCED_ACCURACY -> voxUiText("Precise location is required by this preset, but only approximate location is available. Your draft is preserved.")
    CaptureLocationUnavailableReason.TIMEOUT -> voxUiText("The location request timed out. Your draft is preserved.")
    CaptureLocationUnavailableReason.CANCELLED -> voxUiText("The location request was cancelled. Your draft is preserved.")
    CaptureLocationUnavailableReason.UNAVAILABLE -> voxUiText("A current location is unavailable. Your draft is preserved.")
}

@Composable
internal fun LocationUnavailableDialog(
    reason: CaptureLocationUnavailableReason,
    canPersistPreference: Boolean,
    retry: () -> Unit,
    sendWithoutLocation: () -> Unit,
    alwaysSendWithoutLocation: () -> Unit,
    cancel: () -> Unit,
) {
    val c = Signal.colors
    CaptureSignalDialog(
        onDismissRequest = cancel,
        title = voxString("Location unavailable"),
        confirmButton = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SignalButton(voxString("Retry"), onClick = retry, size = SignalButtonSize.MEDIUM, icon = Icons.Outlined.Refresh, fillWidth = true)
                SignalButton(
                    voxString("Send Without Location"),
                    onClick = sendWithoutLocation,
                    variant = SignalButtonVariant.SECONDARY,
                    size = SignalButtonSize.MEDIUM,
                    fillWidth = true,
                )
                SignalButton(
                    voxString("Always Send Without Location"),
                    onClick = alwaysSendWithoutLocation,
                    variant = SignalButtonVariant.SECONDARY,
                    size = SignalButtonSize.MEDIUM,
                    enabled = canPersistPreference,
                    fillWidth = true,
                )
                SignalButton(
                    voxString("Cancel"),
                    onClick = cancel,
                    variant = SignalButtonVariant.TERTIARY,
                    size = SignalButtonSize.MEDIUM,
                    fillWidth = true,
                )
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(SignalMetrics.FieldRadius))
                    .background(c.warningSoft)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(Icons.Outlined.LocationOff, contentDescription = null, tint = c.warningText, modifier = Modifier.size(18.dp))
                Text(locationUnavailableUiText(reason).localized(), style = SignalType.caption, color = c.text)
            }
            Text(
                voxString("Retry, send this capture without location, or cancel. No new location is requested after the capture is queued."),
                style = SignalType.caption,
                color = c.muted,
            )
        }
    }
}

/**
 * Signal composer dock (iOS QuickCaptureView): optional recording sheet, the
 * configurable Markdown toolbar, then a row with a circular utility button
 * (hide keyboard, or pause/resume while recording), the wide ink "speak" capsule
 * and the circular indigo Send button.
 */
@OptIn(ExperimentalFoundationApi::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
internal fun CaptureBottomControls(
    captureBar: CaptureBarConfiguration,
    hasContent: Boolean,
    isSending: Boolean,
    /** A document scan is being attached; Send and New show progress until it is. */
    isProcessingScan: Boolean = false,
    onSubmit: () -> Unit,
    toggleKeyboard: () -> Unit,
    addLink: () -> Unit,
    addMedia: () -> Unit,
    addFiles: () -> Unit,
    scanDocument: () -> Unit,
    extractText: () -> Unit,
    addSketch: () -> Unit,
    addCurrentLocation: () -> Unit,
    canUndo: Boolean,
    undo: () -> Unit,
    editorCommand: (CaptureComposerCommand) -> Unit,
    paste: () -> Unit,
    showDueDate: () -> Unit,
    recordingStatus: RecordingStatus,
    recordingTranscription: RecordingTranscriptionState?,
    liveSpeech: LiveSpeechState?,
    showsVoiceCaptureDetails: Boolean,
    toggleVoiceCaptureDetails: () -> Unit,
    dismissVoiceCaptureDetails: () -> Unit,
    startRecording: () -> Unit,
    pauseRecording: () -> Unit,
    resumeRecording: () -> Unit,
    stopRecording: () -> Unit,
    cancelRecording: () -> Unit,
    discardRecording: () -> Unit = cancelRecording,
    dismissRecording: () -> Unit,
    processRecording: () -> Unit,
    cancelRecordingProcessing: () -> Unit,
    addRecordingToDraft: (String) -> Unit,
    sendRecordingWithPreset: (String) -> Unit,
    microphoneBlocked: Boolean = false,
    openMicrophoneSettings: () -> Unit = {},
    waitingLine: String? = null,
    initialShowsAllQuickActions: Boolean = false,
    compactHeight: Boolean = false,
    /** Phones: while recording, the footer becomes [CaptureLiveRecordingDock]. */
    usesInlineRecordingDock: Boolean = false,
    recordingResult: VoiceRecordingResult = VoiceRecordingResult.ADD_TO_DRAFT,
    setRecordingResult: (VoiceRecordingResult) -> Unit = {},
    markRecordingMoment: () -> Unit = {},
    addRecordingTask: () -> Unit = {},
    /** Live Notes: the trailing button is "New" (release and start a blank note), not Send. */
    newNoteLabel: String? = null,
    /** Live Notes, from an open note (Speak's record-new-note segment): close it like New and record into a blank note. */
    recordIntoNewNote: () -> Unit = {},
    /** Phones with the thumb layout: Speak round in the rail's corner, no bar at rest (#403). */
    thumb: CaptureThumbBar? = null,
    /** Thumb layout: the path line, shown above the bar only when it has news (see [thumbShowsPathLine]). */
    thumbPathLine: (@Composable () -> Unit)? = null,
) {
    val c = Signal.colors
    var showsAllQuickActions by rememberSaveable { mutableStateOf(initialShowsAllQuickActions) }
    BackHandler(enabled = showsAllQuickActions) { showsAllQuickActions = false }
    val imeVisible = androidx.compose.foundation.layout.WindowInsets.isImeVisible
    val sendDescription = voxString(if (isSending) "Sending capture" else "Send capture")
    val recordingIsProcessing = recordingTranscription?.phase in setOf(
        RecordingTranscriptionPhase.QUEUED,
        RecordingTranscriptionPhase.PROCESSING,
        RecordingTranscriptionPhase.FINALIZING,
    )
    val recordingNeedsAttention = recordingStatus.phase in setOf(
        RecordingPhase.INTERRUPTED,
        RecordingPhase.FAILED,
    ) || recordingTranscription?.phase in setOf(
        RecordingTranscriptionPhase.FAILED,
        RecordingTranscriptionPhase.DISCARDED,
    ) || (recordingTranscription?.phase == RecordingTranscriptionPhase.COMPLETED && !recordingTranscription.addedToDraft) ||
        (recordingStatus.phase == RecordingPhase.COMPLETED && recordingTranscription == null)
    val voiceDescription = voxString(when {
        recordingStatus.isActive -> "Stop voice capture"
        recordingIsProcessing -> "Voice capture is being transcribed. Show detailed recording controls"
        recordingNeedsAttention -> "Voice capture needs attention. Show detailed recording controls"
        else -> "Start voice capture"
    })
    val isPaused = recordingStatus.phase == RecordingPhase.PAUSED
    val pauseDescription = voxString(if (isPaused) "Resume recording" else "Pause recording")
    val handleVoiceClick = {
        when {
            recordingStatus.isActive -> stopRecording()
            recordingIsProcessing || recordingNeedsAttention -> toggleVoiceCaptureDetails()
            else -> startRecording()
        }
    }
    val voiceIdle = !recordingStatus.isActive && !recordingIsProcessing && !recordingNeedsAttention
    // Microphone permanently off: Speak rests disabled under the "Open Settings" card.
    val speakEnabled = !isSending && !(microphoneBlocked && voiceIdle)
    val showsRecordNewNote = showsRecordNewNoteButton(
        voiceIdle = voiceIdle,
        speakEnabled = speakEnabled,
        canRecordNewNote = canRecordIntoNewNote(offersNewNote = newNoteLabel != null, hasContent = hasContent, isSending = isSending),
    )
        val (capsuleFill, capsuleContent) = when {
            !speakEnabled -> c.well to c.faint
            recordingStatus.phase == RecordingPhase.RECORDING -> c.recording to c.onRecording
            isPaused -> c.text to c.bg
            recordingIsProcessing -> c.well to c.text
            recordingTranscription?.phase == RecordingTranscriptionPhase.COMPLETED && !recordingTranscription.addedToDraft ->
                c.successSoft to c.successText
            recordingStatus.phase == RecordingPhase.COMPLETED && recordingTranscription == null -> c.accentSoft to c.accentText
            recordingNeedsAttention -> c.errorSoft to c.errorText
            else -> c.text to c.bg
        }
    val actionItem: @Composable (CaptureBarAction) -> Unit = { action ->
        CaptureBarActionItem(
            action = action,
            usesTwentyFourHourTimestamps = captureBar.usesTwentyFourHourTimestamps,
            canUndo = canUndo,
            addLink = addLink,
            addMedia = addMedia,
            addFiles = addFiles,
            scanDocument = scanDocument,
            extractText = extractText,
            addSketch = addSketch,
            addCurrentLocation = addCurrentLocation,
            undo = undo,
            editorCommand = editorCommand,
            paste = paste,
            showDueDate = showDueDate,
        )
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            // Thumb layout: no panel behind the controls (#403); the note's own colour shows.
            .then(if (thumb == null) Modifier.background(c.bg) else Modifier)
            .imePadding(),
    ) {
        if (usesInlineRecordingDock && recordingStatus.isActive) {
            // Speak transforms the footer into the recording dock; the words stream
            // into the editor at the cursor.
            CaptureLiveRecordingDock(
                status = recordingStatus,
                liveSpeech = liveSpeech,
                recordingResult = recordingResult,
                setRecordingResult = setRecordingResult,
                discard = discardRecording,
                stop = stopRecording,
                pause = pauseRecording,
                resume = resumeRecording,
                markMoment = markRecordingMoment,
                addTask = addRecordingTask,
                // Left hand: the controls flip so Stop sits in Speak's corner.
                stopOnLeft = thumb?.railIsLeft,
                hideKeyboard = if (imeVisible) toggleKeyboard else null,
                modifier = Modifier.navigationBarsPadding(),
            )
            return@Column
        }
        // The full-screen live recording supersedes the inline card while it is active.
        if (showsVoiceCaptureDetails && !recordingStatus.isActive) {
            RecordingDetails(
                modifier = Modifier
                    .padding(horizontal = SignalMetrics.PageGutter, vertical = 4.dp)
                    .heightIn(max = LocalConfiguration.current.screenHeightDp.dp * 0.42f),
                status = recordingStatus,
                transcription = recordingTranscription,
                liveSpeech = liveSpeech,
                start = startRecording,
                pause = pauseRecording,
                resume = resumeRecording,
                stop = stopRecording,
                cancel = cancelRecording,
                dismiss = dismissRecording,
                close = dismissVoiceCaptureDetails,
                process = processRecording,
                cancelProcessing = cancelRecordingProcessing,
                addToDraft = addRecordingToDraft,
                sendWithPreset = sendRecordingWithPreset,
            )
        }
        val typing = imeVisible && !recordingStatus.isActive
        if (thumb != null) {
            ThumbQuickActionsKeyboardEffect(imeVisible) { showsAllQuickActions = false }
            if (microphoneBlocked && voiceIdle && !imeVisible) {
                CaptureMicrophoneOffCard(
                    openSettings = openMicrophoneSettings,
                    modifier = Modifier.padding(horizontal = SignalMetrics.PageGutter, vertical = 4.dp),
                )
            }
            if (!imeVisible && !recordingStatus.isActive && waitingLine != null) {
                Text(
                    waitingLine,
                    style = SignalType.caption.copy(fontSize = 13.sp),
                    color = c.muted,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = SignalMetrics.PageGutter),
                )
            }
            thumbPathLine?.let { line ->
                Box(Modifier.fillMaxWidth().padding(horizontal = SignalMetrics.PageGutter).testTag("capture-thumb-path-line")) { line() }
            }
            // "•••" keeps the strip up after it lowers the keyboard: its panel stands in for it.
            val showsStrip = typing || showsAllQuickActions
            val diameter = thumbSpeakDiameter(showsStrip)
            val labels = thumb.labels
            CaptureThumbBottomBar(
                railIsLeft = thumb.railIsLeft,
                showsStrip = showsStrip,
                speakDiameter = diameter,
                speak = {
                    ThumbSpeakButton(
                        diameter = diameter,
                        fill = capsuleFill,
                        content = capsuleContent,
                        enabled = speakEnabled,
                        showsProgress = recordingIsProcessing,
                        description = voiceDescription,
                        detailsLabel = voxString("Show detailed recording controls"),
                        onClick = handleVoiceClick,
                        onLongClick = toggleVoiceCaptureDetails,
                        caption = if (labels.showsCaption(CaptureButtonLabel.SPEAK, showsStrip)) {
                            voxString(if (recordingIsProcessing) "Transcribing" else "Speak")
                        } else null,
                    )
                },
                recordNew = if (showsRecordNewNote) {
                    {
                        ThumbOrbButton(
                            description = voxString("Record into a new note"),
                            testTag = "capture-speak-record-new-note",
                            icon = Icons.AutoMirrored.Outlined.NoteAdd,
                            onClick = recordIntoNewNote,
                            caption = if (labels.showsCaption(CaptureButtonLabel.RECORD_NEW, showsStrip)) voxString("Record new") else null,
                        )
                    }
                } else null,
                pins = {
                    CompositionLocalProvider(LocalCaptureBarRinged provides true) {
                        captureBar.visibleActions.forEach { actionItem(it) }
                    }
                },
                more = {
                    CaptureAllQuickActionsButton(
                        ringed = true,
                        expanded = showsAllQuickActions,
                        onClick = {
                            if (!showsAllQuickActions) toggleKeyboard()
                            showsAllQuickActions = !showsAllQuickActions
                        },
                    )
                },
                modifier = Modifier
                    .then(if (showsAllQuickActions) Modifier else Modifier.navigationBarsPadding())
                    .padding(top = 4.dp, bottom = 8.dp),
            )
            if (showsAllQuickActions) {
                CaptureAllQuickActionsPanel(
                    close = { showsAllQuickActions = false },
                    modifier = Modifier.navigationBarsPadding(),
                    item = actionItem,
                )
            }
            return@Column
        }
        // The route's pinned quick actions, then "•••" for every action (CaptureRestActions).
        // While typing the row becomes a grey band (CaptureKeyboard) with a keyboard-down
        // button; Attach / Speak / Send stay underneath it.
        if (typing) HorizontalDivider(thickness = 1.dp, color = c.border)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(if (typing) Modifier.background(c.well) else Modifier)
                .height(56.dp)
                .padding(end = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            LazyRow(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(horizontal = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                items(captureBar.visibleActions, key = CaptureBarAction::persistedName) { action ->
                    actionItem(action)
                }
            }
            if (captureBar.visibleActions.isNotEmpty()) {
                Box(Modifier.padding(horizontal = 4.dp).width(1.dp).height(24.dp).background(c.border))
            }
            CaptureAllQuickActionsButton(
                expanded = showsAllQuickActions,
                onClick = {
                    if (!showsAllQuickActions) toggleKeyboard()
                    showsAllQuickActions = !showsAllQuickActions
                },
            )
            if (typing) {
                IconButton(onClick = toggleKeyboard, modifier = Modifier.testTag("capture-hide-keyboard")) {
                    Icon(Icons.Outlined.KeyboardHide, contentDescription = voxString("Hide keyboard"), tint = c.text)
                }
            }
        }
        if (showsAllQuickActions) {
            CaptureAllQuickActionsPanel(
                close = { showsAllQuickActions = false },
                modifier = Modifier.navigationBarsPadding(),
                item = actionItem,
            )
            return@Column
        }
        if (microphoneBlocked && voiceIdle && !imeVisible) {
            CaptureMicrophoneOffCard(
                openSettings = openMicrophoneSettings,
                modifier = Modifier.padding(horizontal = SignalMetrics.PageGutter, vertical = 4.dp),
            )
        }
        // Only the "captures waiting" line takes space here; the idle "Tap to record"
        // hint is gone (long-press Speak for the detailed controls), as on iOS.
        if (!imeVisible && !recordingStatus.isActive && waitingLine != null) {
            Text(
                waitingLine,
                style = SignalType.caption.copy(fontSize = 13.sp),
                color = c.muted,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = SignalMetrics.PageGutter),
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(start = SignalMetrics.PageGutter, end = SignalMetrics.PageGutter, top = 4.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            val actionShape = RoundedCornerShape(SignalMetrics.ActionRadius)
            if (recordingStatus.isActive) {
                SignalCircleButton(
                    icon = if (isPaused) Icons.Outlined.PlayArrow else Icons.Outlined.Pause,
                    contentDescription = pauseDescription,
                    onClick = if (isPaused) resumeRecording else pauseRecording,
                    diameter = 56.dp,
                    filled = if (isPaused) c.accent else c.text,
                    contentColor = if (isPaused) c.onAccent else c.bg,
                    enabled = !isSending,
                )
            } else {
                // Add media (Attach on the Signal board): 56dp white bordered circle.
                val addMediaDescription = voxString("Add media")
                Box(
                    modifier = Modifier
                        .size(56.dp)
                        .clip(actionShape)
                        .background(c.card)
                        .border(1.dp, c.border, actionShape)
                        .clickable(enabled = !isSending, role = Role.Button, onClick = addMedia)
                        .testTag("capture-add-media")
                        .semantics { contentDescription = addMediaDescription },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Outlined.Add, contentDescription = null, tint = c.text, modifier = Modifier.size(24.dp))
                }
            }
            // Speak: the 64dp ink capsule from the Signal Capture board.
            val speakShape = CircleShape
            // On tablets and unfolded foldables the voice FAB also lives in the rail, so
            // Speak keeps a phone-like width instead of spanning the whole composer.
            val wideComposer = LocalConfiguration.current.screenWidthDp >= 600
            val detailsLabel = voxString("Show detailed recording controls")
            Box(
                modifier = Modifier
                    .then(if (wideComposer) Modifier.widthIn(min = 200.dp, max = 360.dp) else Modifier.weight(1f))
                    .height(if (compactHeight) 48.dp else SignalMetrics.ControlHero)
                    .clip(speakShape)
                    .background(capsuleFill),
            ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    // The record-new-note segment owns the trailing end; the label centres in the rest.
                    .padding(end = if (showsRecordNewNote) RecordNewNoteWidth else 0.dp)
                    // Tap starts and stops recording; long-press opens the detailed controls.
                    .combinedClickable(
                        enabled = speakEnabled,
                        role = Role.Button,
                        onClick = handleVoiceClick,
                        onLongClick = toggleVoiceCaptureDetails,
                    )
                    .semantics {
                        role = Role.Button
                        contentDescription = voiceDescription
                        if (speakEnabled) {
                            onClick(label = voiceDescription) {
                                handleVoiceClick()
                                true
                            }
                            onLongClick(label = detailsLabel) {
                                toggleVoiceCaptureDetails()
                                true
                            }
                        } else {
                            disabled()
                        }
                    }
                    .testTag("capture-speak")
                    .padding(horizontal = 18.dp),
                contentAlignment = Alignment.Center,
            ) {
                CompositionLocalProvider(LocalContentColor provides capsuleContent) {
                    CompactVoiceCaptureStatus(
                        status = recordingStatus,
                        transcription = recordingTranscription,
                    )
                }
            }
            if (showsRecordNewNote) {
                RecordNewNoteButton(
                    contentColor = capsuleContent,
                    recordIntoNewNote = recordIntoNewNote,
                    modifier = Modifier.align(Alignment.CenterEnd).fillMaxHeight(),
                )
            }
            }
            if (compactHeight) {
                IconButton(onClick = toggleVoiceCaptureDetails, modifier = Modifier.testTag("capture-recording-options")) {
                    Icon(Icons.Outlined.Tune, contentDescription = detailsLabel, tint = c.muted)
                }
            }
            if (wideComposer) Spacer(Modifier.weight(1f))
            if (newNoteLabel != null) {
                val canStartNew = hasContent && !isSending
                val newDescription = voxString(if (isProcessingScan) "Processing" else "New note")
                Row(
                    modifier = Modifier
                        .height(56.dp)
                        .clip(actionShape)
                        .background(if (canStartNew) c.accentSoft else c.accentSoft.copy(alpha = 0.5f))
                        .clickable(enabled = canStartNew, role = Role.Button, onClick = onSubmit)
                        .testTag("live-note-new")
                        .semantics { contentDescription = newDescription }
                        .padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    val ink = c.accentText.copy(alpha = if (canStartNew) 1f else 0.45f)
                    // Pencil on lines (iOS square.and.pencil), distinct from Speak's record-new-note icon.
                    if (isProcessingScan) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = ink)
                    } else {
                        Icon(Icons.Outlined.EditNote, contentDescription = null, tint = ink, modifier = Modifier.size(20.dp))
                    }
                    Text(newNoteLabel, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold), color = ink, maxLines = 1)
                }
                return@Row
            }
            val canSend = hasContent && !isSending
            Box(
                modifier = Modifier
                    .size(56.dp)
                    .clip(actionShape)
                    .background(if (canSend || isSending) c.accent else c.accent.copy(alpha = 0.3f))
                    .clickable(enabled = canSend, role = Role.Button, onClick = onSubmit)
                    .testTag("send-capture")
                    .semantics { contentDescription = sendDescription },
                contentAlignment = Alignment.Center,
            ) {
                if (isSending) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(22.dp),
                        strokeWidth = 2.dp,
                        color = c.onAccent,
                    )
                } else {
                    Icon(
                        Icons.Outlined.ArrowUpward,
                        contentDescription = null,
                        tint = c.onAccent.copy(alpha = if (canSend) 1f else 0.8f),
                        modifier = Modifier.size(24.dp),
                    )
                }
            }
        }
    }
}

@Composable
internal fun RecordingTranscriptCompletionEffect(
    transcription: RecordingTranscriptionState?,
    confirmsVoiceNotesBeforeAdding: Boolean,
    addToDraft: (String) -> Unit,
    voiceRecordingResult: VoiceRecordingResult = VoiceRecordingResult.ADD_TO_DRAFT,
    sendWithPreset: (String) -> Unit = {},
    markRecordingAdded: () -> Unit = {},
) {
    val preferredTranscript = transcription?.preferredTranscript.orEmpty()
    val audioOnly = transcription?.audioOnly == true
    LaunchedEffect(
        transcription?.sessionID,
        transcription?.phase,
        transcription?.addedToDraft,
        voiceRecordingResult,
        confirmsVoiceNotesBeforeAdding,
        preferredTranscript,
        audioOnly,
    ) {
        if (
            transcription?.phase == RecordingTranscriptionPhase.COMPLETED &&
            !transcription.addedToDraft &&
            (audioOnly || (!confirmsVoiceNotesBeforeAdding && preferredTranscript.isNotBlank()))
        ) {
            // An audio-only take has nothing to review or add to a draft: it goes straight to its Route.
            when (if (audioOnly) VoiceRecordingResult.SEND_IMMEDIATELY else voiceRecordingResult) {
                VoiceRecordingResult.ADD_TO_DRAFT -> addToDraft(preferredTranscript)
                VoiceRecordingResult.SEND_IMMEDIATELY -> {
                    // Mark consumed up front so the effect cannot re-fire (and
                    // double-send) while the asynchronous submission resolves.
                    markRecordingAdded()
                    sendWithPreset(preferredTranscript)
                }
            }
        }
    }
}

/**
 * Contents of the speak capsule. Colors come from [LocalContentColor] so the
 * capsule decides the treatment (ink idle, recording red, tinted status fills).
 * No status titles are repeated here: the recording sheet owns those strings.
 */
@Composable
internal fun CompactVoiceCaptureStatus(
    status: RecordingStatus,
    transcription: RecordingTranscriptionState?,
) {
    val content = LocalContentColor.current
    when {
        status.isActive -> {
            val paused = status.phase == RecordingPhase.PAUSED
            val level = if (paused) 0.15f else status.level.coerceIn(0.15f, 1f)
            val barLevels = listOf(0.55f, 1f, 0.72f, 0.9f, 0.48f, 0.8f, 0.62f).map { level * it }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(
                    Icons.Outlined.Stop,
                    contentDescription = null,
                    modifier = Modifier.size(22.dp),
                    tint = content,
                )
                Text(
                    formatRecordingElapsed(status.elapsedMillis),
                    style = TextStyle(fontFamily = GeistMonoFontFamily, fontWeight = FontWeight.Medium, fontSize = 18.sp),
                    color = content,
                )
                Row(
                    modifier = Modifier.height(24.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    barLevels.forEach { barLevel ->
                        Box(
                            Modifier
                                .width(3.dp)
                                .height((4f + (18f * barLevel)).dp)
                                .clip(CircleShape)
                                .background(content.copy(alpha = if (paused) 0.5f else 0.9f)),
                        )
                    }
                }
            }
        }
        transcription?.phase == RecordingTranscriptionPhase.PROCESSING -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                CircularProgressIndicator(
                    progress = { transcription.progress },
                    modifier = Modifier.size(22.dp),
                    strokeWidth = 2.5.dp,
                    color = Signal.colors.tint,
                    trackColor = content.copy(alpha = 0.15f),
                )
                Text(
                    voxFormat("%lld%%", (transcription.progress * 100).toInt()),
                    style = TextStyle(fontFamily = GeistMonoFontFamily, fontWeight = FontWeight.Medium, fontSize = 16.sp),
                    color = content,
                )
            }
        }
        transcription?.phase in setOf(RecordingTranscriptionPhase.QUEUED, RecordingTranscriptionPhase.FINALIZING) ->
            CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.5.dp, color = Signal.colors.tint, trackColor = content.copy(alpha = 0.15f))
        transcription?.phase == RecordingTranscriptionPhase.COMPLETED && !transcription.addedToDraft -> Icon(
            Icons.Outlined.CheckCircle,
            contentDescription = null,
            tint = content,
            modifier = Modifier.size(26.dp),
        )
        transcription?.phase in setOf(RecordingTranscriptionPhase.FAILED, RecordingTranscriptionPhase.DISCARDED) ||
            status.phase in setOf(RecordingPhase.FAILED, RecordingPhase.INTERRUPTED) -> Icon(
                Icons.Outlined.ErrorOutline,
                contentDescription = null,
                tint = content,
                modifier = Modifier.size(26.dp),
            )
        status.phase == RecordingPhase.COMPLETED && transcription == null -> Icon(
            Icons.Outlined.Schedule,
            contentDescription = null,
            tint = content,
            modifier = Modifier.size(26.dp),
        )
        else -> Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(Icons.Outlined.MicNone, contentDescription = null, tint = content, modifier = Modifier.size(24.dp))
            Text(
                voxString("Speak"),
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold, fontSize = 17.sp),
                color = content,
                maxLines = 1,
            )
        }
    }
}

private val RecordingWaveShape = listOf(
    0.35f, 0.6f, 0.45f, 0.85f, 0.55f, 1f, 0.7f, 0.4f, 0.65f, 0.9f, 0.5f, 0.75f,
    0.3f, 0.55f, 0.8f, 0.45f, 0.95f, 0.6f, 0.4f, 0.7f, 0.5f, 0.85f, 0.35f, 0.6f,
)

/** Recording-red waveform for the live sheet; levels are deterministic for stories. */
@Composable
private fun CaptureRecordingWaveform(level: Float, paused: Boolean, modifier: Modifier = Modifier) {
    val c = Signal.colors
    val clamped = if (paused) 0.12f else level.coerceIn(0.2f, 1f)
    Row(
        modifier = modifier.height(40.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RecordingWaveShape.forEach { shape ->
            Box(
                Modifier
                    .width(3.dp)
                    .height((4f + 34f * clamped * shape).dp)
                    .clip(CircleShape)
                    .background(if (paused) c.faint else c.recording),
            )
        }
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
internal fun RecordingDetails(
    modifier: Modifier = Modifier,
    status: RecordingStatus,
    transcription: RecordingTranscriptionState?,
    liveSpeech: LiveSpeechState?,
    start: () -> Unit,
    pause: () -> Unit,
    resume: () -> Unit,
    stop: () -> Unit,
    cancel: () -> Unit,
    dismiss: () -> Unit,
    close: () -> Unit,
    process: () -> Unit,
    cancelProcessing: () -> Unit,
    addToDraft: (String) -> Unit,
    sendWithPreset: (String) -> Unit,
) {
    val c = Signal.colors
    val active = status.isActive
    val paused = status.phase == RecordingPhase.PAUSED
    val hideDetailsDescription = voxString("Hide detailed recording controls")
    val color = when {
        transcription?.phase == RecordingTranscriptionPhase.FAILED -> c.error
        transcription?.phase in setOf(
            RecordingTranscriptionPhase.QUEUED,
            RecordingTranscriptionPhase.PROCESSING,
            RecordingTranscriptionPhase.FINALIZING,
        ) -> c.tint
        transcription?.phase == RecordingTranscriptionPhase.COMPLETED -> c.success
        status.phase == RecordingPhase.RECORDING -> c.recording
        status.phase in setOf(RecordingPhase.PAUSED, RecordingPhase.INTERRUPTED) -> c.warning
        status.phase == RecordingPhase.COMPLETED -> c.success
        status.phase == RecordingPhase.FAILED -> c.error
        else -> c.faint
    }
    val shape = RoundedCornerShape(SignalMetrics.CardRadius)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(c.card)
            .border(1.dp, if (status.phase == RecordingPhase.RECORDING) c.recording.copy(alpha = 0.45f) else c.border, shape),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 14.dp)
                .testTag("capture-recording-details"),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(9.dp).clip(CircleShape).background(color))
                Spacer(Modifier.width(10.dp))
                Text(
                    recordingDetailsTitle(status, transcription).localized(),
                    style = MaterialTheme.typography.titleSmall,
                    color = c.text,
                    modifier = Modifier
                        .weight(1f)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
                if (!active && status.phase != RecordingPhase.IDLE) {
                    Text(
                        formatRecordingElapsed(status.elapsedMillis),
                        style = SignalType.mono,
                        color = c.muted,
                    )
                }
                IconButton(
                    onClick = close,
                    modifier = Modifier.size(48.dp).semantics { contentDescription = hideDetailsDescription },
                ) {
                    Icon(Icons.Outlined.Close, contentDescription = null, tint = c.muted, modifier = Modifier.size(20.dp))
                }
            }
            val recordingControls: @Composable () -> Unit = {
                FlowRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (active) {
                        SignalButton(
                            voxString(if (paused) "Resume" else "Pause"),
                            onClick = if (paused) resume else pause,
                            variant = if (paused) SignalButtonVariant.ACCENT else SignalButtonVariant.SECONDARY,
                            size = SignalButtonSize.MEDIUM,
                            icon = if (paused) Icons.Outlined.PlayArrow else Icons.Outlined.Pause,
                        )
                        SignalButton(
                            voxString("Stop"),
                            onClick = stop,
                            variant = SignalButtonVariant.DESTRUCTIVE,
                            size = SignalButtonSize.MEDIUM,
                            icon = Icons.Outlined.Stop,
                        )
                        SignalButton(
                            voxString("Cancel"),
                            onClick = cancel,
                            variant = SignalButtonVariant.TERTIARY,
                            size = SignalButtonSize.MEDIUM,
                        )
                    } else if (status.phase == RecordingPhase.INTERRUPTED) {
                        SignalButton(
                            voxString("Resume"),
                            onClick = resume,
                            size = SignalButtonSize.MEDIUM,
                            icon = Icons.Outlined.PlayArrow,
                        )
                        SignalButton(
                            voxString("Finish"),
                            onClick = stop,
                            variant = SignalButtonVariant.SECONDARY,
                            size = SignalButtonSize.MEDIUM,
                        )
                        SignalButton(
                            voxString("Cancel"),
                            onClick = cancel,
                            variant = SignalButtonVariant.TERTIARY,
                            size = SignalButtonSize.MEDIUM,
                        )
                    } else if (status.phase == RecordingPhase.IDLE) {
                        SignalButton(
                            voxString("Record"),
                            onClick = start,
                            size = SignalButtonSize.MEDIUM,
                            icon = Icons.Outlined.MicNone,
                        )
                    } else {
                        SignalButton(
                            voxString("Dismiss"),
                            onClick = dismiss,
                            variant = SignalButtonVariant.SECONDARY,
                            size = SignalButtonSize.MEDIUM,
                        )
                    }
                }
            }
            Column(
                modifier = Modifier.padding(end = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (active) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        Text(
                            formatRecordingElapsed(status.elapsedMillis),
                            style = TextStyle(
                                fontFamily = GeistMonoFontFamily,
                                fontWeight = FontWeight.Medium,
                                fontSize = 40.sp,
                                lineHeight = 44.sp,
                            ),
                            color = if (paused) c.muted else c.text,
                        )
                        CaptureRecordingWaveform(
                            level = status.level,
                            paused = paused,
                            modifier = Modifier.weight(1f).wrapContentSize(Alignment.CenterEnd, unbounded = false),
                        )
                    }
                }
                if (active) recordingControls()
                val routeSteps = if (active) emptyList() else captureRouteSteps(status, transcription)
                if (routeSteps.isEmpty()) {
                    Text(
                        recordingDetailsSubtitle(status, transcription).localized(),
                        style = SignalType.caption,
                        color = c.muted,
                    )
                } else {
                    CaptureRouteProgressSteps(routeSteps)
                }
                if (active) {
                    val liveStatusStyle = SignalType.caption
                    when (liveSpeech?.phase) {
                        LiveSpeechPhase.STARTING -> Text(voxString("Starting private live transcript…"),
                            style = liveStatusStyle,
                            color = c.faint,
                        )
                        LiveSpeechPhase.LISTENING, LiveSpeechPhase.PAUSED -> {
                            if (liveSpeech.displayText.isNotBlank()) {
                                Text(
                                    liveSpeech.displayText,
                                    style = MaterialTheme.typography.bodyLarge.copy(
                                        fontWeight = FontWeight.Medium,
                                        fontSize = 19.sp,
                                        lineHeight = 26.sp,
                                    ),
                                    color = if (paused) c.muted else c.text,
                                )
                            } else {
                                Text(
                                    voxString(if (liveSpeech.phase == LiveSpeechPhase.PAUSED) "Live transcript paused" else "Listening on this device…"),
                                    style = liveStatusStyle,
                                    color = c.faint,
                                )
                            }
                            if (liveSpeech.droppedBufferCount > 0) {
                                Text(voxString("Live preview fell behind. The complete durable recording is unaffected."),
                                    style = liveStatusStyle,
                                    color = c.warningText,
                                )
                            }
                        }
                        LiveSpeechPhase.UNAVAILABLE, LiveSpeechPhase.FAILED -> Text(voxString("Live preview is unavailable. The recording remains safe for final on-device transcription."),
                            style = liveStatusStyle,
                            color = c.faint,
                        )
                        LiveSpeechPhase.COMPLETED, null -> Unit
                    }
                }
                when (transcription?.phase) {
                    RecordingTranscriptionPhase.QUEUED -> Unit
                    RecordingTranscriptionPhase.PROCESSING -> {
                        LinearProgressIndicator(
                            progress = { transcription.progress },
                            modifier = Modifier.fillMaxWidth().height(6.dp).clip(CircleShape),
                            color = c.tint,
                            trackColor = c.well,
                            gapSize = 0.dp,
                            drawStopIndicator = {},
                        )
                        Text(voxFormat("Transcribing voice capture, %@ complete", voxFormat("%lld%%", (transcription.progress * 100).toInt())),
                            style = SignalType.monoCaption,
                            color = c.muted,
                        )
                        SignalButton(
                            voxString("Cancel Processing"),
                            onClick = cancelProcessing,
                            variant = SignalButtonVariant.SECONDARY,
                            size = SignalButtonSize.MEDIUM,
                        )
                    }
                    RecordingTranscriptionPhase.FINALIZING -> Text(
                        voxString("Finalizing transcript…"),
                        style = SignalType.caption,
                        color = c.muted,
                    )
                    RecordingTranscriptionPhase.COMPLETED -> {
                        val transcript = transcription.preferredTranscript.orEmpty()
                        Text(
                            transcript,
                            style = MaterialTheme.typography.bodyLarge,
                            color = c.text,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(SignalMetrics.FieldRadius))
                                .background(c.bg)
                                .border(1.dp, c.divider, RoundedCornerShape(SignalMetrics.FieldRadius))
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                        )
                        FlowRow(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            SignalButton(
                                voxString(if (transcription.addedToDraft) "Added" else "Add to Draft"),
                                onClick = { addToDraft(transcript) },
                                size = SignalButtonSize.MEDIUM,
                                enabled = transcript.isNotBlank() && !transcription.addedToDraft,
                                icon = if (transcription.addedToDraft) Icons.Outlined.Check else Icons.Outlined.Add,
                            )
                            SignalButton(
                                voxString("Send with Preset"),
                                onClick = { sendWithPreset(transcript) },
                                variant = SignalButtonVariant.ACCENT,
                                size = SignalButtonSize.MEDIUM,
                                enabled = transcript.isNotBlank() && !transcription.addedToDraft,
                                icon = Icons.Outlined.ArrowUpward,
                            )
                        }
                    }
                    RecordingTranscriptionPhase.FAILED -> {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(SignalMetrics.FieldRadius))
                                .background(c.errorSoft)
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(Icons.Outlined.ErrorOutline, contentDescription = null, tint = c.error, modifier = Modifier.size(18.dp))
                            Text(
                                voxString(if (transcription.failureCode == "transcriptionQuotaReached") {
                                    "The free transcription limit has been reached. The original recording is still safe."
                                } else {
                                    "Local transcription failed. The original recording is still safe."
                                }),
                                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                                style = SignalType.caption,
                                color = c.error,
                            )
                        }
                        SignalButton(
                            voxString("Retry Processing"),
                            onClick = process,
                            size = SignalButtonSize.MEDIUM,
                            icon = Icons.Outlined.Refresh,
                        )
                    }
                    RecordingTranscriptionPhase.DISCARDED -> Text(
                        voxString("Processing discarded. The original audio is still safe."),
                        style = SignalType.caption,
                        color = c.muted,
                    )
                    null -> if (status.phase == RecordingPhase.COMPLETED) {
                        SignalButton(
                            voxString("Process Recording"),
                            onClick = process,
                            size = SignalButtonSize.MEDIUM,
                            icon = Icons.Outlined.GraphicEq,
                        )
                    }
                }
                if (!active) recordingControls()
            }
        }
    }
}

internal fun recordingDetailsTitle(
    status: RecordingStatus,
    transcription: RecordingTranscriptionState?,
): VoxUiText = when (transcription?.phase) {
    RecordingTranscriptionPhase.QUEUED -> voxUiText("Preparing transcript")
    RecordingTranscriptionPhase.PROCESSING -> voxUiText(
        "Transcribing voice capture, %@ complete",
        voxUiText("%lld%%", (transcription.progress * 100).toLong()),
    )
    RecordingTranscriptionPhase.FINALIZING -> voxUiText("Finalizing transcript")
    RecordingTranscriptionPhase.COMPLETED -> voxUiText("Transcript ready")
    RecordingTranscriptionPhase.FAILED -> voxUiText("Transcription needs attention")
    RecordingTranscriptionPhase.DISCARDED -> voxUiText("Transcription cancelled")
    null -> recordingTitleUiText(status.phase)
}

internal fun recordingDetailsSubtitle(
    status: RecordingStatus,
    transcription: RecordingTranscriptionState?,
): VoxUiText = when (transcription?.phase) {
    RecordingTranscriptionPhase.QUEUED -> voxUiText("Waiting for the local model…")
    RecordingTranscriptionPhase.PROCESSING,
    RecordingTranscriptionPhase.FINALIZING,
    -> voxUiText("Processing audio on this device")
    RecordingTranscriptionPhase.COMPLETED -> if (transcription.addedToDraft) {
        voxUiText("Transcript added to Capture")
    } else {
        voxUiText("Review the transcript or send it with the selected preset")
    }
    RecordingTranscriptionPhase.FAILED -> voxUiText("The original recording is still safe on this device")
    RecordingTranscriptionPhase.DISCARDED -> voxUiText("The original recording remains available")
    null -> recordingDetailUiText(status)
}

internal fun recordingTitleUiText(phase: RecordingPhase): VoxUiText = when (phase) {
    RecordingPhase.RECORDING -> voxUiText("Recording")
    RecordingPhase.PAUSED -> voxUiText("Recording paused")
    RecordingPhase.COMPLETED -> voxUiText("Recording saved")
    RecordingPhase.INTERRUPTED -> voxUiText("Recording interrupted")
    RecordingPhase.FAILED -> voxUiText("Recording failed")
    RecordingPhase.DISCARDED -> voxUiText("Recording cancelled")
    RecordingPhase.IDLE -> voxUiText("Voice capture")
}

internal fun shouldStartAutomaticTranscription(
    recording: RecordingStatus,
    transcriptionPhase: RecordingTranscriptionPhase?,
    hasSelectedModel: Boolean,
    transcribes: Boolean = true,
): Boolean = recording.sessionID != null &&
    recording.phase == RecordingPhase.COMPLETED &&
    (hasSelectedModel || !transcribes) &&
    transcriptionPhase == null

internal fun remotePhaseForTranscription(
    phase: RecordingTranscriptionPhase,
): WearRemoteRecordingPhase? = when (phase) {
    RecordingTranscriptionPhase.QUEUED,
    -> WearRemoteRecordingPhase.QUEUED
    RecordingTranscriptionPhase.PROCESSING,
    RecordingTranscriptionPhase.FINALIZING,
    -> WearRemoteRecordingPhase.TRANSCRIBING
    RecordingTranscriptionPhase.COMPLETED -> null
    RecordingTranscriptionPhase.FAILED -> WearRemoteRecordingPhase.FAILED
    RecordingTranscriptionPhase.DISCARDED -> WearRemoteRecordingPhase.DISCARDED
}

internal fun recordingCaptureWasAccepted(result: CaptureSubmitResult): Boolean = when (result) {
    is CaptureSubmitResult.Delivered -> true
    is CaptureSubmitResult.SavedForRetry -> result.durablySaved
    is CaptureSubmitResult.NeedsPermission -> result.requestID != null
    is CaptureSubmitResult.LimitReached -> true
    is CaptureSubmitResult.DestinationRequired,
    is CaptureSubmitResult.InvalidInput,
    -> false
}

internal fun remotePhaseForCaptureResult(result: CaptureSubmitResult): WearRemoteRecordingPhase = when (result) {
    is CaptureSubmitResult.Delivered -> WearRemoteRecordingPhase.DELIVERED
    is CaptureSubmitResult.SavedForRetry,
    is CaptureSubmitResult.NeedsPermission,
    is CaptureSubmitResult.LimitReached,
    is CaptureSubmitResult.DestinationRequired,
    is CaptureSubmitResult.InvalidInput,
    -> WearRemoteRecordingPhase.FAILED
}

internal fun remoteMessageForCaptureResult(result: CaptureSubmitResult): String? = when (result) {
    is CaptureSubmitResult.Delivered -> null
    is CaptureSubmitResult.SavedForRetry -> result.reason
    is CaptureSubmitResult.NeedsPermission -> "folderAccess"
    is CaptureSubmitResult.LimitReached -> "quotaReached"
    is CaptureSubmitResult.DestinationRequired -> "destinationRequired"
    is CaptureSubmitResult.InvalidInput -> "invalidCapture"
}

internal fun remotePhaseForCaptureState(state: CaptureState): WearRemoteRecordingPhase = when (state) {
    CaptureState.COMPLETED -> WearRemoteRecordingPhase.DELIVERED
    CaptureState.DISCARDED -> WearRemoteRecordingPhase.DISCARDED
    CaptureState.RETRYABLE_FAILURE,
    CaptureState.NEEDS_PERMISSION,
    CaptureState.NEEDS_USER_ACTION,
    CaptureState.PERMANENT_FAILURE,
    -> WearRemoteRecordingPhase.FAILED
    CaptureState.QUEUED,
    CaptureState.PREPARING,
    CaptureState.MATERIALIZED,
    CaptureState.COMMITTING,
    CaptureState.UNKNOWN_OUTCOME,
    -> WearRemoteRecordingPhase.DELIVERING
}

internal fun recordingDetailUiText(status: RecordingStatus): VoxUiText = when (status.phase) {
    RecordingPhase.RECORDING -> voxUiText("Audio is staying on this device and is checkpointed every second.")
    RecordingPhase.PAUSED -> voxUiText("The recorded chunks are safe. Resume or stop when you’re ready.")
    RecordingPhase.COMPLETED -> when (status.failureCode) {
        "voiceAutoStop" -> voxUiText("Voice Auto-Stop detected the end of speech. The recording was saved locally.")
        "segmentBoundaryPersistence" -> voxUiText("A segment boundary could not be saved, so recording stopped with all audio preserved.")
        else -> voxUiText("Saved locally in %lld durable chunks.", status.chunkCount.toLong())
    }
    RecordingPhase.INTERRUPTED -> voxUiText("The audio recorded before interruption is safe and available for recovery.")
    RecordingPhase.FAILED -> voxUiText("The microphone stopped, but completed chunks remain local.")
    RecordingPhase.DISCARDED -> voxUiText("The session is marked cancelled; its source remains recoverable for now.")
    RecordingPhase.IDLE -> voxUiText("Ready")
}

internal fun formatRecordingElapsed(milliseconds: Long): String {
    val seconds = milliseconds.coerceAtLeast(0) / 1_000
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

/** The name of the audio [exportRecordingForCapture] returned: .m4a or .flac for a kept file, else .wav. */
internal fun recordingAudioDisplayName(sessionID: String, exportedUri: String?): String {
    val extension = exportedUri?.substringAfterLast('.', "")?.takeIf { it == "m4a" || it == "flac" } ?: "wav"
    return "Recording-${sessionID.take(8)}.$extension"
}

/** The largest audio a note delivery accepts (the capture repository and the transcript exporter share this limit). */
internal const val MAX_DELIVERED_AUDIO_BYTES = 100L * 1024 * 1024

/**
 * The finished High or Lossless file of a recording, else null: use the 16 kHz WAV. Lets the encoder finish
 * writing the container first. A paused recording is still being kept, so it is left alone.
 */
internal fun finishedKeptAudio(context: Context, sessionID: String): File? {
    if (RecordingStatusRegistry.status.value.let { it.sessionID == sessionID && it.isActive }) return null
    return if (KeptAudioRecorder.awaitFinalized(sessionID)) KeptAudioFiles.find(context, sessionID) else null
}

internal suspend fun exportRecordingForCapture(
    context: Context,
    client: AudioCaptureClient,
    sessionID: String,
): String? = withContext(Dispatchers.IO) {
    if (!sessionID.matches(Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"))) {
        return@withContext null
    }
    runCatching {
        // A High or Lossless recording keeps its 48 kHz file; the 16 kHz WAV is the fallback, also when
        // the kept file is too large to deliver (Lossless reaches the limit long before the WAV does).
        val kept = finishedKeptAudio(context, sessionID)?.takeIf { it.length() <= MAX_DELIVERED_AUDIO_BYTES }
        val file = if (kept != null) {
            createCaptureImportFile(context, "$sessionID-recording.${kept.extension}") { output ->
                kept.inputStream().use { it.copyTo(output) }
            }
        } else createCaptureImportFile(context, "$sessionID-recording.wav") { output ->
            check(client.exportWav(sessionID, output)) { "recordingExportFailed" }
        }
        captureImportUri(context, file).toString()
    }.getOrNull()
}

internal suspend fun configuredTranscriptAudioSource(
    context: Context,
    client: AudioCaptureClient,
    sessionID: String,
    preset: CapturePreset?,
): ConfiguredTranscriptAudioSource? {
    val resolvedPreset = preset ?: return null
    if (resolvedPreset.audioSaveMode == CaptureAudioSaveMode.OFF) return null
    val contentUri = exportRecordingForCapture(context, client, sessionID) ?: return null
    return ConfiguredTranscriptAudioSource(
        contentUri = contentUri,
        displayName = recordingAudioDisplayName(sessionID, contentUri),
        saveMode = resolvedPreset.audioSaveMode,
        attachmentsFolder = resolvedPreset.attachmentsFolder,
        audioFilenameTemplate = resolvedPreset.audioFilenameTemplate,
        presetName = resolvedPreset.name,
    )
}

@Composable
internal fun IconAction(icon: ImageVector, label: String, onClick: () -> Unit) {
    IconButton(onClick = onClick, modifier = Modifier.size(48.dp)) {
        Icon(icon, contentDescription = label, tint = Signal.colors.text)
    }
}

@Composable
internal fun ToolbarAction(
    icon: ImageVector,
    label: VoxUiText,
    enabled: Boolean,
    disabledDescription: VoxUiText = voxUiText("This action is not available yet"),
    onClick: () -> Unit = {},
) {
    val c = Signal.colors
    val description = (if (enabled) label else disabledDescription).localized()
    CaptureBarChip(onClick = onClick, enabled = enabled, description = description) {
        Icon(icon, contentDescription = null, tint = if (enabled) c.text else c.faint.copy(alpha = 0.6f), modifier = Modifier.size(20.dp))
    }
}

/**
 * Capture Bar quick action: a 36dp outlined chip with an 8dp radius inside a 48dp
 * touch target, holding an icon or a short mono glyph ("[[", "Abc").
 */
@Composable
internal fun CaptureBarChip(
    onClick: () -> Unit,
    enabled: Boolean,
    description: String,
    content: @Composable () -> Unit,
) {
    LocalCaptureBarTile.current?.let { tile ->
        CaptureBarTile(tile, onClick = onClick, enabled = enabled, description = description, content = content)
        return
    }
    if (LocalCaptureBarRinged.current) {
        ThumbRingedControl(onClick = onClick, enabled = enabled, description = description, content = content)
        return
    }
    val c = Signal.colors
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier = Modifier
            .minimumInteractiveComponentSize()
            .heightIn(min = 36.dp)
            .widthIn(min = 44.dp)
            .clip(shape)
            .border(1.dp, c.border, shape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description }
            .padding(horizontal = 12.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        content()
    }
}

@Composable
internal fun CaptureBarActionItem(
    action: CaptureBarAction,
    usesTwentyFourHourTimestamps: Boolean,
    canUndo: Boolean,
    addLink: () -> Unit,
    addMedia: () -> Unit,
    addFiles: () -> Unit,
    scanDocument: () -> Unit,
    extractText: () -> Unit,
    addSketch: () -> Unit,
    addCurrentLocation: () -> Unit,
    undo: () -> Unit,
    editorCommand: (CaptureComposerCommand) -> Unit,
    paste: () -> Unit,
    showDueDate: () -> Unit,
) {
    when (action) {
        CaptureBarAction.ADD_MEDIA -> ToolbarAction(Icons.Outlined.Image, voxUiText("Add media"), enabled = true, onClick = addMedia)
        CaptureBarAction.ADD_FILES -> ToolbarAction(Icons.Outlined.AttachFile, voxUiText("Add files"), enabled = true, onClick = addFiles)
        CaptureBarAction.SCAN_DOCUMENT -> ToolbarAction(Icons.Outlined.Description, voxUiText("Scan document"), enabled = true, onClick = scanDocument)
        CaptureBarAction.EXTRACT_TEXT -> ToolbarAction(Icons.Outlined.DocumentScanner, voxUiText("Extract text from journal images"), enabled = true, onClick = extractText)
        CaptureBarAction.UNDO -> ToolbarAction(
            Icons.AutoMirrored.Outlined.Undo,
            voxUiText("Undo"),
            enabled = canUndo,
            disabledDescription = voxUiText("Nothing to undo"),
            onClick = undo,
        )
        CaptureBarAction.FORMAT_MARKDOWN -> MarkdownFormatMenu(editorCommand)
        CaptureBarAction.MARKDOWN_LINK -> ToolbarAction(Icons.Outlined.Link, voxUiText("Markdown link"), enabled = true) {
            editorCommand(CaptureComposerCommand.MarkdownLink())
        }
        CaptureBarAction.DUE_DATE -> ToolbarAction(Icons.Outlined.Alarm, voxUiText("Set due date"), enabled = true, onClick = showDueDate)
        CaptureBarAction.CHECKLIST -> ToolbarAction(Icons.Outlined.CheckBox, voxUiText("Checklist"), enabled = true) {
            editorCommand(CaptureComposerCommand.TaskCheckbox)
        }
        CaptureBarAction.BULLET_LIST -> ToolbarAction(Icons.AutoMirrored.Outlined.FormatListBulleted, voxUiText("Bullet list"), enabled = true) {
            editorCommand(CaptureComposerCommand.Bullet)
        }
        CaptureBarAction.PASTE -> ToolbarAction(Icons.Outlined.ContentPaste, voxUiText("Paste"), enabled = true, onClick = paste)
        CaptureBarAction.INTERNAL_LINK -> ToolbarTextAction("[[", voxUiText("Internal link")) {
            editorCommand(CaptureComposerCommand.WikiLink())
        }
        CaptureBarAction.SKETCH -> ToolbarAction(Icons.Outlined.Edit, voxUiText("Sketch"), enabled = true, onClick = addSketch)
        CaptureBarAction.CURRENT_LOCATION -> ToolbarAction(Icons.Outlined.LocationOn, voxUiText("Insert current location"), enabled = true, onClick = addCurrentLocation)
        CaptureBarAction.TIMESTAMP -> ToolbarAction(Icons.Outlined.Schedule, voxUiText("Insert timestamp"), enabled = true) {
            val pattern = if (usesTwentyFourHourTimestamps) "HH:mm yyyy-MM-dd" else "h:mm a yyyy-MM-dd"
            editorCommand(CaptureComposerCommand.ReplaceSelection(SimpleDateFormat(pattern, Locale.US).format(Date())))
        }
        CaptureBarAction.DATE -> ToolbarAction(Icons.Outlined.CalendarToday, voxUiText("Insert date"), enabled = true) {
            editorCommand(CaptureComposerCommand.ReplaceSelection(SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())))
        }
        CaptureBarAction.TEXT_CASE -> TextCaseMenu(editorCommand)
    }
}

@Composable
internal fun ToolbarTextAction(text: String, label: VoxUiText, onClick: () -> Unit) {
    val localizedLabel = label.localized()
    CaptureBarChip(onClick = onClick, enabled = true, description = localizedLabel) {
        Text(text, style = MaterialTheme.typography.labelMedium.copy(fontFamily = GeistMonoFontFamily, fontWeight = FontWeight.Medium), color = Signal.colors.text)
    }
}

@Composable
internal fun MarkdownFormatMenu(command: (CaptureComposerCommand) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        ToolbarAction(Icons.Outlined.TextFields, voxUiText("Format Markdown"), enabled = true) { expanded = true }
        CaptureSignalMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            CommandMenuItem(voxUiText("Bold"), CaptureComposerCommand.ToggleBold, command) { expanded = false }
            CommandMenuItem(voxUiText("Italic"), CaptureComposerCommand.ToggleItalic, command) { expanded = false }
            CommandMenuItem(voxUiText("Hashtag"), CaptureComposerCommand.InsertHashtag, command) { expanded = false }
            SignalDivider(Modifier.padding(vertical = 4.dp))
            (1..6).forEach { level ->
                CommandMenuItem(voxUiText("Heading %lld", level.toLong()), CaptureComposerCommand.Heading(level), command) { expanded = false }
            }
        }
    }
}

@Composable
internal fun TextCaseMenu(command: (CaptureComposerCommand) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        ToolbarTextAction("Abc", voxUiText("Change text case")) { expanded = true }
        CaptureSignalMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            CommandMenuItem(voxUiText("Lowercase"), CaptureComposerCommand.Lowercase, command) { expanded = false }
            CommandMenuItem(voxUiText("Uppercase"), CaptureComposerCommand.Uppercase, command) { expanded = false }
            CommandMenuItem(voxUiText("Sentence case"), CaptureComposerCommand.SentenceCase, command) { expanded = false }
            CommandMenuItem(voxUiText("Capitalize case"), CaptureComposerCommand.CapitalizeWords, command) { expanded = false }
            CommandMenuItem(voxUiText("Slugify case"), CaptureComposerCommand.Slugify, command) { expanded = false }
        }
    }
}

@Composable
internal fun CommandMenuItem(
    label: VoxUiText,
    value: CaptureComposerCommand,
    command: (CaptureComposerCommand) -> Unit,
    dismiss: () -> Unit,
) {
    DropdownMenuItem(
        text = { Text(label.localized(), style = MaterialTheme.typography.bodyLarge) },
        onClick = {
            dismiss()
            command(value)
        },
        colors = MenuDefaults.itemColors(textColor = Signal.colors.text),
        modifier = Modifier.heightIn(min = 48.dp),
    )
}

/** Dropdown menu on a white bordered card (no tonal elevation). */
@Composable
internal fun CaptureSignalMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    val c = Signal.colors
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        shape = RoundedCornerShape(SignalMetrics.GroupRadius),
        containerColor = c.card,
        tonalElevation = 0.dp,
        shadowElevation = 8.dp,
        border = BorderStroke(1.dp, c.border),
        content = content,
    )
}

@Composable
internal fun DueDateDialog(onDismiss: () -> Unit, onInsert: (String) -> Unit) {
    fun token(calendar: Calendar): String = "(@${SimpleDateFormat("yyyy-MM-dd", Locale.US).format(calendar.time)})"
    fun calendarAfter(days: Int): Calendar = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, days) }
    val today = remember { Calendar.getInstance() }
    val tomorrow = remember { calendarAfter(1) }
    val weekend = remember {
        Calendar.getInstance().apply {
            val day = get(Calendar.DAY_OF_WEEK)
            val daysUntilWeekend = when (day) {
                Calendar.SATURDAY, Calendar.SUNDAY -> 0
                else -> (Calendar.SATURDAY - day + 7) % 7
            }
            add(Calendar.DAY_OF_YEAR, daysUntilWeekend)
        }
    }
    val c = Signal.colors
    CaptureSignalDialog(
        onDismissRequest = onDismiss,
        title = voxString("Set due date"),
        confirmButton = {},
        dismissButton = {
            SignalButton(voxString("Cancel"), onClick = onDismiss, variant = SignalButtonVariant.TERTIARY, size = SignalButtonSize.MEDIUM)
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(voxString("Insert an Obsidian-compatible due-date token at the current selection."),
                style = SignalType.caption,
                color = c.muted,
            )
            CaptureDialogGroup {
                listOf(
                    voxString("Today") to token(today),
                    voxString("Tomorrow") to token(tomorrow),
                    voxString("This Weekend") to token(weekend),
                ).forEachIndexed { index, (label, value) ->
                    if (index > 0) SignalRowDivider()
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp)
                            .clickable(role = Role.Button) { onInsert(value) }
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        SignalIconTile(Icons.Outlined.CalendarToday, primary = index == 0)
                        Text(label, style = SignalType.rowTitle, color = c.text, modifier = Modifier.weight(1f))
                        Text(value, style = SignalType.monoCaption, color = c.muted, maxLines = 1)
                    }
                }
            }
        }
    }
}

@Composable
internal fun LinkAttachment(url: String, remove: () -> Unit) {
    val c = Signal.colors
    SignalCard(
        modifier = Modifier.fillMaxWidth(),
        padding = PaddingValues(start = 10.dp, end = 0.dp, top = 0.dp, bottom = 0.dp),
        radius = SignalMetrics.GroupRadius,
    ) {
        Row(
            modifier = Modifier.heightIn(min = 56.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SignalIconTile(Icons.Outlined.Link, primary = true)
            Spacer(Modifier.width(10.dp))
            Text(
                url,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = SignalType.mono,
                color = c.text,
            )
            IconButton(onClick = remove, modifier = Modifier.size(48.dp)) {
                Icon(Icons.Outlined.Close, contentDescription = voxFormat("Remove %@", voxString("Link")), tint = c.muted, modifier = Modifier.size(18.dp))
            }
        }
    }
}

@Composable
internal fun AttachmentChip(attachment: CaptureAttachment, remove: () -> Unit) {
    val c = Signal.colors
    SignalCard(
        padding = PaddingValues(start = 10.dp, end = 0.dp, top = 0.dp, bottom = 0.dp),
        radius = SignalMetrics.GroupRadius,
    ) {
        Row(
            modifier = Modifier.heightIn(min = 56.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SignalIconTile(if (attachment.isImage) Icons.Outlined.Image else Icons.Outlined.AttachFile)
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.width(150.dp), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(attachment.displayName, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelMedium, color = c.text)
                Text(
                    formatAttachmentSize(attachment.byteCount),
                    color = c.muted,
                    style = SignalType.monoCaption,
                )
            }
            IconButton(onClick = remove, modifier = Modifier.size(48.dp)) {
                Icon(Icons.Outlined.Close, contentDescription = voxFormat("Remove %@", attachment.displayName), tint = c.muted, modifier = Modifier.size(18.dp))
            }
        }
    }
}

internal fun formatAttachmentSize(bytes: Long): String = when {
    bytes >= 1024 * 1024 -> "%.1f MB".format(Locale.getDefault(), bytes / (1024.0 * 1024.0))
    bytes >= 1024 -> "%.1f KB".format(Locale.getDefault(), bytes / 1024.0)
    else -> "$bytes B"
}

@Composable
internal fun LinkDialog(initialValue: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var value by rememberSaveable(initialValue) { mutableStateOf(initialValue) }
    val normalizedLink = CaptureWebLink.normalize(value)
    CaptureSignalDialog(
        onDismissRequest = onDismiss,
        title = voxString("Capture Link"),
        confirmButton = {
            SignalButton(voxString("Add"), onClick = { normalizedLink?.let(onSave) }, enabled = normalizedLink != null, size = SignalButtonSize.MEDIUM)
        },
        dismissButton = {
            SignalButton(voxString("Cancel"), onClick = onDismiss, variant = SignalButtonVariant.TERTIARY, size = SignalButtonSize.MEDIUM)
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedTextField(
                value = value,
                onValueChange = { value = it.take(8_192) },
                label = { Text(voxString("Web address")) },
                placeholder = { Text(voxString("https://example.com")) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                singleLine = true,
                shape = SignalFieldShape,
                colors = signalTextFieldColors(),
                textStyle = SignalType.mono.copy(fontSize = 15.sp),
                leadingIcon = { Icon(Icons.Outlined.Link, contentDescription = null, tint = Signal.colors.muted) },
                modifier = Modifier.fillMaxWidth(),
            )
            Text(voxString("The link stays in your durable draft until the note is captured."),
                style = SignalType.caption,
                color = Signal.colors.muted,
            )
        }
    }
}

/** Speech inserted into a bound note at [at], separated from neighbouring words by single spaces. */
internal fun insertSpokenText(text: String, at: Int, spoken: String): String {
    val position = at.coerceIn(0, text.length)
    val before = text.substring(0, position)
    val after = text.substring(position)
    val spacer = if (before.isEmpty() || before.last().isWhitespace()) "" else " "
    val trailing = if (after.isNotEmpty() && !after.first().isWhitespace()) " " else ""
    return before + spacer + spoken + trailing + after
}
