# Sharpness of a crop: mean squared Laplacian of the luminance. blender -b --python sharp.py -- file.jpg x y w h [more files with the same crop]. Pass absolute paths (Blender resolves relative ones against its own folder).
import sys
import numpy as np
import bpy
a = sys.argv[sys.argv.index("--") + 1:]
coords = [int(v) for v in a[-4:]]
x, y, w, h = coords
for path in a[:-4]:
    im = bpy.data.images.load(path)
    W, H = im.size
    p = np.empty(W * H * 4, np.float32)
    im.pixels.foreach_get(p)
    p = p.reshape(H, W, 4)[::-1]
    c = p[y:y + h, x:x + w, :3]
    l = c @ np.array((0.2126, 0.7152, 0.0722), np.float32)
    lap = -4 * l[1:-1, 1:-1] + l[:-2, 1:-1] + l[2:, 1:-1] + l[1:-1, :-2] + l[1:-1, 2:]
    print(f"SHARP {path.split(chr(92))[-1].split('/')[-1]}: laplacian energy {float((lap * lap).mean()) * 1e4:.2f}, luma mean {float(l.mean()):.3f}, std {float(l.std()):.3f}")
