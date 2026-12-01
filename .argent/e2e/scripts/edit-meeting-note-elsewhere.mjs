// Stands in for another device (e.g. the iPad syncing through iCloud)
// editing the note the iPhone composer has open: adds a line right below the
// frontmatter of the newest demo Meetings note, above the words the test typed.
import { existsSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { voxSimulator } from "./vox-simulator.mjs";

const LINE = "Added on another device (e2e)";

const { container } = voxSimulator();
const meetings = join(container, "Documents", "Vox Notes", "Meetings");
const path = existsSync(meetings)
  ? readdirSync(meetings)
      .filter((name) => name.endsWith(".md"))
      .map((name) => join(meetings, name))
      .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0]
  : undefined;
if (!path) throw new Error("No demo Meetings note: launch with -VoxAdaptiveSeedDemo first.");

const text = readFileSync(path, "utf8");
const frontmatter = text.match(/^---\n[\s\S]*?\n---\n/);
const at = frontmatter ? frontmatter[0].length : 0;
const edited = `${text.slice(0, at)}${LINE}\n\n${text.slice(at)}`;
// Replace the file in one step, as a sync client does.
const temporary = `${path}.e2e-tmp`;
writeFileSync(temporary, edited, "utf8");
renameSync(temporary, path);
console.log(`Added "${LINE}" to ${path.split("/Documents/")[1]}`);
