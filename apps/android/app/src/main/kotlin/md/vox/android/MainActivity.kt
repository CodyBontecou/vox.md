package md.vox.android

import md.vox.android.ui.Signal
import md.vox.android.ui.SignalBanner
import md.vox.android.ui.SignalInvertedCard
import md.vox.android.ui.SignalButton
import md.vox.android.ui.SignalCard
import md.vox.android.ui.SignalIconTile
import md.vox.android.ui.SignalMetrics
import md.vox.android.ui.SignalStatus
import md.vox.android.ui.SignalType
import md.vox.android.ui.SignalWordmark
import md.vox.android.ui.VoxTheme
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.lifecycle.withResumed
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.graphics.Color

import android.Manifest
import android.app.Activity
import androidx.compose.runtime.DisposableEffect
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.IntentSenderRequest
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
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
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.NavHost
import androidx.compose.foundation.layout.isImeVisible
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.RESULT_FORMAT_JPEG
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.RESULT_FORMAT_PDF
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.SCANNER_MODE_FULL
import md.vox.android.capturedomain.CaptureRouteOverride
import md.vox.android.capturedomain.CaptureURLDeliverySettings
import md.vox.android.capturedomain.normalizedTranscriptProperty
import md.vox.android.capturedomain.CaptureHeadingPosition
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CaptureAttachment
import md.vox.android.ui.GeistMonoFontFamily
import md.vox.android.capturedomain.CaptureComposerCommand
import md.vox.android.capturedomain.CaptureInsertionFormatter
import md.vox.android.capturedomain.CaptureComposerTextEditor
import md.vox.android.capturedomain.CaptureBarAction
import md.vox.android.capturedomain.CaptureBarConfiguration
import md.vox.android.capturedomain.CaptureHistoryItem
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
import md.vox.android.capturedomain.forAudioOnlyDelivery
import md.vox.android.capturedomain.CaptureAudioEmbedPlacement
import md.vox.android.capturedomain.CaptureExportFileFormat
import md.vox.android.capturedomain.CaptureExportFileMode
import md.vox.android.capturedomain.CaptureExportYAMLProperty
import md.vox.android.capturedomain.CapturePresetExportSettings
import md.vox.android.capturedomain.CaptureWatchOutputMode
import md.vox.android.capturedomain.CapturePreset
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
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.deleteRetainedAndKeptAudio
import md.vox.android.platformservices.CurrentLocationResolver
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
import md.vox.android.platformservices.VocabularyTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.RecordingTranscriptionState
import md.vox.android.platformservices.SpeechModelManager
import md.vox.android.platformservices.SpeechModelSelectionMode
import md.vox.android.capturedomain.FreeAllowance
import md.vox.android.platformservices.FreeNotesRegistry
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

private const val EXTERNAL_REQUEST_HANDLED_KEY = "md.vox.android.externalRequestHandled"

class MainActivity : AppCompatActivity() {
    private var externalCaptureRequest by mutableStateOf<ExternalCaptureRequest?>(null)
    /** Debug builds: `force-appearance` pins light or dark (changelog QA, mirrors iOS). */
    private var forcedAppearance by mutableStateOf<String?>(null)
    /** Bumped when debug changelog overrides arrive, so the What's New check runs again. */
    private var changelogRefreshToken by mutableIntStateOf(0)
    /** Bumped when a Route link arrives; the payload waits in [PortableRouteImportStore] until first run is over. */
    private var routeLinkToken by mutableIntStateOf(0)
    /** Bumped when the debug e2e seed rewrote the stores: the content restarts on new ViewModels. */
    private var seedToken by mutableIntStateOf(0)

    private fun acceptRouteLink(intent: Intent?) {
        val payload = RouteLinks.payload(intent) ?: return
        PortableRouteImportStore(this).setPendingPayload(payload)
        routeLinkToken++
    }

    private fun applyChangelogDebugOverrides(intent: Intent?) {
        val overrides = VoxReleaseNotes.debugOverrides(this, intent) ?: return
        VoxReleaseNotes.applyDebugOverrides(this, overrides)
        if (overrides.seed == DebugE2eSeed.VALUE && DebugE2eSeed.apply(this, application as VoxApplication)) {
            // Running screens hold the old state, and so does their ViewModel (it still says "no
            // destination", so a cold start stayed on first-run setup and never showed the composer).
            // Start the content over on fresh ViewModels. Not recreate(): a keyboard open across it
            // is never reported to the new window's insets, so the composer ignored it.
            seedToken++
        }
        overrides.appearance?.let { forcedAppearance = it.takeIf { value -> value == "light" || value == "dark" } }
        changelogRefreshToken++
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            AppMilestones.applyDebugIntent(this, intent)
            applyChangelogDebugOverrides(intent)
            // Captures a process death interrupted resume on this launch, not after the
            // regular drain's retry backoff.
            CaptureDrainWorker.scheduleOnLaunch(this)
        }
        if (RouteLinks.shouldAcceptOnCreate(intent?.flags, isRestored = savedInstanceState != null)) acceptRouteLink(intent)
        val restoredRequestHandled = savedInstanceState?.getBoolean(EXTERNAL_REQUEST_HANDLED_KEY, true)
        if (ExternalCaptureRequestParser.shouldParseOnCreate(intent?.flags, restoredRequestHandled)) {
            externalCaptureRequest = ExternalCaptureRequestParser.parse(intent)
        }
        enableEdgeToEdge()
        val root = (application as VoxApplication).compositionRoot
        setContent {
            val darkTheme = when (forcedAppearance) {
                "dark" -> true
                "light" -> false
                else -> androidx.compose.foundation.isSystemInDarkTheme()
            }
            // A forced appearance (debug QA) must also flip the system bar icons; `system`
            // goes back to the default edge-to-edge style that follows the system theme.
            val forced = forcedAppearance
            LaunchedEffect(forced) {
                when (forced) {
                    "dark", "light" -> enableEdgeToEdge(
                        statusBarStyle = systemBarStyle(dark = forced == "dark"),
                        navigationBarStyle = systemBarStyle(dark = forced == "dark"),
                    )
                    else -> enableEdgeToEdge()
                }
            }
            VoxTheme(darkTheme = darkTheme) {
                Box(Modifier.semantics { testTagsAsResourceId = true }) {
                  key(seedToken) {
                    val model: CaptureViewModel = viewModel(key = "capture-$seedToken", factory = CaptureViewModel.factory(root.captureRepository, root.liveNoteStore, root.liveNoteStore, root.liveNoteStore))
                    VoxApp(
                        model = model,
                        billingManager = root.billingManager,
                        externalCaptureRequest = externalCaptureRequest,
                        consumeExternalCaptureRequest = { correlationID ->
                            if (externalCaptureRequest?.correlationID == correlationID) externalCaptureRequest = null
                        },
                        changelogRefreshToken = changelogRefreshToken,
                        routeLinkToken = routeLinkToken,
                    )
                    // Debug e2e marker: the app's first screen is composed, whichever screen that is. A tiny
                    // box mid-screen, so neither the status bar nor an open keyboard covers it.
                    Box(Modifier.align(Alignment.CenterStart).size(4.dp).testTag("vox-app-root"))
                  }
                }
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        // An unconsumed request is re-parsed after recreation; a consumed one must not be replayed.
        outState.putBoolean(EXTERNAL_REQUEST_HANDLED_KEY, externalCaptureRequest == null)
    }

    private fun systemBarStyle(dark: Boolean): SystemBarStyle =
        if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        AppMilestones.applyDebugIntent(this, intent)
        applyChangelogDebugOverrides(intent)
        acceptRouteLink(intent)
        ExternalCaptureRequestParser.parse(intent)?.let { externalCaptureRequest = it }
    }

    override fun onResume() {
        super.onResume()
        (application as VoxApplication).compositionRoot.billingManager.refresh()
    }
}

internal enum class Destination(val route: String) {
    Capture("capture"),
    History("history"),
    Settings("settings"),
    Presets("presets"),
    CaptureBar("capture-bar"),
    Vocabulary("vocabulary"),
    Scanner("scanner"),
    Stats("stats"),
    Models("models"),
    RecordingQueue("recording-queue"),
    AppLanguage("app-language"),
    DebugLog("debug-log"),
    Upgrade("upgrade"),
    /** The paywall opened on its plans page, from Settings > Subscription > Change plan. */
    UpgradePlans("upgrade-plans"),
    Subscription("subscription"),
}

internal const val PRESET_EDITOR_ROUTE = "preset-editor"
internal const val HISTORY_DETAIL_ROUTE = "history-detail"
internal const val TRANSCRIPT_DETAIL_ROUTE = "transcript-detail"
internal const val DEFAULT_CAPTURE_PRESET_ID = "33333333-3333-4333-8333-333333333333"

@Composable
internal fun VoxApp(
    model: CaptureViewModel,
    billingManager: PlayBillingManager,
    externalCaptureRequest: ExternalCaptureRequest?,
    consumeExternalCaptureRequest: (String) -> Unit,
    changelogRefreshToken: Int = 0,
    routeLinkToken: Int = 0,
) {
    val state by model.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    LaunchedEffect(state.presetCollection) { VoxPresetWidgetProvider.refreshAll(context) }
    if (state.pendingWidgetPresetID != null) {
        AlertDialog(onDismissRequest = model::dismissWidgetPreset,
            title = { Text(voxString("Use this preset for your draft?")) },
            text = { Text(voxString("Your text and attachments will be kept. One-off routing will reset.")) },
            confirmButton = { TextButton(onClick = model::confirmWidgetPreset) { Text(voxString("Use preset")) } },
            dismissButton = { TextButton(onClick = model::dismissWidgetPreset) { Text(voxString("Cancel")) } })
    }
    val recordingClient = remember(context) { AudioCaptureClient(context) }
    val recordingStatus by RecordingStatusRegistry.status.collectAsStateWithLifecycle()
    val liveSpeechState by LiveSpeechRegistry.state.collectAsStateWithLifecycle()
    val transcriptionClient = remember(context) { VocabularyTranscriptionClient.get(context) }
    val transcriptionStates by transcriptionClient.states.collectAsStateWithLifecycle()
    val recordingPolicyStore = remember(context) { RecordingJobPolicyStore.get(context) }
    val configuredTranscriptExporter = remember(context) { AndroidConfiguredTranscriptExporter(context) }
    val configuredExportReceiptStore = remember(context) { ConfiguredTranscriptExportReceiptStore(context) }
    val billingState by billingManager.state.collectAsStateWithLifecycle()
    val freeNotesUsed by FreeNotesRegistry.used.collectAsStateWithLifecycle()
    val freeNotes = billingState.freeNotes(freeNotesUsed)
    val transcriptionUsage by transcriptionClient.usage.collectAsStateWithLifecycle()
    // A recording was started with no free note left: the plans open instead, over any open note.
    var opensPlans by remember { mutableStateOf(false) }
    // The composer was opened while a free note was left; what is in it may be finished.
    var startedWithFreeNote by rememberSaveable { mutableStateOf(false) }
    val modelManager = remember(context) { SpeechModelManager.get(context) }
    val modelManagerState by modelManager.state.collectAsStateWithLifecycle()
    val automaticConfiguredExportAttempts = remember { mutableSetOf<String>() }
    val reportedWearCaptureStates = remember { mutableMapOf<String, CaptureState>() }
    val microphonePermissions = remember {
        buildList {
            add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) add(Manifest.permission.POST_NOTIFICATIONS)
        }.toTypedArray()
    }
    var pendingRecordingPreset by remember { mutableStateOf<CapturePreset?>(null) }
    // Whether the system offered the rationale before this request; together with the
    // reading afterwards it tells a permanent denial (Capture then offers Open Settings)
    // from a first refusal or a dismissed dialog.
    var microphoneRationaleBeforeRequest by remember { mutableStateOf(false) }
    val microphonePermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { grants ->
        val preset = pendingRecordingPreset
        pendingRecordingPreset = null
        val granted = grants[Manifest.permission.RECORD_AUDIO] == true
        if (Manifest.permission.RECORD_AUDIO in grants) {
            AppMilestones.record(AppMilestoneName.MICROPHONE_ACCESS, AppMilestoneLabels.microphone(granted))
        }
        MicrophonePermissionMemory.recordResult(
            context,
            granted = granted,
            rationaleBefore = microphoneRationaleBeforeRequest,
            rationaleAfter = MicrophonePermissionMemory.shouldShowRationale(context.findActivity()),
        )
        val billing = billingManager.state.value
        if (granted && preset != null && !billing.hasAccessEnded) {
            if (billing.freeNotes(FreeNotesRegistry.used.value).isSpent) opensPlans = true else recordingClient.start(preset)
        }
    }
    val startRecording: () -> Unit = {
        recordingClient.dismissResult()
        val preset = state.presetCollection?.activePreset?.resolvingEntryTemplate(
            state.entryTemplates,
            state.draft.entryTemplateIDOverride,
        )?.copy(entryTemplateID = null)
        val billing = billingManager.state.value
        if (billing.hasAccessEnded) {
            model.presentNotice(voxUiText("New captures and edits need Vox.md."))
        } else if (billing.freeNotes(FreeNotesRegistry.used.value).isSpent) {
            opensPlans = true
        } else if (preset == null) {
            model.presentNotice(voxUiText("Choose an enabled Capture Preset before recording."))
        } else if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            recordingClient.start(preset)
        } else {
            pendingRecordingPreset = preset
            microphoneRationaleBeforeRequest = MicrophonePermissionMemory.shouldShowRationale(context.findActivity())
            microphonePermissionLauncher.launch(microphonePermissions)
        }
    }
    LaunchedEffect(recordingStatus.sessionID, recordingStatus.phase) {
        KeyboardRouteClaims.get(context).resume()
        PrivacySafeDebugLog.record(
            context,
            PrivacySafeDebugLog.Event.RECORDING_PHASE_CHANGED,
            mapOf("phase" to recordingStatus.phase.name.lowercase(Locale.ROOT)),
        )
        val completed = recordingClient.recordings()
            .filter { it.phase == RecordingPhase.COMPLETED && it.sessionID != null }
            .map { recording ->
                CompletedRecordingActivity(
                    sessionID = requireNotNull(recording.sessionID),
                    completedAtEpochMillis = recording.createdAtEpochMillis + recording.elapsedMillis,
                    durationMillis = recording.elapsedMillis,
                )
            }
        model.reconcileCompletedRecordings(completed)
    }
    LaunchedEffect(
        recordingStatus.sessionID,
        recordingStatus.phase,
        modelManagerState.selectedReadyModel?.descriptor?.id,
    ) {
        val sessionID = recordingStatus.sessionID ?: return@LaunchedEffect
        val phase = transcriptionStates[sessionID]?.phase
        val processingPolicy = recordingPolicyStore.policy(sessionID).processing
        if (processingPolicy == RecordingProcessingPolicy.WHEN_IDLE && recordingStatus.phase == RecordingPhase.COMPLETED) {
            kotlinx.coroutines.delay(2_000)
        }
        val canStartForPolicy = shouldProcessRecordingAutomatically(
            processingPolicy,
            appIsIdle = processingPolicy == RecordingProcessingPolicy.WHEN_IDLE && !RecordingStatusRegistry.status.value.isActive,
        )
        if (canStartForPolicy && shouldStartAutomaticTranscription(
                recordingStatus,
                phase,
                modelManagerState.selectedReadyModel != null,
                transcribes = recordingClient.frozenPreset(sessionID)?.transcriptionEnabled != false,
            )) {
            transcriptionClient.process(sessionID)
        }
    }
    // Captures the free notes held back, and Watch recordings, continue as soon as there is access.
    LaunchedEffect(billingState.hasUnlimitedAccess, state.isLoading) {
        if (state.isLoading || !billingState.hasUnlimitedAccess) return@LaunchedEffect
        CaptureDrainWorker.schedule(context)
        withContext(Dispatchers.IO) { recordingClient.recordings() }
            .filter { recording ->
                val id = recording.sessionID
                id != null && recording.phase == RecordingPhase.COMPLETED && recordingClient.isImportedFromWear(id) &&
                    recordingClient.frozenPreset(id)?.watchOutputMode == CaptureWatchOutputMode.RECORDING_ONLY &&
                    WearRecordingOnlyReceiptStore(context).read(id) == null
            }
            .forEach { WearRecordingOnlyDeliveryWorker.enqueue(context, requireNotNull(it.sessionID), it.chunkCount) }
    }
    LaunchedEffect(modelManagerState.selectedReadyModel?.descriptor?.id, state.isLoading, billingState.hasUnlimitedAccess) {
        if (state.isLoading || modelManagerState.selectedReadyModel == null || !billingState.hasUnlimitedAccess) return@LaunchedEffect
        recordingClient.recordings().asSequence()
            .filter { recording ->
                val id = recording.sessionID
                id != null && recording.phase == RecordingPhase.COMPLETED && recordingClient.isImportedFromWear(id)
            }
            .forEach { recording ->
                val id = requireNotNull(recording.sessionID)
                val preset = recordingClient.frozenPreset(id)
                val transcription = transcriptionStates[id]
                if (preset?.watchOutputMode == CaptureWatchOutputMode.TRANSCRIBE_AND_CAPTURE &&
                    (transcription == null ||
                        (transcription.phase == RecordingTranscriptionPhase.FAILED &&
                            transcription.failureCode in setOf("modelNotInstalled", "transcriptionQuotaReached")))
                ) {
                    WearTranscriptDeliveryWorker.enqueue(context, id, recording.chunkCount)
                }
            }
    }
    LaunchedEffect(transcriptionStates, state.isLoading, state.history) {
        val now = System.currentTimeMillis()
        transcriptionStates.values.forEach { transcription ->
            val frozenPreset = recordingClient.frozenPreset(transcription.sessionID)
                ?.let { if (transcription.audioOnly) it.forAudioOnlyDelivery() else it }
            val exportSettings = frozenPreset?.exportSettings
            val configuredExportIsReady = transcription.phase == RecordingTranscriptionPhase.COMPLETED &&
                exportSettings?.usesCustomExportSettings == true && exportSettings.exportEnabled
            val configuredExportWasCompleted = if (configuredExportIsReady) {
                withContext(Dispatchers.IO) { configuredExportReceiptStore.wasExported(transcription.sessionID) }
            } else true
            if (transcription.phase == RecordingTranscriptionPhase.COMPLETED &&
                exportSettings?.usesCustomExportSettings == true && exportSettings.exportEnabled &&
                !configuredExportWasCompleted &&
                automaticConfiguredExportAttempts.add(transcription.sessionID)
            ) {
                val configuredAudioSource = configuredTranscriptAudioSource(
                    context = context,
                    client = recordingClient,
                    sessionID = transcription.sessionID,
                    preset = frozenPreset,
                )
                val audioWasRequired = frozenPreset.audioSaveMode != CaptureAudioSaveMode.OFF
                val exportResult = if (audioWasRequired && configuredAudioSource == null) {
                    ConfiguredTranscriptExportResult.Failed(
                        ConfiguredTranscriptExportFailure.RETAINED_AUDIO_UNAVAILABLE,
                    )
                } else {
                    withContext(Dispatchers.IO) {
                        configuredTranscriptExporter.export(transcription, exportSettings, configuredAudioSource)
                    }
                }
                when (val result = exportResult) {
                    ConfiguredTranscriptExportResult.Disabled -> Unit
                    is ConfiguredTranscriptExportResult.Exported -> {
                        AppMilestones.record(AppMilestoneName.FIRST_CAPTURE)
                        if (!withContext(Dispatchers.IO) { configuredExportReceiptStore.markExported(transcription.sessionID) }) {
                            model.presentNotice(voxUiText("The transcript was exported, but its local delivery receipt could not be saved."))
                        }
                    }
                    is ConfiguredTranscriptExportResult.Failed -> model.presentNotice(result.reason.uiText())
                }
            }
            RecordingRetentionWorker.schedule(
                context = context,
                sessionID = transcription.sessionID,
                policy = recordingPolicyStore.policy(transcription.sessionID),
                transcriptionCompletedAtEpochMillis = transcription.completedAtEpochMillis,
                nowEpochMillis = now,
            )
            if (shouldDeleteRecordingAudio(
                    policy = recordingPolicyStore.policy(transcription.sessionID),
                    transcriptionCompleted = transcription.phase == RecordingTranscriptionPhase.COMPLETED,
                    completedAtEpochMillis = transcription.completedAtEpochMillis,
                    nowEpochMillis = now,
                )
            ) {
                recordingClient.deleteRetainedAndKeptAudio(context, transcription.sessionID)
            }
        }
    }
    LaunchedEffect(state.history) {
        state.history.asSequence().filter { it.captureSource == "wear" }.forEach { item ->
            if (reportedWearCaptureStates[item.requestID] == item.state) return@forEach
            val posted = withContext(Dispatchers.IO) {
                PhoneWearBridge.postStatus(
                    context,
                    item.requestID,
                    remotePhaseForCaptureState(item.state),
                    minimumRevision = 0,
                    frontier = Int.MAX_VALUE,
                )
            }
            if (posted) reportedWearCaptureStates[item.requestID] = item.state
        }
    }
    LaunchedEffect(state.presetCollection) {
        state.presetCollection?.let { PhoneWearBridge.publishPresets(context, it) }
    }
    LaunchedEffect(externalCaptureRequest?.correlationID, state.isLoading) {
        val request = externalCaptureRequest ?: return@LaunchedEffect
        if (state.isLoading) return@LaunchedEffect
        PrivacySafeDebugLog.record(
            context,
            PrivacySafeDebugLog.Event.EXTERNAL_CAPTURE_RECEIVED,
            mapOf(
                "source" to request.captureSource,
                "attachments" to request.attachmentUris.size.toString(),
            ),
        )
        // A share can start the app: the count of free notes may still be loading.
        val freeNotesUsedNow = withTimeoutOrNull(1_000) { FreeNotesRegistry.used.first { it != null } }
        val areFreeNotesSpent = billingManager.state.value.freeNotes(freeNotesUsedNow).isSpent
        // A share starts a new note, so it waits behind the plans as a draft.
        if (areFreeNotesSpent) startedWithFreeNote = false
        model.acceptExternalCapture(
            text = request.text,
            url = request.url,
            presetID = request.presetID,
            correlationID = request.correlationID,
            sourceLabel = request.sourceLabel,
            captureSource = request.captureSource,
            attachmentUris = request.attachmentUris,
            areFreeNotesSpent = areFreeNotesSpent,
        )
        if (request.action == ExternalCaptureAction.RECORD) startRecording()
        consumeExternalCaptureRequest(request.correlationID)
    }
    var retryAfterSelection by remember { mutableStateOf<String?>(null) }
    val treePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) {
            runCatching {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            }
            val retry = retryAfterSelection
            retryAfterSelection = null
            model.saveDestination(uri.toString(), queryTreeDisplayName(context, uri), retry)
        }
    }
    val openTree: (String?) -> Unit = { requestID ->
        retryAfterSelection = requestID
        treePicker.launch(null)
    }

    // First run shows once: it starts only without a destination and stays up (across the folder
    // pick) until Start capturing. Anyone who already has a destination is marked complete.
    var onboardingCompleted by remember { mutableStateOf(OnboardingPreferences.isCompleted(context)) }
    var onboardingActive by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.isLoading, state.destination != null, onboardingActive, onboardingCompleted) {
        if (!state.isLoading && state.destination != null && !onboardingActive && !onboardingCompleted) {
            OnboardingPreferences.markCompleted(context)
            onboardingCompleted = true
        }
    }
    val finishOnboarding = {
        // A new install starts with nothing to catch up on: no What's New after setup.
        VoxReleaseNotes.markSeen(context, VoxReleaseNotes.currentVersion(context))
        OnboardingPreferences.markCompleted(context)
        onboardingCompleted = true
        onboardingActive = false
    }
    val starterPresets = starterPresets(StarterRoute.entries.toSet()).toMap()

    val showFirstRun = !onboardingCompleted && (onboardingActive || (!state.isLoading && state.destination == null))
    if (showFirstRun && !onboardingActive) SideEffect { onboardingActive = true }

    // What's New: once after an update, over the app (never over first-run setup).
    val canShowChangelog = !showFirstRun && !state.isLoading && state.destination != null
    val changelogLaunch = if (canShowChangelog) rememberChangelogLaunchState(changelogRefreshToken) else null
    CompositionLocalProvider(LocalDefersCaptureFocusForReleaseNotes provides (changelogLaunch?.isShowing == true)) {
    when {
        showFirstRun -> FirstRunFlow(
            destination = state.destination,
            notice = state.notice?.localized(),
            isBusy = state.isLoading || state.isSavingConfiguration,
            onChooseFolder = { openTree(null) },
            onStartCapturing = { selection ->
                val presets = StarterRoute.installOrder.filter { it in selection }.mapNotNull(starterPresets::get)
                if (presets.isEmpty()) {
                    finishOnboarding()
                } else {
                    model.installStarterPresets(presets, activePresetID = starterPresets[StarterRoute.MEETING_NOTES]?.id) {
                        finishOnboarding()
                    }
                }
            },
        )
        state.isLoading -> LoadingScreen()
        state.destination == null -> VaultSetupScreen(state.notice?.localized(), onChooseFolder = { openTree(null) })
        else -> VoxNavigation(
            state,
            model,
            openTree,
            recordingStatus,
            liveSpeechState,
            recordingClient,
            transcriptionClient,
            transcriptionStates,
            startRecording,
            billingManager,
            freeNotes,
            LegacyFreeUsage(state.activityStats.captureCount, transcriptionUsage)
                .takeIf { FreeNotesRegistry.allowance == FreeAllowance.TEN_CAPTURES },
            opensPlans,
            onPlansOpened = { opensPlans = false },
            startedWithFreeNote = startedWithFreeNote,
            onStartedWithFreeNote = { startedWithFreeNote = it },
        )
    }
    }
    changelogLaunch?.let { ChangelogLaunchSheet(it, changelogRefreshToken) }
    // A Route link opened during first run waits until setup is finished, and always for the saved
    // Routes: without them an earlier import or a full list would be missed.
    RouteImportHost(model, ready = canShowChangelog && state.presetCollection != null, linkToken = routeLinkToken)
}

@Composable
internal fun LoadingScreen() {
    val loadingDescription = voxString("Loading Vox.md")
    Surface(modifier = Modifier.fillMaxSize(), color = Signal.colors.bg) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            SignalWordmark(size = 17)
            Spacer(Modifier.height(20.dp))
            CircularProgressIndicator(
                modifier = Modifier
                    .size(22.dp)
                    .semantics { contentDescription = loadingDescription },
                color = Signal.colors.tint,
                trackColor = Signal.colors.well,
                strokeWidth = 2.dp,
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun VoxNavigation(
    state: CaptureUiState,
    model: CaptureViewModel,
    openTree: (String?) -> Unit,
    recordingStatus: RecordingStatus,
    liveSpeechState: LiveSpeechState,
    recordingClient: AudioCaptureClient,
    transcriptionClient: VocabularyTranscriptionClient,
    transcriptionStates: Map<String, RecordingTranscriptionState>,
    startRecording: () -> Unit,
    billingManager: PlayBillingManager,
    freeNotes: FreeNotes,
    legacyUsage: LegacyFreeUsage?,
    opensPlans: Boolean,
    onPlansOpened: () -> Unit,
    startedWithFreeNote: Boolean,
    onStartedWithFreeNote: (Boolean) -> Unit,
) {
    // Outlives the dock: the confirmed Discard deletes the audio after the recorder stops.
    val discardScope = rememberCoroutineScope()
    val context = LocalContext.current
    val navController = rememberNavController()
    val snackbarHost = remember { SnackbarHostState() }
    val latestState by rememberUpdatedState(state)
    val billingState by billingManager.state.collectAsStateWithLifecycle()
    val expanded = currentVoxWindowWidthClass() == VoxWindowWidthClass.EXPANDED
    // Lifetime plus a still-renewing subscription: once on launch, and right after buying or restoring.
    val lifetimeNoticeSeen by billingManager.lifetimeCancelNoticeSeen.collectAsStateWithLifecycle()
    LifetimeCancelNoticeHost(
        billingState = billingState,
        noticeSeen = lifetimeNoticeSeen,
        cancelSubscription = { context.findActivity()?.let(billingManager::manageSubscriptions) },
        dismiss = billingManager::dismissLifetimeCancelNotice,
    )
    var adaptiveHistorySelection by rememberSaveable { mutableStateOf<String?>(null) }
    var adaptivePresetEditorID by rememberSaveable { mutableStateOf<String?>(null) }
    var adaptiveSettingsDestination by rememberSaveable { mutableStateOf<String?>(null) }
    val localizedNotice = state.notice?.localized()
    LaunchedEffect(state.notice, localizedNotice) {
        localizedNotice ?: return@LaunchedEffect
        snackbarHost.showSnackbar(localizedNotice)
        model.clearNotice()
    }

    val backStackEntry by navController.currentBackStackEntryAsState()
    val currentTopLevel = VoxTopLevelDestination.forRoute(backStackEntry?.destination?.route)
    val latestRecordingStatus by rememberUpdatedState(recordingStatus)
    val reviewPromptStore = remember(context) { PreferencesReviewPromptStore(context) }
    // Play rating card after an in-app success the person saw (iOS ReviewPromptManager rules).
    // A newer success restarts the wait; a blocked moment is skipped, never queued.
    LaunchedEffect(state.reviewMoment) {
        if (state.reviewMoment == 0L) return@LaunchedEffect
        // A capture (typed, voice or a Live Note) reached its note: the install's first capture.
        AppMilestones.record(AppMilestoneName.FIRST_CAPTURE)
        val activity = context.findActivity() ?: return@LaunchedEffect
        offerReviewAfterVisibleSuccess(
            store = reviewPromptStore,
            appVersion = PlayReviews.appVersion(context),
            deliveryCounts = {
                val stats = model.reviewActivityStats()
                stats.captureCount to reviewPromptStore.recordDeliveryDays(stats.lastSevenDays)
            },
            hasActiveAccess = { billingState.hasUnlimitedAccess && !billingState.hasAccessEnded },
            isShowingSuccessFeedback = {
                snackbarHost.currentSnackbarData != null || latestState.liveNoteReleased != null
            },
            isPresentationClear = {
                val current = latestState
                PlayReviews.activityIsUncovered(activity) &&
                    backStackEntry?.destination?.route == Destination.Capture.route &&
                    !latestRecordingStatus.isActive &&
                    !billingState.trialReminderPromptPending &&
                    !current.isSending &&
                    // No half-written next capture.
                    !current.liveNote.isStarted && !current.liveNote.isWriting &&
                    current.draft.text.isBlank() && current.draft.url == null && current.draft.attachments.isEmpty()
            },
            flow = { PlayReviewFlow(activity).prepare() },
        )
    }
    val usesNavigationRail = currentVoxWindowWidthClass() != VoxWindowWidthClass.COMPACT
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    val imeVisible = androidx.compose.foundation.layout.WindowInsets.isImeVisible

    // Free notes: the plans are offered once after the first saved note, and replace Capture once
    // the last one is used. They only ever replace an empty Capture: a note stays open until its
    // author closes it, also while the camera, a picker or a permission dialog is in front.
    val recordingTranscription = transcriptionStates[recordingStatus.sessionID]?.phase
    val isRecordingOrSending = recordingStatus.isActive || state.isSending ||
        recordingTranscription in setOf(
            RecordingTranscriptionPhase.QUEUED,
            RecordingTranscriptionPhase.PROCESSING,
            RecordingTranscriptionPhase.FINALIZING,
        )
    val captureGate = rememberFreeNotesCaptureGate(
        freeNotes, state, isRecordingOrSending, startedWithFreeNote, onStartedWithFreeNote,
    )
    val showsFreeNotesGate = captureGate.isShown
    val isReadOnly = billingState.hasAccessEnded || showsFreeNotesGate
    LaunchedEffect(opensPlans) {
        if (!opensPlans) return@LaunchedEffect
        onPlansOpened()
        if (showsFreeNotesGate) {
            navController.popBackStack(Destination.Capture.route, inclusive = false)
        } else {
            AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "limit")
            navController.navigate(Destination.Upgrade.route) { launchSingleTop = true }
        }
    }
    var offerShown by remember { mutableStateOf(FreeNotesOfferPreferences.wasShown(context)) }
    val isOfferDue = isFreeNotesOfferDue(freeNotes, offerShown) &&
        backStackEntry?.destination?.route == Destination.Capture.route &&
        !LocalDefersCaptureFocusForReleaseNotes.current &&
        !isRecordingOrSending && !captureGate.awaitsInput && !state.liveNote.isWriting && state.pendingWidgetPresetID == null &&
        // The keyboard is up on a note with words in it: its author is still writing.
        !(imeVisible && (state.liveNote.isStarted || state.draft.text.isNotBlank()))
    LaunchedEffect(isOfferDue, state.liveNote.localText, state.draft.text) {
        if (!isOfferDue) return@LaunchedEffect
        kotlinx.coroutines.delay(FREE_NOTES_OFFER_DELAY_MILLIS)
        lifecycleOwner.lifecycle.withResumed {
            FreeNotesOfferPreferences.markShown(context)
            offerShown = true
            AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "onboarding")
            navController.navigate(Destination.Upgrade.route) { launchSingleTop = true }
        }
    }
    val showsTopLevelChrome = currentTopLevel != null && !recordingStatus.isActive && !showsFreeNotesGate
    // Phones follow iOS: no tab bar. Capture is home; its header pushes Files, Activity and
    // Settings, each with a round back button. Tablets keep the navigation rail.
    val backToCapture: (() -> Unit)? = if (usesNavigationRail) null else ({ navController.popBackStack() })
    val openSection: (VoxTopLevelDestination) -> Unit = { destination ->
        navController.navigate(destination.route) {
            if (usesNavigationRail) {
                popUpTo(Destination.Capture.route) { saveState = true }
                restoreState = true
            } else {
                popUpTo(Destination.Capture.route)
            }
            launchSingleTop = true
        }
    }
    // Live Notes: write on background, look at the file again on return (SAF has no change notifications).
    androidx.compose.runtime.DisposableEffect(lifecycleOwner) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            when (event) {
                androidx.lifecycle.Lifecycle.Event.ON_STOP -> model.flushLiveNote()
                androidx.lifecycle.Lifecycle.Event.ON_START -> model.refreshLiveNote()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val openVaultFile: (String, CapturePreset?) -> Unit = { relativePath, preset ->
        if (showsFreeNotesGate) navController.popBackStack(Destination.Capture.route, inclusive = false)
        else latestState.destination?.let { destination ->
            model.openFile(
                md.vox.android.capturedomain.LiveNoteLocation(destination.id, destination.treeUri, relativePath),
                presetID = preset?.id,
                presetName = preset?.name,
            )
            navController.navigate(Destination.Capture.route) {
                popUpTo(Destination.Capture.route) { saveState = true }
                launchSingleTop = true
            }
        }
    }
    val activityBadge = activityAttentionCount(state.history, transcriptionStates.values)
    val selectTopLevel: (VoxTopLevelDestination) -> Unit = { destination ->
        navController.navigate(destination.route) {
            popUpTo(Destination.Capture.route) { saveState = true }
            launchSingleTop = true
            restoreState = true
        }
    }
    Row(modifier = Modifier.fillMaxSize().background(Signal.colors.bg)) {
    if (showsTopLevelChrome && usesNavigationRail) {
        VoxNavigationRail(
            current = currentTopLevel,
            activityBadge = activityBadge,
            onSelect = selectTopLevel,
            startVoiceCapture = {
                selectTopLevel(VoxTopLevelDestination.CAPTURE)
                startRecording()
            },
        )
    }
    Column(modifier = Modifier.weight(1f).fillMaxHeight()) {
    Box(
        modifier = Modifier
            .weight(1f)
            .fillMaxWidth(),
    ) {
        NavHost(navController = navController, startDestination = Destination.Capture.route) {
            composable(Destination.Capture.route) {
                val routeTakes by KeyboardRouteClaims.get(context).sessionIDs.collectAsStateWithLifecycle()
                val recording = captureScreenRecording(
                    recordingStatus, transcriptionStates[recordingStatus.sessionID], liveSpeechState, routeTakes,
                )
                if (showsFreeNotesGate) {
                    LaunchedEffect(Unit) { AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "limit") }
                    // iOS shows its purchase gate here: no way around it, but what is saved stays readable.
                    UpgradeScreen(
                        billingState = billingState,
                        freeNotesUsed = freeNotes.used,
                        legacyUsage = legacyUsage,
                        navigateBack = null,
                        purchase = { plan -> context.findActivity()?.let { billingManager.launchPurchase(it, plan) } },
                        manageSubscriptions = { context.findActivity()?.let(billingManager::manageSubscriptions) },
                        onTrialReminderPrompted = billingManager::consumeTrialReminderPrompt,
                        restore = billingManager::restore,
                        openLibrary = { navController.navigate(Destination.History.route) },
                    )
                } else if (billingState.hasAccessEnded && !recordingStatus.isActive) {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        SignalInvertedCard(
                            title = voxString(
                                if (billingState.hasSubscriptionAccessEnded) "Your subscription has ended" else "Choose a plan",
                            ),
                            message = voxString("You can still read, search, copy, export and delete everything here. New captures and edits need Vox.md."),
                            actionLabel = voxString("See plans"),
                            onAction = {
                                AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "limit")
                                navController.navigate(Destination.Upgrade.route)
                            },
                        )
                        SignalButton(text = voxString("Library"), onClick = { navController.navigate(Destination.History.route) })
                    }
                } else CaptureScreen(
                    state = latestState,
                    recordingStatus = recording.status,
                    recordingTranscription = recording.transcription,
                    liveSpeech = recording.liveSpeech,
                    onSubmit = model::submit,
                    onSubmitRecording = model::submitRecording,
                    onDraftChanged = model::updateDraft,
                    onEntryTemplateSelected = model::setEntryTemplateOverride,
                    onRouteChanged = model::setRouteOverride,
                    routePresets = latestState.presetCollection?.presets?.filter { it.isEnabled }.orEmpty(),
                    onSelectPreset = model::selectPreset,
                    addDraftAttachment = model::addDraftAttachment,
                    importDocumentScan = { pages ->
                        val app = context.applicationContext
                        model.importDocumentScan(app, pages, ScannerSettings.current(app), LocalTextRecognition(app)::recognize)
                    },
                    consumeScannedText = model::consumeScannedText,
                    removeDraftAttachment = model::removeDraftAttachment,
                    presentNotice = model::presentNotice,
                    persistLocationUnavailableBehavior = { preset, behavior ->
                        model.savePreset(
                            preset.copy(
                                revision = preset.revision + 1,
                                locationPolicy = preset.locationPolicy.copy(unavailableBehavior = behavior),
                            ),
                        )
                    },
                    consumeAcceptedCapture = model::consumeAcceptedCapture,
                    consumeExternalDraft = model::consumeExternalDraft,
                    openHistory = { navController.navigate(Destination.History.route) },
                    openSettings = { openSection(VoxTopLevelDestination.SETTINGS) },
                    openPresets = { navController.navigate(Destination.Presets.route) },
                    // Phones: Files, Activity and Settings live in the header (iOS). The rail carries them on tablets.
                    openActivity = if (usesNavigationRail) null else ({ openSection(VoxTopLevelDestination.ACTIVITY) }),
                    openFiles = if (usesNavigationRail) null else ({ openSection(VoxTopLevelDestination.FILES) }),
                    activityBadge = activityBadge,
                    startRecording = startRecording,
                    pauseRecording = recordingClient::pause,
                    resumeRecording = recordingClient::resume,
                    stopRecording = recordingClient::stop,
                    cancelRecording = recordingClient::cancel,
                    discardRecording = {
                        val sessionID = recordingStatus.sessionID
                        discardScope.launch {
                            ConfirmedRecordingDiscard.discard(
                                sessionID = sessionID,
                                cancel = recordingClient::cancel,
                                status = RecordingStatusRegistry.status,
                                deleteAudio = { id -> recordingClient.deleteRetainedAndKeptAudio(context, id) },
                            )
                        }
                    },
                    dismissRecording = recordingClient::dismissResult,
                    processRecording = { recordingStatus.sessionID?.let(transcriptionClient::process) },
                    cancelRecordingProcessing = { recordingStatus.sessionID?.let(transcriptionClient::cancel) },
                    markRecordingAdded = { recordingStatus.sessionID?.let(transcriptionClient::markAddedToDraft) },
                    exportRecordingAudio = { sessionID ->
                        exportRecordingForCapture(context, recordingClient, sessionID)
                    },
                    frozenRecordingPreset = recordingClient::frozenPreset,
                    setVoiceRecordingResult = model::setVoiceRecordingResult,
                    microphoneBlocked = rememberMicrophoneBlocked(),
                    hasVaultAccess = rememberVaultAccess(latestState.destination),
                    regrantVaultAccess = openTree,
                    onAwaitsInput = captureGate.onAwaitsInput,
                    onReadsImageText = captureGate.onReadsImageText,
                    onStartLiveNote = model::startLiveNote,
                    resolveEmbed = model::resolveEmbed,
                    onNewNote = model::newLiveNote,
                    onResolveConflict = model::resolveLiveNoteConflict,
                    onReopenReleased = model::reopenReleasedNote,
                    onDismissReleased = model::dismissLiveNoteToast,
                    onCloseOpenedFile = if (latestState.liveNoteOpenedFromFiles) ({
                        model.closeOpenedFile()
                        openSection(VoxTopLevelDestination.FILES)
                    }) else null,
                )
            }
            composable(FILES_ROUTE) {
                val destination = latestState.destination
                if (destination != null) FilesScreen(
                    destination = destination,
                    presets = latestState.presetCollection?.presets.orEmpty(),
                    list = { folder -> model.listVault(destination, folder) },
                    read = model::readVaultFile,
                    openFile = { entry, preset -> openVaultFile(entry.relativePath, preset) },
                    openFolder = { folder -> navController.navigate("$FILES_FOLDER_ROUTE/${Uri.encode(folder)}") },
                    reconnect = { openTree(null) },
                    navigateBack = backToCapture,
                )
            }
            composable("$FILES_FOLDER_ROUTE/{folder}") { entry ->
                val destination = latestState.destination
                val folder = entry.arguments?.getString("folder")?.let(Uri::decode).orEmpty()
                if (destination != null) VaultFolderScreen(
                    destination = destination,
                    relativeFolder = folder,
                    presets = latestState.presetCollection?.presets.orEmpty(),
                    list = { path -> model.listVault(destination, path, countChildren = false) },
                    preview = model::previewFile,
                    read = model::readVaultFile,
                    openFile = { file, preset -> openVaultFile(file.relativePath, preset) },
                    startInPreset = { preset ->
                        model.selectPreset(preset.id)
                        if (latestState.liveNote.isStarted) model.newLiveNote()
                        selectTopLevel(VoxTopLevelDestination.CAPTURE)
                    },
                    navigateBack = { navController.popBackStack() },
                )
            }
            composable(Destination.History.route) {
                BackHandler(enabled = expanded && adaptiveHistorySelection != null) {
                    adaptiveHistorySelection = null
                    model.clearHistoryDetail()
                }
                val openCaptureDetail: (String) -> Unit = { requestID ->
                    model.loadHistoryDetail(requestID)
                    if (expanded) adaptiveHistorySelection = "capture:$requestID"
                    else navController.navigate("$HISTORY_DETAIL_ROUTE/$requestID")
                }
                val openTranscriptDetail: (String) -> Unit = { sessionID ->
                    if (expanded) adaptiveHistorySelection = "transcript:$sessionID"
                    else navController.navigate("$TRANSCRIPT_DETAIL_ROUTE/$sessionID")
                }
                val historyList: @Composable () -> Unit = {
                    HistoryScreen(
                        items = latestState.history,
                        isBusy = latestState.isSending || latestState.isDeletingHistory,
                        // Library is no longer a tab (Files replaced it): it opens from
                        // Activity's "All captures" and needs its own way back there.
                        navigateBack = {
                            if (!navController.popBackStack()) navController.navigate(ACTIVITY_ROUTE)
                        },
                        refresh = { model.refresh(reconcile = true) },
                        retry = model::retry,
                        repairAccess = openTree,
                        openDetail = openCaptureDetail,
                        transcripts = transcriptionStates.values.toList(),
                        openTranscript = openTranscriptDetail,
                        clearCompleted = {
                            model.deleteCompletedHistory(latestState.history.filter { it.state == CaptureState.COMPLETED }.mapTo(mutableSetOf()) { it.requestID })
                        },
                        captureRouteName = { libraryRouteName(latestState.presetCollection, it.presetID) },
                        transcriptRouteName = { recordingClient.frozenPreset(it)?.name },
                        loadCaptureDetail = model::historyDetailSnapshot,
                        isReadOnly = isReadOnly,
                        hasSubscriptionEnded = billingState.hasSubscriptionAccessEnded,
                        openPlans = {
                            AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "limit")
                            if (showsFreeNotesGate) navController.popBackStack(Destination.Capture.route, inclusive = false)
                            else navController.navigate(Destination.Upgrade.route)
                        },
                    )
                }
                if (!expanded) {
                    historyList()
                } else {
                    HingeAwareTwoPane(firstFraction = 0.4f, first = historyList, second = {
                            when {
                                adaptiveHistorySelection?.startsWith("capture:") == true -> HistoryDetailScreen(
                                    detail = latestState.historyDetail,
                                    isLoading = latestState.isLoadingHistoryDetail,
                                    isDeleting = latestState.isDeletingHistory,
                                    routeName = libraryRouteName(latestState.presetCollection, latestState.historyDetail?.presetID),
                                    vaultName = latestState.destination?.displayName,
                                    retry = model::retry,
                                    repairAccess = openTree,
                                    isBusy = latestState.isSending,
                                    navigateBack = {
                                        adaptiveHistorySelection = null
                                        model.clearHistoryDetail()
                                    },
                                    delete = { requestID ->
                                        model.deleteCompletedHistory(setOf(requestID)) {
                                            adaptiveHistorySelection = null
                                            model.clearHistoryDetail()
                                        }
                                    },
                                )
                                adaptiveHistorySelection?.startsWith("transcript:") == true -> {
                                    val sessionID = adaptiveHistorySelection?.substringAfter("transcript:")
                                    TranscriptDetailScreen(
                                        state = sessionID?.let(transcriptionStates::get),
                                        preset = sessionID?.let(recordingClient::frozenPreset),
                                        prepareConfiguredExportAudio = { id, preset ->
                                            configuredTranscriptAudioSource(context, recordingClient, id, preset)
                                        },
                                        hasRetainedAudio = recordingClient::hasRetainedAudio,
                                        loadRetainedAudio = { id -> exportRecordingForCapture(context, recordingClient, id) },
                                        navigateBack = { adaptiveHistorySelection = null },
                                        isReadOnly = isReadOnly,
                                        save = { id, raw, clean, title, tags, category ->
                                            !isReadOnly && !billingManager.state.value.hasAccessEnded &&
                                                transcriptionClient.updateTranscriptDetails(id, raw, clean, title, tags, category)
                                        },
                                        delete = { id ->
                                            transcriptionClient.clear(id)
                                            adaptiveHistorySelection = null
                                        },
                                        addToDraft = { _, transcript ->
                                            val existing = latestState.draft.text.trimEnd()
                                            model.updateDraft(if (existing.isBlank()) transcript else "$existing\n\n$transcript", latestState.draft.url)
                                            model.presentNotice(voxUiText("Transcript added to the current draft."))
                                            adaptiveHistorySelection = null
                                            navController.popBackStack(Destination.Capture.route, inclusive = false)
                                        },
                                    )
                                }
                                else -> AdaptiveDetailPlaceholder(
                                    title = voxUiText("Select a history item"),
                                    detail = voxUiText("Capture details and private on-device transcripts open here."),
                                )
                            }
                    })
                }
            }
            composable(ACTIVITY_ROUTE) {
                ActivityTimelineScreen(
                    discard = model::discard,
                    recoveryPresets = latestState.presetCollection?.presets.orEmpty(),
                    recoveryDestination = latestState.destination,
                    loadRecoveryContext = model::recoveryContext,
                    replaceCapture = model::replaceCapture,
                    loadCaptureDetail = model::historyDetailSnapshot,
                    editRoute = { presetID -> navController.navigate("$PRESET_EDITOR_ROUTE/$presetID") },
                    items = latestState.history,
                    transcripts = transcriptionStates.values.toList(),
                    events = latestState.liveNoteEvents,
                    vaultName = latestState.destination?.displayName,
                    isBusy = latestState.isSending || latestState.isDeletingHistory,
                    retry = model::retry,
                    reconnect = openTree,
                    openCapture = { requestID ->
                        model.loadHistoryDetail(requestID)
                        navController.navigate("$HISTORY_DETAIL_ROUTE/$requestID")
                    },
                    openTranscript = { sessionID -> navController.navigate("$TRANSCRIPT_DETAIL_ROUTE/$sessionID") },
                    openFile = { path -> openVaultFile(path, null) },
                    loadAudio = { id -> exportRecordingForCapture(context, recordingClient, id) },
                    // Everything the old History list held (search, export, clear) stays one tap away.
                    openLibrary = { navController.navigate(Destination.History.route) },
                    captureRouteName = { libraryRouteName(latestState.presetCollection, it.presetID) },
                    hasAudio = recordingClient::hasRetainedAudio,
                    navigateBack = backToCapture,
                )
            }
            composable("$TRANSCRIPT_DETAIL_ROUTE/{sessionID}") { entry ->
                val sessionID = entry.arguments?.getString("sessionID")
                TranscriptDetailScreen(
                    state = sessionID?.let(transcriptionStates::get),
                    preset = sessionID?.let(recordingClient::frozenPreset),
                    prepareConfiguredExportAudio = { id, preset ->
                        configuredTranscriptAudioSource(context, recordingClient, id, preset)
                    },
                    hasRetainedAudio = recordingClient::hasRetainedAudio,
                    loadRetainedAudio = { id -> exportRecordingForCapture(context, recordingClient, id) },
                    navigateBack = { navController.popBackStack() },
                    isReadOnly = isReadOnly,
                                        save = { id, raw, clean, title, tags, category ->
                                            !isReadOnly && !billingManager.state.value.hasAccessEnded &&
                                                transcriptionClient.updateTranscriptDetails(id, raw, clean, title, tags, category)
                                        },
                    delete = { id ->
                        transcriptionClient.clear(id)
                        navController.popBackStack()
                    },
                    addToDraft = { _, transcript ->
                        val existing = latestState.draft.text.trimEnd()
                        val combined = if (existing.isBlank()) transcript else "$existing\n\n$transcript"
                        model.updateDraft(combined, latestState.draft.url)
                        model.presentNotice(voxUiText("Transcript added to the current draft."))
                        navController.popBackStack(Destination.Capture.route, inclusive = false)
                    },
                )
            }
            composable("$HISTORY_DETAIL_ROUTE/{requestID}") {
                HistoryDetailScreen(
                    detail = latestState.historyDetail,
                    isLoading = latestState.isLoadingHistoryDetail,
                    isDeleting = latestState.isDeletingHistory,
                    routeName = libraryRouteName(latestState.presetCollection, latestState.historyDetail?.presetID),
                    vaultName = latestState.destination?.displayName,
                    retry = model::retry,
                    repairAccess = openTree,
                    isBusy = latestState.isSending,
                    navigateBack = {
                        model.clearHistoryDetail()
                        navController.popBackStack()
                    },
                    delete = { requestID ->
                        model.deleteCompletedHistory(setOf(requestID)) {
                            navController.popBackStack()
                        }
                    },
                )
            }
            composable(Destination.Settings.route) {
                val closeAdaptiveSettingsDetail = {
                    adaptiveSettingsDestination = if (adaptiveSettingsDestination?.startsWith("$PRESET_EDITOR_ROUTE/") == true) {
                        Destination.Presets.route
                    } else null
                }
                BackHandler(enabled = expanded && adaptiveSettingsDestination != null) { closeAdaptiveSettingsDetail() }
                val settingsList: @Composable () -> Unit = {
                    SettingsScreen(
                        destination = requireNotNull(latestState.destination),
                        navigateBack = backToCapture,
                        chooseFolder = { openTree(null) },
                        openPresets = {
                            if (expanded) adaptiveSettingsDestination = Destination.Presets.route
                            else navController.navigate(Destination.Presets.route)
                        },
                        openCaptureBar = {
                            if (expanded) adaptiveSettingsDestination = Destination.CaptureBar.route
                            else navController.navigate(Destination.CaptureBar.route)
                        },
                        openVocabulary = {
                            if (expanded) adaptiveSettingsDestination = Destination.Vocabulary.route
                            else navController.navigate(Destination.Vocabulary.route)
                        },
                        openScanner = {
                            if (expanded) adaptiveSettingsDestination = Destination.Scanner.route
                            else navController.navigate(Destination.Scanner.route)
                        },
                        openStats = {
                            if (expanded) adaptiveSettingsDestination = Destination.Stats.route
                            else navController.navigate(Destination.Stats.route)
                        },
                        openModels = {
                            if (expanded) adaptiveSettingsDestination = Destination.Models.route
                            else navController.navigate(Destination.Models.route)
                        },
                        openRecordingQueue = {
                            if (expanded) adaptiveSettingsDestination = Destination.RecordingQueue.route
                            else navController.navigate(Destination.RecordingQueue.route)
                        },
                        openAppLanguage = {
                            if (expanded) adaptiveSettingsDestination = Destination.AppLanguage.route
                            else navController.navigate(Destination.AppLanguage.route)
                        },
                        openDebugLog = {
                            if (expanded) adaptiveSettingsDestination = Destination.DebugLog.route
                            else navController.navigate(Destination.DebugLog.route)
                        },
                        openUpgrade = {
                            AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "settings")
                            if (expanded) adaptiveSettingsDestination = Destination.Upgrade.route
                            else navController.navigate(Destination.Upgrade.route)
                        },
                        billingState = billingState,
                        presets = latestState.presetCollection?.presets.orEmpty(),
                        openSubscription = {
                            if (expanded) adaptiveSettingsDestination = Destination.Subscription.route
                            else navController.navigate(Destination.Subscription.route)
                        },
                    )
                }
                if (!expanded) {
                    settingsList()
                } else {
                    HingeAwareTwoPane(firstFraction = 0.4f, first = settingsList, second = {
                            when {
                                adaptiveSettingsDestination == Destination.Subscription.route -> SubscriptionScreen(
                                    billingState = billingState,
                                    navigateBack = closeAdaptiveSettingsDetail,
                                    openPlans = {
                                        AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "settings")
                                        adaptiveSettingsDestination = Destination.UpgradePlans.route
                                    },
                                    restore = billingManager::restore,
                                    continueToCancel = { context.findActivity()?.let(billingManager::manageSubscriptions) },
                                    switchToYearly = { context.findActivity()?.let(billingManager::launchYearlySwitchOffer) },
                                )
                                adaptiveSettingsDestination == Destination.UpgradePlans.route -> UpgradeScreen(
                                    billingState = billingState,
                                    freeNotesUsed = freeNotes.used,
                                    legacyUsage = legacyUsage,
                                    navigateBack = { adaptiveSettingsDestination = Destination.Subscription.route },
                                    purchase = { plan -> context.findActivity()?.let { billingManager.launchPurchase(it, plan) } },
                                    manageSubscriptions = { context.findActivity()?.let(billingManager::manageSubscriptions) },
                                    onTrialReminderPrompted = billingManager::consumeTrialReminderPrompt,
                                    restore = billingManager::restore,
                                    initialPage = 2,
                                )
                                adaptiveSettingsDestination == Destination.Upgrade.route -> UpgradeScreen(
                                    billingState = billingState,
                                    freeNotesUsed = freeNotes.used,
                                    legacyUsage = legacyUsage,
                                    navigateBack = closeAdaptiveSettingsDetail,
                                    purchase = { plan -> context.findActivity()?.let { billingManager.launchPurchase(it, plan) } },
                                    manageSubscriptions = { context.findActivity()?.let(billingManager::manageSubscriptions) },
                                    onTrialReminderPrompted = billingManager::consumeTrialReminderPrompt,
                                    restore = billingManager::restore,
                                )
                                adaptiveSettingsDestination == Destination.Stats.route -> StatsScreen(
                                    stats = latestState.activityStats,
                                    navigateBack = closeAdaptiveSettingsDetail,
                                )
                                adaptiveSettingsDestination == Destination.Models.route -> ModelsScreen(
                                    navigateBack = closeAdaptiveSettingsDetail,
                                )
                                adaptiveSettingsDestination == Destination.RecordingQueue.route -> RecordingQueueScreen(
                                    client = recordingClient,
                                    currentStatus = recordingStatus,
                                    importPreset = latestState.presetCollection?.activePreset,
                                    availablePresets = latestState.presetCollection?.presets.orEmpty()
                                        .filter(md.vox.android.capturedomain.CapturePreset::isEnabled),
                                    navigateBack = closeAdaptiveSettingsDetail,
                                    resume = recordingClient::resume,
                                    finish = recordingClient::stop,
                                    cancel = recordingClient::cancel,
                                    addToDraft = { _, transcript ->
                                        val existing = latestState.draft.text.trimEnd()
                                        model.updateDraft(if (existing.isBlank()) transcript else "$existing\n\n$transcript", latestState.draft.url)
                                        model.presentNotice(voxUiText("Transcript added to the current draft."))
                                        adaptiveSettingsDestination = null
                                        navController.popBackStack(Destination.Capture.route, inclusive = false)
                                    },
                                )
                                adaptiveSettingsDestination == Destination.AppLanguage.route -> AppLanguageSettingsScreen(
                                    navigateBack = closeAdaptiveSettingsDetail,
                                )
                                adaptiveSettingsDestination == Destination.DebugLog.route -> DebugLogScreen(
                                    navigateBack = closeAdaptiveSettingsDetail,
                                )
                                adaptiveSettingsDestination == Destination.Vocabulary.route -> VocabularySettingsScreen(
                                    navigateBack = closeAdaptiveSettingsDetail,
                                )
                                adaptiveSettingsDestination == Destination.CaptureBar.route -> CaptureBarSettingsScreen(
                                    configuration = latestState.captureBar,
                                    isBusy = latestState.isSavingConfiguration,
                                    navigateBack = closeAdaptiveSettingsDetail,
                                    setVisible = model::setCaptureBarActionVisible,
                                    move = model::moveCaptureBarAction,
                                    setTwentyFourHour = model::setTwentyFourHourTimestamps,
                                    setVoiceConfirmation = model::setConfirmsVoiceNotesBeforeAdding,
                                    setVoiceRecordingResult = model::setVoiceRecordingResult,
                                    reset = model::resetCaptureBar,
                                )
                                adaptiveSettingsDestination == Destination.Scanner.route -> ScannerSettingsScreen(
                                    navigateBack = closeAdaptiveSettingsDetail,
                                )
                                adaptiveSettingsDestination == Destination.Presets.route -> CapturePresetsScreen(
                                    collection = latestState.presetCollection,
                                    entryTemplates = latestState.entryTemplates,
                                    isBusy = latestState.isSavingConfiguration,
                                    navigateBack = closeAdaptiveSettingsDetail,
                                    selectPreset = model::selectPreset,
                                    editPreset = { adaptiveSettingsDestination = "$PRESET_EDITOR_ROUTE/$it" },
                                    createPreset = { adaptiveSettingsDestination = "$PRESET_EDITOR_ROUTE/new" },
                                    saveEntryTemplate = { model.saveEntryTemplate(it) },
                                    deleteEntryTemplate = { model.deleteEntryTemplate(it) },
                                    defaultDestinationName = latestState.destination?.displayName,
                                    togglePinned = { model.savePreset(it.copy(isPinned = !it.isPinned)) },
                                )
                                adaptiveSettingsDestination?.startsWith("$PRESET_EDITOR_ROUTE/") == true -> {
                                    val presetID = adaptiveSettingsDestination?.substringAfter("$PRESET_EDITOR_ROUTE/") ?: "new"
                                    val preset = latestState.presetCollection?.presets?.firstOrNull { it.id == presetID }
                                    CapturePresetEditorScreen(
                                        preset = preset,
                                        entryTemplates = latestState.entryTemplates,
                                        isDefault = preset?.id == latestState.presetCollection?.activePreset?.id,
                                        defaultDestinationName = latestState.destination?.displayName,
                                        captureBar = latestState.captureBar,
                                        setRouteQuickActions = model::setRouteQuickActions,
                                        isBusy = latestState.isSavingConfiguration,
                                        navigateBack = closeAdaptiveSettingsDetail,
                                        save = { draft -> model.savePreset(draft) { adaptiveSettingsDestination = Destination.Presets.route } },
                                        delete = preset?.takeUnless { it.id == DEFAULT_CAPTURE_PRESET_ID }?.let { existing ->
                                            { model.deletePreset(existing.id) { adaptiveSettingsDestination = Destination.Presets.route } }
                                        },
                                    )
                                }
                                else -> AdaptiveDetailPlaceholder(
                                    title = voxUiText("Choose a setting"),
                                    detail = voxUiText("Settings and supporting tools open here while Quick Capture stays one step away."),
                                )
                            }
                    })
                }
            }
            composable(Destination.Subscription.route) {
                val activity = context.findActivity()
                SubscriptionScreen(
                    billingState = billingState,
                    navigateBack = { navController.popBackStack() },
                    openPlans = {
                        AppMilestones.record(AppMilestoneName.PAYWALL_VIEW, "settings")
                        navController.navigate(Destination.UpgradePlans.route)
                    },
                    restore = billingManager::restore,
                    continueToCancel = { activity?.let(billingManager::manageSubscriptions) },
                    switchToYearly = { activity?.let(billingManager::launchYearlySwitchOffer) },
                )
            }
            composable(Destination.UpgradePlans.route) {
                val activity = context.findActivity()
                UpgradeScreen(
                    billingState = billingState,
                    freeNotesUsed = freeNotes.used,
                    legacyUsage = legacyUsage,
                    navigateBack = { navController.popBackStack() },
                    purchase = { plan -> activity?.let { billingManager.launchPurchase(it, plan) } },
                    manageSubscriptions = { activity?.let(billingManager::manageSubscriptions) },
                    onTrialReminderPrompted = billingManager::consumeTrialReminderPrompt,
                    restore = billingManager::restore,
                    initialPage = 2,
                )
            }
            composable(Destination.Upgrade.route) {
                val activity = context.findActivity()
                UpgradeScreen(
                    billingState = billingState,
                    freeNotesUsed = freeNotes.used,
                    legacyUsage = legacyUsage,
                    navigateBack = { navController.popBackStack() },
                    purchase = { plan -> activity?.let { billingManager.launchPurchase(it, plan) } },
                    manageSubscriptions = { activity?.let(billingManager::manageSubscriptions) },
                    onTrialReminderPrompted = billingManager::consumeTrialReminderPrompt,
                    restore = billingManager::restore,
                )
            }
            composable(Destination.Stats.route) {
                StatsScreen(
                    stats = latestState.activityStats,
                    navigateBack = { navController.popBackStack() },
                )
            }
            composable(Destination.Models.route) {
                ModelsScreen(navigateBack = { navController.popBackStack() })
            }
            composable(Destination.RecordingQueue.route) {
                RecordingQueueScreen(
                    client = recordingClient,
                    currentStatus = recordingStatus,
                    importPreset = latestState.presetCollection?.activePreset,
                    availablePresets = latestState.presetCollection?.presets.orEmpty()
                        .filter(md.vox.android.capturedomain.CapturePreset::isEnabled),
                    navigateBack = { navController.popBackStack() },
                    resume = recordingClient::resume,
                    finish = recordingClient::stop,
                    cancel = recordingClient::cancel,
                    addToDraft = { _, transcript ->
                        val existing = latestState.draft.text.trimEnd()
                        val combined = if (existing.isBlank()) transcript else "$existing\n\n$transcript"
                        model.updateDraft(combined, latestState.draft.url)
                        model.presentNotice(voxUiText("Transcript added to the current draft."))
                        navController.popBackStack(Destination.Capture.route, inclusive = false)
                    },
                )
            }
            composable(Destination.AppLanguage.route) {
                AppLanguageSettingsScreen(navigateBack = { navController.popBackStack() })
            }
            composable(Destination.DebugLog.route) {
                DebugLogScreen(navigateBack = { navController.popBackStack() })
            }
            composable(Destination.Vocabulary.route) {
                VocabularySettingsScreen(navigateBack = { navController.popBackStack() })
            }
            composable(Destination.CaptureBar.route) {
                CaptureBarSettingsScreen(
                    configuration = latestState.captureBar,
                    isBusy = latestState.isSavingConfiguration,
                    navigateBack = { navController.popBackStack() },
                    setVisible = model::setCaptureBarActionVisible,
                    move = model::moveCaptureBarAction,
                    setTwentyFourHour = model::setTwentyFourHourTimestamps,
                    setVoiceConfirmation = model::setConfirmsVoiceNotesBeforeAdding,
                    setVoiceRecordingResult = model::setVoiceRecordingResult,
                    reset = model::resetCaptureBar,
                )
            }
            composable(Destination.Scanner.route) {
                ScannerSettingsScreen(navigateBack = { navController.popBackStack() })
            }
            composable(Destination.Presets.route) {
                val templateEditor = rememberEntryTemplateEditorState()
                BackHandler(enabled = expanded && adaptivePresetEditorID != null) { adaptivePresetEditorID = null }
                val presetsList: @Composable () -> Unit = {
                    CapturePresetsScreen(
                        templateEditor = templateEditor,
                        collection = latestState.presetCollection,
                        entryTemplates = latestState.entryTemplates,
                        isBusy = latestState.isSavingConfiguration,
                        navigateBack = { navController.popBackStack() },
                        selectPreset = model::selectPreset,
                        editPreset = { presetID ->
                            if (expanded) adaptivePresetEditorID = presetID
                            else navController.navigate("$PRESET_EDITOR_ROUTE/$presetID")
                        },
                        createPreset = {
                            if (expanded) adaptivePresetEditorID = "new"
                            else navController.navigate("$PRESET_EDITOR_ROUTE/new")
                        },
                        saveEntryTemplate = { model.saveEntryTemplate(it) },
                        deleteEntryTemplate = { model.deleteEntryTemplate(it) },
                        defaultDestinationName = latestState.destination?.displayName,
                        togglePinned = { model.savePreset(it.copy(isPinned = !it.isPinned)) },
                    )
                }
                if (!expanded) {
                    presetsList()
                } else {
                    HingeAwareTwoPane(firstFraction = 0.4f, first = presetsList, second = {
                            val presetID = adaptivePresetEditorID
                            if (presetID == null) {
                                AdaptiveDetailPlaceholder(
                                    title = voxUiText("Select a capture preset"),
                                    detail = voxUiText("Edit routing, formatting, metadata, voice, and local processing here."),
                                )
                            } else {
                                val preset = latestState.presetCollection?.presets?.firstOrNull { it.id == presetID }
                                CapturePresetEditorScreen(
                                    preset = preset,
                                    entryTemplates = latestState.entryTemplates,
                                    isDefault = preset?.id == latestState.presetCollection?.activePreset?.id,
                                    defaultDestinationName = latestState.destination?.displayName,
                                    captureBar = latestState.captureBar,
                                    setRouteQuickActions = model::setRouteQuickActions,
                                    isBusy = latestState.isSavingConfiguration,
                                    navigateBack = { adaptivePresetEditorID = null },
                                    save = { draft -> model.savePreset(draft) { adaptivePresetEditorID = null } },
                                    delete = preset?.takeUnless { it.id == DEFAULT_CAPTURE_PRESET_ID }?.let { existing ->
                                        { model.deletePreset(existing.id) { adaptivePresetEditorID = null } }
                                    },
                                )
                            }
                    })
                }
            }
            composable("$PRESET_EDITOR_ROUTE/{presetID}") { entry ->
                val presetID = entry.arguments?.getString("presetID") ?: "new"
                val preset = latestState.presetCollection?.presets?.firstOrNull { it.id == presetID }
                CapturePresetEditorScreen(
                    preset = preset,
                    entryTemplates = latestState.entryTemplates,
                    isDefault = preset?.id == latestState.presetCollection?.activePreset?.id,
                    defaultDestinationName = latestState.destination?.displayName,
                    captureBar = latestState.captureBar,
                    setRouteQuickActions = model::setRouteQuickActions,
                    isBusy = latestState.isSavingConfiguration,
                    navigateBack = { navController.popBackStack() },
                    save = { draft -> model.savePreset(draft) { navController.popBackStack() } },
                    delete = preset?.takeUnless { it.id == DEFAULT_CAPTURE_PRESET_ID }?.let { existing ->
                        { model.deletePreset(existing.id) { navController.popBackStack() } }
                    },
                )
            }
        }
        SnackbarHost(
            hostState = snackbarHost,
            modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(16.dp),
        )
    }
    }
    }
}

internal fun queryTreeDisplayName(context: android.content.Context, tree: Uri): String = runCatching {
    val document = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
    context.contentResolver.query(
        document,
        arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
        null,
        null,
        null,
    )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
}.getOrNull()?.takeIf { it.isNotBlank() } ?: "Markdown folder"

internal fun queryDocumentDisplayName(context: android.content.Context, document: Uri): String = runCatching {
    context.contentResolver.query(
        document,
        arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
        null,
        null,
        null,
    )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
}.getOrNull()?.takeIf { it.isNotBlank() } ?: "Markdown template"

internal fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return current as? Activity
}
