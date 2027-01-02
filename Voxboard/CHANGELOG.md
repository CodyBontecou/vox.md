# Changelog

All notable changes to Vox.md for iPhone and iPad. The app shows this file as
its What's New sheet: one line of plain text per change, newest version first.

Format ([Keep a Changelog](https://keepachangelog.com/en/1.1.0/)):

- `## [version]`, then `### Added`, `### Changed`, `### Fixed` (also `### Removed`,
  `### Security`). The date (`## [version] - YYYY-MM-DD`) is optional; add it when the version
  ships if you like.
- No `## [Unreleased]` section: write the next release's notes straight under its version
  heading. The app shows only versions up to the running app's version, so notes for a version
  that hasn't shipped stay hidden. CI (`scripts/check-changelog-versions.py`) requires an entry
  for the current app version: the newest `testflight/<version>-*` or `v<version>` tag, or the
  version of the release-train build being made.
- Optional media, at most one per entry: an indented line directly under the bullet,
  `![alt text](file.mp4 "video aspect=1:1 duration=0:07 collapsed")`. Flags: `image`,
  `gif` or `video` (else taken from the extension), `collapsed` (closed by default),
  `aspect=W:H`, `duration=M:SS`. The file must ship in the app bundle (Voxboard/ folder).
- Translations go in `CHANGELOG.<lang>.md` next to this file (for example `CHANGELOG.de.md`);
  English is the fallback.

## [3.0.10] - 2026-12-30

### Added
- On Android, you can now choose Speech, High or Lossless recording quality, in mono or in stereo on phones that support it, and set a different choice for each Route.
- On Android, you can now share a Route as a link, and preview a Route someone sends you before importing it.
- Describe a Route in your own words and Apple Intelligence sets it up for you to review, with Siri and Shortcuts support.
- On Android phones, Format, Settings, Activity, Files and Attach now sit in a rail beside your thumb, on the left or right.
- On Android, long-press a button in the thumb rail to move it, remove it or bring it back.
- On Android, a badge on the Activity button shows how many items are waiting there.

### Changed
- Vox.md on Wear OS now opens with the app icon on a clean black screen.
- When you import a Route from a link, you now see any text it will add before or after each entry.
- Routes can no longer save into hidden folders, and imported Routes can only write to regular notes, so a shared link can't touch your vault's settings.
- On Android, the bottom bar with Speak and Record now flips to match the hand you use.
- Shared Route links now open straight in Vox.md on Android.

### Fixed
- On iPhone, the "This file was moved or deleted" banner no longer covers the Settings and raw Markdown buttons in the thumb-rail layout.
- On Android, the Attachments folder hint now correctly says that leaving it empty saves files in your vault's top-level folder.
- Image descriptions that end in a backslash no longer break the image embed in your note.
- On Android, images whose descriptions contain square brackets or backslashes are now recognized in the live preview.
- On Android, words you dictate with the keyboard's Type here option no longer slip into your Capture draft when they can't be inserted right away.

## [3.0.9] - 2026-12-25

### Added
- On iPhone, map links and places saved in a note's properties now appear as maps right in the note.
- On iPhone, PDFs and documents embedded in a note now show as file cards you can tap to preview.
- On iPhone, tap an image in a note to open it full screen.
- On Android, the voice keyboard can now send your dictation straight to a Route instead of typing it into the field.
- On Android, a new Delete last phrase key on the voice keyboard removes text back to the previous sentence.
- On Android, you can now switch transcription models right from the voice keyboard.
- On Android, Custom Vocabulary lets you teach Vox.md the right spelling of names and words that transcription gets wrong.
- On Android, you can now choose the page size and image quality of document scans, and turn text recognition on or off.
- Subscribers can now switch to Lifetime, or Family Lifetime on a Family plan, right from Settings on iPhone and Mac.
- If you have Lifetime on iPhone, iPad or Mac and a subscription is still renewing, Vox.md now lets you know and helps you cancel it.
- New installs on Android now start with 3 free notes, photos and files included, before you choose a plan.

### Changed
- The "Destination Not Configured" banner is now easier to read at the largest text sizes.
- On iPhone, Vox.md now double-checks that a Route you just imported is selected when the import screen closes.
- If a watch recording keeps failing to transcribe, Vox.md now stops retrying and keeps the audio so you can try again or delete it.
- Route tiles now show the emoji you picked for a Route instead of its first letter.
- Settings on iPhone now shows the date your subscription ends when auto-renew is off.
- After you restore your purchases on iPhone or iPad, the plans page now clearly shows that Vox.md is unlocked.

### Fixed
- Switching Routes no longer risks losing words that haven't been saved yet: your note stays open and Vox.md lets you know.
- Image captions that are just a number, like 300, now show up as captions in Obsidian instead of resizing the image.
- Images with a square bracket in their caption are now recognized properly in your notes.
- Vault setup now keeps showing your folder's details when its saved link is out of date but the folder still opens.
- On iPhone, the Hide Keyboard button now stays in view while you scroll through your Routes.
- Fixed a problem where the iPhone app could crash on every launch while transcribing an hours-long Apple Watch recording.
- Route tiles on Apple Watch now show the emoji you picked instead of just the first letter.

## [3.0.8] - 2026-12-23

### Added
- You can now choose how long Autosave waits before it saves a new note: 5, 10 or 30 seconds, or Automatic. Find it in Settings, under Autosave.
- With a delay chosen, the Save button counts down the seconds, and you can tap it to save right away.
- New to Vox.md? Your first 3 notes on iPhone and iPad are free, before you pick a plan.

### Changed
- Leaving the app now saves a new note right away. Routes that add your location save it when you come back.
- The app's text reads more naturally in all 22 translated languages.

### Fixed
- If the app closed at the wrong moment during a first save, opening it again could add the whole note to itself. That no longer happens.

## [3.0.7] - 2026-12-18

### Added
- The document scanner has new settings for page size, image quality and whether scanned text is recognized.
- On Apple Watch and Mac, Vox.md now tells you when Apple Intelligence skipped a recording, failed or ran out of time, and why.
- Audio clips in your notes now appear as a player in the formatted view, with play/pause, a scrubber and elapsed time.
- You can now turn Apple Intelligence titles, tags and categories on or off for each route, and they're off by default for routes that add to an existing note.

### Changed
- Spatial Audio recordings saved as audio-only files now get the same in-note player.
- The in-note player replaces the separate Play button in the capture bar, so there's one place to listen.
- Apple Intelligence no longer makes up titles or tags for very short captures, so a quick note stays exactly as you said it.

### Fixed
- On Android, buying Lifetime while subscribed now warns you first, then shows a button that takes you to Google Play to cancel the subscription.
- Adding entries to the top of a note in Clean Prose mode no longer puts an extra blank line after each one.

## [3.0.6] - 2026-12-11

### Added
- Your Routes now sync between your iPhone, iPad and Mac.
- You can now open shared Route links on your Mac to import a Route.

### Changed
- The row of quick actions now fits your screen from the moment it opens and scrolls smoothly when it doesn't all fit.
- Apple Intelligence now tags and sorts your notes more consistently, whichever way it runs on your device.

### Fixed
- Fixed a problem where parts of the screen could go missing and buttons stopped responding to taps.
- Removed the duplicate pins that showed up next to the ••• menu button.
- Apple Intelligence no longer adds unrelated example tags, like "app-dev", to your notes.
- On the Capture screen, the selected Route no longer slips behind the Speak button, even after the keyboard or recording controls appear.

## [3.0.5]

### Added

- Add generated title, tags & category: a per-route switch under Apple Intelligence. Turn it off to keep the cleanup but write only the route's own fields.
- Spatial Audio: record High and Lossless audio in Spatial Audio with the iPhone's built-in microphones.
- Record High and Lossless audio through high-quality AirPods, with an optional Natural sound mode for Mono recordings.
- Turn off Transcribe Recordings on a route to save the audio only, without a transcript.
- Record into a new note with one tap from the Speak button.
- The app icon has dark and tinted versions for your Home Screen.

### Changed

- The route rail beside the record controls replaces the route pills in the top bar.
- Stereo and Spatial Audio record from the iPhone's microphones even when AirPods are connected.
- Apple Intelligence no longer adds a generated title, tags and category on routes that append or prepend to an existing note. Routes that create a new note keep them. Turn "Add generated title, tags & category" on or off per route.

### Fixed

- Recordings made from the note screen now use the route's Audio Filename Template.
- A new Spatial Audio take shows its audio player as soon as the file is ready.

## [3.0.4] - 2026-11-21

### Added

- Record in stereo: turn on Stereo in Settings › Recording Quality to record High and Lossless audio in stereo with the iPhone's built-in microphones.

### Changed

- The Lock Screen record control always starts a new recording. A recording already in progress is saved first.
- The route label shows the exact file name a new note will get, including any -2 or -3 suffix.

### Fixed

- Translation fixes for journal capture, text extraction and Recording Quality settings.

## [3.0] - 2026-11-14

### Added

- Live Notes: captures autosave straight into the file in your vault. Browse it in the new Files tree and follow recent changes in Activity.
- Record in place: your words appear at the cursor as you speak, with a compact recording dock.
- Switch routes from the pills in the top bar.

### Changed

- Refined Signal design, plus translation, accessibility and reliability fixes.

## [2.13] - 2026-10-29

### Changed

- A quick-capture maintenance update: refreshed app information for your voice and Markdown capture workflows.

## [2.10] - 2026-10-05

### Added

- One Record Audio action: choose a Capture Preset and Start, Stop, or Start or Stop in Shortcuts. Existing Record and Toggle Recording shortcut identities and control types are retained.
- Configure each recording control: recording controls offer their own Action and Open App choices, so you can configure each control independently.

### Changed

- Choose whether Vox.md opens: Shortcuts uses its native Open When Run switch instead of a second app-opening option. Background recording requires iOS 26 or later and Live Activities; older iOS versions open Vox.md.

## [2.8] - 2026-09-06

### Added

- Undo a sent capture: the “Sent” toast now offers Undo for five seconds, bringing your capture back as an editable draft. Recording and Send controls sit at opposite ends of the capture bar, and an optional “Confirm Preset Sends” setting (off by default) guards immediate sends.
- Continuous dictation: turn on “Save Segment & Keep Listening” and Vox.md commits each finished thought as its own segment, then keeps the microphone open for the next one. Recording continues until you stop it.

### Changed

- Your recording result now sticks: choose “Add to Draft” or “Send Immediately” once and Vox.md remembers it. “Add to Draft” is the new default, so recordings land in your Capture draft until you decide otherwise.
- Shortcuts respect your recording setting: voice captures started from Shortcuts and automations follow the recording result you configured instead of always adding to your draft. A small indicator next to the mic shows what stopping will do.

## [2.7] - 2026-09-04

### Changed

- Precise control over Apple Intelligence: it starts turned off for new presets. Existing presets keep their current behavior, while “Apply To” lets you choose voice transcriptions, typed text, or both.

### Fixed

- Apple Intelligence no longer leaves stray quotation marks or braces around processed notes.

## [2.6] - 2026-09-03

### Added

- Pause and resume recordings: iPhone and Mac recordings can be paused and resumed as one note, with paused audio and time excluded, just like on Apple Watch.

## [2.2] - 2026-08-18

### Added

- Meeting capture with separate stems: on Mac, record meetings with system audio and your microphone kept as distinct stems.
- Choose the app language: pick Vox.md's language in Settings on iPhone and iPad without changing your whole device language.
- The `{location}` template token: entry templates can place capture location precisely where you want it in your Markdown, alongside existing time tokens.

### Changed

- Models without the copies: on Mac, transcription models already on disk are used where they are, saving significant space.

### Fixed

- Capture that always finishes: text processing and voice enrichment run under strict deadlines, so captures complete instead of stalling, with steadier speaker labels and sharper German throughout.

## [2.1] - 2026-08-12

### Added

- Your recordings, preserved: recordings enter a durable queue before transcription and delivery. Interrupted, failed, or undelivered audio stays available to retry, process, share, or delete, with completed text ready to copy.
- Add location when you choose: each Capture Preset can optionally add exact or city-level location metadata to your Markdown. Vox.md never tracks your location in the background.

### Changed

- Progress you can trust: supported transcriptions show truthful percentages, while model downloads report real phases and byte or file progress, with storage checks and safer installation.
- Use more of Vox.md in your language: core screens, settings, statuses, errors, paywalls, accessibility labels, and built-in Preset and model descriptions have broader coverage across 23 locales.

### Fixed

- Sharper capture details: capture templates use when substantive content began, widgets keep the Preset you chose, and Watch tasks arrive without duplicate transcript wrappers.

## [2.0.6] - 2026-08-01

### Added

- Follow every speaker: Capture Presets can add anonymous, best-effort speaker labels to meeting recordings entirely on your device.

### Fixed

- Safer recording controls: Live Activity actions target the recording you intended, stale activities clean themselves up, and long recordings stop before earlier audio can be overwritten.
- Widgets match your appearance: Quick Capture and Quick Record widgets adapt to light and dark mode so their text and controls stay readable.

## [2.0.5] - 2026-07-31

### Changed

- Clearer lifetime purchase options: the unlock screen explains individual and Family Sharing access more clearly, including upgrade eligibility and trial status.

### Fixed

- Keyboard dictation stays in the keyboard: voice input from the Vox.md keyboard transcribes into your text field without also activating or sending an in-app Capture.
- No duplicate microphone state: keyboard-owned recordings no longer light up the Quick Capture microphone or export a second raw-audio capture.

## [2.0.4] - 2026-07-31

### Added

- Voice Auto-Stop everywhere: use the optional on-device Voice Pause Detection model with the keyboard, Quick Capture, widgets, Live Activities, and Apple Watch. Choose exactly where auto-stop runs in Settings.
- See recordings as they happen: active Quick Capture recordings show elapsed time and a live waveform. Send Immediately recordings can also show live Apple Speech text without adding it to your draft.

### Fixed

- More reliable live transcripts: cancelled or previous recording sessions can no longer replace or clear the text from a newer recording.
- Choose existing notes reliably: Vox.md handles more Files and File Provider path variations when you select an existing Markdown note or template, while keeping destination boundaries protected.

## [2.0.3] - 2026-07-29

### Added

- Pause Watch recordings: pause a recording on Apple Watch when you need a break, then resume in the same voice note without creating separate files.
- Accurate recording time: the Watch timer freezes while paused and continues when you resume, with the paused state also reflected in Watch widgets.

## [2.0.2] - 2026-07-29

### Added

- Private Activity Stats: open Stats from Settings to see lifetime totals for recordings, captures, recorded time, and attachments, all stored on your device.
- See your recent activity: a seven-day activity chart and a breakdown of captures from the app, keyboard, Share Sheet, widgets, Shortcuts, and Apple Watch.

### Changed

- Clearer Watch upgrades: Apple Watch recordings explain when free transcription time has been used and provide a direct path to unlock unlimited transcription.

## [1.9.5] - 2026-06-22

### Added

- Record on Apple Watch: start and stop voice notes directly from Vox.md on Apple Watch without reaching for your iPhone.
  ![The Watch flow: record from your wrist, save locally, then sync back to the iPhone queue when you reconnect](ReleaseNotes/voxboard-watch-notelet-square-mobile.mp4 "video aspect=1:1 duration=0:07")
- Saved Watch queue: Watch recordings stay saved locally and appear in your iPhone queue when your devices reconnect.
- Faster Watch access: add the Vox.md Watch face shortcut for a quick path into recording from supported Apple Watch faces.

### Changed

- Clearer Watch status: the Watch recorder shows bold Ready, Recording, Syncing, Queued, and Sent states so you always know what is happening.

## [1.9.4] - 2026-06-19

### Added

- Record on Apple Watch: capture voice notes from your wrist with the new Vox.md Watch app.
- Watch recordings sync back: recordings are saved on Apple Watch and sent to your iPhone queue when the devices reconnect.
- New Watch Queue on iPhone: Home shows incoming Watch audio with recording time, a Process action, and a discard button before Vox.md transcribes it.
- Watch face shortcut: add the Vox.md recording widget to supported Apple Watch faces for faster access to the Watch recorder.

### Changed

- Clearer recording status: Apple Watch and iPhone share listening, recording, transcribing, Quick Record, and unlock-limit messages so you always know what needs attention.

## [1.9] - 2026-06-05

### Added

- Global recording keybind on Mac: the Mac app can listen for your custom shortcut and use it to start recording from anywhere, then stop and transcribe with the same shortcut.
- Lock Screen controls you can tune: Settings lets you turn the Live Activity/Dynamic Island monitor and Lock Screen Quick Record button on or off, with disabled widgets showing an off state instead of starting a recording.
- Presets for every workflow: create named Capture Presets for journal entries, meeting notes, tasks, or anything custom. Pick one before recording and Vox.md applies its formatting, cleanup, frontmatter, destination, and audio rules.
- Route notes by Preset: each Capture Preset can save notes to its own destination with its own file format, filename template, Obsidian/YAML options, and Markdown template.
- Audio goes where you want it: each Capture Preset controls whether saved audio stays beside the note, moves into an attachments/audio folder, or stays off entirely.

### Changed

- Friendlier Preset icons on Mac: custom Capture Presets on macOS use a searchable icon picker, so you can choose a clear symbol without memorizing SF Symbol names.
- Safer export routing: existing file export settings migrate into your default Capture Preset, and smart folder routing respects explicit Preset destinations.
- Clearer post-processing: the Capture Preset editor explains Keep Original, Clean Prose, Todo Checklist, Meeting Notes, and Custom Instruction modes.
