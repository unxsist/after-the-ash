# Mean colour and area of an object against a plain background (asset_view looking down, ground only): blender -b --python obj_means.py -- a.jpg b.jpg ...
# Background = the median of the picture's border; object = pixels more than 0.1 away from it. Works for any colour (lod_means.py only sees green).
import sys
import numpy as np
import bpy

for path in sys.argv[sys.argv.index("--") + 1:]:
    im = bpy.data.images.load(path)
    W, H = im.size
    p = np.empty(W * H * 4, np.float32)
    im.pixels.foreach_get(p)
    p = p.reshape(H, W, 4)[..., :3]
    border = np.concatenate([p[:8].reshape(-1, 3), p[-8:].reshape(-1, 3), p[:, :8].reshape(-1, 3), p[:, -8:].reshape(-1, 3)])
    bg = np.median(border, 0)
    m = np.linalg.norm(p - bg, axis=-1) > 0.1
    c = p[m]
    lum = c @ np.array((0.2126, 0.7152, 0.0722), np.float32)
    print("OBJ", path.replace("\\", "/").split("/")[-1], "mean", c.mean(0).round(3).tolist(), "lum", round(float(lum.mean()), 3), "px", int(m.sum()))
