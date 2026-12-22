#!/usr/bin/env python3
"""Validate fixes/<lang>/chunk-NN.json against packets/<lang>/.

usage: check.py <lang> [chunk-NN]     exit 1 on errors; warnings are printed but allowed.
A fix file maps item id -> new text (or {category: text} for plurals). Only changed items need listing.
"""
import glob, json, os, re, sys
here = os.path.dirname(os.path.abspath(__file__))
FMT = re.compile(r"%(?:(\d+)\$)?[-+# 0,(']*\d*(?:\.\d+)?(lld|llu|ld|lu|hhd|@|d|i|u|s|f|g|e|x|c|%)")
KIND = {"lld": "i", "llu": "i", "ld": "i", "lu": "i", "hhd": "i", "d": "i", "i": "i", "u": "i", "x": "i", "c": "i",
        "@": "o", "s": "o", "f": "f", "g": "f", "e": "f"}
PROTECTED = ("Vox.md", "whisper.cpp", "Whisper", "Parakeet", "Apple Speech", "Apple Intelligence", "Foundation Models",
             "FluidAudio", "CoreML", "Obsidian", "Markdown", "App Store", "Apple Watch", "iPhone", "iPad", "macOS",
             "watchOS", "iOS", "Android", "Google Play", "Wear OS", "M4A", "WAV", "TXT", "JSON", "YAML", "SF Symbols",
             "ZenQuotes", "Cmd-Tab", "http://", "https://")
TOKENS = ("\n", "**", "`", "[[", "]]", "{{", "}}", "{", "}", "](", "<", ">")

def sig(s):
    out, n = set(), 0
    for m in FMT.finditer(s):
        if m.group(2) == "%": continue
        n += 1
        out.add((int(m.group(1)) if m.group(1) else n, KIND[m.group(2)]))
    return out

def problems(en, cur, new):
    errs, warns = [], []
    if not new.strip(): return ["empty"], []
    if sig(new) != sig(en) and sig(new) != sig(cur):
        errs.append(f"placeholders {sorted(sig(new))} != English {sorted(sig(en))}")
    for t in TOKENS:
        if new.count(t) != en.count(t) and new.count(t) != cur.count(t):
            (errs if t in ("\n", "**", "`", "[[", "]]", "{{", "}}") else warns).append(f"token {t!r}: {new.count(t)} vs English {en.count(t)}")
    for p in PROTECTED:
        if p in en and p not in new:
            (errs if p in cur else warns).append(f"protected term {p!r} missing")
    if new != new.strip() and cur == cur.strip(): warns.append("leading/trailing whitespace")
    return errs, warns

def main():
    lang = sys.argv[1]; only = sys.argv[2] if len(sys.argv) > 2 else None
    items = {}
    for f in sorted(glob.glob(f"{here}/packets/{lang}/chunk-*.json")):
        for it in json.load(open(f)): items[it["id"]] = (os.path.basename(f)[:-5], it)
    nerr = nwarn = nfix = 0
    files = sorted(glob.glob(f"{here}/fixes/{lang}/chunk-*.json"))
    for f in files:
        chunk = os.path.basename(f)[:-5]
        if only and chunk != only: continue
        try: fixes = json.load(open(f))
        except Exception as e: print(f"ERROR {chunk}: not valid JSON: {e}"); nerr += 1; continue
        for iid, new in fixes.items():
            if iid not in items: print(f"ERROR {chunk} {iid}: unknown id"); nerr += 1; continue
            c, it = items[iid]
            if c != chunk: print(f"WARN  {chunk} {iid}: belongs to {c}")
            nfix += 1
            en, cur = it["en"], it["cur"]
            if isinstance(cur, dict):
                if not isinstance(new, dict) or set(new) != set(cur):
                    print(f"ERROR {iid}: plural needs exactly categories {sorted(cur)}"); nerr += 1; continue
                pairs = [((en.get(k) or en.get("other")), cur[k], new[k]) for k in cur]
            else:
                if not isinstance(new, str): print(f"ERROR {iid}: expected a string"); nerr += 1; continue
                pairs = [(en, cur, new)]
            for e, cu, nw in pairs:
                errs, warns = problems(e, cu, nw)
                for x in errs: print(f"ERROR {iid}: {x}  | en={e!r} new={nw!r}"); nerr += 1
                for x in warns: print(f"WARN  {iid}: {x}  | new={nw!r}"); nwarn += 1
    done = {os.path.basename(f)[:-5] for f in files}
    todo = sorted({c for c, _ in items.values()} - done)
    print(f"{lang}: {nfix} fixes in {len(done)} chunk files, {nerr} errors, {nwarn} warnings; chunks not done: {todo or 'none'}")
    sys.exit(1 if nerr else 0)

main()
