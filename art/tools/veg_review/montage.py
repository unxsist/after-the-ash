# blender -b --python montage.py -- out.jpg cols cellw file1 [label=]file2 ... : a labelled contact sheet
import sys, os
import numpy as np
sys.path.insert(0, "art/blender")
import bpy
from lib import img
a = sys.argv[sys.argv.index("--") + 1:]
out, cols, cw = a[0], int(a[1]), int(a[2])
items = []
for f in a[3:]:
    if "=" in f and not os.path.exists(f):
        lab, f = f.split("=", 1)
    else:
        lab = os.path.basename(f)[:46]
    items.append((lab, f))
ims = [img.load(f)[..., :3] for _, f in items]
ch = int(cw * ims[0].shape[0] / ims[0].shape[1])
rows = (len(ims) + cols - 1) // cols
sheet = np.zeros((rows * ch, cols * cw, 3), np.float32)
for i, ((lab, f), m) in enumerate(zip(items, ims)):
    r = img.resize(m, cw, ch, "box")
    y, x = (i // cols) * ch, (i % cols) * cw
    sheet[y:y + ch, x:x + cw] = r[..., :3]
    img.text(sheet, x + 6, y + 6, lab, (1, 1, 0.6), 2)
img.save_jpg(out, sheet, 80)  # (decision 10: quality 80)
print("montage", out)
