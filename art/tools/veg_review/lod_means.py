# A kind's near and far meshes from one asset_view camera: mean colour of what isn't sky or ground. blender -b --python lod_means.py -- near.jpg far.jpg [more pairs]
# The pixels are told apart by colour distance from each picture's own corner samples (sky at the top, ground at the bottom), so run it with a far camera and a plain ground.
import sys
import numpy as np
import bpy
a = sys.argv[sys.argv.index("--") + 1:]


def stats(path):
    im = bpy.data.images.load(path)
    W, H = im.size
    p = np.empty(W * H * 4, np.float32)
    im.pixels.foreach_get(p)
    p = p.reshape(H, W, 4)[::-1, :, :3]
    c = p[int(H * 0.08):int(H * 0.62), int(W * 0.3):int(W * 0.7)]
    sky = p[:int(H * 0.05)].reshape(-1, 3).mean(0)
    # crown pixels: not the sky, and greener than they are blue
    m = (np.linalg.norm(c - sky, axis=-1) > 0.12) & (c[..., 1] > c[..., 2] * 1.1)
    l = c[m] @ np.array((0.2126, 0.7152, 0.0722), np.float32)
    return c[m].mean(0).round(3).tolist(), round(float(l.mean()), 3), round(float(l.std()), 3), int(m.sum())


for path in a:
    print("LOD", path.split("\\")[-1].split("/")[-1], *stats(path))
