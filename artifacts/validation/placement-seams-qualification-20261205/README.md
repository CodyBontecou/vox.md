# Placement seams full model qualification (2026-12-05)

Full Android model gate rerun for the #365 Rust core fix, because it changes the
evaluation-pinned `Packages/vox-core-rust/crates/vox-core/src/lib.rs`.

- Source: `534bfa77`, clean tree (recorded in `model-output/receipt.json`). It sits on
  `91f78489` (#395), which makes `MainActivityInputFocusInstrumentationTest` dismiss the
  What's New sheet; without it the gate fails 135/137 on `main` since #305.
- Producer: `apps/android/scripts/validate-local-intelligence.py`, full phone suite
  (no `--only-*` flags), pinned fixtures by exact SHA-256.
- Device: emulator `vox-parity-checks-api36-20261101` (Pixel 7 profile, API 36,
  arm64-v8a), 4096 MB RAM (MemTotal 4014920 kB, as on 2026-11-14), Gboard stylus
  handwriting disabled (`settings put secure stylus_handwriting_enabled 0`).
- Result: general phone 137/137, local speech 2, named speech model 2, pinned
  instruction model offline 1, real-speech speaker attribution 1. Strict validation
  passed against the retained Apple reports (`strict-validation.log`).

The reports and receipt are copied into `artifacts/validation/local-intelligence-2026-11-01/`,
which `validate-intelligence-evaluations.py` reads. Merge this with a merge commit, not a
squash, so `sourceRevision` stays an ancestor of `main`.
