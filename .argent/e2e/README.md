# e2e flows

Names say where a flow runs:

- Device-only flows need a physical iPhone (real hardware, the owner's Apple
  Watch or AirPods, or a screen size a simulator can't match). They are marked
  by either name form:
  - `*-device.yaml` suffix: preferred for new flows.
  - `ios-device-*.yaml` prefix: legacy; the three existing ones keep it.
  `requires: platform: ios` matches simulators too, so the file name is what
  keeps these out of simulator runs.
- `android-*`, `macos-*`, `wear-*`: one platform each.
- Anything else under `ios-*` or `qa-*` runs on a simulator.

Simulator runs must exclude both patterns, e.g.

    ls .argent/e2e/*.yaml | grep -v -e '-device\.yaml$' -e '/ios-device-'

Start a device-only file with a comment saying which hardware it needs.

Nothing in CI reads this directory: no workflow, test plan or Fastlane lane
globs `.argent/e2e`, so the naming is a convention for whoever runs the flows
(`argent e2e run <name>`), not something a path filter enforces.

Renaming the legacy `ios-device-*` flows to the suffix form is left for a
change that can also run them on a physical device.
