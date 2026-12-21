#!/usr/bin/env bash
# Make sure the simulator runtime matching the selected Xcode's simulator SDK
# is installed, with at least one usable device, before a job picks a simulator.
#
# usage: ensure-sim-runtime.sh iOS|watchOS
#
# GitHub's hosted images can ship an Xcode without its own simulator runtimes:
# on 2026-12-20 the xcode-27 image had Xcode 27.3 but only the 27.0-27.2
# runtimes, so every hosted run failed in "Select ... simulator". The #22 rule
# (docs/apple-ci.md) forbids falling back to an older runtime, so on a hosted
# runner this downloads the matching one instead. On the self-hosted Mac mini it
# never downloads: a missing runtime there is an admin task, and the job fails
# with a pointer to it.
#
# Run after scripts/ci/select-xcode.sh, so DEVELOPER_DIR names the Xcode in use.
set -euo pipefail

platform=${1:-}
case "$platform" in
  iOS) sdk_name=iphonesimulator; device_prefix=iPhone ;;
  watchOS) sdk_name=watchsimulator; device_prefix="Apple Watch" ;;
  *) echo "usage: ensure-sim-runtime.sh iOS|watchOS" >&2; exit 2 ;;
esac

sdk=$(xcrun --sdk "$sdk_name" --show-sdk-version)

# Prints the matching runtime identifier when it is installed and available.
matching_runtime() {
  xcrun simctl list runtimes --json | python3 -c '
import json, sys
platform, sdk = sys.argv[1], sys.argv[2]
def v(x):
    p = tuple(int(n) for n in x.split("."))
    return p + (0,) * (3 - len(p))
for r in json.load(sys.stdin)["runtimes"]:
    if r.get("identifier", "").startswith(f"com.apple.CoreSimulator.SimRuntime.{platform}-") \
            and r.get("isAvailable") and v(r["version"]) == v(sdk):
        print(r["identifier"]); break
' "$platform" "$sdk"
}

runtime=$(matching_runtime)
if [ -n "$runtime" ]; then
  echo "$platform $sdk simulator runtime is installed ($runtime)"
else
  if [ "${RUNNER_ENVIRONMENT:-}" = self-hosted ]; then
    echo "::error::The $platform $sdk simulator runtime is not installed on this self-hosted runner. Install it (Xcode > Settings > Components, or xcodebuild -downloadPlatform $platform) as the runner's admin."
    exit 1
  fi
  echo "The $platform $sdk simulator runtime is missing from this image; downloading it."
  start=$(date +%s)
  xcodebuild -downloadPlatform "$platform"
  seconds=$(( $(date +%s) - start ))
  runtime=$(matching_runtime)
  if [ -z "$runtime" ]; then
    echo "::error::xcodebuild -downloadPlatform $platform finished, but no available $platform $sdk runtime is listed."
    xcrun simctl list runtimes
    exit 1
  fi
  # A notice, so the extra time shows on the run summary and can be measured.
  echo "::notice title=Simulator runtime downloaded::$platform $sdk runtime downloaded in ${seconds} s (hosted image lacks it)"
fi

# A freshly downloaded runtime may come without devices. Create one if needed.
has_device=$(xcrun simctl list devices available --json | python3 -c '
import json, sys
runtime, prefix = sys.argv[1], sys.argv[2]
devices = json.load(sys.stdin)["devices"].get(runtime, [])
print("yes" if any(d.get("isAvailable") and d.get("name", "").startswith(prefix) for d in devices) else "no")
' "$runtime" "$device_prefix")
if [ "$has_device" = no ]; then
  if [ "${RUNNER_ENVIRONMENT:-}" = self-hosted ]; then
    echo "::error::No $device_prefix simulator exists for $runtime on this self-hosted runner; the runner's admin must add one."
    exit 1
  fi
  device_type=$(xcrun simctl list runtimes --json | python3 -c '
import json, sys
runtime, prefix = sys.argv[1], sys.argv[2]
for r in json.load(sys.stdin)["runtimes"]:
    if r["identifier"] == runtime:
        types = [t for t in r.get("supportedDeviceTypes", []) if t.get("name", "").startswith(prefix)]
        # Prefer the models select-issue22-ios-test-simulator.py ranks first.
        preferred = ["iPhone 17 Pro", "iPhone 17", "Apple Watch Series 12 (46mm)"]
        types.sort(key=lambda t: preferred.index(t["name"]) if t["name"] in preferred else len(preferred))
        if types:
            print(types[0]["identifier"])
        break
' "$runtime" "$device_prefix")
  [ -n "$device_type" ] || { echo "::error::$runtime supports no $device_prefix device type"; exit 1; }
  udid=$(xcrun simctl create "ci-$platform-$sdk" "$device_type" "$runtime")
  echo "Created simulator $udid ($device_type, $runtime)"
fi
