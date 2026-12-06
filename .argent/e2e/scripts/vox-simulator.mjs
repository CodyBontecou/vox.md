// Shared by the e2e scripts: the e2e runner gives scripts no device id.
//
// Physical iPhone: name it explicitly, never by "first connected" (other
// people's phones can be paired to this Mac). Either set VOX_E2E_DEVICE to
// its UDID in the tool-server's environment, or write the UDID to
// `.argent/e2e/.vox-e2e-device` (untracked; delete it to go back to the
// simulator), e.g. `myphone id iphone13 > .argent/e2e/.vox-e2e-device`.
//
// Otherwise the scripts act on the one booted simulator that has Vox.md
// installed, and fail if there are none or several.
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

export const BUNDLE_ID = "bontecou.Voxboard";

const DEVICE_FILE = join(dirname(fileURLToPath(import.meta.url)), "..", ".vox-e2e-device");

/** The physical iPhone the operator named, or undefined. */
export function namedPhone() {
  const fromEnv = process.env.VOX_E2E_DEVICE?.trim();
  if (fromEnv) return fromEnv;
  // The runner names its device to scripts; a physical phone is only ever
  // the one passed explicitly with --device (it is never auto-selected).
  if (process.env.ARGENT_DEVICE_KIND === "device" && process.env.ARGENT_DEVICE_ID?.trim()) {
    return process.env.ARGENT_DEVICE_ID.trim();
  }
  if (existsSync(DEVICE_FILE)) return readFileSync(DEVICE_FILE, "utf8").trim() || undefined;
  return undefined;
}

/** The booted simulator with Vox.md installed, and the app's data container. */
export function voxSimulator() {
  const booted = JSON.parse(
    execFileSync("xcrun", ["simctl", "list", "devices", "booted", "-j"], { encoding: "utf8" }),
  );
  const found = [];
  // The runner names the test's device to scripts (ARGENT_DEVICE_ID): with
  // other booted simulators that also have Vox.md (e.g. isobot's), use it.
  const named = process.env.ARGENT_DEVICE_ID?.trim();
  for (const { udid } of Object.values(booted.devices).flat()) {
    if (named && udid !== named) continue;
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

/** Runs `xcrun devicectl device <args>` against the named phone's Vox.md data container. */
function devicectl(phone, [subcommand, verb, ...rest]) {
  // Options go before positional arguments (`process launch <bundle id>`).
  return execFileSync("xcrun", ["devicectl", "device", subcommand, verb, "--device", phone, "--quiet", ...rest], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
}

const container = ["--domain-type", "appDataContainer", "--domain-identifier", BUNDLE_ID];

/** Files directly in `subdirectory` of the phone's Vox.md data container. */
export function phoneListFiles(phone, subdirectory) {
  const out = join(mkdtempSync(join(tmpdir(), "vox-e2e-")), "files.json");
  devicectl(phone, ["info", "files", ...container, "--subdirectory", subdirectory, "--json-output", out]);
  const files = JSON.parse(readFileSync(out, "utf8")).result?.files ?? [];
  return files.map((file) => ({
    path: file.relativePath ?? file.name,
    modified: Date.parse(file.metadata?.lastModDate ?? file.lastModDate ?? 0) || 0,
  }));
}

/** Copies a file out of the phone's Vox.md data container to a local path. */
export function phoneCopyFrom(phone, source, destination) {
  devicectl(phone, ["copy", "from", ...container, "--source", source, "--destination", destination]);
}

/** Copies a local file into the phone's Vox.md data container, replacing it. */
export function phoneCopyTo(phone, source, destination) {
  devicectl(phone, ["copy", "to", ...container, "--source", source, "--destination", destination]);
}

/** Brings Vox.md to the front on the phone without relaunching a running process. */
export function phoneForeground(phone) {
  return devicectl(phone, ["process", "launch", BUNDLE_ID]).trim();
}
