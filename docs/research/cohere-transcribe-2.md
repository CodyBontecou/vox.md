# Cohere Transcribe 2 as a Vox.md transcription engine

Issue: #428. Date: 2026-12-08. Status: **Don't adopt now; revisit Nano when an on-device runtime exists.**

## What it is

Cohere announced Transcribe 2 (~2B parameters) and Transcribe 2 Nano (~450M) on 2026-12-07.
Sources: [Cohere changelog](https://docs.cohere.com/changelog/transcribe-2), [TechCrunch](https://techcrunch.com/2026/12/07/cohere-updates-its-open-source-transcription-model-launches-a-nano-version/).

- **Weights:** open, Apache 2.0, on Hugging Face (`CohereLabs/cohere-transcribe-2.0`). Runs with Transformers and vLLM. Cohere publishes no Core ML, MLX or llama.cpp-style build.
- **Hosted:** Cohere API (`cohere-transcribe-2.0`, `-nano`) has a free, rate-limited tier for experimentation. The changelog states no paid per-minute price, no rate-limit numbers and no file-size or duration limits. OpenRouter pay-as-you-go pricing is "coming soon". Dedicated Model Vault needs one H100 per replica.
- **Languages (14):** en, fr, de, it, es, pt, el, nl, pl, zh, ja, ko, vi, ar.
- **Features:** word-level timestamps, automatic language detection, verbatim and clean modes. The changelog doesn't mention streaming or partial results.
- **Quality (vendor-reported, not independently verified):** average WER 4.97% for Transcribe 2, 5.77% for Nano, 6.72% for the previous Cohere model. Cohere reports 4.39% English on the Open ASR Leaderboard.

## Comparison with the current engines

| | Apple Speech (default, iOS 26+) | Whisper (whisper.cpp) | Parakeet v2/v3 (Core ML) | Cohere Transcribe 2 (hosted) | Cohere Transcribe 2 Nano (open weights) |
|---|---|---|---|---|---|
| Runs where | on device | on device | on device | Cohere servers | no iOS runtime today |
| Offline | yes | yes | yes | no | not yet |
| Audio leaves device | no | no | no | **yes** | no, once an on-device build exists |
| Streaming/partials | yes (volatile + final) | no | no | not documented | n/a |
| Languages | system locales | ~99 | 25 (v3), en (v2) | 14 | 14 |
| Cost to Vox.md | none | none | none | unpriced, needs key | none |
| Needs backend | no | no | no | **yes, key-holding proxy** | no |

## Measured numbers

None. I had no Cohere API key, and the job sandbox has no access to the Mac-side model runtimes for a fair side-by-side. I'm not going to invent latency or WER figures. The only numbers here are Cohere's own claims above, including ">8,700x real time" (Transcribe 2) on their server hardware. That is not time-to-text over a phone network. The 30 s and 5 min latency check should be run once a key and a public test set are available (for example LibriSpeech or Common Voice clips, never personal recordings).

## Fit with Vox.md

Vox.md's positioning is that audio never leaves the device (README: "Speech recognition runs locally… Audio, capture drafts, and templates stay on the device"; `app-store-privacy.json`). The hosted API would break that for any user who picked it. It would also need:

- a key-holding proxy. The repo has Cloudflare workers in `worker/`, but none handles audio. This is a new backend with upload limits, abuse and rate protection, and auth tied to entitlement.
- a paid account, with pricing not yet published.
- App Store privacy label and README/website changes.
- network failure handling in the recording job queue, which today assumes local transcription.
- the keyboard extension has tight memory and runtime limits, and uploads from it are a separate problem.

## Viability against the issue's criteria

- Quality: plausibly as good as or better than Whisper/Parakeet on English, but unverified here. Only 14 languages, fewer than Whisper. No streaming, so worse than Apple Speech for live preview.
- Cost and key: **fails.** Unpriced, and it needs a new backend and paid account.
- Privacy/offline: **fails** for the hosted path.
- Size: the Swift side is small (a `TranscriptionBackend` implementation, an upload client, a settings row, roughly 300 lines). The proxy, entitlement and privacy work make the whole thing bigger than "a few hundred lines, no new backend".

## Recommendation

**Don't adopt the hosted API. No code was added.**

Nano under Apache 2.0 is the interesting part. If someone ships a Core ML or MLX conversion (or we convert it ourselves), it could become an optional downloadable engine next to Parakeet. It would keep the privacy story and need no backend. Revisit when:

1. a Core ML/MLX build of Nano exists and runs in real time on an A17-class iPhone within the keyboard-extension and app memory limits, and
2. a public-clip side-by-side (WER on dictation-style audio, punctuation, 30 s and 5 min latency) beats Parakeet v3 on a case that matters, such as Arabic, Korean, Vietnamese or noisy audio.

If Cohere later publishes pricing and the team wants a hosted opt-in anyway, the plan is:

1. Add a Worker (`worker/transcribe-proxy`) that holds the key, verifies a StoreKit entitlement, caps upload size and rate, and forwards to Cohere. It never logs audio.
2. Add a `cohere-transcribe` ID beside `TranscriptionBackendID.appleSpeech`, plus a backend that uploads the finished recording and returns `SystemTranscriptionOutput` with word segments.
3. Add a Settings row with explicit "audio is uploaded" wording. Keep Automatic as the default. Update the privacy label.
4. Add tests with a stubbed `URLProtocol` for the success, offline and 429 paths, and an Argent e2e of selecting the engine.
