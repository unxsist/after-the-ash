# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Composes the villager texture atlas (v2, 2048 px) from the GPT-image sheets in art/inbox/villager_v2/
and art/inbox/villager_textures/.

Layout: art/blender/villagers/atlas_layout.json (shared with the Blender mesh builder).
RGB = albedo; A = tint mask (1 = dyed cloth: the crowd shader replaces its colour with the instance's
palette colour and keeps the weave's light and shade; 0 = keep the texture's own colour).

  cloth (top half): pattern set A at x 0-1023, the same rects with other patterns (set B) at x + 1024;
      weaves tiled with whole repeats (made seamless), bold embroidered bands along the hems (their
      coloured threads keep their colours, the linen ground is dyed); every weave is levelled to the same
      mean brightness so a dye looks the same on all of them
  faces: one cell per variant (and the baby), normalised to a shared mean skin tone (instances tint it)
  ornaments: blossoms, leaves, beads, pendants cut from their sheet, the background bled away; a strip
      of beads for necklaces and bracelets
  props: wicker, painted clay, wood, bark, leather, raffia; stone and greens reuse the vegetation sources

uv run art/tools/villager_atlas.py
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
V1 = ROOT / "art" / "inbox" / "villager_textures"
V2 = ROOT / "art" / "inbox" / "villager_v2"
LAYOUT = json.loads((ROOT / "art" / "blender" / "villagers" / "atlas_layout.json").read_text())
OUT = ROOT / "game" / "assets" / "textures" / "villagers" / "villager_atlas.png"
S = LAYOUT["size"]
R = LAYOUT["rects"]
MEAN_LUM = 0.68  # the crowd shader's dye assumes this mean brightness of undyed cloth


def load(path):
    return Image.open(path).convert("RGB")


def quad(img, qx, qy, n=2):
    w, h = img.size
    return img.crop((qx * w // n, qy * h // n, (qx + 1) * w // n, (qy + 1) * h // n))


def band_of(img, k, n=4):
    w, h = img.size
    return img.crop((0, k * h // n, w, (k + 1) * h // n))


def arr(img):
    return np.asarray(img, np.float32) / 255.0


def to_img(a):
    return Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8))


def lum(a):
    return a[..., 0] * 0.3 + a[..., 1] * 0.59 + a[..., 2] * 0.11


def sat(a):
    mx = a.max(axis=2)
    mn = a.min(axis=2)
    return (mx - mn) / np.maximum(mx, 1e-4)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def seamless(img):
    """Cross-fades a tile with itself shifted by half, so its edges continue (regular patterns whose
    period divides half the tile are unchanged)."""
    a = arr(img)
    h, w, _ = a.shape
    wx = np.sin(np.linspace(0, np.pi, w)) ** 2
    wy = np.sin(np.linspace(0, np.pi, h)) ** 2
    a = a * wx[None, :, None] + np.roll(a, w // 2, axis=1) * (1 - wx[None, :, None])
    a = a * wy[:, None, None] + np.roll(a, h // 2, axis=0) * (1 - wy[:, None, None])
    return to_img(a)


def level(a, mask=None):
    """Scales a weave so its (dyed part's) mean brightness is MEAN_LUM."""
    l = lum(a)
    m = l.mean() if mask is None else (l * mask).sum() / max(mask.sum(), 1.0)
    return np.clip(a * (MEAN_LUM / max(m, 1e-3)), 0, 1)


def tile(img, w, h, tile_px):
    """Fills w x h with img resized to about tile_px (whole repeats horizontally)."""
    reps = max(1, round(w / tile_px))
    tw = w // reps
    th = max(1, round(tw * img.size[1] / img.size[0]))
    t = img.resize((tw, th), Image.LANCZOS)
    out = Image.new("RGB", (w, h))
    for y in range(0, h, th):
        for x in range(0, w, tw):
            out.paste(t, (x, y))
    return out


def thread_mask(a, lo=0.3, hi=0.44):
    """1 where the linen ground is (dyed), 0 on coloured threads (kept)."""
    return 1.0 - smoothstep(lo, hi, sat(a))


atlas = np.zeros((S, S, 4), np.float32)


def put(rect, rgb, alpha=None):
    x, y, w, h = R[rect] if isinstance(rect, str) else rect
    a = arr(rgb) if isinstance(rgb, Image.Image) else rgb
    assert a.shape[:2] == (h, w), (rect, a.shape, (h, w))
    atlas[y:y + h, x:x + w, :3] = a
    atlas[y:y + h, x:x + w, 3] = 1.0 if alpha is None else alpha


def shifted(name, dx):
    x, y, w, h = R[name]
    return [x + dx, y, w, h]


# ---- sources
cloth1 = load(V1 / "villager_cloth.png")
weaves = {"linen": quad(cloth1, 0, 0), "sprig": quad(cloth1, 1, 0), "wool": quad(cloth1, 0, 1),
          "sash": quad(cloth1, 1, 1)}
cloth2 = load(V2 / "villager2_cloth_b.png")
weaves.update({"stripes": quad(cloth2, 0, 0), "print": quad(cloth2, 1, 0), "check": quad(cloth2, 0, 1),
               "embroidered": quad(cloth2, 1, 1)})
wraps = load(V2 / "villager2_wraps.png")
weaves.update({"shibori": quad(wraps, 0, 0), "apron": quad(wraps, 1, 0)})
weaves = {k: seamless(v) for k, v in weaves.items()}
leather, raffia = seamless(quad(wraps, 0, 1)), seamless(quad(wraps, 1, 1))
bands_bold = [band_of(load(V2 / "villager2_borders.png"), k) for k in range(4)]
bands_fine = [band_of(load(V1 / "villager_borders.png"), k) for k in range(4)]
shawl_sheet = load(V2 / "villager2_shawl.png")
shawl_panel = shawl_sheet.crop((0, 0, shawl_sheet.size[0], shawl_sheet.size[1] // 2))
stole_panel = shawl_sheet.crop((0, shawl_sheet.size[1] // 2, shawl_sheet.size[0], shawl_sheet.size[1]))


def garment(rect, weave, tile_px, band=None, frac=0.2, embroidered=False):
    """A weave tiled over the rect with a band along the bottom (the hem)."""
    x, y, w, h = rect
    a = arr(tile(weave, w, h, tile_px))
    alpha = thread_mask(a) if embroidered else np.ones((h, w), np.float32)
    a = level(a, alpha)
    if band is not None:
        bh = frac * h
        reps = max(1, round(w / (band.size[0] / band.size[1] * bh)))
        bw = w // reps
        bh = int(round(bw * band.size[1] / band.size[0]))
        b = band.resize((bw, bh), Image.LANCZOS)
        strip = Image.new("RGB", (w, bh))
        for k in range(reps + 1):
            strip.paste(b, (k * bw, 0))
        ba = arr(strip)
        bm = thread_mask(ba)
        ba = level(ba, bm) * bm[..., None] + ba * (1 - bm[..., None])
        y0 = h - bh - max(2, h // 64)
        a[y0:y0 + bh] = ba
        alpha[y0:y0 + bh] = bm
    put(rect, a, alpha)


def panel(rect, img, rotate=False):
    """A whole embroidered panel (shawl, stole) stretched over the rect: threads kept, linen dyed."""
    x, y, w, h = rect
    if rotate:
        img = img.rotate(90, expand=True)
    a = arr(img.resize((w, h), Image.LANCZOS))
    m = thread_mask(a)
    a = level(a, m) * m[..., None] + a * (1 - m[..., None])
    put(rect, a, m)


A, B = 0, 1024
# set A: plain weaves with bold bands; set B: patterned weaves with fine bands
garment(shifted("cloth_skirt", A), weaves["linen"], 128, bands_bold[0], LAYOUT["borders"]["cloth_skirt"][1], True)
garment(shifted("cloth_skirt", B), weaves["stripes"], 128, bands_fine[0], LAYOUT["borders"]["cloth_skirt"][1], True)
garment(shifted("cloth_top", A), weaves["sprig"], 128, bands_bold[1], LAYOUT["borders"]["cloth_top"][1], True)
garment(shifted("cloth_top", B), weaves["print"], 160, bands_fine[1], LAYOUT["borders"]["cloth_top"][1], True)
panel(shifted("shawl", A), shawl_panel)
garment(shifted("shawl", B), weaves["wool"], 128, bands_bold[3], 0.34, True)
garment(shifted("robe", A), weaves["linen"], 128, bands_bold[2], LAYOUT["borders"]["robe"][1], True)
garment(shifted("robe", B), weaves["check"], 96, bands_fine[2], LAYOUT["borders"]["robe"][1], True)
garment(shifted("sleeve", A), weaves["linen"], 128, bands_bold[1], LAYOUT["borders"]["sleeve"][1], True)
garment(shifted("sleeve", B), weaves["embroidered"], 128, bands_fine[2], LAYOUT["borders"]["sleeve"][1], True)
garment(shifted("trouser", A), weaves["wool"], 128, bands_bold[1], LAYOUT["borders"]["trouser"][1], True)
garment(shifted("trouser", B), weaves["stripes"].rotate(90), 96, bands_fine[1], LAYOUT["borders"]["trouser"][1], True)
garment(shifted("sash", A), weaves["sash"], 128)
garment(shifted("sash", B), weaves["stripes"].rotate(90), 64)
for dx in (A, B):
    garment(shifted("sash_end", dx), weaves["sash"], 128, bands_bold[3], LAYOUT["borders"]["sash_end"][1], True)
garment(shifted("apron", A), weaves["apron"], 128, bands_bold[0], LAYOUT["borders"]["apron"][1], True)
garment(shifted("apron", B), weaves["embroidered"], 128, bands_bold[1], LAYOUT["borders"]["apron"][1], True)
garment(shifted("headwrap", A), weaves["shibori"], 128)
garment(shifted("headwrap", B), weaves["stripes"], 96)
garment(shifted("sling", A), weaves["print"], 128, bands_bold[2], 0.18, True)
garment(shifted("sling", B), weaves["shibori"], 128, bands_fine[0], 0.18, True)
for dx in (A, B):
    panel(shifted("stole", dx), stole_panel, rotate=True)

# ---- faces: normalise each to the mean skin of all (measured at the cell edges)
fa_sheet, fb_sheet = load(V2 / "villager2_faces_a.png"), load(V2 / "villager2_faces_b.png")


def cells(sheet):
    return [sheet.crop((cx * 512, cy * 512, cx * 512 + 512, cy * 512 + 512)) for cy in range(3) for cx in range(2)]


fa, fb = cells(fa_sheet), cells(fb_sheet)
faces = dict(zip(["woman", "man", "elder_woman", "elder_man", "girl", "boy"], fa))
faces.update(dict(zip(["keeper", "gatherer", "mother", "toddler", "baby"], fb[:5])))


def edge_skin(a):
    m = np.concatenate([a[:36, :36].reshape(-1, 3), a[:36, -36:].reshape(-1, 3), a[-36:, :36].reshape(-1, 3),
                        a[-36:, -36:].reshape(-1, 3)])
    return np.median(m, axis=0)


fa_arr = {k: arr(v) for k, v in faces.items()}
skins = {k: edge_skin(v) for k, v in fa_arr.items()}
# warm medium brown (instances tint it 0.85-1.25): the painted faces are a saturated orange-brown,
# which reads as a dark red blob from far away
ref = np.array([166, 108, 76]) / 255.0


def skin_mask(a, skin):
    """1 on skin (the crowd shader tints it per villager), 0 on face paint, eyes and brows."""
    l = np.maximum(lum(a), 1e-3)
    ls = max(float(lum(skin[None, None])[0, 0]), 1e-3)
    dc = np.linalg.norm(a / l[..., None] - skin / ls, axis=2)
    dl = np.abs(np.log(l / ls))
    return np.exp(-(dc / 0.28) ** 2) * np.exp(-(np.maximum(dl - 0.35, 0.0) / 0.3) ** 2)


for n, a in fa_arr.items():
    x, y, w, h = R["face_" + n]
    small = arr(to_img(a).resize((w, h), Image.LANCZOS))
    m = skin_mask(small, skins[n])
    # recolour the skin only: paint, eyes and lips keep their own colours
    out = small * (1 - m[..., None]) + np.clip(small * (ref / skins[n]), 0, 1) * m[..., None]
    put("face_" + n, out, m)
plain = arr(fb[5])
plain = np.clip(plain * (ref / edge_skin(plain)), 0, 1)
put("skin", to_img(plain).resize((R["skin"][2], R["skin"][3]), Image.LANCZOS), 1.0)
print("faces: reference skin", np.round(ref * 255).astype(int))

# ---- hair (v2 painted locks when present, else the first sheet)
hair2 = V2 / "villager2_hair.png"
if hair2.exists():
    hs = load(hair2)
    srcs = {"hair_dark": quad(hs, 0, 0), "braid": quad(hs, 1, 0), "hair_grey": quad(hs, 0, 1), "braid_grey": quad(hs, 1, 1)}
else:
    hs = load(V1 / "villager_hair.png")
    srcs = {"hair_dark": quad(hs, 0, 0), "braid": quad(hs, 1, 0), "hair_grey": quad(hs, 0, 1), "braid_grey": quad(hs, 1, 0)}
for name, src in srcs.items():
    x, y, w, h = R[name]
    if name.startswith("braid"):
        sw = src.size[0]
        # the v2 sheet paints four braids side by side: take one
        strip = src.crop((sw // 4, 0, sw // 2, src.size[1])) if hair2.exists() else src.crop((0, 0, 128, 512))
        img = strip.resize((w, h), Image.LANCZOS)
        if name == "braid_grey" and not hair2.exists():
            g = arr(img).mean(axis=2, keepdims=True)
            img = to_img(np.repeat(0.25 + g * 1.6, 3, axis=2))
    else:
        img = seamless(src).resize((w, w), Image.LANCZOS).crop((0, 0, w, h))
    put(name, img, 0.0)

# ---- ornaments: 4x4 cells cut from the blue sheet (or the first sheet's four), background bled away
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
o2 = V2 / "villager2_ornaments.png"
if o2.exists():
    src = arr(load(o2))
    H, W, _ = src.shape
    bg = np.array([0.0, 0.16, 1.0])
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
        col = bleed(sq.copy(), sm.copy())
        img = to_img(col).resize((cell, cell), Image.LANCZOS)
        orn[gy * cell:(gy + 1) * cell, gx * cell:(gx + 1) * cell] = arr(img)
        if name.startswith("bead_"):
            bead_cells[name] = img
else:
    print("ornaments: v2 sheet missing, using the first sheet's four")
put("ornament", orn, 0.0)

# ---- bead strip: eight beads in a row (wood, clay, green, bone, ...), for necklaces and bracelets
br = R["beads"]
strip = np.zeros((br[3], br[2], 3), np.float32)
order = ["bead_wood", "bead_clay", "bead_green", "bead_bone", "bead_clay", "bead_wood", "bead_green", "bead_clay"]
bw = br[2] // 8
for k, name in enumerate(order):
    img = bead_cells.get(name)
    if img is None:
        continue
    strip[:, k * bw:(k + 1) * bw] = arr(img.resize((bw, br[3]), Image.LANCZOS))
put("beads", strip, 0.0)

# ---- props
props = load(V1 / "villager_props.png")
for name, q in (("wicker", (0, 0)), ("clay", (1, 0)), ("wood", (0, 1)), ("bark", (1, 1))):
    x, y, w, h = R[name]
    put(name, quad(props, *q).resize((w, h), Image.LANCZOS), 0.0)
put("leather", leather.resize((R["leather"][2], R["leather"][3]), Image.LANCZOS), 0.0)
put("raffia", raffia.resize((R["raffia"][2], R["raffia"][3]), Image.LANCZOS), 0.0)
stone = load(ROOT / "art" / "inbox" / "veg_stone" / "rock_surface.png")
put("stone", stone.resize((R["stone"][2], R["stone"][3]), Image.LANCZOS), 0.0)
leaves = Image.open(ROOT / "art" / "inbox" / "veg_leaves" / "leaf_bush.png").convert("RGBA")
lw, lh = leaves.size
ground = Image.new("RGBA", leaves.size, (38, 58, 22, 255))
ground.alpha_composite(leaves)
put("greens", ground.convert("RGB").crop((lw // 6, lh // 6, lw * 5 // 6, lh * 5 // 6)).resize((R["greens"][2], R["greens"][3]), Image.LANCZOS), 0.0)

OUT.parent.mkdir(parents=True, exist_ok=True)
Image.fromarray((np.clip(atlas, 0, 1) * 255).astype(np.uint8), "RGBA").save(OUT, optimize=True)
prev = ROOT / "art" / "work" / "villagers" / "atlas_preview.png"
prev.parent.mkdir(parents=True, exist_ok=True)
to_img(atlas[..., :3]).save(prev)
to_img(atlas[..., 3]).save(prev.with_name("atlas_mask.png"))
print("wrote", OUT)
