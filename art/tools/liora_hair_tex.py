"""Liora's hair textures (2026-11-07 polish) from GPT image (liora_braid.prompt -> art/inbox/liora_hair_cards/, art/inbox/liora_braid/), both painted on pure chroma green:

- liora_hair_cards.png (RGBA, 1024): eight locks, one per eighth of the width, root at the top edge. The green is keyed
  out (C = a H + (1 - a) G, with the hair's own green excess), the colour unmixed and grown into the transparent texels
  (so mipmaps and filtering never pull green or black into the edges).
- liora_braid.png (RGBA, 512 x 1024): one vertical repeat of the plait (the period found by autocorrelation), keyed the
  same way, and liora_braid_flow.png: the strands' direction in the image (RG = x, y as 0.5 + 0.5 d, from the
  structure tensor of its luminance), for the strand highlight along the plait's lobes.

Runs with numpy, scipy and PIL (Blender's own Python on the small machine):
    ~/.local/opt/blender-*/4.5/python/bin/python3.11 art/tools/liora_hair_tex.py
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
INBOX = os.path.join(ROOT, "art", "inbox")
DST = os.path.join(ROOT, "game", "assets", "textures", "heroine")
# The hair's own green excess (g - max(r, b)) at full coverage: the brown locks are slightly below zero.
HAIR_EXCESS = -0.06


def load(path):
    return np.asarray(Image.open(path).convert("RGB")).astype(np.float32) / 255.0


def key_green(rgb):
    e = rgb[..., 1] - np.maximum(rgb[..., 0], rgb[..., 2])
    a = np.clip((1.0 - e) / (1.0 - HAIR_EXCESS), 0.0, 1.0)
    # (pure background reads a little above zero through the JPEG-like noise of the image: cut it)
    a = np.clip((a - 0.04) / 0.96, 0.0, 1.0)
    am = np.maximum(a, 0.05)[..., None]
    h = rgb.copy()
    h[..., 1] = rgb[..., 1] - (1.0 - a)
    h = h / am
    # no green spill left on brown hair (its green is about 0.6 of its red; olive fine hairs read green)
    h[..., 1] = np.minimum(h[..., 1], h[..., 0] * 0.68)
    return np.dstack([np.clip(h, 0, 1), a])


def bleed(rgba):
    """Colour of the transparent texels: the nearest well-covered texel's."""
    solid = rgba[..., 3] > 0.5
    _, (iy, ix) = ndimage.distance_transform_edt(~solid, return_indices=True)
    out = rgba.copy()
    out[..., :3] = np.where(solid[..., None], rgba[..., :3], rgba[iy, ix, :3])
    # thin hairs keep their own colour where it is reliable
    part = (rgba[..., 3] > 0.15) & ~solid
    out[part, :3] = rgba[part, :3] * 0.5 + out[part, :3] * 0.5
    return out


def resize(rgba, w, h):
    """Premultiplied resize (the colour of a texel counts by its coverage)."""
    pm = rgba.copy()
    pm[..., :3] *= pm[..., 3:4]
    chans = [np.asarray(Image.fromarray(pm[..., c]).resize((w, h), Image.LANCZOS)) for c in range(4)]
    out = np.clip(np.stack(chans, -1), 0, 1)
    out[..., :3] /= np.maximum(out[..., 3:4], 1e-4)
    return np.clip(out, 0, 1)


def save(arr, name):
    a = np.clip(np.round(arr * 255.0), 0, 255).astype(np.uint8)
    Image.fromarray(a, "RGBA" if a.shape[2] == 4 else "RGB").save(os.path.join(DST, name), optimize=True)
    print("saved", name, a.shape)


def hair_cards():
    rgba = key_green(load(os.path.join(INBOX, "liora_hair_cards", "liora_hair_cards.png")))
    rgba = resize(rgba, 1024, 1024)
    rgba = bleed(rgba)
    # each column's lock: where its coverage ends (the card's tip is mapped there)
    w = rgba.shape[1] // 8
    for c in range(8):
        col = rgba[:, c * w:(c + 1) * w, 3]
        rows = np.nonzero(col.max(1) > 0.3)[0]
        cols = np.nonzero(col.max(0) > 0.3)[0]
        print("  lock %d: rows %d..%d, columns %d..%d of %d" % (c, rows.min(), rows.max(), cols.min(), cols.max(), w))
    save(rgba, "liora_hair_cards.png")


def braid():
    rgba = key_green(load(os.path.join(INBOX, "liora_braid", "liora_braid.png")))
    h, w = rgba.shape[:2]
    # the plait's columns: where most rows are covered
    cov = (rgba[..., 3] > 0.5).mean(0)
    xs = np.nonzero(cov > 0.6)[0]
    x0, x1 = xs.min(), xs.max() + 1
    pad = int((x1 - x0) * 0.12)
    x0, x1 = max(x0 - pad, 0), min(x1 + pad, w)
    lum = rgba[..., :3] @ np.array([0.3, 0.59, 0.11])
    prof = lum[:, x0:x1].mean(1)
    prof = prof - prof.mean()
    ac = np.correlate(prof, prof, "full")[len(prof) - 1:]
    lo = h // 8
    period = lo + int(np.argmax(ac[lo:h // 2]))
    # one period (two lobes, one each side) from the middle of the image, where the plait is most regular
    y0 = (h - 2 * period) // 2
    crop = rgba[y0:y0 + 2 * period, x0:x1]
    print("  braid: columns %d..%d, period %d px, crop %d rows" % (x0, x1, period, len(crop)))
    out = resize(crop, 512, 1024)
    # seam: blend the last rows into the first (the repeat is close but not exact)
    n = 48
    t = np.linspace(0, 1, n)[:, None, None]
    out[-n:] = out[-n:] * (1 - t) + out[:n] * t
    out = bleed(out)
    save(out, "liora_braid.png")
    # strand direction (perpendicular to the luminance gradient), smoothed by the structure tensor
    L = out[..., :3] @ np.array([0.3, 0.59, 0.11])
    gx = ndimage.sobel(L, 1, mode="wrap")
    gy = ndimage.sobel(L, 0, mode="wrap")
    s = 5.0
    jxx = ndimage.gaussian_filter(gx * gx, s, mode="wrap")
    jxy = ndimage.gaussian_filter(gx * gy, s, mode="wrap")
    jyy = ndimage.gaussian_filter(gy * gy, s, mode="wrap")
    th = 0.5 * np.arctan2(2 * jxy, jxx - jyy)
    d = np.stack([-np.sin(th), np.cos(th)], -1)  # x right, y down the image
    d *= np.where(d[..., 1:2] < 0, -1.0, 1.0)     # strands point down the plait
    save(np.dstack([d * 0.5 + 0.5, np.zeros(L.shape)]), "liora_braid_flow.png")


if __name__ == "__main__":
    hair_cards()
    braid()
