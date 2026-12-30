# Apple CI simulator policy

## Where the macOS jobs run (#309)

`ios-tests`, `macos-build`, `watch-build`, `storekit-tests` and
`swift-package-suite` run on our own Macs, the Mac mini and the MacBook. While
the repository belongs to `isolated-tech`, that is the organization's shared
runners, labelled `isolated-mac`. Under a personal account, which can't share
runners, it is this repository's own, labelled `vox-mac`. The `pick-runner` job
decides:

- Runs from forks and Dependabot go to GitHub's hosted `xcode-27` image, so
  outside code never runs on our Macs. `pick-runner` checks the PR's head
  repository and the actor; forks and Dependabot don't receive the token secret
  either.
- Everything else (pushes, same-repository pull requests, schedules, manual
  runs) goes to our Macs while at least one of those runners is online.
- When none is online, hosted `xcode-27` is the last resort. To see the runners
  `pick-runner` needs the `CI_RUNNER_TOKEN` secret (a fine-grained token that can
  read self-hosted runners: the organization's, or the repository's under a
  personal account);
  `VOX_CI_RUNNER_TOKEN` still works as a fallback. With neither, or if listing
  the runners fails, it picks our Macs and the jobs wait for a runner.

All CI jobs on one Mac share that Mac's machine-wide CI job slots, so a job may
wait for another repository's job first.

On our Macs:

- `ios-tests`, `watch-build` and `storekit-tests` ask the mini's device gate for
  a simulator slot first (`scripts/ci/device-slot.sh`, which queues through
  `devicepool` in the owner's account). `ios-tests` and `storekit-tests` erase
  their simulator so it starts as clean as a hosted one. Each job shuts its
  simulator down and removes `build/` when it finishes.
- Each job reuses one DerivedData folder per runner under
  `~/ci-derived/<runner name>/` (`vox-ios-tests`, `vox-macos-build`,
  `vox-watch-tests`, `vox-watch-build`, `vox-storekit-tests`), so two runners of
  this repository never build into the same folder; `swift-package-suite`
  keeps its Swift build in `vox-swift-package`.
  Hosted runs build in `$RUNNER_TEMP` and start clean.
- `watch-build` needs the watchOS simulator runtime matching Xcode's watchOS SDK
  and an Apple Watch simulator for it in the `ci-runner` account.
- Large artifact uploads (the iOS result bundle, StoreKit diagnostics) may stall
  on the home uplink (#310). A stalled upload there is a warning, not a failure.

The shared package tests are split in two:

- `swift-package-suite` runs every test but one, on the mini when it is online.
  It then runs two Rust core checks that need a Mac:
  - `generate-oracle-fixtures.sh` compares live Swift note output with the saved
    cases the Rust core is tested against.
  - `check-materialization-limits.py` applies the speed, memory and chunk limits
    in `performance-gates.json` through the Swift binding. The mini is often
    busy, so it judges processor time and memory footprint, which other work
    does not inflate, rather than elapsed time and resident size.
- `swift-package-session-test` runs
  `WhisperModelInfoTests.test_useExistingModelPersistsSelectionAcrossManagers`,
  always hosted on `xcode-27`, on pushes to main and manual runs only. It creates a security-scoped bookmark, which needs
  a logged-in (Aqua) session, and the mini's runner is a background LaunchDaemon
  with no login session (tried in #425).

`swift-package-tests` is the required check. It passes only if
`swift-package-suite` passed; skipped or cancelled counts as failed. The session
test is not part of it, because GitHub often has no hosted Mac free and cancels
the job after 15 minutes ("not acquired by Runner of type hosted"). The cost: a
break in that one test shows on main after merging, not on the pull request.
`test_existingModelSelectionSurvivesRelaunchWithoutSecurityScope` covers the same
save and reload on pull requests with an ordinary bookmark.

Release, App Store, Play and website workflows stay on hosted runners.

`core-rust-ci.yml` no longer has an `m2-evidence` job. It needed a GitHub-hosted
Mac (its provenance check requires `runner_environment: github-hosted`), and
GitHub often had none free. The M2 milestone stays closed on its recorded run
(`docs/architecture/android-wear-m2-entry-foundation-audit.md`). The scripts,
schemas and validator remain, but no workflow produces that evidence; the two
checks above keep its most useful coverage. See
`docs/validation/android-wear-validation-program.md` for what that means for
later milestones.

### Fork pull requests and the mini

vox.md is a public repository, and a `pull_request` run from a fork uses the
fork's own copy of `apple-ci.yml`. A fork can therefore set
`runs-on: [self-hosted, isolated-mac]` and skip `pick-runner` entirely, so the
checks above do not keep outside code off the mini. What does:

- The repository setting **Require approval for all outside collaborators**
  (Settings → Actions → General → Fork pull request workflows). With it, no
  fork workflow runs until a maintainer has read the change and approved the
  run. Check it is set before the mini's runner goes online, and read a fork
  PR's workflow changes before approving it.
- Not giving this repository access to the runners at all, if that approval step
  is not wanted.

The separate `ci-runner` macOS user, with deny rules that keep it out of the
owners' home folders, is the second line of defence if a run gets through.

All Apple CI jobs ask for Xcode 27.3 and fall back to 27.2
(`scripts/ci/select-xcode.sh 27.3 27.2`; the first installed version wins). The mini
has 27.3 since it updated itself on 2026-12-15; the hosted `xcode-27` image may still
have only 27.2. The script sets `DEVELOPER_DIR`, so no `sudo` is needed on the mini.
After an Xcode update the mini also needs `sudo xcodebuild -runFirstLaunch` once, or
simulators can't be created.

## Simulator selection

The iOS app-hosted suite runs on an available iPhone whose runtime matches the
selected Xcode's iOS Simulator SDK **exact version** (with equivalent spellings
such as 26.5 and 26.5.0). With the pinned Xcode 27.2 this means iOS 27.2, which
includes the Swift runtime correction shipped in iOS 26.4 (before #309 the pin
was Xcode 26.6 with iOS 26.5). Runtime/device
availability is read from `simctl` JSON rather than from the first phone in its
human-readable listing. The shared selector from PR #36 records the SDK, runtime
version and device UDID, and fails rather than silently falling back to an older
runtime or a newer beta. A missing runtime must be installed on the runner.
See [the shared policy and diagnostic investigation](issue-22-ci-allocator-investigation.md).

Run the selector and its portable regression tests with:

```sh
python3 scripts/select-issue22-ios-test-simulator.py \
  --github-output /tmp/vox-ios-destination \
  --metadata /tmp/vox-ios-simulator.json
python3 -m unittest discover -s scripts/tests
```

The 15 additional workflow tests execute the actual selection step with a fake
`xcrun`, so restoring the old first-device selection also breaks the regression
tests. They exercise the canonical PR #36 selector, its exact-version policy and
retained receipts, alongside the shared policy/retention tests. The duplicate
PR #34 selector is removed; App Intents metadata collection is preserved. All
portable tests run in the existing repository-contracts job, including on Linux.

## Why not the first installed runtime?

[Apple CI run 37069143803](https://github.com/CodyBontecou/vox.md/actions/runs/37069143803)
selected iOS 26.2 despite using Xcode 26.6. Its 13 failed tests were process
crashes, not failed assertions. The 14 retained crash reports show the same path:

```text
TaskLocal::StopLookupScope::~StopLookupScope
swift_task_deinitOnExecutorImpl
swift_task_deinitOnExecutorMainActorBackDeploy
<main-actor class>.__deallocating_deinit
```

This matches [Swift issue #88036](https://github.com/swiftlang/swift/issues/88036)
and [the upstream runtime fix](https://github.com/swiftlang/swift/commit/29245e4ef29d7cd039c31918993f7d25aae8382b).
Without a Swift task, the old runtime allocates a task-local marker from the task
allocator and later passes it to `free`. The fix uses `malloc` for that allocation.
XCTest's synchronous execution and SwiftUI teardown can hit this path; audio
fixtures and WatchConnectivity are not required.

The matching minimal reproduction is:

```swift
enum ReproLocal {
    @TaskLocal static var marker: Int = 0
}

final class Session {}

@main
struct Repro {
    static func main() {
        ReproLocal.$marker.withValue(1) {
            withExtendedLifetime(Session()) {}
        }
        print("PASS: synchronous deallocation inside a task-local scope")
    }
}
```

Compile it with the same isolation/language/deployment settings as the app:

```sh
xcrun --sdk iphonesimulator swiftc \
  -parse-as-library -swift-version 5 -default-isolation MainActor \
  -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -target arm64-apple-ios17.6-simulator repro.swift -o repro
xcrun simctl spawn <simulator-udid> "$PWD/repro"
```

## Local verification (2026-10-05)

Using PR #34 head `4600bded54ea725dbc22461f5437bcd7ae38193d` and Xcode 26.6
(`17F113`, Swift 6.3.3):

- The standalone reproduction aborts in all three runs on iOS 26.2 (`23C52`,
  the downloadable release-candidate runtime). Its crash frames match CI's
  stable iOS 26.2 (`23C54`) reports.
- The identical binary passes on iOS 26.5 (`23F77`). Removing default main-actor
  isolation also makes it pass on 26.2; removing the task-local binding makes
  the original reproduction pass on 26.2.
- The existing
  `ContinuousDictationSessionTests.testDefaultSessionLimitMatchesDocumentedGuardrail`
  independently aborts on 26.2 with the same runtime stack, and passes on 26.5.
- All 246 iOS app-hosted tests, including the five Toggle Recording registration
  tests, pass in two full runs on 26.5 without failure retries or skipped tests.
- All 15 simulator-selection regression tests pass, as do the repository
  contracts (25 script tests and 131 contract tests) and capture-view structure
  guard.

PR #34 removes the retry workaround: `-retry-tests-on-failure` does not reliably
rerun a test whose host process aborts.

Since the CI hardening PR, the iOS, Watch and StoreKit test runs use
`-retry-tests-on-failure -test-iterations 2` again, as a safety net for timing
flakes on hosted simulators (not for the #22 host crashes, which it cannot
rerun). A test that passes only on its retry is listed in the job summary and
as a warning annotation, so it still gets fixed. The shared runtime selector and diagnostic
retention are inherited from merged PR #36. This policy changes the CI baseline,
**not** the app's deployment target, recording engine, or supported-OS behavior.
It does not fix Apple's older installed runtime or establish physical-device
Action Button behavior. Older-OS compatibility remains a separate verification
surface; do not treat a green current-runtime suite as proof of that coverage.
A fresh GitHub Actions run of the integrated branch is still required.
