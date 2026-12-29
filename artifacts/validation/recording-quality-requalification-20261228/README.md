# Android model gate for Recording Quality (PR #601, 2026-12-28)

Full Android model gate for the Recording Quality change, which edits `AndroidCaptureRepository.kt`.

- Source: `48381e072` (PR head with `main` merged in), clean tree (recorded in the receipt).
- Producer: `apps/android/scripts/validate-local-intelligence.py`, full phone suite (no `--only-*` flags),
  pinned fixtures by exact SHA-256.
- Device: emulator `vox-parity-checks-api36-20261101` (API 36, arm64-v8a), 4096 MB RAM, stylus handwriting disabled.
- Result (second attempt): general phone 190/190, local speech 2, named speech model 2, pinned instruction model
  offline 1 (6 of 6 cases), real-speech speaker attribution 1 (error 0).

## First attempt failed

The first run from the same commit stopped in the general phone phase with 188 of 190 passed. It wrote no receipt and
the model phases did not run. The failures:

- `EntryPointUiInstrumentationTest.mainAppQuickCaptureWritesTheFirstWordsAfterIdle`: 3 s wait timed out.
- `VoiceLifecycleInstrumentationTest.foregroundRecordingPausesResumesStopsAndPreservesAudioAfterTranscriptionFailure`:
  no finished audio chunk when paused after 500 ms.

The host's load average was about 360 on 12 cores shortly after that run. Alone, the first passed 3 of 3 and the second
6 of 6 from cleared app data. The full suite was rerun once, started at a load of 21, with no source, test or threshold
changes, and passed. Host load is the probable cause, not a proven one.

The reports and receipt are in `artifacts/validation/local-intelligence-2026-11-01/`. A squash merge gives this change a
new commit, so the gate has to be rerun from `main` afterwards (as in #654).
