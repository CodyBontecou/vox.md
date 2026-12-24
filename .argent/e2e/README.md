# e2e flows

Names say where a flow runs:

- `*-device.yaml`: needs a physical iPhone (real hardware, the owner's Apple
  Watch or AirPods, or a screen size a simulator can't match). The suffix is
  the only marker; there is no `ios-device-` prefix. `requires: platform: ios`
  matches simulators too, so the file name is what keeps these out of
  simulator runs.
- `android-*`, `macos-*`, `wear-*`: one platform each.
- Anything else under `ios-*` or `qa-*` runs on a simulator.

Simulator runs (CI or agents) must skip every `*-device.yaml`, e.g.
`ls .argent/e2e/*.yaml | grep -v -- '-device\.yaml$'`.
Start a device-only file with a comment saying which hardware it needs.
