// Shared by the Android e2e scripts: the e2e runner gives scripts no device
// id, so the Android device is named explicitly, never by "first connected".
// Set VOX_E2E_ANDROID_DEVICE to its adb serial in the tool-server's
// environment, or write the serial to `.argent/e2e/.vox-e2e-android-device`
// (untracked), e.g. `myphone id pixel > .argent/e2e/.vox-e2e-android-device`.
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

export const PACKAGE = "md.vox.android";
/** The QA vault on the test device (a folder the app was granted through SAF). */
export const VAULT = "/sdcard/Vox QA";

const DEVICE_FILE = join(dirname(fileURLToPath(import.meta.url)), "..", ".vox-e2e-android-device");

function serial() {
  const fromEnv = process.env.VOX_E2E_ANDROID_DEVICE?.trim();
  if (fromEnv) return fromEnv;
  if (existsSync(DEVICE_FILE)) {
    const fromFile = readFileSync(DEVICE_FILE, "utf8").trim();
    if (fromFile) return fromFile;
  }
  throw new Error("Name the Android device: VOX_E2E_ANDROID_DEVICE or .argent/e2e/.vox-e2e-android-device.");
}

function adbPath() {
  const sdk = process.env.ANDROID_HOME ?? join(homedir(), "Library", "Android", "sdk");
  const candidate = join(sdk, "platform-tools", "adb");
  return existsSync(candidate) ? candidate : "adb";
}

/** Runs `adb -s <serial> <args>` and returns stdout. */
export function adb(args, options = {}) {
  return execFileSync(adbPath(), ["-s", serial(), ...args], {
    encoding: "utf8",
    env: { ...process.env, ADB_MDNS: "0" },
    ...options,
  });
}
