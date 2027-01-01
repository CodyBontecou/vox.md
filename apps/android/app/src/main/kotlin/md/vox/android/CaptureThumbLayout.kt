package md.vox.android

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.KeyboardHide
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import md.vox.android.capturedomain.LiveNoteStatus
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalRouteTile
import md.vox.android.ui.SignalRouteTone
import md.vox.android.ui.SignalType

// region Preferences

internal const val COMPOSER_PREFERENCES = "vox_capture_composer"

private fun composerPreferences(context: Context): SharedPreferences =
    context.getSharedPreferences(COMPOSER_PREFERENCES, Context.MODE_PRIVATE)

/**
 * Settings > Capture Bar > Layout > Thumb Layout (iOS `CaptureThumbLayout`,
 * `capture.layout.thumbRail.v1`). On phones, routes and actions sit in one column on the
 * Route Rail edge with Speak in the bottom corner under the thumb. Absent means on, as on
 * iOS. A phone preference kept on this device, beside [CaptureRouteRail].
 */
internal object CaptureThumbLayout {
    internal const val KEY = "thumb_layout"
    const val DEFAULT_VALUE = true
    private var loaded = false
    private var enabled by mutableStateOf(DEFAULT_VALUE)

    fun read(preferences: SharedPreferences): Boolean = preferences.getBoolean(KEY, DEFAULT_VALUE)

    @Composable
    fun enabled(): Boolean {
        val context = LocalContext.current
        if (!loaded) {
            enabled = read(composerPreferences(context))
            loaded = true
        }
        return enabled
    }

    fun set(context: Context, value: Boolean) {
        enabled = value
        loaded = true
        composerPreferences(context).edit().putBoolean(KEY, value).apply()
    }
}

/**
 * The thumb layout is drawn on phones only (portrait-width windows that aren't short):
 * tablets, unfolded foldables and landscape keep the classic header and bottom bar.
 */
internal fun usesThumbLayout(enabled: Boolean, isPhone: Boolean): Boolean = enabled && isPhone

/** The thumb layout always has a side: the Route Rail edge, with Off meaning the right (iOS `railPlacement(for:)`). */
internal val CaptureRouteRailPlacement.thumbSide: CaptureRouteRailPlacement
    get() = if (this == CaptureRouteRailPlacement.OFF) CaptureRouteRailPlacement.RIGHT else this

internal val CaptureRouteRailPlacement.isLeft: Boolean get() = this == CaptureRouteRailPlacement.LEFT

// endregion

// region Rail buttons (#384)

/** The thumb rail's customizable buttons, in default top-to-bottom order (iOS `CaptureThumbRailButton`). */
internal enum class CaptureThumbRailButton(val persistedName: String) {
    FORMAT("format"),
    SETTINGS("settings"),
    ACTIVITY("activity"),
    FILES("files"),
    ATTACH("attach"),
    ;

    /** Settings can move but never leave the rail: in the thumb layout there is no other way to reach it. */
    val isRemovable: Boolean get() = this != SETTINGS

    val label: CaptureButtonLabel
        get() = when (this) {
            FORMAT -> CaptureButtonLabel.FORMAT
            SETTINGS -> CaptureButtonLabel.SETTINGS
            ACTIVITY -> CaptureButtonLabel.ACTIVITY
            FILES -> CaptureButtonLabel.FILES
            ATTACH -> CaptureButtonLabel.ATTACH
        }

    companion object {
        fun fromPersistedName(value: String): CaptureThumbRailButton? = entries.firstOrNull { it.persistedName == value }
    }
}

/**
 * Order and visibility of the rail's buttons (iOS `CaptureThumbRailLayout`). Stored as
 * comma-separated tokens in top-to-bottom order, a `-` prefix marking a removed button
 * (`"settings,-activity,files"`), the same format as iOS. Parsing drops unknown and
 * repeated tokens, keeps Settings shown, and appends any missing button (shown) in
 * default order, so `""` is the default.
 */
internal data class CaptureThumbRailLayout(val entries: List<Entry>) {
    data class Entry(val button: CaptureThumbRailButton, val isShown: Boolean)

    val shown: List<CaptureThumbRailButton> get() = entries.filter { it.isShown }.map { it.button }
    val removed: List<CaptureThumbRailButton> get() = entries.filterNot { it.isShown }.map { it.button }

    fun serialized(): String = entries.joinToString(",") { (if (it.isShown) "" else "-") + it.button.persistedName }

    fun removing(button: CaptureThumbRailButton): CaptureThumbRailLayout =
        if (!button.isRemovable) this else copy(entries = entries.map { if (it.button == button) it.copy(isShown = false) else it })

    fun restoring(button: CaptureThumbRailButton): CaptureThumbRailLayout =
        copy(entries = entries.map { if (it.button == button) it.copy(isShown = true) else it })

    /** The shown neighbour `offset` steps away (-1 up, +1 down), skipping removed buttons. */
    private fun neighbourIndex(button: CaptureThumbRailButton, offset: Int): Int? {
        val index = entries.indexOfFirst { it.button == button }
        if (index < 0 || !entries[index].isShown) return null
        var next = index + offset
        while (next in entries.indices) {
            if (entries[next].isShown) return next
            next += offset
        }
        return null
    }

    fun canMove(button: CaptureThumbRailButton, offset: Int): Boolean = neighbourIndex(button, offset) != null

    /** Swaps the button with its shown neighbour; at either end nothing changes. */
    fun moving(button: CaptureThumbRailButton, offset: Int): CaptureThumbRailLayout {
        val target = neighbourIndex(button, offset) ?: return this
        val index = entries.indexOfFirst { it.button == button }
        val reordered = entries.toMutableList()
        reordered[index] = entries[target]
        reordered[target] = entries[index]
        return copy(entries = reordered)
    }

    companion object {
        val DEFAULT = CaptureThumbRailLayout(CaptureThumbRailButton.entries.map { Entry(it, true) })

        fun parse(value: String?): CaptureThumbRailLayout {
            val seen = mutableSetOf<CaptureThumbRailButton>()
            val parsed = mutableListOf<Entry>()
            value.orEmpty().split(',').map(String::trim).filter(String::isNotEmpty).forEach { token ->
                val removed = token.startsWith("-")
                val button = CaptureThumbRailButton.fromPersistedName(token.removePrefix("-")) ?: return@forEach
                if (!seen.add(button)) return@forEach
                parsed += Entry(button, isShown = !removed || !button.isRemovable)
            }
            CaptureThumbRailButton.entries.filter { it !in seen }.forEach { parsed += Entry(it, true) }
            return CaptureThumbRailLayout(parsed)
        }
    }
}

/** The rail layout, remembered on this phone (iOS `capture.layout.thumbRail.buttons.v1`). */
internal object CaptureThumbRailButtons {
    internal const val KEY = "thumb_rail_buttons"
    private var loaded = false
    private var layout by mutableStateOf(CaptureThumbRailLayout.DEFAULT)

    fun read(context: Context): CaptureThumbRailLayout =
        CaptureThumbRailLayout.parse(composerPreferences(context).getString(KEY, null))

    @Composable
    fun layout(): CaptureThumbRailLayout {
        val context = LocalContext.current
        if (!loaded) {
            layout = read(context)
            loaded = true
        }
        return layout
    }

    fun set(context: Context, value: CaptureThumbRailLayout) {
        layout = value
        loaded = true
        composerPreferences(context).edit().putString(KEY, value.serialized()).apply()
    }
}

// endregion

// region Button labels (#199, #262)

/**
 * Captions under the capture screen's buttons (iOS `CaptureButtonLabel`), in Settings
 * order. Play is iOS-only: Android has no note-recording player.
 */
internal enum class CaptureButtonLabel(val persistedName: String) {
    FORMAT("format"),
    SETTINGS("settings"),
    ACTIVITY("activity"),
    FILES("files"),
    ATTACH("attach"),
    NEW_NOTE("newNote"),
    SEND("send"),
    ROUTE("route"),
    RECORD_NEW("recordNew"),
    SPEAK("speak"),
    ;

    companion object {
        fun fromPersistedName(value: String): CaptureButtonLabel? = entries.firstOrNull { it.persistedName == value }
    }
}

/** The label's name in Settings and, for buttons, its caption. */
@Composable
internal fun CaptureButtonLabel.localizedTitle(): String = when (this) {
    CaptureButtonLabel.FORMAT -> voxString("Format")
    CaptureButtonLabel.SETTINGS -> voxString("Settings")
    CaptureButtonLabel.ACTIVITY -> voxString("Activity")
    CaptureButtonLabel.FILES -> voxString("Files")
    CaptureButtonLabel.ATTACH -> voxString("Attach")
    CaptureButtonLabel.NEW_NOTE -> voxString("New note")
    CaptureButtonLabel.SEND -> voxString("Send")
    CaptureButtonLabel.ROUTE -> voxString("Route Name")
    CaptureButtonLabel.RECORD_NEW -> voxString("Record new")
    CaptureButtonLabel.SPEAK -> voxString("Speak")
}

/** Which captions show: the master switch, then any turned off one by one. */
internal data class CaptureButtonLabelSettings(
    val showsLabels: Boolean = true,
    val hidden: Set<CaptureButtonLabel> = emptySet(),
) {
    fun shows(label: CaptureButtonLabel): Boolean = showsLabels && label !in hidden

    /** Captions make way for the text while typing, as on iOS (`showsBarCaptions`). */
    fun showsCaption(label: CaptureButtonLabel, typing: Boolean): Boolean = !typing && shows(label)

    fun serializedHidden(): String = CaptureButtonLabel.entries.filter { it in hidden }.joinToString(",") { it.persistedName }

    companion object {
        fun parseHidden(value: String?): Set<CaptureButtonLabel> =
            value.orEmpty().split(',').mapNotNull { CaptureButtonLabel.fromPersistedName(it.trim()) }.toSet()
    }
}

/** Settings > Capture Bar > Button Labels, remembered on this phone. All shown by default. */
internal object CaptureButtonLabels {
    internal const val SHOWS_KEY = "button_labels"
    internal const val HIDDEN_KEY = "hidden_button_labels"
    private var loaded = false
    private var settings by mutableStateOf(CaptureButtonLabelSettings())

    @Composable
    fun settings(): CaptureButtonLabelSettings {
        val context = LocalContext.current
        if (!loaded) {
            val preferences = composerPreferences(context)
            settings = CaptureButtonLabelSettings(
                showsLabels = preferences.getBoolean(SHOWS_KEY, true),
                hidden = CaptureButtonLabelSettings.parseHidden(preferences.getString(HIDDEN_KEY, null)),
            )
            loaded = true
        }
        return settings
    }

    fun set(context: Context, value: CaptureButtonLabelSettings) {
        settings = value
        loaded = true
        composerPreferences(context).edit()
            .putBoolean(SHOWS_KEY, value.showsLabels)
            .putString(HIDDEN_KEY, value.serializedHidden())
            .apply()
    }
}

// endregion

// region Geometry

/** Rail column width and its edge padding (iOS `CaptureThumbRail.width`, `.padding(.horizontal, 4)`). */
internal val ThumbRailWidth = 52.dp
internal val ThumbRailEdgePadding = 4.dp

/** Editor gutter on the rail side: the rail and its padding, so text never sits under the orbs. */
internal val ThumbRailGutter = ThumbRailWidth + ThumbRailEdgePadding * 2

private val ThumbRailHitHeight = 46.dp
private val ThumbRailDisc = 30.dp
private val ThumbRailSelectedNameHeight = 14.dp

/** Speak's diameter in the corner: 56 at rest, 48 while typing (iOS QuickCaptureView). */
internal fun thumbSpeakDiameter(typing: Boolean): Dp = if (typing) 48.dp else 56.dp

/** The typing strip, read from the rail edge outward (iOS `wholeRowSlots`). */
internal enum class CaptureThumbBarSlot { SPEAK, RECORD_NEW, PINS, MORE }

internal fun thumbBarSlots(railIsLeft: Boolean): List<CaptureThumbBarSlot> {
    val fromLeft = listOf(CaptureThumbBarSlot.SPEAK, CaptureThumbBarSlot.RECORD_NEW, CaptureThumbBarSlot.PINS, CaptureThumbBarSlot.MORE)
    return if (railIsLeft) fromLeft else fromLeft.reversed()
}

/** Activity's badge: a dot for one waiting capture, a count for more, capped at "99+". */
internal fun thumbActivityBadgeText(count: Int): String? = when {
    count <= 1 -> null
    count > 99 -> "99+"
    else -> count.toString()
}

// endregion

// region Rail

/**
 * Phone thumb layout (port of iOS `CaptureThumbRail`): one column on the Route Rail edge,
 * read from the bottom corner up. While typing, Hide keyboard sits lowest; routes come
 * next, nearest the corner (first route lowest), then the actions. Speak is the corner
 * itself, in the bottom bar. A column taller than the room scrolls; a short one rests at
 * the bottom, just above Speak. No backdrop (#403).
 */
@Composable
internal fun CaptureThumbRail(
    routes: List<CaptureRoutePill>,
    selectedID: String?,
    routesEnabled: Boolean,
    showsRouteName: Boolean,
    select: (String) -> Unit,
    modifier: Modifier = Modifier,
    cornerControl: (@Composable () -> Unit)? = null,
    /** `capture-thumb-rail-left` on the left hand, so tests can tell the edge. */
    testTag: String = "capture-thumb-rail",
    actions: @Composable ColumnScope.() -> Unit,
) {
    val c = Signal.colors
    val scroll = rememberScrollState()
    BoxWithConstraints(
        modifier
            .padding(horizontal = ThumbRailEdgePadding)
            .width(ThumbRailWidth)
            .testTag(testTag),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                // Reverse scrolling starts at the bottom: the corner end of the column.
                .verticalScroll(scroll, reverseScrolling = true)
                .heightIn(min = maxHeight)
                .padding(vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.Bottom),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            actions()
            if (routes.size > 1) {
                Box(Modifier.width(28.dp).height(1.dp).background(c.border).clearAndSetSemantics {})
                ThumbRouteStack(routes, selectedID, routesEnabled, showsRouteName, select)
            }
            cornerControl?.invoke()
        }
    }
}

@Composable
private fun ThumbRouteStack(
    routes: List<CaptureRoutePill>,
    selectedID: String?,
    enabled: Boolean,
    showsName: Boolean,
    select: (String) -> Unit,
) {
    val c = Signal.colors
    val routeLabel = voxString("Route")
    val selectedName = routes.firstOrNull { it.id == selectedID }?.name?.trim().orEmpty()
    // With more routes than fit, the selected one scrolls into view on appear and on
    // change (iOS `scroller.scrollTo(selectedID)`).
    val selectedTile = remember { BringIntoViewRequester() }
    LaunchedEffect(selectedID) { selectedTile.bringIntoView() }
    Column(
        modifier = Modifier
            .alpha(if (enabled) 1f else 0.45f)
            .semantics {
                contentDescription = routeLabel
                stateDescription = selectedName
            }
            .testTag("capture-route-rail"),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // Drawn last route first, so route 1 sits lowest, nearest Speak.
        routes.withIndex().reversed().forEach { (index, route) ->
            val on = route.id == selectedID
            val name = route.name.trim().ifEmpty { "Default" }
            Column(
                modifier = Modifier
                    .width(ThumbRailWidth)
                    .heightIn(min = ThumbRailHitHeight)
                    .then(if (on) Modifier.bringIntoViewRequester(selectedTile) else Modifier)
                    .clickable(enabled = enabled, role = Role.RadioButton) {
                        if (routeRailSelects(route.id, selectedID, enabled, routes)) select(route.id)
                    }
                    .semantics {
                        contentDescription = name
                        selected = on
                    }
                    .testTag(if (on) "capture-route-rail-selected" else "capture-route-rail-${route.id}"),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Box(
                    Modifier
                        .padding(top = 4.dp)
                        .background(c.bg, CircleShape)
                        .border(if (on) 2.dp else 1.dp, if (on) c.text else c.border, CircleShape)
                        .padding(3.dp),
                ) {
                    SignalRouteTile(
                        label = route.emoji ?: name,
                        size = ThumbRailDisc,
                        tone = SignalRouteTone.forIndex(index),
                        circular = true,
                    )
                }
                if (on && showsName) {
                    Text(
                        name,
                        style = SignalType.caption.copy(fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = c.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Center,
                        modifier = Modifier
                            .width(ThumbRailWidth)
                            .height(ThumbRailSelectedNameHeight)
                            .clearAndSetSemantics {},
                    )
                }
            }
        }
    }
}

/**
 * A ringed orb (iOS `SignalCircleButtonStyle(ringed: true)`): a 30dp disc with a 3dp
 * background ring and a hairline, in a 46dp hit area, with an optional caption.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun ThumbOrbButton(
    description: String,
    testTag: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    glyph: String? = null,
    caption: String? = null,
    filled: Color? = null,
    contentColor: Color? = null,
    enabled: Boolean = true,
    state: String? = null,
    onLongClick: (() -> Unit)? = null,
    longClickLabel: String? = null,
    badge: (@Composable () -> Unit)? = null,
) {
    val c = Signal.colors
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Box(
            modifier = Modifier
                .size(ThumbRailHitHeight)
                .clip(CircleShape)
                .combinedClickable(
                    enabled = enabled,
                    role = Role.Button,
                    onClick = onClick,
                    onLongClick = onLongClick,
                    onLongClickLabel = longClickLabel,
                )
                .semantics {
                    contentDescription = description
                    if (state != null) stateDescription = state
                }
                .testTag(testTag),
            contentAlignment = Alignment.Center,
        ) {
            val ink = when {
                !enabled -> (contentColor ?: if (filled != null) c.onAccent else c.text).copy(alpha = 0.35f)
                contentColor != null -> contentColor
                filled != null -> c.onAccent
                else -> c.text
            }
            Box(
                Modifier
                    .size(ThumbRailDisc + 6.dp)
                    // iOS `SignalCircleButtonStyle(ringed:)`: a page-coloured ring with a
                    // hairline around it, like a route tile.
                    .background(c.bg, CircleShape)
                    .border(1.dp, c.border, CircleShape)
                    .padding(3.dp)
                    .clip(CircleShape)
                    .background((filled ?: c.well).copy(alpha = if (enabled) 1f else 0.35f)),
                contentAlignment = Alignment.Center,
            ) {
                when {
                    icon != null -> Icon(icon, contentDescription = null, tint = ink, modifier = Modifier.size(16.dp))
                    glyph != null -> Text(glyph, style = SignalType.monoCaption.copy(fontSize = 12.sp), fontWeight = FontWeight.Medium, color = ink, maxLines = 1)
                }
            }
            badge?.invoke()
        }
        if (caption != null) ThumbCaption(caption)
    }
}

/**
 * In the thumb strip, Capture Bar pins and "•••" draw as ringed discs like the rail's
 * buttons (iOS `CaptureEditorToolbar.usesRingedControls`), not as rounded chips.
 */
internal val LocalCaptureBarRinged = staticCompositionLocalOf { false }

/**
 * A ringed disc for a strip control: 30dp disc in a page-coloured ring with a hairline,
 * in a 46dp hit area. [open] inverts the disc (iOS `MoreButtonStyle(isOpen:)`).
 */
@Composable
internal fun ThumbRingedControl(
    onClick: () -> Unit,
    enabled: Boolean,
    description: String,
    modifier: Modifier = Modifier,
    open: Boolean = false,
    state: String? = null,
    content: @Composable () -> Unit,
) {
    val c = Signal.colors
    Box(
        modifier = modifier
            .size(ThumbRailHitHeight)
            .clip(CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics {
                contentDescription = description
                if (state != null) stateDescription = state
            },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(ThumbRailDisc + 6.dp)
                .background(c.bg, CircleShape)
                .border(1.dp, c.border, CircleShape)
                .padding(3.dp)
                .clip(CircleShape)
                .background(if (open) c.text else c.well)
                .alpha(if (enabled) 1f else 0.5f),
            contentAlignment = Alignment.Center,
        ) {
            // Chip icons are 20dp; in the 30dp disc they draw at 16dp like the rail's.
            Box(Modifier.scale(0.8f), contentAlignment = Alignment.Center) { content() }
        }
    }
}

/** The short caption under a thumb-layout button (iOS `CaptureBarCaptionText`). */
@Composable
internal fun ThumbCaption(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = SignalType.caption.copy(fontSize = 11.sp, lineHeight = 13.sp),
        color = Signal.colors.muted,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        textAlign = TextAlign.Center,
        // The button already names itself; TalkBack skips the caption, tests can still read it.
        modifier = modifier.width(ThumbRailWidth + 12.dp).semantics { hideFromAccessibility() },
    )
}

/**
 * A customizable rail button with its long-press menu (iOS #389): Move up, Move down and
 * Remove from rail (Settings can't be removed). Changes save at once.
 */
@Composable
internal fun ThumbRailCustomizableButton(
    button: CaptureThumbRailButton,
    layout: CaptureThumbRailLayout,
    content: @Composable (onLongClick: () -> Unit, longClickLabel: String) -> Unit,
) {
    val context = LocalContext.current
    var showsMenu by remember { mutableStateOf(false) }
    val editLabel = voxString("Edit")
    Box {
        content({ showsMenu = true }, editLabel)
        DropdownMenu(expanded = showsMenu, onDismissRequest = { showsMenu = false }) {
            DropdownMenuItem(
                text = { Text(voxString("Move up")) },
                leadingIcon = { Icon(Icons.Outlined.KeyboardArrowUp, contentDescription = null) },
                enabled = layout.canMove(button, -1),
                onClick = {
                    showsMenu = false
                    CaptureThumbRailButtons.set(context, layout.moving(button, -1))
                },
                modifier = Modifier.testTag("capture-rail-button-move-up"),
            )
            DropdownMenuItem(
                text = { Text(voxString("Move down")) },
                leadingIcon = { Icon(Icons.Outlined.KeyboardArrowDown, contentDescription = null) },
                enabled = layout.canMove(button, 1),
                onClick = {
                    showsMenu = false
                    CaptureThumbRailButtons.set(context, layout.moving(button, 1))
                },
                modifier = Modifier.testTag("capture-rail-button-move-down"),
            )
            if (button.isRemovable) {
                DropdownMenuItem(
                    text = { Text(voxString("Remove from rail"), color = Signal.colors.error) },
                    leadingIcon = { Icon(Icons.Outlined.Close, contentDescription = null, tint = Signal.colors.error) },
                    onClick = {
                        showsMenu = false
                        CaptureThumbRailButtons.set(context, layout.removing(button))
                    },
                    modifier = Modifier.testTag("capture-rail-button-remove"),
                )
            }
        }
    }
}

/** Activity's badge on a rail orb: a 9dp dot for one, a count capsule for more. */
@Composable
internal fun ThumbActivityBadge(count: Int) {
    if (count <= 0) return
    val c = Signal.colors
    val text = thumbActivityBadgeText(count)
    Box(Modifier.fillMaxWidth().fillMaxHeight()) {
        if (text == null) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-7).dp, y = 7.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(c.warning),
            )
        } else {
            Text(
                text,
                style = SignalType.monoCaption.copy(fontSize = 10.sp, lineHeight = 12.sp),
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-1).dp, y = 1.dp)
                    .clip(CircleShape)
                    .background(c.warning)
                    .padding(horizontal = 4.dp)
                    .clearAndSetSemantics {},
            )
        }
    }
}

// endregion

// region Bottom bar

/**
 * Speak as a round button for the thumb layout's corner (iOS `CaptureSpeakRoundLabel`).
 * Tap records or stops; a long press opens the detailed recording controls.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun ThumbSpeakButton(
    diameter: Dp,
    fill: Color,
    content: Color,
    enabled: Boolean,
    showsProgress: Boolean,
    description: String,
    detailsLabel: String,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    caption: String?,
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Box(
            modifier = Modifier
                .size(diameter)
                .clip(CircleShape)
                .background(fill)
                .combinedClickable(enabled = enabled, role = Role.Button, onClick = onClick, onLongClick = onLongClick)
                .semantics {
                    role = Role.Button
                    contentDescription = description
                    if (enabled) {
                        onClick(label = description) {
                            onClick()
                            true
                        }
                        onLongClick(label = detailsLabel) {
                            onLongClick()
                            true
                        }
                    } else {
                        disabled()
                    }
                }
                .testTag("capture-speak"),
            contentAlignment = Alignment.Center,
        ) {
            if (showsProgress) {
                CircularProgressIndicator(Modifier.size(diameter * 0.4f), strokeWidth = 2.dp, color = content)
            } else {
                Icon(
                    Icons.Outlined.Mic,
                    contentDescription = null,
                    tint = content,
                    modifier = Modifier.size(diameter * 0.42f),
                )
            }
        }
        if (caption != null) ThumbCaption(caption)
    }
}

/**
 * The thumb layout's bottom bar (iOS `CaptureEditorToolbar` with a corner accessory,
 * #403). At rest only Speak and Record new, in the rail's corner. While typing, one strip
 * runs the width: Speak stays in the corner and Record new, the route's pinned actions and
 * "•••" scroll beneath it, mirrored for the left hand. No panel behind it.
 */
@Composable
internal fun CaptureThumbBottomBar(
    railIsLeft: Boolean,
    showsStrip: Boolean,
    speak: @Composable () -> Unit,
    recordNew: (@Composable () -> Unit)?,
    pins: @Composable () -> Unit,
    more: @Composable () -> Unit,
    speakDiameter: Dp,
    modifier: Modifier = Modifier,
) {
    // Physical edges: the corner follows the rail in right-to-left layouts too.
    val direction = LocalLayoutDirection.current
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(modifier.fillMaxWidth().padding(horizontal = 8.dp).testTag("capture-bottom-bar")) {
            if (!showsStrip) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = if (railIsLeft) Arrangement.Start else Arrangement.End,
                    verticalAlignment = Alignment.Bottom,
                ) {
                    val items: List<@Composable () -> Unit> = listOfNotNull(speak, recordNew?.let { r -> { Box(Modifier.padding(horizontal = 4.dp)) { r() } } })
                    (if (railIsLeft) items else items.reversed()).forEach { item ->
                        CompositionLocalProvider(LocalLayoutDirection provides direction) { item() }
                    }
                }
            } else {
                val scroll = rememberScrollState()
                BoxWithConstraints(Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier
                            .horizontalScroll(scroll, reverseScrolling = !railIsLeft)
                            .widthIn(min = maxWidth)
                            .testTag("capture-bottom-bar-strip"),
                        horizontalArrangement = Arrangement.spacedBy(6.dp, if (railIsLeft) Alignment.Start else Alignment.End),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        thumbBarSlots(railIsLeft).forEach { slot ->
                            CompositionLocalProvider(LocalLayoutDirection provides direction) {
                                when (slot) {
                                    // Room for Speak, which floats over this end of the strip.
                                    CaptureThumbBarSlot.SPEAK -> Spacer(Modifier.width(speakDiameter + 2.dp))
                                    CaptureThumbBarSlot.RECORD_NEW -> recordNew?.invoke()
                                    CaptureThumbBarSlot.PINS -> Row(verticalAlignment = Alignment.CenterVertically) { pins() }
                                    CaptureThumbBarSlot.MORE -> more()
                                }
                            }
                        }
                    }
                }
                Box(Modifier.align(if (railIsLeft) AbsoluteAlignment.CenterLeft else AbsoluteAlignment.CenterRight)) {
                    CompositionLocalProvider(LocalLayoutDirection provides direction) { speak() }
                }
            }
        }
    }
}

/** While typing, "•••" closes when the keyboard comes back (the panel stands in for it). */
@Composable
internal fun ThumbQuickActionsKeyboardEffect(imeVisible: Boolean, close: () -> Unit) {
    LaunchedEffect(imeVisible) { if (imeVisible) close() }
}

// endregion

// region Rail contents

/**
 * Thumb layout: the screen is the note, so the file name and "Saved" go (iOS #403). The
 * path line comes back when it says something the screen doesn't: a save that is stuck
 * (Not saved, On this phone only), or an entry appended to a note the editor doesn't show.
 */
internal fun thumbShowsPathLine(status: LiveNoteStatus, isAppending: Boolean): Boolean =
    isAppending || when (status) {
        LiveNoteStatus.BLANK, LiveNoteStatus.SAVING, LiveNoteStatus.SAVED -> false
        LiveNoteStatus.CONFLICT, LiveNoteStatus.OFFLINE -> true
    }

/** What the thumb bar needs from the screen: the hand and the caption settings. */
internal data class CaptureThumbBar(val railIsLeft: Boolean, val labels: CaptureButtonLabelSettings)

/** Whether a customizable rail button shows now (iOS QuickCaptureView rail actions). */
internal fun thumbRailButtonVisible(
    button: CaptureThumbRailButton,
    typing: Boolean,
    recording: Boolean,
    hasActivity: Boolean,
    hasFiles: Boolean,
): Boolean = when (button) {
    CaptureThumbRailButton.FORMAT -> !recording
    // Settings, Activity and Files only at rest: the keyboard and a recording keep the rail short.
    CaptureThumbRailButton.SETTINGS -> !typing && !recording
    CaptureThumbRailButton.ACTIVITY -> !typing && !recording && hasActivity
    CaptureThumbRailButton.FILES -> !typing && !recording && hasFiles
    CaptureThumbRailButton.ATTACH -> true
}

/**
 * The thumb rail with its buttons: the customizable ones in the stored order, then New
 * note; the routes; and Hide keyboard at the foot while typing.
 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
internal fun CaptureThumbRailContent(
    routes: List<CaptureRoutePill>,
    selectedID: String?,
    routesEnabled: Boolean,
    selectRoute: (String) -> Unit,
    labels: CaptureButtonLabelSettings,
    isRecording: Boolean,
    openSettings: () -> Unit,
    openActivity: (() -> Unit)?,
    activityBadge: Int,
    openFiles: (() -> Unit)?,
    attach: () -> Unit,
    attachEnabled: Boolean,
    newNote: () -> Unit,
    canStartNewNote: Boolean,
    hideKeyboard: () -> Unit,
    modifier: Modifier = Modifier,
    isLeft: Boolean = false,
) {
    val context = LocalContext.current
    val c = Signal.colors
    val typing = WindowInsets.isImeVisible && !isRecording
    val layout = CaptureThumbRailButtons.layout()
    // Back with the keyboard open closes the keyboard only (some keyboards leave Back to the app).
    androidx.activity.compose.BackHandler(enabled = typing, onBack = hideKeyboard)
    @Composable
    fun caption(label: CaptureButtonLabel): String? = if (labels.showsCaption(label, typing)) label.localizedTitle() else null
    CaptureThumbRail(
        routes = routes,
        selectedID = selectedID,
        routesEnabled = routesEnabled,
        showsRouteName = labels.showsCaption(CaptureButtonLabel.ROUTE, typing),
        select = selectRoute,
        modifier = modifier,
        testTag = if (isLeft) "capture-thumb-rail-left" else "capture-thumb-rail",
        cornerControl = if (typing) {
            {
                ThumbOrbButton(
                    description = voxString("Hide keyboard"),
                    testTag = "capture-hide-keyboard",
                    icon = Icons.Outlined.KeyboardHide,
                    onClick = hideKeyboard,
                )
            }
        } else null,
    ) {
        layout.shown.filter {
            thumbRailButtonVisible(it, typing, isRecording, hasActivity = openActivity != null, hasFiles = openFiles != null)
        }.forEach { button ->
            ThumbRailCustomizableButton(button, layout) { onLongClick, longClickLabel ->
                val itemCaption = caption(button.label)
                when (button) {
                    CaptureThumbRailButton.FORMAT -> {
                        val raw = MarkdownEditorMode.showsRaw()
                        ThumbOrbButton(
                            description = voxString(if (raw) "Show formatted Markdown" else "Show raw Markdown"),
                            state = voxString(if (raw) "Raw" else "Formatted"),
                            testTag = "markdown-mode-toggle",
                            glyph = "Aa",
                            filled = if (raw) c.accent else null,
                            onClick = { MarkdownEditorMode.set(context, !raw) },
                            caption = itemCaption,
                            onLongClick = onLongClick,
                            longClickLabel = longClickLabel,
                        )
                    }
                    CaptureThumbRailButton.SETTINGS -> ThumbOrbButton(
                        description = voxString("Settings"),
                        testTag = "capture-settings",
                        icon = Icons.Outlined.Settings,
                        onClick = openSettings,
                        caption = itemCaption,
                        onLongClick = onLongClick,
                        longClickLabel = longClickLabel,
                    )
                    CaptureThumbRailButton.ACTIVITY -> {
                        val activityLabel = voxString("Activity")
                        ThumbOrbButton(
                            description = if (activityBadge > 0) voxFormat("%@ · %@", activityLabel, activityBadge.toString()) else activityLabel,
                            testTag = "capture-activity",
                            icon = Icons.Outlined.Schedule,
                            onClick = { openActivity?.invoke() },
                            caption = itemCaption,
                            onLongClick = onLongClick,
                            longClickLabel = longClickLabel,
                            badge = { ThumbActivityBadge(activityBadge) },
                        )
                    }
                    CaptureThumbRailButton.FILES -> ThumbOrbButton(
                        description = voxString("Files"),
                        testTag = "capture-files",
                        icon = Icons.Outlined.Folder,
                        onClick = { openFiles?.invoke() },
                        caption = itemCaption,
                        onLongClick = onLongClick,
                        longClickLabel = longClickLabel,
                    )
                    CaptureThumbRailButton.ATTACH -> ThumbOrbButton(
                        description = voxString("Add media"),
                        testTag = "capture-add-media",
                        icon = Icons.Outlined.Add,
                        onClick = attach,
                        enabled = attachEnabled,
                        caption = itemCaption,
                        onLongClick = onLongClick,
                        longClickLabel = longClickLabel,
                    )
                }
            }
        }
        // New note stays at the foot of the actions, accent-filled; it waits while recording.
        ThumbOrbButton(
            description = voxString("New note"),
            testTag = "live-note-new",
            icon = Icons.Outlined.EditNote,
            filled = c.accent,
            enabled = canStartNewNote && !isRecording,
            onClick = newNote,
            caption = caption(CaptureButtonLabel.NEW_NOTE),
        )
    }
}

// endregion
