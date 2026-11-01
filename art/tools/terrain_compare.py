#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow"]
# ///
"""Before/after sheets for the terrain part.

  uv run art/tools/terrain_compare.py BEFORE_DIR AFTER_DIR OUT_DIR [--label=TEXT] [name ...]

Pairs the JPGs with the same name in BEFORE_DIR and AFTER_DIR (shots from game/src/dev/terrain_test.gd) and
writes OUT_DIR/compare_<name>.jpg: before on the left, after on the right, labelled.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


def font(size):
    try:
        return ImageFont.load_default(size)
    except TypeError:
        return ImageFont.load_default()


def main():
    before, after, out = (Path(a) for a in sys.argv[1:4])
    rest = sys.argv[4:]
    label = next((a.split("=", 1)[1] for a in rest if a.startswith("--label=")), "after")
    names = [a for a in rest if not a.startswith("--")] or sorted(p.stem for p in after.glob("*.jpg") if (before / p.name).exists())
    out.mkdir(parents=True, exist_ok=True)
    for name in names:
        a = Image.open(before / f"{name}.jpg").convert("RGB")
        b = Image.open(after / f"{name}.jpg").convert("RGB").resize(a.size, Image.LANCZOS)
        w, h = a.size
        sheet = Image.new("RGB", (w * 2 + 8, h), (20, 20, 22))
        sheet.paste(a, (0, 0))
        sheet.paste(b, (w + 8, 0))
        d = ImageDraw.Draw(sheet)
        for x, text in ((14, f"before  {name}"), (w + 22, label)):
            d.text((x, 10), text, fill=(255, 255, 255), font=font(26), stroke_width=2, stroke_fill=(0, 0, 0))
        sheet.save(out / f"compare_{name}.jpg", quality=86)
        print(out / f"compare_{name}.jpg")


if __name__ == "__main__":
    main()
