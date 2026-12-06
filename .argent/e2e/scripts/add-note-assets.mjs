// Adds one of each inline asset to today's demo Meetings note, as if the note
// had been edited on another device: a place in the frontmatter (as location
// presets write it), a map link line (as Insert Location writes it), a PDF and
// an image embed. The PDF and image are copied into the vault's attachments
// folder. Runs on the test's simulator, or on the physical iPhone named as
// described in vox-simulator.mjs (via devicectl).
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { namedPhone, phoneCopyFrom, phoneCopyTo, phoneListFiles, voxSimulator } from "./vox-simulator.mjs";

const VAULT = "Documents/Vox Notes";
const MEETINGS = `${VAULT}/Meetings`;
const FIXTURES = join(dirname(fileURLToPath(import.meta.url)), "..", "fixtures");

const FRONTMATTER_PLACE = [
  "locations:",
  '  - id: "e2e00000-0000-4000-8000-000000000001"',
  "    place: Civic Center",
  '    coordinates: "37.779300, -122.419200"',
];
const BODY = [
  "Zqassets walked over after the meeting:",
  "",
  "[Ferry Building](https://www.google.com/maps?q=37.795500,-122.393700)",
  "",
  "![[e2e-agenda.pdf]]",
  "",
  "![[e2e-sunflower.jpg]]",
  "",
];

/** A one-page PDF with a line of text, written by hand (no PDF library). */
function onePagePDF(text) {
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
    null,
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  ];
  const stream = `BT /F1 36 Tf 72 680 Td (${text}) Tj ET`;
  objects[3] = `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`;
  let pdf = "%PDF-1.4\n";
  const offsets = [];
  objects.forEach((body, index) => {
    offsets.push(pdf.length);
    pdf += `${index + 1} 0 obj\n${body}\nendobj\n`;
  });
  const xref = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  pdf += offsets.map((offset) => `${String(offset).padStart(10, "0")} 00000 n \n`).join("");
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return pdf;
}

function addAssets(text) {
  if (text.includes("Zqassets")) return text;
  const frontmatter = text.match(/^---\n([\s\S]*?)\n---\n/);
  if (frontmatter) {
    const inside = `${frontmatter[1]}\n${FRONTMATTER_PLACE.join("\n")}`;
    return `---\n${inside}\n---\n${BODY.join("\n")}\n${text.slice(frontmatter[0].length)}`;
  }
  return `---\n${FRONTMATTER_PLACE.join("\n")}\n---\n${BODY.join("\n")}\n${text}`;
}

const PDF = onePagePDF("Agenda (e2e)");
const IMAGE = join(FIXTURES, "vox-label-sunflower.jpg");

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
  const pdf = join(dirname(local), "e2e-agenda.pdf");
  writeFileSync(pdf, PDF, "latin1");
  phoneCopyTo(phone, pdf, `${VAULT}/attachments/e2e-agenda.pdf`);
  phoneCopyTo(phone, IMAGE, `${VAULT}/attachments/e2e-sunflower.jpg`);
  writeFileSync(local, addAssets(readFileSync(local, "utf8")), "utf8");
  phoneCopyTo(phone, local, remote);
  console.log(`Added a place, a map link, a PDF and an image to Vox Notes/Meetings/${name} on the phone`);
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

  const attachments = join(container, VAULT, "attachments");
  mkdirSync(attachments, { recursive: true });
  writeFileSync(join(attachments, "e2e-agenda.pdf"), PDF, "latin1");
  copyFileSync(IMAGE, join(attachments, "e2e-sunflower.jpg"));

  // Replace the note in one step, as a sync client does.
  const temporary = `${path}.e2e-tmp`;
  writeFileSync(temporary, addAssets(readFileSync(path, "utf8")), "utf8");
  renameSync(temporary, path);
  console.log(`Added a place, a map link, a PDF and an image to ${path.split("/Documents/")[1]}`);
}
