#!/usr/bin/env bash
# Ask the Mac mini's device gate for an iOS simulator slot before a CI job
# boots one, so CI counts against the machine-wide device budget (devicepool).
# The CI user cannot run devicepool itself (it is not in the group that holds
# the owner's secrets); the gate runs in the owner's account and queues on
# CI's behalf with `devicepool wait ios --class background`.
#   device-slot.sh request <job-id> <simulator-udid> [timeout-minutes]
# Exits 0 once a slot is granted, 1 if the gate refuses or times out.
set -euo pipefail
gate="${VOX_CI_DEVICE_GATE:-/Users/Shared/ci-device-gate}"
cmd="${1:?usage: device-slot.sh request <job-id> <simulator-udid> [timeout-minutes]}"
id="${2:?job id required}"
udid="${3:?simulator udid required}"
timeout="${4:-45}"
[ "$cmd" = request ] || { echo "unknown command: $cmd" >&2; exit 2; }
# Only the mini has a device gate. Other Macs (the MacBook's runners) set
# CI_DEVICE_GATE=off and cap simulators with their job-slot limit alone.
if [ "${CI_DEVICE_GATE:-}" = off ]; then
  echo "No device gate on this Mac (CI_DEVICE_GATE=off); the job-slot limit caps simulators."
  exit 0
fi
if [ ! -d "$gate/requests" ]; then
  echo "::error::Device gate not found at $gate; is the mini's ci-device-gate agent running?"
  exit 1
fi
printf '{"timeout": %d, "target": "%s"}\n' "$timeout" "$udid" > "$gate/requests/$id"
deadline=$(( $(date +%s) + timeout * 60 + 60 ))
while [ "$(date +%s)" -lt "$deadline" ]; do
  if [ -f "$gate/grants/$id" ]; then
    echo "Device slot granted: $(cat "$gate/grants/$id")"
    exit 0
  fi
  if [ -f "$gate/refusals/$id" ]; then
    echo "::error::Device gate refused: $(cat "$gate/refusals/$id")"
    exit 1
  fi
  sleep 10
done
echo "::error::No simulator slot on the mini within ${timeout} minutes"
exit 1
