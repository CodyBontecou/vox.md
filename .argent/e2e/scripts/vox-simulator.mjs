// Shared by the e2e scripts: the e2e runner gives scripts no device id, so
// they act on the one booted simulator that has Vox.md installed, and fail
// if there are none or several.
import { execFileSync } from "node:child_process";

export const BUNDLE_ID = "bontecou.Voxboard";

/** The booted simulator with Vox.md installed, and the app's data container. */
export function voxSimulator() {
  const booted = JSON.parse(
    execFileSync("xcrun", ["simctl", "list", "devices", "booted", "-j"], { encoding: "utf8" }),
  );
  const found = [];
  for (const { udid } of Object.values(booted.devices).flat()) {
    try {
      const container = execFileSync("xcrun", ["simctl", "get_app_container", udid, BUNDLE_ID, "data"], {
        encoding: "utf8",
        stdio: ["ignore", "pipe", "ignore"],
      }).trim();
      found.push({ udid, container });
    } catch {
      // Vox.md isn't installed on this simulator.
    }
  }
  if (found.length !== 1) {
    throw new Error(`Expected one booted simulator with Vox.md installed, found ${found.length}.`);
  }
  return found[0];
}
