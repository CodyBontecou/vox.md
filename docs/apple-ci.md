# Apple CI simulator policy

## Where the macOS jobs run (#309)

`ios-tests`, `macos-build` and `watch-build` run on the owner's Mac mini when its
self-hosted runner (labels `self-hosted`, `macOS`, `ARM64`, `vox-mini`) is
online, and on GitHub's hosted `xcode-27` image otherwise. Pull requests always
run hosted: these three are required checks, and a job sent to a runner that
goes offline (or is busy) queues for up to 24 hours and blocks the merge. The
mini only takes pushes to main and manual runs, so no pull request code runs
on it. The mini has one
runner, so these jobs run there one after another (about 25 minutes in all). The `pick-runner`
job decides, using the `VOX_CI_RUNNER_TOKEN` secret (a fine-grained token for
this repository with Administration: read) to ask GitHub whether the runner is
online. Runs from forks and Dependabot don't receive that secret, and
`pick-runner` also checks the PR's head repository and the actor, so this
workflow sends them to hosted machines. `swift-package-tests` and
`storekit-tests` always run hosted on `xcode-27`. On the mini, `watch-build`
needs the watchOS simulator runtime matching Xcode's watchOS SDK and an Apple
Watch simulator for it in the `ci-runner` account; it reserves a slot through
the device gate like `ios-tests`, and both Mac builds reuse DerivedData under
`~/ci-derived/`. `swift-package-tests` stays hosted because its bookmark tests need
a logged-in (Aqua) session for security-scoped bookmarks, and the mini's runner
is a background LaunchDaemon with no login session.

### Fork pull requests and the mini

vox.md is a public repository, and a `pull_request` run from a fork uses the
fork's own copy of `apple-ci.yml`. A fork can therefore set
`runs-on: [self-hosted, vox-mini]` and skip `pick-runner` entirely, so the
checks above do not keep outside code off the mini. What does:

- The repository setting **Require approval for all outside collaborators**
  (Settings → Actions → General → Fork pull request workflows). With it, no
  fork workflow runs until a maintainer has read the change and approved the
  run. Check it is set before the mini's runner goes online, and read a fork
  PR's workflow changes before approving it.
- Not attaching the runner to this repository at all, if that approval step
  is not wanted.

The separate `ci-runner` macOS user, with deny rules that keep it out of the
owners' home folders, is the second line of defence if a run gets through.

All Apple jobs use Xcode 27.2 (`scripts/ci/select-xcode.sh` sets
`DEVELOPER_DIR`, so no `sudo` is needed on the mini). On the mini, `ios-tests`
first asks the mini's device gate for a simulator slot
(`scripts/ci/device-slot.sh`, which queues through `devicepool` in the owner's
account), erases its simulator so it starts as clean as a hosted one, reuses
one DerivedData folder (`~/ci-derived/vox-ios-tests`), and shuts the simulator
down and removes `build/` when it finishes.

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
