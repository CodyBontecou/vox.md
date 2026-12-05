// Stands in for another device (sync from a computer or tablet) editing the
// note the Android composer has open: adds a line right below the
// frontmatter of the most recently written note in the QA vault (the one
// the test just typed into), above the words the test typed.
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { VAULT, adb } from "./vox-android.mjs";

const LINE = "Added on another device (e2e)";

const newest = adb(["shell", `ls -t "${VAULT}"/*.md "${VAULT}"/*/*.md 2>/dev/null | head -1`]).trim();
if (!newest) throw new Error(`No note in ${VAULT}.`);
const local = join(mkdtempSync(join(tmpdir(), "vox-e2e-")), "note.md");
adb(["pull", newest, local]);
const text = readFileSync(local, "utf8");
const frontmatter = text.match(/^---\n[\s\S]*?\n---\n/);
const at = frontmatter ? frontmatter[0].length : 0;
writeFileSync(local, `${text.slice(0, at)}${LINE}\n\n${text.slice(at)}`, "utf8");
adb(["push", local, newest]);
console.log(`Added "${LINE}" to ${newest.slice(VAULT.length + 1)}`);
