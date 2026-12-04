// Helpers for android-capture-survives-force-stop (#232). One script, four steps,
// chosen by STEP:
//   seed    - fills the QA vault's Inbox with 3000 empty .txt files (once). A large folder
//             makes the SAF delivery take ~1 s, so a force-stop reliably lands mid-delivery;
//             an empty folder delivers in ~0.2 s, before any kill can.
//   mark    - remembers the device clock, so verify only counts this run's note.
//   type-close-and-kill - types TEXT into the focused composer, taps New (closing the note)
//             and force-stops Vox.md 0.5 s later, all on the device in one shell so no host
//             round trip lets the delivery finish first (the first write starts 0.6 s after
//             the last keystroke and takes ~1 s with the seeded folder), then fails
//             unless the capture was still in the app's queue (the kill was in time).
//             Coordinate exception: separate recorded `type`/`tap` steps are seconds apart
//             while recording, far past that window, and uiautomator can't dump while
//             argent holds the accessibility session. The point is the centre of New
//             (id live-note-new) in the composer's bottom bar: (0.859, 0.925) of the screen.
//   verify  - waits for a note written after `mark` with TEXT in the QA vault's Inbox:
//             the capture left Queued and reached its file without user action.
import { PACKAGE, VAULT, adb } from "./vox-android.mjs";

const step = process.env.STEP;
const text = process.env.TEXT ?? "";

const FILLERS = 3000;

if (step === "seed") {
  const count = Number(adb(["shell", `ls "${VAULT}/Inbox" 2>/dev/null | grep -c '^filler-' ; true`]).trim() || 0);
  if (count < FILLERS) {
    adb(["shell", `mkdir -p "${VAULT}/Inbox" && cd "${VAULT}/Inbox" && for i in $(seq 1 ${FILLERS}); do : > "filler-$i.txt"; done`]);
  }
  console.log(`Inbox holds ${FILLERS} filler files`);
} else if (step === "mark") {
  output.processDeathSince = Number(adb(["shell", "date", "+%s"]).trim());
  console.log(`Device clock ${output.processDeathSince}`);
} else if (step === "type-close-and-kill") {
  if (!/^[A-Za-z0-9 ]+$/.test(text)) throw new Error("Set TEXT to letters, digits and spaces.");
  const [width, height] = adb(["shell", "wm", "size"]).trim().split(" ").pop().split("x").map(Number);
  const x = Math.round(width * 0.859), y = Math.round(height * 0.925);
  adb(["shell", `input text "${text.replace(/ /g, "%s")}"; (sleep 0.5; am force-stop ${PACKAGE}) & input tap ${x} ${y}; wait`]);
  // Debug builds only: the durable queue lives in no_backup/vox-captures.
  const queued = adb(["shell", "run-as", PACKAGE, "ls", "no_backup/vox-captures"]).trim();
  if (!queued) throw new Error("The capture was delivered before the force-stop: nothing was interrupted. Run again.");
  console.log(`Force-stopped ${PACKAGE} with ${queued.split("\n").length} capture(s) still queued`);
} else if (step === "verify") {
  const since = Number(output.processDeathSince);
  if (!since) throw new Error("Run the mark step first.");
  if (!text) throw new Error("Set TEXT to the words typed into the note.");
  const deadline = Date.now() + Number(process.env.TIMEOUT_MS ?? 45000);
  for (;;) {
    // Inbox notes newer than the mark whose body holds the typed words.
    const found = adb(["shell",
      `for f in "${VAULT}"/Inbox/*.md; do [ -f "$f" ] || continue; ` +
      `[ "$(stat -c %Y "$f")" -ge ${since} ] && grep -qF "${text.replace(/"/g, '\\"')}" "$f" && echo "$f"; done; true`,
    ]).trim();
    if (found) {
      console.log(`Delivered: ${found.split("\n")[0].slice(VAULT.length + 1)}`);
      break;
    }
    if (Date.now() > deadline) throw new Error(`No Inbox note with "${text}" written since ${since}: the capture is still queued.`);
    await new Promise((resolve) => setTimeout(resolve, 1000));
  }
} else {
  throw new Error("Set STEP to seed, mark, type-close-and-kill or verify.");
}
