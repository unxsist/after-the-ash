"""The concept turnaround next to the model (front, side, back renders), one sheet at a common height.

    uv run --with pillow python art/tools/heroine_compare.py OUT.jpg FRONT.jpg SIDE.jpg BACK.jpg [--crop 0.30]

Each render is cropped to its middle (--crop: the share of the width kept) so the figures sit as close
as the concept's.
"""
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
CONCEPT = os.path.join(ROOT, "art", "inbox", "heroine_concept", "heroine_turnaround.png")

args = sys.argv[1:]
crop = 0.30
if "--crop" in args:
    i = args.index("--crop")
    crop = float(args[i + 1])
    del args[i:i + 2]
out, renders = args[0], args[1:]
H = 640
concept = Image.open(CONCEPT).convert("RGB")
concept = concept.resize((int(concept.width * H / concept.height), H), Image.LANCZOS)
tiles = []
for path in renders:
    im = Image.open(path).convert("RGB")
    w = int(im.width * crop)
    x0 = (im.width - w) // 2
    im = im.crop((x0, 0, x0 + w, im.height))
    tiles.append(im.resize((int(im.width * H / im.height), H), Image.LANCZOS))
gap = 12
W = concept.width + gap + sum(t.width for t in tiles)
sheet = Image.new("RGB", (W, H + 34), (24, 24, 28))
sheet.paste(concept, (0, 34))
x = concept.width + gap
for t in tiles:
    sheet.paste(t, (x, 34))
    x += t.width
d = ImageDraw.Draw(sheet)
d.text((10, 10), "concept (GPT image)", fill=(220, 220, 220))
d.text((concept.width + gap + 10, 10), "model in Godot: front, side, back", fill=(220, 220, 220))
sheet.save(out, quality=90)
print(out, sheet.size)
