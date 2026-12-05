// Brings the backgrounded Vox.md back to the front WITHOUT relaunching it, as
// switching back to the app does. Argent's launch-app relaunches the process
// on a simulator, which would drop the editor's caret and with it the thing
// under test. `simctl launch` without --terminate-running-process, and
// `devicectl device process launch` without --terminate-existing, keep the
// same process.
import { execFileSync } from "node:child_process";
import { BUNDLE_ID, namedPhone, phoneForeground, voxSimulator } from "./vox-simulator.mjs";

const phone = namedPhone();
if (phone) {
  console.log(`Foregrounded on the phone: ${phoneForeground(phone) || BUNDLE_ID}`);
} else {
  const { udid } = voxSimulator();
  const before = execFileSync("xcrun", ["simctl", "launch", udid, BUNDLE_ID], { encoding: "utf8" }).trim();
  console.log(`Foregrounded ${before}`);
}
