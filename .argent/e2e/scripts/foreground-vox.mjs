// Brings the backgrounded Vox.md back to the front WITHOUT relaunching it, as
// switching back to the app does. Argent's launch-app relaunches the process
// here, which would drop the editor's caret and with it the thing under test.
// `simctl launch` without --terminate-running-process keeps the same process.
import { execFileSync } from "node:child_process";
import { BUNDLE_ID, voxSimulator } from "./vox-simulator.mjs";

const { udid } = voxSimulator();
const before = execFileSync("xcrun", ["simctl", "launch", udid, BUNDLE_ID], { encoding: "utf8" }).trim();
console.log(`Foregrounded ${before}`);
