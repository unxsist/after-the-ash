"""Composes the villager texture atlas v3 (M8, 4096 px) from the GPT-image sheets in art/inbox/villagers_*/ (faces,
fabrics, bands, the named villagers' panels, hair, body paint) and the older sheets in art/inbox/villager_v2/ and
villager_textures/ (ornaments, beads, braids, props).

Layout: art/blender/villagers/atlas_layout.json (shared with the mesh builder).
RGB = albedo; A = tint mask (1 = dyed cloth or skin: the crowd shader replaces the cloth's colour with the
instance's palette colour and keeps its light and shade, and multiplies skin by the instance's skin tone;
0 = keep the texture's own colour).

  cloth (top half): pattern set A at x 0-2047, the same rects with other patterns (set B) at x + 2048; weaves
      and tone-on-tone prints tiled with whole repeats (made seamless), bold embroidered bands along the hems (their
      coloured threads keep their colours, the linen ground is dyed); every weave is levelled to the same
      mean brightness so a dye looks the same on all of them
  faces: one cell per variant (and the baby) and a bigger one per named villager, normalised to a shared mean skin
      tone (instances tint it); body paint likewise
  ornaments: blossoms, leaves, beads, pendants cut from their sheet, the background bled away; a strip
      of beads for necklaces and bracelets
  props: wicker, painted clay, wood, bark, leather, raffia; stone and greens reuse the vegetation sources

Runs on Blender's Python (numpy + OpenImageIO, no install needed):
"C:/Program Files/Blender Foundation/Blender 5.2/5.2/python/bin/python.exe" art/tools/villager_atlas.py
"""
import json
import struct
import sys
import zlib
from pathlib import Path

import numpy as np
import OpenImageIO as oiio

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art" / "inbox"
V1 = INBOX / "villager_textures"
V2 = INBOX / "villager_v2"
LAYOUT = json.loads((ROOT / "art" / "blender" / "villagers" / "atlas_layout.json").read_text())
OUT = ROOT / "game" / "assets" / "textures" / "villagers" / "villager_atlas.png"
S = LAYOUT["size"]
R = LAYOUT["rects"]
MEAN_LUM = 0.68  # the crowd shader's dye assumes this mean brightness of undyed cloth
# warm medium brown (instances tint it): faces, arms and body paint all meet at this skin colour
SKIN_REF = np.array([176, 118, 80]) / 255.0


# ---- images are float arrays (H, W, 3), display-referred 0..1

def load(path):
    buf = oiio.ImageBuf(str(path))
    if buf.has_error:
        raise RuntimeError(buf.geterror())
    a = buf.get_pixels(oiio.FLOAT)
    return a[..., :3].astype(np.float32) if a.shape[2] >= 3 else np.repeat(a[..., :1], 3, axis=2).astype(np.float32)


def job(name, *fallback):
    """The newest sheet: art/inbox/<job>/<job>.png, or the first file in its folder; else `fallback`."""
    d = INBOX / name
    p = d / (name + ".png")
    if not p.exists() and d.exists():
        pngs = sorted(x for x in d.glob("*.png") if not x.name.startswith("ref_"))
        p = pngs[0] if pngs else p
    if p.exists():
        return load(p)
    print("missing sheet, using the old one:", name)
    return load(fallback[0]) if fallback else None


def resize(a, w, h):
    if a.shape[0] == h and a.shape[1] == w:
        return a.copy()
    src = oiio.ImageBuf(oiio.ImageSpec(a.shape[1], a.shape[0], 3, oiio.FLOAT))
    src.set_pixels(oiio.ROI(0, a.shape[1], 0, a.shape[0]), a.astype(np.float32))
    dst = oiio.ImageBufAlgo.resize(src, filtername="lanczos3", roi=oiio.ROI(0, w, 0, h, 0, 1, 0, 3))
    return np.clip(dst.get_pixels(oiio.FLOAT).astype(np.float32), 0, 1)


def quad(a, qx, qy, nx=2, ny=None):
    ny = ny or nx
    h, w, _ = a.shape
    return a[qy * h // ny:(qy + 1) * h // ny, qx * w // nx:(qx + 1) * w // nx]


def bands_of(a, n=4, cuts=None):
    """Horizontal bands of a sheet (cuts: their boundaries as fractions, when they aren't quite even), each cropped to
    a whole number of pattern repeats so it continues round a garment without a seam."""
    h = a.shape[0]
    cuts = cuts or [k / n for k in range(n + 1)]
    return [periodic(a[int(cuts[k] * h):int(cuts[k + 1] * h)]) for k in range(len(cuts) - 1)]


def periodic(b):
    """Crops a horizontal band to the width where its pattern repeats best (the generated bands are almost seamless)."""
    w = b.shape[1]
    ov = max(32, w // 12)
    best, best_x = 1e9, w
    for x in range(int(w * 0.6), w - ov // 2):
        n = min(ov, w - x)
        e = float(((b[:, :n] - b[:, x:x + n]) ** 2).mean())
        if e < best:
            best, best_x = e, x
    return b[:, :best_x]


def lum(a):
    return a[..., 0] * 0.3 + a[..., 1] * 0.59 + a[..., 2] * 0.11


def sat(a):
    mx = a.max(axis=2)
    mn = a.min(axis=2)
    return (mx - mn) / np.maximum(mx, 1e-4)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def seamless(a):
    """Cross-fades a tile with itself shifted by half, so its edges continue (regular patterns whose
    period divides half the tile are unchanged)."""
    h, w, _ = a.shape
    wx = np.sin(np.linspace(0, np.pi, w)) ** 2
    wy = np.sin(np.linspace(0, np.pi, h)) ** 2
    a = a * wx[None, :, None] + np.roll(a, w // 2, axis=1) * (1 - wx[None, :, None])
    a = a * wy[:, None, None] + np.roll(a, h // 2, axis=0) * (1 - wy[:, None, None])
    return a


def level(a, mask=None):
    """Scales a weave so its (dyed part's) mean brightness is MEAN_LUM."""
    l = lum(a)
    m = l.mean() if mask is None else (l * mask).sum() / max(mask.sum(), 1.0)
    return np.clip(a * (MEAN_LUM / max(m, 1e-3)), 0, 1)


def tile(a, w, h, tile_px):
    """Fills w x h with a resized to about tile_px (whole repeats horizontally)."""
    reps = max(1, round(w / tile_px))
    tw = w // reps
    th = max(1, round(tw * a.shape[0] / a.shape[1]))
    t = resize(a, tw, th)
    out = np.zeros((h, w, 3), np.float32)
    for y in range(0, h, th):
        for x in range(0, w, tw):
            seg = t[:min(th, h - y), :min(tw, w - x)]
            out[y:y + seg.shape[0], x:x + seg.shape[1]] = seg
    return out


def thread_mask(a, lo=0.3, hi=0.44):
    """1 where the linen ground is (dyed), 0 on coloured threads (kept)."""
    return 1.0 - smoothstep(lo, hi, sat(a))


atlas = np.zeros((S, S, 4), np.float32)


def put(rect, rgb, alpha=None):
    x, y, w, h = R[rect] if isinstance(rect, str) else rect
    assert rgb.shape[:2] == (h, w), (rect, rgb.shape, (h, w))
    atlas[y:y + h, x:x + w, :3] = rgb
    atlas[y:y + h, x:x + w, 3] = 1.0 if alpha is None else alpha


def shifted(name, dx):
    x, y, w, h = R[name]
    return [x + dx, y, w, h]


def garment(rect, weave, tile_px, band=None, frac=0.2, top=None, top_frac=0.08):
    """A weave tiled over the rect with an embroidered band along the bottom (the hem) and optionally the top."""
    x, y, w, h = rect
    a = tile(weave, w, h, tile_px)
    alpha = np.ones((h, w), np.float32)
    a = level(a)

    def strip(b, fr):
        bh = fr * h
        reps = max(1, round(w / (b.shape[1] / b.shape[0] * bh)))
        bw = w // reps
        bh = int(round(bw * b.shape[0] / b.shape[1]))
        s = np.tile(resize(b, bw, bh), (1, reps + 1, 1))[:, :w]
        m = thread_mask(s)
        return level(s, m) * m[..., None] + s * (1 - m[..., None]), m
    if band is not None:
        ba, bm = strip(band, frac)
        y0 = h - ba.shape[0] - max(2, h // 64)
        a[y0:y0 + ba.shape[0]] = ba
        alpha[y0:y0 + ba.shape[0]] = bm
    if top is not None:
        ba, bm = strip(top, top_frac)
        y0 = max(2, h // 40)
        a[y0:y0 + ba.shape[0]] = ba
        alpha[y0:y0 + ba.shape[0]] = bm
    put(rect, a, alpha)


def panel(rect, img, rotate=False):
    """A whole embroidered panel (shawl, stole) stretched over the rect: threads kept, linen dyed."""
    x, y, w, h = rect if not isinstance(rect, str) else R[rect]
    if rotate:
        img = np.rot90(img)
    a = resize(img, w, h)
    m = thread_mask(a)
    a = level(a, m) * m[..., None] + a * (1 - m[..., None])
    put([x, y, w, h], a, m)


# ---- fabrics --------------------------------------------------------------------------------------------
old_cloth = load(V1 / "villager_cloth.png")
old_cloth2 = load(V2 / "villager2_cloth_b.png")
old_wraps = load(V2 / "villager2_wraps.png")
old_bands = load(V2 / "villager2_borders.png")
old_bands1 = load(V1 / "villager_borders.png")
old_shawl = load(V2 / "villager2_shawl.png")

prints = job("villagers_fabric_prints", V2 / "villager2_cloth_b.png")
weave_sheet = job("villagers_fabric_weaves", V1 / "villager_cloth.png")
w_ = {"leaves": quad(prints, 0, 0), "ikat": quad(prints, 1, 0), "spirals": quad(prints, 0, 1), "lattice": quad(prints, 1, 1),
      "slub": quad(weave_sheet, 0, 0), "stripes": quad(weave_sheet, 1, 0), "twill": quad(weave_sheet, 0, 1), "rib": quad(weave_sheet, 1, 1)}
w_ = {k: seamless(v) for k, v in w_.items()}
# the prints' ink is nearly black on cream: soften it, so a dyed skirt stays one colour with a pattern in it
for k in ("leaves", "ikat", "spirals", "lattice"):
    w_[k] = w_[k] * 0.72 + w_[k].mean(axis=(0, 1), keepdims=True) * 0.28
bands_a = bands_of(job("villagers_bands_a", V2 / "villager2_borders.png"), cuts=[0.0, 0.265, 0.517, 0.742, 1.0])
bands_b = bands_of(job("villagers_bands_b", V1 / "villager_borders.png"), cuts=[0.0, 0.267, 0.53, 0.738, 1.0])
shawl_old = old_shawl[: old_shawl.shape[0] // 2]
stole_old = old_shawl[old_shawl.shape[0] // 2:]
PRINT_PX = 240  # a big print's repeat on the 1024 px rects (about 40 cm of a skirt's hem)

A, B = 0, 2048
# set A: plain hand-loomed weaves with bold bands; set B: bold prints with other bands
garment(shifted("cloth_skirt", A), w_["slub"], 160, bands_a[0], 0.2)
garment(shifted("cloth_skirt", B), w_["ikat"], PRINT_PX, bands_a[1], 0.18)
garment(shifted("cloth_top", A), w_["slub"], 256, bands_b[2], 0.14, bands_b[2], 0.09)
garment(shifted("cloth_top", B), w_["leaves"], PRINT_PX, bands_a[3], 0.14)
garment(shifted("shawl", A), w_["twill"], 170, bands_b[1], 0.3)
garment(shifted("shawl", B), w_["spirals"], PRINT_PX, bands_a[2], 0.26)
garment(shifted("robe", A), w_["slub"], 160, bands_a[2], 0.2)
garment(shifted("robe", B), w_["lattice"], PRINT_PX, bands_a[3], 0.2)
garment(shifted("sleeve", A), w_["slub"], 256, bands_a[3], 0.3)
garment(shifted("sleeve", B), np.rot90(w_["stripes"]), 200, bands_b[2], 0.28)
garment(shifted("trouser", A), w_["rib"], 256, bands_b[2], 0.26)
garment(shifted("trouser", B), np.rot90(w_["stripes"]), 180, bands_a[3], 0.26)
for dx, b_ in ((A, bands_b[3]), (B, bands_b[2])):
    x, y, w, h = shifted("sash", dx)
    s = np.tile(resize(b_, w // 4, h), (1, 4, 1))[:, :w]
    m = thread_mask(s)
    put([x, y, w, h], level(s, m) * m[..., None] + s * (1 - m[..., None]), m)
for dx in (A, B):
    garment(shifted("sash_end", dx), w_["rib"], 256, bands_b[1], 0.6)
garment(shifted("apron", A), w_["slub"], 256, bands_b[0], 0.3)
garment(shifted("apron", B), w_["leaves"], 200, bands_a[0], 0.28)
garment(shifted("headwrap", A), w_["ikat"], 256)
garment(shifted("headwrap", B), w_["stripes"], 200)
garment(shifted("sling", A), w_["leaves"], 256, bands_b[2], 0.18)
garment(shifted("sling", B), w_["spirals"], 256, bands_a[3], 0.18)
for dx in (A, B):
    panel(shifted("stole", dx), stole_old, rotate=True)

panels = job("villagers_panels")
if panels is not None:
    # the named villagers' garments keep their painted colours
    pb = bands_of(panels, cuts=[0.0, 0.243, 0.5, 0.754, 1.0])
    for name, k in (("panel_ilu", 0), ("panel_oru", 1), ("panel_mimi", 2), ("panel_sela", 3)):
        x, y, w, h = R[name]
        put(name, resize(pb[k], w, h), 0.0)
else:
    for name in ("panel_ilu", "panel_oru", "panel_mimi", "panel_sela"):
        panel(name, stole_old)

# ---- faces: normalise each to the shared skin colour (measured at the cell edges) -------------------------


def edge_skin(a):
    h, w = a.shape[:2]
    e = max(8, h // 14)
    m = np.concatenate([a[:e, :e].reshape(-1, 3), a[:e, -e:].reshape(-1, 3), a[-e:, :e].reshape(-1, 3),
                        a[-e:, -e:].reshape(-1, 3)])
    return np.median(m, axis=0)


def skin_mask(a, skin):
    """1 on skin (the crowd shader tints it per villager), 0 on face paint, eyes and brows."""
    l = np.maximum(lum(a), 1e-3)
    ls = max(float(lum(skin[None, None])[0, 0]), 1e-3)
    dc = np.linalg.norm(a / l[..., None] - skin / ls, axis=2)
    dl = np.abs(np.log(l / ls))
    return np.exp(-(dc / 0.28) ** 2) * np.exp(-(np.maximum(dl - 0.35, 0.0) / 0.3) ** 2)


def face(name, src):
    x, y, w, h = R["face_" + name]
    small = resize(src, w, h)
    sk = edge_skin(small)
    m = skin_mask(small, sk)
    # recolour the skin only: paint, eyes and lips keep their own colours
    out = small * (1 - m[..., None]) + np.clip(small * (SKIN_REF / sk), 0, 1) * m[..., None]
    put("face_" + name, out, m)


def cells(sheet):
    n = 3
    return [quad(sheet, cx, cy, 2, n) for cy in range(n) for cx in range(2)]


fa = cells(job("villagers_faces_a", V2 / "villager2_faces_a.png"))
fb = cells(job("villagers_faces_b", V2 / "villager2_faces_b.png"))
for n, c in zip(["woman", "man", "elder_woman", "elder_man", "girl", "boy"], fa):
    face(n, c)
for n, c in zip(["keeper", "gatherer", "mother", "toddler", "baby"], fb[:5]):
    face(n, c)
plain = fb[5] * (SKIN_REF / edge_skin(fb[5]))
put("skin", resize(np.clip(plain, 0, 1), R["skin"][2], R["skin"][3]), 1.0)
for n, fallback in (("ilu", fb[0]), ("oru", fa[3]), ("mimi", fa[4]), ("sela", fb[1])):
    src = job("villagers_face_" + n)
    face(n, src if src is not None else fallback)
paint = job("villagers_bodypaint")
if paint is None:
    paint = fb[5]
x, y, w, h = R["bodypaint"]
small = resize(paint, w, h)
sk = np.median(small.reshape(-1, 3), axis=0)
m = skin_mask(small, sk)
# the painted skin is blotchy: keep a little of its variation, and the marks' own colours
flat = SKIN_REF * (1.0 + 0.3 * (lum(small)[..., None] / max(float(lum(sk[None, None])[0, 0]), 1e-3) - 1.0))
put("bodypaint", small * (1 - m[..., None]) + np.clip(flat, 0, 1) * m[..., None], m)

# ---- hair -------------------------------------------------------------------------------------------------
old_hair = load(V2 / "villager2_hair.png")
new_hair = job("villagers_hair", V2 / "villager2_hair.png")
srcs = {"hair_dark": quad(new_hair, 0, 0), "hair_curl": quad(new_hair, 1, 0), "hair_grey": quad(new_hair, 0, 1), "hair_white": quad(new_hair, 1, 1)}
for name, src in srcs.items():
    x, y, w, h = R[name]
    t = seamless(src)
    if name in ("hair_dark", "hair_curl"):
        # the sheet's dark hair came out a light copper: down to a warm near-black, with its highlights (the shader
        # lightens or deepens it per person); curls stay lighter, their shapes must read
        t = np.clip(t, 0, 1) ** 1.12 * np.array([0.82, 0.73, 0.68], np.float32) if name == "hair_dark" else \
            np.clip(t, 0, 1) ** 1.02 * np.array([0.9, 0.78, 0.7], np.float32)
    # whole repeats across the rect, keeping the swatch's aspect (the beard's rect is short: one swatch)
    put(name, tile(t, w, h, w if name == "hair_white" else h), 0.0)
for name, src in (("braid", quad(old_hair, 1, 0)), ("braid_grey", quad(old_hair, 1, 1))):
    x, y, w, h = R[name]
    sw = src.shape[1]
    # the old sheet paints four braids side by side: take one, in the colour of the new hair
    b_ = src[:, sw // 4:sw // 2]
    x2, y2, w2, h2 = R["hair_dark" if name == "braid" else "hair_grey"]
    match = atlas[y2:y2 + h2, x2:x2 + w2, :3].mean(axis=(0, 1))
    put(name, np.clip(resize(b_, w, h) * (match / np.maximum(b_.mean(axis=(0, 1)), 1e-3)), 0, 1), 0.0)

# ---- ornaments: 4x4 cells cut from the blue sheet, background bled away ---------------------------------
orn_r = R["ornament"]
cell = orn_r[2] // 4


def bleed(sq, m, iters=48):
    col = sq * m[..., None]
    wsum = m.copy()
    for _ in range(iters):
        if wsum.min() > 0:
            break
        pad_c = np.pad(col, ((1, 1), (1, 1), (0, 0)), mode="edge")
        pad_w = np.pad(wsum, 1, mode="edge")
        acc_c = sum(pad_c[1 + dy:1 + dy + col.shape[0], 1 + dx:1 + dx + col.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1))
        acc_w = sum(pad_w[1 + dy:1 + dy + col.shape[0], 1 + dx:1 + dx + col.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1))
        grow = (wsum == 0) & (acc_w > 0)
        col[grow] = acc_c[grow] / acc_w[grow][:, None]
        wsum = np.where(grow, 1.0, wsum)
        col = col * (wsum[..., None] > 0)
    if wsum.min() == 0 and m.sum() > 0:
        col[wsum == 0] = (sq * m[..., None]).sum(axis=(0, 1)) / m.sum()
    return col


orn = np.zeros((orn_r[3], orn_r[2], 3), np.float32)
bead_cells = {}
src = load(V2 / "villager2_ornaments.png")
H, W, _ = src.shape
for name, (gx, gy) in LAYOUT["ornament_cells"].items():
    if name == "bead":
        continue
    win = src[gy * H // 4:(gy + 1) * H // 4, gx * W // 4:(gx + 1) * W // 4]
    blue = (win[..., 2] - np.maximum(win[..., 0], win[..., 1])) > 0.12
    m = (~blue).astype(np.float32)
    for _ in range(3):  # erode: drop the blue-tinged antialiased rim
        mp = np.pad(m, 1, mode="edge")
        m = np.minimum.reduce([mp[1 + dy:1 + dy + m.shape[0], 1 + dx:1 + dx + m.shape[1]]
                               for dy in (-1, 0, 1) for dx in (-1, 0, 1)])
    # keep the item in the middle of the cell (neighbours may reach over the cell's edge)
    hh, ww = m.shape
    yy, xx = np.mgrid[0:hh, 0:ww]
    keep = m * ((yy - hh / 2) ** 2 + (xx - ww / 2) ** 2 < (min(hh, ww) * 0.12) ** 2)
    for _ in range(400):
        kp = np.pad(keep, 1)
        grown = np.maximum.reduce([kp[1 + dy:1 + dy + hh, 1 + dx:1 + dx + ww] for dy in (-1, 0, 1) for dx in (-1, 0, 1)]) * m
        if np.array_equal(grown, keep):
            break
        keep = grown
    m = keep
    ys, xs = np.nonzero(m)
    if len(ys) == 0:
        continue
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    side = max(y1 - y0, x1 - x0) + 6
    cy, cx = (y0 + y1) // 2, (x0 + x1) // 2
    pad = np.pad(win, ((side, side), (side, side), (0, 0)), mode="edge")
    pm = np.pad(m, side)
    sq = pad[cy + side - side // 2:cy + side + side // 2, cx + side - side // 2:cx + side + side // 2]
    sm = pm[cy + side - side // 2:cy + side + side // 2, cx + side - side // 2:cx + side + side // 2]
    img = resize(bleed(sq.copy(), sm.copy()), cell, cell)
    orn[gy * cell:(gy + 1) * cell, gx * cell:(gx + 1) * cell] = img
    if name.startswith("bead_"):
        bead_cells[name] = img
put("ornament", orn, 0.0)

# ---- bead strip: eight beads in a row (wood, clay, green, bone, ...), for necklaces and bracelets
br = R["beads"]
strip = np.zeros((br[3], br[2], 3), np.float32)
order = ["bead_wood", "bead_clay", "bead_green", "bead_bone", "bead_clay", "bead_wood", "bead_green", "bead_clay"]
bw = br[2] // 8
for k, name in enumerate(order):
    img = bead_cells.get(name)
    if img is not None:
        strip[:, k * bw:(k + 1) * bw] = resize(img, bw, br[3])
put("beads", strip, 0.0)

# ---- props
props = load(V1 / "villager_props.png")
for name, q in (("wicker", (0, 0)), ("clay", (1, 0)), ("wood", (0, 1)), ("bark", (1, 1))):
    x, y, w, h = R[name]
    put(name, resize(quad(props, *q), w, h), 0.0)
put("leather", resize(seamless(quad(old_wraps, 0, 1)), R["leather"][2], R["leather"][3]), 0.0)
put("raffia", resize(seamless(quad(old_wraps, 1, 1)), R["raffia"][2], R["raffia"][3]), 0.0)
put("stone", resize(load(INBOX / "veg_stone" / "rock_surface.png"), R["stone"][2], R["stone"][3]), 0.0)
buf = oiio.ImageBuf(str(INBOX / "veg_leaves" / "leaf_bush.png"))
la = buf.get_pixels(oiio.FLOAT).astype(np.float32)
ground = np.array([38, 58, 22], np.float32) / 255.0
lc = la[..., :3] + ground * (1 - la[..., 3:]) if la.shape[2] == 4 else la[..., :3]
lh, lw = lc.shape[:2]
put("greens", resize(lc[lh // 6:lh * 5 // 6, lw // 6:lw * 5 // 6], R["greens"][2], R["greens"][3]), 0.0)


def write_png(path, img):
    """RGBA8 PNG with the alpha kept apart from the colours (OpenImageIO would treat it as premultiplied)."""
    h, w, _ = img.shape
    raw = b"".join(b"\x00" + img[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 7)))
        f.write(chunk(b"IEND", b""))


OUT.parent.mkdir(parents=True, exist_ok=True)
write_png(OUT, (np.clip(atlas, 0, 1) * 255 + 0.5).astype(np.uint8))
print("wrote", OUT, OUT.stat().st_size // 1024, "KB")
