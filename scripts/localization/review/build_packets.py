#!/usr/bin/env python3
"""Build per-language review packets from a Vox.md checkout.

usage: build_packets.py <repo>   -> ./index.json, ./packets/<lang>/chunk-NN.json
Every translatable unit becomes one item {id, en, cur, where?, note?, reviewed?}. `cur` is a string,
or for plurals a {category: text} dict. Items are ordered by the source file that uses them so a
chunk reads like one screen.
"""
import glob, json, os, re, sys, importlib.util, xml.etree.ElementTree as ET
from collections import defaultdict

repo = os.path.abspath(sys.argv[1]); here = os.path.dirname(os.path.abspath(__file__))
LANGS = ("ar","bn","de","es","fr","hi","id","it","ja","ko","nl","pl","pt-BR","ru","ta","th","tr","uk","ur","vi","zh-Hans","zh-Hant")
QUAL = {"ar":"ar","bn":"bn","de":"de","es":"es","fr":"fr","hi":"hi","id":"b+id","it":"it","ja":"ja","ko":"ko","nl":"nl","pl":"pl","pt-BR":"pt-rBR","ru":"ru","ta":"ta","th":"th","tr":"tr","uk":"uk","ur":"ur","vi":"vi","zh-Hans":"b+zh+Hans","zh-Hant":"b+zh+Hant"}
CHUNK = 220

def load(p): return json.load(open(os.path.join(repo, p), encoding="utf-8"))
spec = importlib.util.spec_from_file_location("rev", os.path.join(repo, "scripts/localization/screenshot_reviewed_overrides.py"))
rev = importlib.util.module_from_spec(spec); spec.loader.exec_module(rev)
REVIEWED = set(rev.SCREENSHOT_REVIEWED_OVERRIDES)
gspec = importlib.util.spec_from_file_location("gen", os.path.join(repo, "apps/android/scripts/generate-runtime-localizations.py"))
gen = importlib.util.module_from_spec(gspec); gspec.loader.exec_module(gen)

# where each literal is used: first source file (relative path) containing it as a string literal
lit_re = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
where = {}
srcs = sorted(glob.glob(os.path.join(repo, "Voxboard*/**/*.swift"), recursive=True)) + \
       sorted(glob.glob(os.path.join(repo, "apps/android/**/src/main/**/*.kt"), recursive=True))
for f in srcs:
    rel = os.path.relpath(f, repo)
    for m in lit_re.finditer(open(f, encoding="utf-8", errors="replace").read()):
        s = m.group(1).replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")
        where.setdefault(s, rel)

units = []  # (layer, file, key, en, curByLang, note, reviewed)
def xc_units(path, layer):
    d = load(path)["strings"]
    for k, v in d.items():
        if not k.strip() or v.get("shouldTranslate") is False: continue
        locs = v.get("localizations", {})
        en_loc = locs.get("en", {})
        if any("variations" in locs.get(l, {}) for l in LANGS):
            en = {c: u["stringUnit"]["value"] for c, u in en_loc.get("variations", {}).get("plural", {}).items()} or {"other": k}
            cur = {l: {c: u["stringUnit"]["value"] for c, u in locs.get(l, {}).get("variations", {}).get("plural", {}).items()} for l in LANGS}
        else:
            en = en_loc.get("stringUnit", {}).get("value", k)
            cur = {l: locs.get(l, {}).get("stringUnit", {}).get("value") for l in LANGS}
        units.append((layer, path, k, en, cur, v.get("comment"), k in REVIEWED))
xc_units("Voxboard/Localizable.xcstrings", "ios")
xc_units("Voxboard Keyboard/Localizable.xcstrings", "kb")
for p in sorted(glob.glob(os.path.join(repo, "Voxboard*/InfoPlist.xcstrings"))):
    xc_units(os.path.relpath(p, repo), "plist")

catalog = load("Voxboard/Localizable.xcstrings")["strings"]
strings = load("apps/android/localization/android-strings.json")["strings"]
over = load("apps/android/localization/android-overrides.json")["strings"]
for k in sorted(set(strings) | set(over)):
    if gen.resolved_catalog_source(catalog, k) is not None: continue  # Android shows the iOS value
    src = "apps/android/localization/android-overrides.json" if k in over else "apps/android/localization/android-strings.json"
    val = (over if k in over else strings)[k]
    units.append(("android", src, k, k, {l: val.get(l) for l in LANGS}, None, False))
wear = load("apps/android/localization/wear-strings.json")["strings"]
for k, v in wear.items():
    units.append(("wear", "apps/android/localization/wear-strings.json", k, v["en"], {l: v.get(l) for l in LANGS}, v.get("context"), False))
plur = load("apps/android/localization/plural-spec.json")["plurals"]
for k, v in plur.items():
    units.append(("plural", "apps/android/localization/plural-spec.json", k, v["english"], {l: v.get("overrides", {}).get(l) for l in LANGS}, "Android plural; keep every category key", False))
base = {e.get("name"): e.text for e in ET.parse(os.path.join(repo, "apps/android/app/src/main/res/values/strings.xml")).getroot() if e.tag == "string"}
for name, en in base.items():
    cur = {}
    for l in LANGS:
        p = os.path.join(repo, f"apps/android/app/src/main/res/values-{QUAL[l]}/strings.xml")
        cur[l] = next((e.text for e in ET.parse(p).getroot() if e.get("name") == name), None) if os.path.exists(p) else None
    if any(cur.values()):
        units.append(("res", "apps/android/app/src/main/res/values-<q>/strings.xml", name, en, cur, "Android resource " + name, False))

def where_of(u):
    layer, _, k, en, *_ = u
    if layer == "wear": return "apps/android/wear (Wear OS)"
    if layer == "plist": return u[1] + " (system permission/usage text)"
    if layer == "res": return "apps/android settings (language picker)"
    return where.get(k) or where.get(en if isinstance(en, str) else k) or "(not found in source: dynamic or shared)"

units.sort(key=lambda u: (where_of(u), u[2].lower()))
index = {}
for n, u in enumerate(units, 1):
    index[f"{u[0]}-{n}"] = {"layer": u[0], "file": u[1], "key": u[2]}
json.dump(index, open(os.path.join(here, "index.json"), "w"), ensure_ascii=False, indent=1)

stats = defaultdict(int)
for l in LANGS:
    items = []
    for n, u in enumerate(units, 1):
        layer, f, k, en, cur, note, reviewed = u
        c = cur.get(l)
        if c is None or c == {}: continue
        it = {"id": f"{layer}-{n}", "en": en, "cur": c, "where": where_of(u)}
        if note: it["note"] = note
        if reviewed: it["reviewed"] = True
        items.append(it); stats[layer] += 1
    d = os.path.join(here, "packets", l); os.makedirs(d, exist_ok=True)
    for f in glob.glob(d + "/*.json"): os.remove(f)
    for i in range(0, len(items), CHUNK):
        json.dump(items[i:i+CHUNK], open(f"{d}/chunk-{i//CHUNK+1:02d}.json", "w"), ensure_ascii=False, indent=1)
print({k: v // len(LANGS) for k, v in stats.items()}, "items/lang:", sum(stats.values()) // len(LANGS), "chunks/lang:", len(os.listdir(d)))
