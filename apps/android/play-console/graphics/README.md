# Google Play listing graphics

Source of truth: the **Vox.md — Google Play** design canvas
(https://claude.ai/artifact/2N2qLEenCQaPQxvaaY35XG). These PNGs are straight
renders of its artboards; edit the canvas, then re-export rather than editing
the PNGs.

| Play slot              | Files                              | Size      | Canvas artboards          |
| ---------------------- | ---------------------------------- | --------- | ------------------------- |
| Feature graphic        | `feature-graphic-1024x500.png`     | 1024×500  | `FeatureGraphic`          |
| Phone screenshots      | `screenshots/phone/01–07.png`      | 1080×1920 | `Phone01Capture`–`Phone07History` |
| 7-inch tablet          | `screenshots/tablet-7/01–03.png`   | 1920×1200 | `Tab7Capture`, `Tab7History`, `Tab7Dark` |
| 10-inch tablet         | `screenshots/tablet-10/01–03.png`  | 2560×1600 | `Tab10Capture`, `Tab10History`, `Tab10Dark` |
| App icon               | `app-icon-512.png`                 | 512×512   | see below                 |

File names sort in listing order.

Every other Play listing language has its own set under `locales/<locale>/`
(`feature-graphic-1024x500.png` and `screenshots/{phone,tablet-7,tablet-10}/`, same names and sizes).
They are the same artboards with translated copy and translated app screens; the icon is shared with en-US.
`../canvas-render/` holds the translation catalogs and scripts that produce them.

The app icon is the black V-waveform (six white bars in a V with an orange
dot). Its 1024px render is the canonical
`Voxboard/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`; every iOS,
macOS, Watch and Play size is a resize of it, and Gradle derives the Android
launcher set from it. The themed-icon glyph is
`apps/android/branding/launcher-monochrome-1024.png` (the bars and dot in white,
drawn from the same geometry as `res/drawable/ic_vox_waveform.xml`).

## Uploading

GitHub Actions owns uploads; there is no local Play key. Both paths run
`apps/android/scripts/upload-google-play-listing-graphics.sh` as the
`play-publisher` service account (Workload Identity, `google-play` environment):

- **Every Android Release** syncs these files after the bundle upload (the
  `Sync Play listing graphics` job), so committing new graphics before tagging is
  enough.
- **Between releases**, run the **Android Play Listing** workflow from `main`.
  It defaults to a dry run that lists which image sets differ; untick
  `dry_run` to commit.

Both run with `PLAY_LISTING_LOCALE=all`: one edit covers en-US and every
`locales/` folder. The sync compares each set (icon, feature graphic, phone,
7-inch, 10-inch) per language with what Play serves by SHA-256 and order, replaces only the sets that differ, and
commits nothing when everything matches. It refuses to commit while a submission
is in review rather than cancel it; re-run the workflow once review finishes.
