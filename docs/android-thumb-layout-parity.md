# Android thumb layout parity audit (2026-12-06)

Compares the iPhone capture screen's **thumb layout** (route rail, left- and right-hand
modes) with Android. The iOS side is read from `fix/403-editing-chrome` (PR #407,
which adds the #403 calm-down), because that is the design shipping next.

## Summary

Before this change, Android had only the classic route rail from #160/#179. That rail
is an opt-in column of route tiles above Speak. Everything else in the iPhone thumb
layout was missing.

| Area | iPhone (thumb layout) | Android before | Android after this change |
|---|---|---|---|
| Thumb layout setting | `capture.layout.thumbRail.v1`, **on** by default, phones only | none | `CaptureThumbLayout` (prefs `vox_capture_composer` / `thumb_layout`), on by default, phones only (width < 600dp, not short-height) |
| Hand (rail edge) | Route Rail Off/Left/Right; in thumb mode Off = Right; physical edge (RTL-safe) | Off/Left/Right for the classic rail only | Same preference; `CaptureRouteRailPlacement.thumbSide` maps Off → Right; `AbsoluteAlignment` |
| Header | Only the problem banner; no route pills, Files/Activity/Settings, mode or path line | Route pills, Files/Activity/Settings or Done, crumb + path + Aa | Thumb: header keeps the status-bar inset and banners only |
| Rail column | 52pt wide (+4 edge padding), full height, bottom-anchored, scrolls; actions, divider, routes (route 1 lowest), Hide keyboard at the foot | Routes only, 44dp, overlay above Speak | `CaptureThumbRail`: 52dp + 4dp, bottom-anchored scroll column: actions, divider, routes reversed, Hide keyboard |
| Rail actions | Aa (format), Settings, Activity (badge dot / count), Files, Attach, Play, New note or Send | in header / bottom row | Aa, Settings, Activity (dot / count), Files, Attach, New note or Send. Play: Android has no note-recording playback, so there is nothing to port |
| Rest vs typing vs recording | Settings/Activity/Files only at rest; Aa hidden while recording; Hide keyboard only while typing; New note disabled while recording | n/a | Same rules |
| Route tiles | 30pt circle, 3pt bg ring, selected 2pt text stroke, tone by index, selected name caption | 30dp tile, same ring | Same, plus the selected name caption (Route Name label) |
| Speak | Round, in the rail-side bottom corner, 56 at rest / 48 typing; tap record, hold for details | Full-width 64dp capsule | Thumb: round 56/48dp in the rail-side corner, same tap/long-press |
| Record new | Own ringed disc beside Speak | segment inside the capsule | Thumb: own disc beside Speak (`capture-speak-record-new-note`) |
| Bottom bar at rest | Only Speak + Record new (#403) | quick actions row + Attach/Speak/New | Thumb: Speak + Record new only |
| Bottom bar typing | One strip: Speak in corner, then Record new, pins, "•••" scrolling under it; mirrored for left | grey band of pins + "•••" + Hide keyboard above Attach/Speak/New | Thumb: same strip, mirrored by hand |
| Recording dock, left hand | Controls reversed so Stop sits in Speak's corner | Stop always right | `CaptureLiveRecordingDock(stopOnLeft = true)` reverses the row |
| Control backdrop | None in thumb (#403) | `c.bg` band | Thumb: no band and no divider |
| Rail customization | Hold a rail button: Move up / Move down / Remove from rail; Settings movable but not removable; restore in Settings | none | `CaptureThumbRailLayout` (same CSV format: `settings,-activity,files`), long-press `DropdownMenu`, Removed Rail Buttons in Settings |
| Captions | Master toggle + per-label toggles (Format, Settings, Activity, Files, Attach, Play, New note, Send, Route Name, Record new, Speak); hidden while typing; rail actions need Route Name too (#239) | none | `CaptureButtonLabels`: same keys; hidden while typing. Route Name hides only the route name, not the action captions (see below); drawn in the thumb layout |
| Path line (thumb) | Gone; back above the bar for a stuck save (conflict, offline…), Save now, or "Appending to <note>" (`thumbShowsPathLine`) | always in the header | `thumbShowsPathLine`: the crumb returns above the bar for Not saved / On this phone only, or an append target (`capture-thumb-path-line`) |
| Strip controls | Pins and "•••" drawn ringed like the rail (`usesRingedControls`); "•••" dark while open | n/a | `LocalCaptureBarRinged` makes `CaptureBarChip` and "•••" ringed discs in the strip only (the "•••" panel keeps its tiles) |
| Selected route in a long rail | Scrolls into view on appear and on change | n/a | `BringIntoViewRequester` on the selected tile |
| Recording with the keyboard up | Dock's Hide keyboard button, on Stop's side | none (only system Back) | `CaptureLiveRecordingDock(hideKeyboard)`, `capture-recording-hide-keyboard`, leading when Stop is left |
| Settings | Capture Bar: Button Labels, Removed Rail Buttons, Layout (Thumb Layout), Route Rail with mode-dependent footer | Route Rail only | All four groups |

## Deliberate differences

- **Play/Pause note recording**: iOS plays a note's recording from the rail. Android
  has no such player, so the button and its caption toggle are left out.
- **Keyboard listening indicator** (iOS custom keyboard): not applicable on Android.
- **Note under the controls**: on iOS the note scrolls beneath the clear controls. On
  Android the Scaffold still reserves the bar's height. The bar has no fill and the
  editor shares its colour, so the two look the same, but text stops above Speak instead
  of passing under it.
- **The DEBUG rail layout probe** (`capture_thumb_rail_layout_check`) is not ported.
  Unit tests and instrumentation tests cover the rail instead.
- **Route Name label is independent**: on iOS, turning off Route Name also hides the
  rail action captions (a #239 side effect). Android hides only the selected route's
  name, so each caption toggle does what its label says.
- **Offline queue Save**: iOS swaps Send for an outlined Save by Speak when the vault is
  unreachable. Android keeps an unreachable note on the phone ("On this phone only") and
  has no queued Save in either layout, so there is nothing to move.
- **No "Save now" button**: Android has no explicit save for a new note (iOS #303/#308),
  so the thumb path line has no Save case.
- **Recording dock Restart**: iOS's dock has Restart; Android's never had it. This is a dock
  gap, not a thumb layout one, and is left out here.
- **Classic (thumb off) captions**: iOS also captions the classic bar (#199). Android
  draws captions only in the thumb layout for now.

## Second pass (2026-12-06)

A second pass read every `usesThumbLayout` branch in iOS `QuickCaptureView`,
`CaptureEditorToolbar` and `CaptureLiveRecordingDock` on main (#407 merged, including
728bd30ae). Android already had: the waiting line ("captures waiting"), the "Transcribing"
Speak caption, the released-note toast in the composer column, the strip order
([•••][pins][Record new] with Speak in the corner, mirrored for the left hand), and the
"•••" panel in place of the keyboard while typing. This pass added the path line rule, the
ringed strip controls (and moved the orb's hairline to the outer ring, as iOS draws it), the
scroll to the selected route, and the dock's Hide keyboard button.

## Tests

- JVM: `CaptureThumbLayoutTest` covers the default, Off → Right, the rail layout CSV
  round trip and moves, Settings non-removable, label rules, bottom-bar slot order, and the
  path line rule.
- Instrumentation: `CaptureThumbLayoutInstrumentationTest` covers the rail contents at
  rest and while typing, left/right placement, long-press remove, the dock mirroring,
  the dock's Hide keyboard on Stop's side, and the classic layout when thumb is off.
- Argent e2e: `.argent/e2e/android-thumb-rail.yaml`.
