# /// script
# dependencies = ["pillow"]
# ///
"""Side-by-side comparison sheet for the village report: images in a row, each scaled to the same
height, with a caption strip under each.

uv run art/tools/village_compare.py out.jpg "caption|path" "caption|path" ... [--height=432]
"""
import sys

from PIL import Image, ImageDraw, ImageFont

args = [a for a in sys.argv[1:] if not a.startswith("--")]
height = int(next((a.split("=")[1] for a in sys.argv if a.startswith("--height=")), "432"))
out, items = args[0], [a.split("|", 1) for a in args[1:]]
tiles = []
for cap, path in items:
    im = Image.open(path).convert("RGB")
    im = im.resize((int(im.width * height / im.height), height), Image.LANCZOS)
    tiles.append((cap, im))
pad, strip = 8, 34
W = sum(t.width for _, t in tiles) + pad * (len(tiles) + 1)
H = height + strip + pad * 2
sheet = Image.new("RGB", (W, H), (18, 18, 20))
draw = ImageDraw.Draw(sheet)
try:
    font = ImageFont.truetype("DejaVuSans.ttf", 20)
except OSError:
    font = ImageFont.load_default()
x = pad
for cap, im in tiles:
    sheet.paste(im, (x, pad))
    draw.text((x + 6, pad + height + 6), cap, fill=(225, 220, 205), font=font)
    x += im.width + pad
sheet.save(out, quality=88)
print(out, sheet.size)
