# Full model requalification from main (2026-12-19)

Full Android model gate rerun from `main`, because the #331 receipt pointed at its
branch commit `76ebf19c`. #331 was squash-merged and its branch deleted, so that
commit is not an ancestor of `main`. `repository-contracts` on `main` then failed with
"model suite source revision is not a real commit". The evaluation-pinned
implementation did not change: only the receipt's source identity was wrong.

- Source: `bb9531c2` (`main` after #394), clean tree (recorded in `model-output/receipt.json`).
- Producer: `apps/android/scripts/validate-local-intelligence.py --download-fixtures`, full phone suite
  (no `--only-*` flags), pinned fixtures by exact SHA-256.
- Device: emulator `vox-parity-checks-api36-20261101` (API 36, arm64-v8a), 4096 MB RAM,
  Gboard stylus handwriting disabled (`settings put secure stylus_handwriting_enabled 0`).
- Result: general phone 137/137, local speech 2, named speech model 2, pinned
  instruction model offline 1, real-speech speaker attribution 1. Strict validation
  passed against the retained Apple reports (`strict-validation.log`).

The reports and receipt are copied into `artifacts/validation/local-intelligence-2026-11-01/`.
The repository only allows squash merges now, so a receipt must come from a commit that
is already on `main`. A run from a PR branch is lost when the PR is squashed.
