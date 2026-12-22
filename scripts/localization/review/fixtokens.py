#!/usr/bin/env python3
"""Repair protected-token mismatches reported by the repo audit, in fixes/<lang>/*.json.
usage: fixtokens.py <audit.json>   (prints what it could not repair)"""
import json, glob, os, re, sys, collections
here = os.path.dirname(os.path.abspath(__file__))
index = json.load(open(f"{here}/index.json"))
bykey = {(v["file"], v["key"]): k for k, v in index.items() if v["layer"] in ("ios", "kb", "plist")}
files = {}
def fixfile(lang, iid):
    for f in glob.glob(f"{here}/fixes/{lang}/chunk-*.json"):
        if f not in files: files[f] = json.load(open(f))
        if iid in files[f]: return f
left = []
for e in json.load(open(sys.argv[1]))["errors"]:
    iid = bykey.get((e["catalog"], e["key"])); lang = e["locale"]
    f = fixfile(lang, iid) if iid else None
    if not f: left.append((lang, iid, e["key"][:60], "not from a fix")); continue
    val = files[f][iid]
    if isinstance(val, dict): left.append((lang, iid, e["key"][:60], "plural")); continue
    s, v = collections.Counter(e["source_tokens"]), collections.Counter(e["value_tokens"])
    new = val
    if v["Apple Watch"] > s["Apple Watch"]:
        new = new.replace("Apple Watch", "Watch")
    if v["SF Symbols"] > s["SF Symbols"]:
        new = new.replace("SF Symbols", "SF Symbol")
    for t in s:
        if t.startswith("[[") and v[t] < s[t]:
            new = re.sub(r"\[\[[^\]]*\]\]", t, new, count=1)
    if s["⌥Space"] > v["⌥Space"]:
        new = re.sub(r"⌥\s?[^\s,.;:)»”\"]+", "⌥Space", new, count=1)
    if s.get("%@") and v.get("%1$@") and "%2$@" in new and new.index("%1$@") < new.index("%2$@"):
        new = new.replace("%1$@", "%@").replace("%2$@", "%@")
    if new != val:
        files[f][iid] = new
    else:
        left.append((lang, iid, e["key"][:70], dict(s - v), dict(v - s), val[:90]))
for f, d in files.items():
    json.dump(d, open(f, "w"), ensure_ascii=False, indent=1)
for x in left: print(x)
print("unrepaired:", len(left))
