#!/usr/bin/env bash
# Render the Vox.md Play plates of one language folder (served at http://127.0.0.1:8765/<lang>/) to PNGs.
# usage: render.sh <lang>   -> out/<lang>/{phone,tablet-7,tablet-10}/0N.png and feature-graphic-1024x500.png
set -euo pipefail
lang=$1
here=$(cd "$(dirname "$0")" && pwd)
out="$here/out/$lang"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
mkdir -p "$out/phone" "$out/tablet-7" "$out/tablet-10"
shot() { # file width height dest
  rm -f "$4"
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --user-data-dir="$here/.chrome-$lang" --window-size="$2,$3" --virtual-time-budget=15000 \
    --screenshot="$4" "http://127.0.0.1:8765/$lang/$1.dc.html" >/dev/null 2>&1 || true
  # Chrome sometimes crashes on teardown after writing the file; the file is what counts.
  [[ -s "$4" ]] || { echo "render failed: $1" >&2; exit 1; }
  # Play rejects alpha channels; flatten to RGB.
  sips -s format png -s formatOptions default "$4" --out "$4" >/dev/null
  python3 - "$4" <<'PY'
import sys, struct, zlib
p = sys.argv[1]; d = open(p, 'rb').read()
w, h, bit, ct = struct.unpack('>IIBB', d[16:26])
print(f"{p.split('/out/')[1]}: {w}x{h} colortype={ct}")
PY
}
i=0; for f in Phone01Capture Phone02Private Phone03Presets Phone04Keyboard Phone05Anywhere Phone06Share Phone07History; do
  i=$((i+1)); shot "$f" 1080 1920 "$out/phone/0$i.png"; done
i=0; for f in Tab7Capture Tab7History Tab7Dark; do i=$((i+1)); shot "$f" 1920 1200 "$out/tablet-7/0$i.png"; done
i=0; for f in Tab10Capture Tab10History Tab10Dark; do i=$((i+1)); shot "$f" 2560 1600 "$out/tablet-10/0$i.png"; done
shot FeatureGraphic 1024 500 "$out/feature-graphic-1024x500.png"
