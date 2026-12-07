#!/usr/bin/env python3
"""Turn an exported iPhone screenshot run into the website's WebP screens.

    website-screens.py <export-dir> <lang> [<web-public-screens-dir>]

<export-dir> is a renamed export of PhoneScreenshotTests (the
iphone-6.3-screenshots-<lang> artifact, or build/all63 after
rename-screenshots.py). <lang> is en, nl, de or es. The web dir defaults to
../pickhour-web/public/screens next to this repo.

English goes to screens/ and screens/dark/, other languages to
screens/<lang>/ and screens/dark/<lang>/. Each image is scaled to 600 px
wide (the site's size; the phone frame does the rest) and saved as WebP.
A capture missing from the export is reported and skipped, so a partial
run still updates what it has. Needs Pillow with WebP (pip install pillow).
"""
import pathlib
import sys

from PIL import Image

WIDTH = 600
QUALITY = 82

# site file -> (light capture, dark capture), by the names the tests give.
SCREENS = {
    "iphone-best-now": ("60-website-best-now", "61-website-best-now-dark"),
    "iphone-map": ("62-website-map", "63-website-map-dark"),
    "iphone-saved": ("64-website-saved", "65-website-saved-dark"),
    "iphone-plan": ("66-website-plan", "67-website-plan-dark"),
    "iphone-plan-guests": ("66-website-plan-guests", "67-website-plan-dark-guests"),
    "iphone-spot": ("21-spot-detail", "52-dark-spot"),
    "iphone-week": ("42-marketing-week", "56-dark-week"),
    "iphone-why": ("43-marketing-why", "57-dark-why"),
    "iphone-night": ("10-best-now-night", "53-dark-night"),
    "iphone-getaways": ("17-getaways", "54-dark-getaways"),
}


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    src = pathlib.Path(sys.argv[1])
    lang = sys.argv[2]
    if lang not in ("en", "nl", "de", "es"):
        print(f"unknown language {lang!r}: en, nl, de or es")
        return 2
    web = (pathlib.Path(sys.argv[3]) if len(sys.argv) > 3
           else pathlib.Path(__file__).resolve().parents[2] / "pickhour-web/public/screens")
    light_dir = web if lang == "en" else web / lang
    dark_dir = web / "dark" if lang == "en" else web / "dark" / lang

    written, missing = 0, []
    for site_name, captures in SCREENS.items():
        for capture, out_dir in zip(captures, (light_dir, dark_dir)):
            png = src / f"{capture}.png"
            if not png.exists():
                missing.append(capture)
                continue
            image = Image.open(png).convert("RGB")
            height = round(image.height * WIDTH / image.width)
            image = image.resize((WIDTH, height), Image.LANCZOS)
            out_dir.mkdir(parents=True, exist_ok=True)
            out = out_dir / f"{site_name}.webp"
            image.save(out, "WEBP", quality=QUALITY, method=6)
            written += 1
            print(f"{png.name} -> {out}")
    print(f"{written} screens written")
    if missing:
        print("missing from the export: " + ", ".join(missing))
    return 0


if __name__ == "__main__":
    sys.exit(main())
