# Reviewing Vox.md

Vox.md captures voice and text on iPhone, iPad, Mac, Apple Watch and Android and writes them into the user's
own Markdown files, so a bad change either leaks what people said or damages notes they keep. It fails when it:

- **Sends captured content off the device.** Transcription and enrichment run locally (Apple Speech, whisper.cpp,
  Parakeet, Foundation Models). No telemetry, cloud transcription or new network call that carries
  voice, transcripts or notes (CONTRIBUTING.md "Code style"). The only analytics are the anonymous setup counts
  (`docs/analytics/app-milestones.md`): fixed names and labels, no identifiers, consent rule, off switch. A new name
  or label, an identifier, or any content in that payload is a concern. The retired analytics stay gone
  (`scripts/tests/test_custom_analytics_removal.py`). Today's network paths are model downloads
  (`ModelDownloadSupport.swift`), user-configured URL delivery (`TranscriptURLDeliverer.swift`), the quote fetch
  (`InspirationQuoteService.swift`), the setup-count upload (`AppMilestones.swift`, Android `AppMilestones.kt`), the map
  tile fetch of the inline map card (`MKMapSnapshotter` in `MarkdownRichBlocks.swift`: Apple Maps tiles for coordinates
  already in the note, nothing else sent) and the share extension fetching a shared link's page; a new one, or content
  sent down an existing one, is a concern.
- **Loosens URL delivery.** It is additive and off by default; tokens and header values live only in the
  Keychain, never in presets, queued requests, receipts or logs; redirects are refused; a missing credential fails
  closed instead of sending anonymously; attachments are never uploaded (`docs/issue-32-url-delivery.md`).
- **Can lose a capture.** Drafts, attachments and pending deliveries are saved locally before export, and a
  failed write retries without loss or duplicates. The retry marker is exactly `<!-- vox-capture:<lowercase-uuid> -->`
  (`CaptureRequestMarker` in `VoxboardCaptureCore/CoordinatedCaptureWriter.swift`, ADR-0004). The Watch deletes
  its audio only after the phone reports delivered or discarded
  (`Voxboard Watch Shared/WatchLocalRecordingQueueStore.swift`). A billing failure never deletes or blocks staged
  content (ADR-0008).
- **Changes the user's Markdown by accident.** Note bytes, paths and frontmatter are the product; the Swift
  planner and editor (`CapturePathPlanner.swift`, `MarkdownDocumentEditor.swift`) are the oracle, and Android must
  produce byte-identical output (ADR-0002). A format change must be intended and come with updated fixtures in
  `Packages/contracts`, mirrored byte for byte (ADR-0013). Processing of typed Markdown stays opt-in, so existing
  presets never rewrite text the user wrote (README).
- **Keeps content where only metadata belongs.** Capture history holds coarse preset, source, destination and
  delivery metadata, never note text, URLs, coordinates, bookmarks, absolute paths or filenames (README); the stats
  ledger has no content; purchase diagnostics hold no Apple Account or transaction identifiers
  (`PurchaseAccess.swift`). Location is off by default per preset, one-shot, never in the background (ADR-0010).
- **Gets access wrong.** Products and access levels are in `PurchaseAccess.swift` and `StoreManager.swift`; the
  StoreKit layout (one subscription group, 7-day trial, lifetime non-consumables) is enforced by
  `scripts/test-project-contracts.sh`. Without access people can still read, search, copy, export and delete their
  history, and lifetime or grandfathered owners keep access (README "Pricing"). Android sells the individual
  lifetime only, and Play Billing never sees capture data (ADR-0024, ADR-0008).
- **Breaks a target nobody built.** `Packages/VoxboardShared` and `Voxboard App Shared` compile into the app,
  keyboard, widgets, share extension, Mac and Watch, but the runner's check only runs `VoxboardTests` on an iOS
  simulator. Keep the App Group (`AppConstants.swift`) and entitlements the contracts expect, and guard APIs newer
  than iOS 17.6, macOS 14 and watchOS 10 with availability checks.
- **Rebuilds the capture view's type.** `QuickCaptureView` helpers return the non-generic `CaptureViewSection`;
  no `some View` chains, call-site `AnyView` patches or generic slots (`docs/capture-view-regression-tests.md`,
  `scripts/test-capture-view-structure.sh`).
- **Ships debug tools.** `Voxboard/DebugTools/` stays under `#if DEBUG`; Release builds compile none of it.
- **Claims device behaviour from a simulator.** Keyboard, microphone, background audio, Live Activities and the
  Action Button need a physical device (CONTRIBUTING.md "Testing notes"). If the change depends on one, the PR
  says what still needs a device check; that is for the owner.

Every concern cites a file and line.

Skip: `build/`, `.derived/`, `node_modules/`, `whisper.xcframework/`, vendored `Voxboard/DebugTools/ScrawlKit/`
(beyond the DEBUG gate), screenshot and image assets (`artifacts/`, `screenshots/`), lockfiles and
`Package.resolved` (unless a dependency changed on purpose), and regenerated contract fixture mirrors (CI checks
them byte for byte).
