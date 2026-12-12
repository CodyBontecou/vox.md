# App milestones (anonymous setup counts)

Owner decision, 2026-12-12: the Vox.md iPhone/iPad app and the Mac app send **anonymous milestone counts** so we can
see where new users leave onboarding, the paywall and their first capture. Every app of ours sends the same kind of
counts (Health.md's contract is the reference).

This does not bring back the retired onboarding analytics ([`docs/onboarding-analytics.md`](../onboarding-analytics.md)):
no install ID, no event stream, no timestamps, no attribution. `RetiredAnalyticsCleanup` still runs at launch and
removes the old identifiers and queue. The old `worker/onboarding-analytics` Worker is untouched (old app versions
still post to it). The server side is the shared first-party Worker
([isolated-analytics](https://github.com/CodyBontecou/isolated-analytics), "App milestones"), mounted on
`vox.isolated.tech`.

## What is sent

```http
POST https://vox.isolated.tech/_i/v1/app-events
Content-Type: application/json

{ "consent": "default", "platform": "ios", "version": "3.2.1",
  "events": [{ "name": "onboarding_step", "label": "welcome" }, { "name": "paywall_view", "label": "onboarding" }] }
```

- `consent`: `default` (opt-out region, the person hasn't turned it off) or `explicit` (the person chose Allow or
  turned the Settings switch on).
- `platform`: `ios` (iPhone and iPad) or `macos`.
- `version`: the marketing version, `MAJOR.MINOR[.PATCH]` only. A version with any suffix is never sent.
- `events`: 1–20 milestones. A milestone is a `name` and a `label` (`""` when it has none). Body ≤ 4000 bytes.

**Never sent or stored:** audio, transcripts, dictated or typed text, note contents, vault, folder or file names,
Route names, model names, prices, product IDs, account, device, install or advertising identifiers, timestamps,
location, error text. The server stores only a daily count per site, platform, version, country (from Cloudflare),
consent basis, name and label. It does not store the IP address or user agent. Counts are kept 400 days.

## Once per install

Each `name`/`label` pair is sent **at most once per install**. The app keeps the set of pairs it already recorded in
`Application Support/AppMilestones/state.json` inside its own container (not the App Group, not UserDefaults, not
iCloud), excluded from backups and therefore from device transfer. A count means "installs that reached this
milestone". Reinstalling starts a new set. Nothing links two milestones from the same install on the server.

## Milestones

The server drops names and labels it doesn't know. Add a milestone to this table and to the Worker's site allowlist in
the same change, and keep the meaning identical on both platforms.

| name | labels | platforms | when |
|---|---|---|---|
| `onboarding_step` | `welcome`, `setup` | ios, macos | a first-run introduction page appeared (Welcome; Setup on iPhone is the folder and starter-Routes page, on Mac the "Your words. Your own space." page) |
| `setup_done` | `folder`, `no_folder` | ios | Setup ended with Start capturing, with a vault/folder chosen or without one |
| `paywall_view` | `onboarding`, `limit`, `settings`, `other` | ios, macos | the plans appeared, by what opened them: the first-run access gate; a usage, recording or Capture limit; Settings; anything else (keyboard, widget, restore) |
| `paywall_tap` | `weekly`, `yearly`, `lifetime`, `family_weekly`, `family_yearly`, `family_lifetime`, `family_upgrade` | ios, macos | the purchase button was tapped for that plan |
| `purchase_done` | the seven plan labels, `restored` | ios, macos | the App Store granted that plan after a purchase, or Restore Purchases found an active purchase |
| `trial_start` | `""` | ios, macos | the verified purchase started a free trial |
| `onboarding_done` | `""` | ios, macos | the first-run access gate opened (purchase, restore or beta access) while the app was running |
| `first_run_setup` | `finished`, `skipped` | macos | the Mac's first-run setup sheet ended with Write a note, or Not Now |
| `microphone_access` | `granted`, `denied` | ios, macos | the app became active and found the microphone permission answered (the system prompt deactivates the app, so its answer is seen right away); `restricted` counts as `denied` |
| `first_capture` | `""` | ios, macos | the install's first capture was saved by the app (Capture's first receipt) |

Reading the funnel per platform: `onboarding_step:welcome` → `onboarding_step:setup` → (`setup_done`) →
`paywall_view:onboarding` → `paywall_tap:*` → `purchase_done:*` / `trial_start` → `onboarding_done` →
(`first_run_setup` on Mac) → `microphone_access` → `first_capture`.

Labels are fixed enums in `AppMilestoneName.allowedLabels` (`Voxboard App Shared/AppMilestones.swift`); the recorder
refuses any other pair, and `AppMilestoneRecorderTests` checks every name/label against the wire patterns.

## Consent

The rule is the website's (vox.isolated.tech privacy policy):

- The app asks `GET https://vox.isolated.tech/_i/region` → `{ "rule": "opt-in" | "opt-out" }` on its first activation
  and caches a successful answer. A failed lookup counts as **opt-in** and is asked again on the next launch.
- **Opt-out regions:** on by default. The Welcome page shows one line under Get started: "Anonymous setup counts help
  improve Vox.md. Turn off in Settings."
- **Opt-in regions** (EEA, UK, Switzerland, unknown): nothing is recorded or sent until the person taps **Allow** in
  the Welcome row "Share anonymous setup counts to help improve Vox.md?" (No thanks / Allow) or turns the Settings
  switch on. No thanks, or ignoring the row, keeps it off. Allow counts the Welcome page it was tapped on.
- **Settings › Privacy › Share anonymous setup counts** (iPhone/iPad), **Settings › General › Privacy** (Mac): one
  switch, subtitle "Counts which setup steps are reached. No personal data or identifiers." Turning it off deletes the
  unsent queue at once.
- Milestones reached while the region lookup is in flight are held in memory and kept only if the answer is opt-out.

Accessibility ids: `onboarding.analytics.notice`, `onboarding.analytics.prompt`, `onboarding.analytics.decline`,
`onboarding.analytics.allow`, `settings.analytics.share`.

## Where it is off

- The **keyboard extension**, share extension, widgets, Live Activities, Shortcuts/App Intents, the Apple Watch app
  and the Mac agent CLI/MCP server send nothing: the recorder is compiled only into the two app targets
  (`Voxboard App Shared`), and the Mac CLI exits before it is created.
- **Android** sends nothing yet (planned; it needs the same contract in Kotlin).
- **Debug builds** (simulator, e2e, screenshot and localization capture, local runs) never POST: they log the batch
  with `os.Logger` (subsystem `bontecou.Voxboard`, category `AppMilestones`) instead, and they don't look up the
  region, so Welcome shows nothing unless QA passes `-VoxAnalyticsRegion opt-in|opt-out` (that also keeps the state in
  memory, so every launch starts undecided). Read the log with
  `xcrun simctl spawn <udid> log stream --predicate 'category == "AppMilestones"'`.
- **Unit-test processes** (any process with XCTest loaded, including the StoreKit test host) record nothing.

Tests: `VoxboardTests/AppMilestoneRecorderTests.swift` (unit), and the Argent e2e tests
`.argent/e2e/ios-analytics-consent-opt-in.yaml`, `ios-analytics-consent-opt-out.yaml` and
`macos-analytics-consent-settings.yaml` (run with `argent e2e run <name> --platform ios|macos --device <id>`).

## Delivery

Milestones go into a local queue (at most 50 pairs; new ones are dropped past that) and are sent in batches of 20 when
onboarding moves to another step or the paywall opens, when the app goes to the background (Mac: resigns active), and
on the next launch. `204` clears the batch, `400` drops it (it can never succeed), anything else or no response keeps
it for the next trigger. No retry loop, no BGTask.

## Store disclosures

- **App Store privacy label** (`app-store-privacy.json`, both apps): add **Usage Data › Product Interaction**,
  *not linked to the user*, *not used for tracking*, purpose **Analytics**. Keep **Other Data › App Functionality ›
  not linked** (connection metadata at model and quote providers).
- **Privacy manifest** (`Voxboard App Shared/PrivacyInfo.xcprivacy`, copied into both apps):
  `NSPrivacyCollectedDataTypeProductInteraction` (not linked, not tracking, Analytics) and
  `NSPrivacyCollectedDataTypeOtherDataTypes` (not linked, not tracking, App Functionality); `NSPrivacyTracking` false.
- **Google Play Data safety:** unchanged until Android sends counts. Then: **App activity › App interactions**,
  *collected*, *not shared*, *optional*, purpose **Analytics**, encrypted in transit.
- The website privacy policy (all languages) has an "Anonymous setup counts" section matching this page.
