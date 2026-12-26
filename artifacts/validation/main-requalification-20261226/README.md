# Full model requalification from main (2026-12-26)

Full Android model gate rerun from `main` after #653. That PR's receipt named its branch
commit `dbf30e36a`. The PR was squash-merged, so that commit is not an ancestor of `main`
and the receipt check on `main` failed with "model suite source revision is not an ancestor
of HEAD". The merged files are identical to the PR head `6479f1a29`: only the receipt's
source identity was wrong.

- Source: `81b86824e` (`main` after #653), clean tree (recorded in the receipt).
- Producer: `apps/android/scripts/validate-local-intelligence.py --download-fixtures`, full phone suite
  (no `--only-*` flags), pinned fixtures by exact SHA-256.
- Device: emulator `vox-parity-checks-api36-20261101` (API 36, arm64-v8a), 4096 MB RAM,
  Gboard stylus handwriting disabled (`settings put secure stylus_handwriting_enabled 0`).
- Result (second attempt): general phone 162/162, local speech 2, named speech model 2, pinned
  instruction model offline 1 (6 of 6 cases), real-speech speaker attribution 1 (error 0).

## First attempt failed

The first run from the same commit stopped in the general phone phase with 161 of 162 passed,
so it wrote no receipt and the model phases did not run. The failing test was
`MainActivityInputFocusInstrumentationTest.libraryFingerFocusAndTypingWorkFromTheRealApp`:
the Library search field had focus, but was still empty when the test checked for the typed "qa".
The test class then passed in six of six solo runs. The full suite was rerun once, with no source,
test or threshold changes, and passed.

The test checks for the text right after sending the keys, without waiting for it, which is the
probable cause (not proven). It is not fixed here.

The reports and receipt are in `artifacts/validation/local-intelligence-2026-11-01/`.
