# Rendering localized Play graphics from the design canvas

`../graphics/locales/<locale>/` holds each Play language's feature graphic and phone/tablet screenshots,
rendered from the English **Vox.md — Google Play** design canvas by replacing text snippets.

- `catalogs/catalog-en.json`: every visible English string (headlines, taglines, stickers, mock app UI,
  sample notes) as an exact snippet of a canvas file, plus the few script keys that change with them.
- `catalogs/catalog-<locale>.json`: the same list with each translation in `t`. Mock app labels use the app's
  own strings where they are correct; the app's machine-translated strings were replaced where they were wrong.
  The ar and ur catalogs also inject small layout fixes for right-to-left text.
- `apply.py <locale> catalogs/catalog-<locale>.json` → `<locale>/`; `render.sh <locale>` →
  `out/<locale>/{phone,tablet-7,tablet-10}/0N.png` and `feature-graphic-1024x500.png` (RGB, no alpha).

## Run

1. Copy this folder outside the repo. Download the canvas files (`*.dc.html` and the runtime as `support.js`)
   into `en/`, and serve the folder: `python3 -m http.server 8765 --bind 127.0.0.1 &`.
2. Check the canvas still matches: `./render.sh en` should reproduce `../graphics/` exactly.
3. `python3 apply.py <locale> catalogs/catalog-<locale>.json && ./render.sh <locale>`, look at every image,
   then copy `out/<locale>/` into `../graphics/locales/<locale>/` (screenshots go under `screenshots/`).

If the canvas text changes, `apply.py` names every catalog entry whose English snippet no longer matches.
