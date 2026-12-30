# Shared local-intelligence evaluation v1

`corpus.json` is the same input and scoring contract for Android and Apple runners.
It tests instruction following beyond the deterministic keyword fallback, required
facts, output size, links and speaker ownership. Passing these six cases is a small
functional gate, not proof of unrestricted instruction or multilingual quality.

Speaker clips are four unmodified utterances from LibriSpeech dev-clean, converted
losslessly from FLAC to mono 16 kHz PCM WAV with FFmpeg. Readers 2277 and 2035 are
alternated to test both separation and returning-speaker attribution. The corpus
records the source-FLAC and committed-WAV SHA-256 and exact duration. Source archive:
https://www.openslr.org/resources/12/dev-clean.tar.gz (LibriSpeech, CC BY 4.0;
https://www.openslr.org/12). Attribution: Vassil Panayotov, Guoguo Chen, Daniel Povey
and Sanjeev Khudanpur, “LibriSpeech: An ASR corpus based on public domain audio
books,” ICASSP 2015; recordings derived from LibriVox volunteers.

The speaker metric is duration-weighted known-turn attribution error after the
best **one-to-one** mapping of anonymous predicted labels to reference speakers.
A collapsed single-speaker output, extra labels, missing turns and invalid durations
are penalized. This is not an overlap/VAD/boundary diarization-error-rate benchmark.
Results must identify runtime/model/source revision and separate real-model runs
from scorer/unit tests. Physical-device, noisy/conversational and overlap benchmarks
remain additional qualification.

## Enrichment corpus

`enrichment-corpus.json` (`vox-enrichment-v1`) scores the enrichment step — title, tags,
category and cleaned text — through the real `TranscriptEnricher`. It is a separate file so
the instruction corpus, whose digest is pinned by the validation receipts, is untouched.
Case `groups` choose the checks: `leakage` (a title or tag copies a prompt/guide example such
as `app-dev` that the source does not contain; counted only as an exact tag or the whole title, so "Budget Meeting Notes" is not leakage), `short` (3–8 word captures; title words absent
from the source are flagged as invented), `category` (expected category, every allowed
category covered) and `fidelity` (URLs, wiki links, code and `Speaker N:` labels must survive). Fidelity is scored on the
model's own cleaned text, captured before `TranscriptEnricher` restores the source when a literal is lost;
if the model's JSON cannot be read (prompt mode), the final guarded text is scored instead.

Run on a Mac or simulator with Apple Intelligence (the test skips otherwise):

    TEST_RUNNER_VOX_ENRICHMENT_EVAL=1 xcodebuild test -scheme Voxboard \
      -only-testing:VoxboardTests/EnrichmentEvaluationRunTests -destination '…'

`native` (the `@Generable` path) and `prompt` (JSON-prompt fallback) reports go to
`.perf/enrichment-eval/{native,prompt}.json` (git-ignored) with per-case title/tags/category
and the aggregate: leakage rate, short-capture invented-title rate, category accuracy,
fidelity pass rate, median and p95 latency. Invented-title and leakage checks are lexical
screens; review the recorded titles for semantic claims they cannot catch.
