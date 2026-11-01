"""Tiles images into one contact sheet (for reviewing animation frames side by side).

    uv run --with pillow python art/tools/heroine_sheet.py OUT.jpg [--cols N] [--width W] IMG...
"""
import sys

from PIL import Image

args = sys.argv[1:]
out = args.pop(0)
cols = 4
width = 360
while args and args[0].startswith("--"):
    k = args.pop(0)
    v = int(args.pop(0))
    if k == "--cols":
        cols = v
    elif k == "--width":
        width = v
ims = [Image.open(p).convert("RGB") for p in args]
h = int(width * ims[0].height / ims[0].width)
rows = (len(ims) + cols - 1) // cols
sheet = Image.new("RGB", (cols * width, rows * h), (20, 20, 24))
for i, im in enumerate(ims):
    sheet.paste(im.resize((width, h), Image.LANCZOS), ((i % cols) * width, (i // cols) * h))
sheet.save(out, quality=90)
print(out, sheet.size)
