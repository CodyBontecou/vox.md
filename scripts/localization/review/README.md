# Reviewing the app translations

In December 2026 every translation in the 22 app languages was reviewed and rewritten where it was wrong: the
shared iOS/Mac/Watch catalog, the Android catalogs, Wear OS strings, plurals and permission text (3,823 strings
per language). The old text was raw M2M100 output ("Due date" as "two dates", "Template" as "temple"). Each
language was reviewed in full by an LLM reviewer working from a terminology sheet, the owner-approved Play
listing and screenshot copy, and the source file where each string appears. No native speaker has approved it
yet, so `reviewStatus` stays `requires-human-review`.

The terminology sheets are in `docs/localization-terms/<lang>.md`; follow them when translating new strings.

To run another review, copy this folder outside the repo and work there:

1. `python3 build_packets.py <repo>` writes `packets/<lang>/chunk-NN.json` (every string with its English, the
   current translation and where it is used) and `index.json`.
2. A reviewer follows `BRIEF.md` and writes changed strings only to `fixes/<lang>/chunk-NN.json`;
   `python3 check.py <lang>` validates placeholders, plural categories, Markdown and protected names.
3. `python3 apply.py <repo>` writes the fixes into the catalogs in their existing JSON layout. Then run
   `python3 scripts/localization/audit_runtime_catalogs.py --json --output audit.json`; `fixtokens.py audit.json`
   repairs the common protected-token mismatches in the fix files (re-apply after it). Finish with
   `fix_visible_catalog_terms.py`, `apps/android/scripts/generate-runtime-localizations.py` and the tests listed
   in `apps/android/localization/README.md`.
