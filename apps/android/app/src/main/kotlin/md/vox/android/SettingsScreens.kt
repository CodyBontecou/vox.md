package md.vox.android

import android.Manifest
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
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.IntentSenderRequest
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.statusBarsPadding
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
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
import androidx.compose.ui.graphics.Color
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
import androidx.compose.ui.semantics.toggleableState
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
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.selection.selectable
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.LockOpen
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import java.time.ZoneId
import md.vox.android.capturedomain.CaptureTimestampFormat
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalActionRow
import md.vox.android.ui.SignalBadge
import md.vox.android.ui.SignalButton
import md.vox.android.ui.SignalButtonSize
import md.vox.android.ui.SignalButtonVariant
import md.vox.android.ui.SignalCard
import md.vox.android.ui.SignalGroup
import md.vox.android.ui.SignalIconTile
import md.vox.android.ui.SignalMetrics
import md.vox.android.ui.SignalRowDivider
import md.vox.android.ui.SignalSectionLabel
import md.vox.android.ui.SignalSwitch
import md.vox.android.ui.SignalToggleRow
import md.vox.android.ui.SignalType
import md.vox.android.ui.SignalValueRow
import md.vox.android.platformservices.AudioCaptureClient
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
import md.vox.android.platformservices.CustomVocabularyStore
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

@Composable
internal fun SettingsScreen(
    destination: CaptureDestination,
    navigateBack: (() -> Unit)?,
    chooseFolder: () -> Unit,
    openPresets: () -> Unit,
    openCaptureBar: () -> Unit,
    openScanner: () -> Unit = {},
    openStats: () -> Unit,
    openModels: () -> Unit,
    openVocabulary: () -> Unit = {},
    openRecordingQueue: () -> Unit,
    openAppLanguage: () -> Unit,
    openDebugLog: () -> Unit,
    openUpgrade: () -> Unit,
    billingState: BillingUiState,
    presets: List<md.vox.android.capturedomain.CapturePreset> = emptyList(),
    /** Settings > Subscription, for anyone with a purchase or a lapsed subscription. */
    openSubscription: () -> Unit = openUpgrade,
) {
    val context = LocalContext.current
    val speechModels by remember(context) { SpeechModelManager.get(context) }.state.collectAsStateWithLifecycle()
    val keyboardPreferences = remember(context) { context.getSharedPreferences("vox-settings", android.content.Context.MODE_PRIVATE) }
    val vocabularyRevision by CustomVocabularyStore.revision.collectAsStateWithLifecycle()
    val vocabularyCount = remember(context, vocabularyRevision) { CustomVocabularyStore.load(context).entries.size }
    var showsChangelog by rememberSaveable { mutableStateOf(false) }
    var keyboardHaptics by rememberSaveable {
        mutableStateOf(keyboardPreferences.getBoolean("keyboard-haptics", true))
    }
    Scaffold(
        containerColor = Signal.colors.bg,
        topBar = { VoxTopBar(VoxUiText(stringResource(R.string.settings_title)), navigateBack) },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = SignalMetrics.PageGutter)
                .padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SettingsUnlimitedCard(
                billingState = billingState,
                onClick = if (opensSubscriptionScreen(billingState)) openSubscription else openUpgrade,
            )
            SettingsSignalGroup(voxUiText("Capture")) {
                SettingsSignalNavRow(
                    title = voxString("Capture Destination"),
                    subtitle = destination.displayName,
                    value = voxString("Change"),
                    subtitleMaxLines = 2,
                    onClick = chooseFolder,
                )
                SignalRowDivider()
                SettingsSignalNavRow(
                    title = voxString("Routes"),
                    subtitle = presets.filter { it.isEnabled }.joinToString(" · ") { it.name }
                        .ifBlank { voxString("Processing, formatting, metadata, and destinations") },
                    value = presets.count { it.isEnabled }.takeIf { it > 0 }?.toString(),
                    subtitleMaxLines = 1,
                    onClick = openPresets,
                )
                SignalRowDivider()
                SettingsNavigationRow(
                    title = voxUiText("Capture Bar"),
                    subtitle = voxUiText("Choose, reorder, and hide quick actions"),
                    modifier = Modifier.testTag("settings-capture-bar"),
                    onClick = openCaptureBar,
                )
                SignalRowDivider()
                SettingsNavigationRow(
                    title = voxUiText("Scans"),
                    subtitle = voxUiText("PDF page size, JPEG quality and text recognition"),
                    onClick = openScanner,
                )
            }
            SettingsSignalGroup(voxUiText("Transcription")) {
                SettingsSignalNavRow(
                    title = voxString("Models"),
                    subtitle = speechModels.selectedReadyModel?.descriptor?.let {
                        if (speechModels.selectionMode == SpeechModelSelectionMode.AUTOMATIC) {
                            voxFormat("%@ · %@ · local %@", voxString("Automatic"), it.displayName, it.engine.displayName)
                        } else {
                            voxFormat("%@ · local %@", it.displayName, it.engine.displayName)
                        }
                    } ?: voxString("Transcription engines, model downloads, and language"),
                    subtitleMaxLines = 1,
                    onClick = openModels,
                )
                SignalRowDivider()
                SettingsSignalNavRow(
                    title = voxString("Vocabulary"),
                    subtitle = when (vocabularyCount) {
                        0 -> voxString("Fix words that come out wrong")
                        1 -> voxString("1 word")
                        else -> voxFormat("%lld words", vocabularyCount)
                    },
                    subtitleMaxLines = 1,
                    onClick = openVocabulary,
                )
            }
            SettingsSignalGroup(voxUiText("Everywhere")) {
                SettingsSignalNavRow(
                    title = voxString("Vox.md Keyboard"),
                    subtitle = voxString("Set Up Vox.md Keyboard"),
                    onClick = { openInputMethodSettings(context) },
                )
                SignalRowDivider()
                SettingsSignalNavRow(
                    title = voxString("Keyboard"),
                    subtitle = presets.filter { it.isEnabled && it.isPinned }.joinToString(" · ") { it.name }
                        .ifBlank { voxString("No routes pinned") },
                    subtitleMaxLines = 1,
                    modifier = Modifier.testTag("settings_keyboard_routes"),
                    onClick = openPresets,
                )
                SignalRowDivider()
                SignalToggleRow(
                    title = voxString("Haptic Feedback"),
                    description = voxString("Vibrate on key press"),
                    checked = keyboardHaptics,
                    onCheckedChange = { enabled ->
                        keyboardHaptics = enabled
                        keyboardPreferences.edit().putBoolean("keyboard-haptics", enabled).apply()
                    },
                )
                SignalRowDivider()
                SettingsSignalNavRow(
                    title = voxString("Quick Settings & widgets"),
                    subtitle = voxString("Quick Capture"),
                    onClick = { requestQuickCaptureTile(context) },
                )
                SignalRowDivider()
                SettingsSignalNavRow(
                    title = voxString("Wear OS"),
                    subtitle = presets.filter { it.isEnabled && it.isPinned }.joinToString(" · ") { it.name }
                        .ifBlank { voxString("Routes") },
                    subtitleMaxLines = 1,
                    onClick = openPresets,
                )
            }
            SettingsSignalGroup(voxUiText("Recordings")) {
                SettingsNavigationRow(
                    title = voxUiText("Recordings"),
                    subtitle = voxUiText("Recover, export, and manage durable audio"),
                    onClick = openRecordingQueue,
                )
            }
            SettingsSignalGroup(voxUiText("Activity")) {
                SettingsNavigationRow(
                    title = voxUiText("Stats"),
                    subtitle = voxUiText("Recordings, recording time, and Capture activity"),
                    onClick = openStats,
                )
                SignalRowDivider()
                Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 4.dp), contentAlignment = Alignment.CenterStart) {
                    URLDeliveryRecoveryControl()
                }
                SignalRowDivider()
                SettingsNavigationRow(
                    title = VoxUiText(stringResource(R.string.app_language_title)),
                    subtitle = VoxUiText(stringResource(R.string.app_language_choose)),
                    value = AppLanguage.current().let { language ->
                        if (language == AppLanguage.SYSTEM) stringResource(R.string.system_language_short) else language.nativeDisplayName
                    },
                    onClick = openAppLanguage,
                )
            }
            AppMilestonesSettingsGroup()
            SettingsPrivacyFooter(
                voxString("Capture contents stay on this device until Vox.md writes them to your selected folder or sends text to an endpoint you explicitly enabled. Audio and attachments are not uploaded. Android backup is disabled for content-bearing storage."),
            )
            SettingsSignalGroup(voxUiText("Feedback")) {
                SettingsActionRow(voxUiText("Join Our Discord")) { openDiscord(context) }
                SignalRowDivider()
                SettingsActionRow(voxUiText("Send Feedback")) { sendFeedback(context) }
                SignalRowDivider()
                SettingsActionRow(voxUiText("Rate Vox.md on Google Play")) { PlayReviews.openListing(context) }
                SignalRowDivider()
                SettingsActionRow(voxUiText("What's New"), Modifier.testTag("settings_whats_new")) { showsChangelog = true }
            }
            if (showsChangelog) ChangelogHistorySheet(onDismiss = { showsChangelog = false })
            SettingsSignalGroup(voxUiText("Debug")) {
                SettingsNavigationRow(
                    title = voxUiText("View Debug Log"),
                    subtitle = voxUiText("Content-free operational events stored only on this device"),
                    onClick = openDebugLog,
                )
            }
            val footer = listOf(
                voxString("Audio capture and processing stay on-device. Voice and text stay local."),
                voxString("Version"),
                appVersionString(context),
            ).joinToString(" ")
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = Signal.colors.muted,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
            )
        }
    }
}

/** Anonymous setup counts (docs/analytics/app-milestones.md). Off deletes the unsent queue. */
@Composable
private fun AppMilestonesSettingsGroup() {
    val recorder = rememberAppMilestoneRecorder()
    val milestones by recorder.ui.collectAsStateWithLifecycle()
    SettingsSignalGroup(voxUiText("Privacy")) {
        SignalToggleRow(
            title = voxString("Share anonymous setup counts"),
            description = voxString("Counts which setup steps are reached. No personal data or identifiers."),
            checked = milestones.isSharing,
            onCheckedChange = recorder::setSharing,
            enabled = recorder.delivery != AppMilestoneRecorder.Delivery.DISABLED,
            modifier = Modifier
                .testTag("settings.analytics.share")
                .semantics { toggleableState = androidx.compose.ui.state.ToggleableState(milestones.isSharing) },
        )
    }
}

@Composable
internal fun StatsScreen(stats: ActivityStats, navigateBack: () -> Unit) {
    val locale = LocalConfiguration.current.locales[0] ?: Locale.ENGLISH
    val c = Signal.colors
    Scaffold(
        containerColor = c.bg,
        topBar = {
            VoxTopBar(
                voxUiText("Stats"),
                navigateBack,
                subtitle = voxUiText("Lifetime on-device activity calculated from a content-free local ledger."),
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = SignalMetrics.PageGutter)
                .padding(top = 4.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StatCard(voxUiText("Recordings"), stats.recordingCount.toString(), Modifier.weight(1f).fillMaxHeight(), Icons.Outlined.GraphicEq)
                StatCard(voxUiText("Captures"), stats.captureCount.toString(), Modifier.weight(1f).fillMaxHeight(), Icons.Outlined.Description)
            }
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StatCard(voxUiText("Recorded duration"), formatActivityDuration(stats.recordedDurationMillis), Modifier.weight(1f).fillMaxHeight(), Icons.Outlined.Schedule)
                StatCard(voxUiText("Attachments"), stats.attachmentCount.toString(), Modifier.weight(1f).fillMaxHeight(), Icons.Outlined.AttachFile)
            }
            SettingsSignalGroup(voxUiText("Last 7 Days")) {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (stats.lastSevenDays.isEmpty()) {
                        Text(voxString("No activity yet"), style = MaterialTheme.typography.bodyMedium, color = c.muted)
                    } else {
                        val maximum = stats.lastSevenDays.maxOf { it.captureCount + it.recordingCount }.coerceAtLeast(1)
                        stats.lastSevenDays.forEach { day ->
                            val localDate = java.time.LocalDate.ofEpochDay(day.epochDay)
                            val dayName = localDate.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, locale)
                            val abbreviatedDayName = localDate.dayOfWeek.getDisplayName(java.time.format.TextStyle.SHORT, locale)
                            val dayDescription = voxFormat(
                                "%@: %@",
                                dayName,
                                voxFormat("%@ · %@", voxFormat("%lld recordings", day.recordingCount), voxFormat("%lld captures", day.captureCount)),
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth().semantics {
                                    contentDescription = dayDescription
                                },
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Text(
                                    abbreviatedDayName,
                                    modifier = Modifier.width(40.dp),
                                    style = SignalType.monoCaption,
                                    color = c.muted,
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    StatsBar(day.recordingCount.toFloat() / maximum, c.accent)
                                    StatsBar(day.captureCount.toFloat() / maximum, c.faint)
                                }
                                Text(
                                    voxFormat("%@ · %@", voxFormat("%lld recordings", day.recordingCount), voxFormat("%lld captures", day.captureCount)),
                                    modifier = Modifier.widthIn(min = 48.dp, max = 140.dp),
                                    style = SignalType.monoCaption,
                                    color = c.muted,
                                )
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp), modifier = Modifier.padding(top = 2.dp)) {
                        Text(voxString("● Recordings"), color = c.accentText, style = SignalType.caption)
                        Text(voxString("● Captures"), color = c.muted, style = SignalType.caption)
                    }
                }
            }
            SettingsSignalGroup(voxUiText("Capture Sources")) {
                if (stats.captureSources.isEmpty()) {
                    Text(
                        voxString("No delivered captures yet"),
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 16.dp),
                        style = MaterialTheme.typography.bodyMedium,
                        color = c.muted,
                    )
                }
                stats.captureSources.entries.forEachIndexed { index, (source, count) ->
                    if (index > 0) SignalRowDivider()
                    Row(
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(statsSourceUiText(source).localized(), modifier = Modifier.weight(1f), style = SignalType.rowTitle, color = c.text)
                        Text(count.toString(), style = SignalType.mono.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium), color = c.muted)
                    }
                }
            }
            SettingsPrivacyFooter(voxString("No captured content, filenames, or destinations are stored with stats."))
        }
    }
}

/** Rounded well track with a filled portion, used by the Stats week chart. */
@Composable
private fun StatsBar(fraction: Float, color: Color) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(6.dp)
            .clip(CircleShape)
            .background(Signal.colors.well),
    ) {
        val clamped = fraction.coerceIn(0f, 1f)
        if (clamped > 0f) {
            Box(Modifier.fillMaxWidth(clamped).fillMaxHeight().clip(CircleShape).background(color))
        }
    }
}

internal fun formatActivityDuration(milliseconds: Long): String {
    val minutes = milliseconds.coerceAtLeast(0) / 60_000
    return if (minutes < 60) "${minutes}m" else "${minutes / 60}h ${minutes % 60}m"
}

internal fun statsSourceUiText(source: String): VoxUiText = captureSourceUiText(source)

@Composable
internal fun StatCard(title: VoxUiText, value: String, modifier: Modifier = Modifier, icon: ImageVector? = null) {
    val c = Signal.colors
    SignalCard(modifier = modifier, padding = PaddingValues(16.dp)) {
        if (icon != null) {
            SignalIconTile(icon, size = 30.dp)
            Spacer(Modifier.height(14.dp))
        }
        Text(
            value,
            style = MaterialTheme.typography.headlineMedium.copy(fontSize = 28.sp, lineHeight = 32.sp),
            color = c.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(2.dp))
        Text(title.localized(), style = SignalType.caption, color = c.muted)
    }
}

@Composable
internal fun CaptureBarSettingsScreen(
    configuration: CaptureBarConfiguration,
    isBusy: Boolean,
    navigateBack: () -> Unit,
    setVisible: (CaptureBarAction, Boolean) -> Unit,
    move: (CaptureBarAction, Int) -> Unit,
    setTwentyFourHour: (Boolean) -> Unit,
    setVoiceConfirmation: (Boolean) -> Unit,
    setVoiceRecordingResult: (VoiceRecordingResult) -> Unit = {},
    reset: () -> Unit,
) {
    val c = Signal.colors
    Scaffold(
        containerColor = c.bg,
        topBar = { VoxTopBar(voxUiText("Capture Bar"), navigateBack) },
    ) { padding ->
        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(padding),
            contentPadding = PaddingValues(start = SignalMetrics.PageGutter, end = SignalMetrics.PageGutter, bottom = 32.dp),
        ) {
            item {
                Text(voxString("Choose which actions appear below Capture. Move actions into the order that works for you."),
                    modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = 2.dp, bottom = 14.dp),
                    style = MaterialTheme.typography.bodyMedium,
                    color = c.muted,
                )
            }
            items(configuration.orderedActions, key = CaptureBarAction::persistedName) { action ->
                val index = configuration.orderedActions.indexOf(action)
                val actionLabel = captureBarActionUiText(action).localized()
                val showDescription = voxFormat("%@: %@", voxString("Show"), actionLabel)
                val isVisible = action !in configuration.hiddenActions
                Column(
                    Modifier
                        .fillMaxWidth()
                        .captureBarCardSegment(
                            first = index == 0,
                            last = index == configuration.orderedActions.lastIndex,
                            card = c.card,
                            border = c.border,
                        ),
                ) {
                    if (index > 0) SignalRowDivider()
                    Row(
                        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 14.dp, end = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            actionLabel,
                            modifier = Modifier.weight(1f).padding(vertical = 12.dp),
                            style = SignalType.rowTitle,
                            color = if (isVisible) c.text else c.faint,
                        )
                        val arrowColors = IconButtonDefaults.iconButtonColors(contentColor = c.text, disabledContentColor = c.borderHi)
                        IconButton(onClick = { move(action, -1) }, enabled = !isBusy && index > 0, colors = arrowColors) {
                            Icon(Icons.Outlined.KeyboardArrowUp, contentDescription = voxFormat("%@: %@", voxString("Move Up"), actionLabel))
                        }
                        IconButton(
                            onClick = { move(action, 1) },
                            enabled = !isBusy && index < configuration.orderedActions.lastIndex,
                            colors = arrowColors,
                        ) {
                            Icon(Icons.Outlined.KeyboardArrowDown, contentDescription = voxFormat("%@: %@", voxString("Move Down"), actionLabel))
                        }
                        Spacer(Modifier.width(6.dp))
                        SignalSwitch(
                            checked = isVisible,
                            onCheckedChange = { setVisible(action, it) },
                            enabled = !isBusy,
                            modifier = Modifier.semantics {
                                contentDescription = showDescription
                            },
                        )
                    }
                }
            }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 6.dp)) {
                    CaptureBarAppearanceGroups(configuration, isBusy, setTwentyFourHour)
                    SettingsSignalGroup(title = null, modifier = Modifier.padding(top = 14.dp)) {
                        CaptureBarSwitchRow(
                            title = voxString("Review Before Adding"),
                            description = voxString("Off adds a finished voice transcript to the draft automatically. Turn this on to review it first."),
                            checked = configuration.confirmsVoiceNotesBeforeAdding,
                            enabled = !isBusy,
                            onCheckedChange = setVoiceConfirmation,
                        )
                    }
                    SettingsSignalGroup(voxUiText("Recording Result")) {
                        CaptureBarRadioRow(
                            title = voxString("Add to Draft"),
                            description = voxString("A finished voice transcript lands in the composer, ready to review before sending."),
                            selected = configuration.voiceRecordingResult == VoiceRecordingResult.ADD_TO_DRAFT,
                            enabled = !isBusy,
                            onSelect = { setVoiceRecordingResult(VoiceRecordingResult.ADD_TO_DRAFT) },
                        )
                        SignalRowDivider()
                        CaptureBarRadioRow(
                            title = voxString("Send Immediately"),
                            description = voxString("A finished voice transcript is sent straight to the active preset without stopping in the composer."),
                            selected = configuration.voiceRecordingResult == VoiceRecordingResult.SEND_IMMEDIATELY,
                            enabled = !isBusy,
                            onSelect = { setVoiceRecordingResult(VoiceRecordingResult.SEND_IMMEDIATELY) },
                        )
                    }
                    CaptureThumbLayoutGroups(busy = isBusy)
                    SignalButton(
                        text = voxString("Reset Capture Bar"),
                        onClick = reset,
                        enabled = !isBusy,
                        variant = SignalButtonVariant.SECONDARY,
                        size = SignalButtonSize.MEDIUM,
                        fillWidth = true,
                        modifier = Modifier.padding(top = 16.dp),
                    )
                }
            }
        }
    }
}

/**
 * The phone layout groups of iOS Settings > Capture Bar: Layout (Thumb Layout), Route
 * Rail (which hand), Button Labels and Removed Rail Buttons. Phone preferences kept on
 * this device, so they are not part of the capture bar configuration or its reset.
 */
@Composable
private fun CaptureThumbLayoutGroups(busy: Boolean) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val c = Signal.colors
    val thumb = CaptureThumbLayout.enabled()
    SettingsSignalGroup(voxUiText("Layout")) {
        CaptureLayoutSwitchRow(
            title = voxString("Thumb Layout"),
            checked = thumb,
            enabled = !busy,
            tag = "capture-thumb-layout",
            onCheckedChange = { CaptureThumbLayout.set(context, it) },
        )
    }
    Text(
        voxString("On phones, keep routes, actions and Speak in one column on the Route Rail side, with Speak in the bottom corner under your thumb. Turn it off for the header and bottom bar."),
        modifier = Modifier.padding(start = 8.dp, end = 8.dp, top = 2.dp),
        style = MaterialTheme.typography.bodySmall,
        color = c.muted,
    )
    CaptureRouteRailGroup(busy = busy, thumb = thumb)
    val labels = CaptureButtonLabels.settings()
    SettingsSignalGroup(voxUiText("Button Labels")) {
        CaptureLayoutSwitchRow(
            title = voxString("Show Button Labels"),
            checked = labels.showsLabels,
            enabled = !busy,
            tag = "capture-show-button-labels",
            onCheckedChange = { CaptureButtonLabels.set(context, labels.copy(showsLabels = it)) },
        )
        if (labels.showsLabels) {
            CaptureButtonLabel.entries.forEach { label ->
                SignalRowDivider()
                CaptureLayoutSwitchRow(
                    title = label.localizedTitle(),
                    checked = label !in labels.hidden,
                    enabled = !busy,
                    tag = "capture-show-button-label-${label.persistedName}",
                    indent = 16.dp,
                    onCheckedChange = { shown ->
                        CaptureButtonLabels.set(context, labels.copy(hidden = if (shown) labels.hidden - label else labels.hidden + label))
                    },
                )
            }
        }
    }
    Text(
        voxString("Show a short name under the capture screen's buttons. Turn off any you don't need."),
        modifier = Modifier.padding(start = 8.dp, end = 8.dp, top = 2.dp),
        style = MaterialTheme.typography.bodySmall,
        color = c.muted,
    )
    val railLayout = CaptureThumbRailButtons.layout()
    if (railLayout.removed.isNotEmpty()) {
        SettingsSignalGroup(voxUiText("Removed Rail Buttons")) {
            railLayout.removed.forEachIndexed { index, button ->
                if (index > 0) SignalRowDivider()
                val title = button.label.localizedTitle()
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 52.dp)
                        .clickable(enabled = !busy, role = Role.Button) {
                            CaptureThumbRailButtons.set(context, railLayout.restoring(button))
                        }
                        .testTag("capture-rail-button-restore-${button.persistedName}")
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Icon(Icons.Outlined.Add, contentDescription = null, tint = c.tint, modifier = Modifier.size(20.dp))
                    Text(title, style = SignalType.rowTitle, color = c.tint)
                }
            }
        }
        Text(
            voxString("Hold a button on the capture rail to move or remove it. Tap one here to put it back."),
            modifier = Modifier.padding(start = 8.dp, end = 8.dp, top = 2.dp),
            style = MaterialTheme.typography.bodySmall,
            color = c.muted,
        )
    }
}

@Composable
private fun CaptureLayoutSwitchRow(
    title: String,
    checked: Boolean,
    enabled: Boolean,
    tag: String,
    onCheckedChange: (Boolean) -> Unit,
    indent: androidx.compose.ui.unit.Dp = 0.dp,
) {
    val c = Signal.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onCheckedChange)
            .testTag(tag)
            .padding(start = 14.dp + indent, end = 14.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(title, style = SignalType.rowTitle, color = if (enabled) c.text else c.faint, modifier = Modifier.weight(1f))
        SignalSwitch(checked = checked, onCheckedChange = null, enabled = enabled)
    }
}

/**
 * Route Rail (iOS Settings > Capture Bar, #160): Off, Left or Right. In the thumb layout
 * it picks the hand (Off uses the right edge); otherwise it is the classic route column.
 */
@Composable
private fun CaptureRouteRailGroup(busy: Boolean, thumb: Boolean) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val placement = CaptureRouteRail.placement()
    SettingsSignalGroup(voxUiText("Route Rail")) {
        CaptureRouteRailPlacement.entries.forEachIndexed { index, option ->
            if (index > 0) SignalRowDivider()
            CaptureBarRadioRow(
                title = when (option) {
                    CaptureRouteRailPlacement.OFF -> voxString("Off")
                    CaptureRouteRailPlacement.LEFT -> voxString("Left")
                    CaptureRouteRailPlacement.RIGHT -> voxString("Right")
                },
                description = null,
                selected = placement == option,
                enabled = !busy,
                radioTag = "route-rail-${option.persistedName}",
                onSelect = { CaptureRouteRail.set(context, option) },
            )
        }
    }
    Text(
        if (thumb) {
            voxString("Which edge the thumb layout sits on. Off uses the right edge.")
        } else {
            voxString("On phones, show your routes in a column just above Speak so you can switch with one thumb. The top bar then names only the selected route.")
        },
        modifier = Modifier.padding(start = 8.dp, end = 8.dp, top = 2.dp),
        style = MaterialTheme.typography.bodySmall,
        color = Signal.colors.muted,
    )
}

/** Timestamp format choice as a Signal radio group. */
@Composable
private fun CaptureBarAppearanceGroups(
    configuration: CaptureBarConfiguration,
    busy: Boolean,
    setTwentyFourHour: (Boolean) -> Unit,
) {
    SettingsSignalGroup(voxUiText("Timestamp Format")) {
        CaptureTimestampFormat.entries.forEachIndexed { index, format ->
            if (index > 0) SignalRowDivider()
            CaptureBarRadioRow(
                title = if (format == CaptureTimestampFormat.TWELVE_HOUR) voxString("12-hour") else voxString("24-hour"),
                description = format.render(1700000000000, ZoneId.of("UTC")),
                monoDescription = true,
                selected = configuration.timestampFormat == format,
                enabled = !busy,
                radioTag = "timestamp-${format.wireName}",
                onSelect = { setTwentyFourHour(format == CaptureTimestampFormat.TWENTY_FOUR_HOUR) },
            )
        }
    }
}

@Composable
private fun CaptureBarRadioRow(
    title: String,
    description: String?,
    selected: Boolean,
    enabled: Boolean,
    onSelect: () -> Unit,
    monoDescription: Boolean = false,
    radioTag: String? = null,
) {
    val c = Signal.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .selectable(selected = selected, enabled = enabled, role = Role.RadioButton, onClick = onSelect)
            // On the row, which merges the radio and labels into the one node UI tests can reach.
            .then(if (radioTag != null) Modifier.testTag(radioTag) else Modifier)
            .padding(start = 6.dp, end = 14.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        RadioButton(
            selected = selected,
            onClick = null,
            enabled = enabled,
            colors = RadioButtonDefaults.colors(
                selectedColor = c.accent,
                unselectedColor = c.borderHi,
                disabledSelectedColor = c.faint,
                disabledUnselectedColor = c.border,
            ),
            modifier = Modifier.size(40.dp),
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = SignalType.rowTitle, color = if (enabled) c.text else c.faint)
            if (description != null) {
                Text(description, style = if (monoDescription) SignalType.monoCaption else SignalType.caption, color = c.muted)
            }
        }
    }
}

@Composable
private fun CaptureBarSwitchRow(
    title: String,
    description: String,
    checked: Boolean,
    enabled: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    switchTag: String? = null,
) {
    val c = Signal.colors
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = SignalType.rowTitle, color = if (enabled) c.text else c.faint)
            Text(description, style = SignalType.caption, color = c.muted)
        }
        SignalSwitch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            enabled = enabled,
            modifier = Modifier
                .then(if (switchTag != null) Modifier.testTag(switchTag) else Modifier)
                .semantics { contentDescription = title },
        )
    }
}

/**
 * One row of a grouped card that is split across lazy items: rounds and borders only
 * the outer corners so consecutive items read as a single hairline card.
 */
private fun Modifier.captureBarCardSegment(first: Boolean, last: Boolean, card: Color, border: Color): Modifier {
    val radius = SignalMetrics.GroupRadius
    val shape = RoundedCornerShape(
        topStart = if (first) radius else 0.dp,
        topEnd = if (first) radius else 0.dp,
        bottomStart = if (last) radius else 0.dp,
        bottomEnd = if (last) radius else 0.dp,
    )
    return this
        .clip(shape)
        .background(card)
        .drawBehind {
            val stroke = 1.dp.toPx()
            val r = radius.toPx()
            val top = if (first) stroke / 2 else -r - stroke
            val bottom = if (last) size.height - stroke / 2 else size.height + r + stroke
            drawRoundRect(
                color = border,
                topLeft = Offset(stroke / 2, top),
                size = Size(size.width - stroke, bottom - top),
                cornerRadius = CornerRadius(r - stroke / 2),
                style = Stroke(stroke),
            )
        }
}

internal fun captureBarActionUiText(action: CaptureBarAction): VoxUiText = when (action) {
    CaptureBarAction.ADD_MEDIA -> voxUiText("Add Media")
    CaptureBarAction.ADD_FILES -> voxUiText("Add Files")
    CaptureBarAction.SCAN_DOCUMENT -> voxUiText("Scan Document")
    CaptureBarAction.EXTRACT_TEXT -> voxUiText("Extract Text")
    CaptureBarAction.UNDO -> voxUiText("Undo")
    CaptureBarAction.FORMAT_MARKDOWN -> voxUiText("Format Markdown")
    CaptureBarAction.MARKDOWN_LINK -> voxUiText("Markdown Link")
    CaptureBarAction.DUE_DATE -> voxUiText("Set Due Date")
    CaptureBarAction.CHECKLIST -> voxUiText("Checklist")
    CaptureBarAction.BULLET_LIST -> voxUiText("Bullet List")
    CaptureBarAction.PASTE -> voxUiText("Paste")
    CaptureBarAction.INTERNAL_LINK -> voxUiText("Internal Link")
    CaptureBarAction.SKETCH -> voxUiText("Sketch")
    CaptureBarAction.CURRENT_LOCATION -> voxUiText("Current Location")
    CaptureBarAction.TIMESTAMP -> voxUiText("Insert Timestamp")
    CaptureBarAction.DATE -> voxUiText("Insert Date")
    CaptureBarAction.TEXT_CASE -> voxUiText("Change Text Case")
}

// region Signal settings rows

internal enum class SettingsIconTone { NEUTRAL, ACCENT, SUCCESS }

/** Mono uppercase label above a white, hairline-bordered 16dp card (iOS `settingsGroup`). */
@Composable
private fun SettingsSignalGroup(
    title: VoxUiText?,
    modifier: Modifier = Modifier,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    SignalGroup(title = title?.localized(), modifier = modifier, content = content)
}

/** Lock-icon privacy note under a group, as at the foot of iOS Settings. */
@Composable
private fun SettingsPrivacyFooter(text: String) {
    val c = Signal.colors
    Row(
        modifier = Modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, top = 6.dp, bottom = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(Icons.Outlined.Lock, contentDescription = null, tint = c.muted, modifier = Modifier.padding(top = 2.dp).size(14.dp))
        Text(text, style = SignalType.caption, color = c.muted)
    }
}

/**
 * Settings list item from the Settings board: 60dp segmented row with a 16sp title, a
 * 13sp `onSurfaceVariant` subtitle, an optional trailing value in primary and a chevron.
 * The leading tile is optional and only drawn when an icon is passed.
 */
@Composable
private fun SettingsSignalNavRow(
    title: String,
    subtitle: String?,
    onClick: () -> Unit,
    value: String? = null,
    icon: ImageVector? = null,
    iconTone: SettingsIconTone = SettingsIconTone.NEUTRAL,
    monoSubtitle: Boolean = false,
    subtitleMaxLines: Int = Int.MAX_VALUE,
    modifier: Modifier = Modifier,
) {
    val c = Signal.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 60.dp)
            .clickable(onClick = onClick)
            .padding(start = 16.dp, end = 12.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (icon != null) {
            when (iconTone) {
                SettingsIconTone.NEUTRAL -> SignalIconTile(icon)
                SettingsIconTone.ACCENT -> SignalIconTile(icon, primary = true)
                SettingsIconTone.SUCCESS -> SignalIconTile(icon, fill = c.successSoft, tint = c.success)
            }
        }
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge.copy(lineHeight = 22.sp), color = c.text)
            if (subtitle != null) {
                Text(
                    subtitle,
                    style = if (monoSubtitle) SignalType.monoCaption else MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp, lineHeight = 18.sp),
                    color = c.muted,
                    maxLines = subtitleMaxLines,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (value != null) {
            Text(
                value,
                style = MaterialTheme.typography.labelMedium.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium),
                color = c.tint,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 140.dp),
            )
        }
        Icon(
            Icons.AutoMirrored.Outlined.KeyboardArrowRight,
            contentDescription = null,
            tint = c.muted,
            modifier = Modifier.size(20.dp),
        )
    }
}

/**
 * "Get Vox.md Unlimited" card at the top of Settings: a 20dp `primaryContainer` card with
 * a 40dp primary mic tile. Once Unlimited is active it confirms that instead.
 */
@Composable
private fun SettingsUnlimitedCard(billingState: BillingUiState, onClick: () -> Unit) {
    val c = Signal.colors
    val active = billingState.hasUnlimitedAccess
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(c.accentSoft)
            .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp)
            .testTag("settings-unlimited"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(
            Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(if (active) c.success else c.accent),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                if (active) Icons.Outlined.CheckCircle else Icons.Outlined.MicNone,
                contentDescription = null,
                tint = if (active) c.successSoft else c.onAccent,
                modifier = Modifier.size(22.dp),
            )
        }
        Column(Modifier.weight(1f)) {
            Text(
                voxString(if (active) "Vox.md Unlimited" else "Get Vox.md Unlimited"),
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
                color = c.accentText,
            )
            Text(
                when {
                    billingState.scheduledSubscriptionProductID == VoxPlayCatalog.WEEKLY_PRODUCT_ID &&
                        !billingState.ownsLifetime -> voxString("Weekly starts at your next renewal.")
                    billingState.hasActiveSubscription && !billingState.ownsLifetime -> voxString("Unlimited subscription is active.")
                    active -> voxString("Unlimited is unlocked on this device.")
                    billingState.hasSubscriptionAccessEnded -> voxString("Your subscription has ended")
                    else -> voxString("Unlock unlimited local Capture and private, on-device transcription.")
                },
                style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp, lineHeight = 18.sp),
                color = c.accentText,
            )
        }
    }
}

/**
 * Asks System UI to add the Quick Capture tile (Android 13+); on older releases, or when
 * the tile is already added, it asks the launcher to pin the Capture widget instead.
 */
internal fun requestQuickCaptureTile(context: Context) {
    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
        val manager = context.getSystemService(android.app.StatusBarManager::class.java)
        if (manager != null) {
            manager.requestAddTileService(
                android.content.ComponentName(context, CaptureTileService::class.java),
                context.getString(R.string.tile_capture_label),
                android.graphics.drawable.Icon.createWithResource(context, R.drawable.keyboard_ic_mic),
                context.mainExecutor,
            ) { result ->
                if (result == android.app.StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) {
                    requestCaptureWidgetPin(context)
                }
            }
            return
        }
    }
    requestCaptureWidgetPin(context)
}

private fun requestCaptureWidgetPin(context: Context) {
    val widgets = android.appwidget.AppWidgetManager.getInstance(context)
    if (widgets.isRequestPinAppWidgetSupported) {
        widgets.requestPinAppWidget(android.content.ComponentName(context, VoxCaptureWidgetProvider::class.java), null, null)
    }
}

@Composable
internal fun SettingsNavigationRow(
    title: VoxUiText,
    subtitle: VoxUiText,
    value: String? = null,
    icon: ImageVector? = null,
    iconTone: SettingsIconTone = SettingsIconTone.NEUTRAL,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    SettingsSignalNavRow(
        title = title.localized(),
        subtitle = subtitle.localized(),
        onClick = onClick,
        value = value,
        icon = icon,
        iconTone = iconTone,
        modifier = modifier,
    )
}

@Composable
internal fun SettingsValueRow(title: VoxUiText, value: String) {
    SignalValueRow(title.localized(), value)
}

@Composable
internal fun SettingsActionRow(title: VoxUiText, modifier: Modifier = Modifier, onClick: () -> Unit) {
    SignalActionRow(title.localized(), onClick, modifier)
}

@Composable
internal fun SettingsSection(title: VoxUiText) {
    SignalSectionLabel(title.localized(), Modifier.padding(start = 4.dp, end = 4.dp, top = 20.dp, bottom = 6.dp))
}

@Composable
internal fun PlaceholderSettingsRow(title: VoxUiText, subtitle: VoxUiText) {
    val c = Signal.colors
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title.localized(), style = SignalType.rowTitle, color = c.text)
            Text(subtitle.localized(), style = SignalType.monoCaption, color = c.muted)
        }
        SignalBadge(voxString("Planned"), color = c.well, contentColor = c.muted)
    }
}

// endregion

/** Keeps `VoxTopBar(title) { back() }` binding the trailing lambda to Back. */
@Composable
internal fun VoxTopBar(title: VoxUiText, navigateBack: (() -> Unit)?) {
    VoxTopBar(title = title, navigateBack = navigateBack, subtitle = null)
}

@Composable
internal fun VoxTopBar(
    title: VoxUiText,
    navigateBack: (() -> Unit)?,
    subtitle: VoxUiText? = null,
    actions: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit = {},
) {
    md.vox.android.ui.SignalTopBar(
        title = title.localized(),
        navigateBack = navigateBack,
        subtitle = subtitle?.localized(),
        backDescription = voxString("Back"),
        actions = actions,
    )
}

/** Settings > Capture > Scanner (iOS scan settings, #352): PDF page size, JPEG quality and OCR. */
@Composable
internal fun ScannerSettingsScreen(navigateBack: () -> Unit) {
    val c = Signal.colors
    val context = androidx.compose.ui.platform.LocalContext.current
    val options = ScannerSettings.options()
    Scaffold(
        containerColor = c.bg,
        topBar = { VoxTopBar(voxUiText("Scans"), navigateBack) },
    ) { padding ->
        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(padding),
            contentPadding = PaddingValues(start = SignalMetrics.PageGutter, end = SignalMetrics.PageGutter, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            item {
                SettingsSignalGroup(voxUiText("Page Size")) {
                    ScanPageSize.entries.forEachIndexed { index, size ->
                        if (index > 0) SignalRowDivider()
                        CaptureBarRadioRow(
                            title = when (size) {
                                ScanPageSize.LETTER -> voxString("Letter")
                                ScanPageSize.A4 -> "A4"
                                ScanPageSize.EXACT -> voxString("Exact Size")
                            },
                            description = null,
                            selected = options.pageSize == size,
                            enabled = true,
                            radioTag = "scan-page-size-${size.persistedName}",
                            onSelect = { ScannerSettings.set(context, options.copy(pageSize = size)) },
                        )
                    }
                }
            }
            item {
                SettingsSignalGroup(voxUiText("JPEG Quality")) {
                    DocumentScanOptions.JPEG_QUALITY_CHOICES.forEachIndexed { index, percent ->
                        if (index > 0) SignalRowDivider()
                        CaptureBarRadioRow(
                            title = "$percent%",
                            description = null,
                            selected = options.jpegQualityPercent == percent,
                            enabled = true,
                            radioTag = "scan-quality-$percent",
                            onSelect = { ScannerSettings.set(context, options.copy(jpegQualityPercent = percent)) },
                        )
                    }
                }
            }
            item {
                SettingsSignalGroup(voxUiText("Text")) {
                    CaptureBarSwitchRow(
                        title = voxString("Recognize Text"),
                        description = voxString("Exact Size makes each PDF page match the scanned document with no border; Letter and A4 center it on a page with a margin. Turn off Recognize Text to keep recognized text out of the note."),
                        checked = options.recognizesText,
                        enabled = true,
                        onCheckedChange = { ScannerSettings.set(context, options.copy(recognizesText = it)) },
                        switchTag = "scan-recognize-text",
                    )
                }
            }
        }
    }
}
