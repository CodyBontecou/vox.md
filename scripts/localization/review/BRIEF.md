# Vox.md app translation review: brief for one language

Vox.md is a voice-notes and quick-capture app (iPhone, iPad, Mac, Apple Watch, Android, Wear OS). It records
voice, transcribes it on the device, and saves Markdown notes into a folder the user picks (often an Obsidian
vault). "Capture" is its quick note/task/link capture screen; a "Capture Preset" / "Route" decides where and how a
capture is saved.

Every translation in the app was produced by an offline machine-translation model (M2M100) and many are wrong:
"Due date" became Spanish "Dos fechas" (two dates), Tamil "Bold" became a word meaning "sexual", Thai "Heading"
became "boss", Spanish "History" became "Historia" (a story) instead of "Historial". Your job is to review **every**
string in your language and rewrite those that are wrong, unnatural, inconsistent or clumsy, so the app reads as if
a careful native-speaking UI writer translated it.

## Paths (V = your work folder (a copy of scripts/localization/review))

- Input: `V/packets/<lang>/chunk-01.json` … `chunk-18.json`. Each is a list of items:
  `{id, en, cur, where, note?, reviewed?}`. `en` is the English source, `cur` the current translation, `where`
  the source file that shows it (use it for context: a Settings screen, a recording card, an error, a widget),
  `note` translator context. For plurals `en` and `cur` are `{category: text}` objects.
- Output: `V/fixes/<lang>/chunk-NN.json`, one per chunk, mapping item id → corrected text (or for plurals a full
  `{category: text}` object with exactly the same categories as `cur`). List only items you change. If a chunk
  needs no changes, still write `{}` so it counts as done.
- Your terminology sheet: `V/terms/<lang>.md` (you create and maintain it).
- Validator: `/usr/bin/python3 V/check.py <lang> [chunk-NN]`. Run it after every chunk and fix all ERRORs.
  It also lists which chunks are not done yet.

Write nothing else anywhere: no git, no edits to any repository. The repository is read-only reference material.

## References (read before you start)

- Glossary and protected names: `<repo>/docs/localization-glossary.md`.
- Owner-approved copy in your language (use its terminology and its tone and formality):
  - The Play screenshot catalog that the owner reviewed: the reference catalog file named in your task (items
    with `en` and `t`; mock UI labels such as tabs, buttons, settings rows, presets).
  - The Play store listing: `<repo>/apps/android/play-console/listing/<play-locale>/`.
  - App Store screenshot strings, if your task names one:
    `<repo>/scripts/localization/store-screenshots/strings/<file>.json`.

## Method

1. Read the references. Then write `terms/<lang>.md`: your fixed translation for the core terms (Capture, Quick
   Capture, Capture Preset, Route, Destination, Vault, Folder, Note, Inbox, Recording, Transcription, Transcript,
   Model, Settings, History, Library, Template, Frontmatter, Tag, Clipboard, Keyboard, Share, Widget, Shortcut,
   Unlimited, Subscription, Lifetime, Free trial, Free allowance, Restore purchases, Retry, Cancel, Done, Save,
   Delete, Edit, Bold, Italic, Heading, Link, Due date, …), the formality/register (match the approved copy), the
   button style (imperative vs infinitive per your platform conventions), and capitalization rules.
2. Check `check.py <lang>` for chunks already done (you may be resuming after a context reset: the files on disk
   are the state; reread `terms/<lang>.md` and continue with the first chunk not done).
3. For each chunk in order: read it, judge every item, write its fix file, run `check.py <lang> chunk-NN`, fix
   errors, add any new term decisions to the terms sheet, then move on. Do all 18 chunks.

## What to fix

- Wrong meaning, nonsense, wrong word sense (Bold = typeface weight; Heading = text heading; Share = send to
  another app; Record = verb on buttons, noun in lists; Capture = the app's quick-capture action, not a photo or
  arrest; Route/Preset as defined above; Vault = Obsidian vault).
- Unnatural or literal grammar, wrong gender/case agreement, mixed scripts, untranslated English that should be
  translated, garbage characters, wrong register.
- Inconsistency: the same English term must get the same translation everywhere (use your terms sheet).
- Short UI labels must be short. Don't make a label much longer than necessary.

## Keep exactly

- Placeholders: `%@`, `%lld`, `%1$@`, `%2$lld`, `%d`, `%s`, `%%` … every one, same types; reorder with positional
  forms (`%1$@`) only if the original already used them or grammar requires it.
- Leading/trailing spaces and separators (e.g. `" · %lld items"` starts with a space), line breaks, Markdown
  (`**`, backticks, `[[ ]]`, `[text](url)`), `{{template}}` tokens, URLs, file names, file extensions, YAML keys,
  code, example identifiers and anything inside backticks.
- Protected names, untranslated: Vox.md, Obsidian, Markdown, Whisper, whisper.cpp, Parakeet, Apple Speech, Apple
  Intelligence, Foundation Models, FluidAudio, CoreML, App Store, Apple Watch, iPhone, iPad, iOS, macOS, watchOS,
  Android, Google Play, Wear OS, M4A, WAV, TXT, JSON, YAML, SF Symbols, ZenQuotes.
- Casing of the English where your script has case: ALL-CAPS section labels stay all caps; English Title Case
  labels become your language's normal casing (sentence case in most European languages).
- Items marked `"reviewed": true` were checked by a person earlier: change them only if clearly wrong or
  inconsistent with your terms sheet.
- Correct `cur` values: leave them out of the fix file. Don't rewrite good text for style alone.

## Report (your final message)

- Chunks done and number of items changed per chunk; `check.py <lang>` final line.
- The 15 worst errors you fixed: English → old translation (with an English gloss of what it said) → new.
- Your key term decisions and register.
- Anything you were unsure about (ids), and any English source that is itself unclear.
