#!/usr/bin/env python3
"""Fails if the START SEQUENCE of the android-thumb-rail*.yaml e2e tests differ (e2e tests cannot share fragments)."""
import glob, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
END = "  - await: { idle: true }\n"
blocks = {}
for path in sorted(glob.glob(str(root / ".argent/e2e/android-thumb-rail*.yaml"))):
    text = Path(path).read_text()
    start = text.find("  - launch: md.vox.android\n")
    if start < 0:
        sys.exit(f"{path}: no launch step")
    end = text.index(END, text.index("seed=e2e", start)) + len(END)
    blocks[Path(path).name] = text[start:end]
if not blocks or len(set(blocks.values())) != 1:
    sys.exit("android-thumb-rail e2e start sequences differ: " + ", ".join(blocks))
print(f"thumb-rail e2e start sequences identical in {len(blocks)} tests")
