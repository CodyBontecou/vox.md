// Brings the backgrounded Vox.md back to the front WITHOUT relaunching it,
// as switching back to the app does: a launcher intent resumes the existing
// task, so the editor keeps its caret (the thing under test). The app looks
// at the open note again when it resumes.
import { PACKAGE, adb } from "./vox-android.mjs";

adb(["shell", "monkey", "-p", PACKAGE, "-c", "android.intent.category.LAUNCHER", "1"], { stdio: ["ignore", "pipe", "pipe"] });
console.log(`Foregrounded ${PACKAGE}`);
