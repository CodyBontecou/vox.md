# Onboarding Analytics

> **Successor (2026-12-12):** anonymous setup counts, with no install ID and a consent rule matching the website, are specified in [`docs/analytics/app-milestones.md`](analytics/app-milestones.md). They do not use this Worker.
>
> **Retired 2026-11-26.** iOS/iPadOS 3.0+, macOS 3.0.4+ and Android send no analytics. The Worker now runs the retirement responder in `worker/onboarding-analytics` (204 for legacy uploads, nothing stored). The D1 database below is kept, not deleted, by owner decision. Everything after this note describes the retired system and is kept for history.

Vox.md has an app-side, privacy-safe onboarding analytics engine modeled after the Health.md pricing analytics client.

## Production status

Production ingestion is deployed at:

```text
https://voxboard-onboarding-analytics.costream.workers.dev
```

The remote D1 database is `voxboard-onboarding-analytics` (`af59f484-87cd-4f0b-b4ab-c5225125c50d`). `Voxboard/Info.plist` configures `ONBOARDING_ANALYTICS_ENDPOINT_URL` with this endpoint so release builds send events by default.

No ingest token is configured today, matching the Health.md worker setup. If abuse becomes an issue, set a Worker `INGEST_TOKEN` secret and provide `ONBOARDING_ANALYTICS_INGEST_TOKEN` to the app build.

Release builds enable collection through `OnboardingAnalyticsClient.isEnabledByDefault`; debug builds remain opt-in. Events are queued in UserDefaults with stable event IDs and flushed asynchronously. Failures never block app flows.

## Debug/local testing

Debug builds are disabled by default. To exercise queuing locally, set:

```text
ONBOARDING_ANALYTICS_ENABLED=1
ONBOARDING_ANALYTICS_TRANSPORT=offline
```

## Website and App Store privacy notes

The updated privacy policy is deployed at:

```text
https://vox.isolated.tech/privacy.html
```

The fastlane privacy, support, and marketing URLs use the canonical `vox.isolated.tech` domain.

App Privacy was published on 2026-11-26 from `app-store-privacy.json` with the post-retirement declaration (Other Data → App Functionality → Not Linked to You, for ordinary connection metadata at model and quote providers). Before retirement, App Privacy was published with:

- Product Interaction → Analytics → Not Linked to You
- Purchase History → Analytics → Not Linked to You
- User ID (anonymous Vox.md install UUID) → Analytics → Not Linked to You

All entries are first-party analytics only and not used for tracking. Do not mark audio data, transcripts, keystrokes, contacts, location, diagnostics, or user content as collected for this analytics path.

## Privacy contract

Allowed fields are intentionally coarse:

- anonymous install UUID
- event name
- experiment/variant IDs
- app version/build/platform
- coarse onboarding step
- microphone permission status
- model engine and size bucket
- file-export format/mode only
- free-minute and successful-Capture usage buckets
- paywall context
- product ID
- purchase/restore outcome
- coarse error category

Do **not** add audio, recordings, transcript text, dictated text, keystrokes, file/folder paths, custom template text, model file paths, user-entered names, email addresses, raw dates/timestamps, device names, IP addresses, or user-agent storage.
