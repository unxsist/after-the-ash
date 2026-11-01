# /// script
# dependencies = ["pillow"]
# ///
"""Before/after comparison images for the villager report: each pair stacked side by side (or top and
bottom with --vertical), saved as JPG.

uv run art/tools/villager_compare.py OUT.jpg BEFORE.png AFTER.png [BEFORE2.png AFTER2.png ...] [--vertical]
    [--crop=x,y,w,h] [--width=W]
"""
import sys

from PIL import Image

args = [a for a in sys.argv[1:] if not a.startswith("--")]
opts = dict(a[2:].partition("=")[::2] for a in sys.argv[1:] if a.startswith("--"))
out, pics = args[0], args[1:]
crop = tuple(int(v) for v in opts["crop"].split(",")) if "crop" in opts else None
rows = []
for b, a in zip(pics[0::2], pics[1::2]):
    ims = [Image.open(p).convert("RGB") for p in (b, a)]
    if crop:
        x, y, w, h = crop
        ims = [im.crop((x, y, x + w, y + h)) for im in ims]
    w, h = ims[0].size
    gap = 8
    if "vertical" in opts:
        row = Image.new("RGB", (w, h * 2 + gap), (20, 20, 20))
        row.paste(ims[0], (0, 0))
        row.paste(ims[1].resize((w, h)), (0, h + gap))
    else:
        row = Image.new("RGB", (w * 2 + gap, h), (20, 20, 20))
        row.paste(ims[0], (0, 0))
        row.paste(ims[1].resize((w, h)), (w + gap, 0))
    rows.append(row)
W = max(r.size[0] for r in rows)
H = sum(r.size[1] for r in rows) + 8 * (len(rows) - 1)
sheet = Image.new("RGB", (W, H), (20, 20, 20))
y = 0
for r in rows:
    sheet.paste(r, (0, y))
    y += r.size[1] + 8
if "width" in opts:
    w = int(opts["width"])
    sheet = sheet.resize((w, round(H * w / W)), Image.LANCZOS)
sheet.save(out, quality=88)
print("wrote", out, sheet.size)
