# Changelog

All notable changes to Vox.md for Android (phone, with the Wear OS app). The app shows
this file as its What's New sheet: one line of plain text per change, newest version first.
Versions are the Android app's own `versionName` values (`app/build.gradle.kts`); the iPhone
app has its own `Voxboard/CHANGELOG.md`.

Format ([Keep a Changelog](https://keepachangelog.com/en/1.1.0/)):

- `## [version]`, then `### Added`, `### Changed`, `### Fixed` (also `### Removed`,
  `### Security`). The date (`## [version] - YYYY-MM-DD`) is optional; add it when the version
  ships if you like.
- No `## [Unreleased]` section: write the next release's notes straight under its version
  heading. The app shows only versions up to the running app's version, so notes for a version
  that hasn't shipped stay hidden. CI (`scripts/check-changelog-versions.py`) requires an entry
  for `versionName`; bump both together.
- Optional media, at most one per entry: an indented line directly under the bullet,
  `![alt text](file.mp4 "video aspect=1:1 duration=0:07 collapsed")`, with the path relative
  to the repository root. Gradle packages only the files this changelog references.
- Translations go in `CHANGELOG.android.<lang>.md` next to this file (for example
  `CHANGELOG.android.de.md`); English is the fallback.
- Entries come from the Google Play release notes
  (`play-console/listing/en-US/release-notes/en-US/default.txt`) of each tagged release
  (`android/v*`).

## [3.0.16] - 2027-01-02

### Added
- On phones, the capture screen now keeps Format, Settings, Activity, Files and Attach in a rail beside your thumb, on the right or left side.
- Touch and hold a button on the capture screen's side rail to remove it, bring it back or change the order.
- Choose which buttons on the capture screen show captions.

### Changed
- The bottom bar with Speak and your pins now flips to match the hand you use.
- The Activity button now shows a badge when items are waiting, with a count when there's more than one.
- Shared Route links now open straight in Vox.md.
- Importing a shared Route is safer: links that try to save into hidden folders in your vault are now refused.

### Fixed
- Words you dictate with the Vox.md keyboard no longer also land in your open capture when they can't be typed into the other app.
- Images whose captions contain square brackets or backslashes are now recognized in the live preview.
- The Attachments folder hint now correctly says that leaving it empty saves files in the top-level folder of your vault.

## [3.0.15] - 2026-12-30

### Changed
- Opening Vox.md on your Wear OS watch now shows the app icon on a clean black launch screen.

## [3.0.14] - 2026-12-29

### Added
- Share a Route as a link right from the Route editor. The link opens in Vox.md on your other devices too.
- Import a Route from a link: preview it first, then pick the folder it should save to.
- Choose your recording quality in Settings: Speech, High or Lossless, with the storage used per minute shown.
- Record in stereo on phones with microphones that support it.
- Give any Route its own recording quality, separate from your usual setting.

## [3.0.13] - 2026-12-28

### Changed
- New installs now start with 3 free notes, with no minute limit on voice notes and no account needed, and show the plans after your first saved note.
- Photos, files and scans you add to a note no longer use up extra free notes.
- Already using Vox.md for free? You keep your 10 captures and 15 minutes.

## [3.0.12] - 2026-12-27

### Added
- Add names and terms to your Custom Vocabulary in Settings, and new transcripts will spell them the way you do.
- Import and export your vocabulary words, so you can back up your list or bring in one you already have.
- Turn off Transcribe Recordings for a Route to keep just the audio, with no transcript.
- Choose a transcription model for each Route, or let it follow your app default.
- Set the page size and image quality of your document scans, and choose whether their text is recognized.

### Changed
- Notes now wait for your scan to finish attaching before they send or save, even if you rotate your phone or leave Capture.

## [3.0.11] - 2026-12-26

### Added
- The Android voice keyboard can now send your dictation to a Route instead of typing it into the field.
- Switch between "Type here" and "Send to Route" on the voice panel, and Vox.md remembers your choice.
- Tap the selected Route again to pick from your pinned Routes right in the keyboard.
- A new Delete last phrase key on the keyboard removes your text back to the previous sentence.
- Settings now has a Keyboard section under Everywhere that shows your pinned Routes.

### Changed
- While a keyboard recording is going to a Route, an open Capture screen shows that a recording is running and doesn't add the words to your note.
- If sending to a Route fails, your recording is kept and the keyboard tells you why.

### Fixed
- If the app closed in the middle of a keyboard recording for a Route, it now finishes the next time you open Vox.md.
- After importing a Route, the composer is now more reliably switched to it.

## [3.0.10] - 2026-12-25

### Changed
- Counts like "1 of 5" now read more naturally in Hindi.

### Fixed
- The "Just added" label now shows in your own language instead of English.

## [3.0.9] - 2026-12-24

### Fixed
- Selecting text next to emoji like 👩🏽‍💻 no longer cuts the emoji in half.

## [3.0.8] - 2026-12-22

### Changed
- Fixed thousands of wrong or nonsensical translations across all 22 app languages, like "Undo", "Due date", "Bold" and "Heading".
- The Unlimited plan name is now translated into every app language instead of staying in English.
- Purchase and paywall messages now read naturally in every language, including the "nothing was charged" message.
- The Google Play page now has a proper title, description and screenshots in all 22 app languages.
- The Google Play page now shows the latest English description.

## [3.0.7] - 2026-12-20

### Added
- After you buy or restore Lifetime, Vox.md reminds you to cancel your subscription and takes you straight to the page to do it.

### Changed
- If you have a subscription, you now get a heads-up before buying Lifetime so you don't keep paying for both.

### Fixed
- Adding new entries to the top of a note in Clean Prose mode no longer leaves an extra blank line after each one.

## [3.0.6] - 2026-12-19

### Added
- Photo-only captures on Routes that process text are now described on your device, so the image gets a useful description.
- Scroll indicators now appear on your Wear OS watch screens, including the Speak to list, recording and saved recordings.
- Anonymous setup counts help us see where onboarding goes wrong, and you can turn them off in Settings.

### Changed
- The first upgrade screens now offer Lifetime right next to the free trial, so you can pick it without opening the full plans page.

### Fixed
- Captures no longer get stuck on "Saving" or "Queued" after the app is force-stopped or closed unexpectedly.
- Adding to an existing note no longer leaves a stray blank line under its properties, and list items stay together.

## [3.0.5] - 2026-12-17

### Changed
- Text added to the top or bottom of an existing note no longer leaves a stray blank line under your front matter.
- List items you add now sit right next to the rest of your list instead of being split apart by blank lines.
- The Upgrade screen now lets you pick Lifetime right beside the free trial, without paging to all plans.
- Wear OS screens now show a scroll indicator, so you can see where you are in long lists.

### Fixed
- Captures that got stuck on Saving or Queued after the app was force-stopped now finish the next time you open Vox.md.
- The capture screen now updates from Saving to done once your note is in your vault.

## [3.0.4] - 2026-11-21

### Changed

- Vox.md 3.0 is a full redesign. The new Signal look and app icon put capture first.
- Live Notes autosave into a file in your vault, with a Files tree and an Activity timeline.
- Record in place with the compact capture dock, and switch routes from the pills in the top bar.
- Vox.md now runs on Wear OS: tap a preset on your watch and speak.
- Manage your plan from the new Subscription screen in Settings.

### Fixed

- Translation, accessibility and reliability fixes.

## [3.0.3] - 2026-11-19

### Changed

- The watch app is translated into 22 languages.

### Fixed

- Done buttons on the watch now read correctly in every language.

## [3.0.2] - 2026-11-19

### Added

- Vox.md now runs on Wear OS. Tap a preset on your watch and speak, then tap Stop.
- Recordings stay saved on the watch until your phone is in reach, then land in your vault as Markdown notes.

## [3.0.1] - 2026-11-15

### Added

- Select several notes in Files to share or export them together.

### Changed

- The top bar slides away while you scroll a note and returns when you stop.
- Recording into an empty note now shows that Vox.md is listening, then fills in your words.

## [3.0.0] - 2026-11-14

### Added

- Live Notes: captures autosave straight into the file in your vault. Browse it in the new Files tree and follow recent changes in Activity.
- Record in place: your words appear at the cursor as you speak, with a compact recording dock.
- Route pills in the top bar.

### Changed

- The refined Signal design.

### Fixed

- Translation and reliability fixes.

## [1.1.1] - 2026-11-10

### Changed

- Refreshed Signal design with improved capture, settings, and durable recovery.
- Recover interrupted recordings and delivery choices more reliably.

### Fixed

- Accessibility and stability fixes.

## [1.1.0] - 2026-09-17

### Added

- Voice notes can now be sent the moment transcription finishes. Choose Add to Draft or Send Immediately in Capture Bar settings.

### Changed

- New launcher icon derived from the iOS app icon, plus refreshed quick settings tile and shortcut icons.

### Fixed

- Smaller fixes and polish.
