// Adds a place to the frontmatter (as location presets write it) and a map
// link line (as Insert Location writes it) to today's demo Meetings note, as if
// the note had been edited on another device. Runs on the one booted
// simulator with Vox.md installed (see vox-simulator.mjs); a physical iPhone
// is not supported.
import { existsSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { namedPhone, voxSimulator } from "./vox-simulator.mjs";

const MEETINGS = "Documents/Vox Notes/Meetings";
const FRONTMATTER_PLACE = [
  "locations:",
  '  - id: "e2e00000-0000-4000-8000-000000000001"',
  "    place: Civic Center",
  '    coordinates: "37.779300, -122.419200"',
];
const BODY = ["Zqmaps walked over after the meeting:", "", "[Ferry Building](https://www.google.com/maps?q=37.795500,-122.393700)", ""];

function addMaps(text) {
  if (text.includes("Zqmaps")) return text;
  const frontmatter = text.match(/^---\n([\s\S]*?)\n---\n/);
  if (frontmatter) {
    const inside = `${frontmatter[1]}\n${FRONTMATTER_PLACE.join("\n")}`;
    return `---\n${inside}\n---\n${BODY.join("\n")}\n${text.slice(frontmatter[0].length)}`;
  }
  return `---\n${FRONTMATTER_PLACE.join("\n")}\n---\n${BODY.join("\n")}\n${text}`;
}

if (namedPhone()) throw new Error("add-note-maps.mjs runs on a simulator only.");
const { container } = voxSimulator();
const meetings = join(container, MEETINGS);
const path = existsSync(meetings)
  ? readdirSync(meetings)
      .filter((name) => name.endsWith(".md"))
      .map((name) => join(meetings, name))
      .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0]
  : undefined;
if (!path) throw new Error("No demo Meetings note: launch with -VoxAdaptiveSeedDemo first.");

// Replace the note in one step, as a sync client does.
const temporary = `${path}.e2e-tmp`;
writeFileSync(temporary, addMaps(readFileSync(path, "utf8")), "utf8");
renameSync(temporary, path);
console.log(`Added a place and a map link to ${path.split("/Documents/")[1]}`);
