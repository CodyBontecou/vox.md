package md.vox.android

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.UUID
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CaptureEntryTemplate
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.data.PortableRoute
import md.vox.android.data.PortableRouteCodec
import md.vox.android.data.PortableRouteError
import md.vox.android.data.PortableRouteImportError
import md.vox.android.data.PortableRouteImportPlan
import md.vox.android.data.PortableRouteLink
import md.vox.android.data.PortableRouteUnusedSetting
import md.vox.android.data.planPortableRouteImport
import md.vox.android.ui.CaptureViewModel
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalButton
import md.vox.android.ui.SignalType

/**
 * Route links (iOS `RouteImporter` + `RouteImportSheet`): a link opened during first run waits
 * here, and every import is remembered as originID -> local preset ID so opening the same link
 * again replaces the earlier import instead of adding a copy.
 */
internal class PortableRouteImportStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun setPendingPayload(payload: String?) {
        prefs.edit().apply { if (payload == null) remove(PENDING_KEY) else putString(PENDING_KEY, payload) }.apply()
    }

    fun takePendingPayload(): String? = prefs.getString(PENDING_KEY, null)?.also { setPendingPayload(null) }

    fun localPresetID(originID: String): String? = prefs.getString(ORIGIN_PREFIX + originID, null)

    fun recordImport(originID: String, presetID: String) {
        prefs.edit().putString(ORIGIN_PREFIX + originID, presetID).apply()
    }

    private companion object {
        const val FILE = "vox-route-import"
        const val PENDING_KEY = "pendingRouteImportPayload"
        const val ORIGIN_PREFIX = "importedRouteOrigin."
    }
}

internal object RouteLinks {
    /**
     * The payload of a Route link opened as [intent] (App Link or `voxboard://route-import`).
     * Empty for a Route link without one, which then reports a damaged link like iOS.
     */
    fun payload(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val url = intent.dataString?.takeIf(PortableRouteLink::isRouteLink) ?: return null
        return PortableRouteLink.payload(url).orEmpty()
    }

    /**
     * Whether an activity being created should take its intent's link. A launch from Recents or a
     * recreated activity carries the original intent again, after the link was already used.
     */
    fun shouldAcceptOnCreate(intentFlags: Int?, isRestored: Boolean): Boolean =
        !isRestored && ExternalCaptureRequestParser.shouldParseOnCreate(intentFlags, null)

    /** The Route's link, or null when it can't be one: unfinished, or over a link's limits. */
    fun shareUrl(preset: CapturePreset, entryTemplates: List<CaptureEntryTemplate>, defaultFolderName: String?): String? = try {
        PortableRouteLink.shareUrl(PortableRoute.from(preset, entryTemplates, defaultFolderName))
    } catch (_: PortableRouteError) {
        null
    }

    /** A share chooser for the Route's link; the subject is "Vox.md Route: <name>". */
    fun shareIntent(context: Context, routeName: String, url: String): Intent {
        val send = Intent(Intent.ACTION_SEND)
            .setType("text/plain")
            .putExtra(Intent.EXTRA_SUBJECT, RuntimeLocalization.format(context, java.util.Locale.getDefault(), "Vox.md Route: %@", routeName))
            .putExtra(Intent.EXTRA_TEXT, url)
        return Intent.createChooser(send, null)
    }
}

/** The plan checked that the preset store accepts what confirming saves. */
private data class RouteImportRequest(val route: PortableRoute, val plan: PortableRouteImportPlan)

/**
 * Takes a pending Route link once the app is ready (first run is over and the vault is set up)
 * and shows the import sheet for it.
 */
@Composable
internal fun RouteImportHost(model: CaptureViewModel, ready: Boolean, linkToken: Int) {
    val context = LocalContext.current
    val store = remember(context) { PortableRouteImportStore(context) }
    val untitledName = voxString("Untitled Route")
    var request by remember { mutableStateOf<RouteImportRequest?>(null) }
    var error by remember { mutableStateOf<VoxUiText?>(null) }
    // Also keyed on the open sheet: a link that arrives while one is up is shown when it closes.
    LaunchedEffect(linkToken, ready, request == null) {
        if (!ready || request != null) return@LaunchedEffect
        val payload = store.takePendingPayload() ?: return@LaunchedEffect
        error = null
        val failure = runCatching {
            val route = PortableRouteCodec.decode(payload)
            val presets = model.state.value.presetCollection?.presets.orEmpty()
            val plan = planPortableRouteImport(
                route,
                presets,
                mappedPresetID = store.localPresetID(route.originID),
                newPresetID = UUID.randomUUID().toString().lowercase(),
                untitledName = untitledName,
            )
            request = RouteImportRequest(route, plan)
        }.exceptionOrNull() ?: return@LaunchedEffect
        error = when (failure) {
            PortableRouteError.Malformed -> voxUiText("This Route link is damaged or incomplete.")
            is PortableRouteError.UnsupportedVersion ->
                voxUiText("This Route link was made by a newer version of Vox.md. Update Vox.md and open it again.")
            PortableRouteImportError.TooManyRoutes ->
                voxUiText("Vox.md can't keep any more Routes. Delete one, then open the link again.")
            PortableRouteImportError.Unsupported ->
                voxUiText("Vox.md for Android can't store this Route. Its name, properties, note path or prompt is too long or uses characters Android doesn't support.")
            else -> voxUiText("This Route link contains settings Vox.md can't import.")
        }
    }
    // A dialog like iOS: a snackbar here is pushed off screen while the capture keyboard is open.
    error?.let { message ->
        AlertDialog(
            onDismissRequest = { error = null },
            title = { Text(voxString("Route Link Can't Be Opened")) },
            text = { Text(message.localized()) },
            confirmButton = { TextButton(onClick = { error = null }) { Text(voxString("OK")) } },
        )
    }
    request?.let { current ->
        RouteImportSheet(
            route = current.route,
            plan = current.plan,
            savePreset = { preset, onFailed, onSaved ->
                model.savePreset(preset, onFailed = onFailed) {
                    store.recordImport(current.route.originID, preset.id)
                    onSaved()
                }
            },
            currentPreset = { id -> model.state.value.presetCollection?.presets?.firstOrNull { it.id == id } },
            dismiss = { request = null },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun RouteImportSheet(
    route: PortableRoute,
    plan: PortableRouteImportPlan,
    savePreset: (CapturePreset, () -> Unit, () -> Unit) -> Unit,
    currentPreset: (String) -> CapturePreset?,
    dismiss: () -> Unit,
) {
    val c = Signal.colors
    val context = LocalContext.current
    val preset = plan.preset
    val existing = plan.existing
    // Null: the Route is not added yet. Otherwise the ID of the preset it became.
    var addedID by remember { mutableStateOf<String?>(null) }
    var pickedFolder by remember { mutableStateOf<String?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    val hint = route.folderHint.ifBlank { null }
    val needsFolder = existing?.destination == null
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri: Uri? ->
        val id = addedID
        val saved = id?.let(currentPreset)
        if (uri == null || saved == null) return@rememberLauncherForActivityResult
        runCatching {
            context.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } // Like the app's other folder pickers: without a lasting grant, Capture asks to re-grant it.
        val name = queryTreeDisplayName(context, uri).take(128)
        isWorking = true
        savePreset(saved.copy(destination = CaptureDestination(UUID.randomUUID().toString(), name, uri.toString())), { isWorking = false }) {
            pickedFolder = name
            isWorking = false
        }
    }
    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = c.bg,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        // The sheet is its own window, so the activity's setting doesn't reach it.
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("route-import-sheet"),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(start = 20.dp, end = 20.dp, bottom = 16.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                voxString("Shared Route"),
                style = SignalType.caption,
                color = c.muted,
            )
            Text(
                preset.name,
                style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold, fontSize = 22.sp),
                color = c.text,
                modifier = Modifier.semantics { heading() },
            )
            SummaryRow(voxString("Process"), routeProcessUiText(preset).localized())
            SummaryRow(voxString("Deliver"), presetRouteDescription(preset))
            if (hint != null) SummaryRow(voxString("Folder"), hint)
            when {
                addedID == null -> {
                    if (plan.literalTokens.isNotEmpty()) {
                        Text(
                            voxFormat("Android writes %@ in this Route's paths as is, without filling it in.", plan.literalTokens.joinToString(", ")),
                            style = SignalType.caption,
                            color = c.muted,
                            modifier = Modifier.testTag("route-import-literal-tokens"),
                        )
                    }
                    if (plan.unusedSettings.isNotEmpty()) {
                        Text(
                            voxFormat("Not used on Android: %@", plan.unusedSettings.map { unusedSettingName(it) }.joinToString(", ")),
                            style = SignalType.caption,
                            color = c.muted,
                            modifier = Modifier.testTag("route-import-unused-settings"),
                        )
                    }
                    if (existing != null) {
                        Text(
                            voxString("You already have this Route. Replacing it updates its settings and keeps its folder."),
                            style = SignalType.caption,
                            color = c.muted,
                        )
                    }
                    SignalButton(
                        text = if (existing == null) voxString("Add Route") else voxString("Replace Route"),
                        onClick = {
                            isWorking = true
                            savePreset(preset, { isWorking = false }) {
                                isWorking = false
                                addedID = preset.id
                                if (!(existing == null || needsFolder)) dismiss()
                            }
                        },
                        enabled = !isWorking,
                        modifier = Modifier.testTag("route-import-add"),
                    )
                    TextButton(onClick = dismiss, modifier = Modifier.fillMaxWidth()) { Text(voxString("Cancel")) }
                }
                pickedFolder != null -> {
                    Text(pickedFolder.orEmpty(), style = SignalType.mono, color = c.muted)
                    SignalButton(text = voxString("Done"), onClick = dismiss, modifier = Modifier.testTag("route-import-done"))
                }
                else -> {
                    Text(
                        if (hint != null) voxFormat("Pick the “%@” folder.", hint) else voxString("Choose Folder"),
                        style = SignalType.caption,
                        color = c.text,
                    )
                    Text(
                        voxString("Until you pick a folder, this Route writes to your default folder. You can change it later from the Route."),
                        style = SignalType.caption,
                        color = c.muted,
                    )
                    SignalButton(
                        text = voxString("Choose Folder"),
                        onClick = { picker.launch(null) },
                        enabled = !isWorking,
                        icon = Icons.Outlined.FolderOpen,
                        modifier = Modifier.testTag("route-import-choose-folder"),
                    )
                    TextButton(onClick = dismiss, modifier = Modifier.fillMaxWidth()) { Text(voxString("Later")) }
                }
            }
        }
    }
}

@Composable
private fun unusedSettingName(setting: PortableRouteUnusedSetting): String = when (setting) {
    PortableRouteUnusedSetting.MARKDOWN_TEMPLATE -> voxString("Markdown Template")
    PortableRouteUnusedSetting.RECORDING_QUALITY -> voxString("Recording Quality")
    PortableRouteUnusedSetting.GENERATED_METADATA -> voxString("Add generated title, tags & category")
}

@Composable
private fun SummaryRow(kind: String, value: String) {
    val c = Signal.colors
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        Text(kind, style = SignalType.caption, color = c.muted, modifier = Modifier.padding(top = 2.dp))
        Text(value, style = SignalType.mono, color = c.text)
    }
}
