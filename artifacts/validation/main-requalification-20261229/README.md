# Full model requalification from main (2026-12-29)

Full Android model gate rerun from `main` after #601. That PR's receipt named its branch commit
`48381e072`. The PR was squash-merged, so that commit is not an ancestor of `main` and the receipt
check on `main` fails, as it did after #653 (#654).

- Source: `803c069c2` (`main` after #601), clean tree (recorded in the receipt).
- Producer: `apps/android/scripts/validate-local-intelligence.py`, full phone suite (no `--only-*` flags),
  pinned fixtures by exact SHA-256.
- Device: emulator `vox-parity-checks-api36-20261101` (API 36, arm64-v8a), stylus handwriting disabled.
- Result (first attempt): general phone 190/190, local speech 2, named speech model 2, pinned instruction model
  offline 1, real-speech speaker attribution 1.

The reports and receipt are in `artifacts/validation/local-intelligence-2026-11-01/`.
