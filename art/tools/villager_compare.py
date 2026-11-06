"""Before/after comparison images for the villager report: each pair stacked side by side (or top and
bottom with --vertical), saved as JPG. Each picture may be file.png or file.png@x,y,w,h (a crop of its own);
--crop=x,y,w,h crops every picture.

Runs on Blender's Python (numpy + OpenImageIO, no install needed):
"C:/Program Files/Blender Foundation/Blender 5.2/5.2/python/bin/python.exe" art/tools/villager_compare.py \
    OUT.jpg BEFORE.png AFTER.png [BEFORE2.png AFTER2.png ...] [--vertical] [--crop=x,y,w,h] [--width=W] [--height=H]
"""
import sys

import numpy as np
import OpenImageIO as oiio


def load(spec, crop):
    path, _, own = spec.partition("@")
    a = oiio.ImageBuf(path).get_pixels(oiio.FLOAT)[..., :3].astype(np.float32)
    box = tuple(int(v) for v in own.split(",")) if own else crop
    if box:
        x, y, w, h = box
        a = a[y:y + h, x:x + w]
    return a


def resize(a, w, h):
    if a.shape[0] == h and a.shape[1] == w:
        return a
    src = oiio.ImageBuf(oiio.ImageSpec(a.shape[1], a.shape[0], 3, oiio.FLOAT))
    src.set_pixels(oiio.ROI(0, a.shape[1], 0, a.shape[0]), a)
    dst = oiio.ImageBufAlgo.resize(src, filtername="lanczos3", roi=oiio.ROI(0, w, 0, h, 0, 1, 0, 3))
    return np.clip(dst.get_pixels(oiio.FLOAT).astype(np.float32), 0, 1)


args = [a for a in sys.argv[1:] if not a.startswith("--")]
opts = dict(a[2:].partition("=")[::2] for a in sys.argv[1:] if a.startswith("--"))
out, pics = args[0], args[1:]
crop = tuple(int(v) for v in opts["crop"].split(",")) if "crop" in opts else None
GAP = 8
BG = 20 / 255
rows = []
for b, a in zip(pics[0::2], pics[1::2]):
    ib, ia = load(b, crop), load(a, crop)
    h = ib.shape[0]
    if "vertical" in opts:
        w = ib.shape[1]
        ia = resize(ia, w, round(ia.shape[0] * w / ia.shape[1]))
        rows.append(np.vstack([ib, np.full((GAP, w, 3), BG, np.float32), ia]))
    else:
        ia = resize(ia, round(ia.shape[1] * h / ia.shape[0]), h)
        rows.append(np.hstack([ib, np.full((h, GAP, 3), BG, np.float32), ia]))
W = max(r.shape[1] for r in rows)
rows = [np.hstack([r, np.full((r.shape[0], W - r.shape[1], 3), BG, np.float32)]) if r.shape[1] < W else r for r in rows]
parts = []
for i, r in enumerate(rows):
    if i:
        parts.append(np.full((GAP, W, 3), BG, np.float32))
    parts.append(r)
sheet = np.vstack(parts)
if "width" in opts:
    w = int(opts["width"])
    sheet = resize(sheet, w, round(sheet.shape[0] * w / sheet.shape[1]))
if "height" in opts:
    h = int(opts["height"])
    sheet = resize(sheet, round(sheet.shape[1] * h / sheet.shape[0]), h)
spec = oiio.ImageSpec(sheet.shape[1], sheet.shape[0], 3, oiio.UINT8)
spec.attribute("Compression", "jpeg:88")
buf = oiio.ImageBuf(spec)
buf.set_pixels(oiio.ROI(0, sheet.shape[1], 0, sheet.shape[0]), (np.clip(sheet, 0, 1) * 255 + 0.5).astype(np.uint8))
buf.write(out)
print("wrote", out, sheet.shape[1], "x", sheet.shape[0])
