// Stands in for another device (e.g. the iPad syncing through iCloud)
// editing the note the iPhone composer has open: adds a line right below the
// frontmatter of the newest demo Meetings note, above the words the test typed.
// Runs on the booted simulator, or on the physical iPhone named as described
// in vox-simulator.mjs.
import { mkdtempSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { namedPhone, phoneCopyFrom, phoneCopyTo, phoneListFiles, voxSimulator } from "./vox-simulator.mjs";

const LINE = "Added on another device (e2e)";
const MEETINGS = "Documents/Vox Notes/Meetings";

function addLine(text) {
  const frontmatter = text.match(/^---\n[\s\S]*?\n---\n/);
  const at = frontmatter ? frontmatter[0].length : 0;
  return `${text.slice(0, at)}${LINE}\n\n${text.slice(at)}`;
}

const phone = namedPhone();
if (phone) {
  const newest = phoneListFiles(phone, MEETINGS)
    .filter((file) => file.path.endsWith(".md"))
    .sort((a, b) => b.modified - a.modified)[0];
  if (!newest) throw new Error("No demo Meetings note on the phone: launch with -VoxAdaptiveSeedDemo first.");
  const name = newest.path.split("/").pop();
  const remote = `${MEETINGS}/${name}`;
  const local = join(mkdtempSync(join(tmpdir(), "vox-e2e-")), name);
  phoneCopyFrom(phone, remote, local);
  writeFileSync(local, addLine(readFileSync(local, "utf8")), "utf8");
  phoneCopyTo(phone, local, remote);
  console.log(`Added "${LINE}" to Vox Notes/Meetings/${name} on the phone`);
} else {
  const { container } = voxSimulator();
  const meetings = join(container, MEETINGS);
  const path = existsSync(meetings)
    ? readdirSync(meetings)
        .filter((name) => name.endsWith(".md"))
        .map((name) => join(meetings, name))
        .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0]
    : undefined;
  if (!path) throw new Error("No demo Meetings note: launch with -VoxAdaptiveSeedDemo first.");
  // Replace the file in one step, as a sync client does.
  const temporary = `${path}.e2e-tmp`;
  writeFileSync(temporary, addLine(readFileSync(path, "utf8")), "utf8");
  renameSync(temporary, path);
  console.log(`Added "${LINE}" to ${path.split("/Documents/")[1]}`);
}
