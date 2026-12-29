# Per-route transcription and recording quality (#163, #170)

Each route has two voice settings in its editor's **Capture** step
(Voice Processing section):

| Setting | Values | Default | Stored as |
|---|---|---|---|
| Transcribe Recordings | on / off | on | `CapturePreset.transcriptionEnabled`, written only when off |
| Recording Quality | App Default, Speech, High, Lossless | App Default | `CapturePreset.recordingQuality` (raw value), written only when set |

Both fields are left out of the encoded route at their defaults, so routes from
before the update decode unchanged and keep byte-identical payloads (route
store, Watch route snapshots, queued jobs). An unknown quality value from a
newer app decodes as App Default instead of failing the route.

## Transcribe Recordings off (audio only)

Applies to iPhone recordings made for the route, from the main record screen
(Speak, Record new, Live Activity, widgets, Shortcuts, Action button) and to
drafts that keep their audio, plus imports and Apple Watch recordings.

- No speech-to-text runs and no live transcript preview starts; the speech
  recognition permission is never requested for these takes.
- The take is delivered like a recording with no speech: the audio file is
  saved with the route's audio filename template and destination, and the note
  gets only the audio embed (for example `![[attachments/Recording-….m4a]]`)
  plus the route's usual metadata (properties, location if enabled). No
  transcript text or placeholder is written.
- An "Add to Draft" take keeps its audio even when the route's Save Audio is
  Off, since the audio is the only output, unless the per-take Audio switch
  says otherwise.
- Keyboard dictation always transcribes: its output is text.
- The setting is read when a recording starts, so changing it affects the next
  recording only and never edits existing notes.

## Recording Quality

Overrides Settings › Recording Quality for the audio the route keeps from
iPhone recordings. App Default follows the app-wide setting.

- Resolved when the recording starts
  (`PersistentRecorder.oneShotRecordingQualityOverride` before listening starts,
  `segmentRecordingQualityOverride` for the take). A one-shot recording opens
  the audio session at the route's quality, so High/Lossless get their 48 kHz
  file, stereo and Natural input like the app-wide setting would.
- With Keyboard Listening already running, a route set to High/Lossless still
  gets its kept file, without the few seconds of pre-roll history; a route set
  to Speech keeps the 16 kHz recording.
- Transcription always uses the 16 kHz stream, so quality changes the saved
  file, not the transcript.
- The storage guard still steps a take down (Lossless → High → Speech) when
  free space is low.
- Apple Watch keeps the app-wide quality (the route editor says so): Watch
  routes sync as summaries, and a per-route Watch quality needs a payload
  change.

## Sync and export

Routes live in the App Group defaults and reach Apple Watch as encoded route
snapshots; both fields travel with the route there. There is no separate route
export or iCloud route sync today.

## Not covered yet

- Android has both settings, but its Lossless is FLAC (Android has no ALAC encoder) and it has no
  Natural sound or Spatial Audio option.
- The public docs page (`website-content/pages/docs/index.html`) doesn't
  describe these settings yet; it is localized through `website-content/locales`.

## Tests

- `CapturePresetTranscriptionEnabledTests`, `CapturePresetRecordingQualityTests`
  (VoxboardShared): defaults, legacy payloads, round trips, resolution.
- `RouteTranscriptionSwitchTests`, `RouteRecordingQualityOverrideTests`
  (VoxboardTests): which takes skip transcription / use the override.
- Argent e2e: `ios-route-transcription-off`, `qa-route-transcription-switch-device`,
  `ios-route-recording-quality` (picker, persistence across restart).
