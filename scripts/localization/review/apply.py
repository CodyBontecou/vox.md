#!/usr/bin/env python3
"""Write fixes/<lang>/*.json into a Vox.md checkout, keeping each file's JSON layout.

usage: apply.py <repo> [lang ...]     (default: every language with fixes)
"""
import glob, json, os, re, sys
from collections import defaultdict
from xml.sax.saxutils import escape
here = os.path.dirname(os.path.abspath(__file__))
repo = os.path.abspath(sys.argv[1]); langs = sys.argv[2:] or sorted(os.listdir(f"{here}/fixes"))
QUAL = {"ar":"ar","bn":"bn","de":"de","es":"es","fr":"fr","hi":"hi","id":"b+id","it":"it","ja":"ja","ko":"ko","nl":"nl","pl":"pl","pt-BR":"pt-rBR","ru":"ru","ta":"ta","th":"th","tr":"tr","uk":"uk","ur":"ur","vi":"vi","zh-Hans":"b+zh+Hans","zh-Hant":"b+zh+Hant"}
index = json.load(open(f"{here}/index.json"))
docs, layout = {}, {}

def doc(path):
    if path not in docs:
        raw = open(os.path.join(repo, path), encoding="utf-8").read(); d = json.loads(raw)
        for name, kw in (("std2", dict(indent=2, ensure_ascii=False)), ("std2s", dict(indent=2, ensure_ascii=False, sort_keys=True))):
            for nl in ("", "\n"):
                if json.dumps(d, **kw) + nl == raw: layout[path] = (kw, nl)
        if path not in layout: sys.exit(f"cannot reproduce the layout of {path}")
        docs[path] = d
    return docs[path]

counts = defaultdict(int); res_edits = defaultdict(dict)
for lang in langs:
    for f in sorted(glob.glob(f"{here}/fixes/{lang}/chunk-*.json")):
        for iid, new in json.load(open(f)).items():
            ref = index[iid]; layer, path, key = ref["layer"], ref["file"], ref["key"]
            if layer in ("ios", "kb", "plist"):
                loc = doc(path)["strings"][key]["localizations"][lang]
                if isinstance(new, dict):
                    for cat, text in new.items(): loc["variations"]["plural"][cat]["stringUnit"]["value"] = text
                else:
                    loc["stringUnit"]["value"] = new
            elif layer == "android":
                doc(path)["strings"][key][lang] = new
            elif layer == "wear":
                doc(path)["strings"][key][lang] = new
            elif layer == "plural":
                doc(path)["plurals"][key]["overrides"][lang] = dict(sorted(new.items()))
            elif layer == "res":
                res_edits[f"apps/android/app/src/main/res/values-{QUAL[lang]}/strings.xml"][key] = new
            counts[(lang, layer)] += 1

for path, d in docs.items():
    kw, nl = layout[path]
    open(os.path.join(repo, path), "w", encoding="utf-8").write(json.dumps(d, **kw) + nl)
for path, edits in res_edits.items():
    p = os.path.join(repo, path); s = open(p, encoding="utf-8").read()
    for name, new in edits.items():
        v = escape(new).replace("'", "\\'").replace('"', '\\"').replace("\n", "\\n")
        s, n = re.subn(rf'(<string name="{re.escape(name)}">)(.*?)(</string>)', lambda m: m.group(1) + v + m.group(3), s, flags=re.S)
        if n != 1: sys.exit(f"{path}: {name} matched {n} times")
    open(p, "w", encoding="utf-8").write(s)
total = defaultdict(int)
for (l, layer), n in counts.items(): total[l] += n
print("applied:", dict(total), "files:", len(docs) + len(res_edits))
