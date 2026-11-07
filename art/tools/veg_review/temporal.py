# Crawl between shots of one camera: mean absolute luma change between consecutive pictures, in a crop, and the share of pixels that changed visibly.
# blender -b --python temporal.py -- x y w h a.jpg b.jpg c.jpg ... (absolute paths: Blender resolves relative ones against its own folder)
import sys
import numpy as np
import bpy
a = sys.argv[sys.argv.index("--") + 1:]
x, y, w, h = [int(v) for v in a[:4]]


def luma(path):
    im = bpy.data.images.load(path)
    W, H = im.size
    p = np.empty(W * H * 4, np.float32)
    im.pixels.foreach_get(p)
    p = p.reshape(H, W, 4)[::-1, :, :3]
    return p[y:y + h, x:x + w] @ np.array((0.2126, 0.7152, 0.0722), np.float32)


ims = [luma(p) for p in a[4:]]
d = [np.abs(ims[i + 1] - ims[i]) for i in range(len(ims) - 1)]
print("CRAWL", a[4].split("\\")[-1][:44], "mean change", round(float(np.mean([v.mean() for v in d])), 4), "pixels over 0.05:", round(float(np.mean([(v > 0.05).mean() for v in d])) * 100, 2), "% (", len(d), "steps )")
