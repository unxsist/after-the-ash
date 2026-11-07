"""Meshy textures prepared for the game without losing quality.

Meshy bakes each model into tightly packed atlases: hundreds of small pieces with a few texels of padding and
black (unused) space between them. Halving them or saving the normal map as JPEG streaked every seam and
brought the low-poly facets back as crinkles. So:

  - full resolution, as Meshy made them;
  - every texel no triangle uses takes the colour of the nearest used one (the triangles are drawn into a mask
    in texture space), so mipmaps never blend black or a far piece into a seam at a distance;
  - the normal map lossless (PNG), the colour map JPEG at quality 95 (pieces padded, so its chroma blocks stay
    inside one piece's colour).
"""
import numpy as np
from scipy import ndimage


def used_mask(uv, tris, w, h, grow=2):
    """The texels the triangles cover (grown a little), row 0 at the bottom (Blender's pixel order).
    uv: (N, 2) per vertex, tris: (T, 3)."""
    mask = np.zeros((h, w), bool)
    pts_all = uv * np.array([w, h])
    for t in tris:
        a, b, c = pts_all[t[0]], pts_all[t[1]], pts_all[t[2]]
        x0, y0 = np.floor(np.minimum(np.minimum(a, b), c)).astype(int)
        x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, w - 1), min(y1, h - 1)
        if x1 < x0 or y1 < y0:
            continue
        d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(d) < 1e-9:
            mask[y0:y1 + 1, x0:x1 + 1] = True
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        w1 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / d
        w2 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / d
        mask[y0:y1 + 1, x0:x1 + 1] |= (w1 >= -0.02) & (w2 >= -0.02) & (w1 + w2 <= 1.02)
    if grow:
        mask = ndimage.binary_dilation(mask, iterations=grow)
    return mask


def fill(px, mask):
    """Every texel outside the mask takes the nearest texel inside it."""
    if mask.all() or not mask.any():
        return px
    idx = ndimage.distance_transform_edt(~mask, return_distances=False, return_indices=True)
    return px[idx[0], idx[1]]
