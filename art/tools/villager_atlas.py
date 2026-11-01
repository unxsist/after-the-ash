# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Composes the villager texture atlas from the GPT-image sheets in art/inbox/villager_textures/.

Layout: art/blender/villagers/atlas_layout.json (shared with the Blender mesh builder).
RGB = albedo; A = tint mask (1 = dyed cloth: the crowd shader replaces its colour with the instance's
palette colour and keeps the weave's light and shade; 0 = keep the texture's own colour).

  cloth rects: a seamless weave tiled with a whole number of repeats (so garments wrap without a seam),
      an embroidered border band along the bottom (the hem); the border's threads keep their colours
  faces: one cell per variant, normalised to a shared mean skin tone (instances tint it)
  ornaments: blossoms, a leaf and a bead cut from their sheet, background bled away
  props: wicker, painted clay, wood, bark; stone and greens reuse the vegetation sources

uv run art/tools/villager_atlas.py
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art" / "inbox" / "villager_textures"
LAYOUT = json.loads((ROOT / "art" / "blender" / "villagers" / "atlas_layout.json").read_text())
OUT = ROOT / "game" / "assets" / "textures" / "villagers" / "villager_atlas.png"
S = LAYOUT["size"]
R = LAYOUT["rects"]


def load(name):
    return Image.open(INBOX / name).convert("RGB")


def quad(img, qx, qy, n=2):
    w, h = img.size
    return img.crop((qx * w // n, qy * h // n, (qx + 1) * w // n, (qy + 1) * h // n))


def arr(img):
    return np.asarray(img, np.float32) / 255.0


def tile(img, w, h, tile_px):
    """Fills w x h with img resized to tile_px (repeats are whole numbers horizontally)."""
    reps = max(1, round(w / tile_px))
    tw = w // reps
    t = img.resize((tw, tw), Image.LANCZOS)
    out = Image.new("RGB", (w, h))
    for y in range(0, h, tw):
        for x in range(0, w, tw):
            out.paste(t, (x, y))
    return out


def sat(a):
    mx = a.max(axis=2)
    mn = a.min(axis=2)
    return (mx - mn) / np.maximum(mx, 1e-4)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


atlas = np.zeros((S, S, 4), np.float32)


def put(name, rgb, alpha=None):
    x, y, w, h = R[name]
    a = arr(rgb) if isinstance(rgb, Image.Image) else rgb
    assert a.shape[:2] == (h, w), (name, a.shape, (h, w))
    atlas[y:y + h, x:x + w, :3] = a
    atlas[y:y + h, x:x + w, 3] = 1.0 if alpha is None else alpha


cloth = load("villager_cloth.png")
borders = load("villager_borders.png")
weaves = {"linen": quad(cloth, 0, 0), "sprig": quad(cloth, 1, 0), "wool": quad(cloth, 0, 1), "sash": quad(cloth, 1, 1)}
bands = [borders.crop((0, k * 256, 1024, (k + 1) * 256)) for k in range(4)]


def garment(name, weave, tile_px):
    x, y, w, h = R[name]
    base = tile(weave, w, h, tile_px)
    rgb = arr(base)
    alpha = np.ones((h, w), np.float32)
    if name in LAYOUT["borders"]:
        band_i, frac = LAYOUT["borders"][name]
        bh = frac * h
        reps = max(1, round(w / (4 * bh)))
        bw = w // reps
        bh = bw // 4
        band = bands[band_i - 1].resize((bw, bh), Image.LANCZOS)
        strip = Image.new("RGB", (w, bh))
        for k in range(reps):
            strip.paste(band, (k * bw, 0))
        b = arr(strip)
        y0 = h - bh - max(2, h // 64)
        rgb[y0:y0 + bh] = b
        # the linen ground of the band is dyed with the garment; the threads keep their colour
        alpha[y0:y0 + bh] = 1.0 - smoothstep(0.26, 0.4, sat(b))
    put(name, rgb, alpha)


garment("cloth_skirt", weaves["linen"], 128)
garment("cloth_top", weaves["sprig"], 128)
garment("shawl", weaves["wool"], 128)
garment("sleeve", weaves["linen"], 128)
garment("trouser", weaves["linen"], 128)
x, y, w, h = R["sash"]
sash = weaves["sash"].resize((128, 128), Image.LANCZOS)
strip = Image.new("RGB", (w, 128))
for k in range(w // 128):
    strip.paste(sash, (k * 128, 0))
put("sash", strip.crop((0, 32, w, 32 + h)))

# ---- faces: normalise each to the mean skin of all six (measured on the plain skin at the cell edges)
faces = load("villager_faces.png")
cells = [faces.crop((cx * 512, cy * 512, cx * 512 + 512, cy * 512 + 512)) for cy in range(3) for cx in range(2)]
names = ["woman", "man", "elder_woman", "elder_man", "girl", "boy"]


def edge_skin(a):
    m = np.concatenate([a[:40, :40].reshape(-1, 3), a[:40, -40:].reshape(-1, 3), a[-40:, :40].reshape(-1, 3),
                        a[-40:, -40:].reshape(-1, 3)])
    return m.mean(axis=0)


fa = [arr(c) for c in cells]
skins = np.array([edge_skin(a) for a in fa])
ref = skins.mean(axis=0)
for n, a, sk in zip(names, fa, skins):
    a = np.clip(a * (ref / sk), 0, 1)
    img = Image.fromarray((a * 255).astype(np.uint8)).resize((R["face_" + n][2], R["face_" + n][3]), Image.LANCZOS)
    put("face_" + n, img, 0.0)
# body skin: the plain skin around the man's face, gently varied by the woman's cheek texture
plain = fa[1][440:512, 0:72] * (ref / skins[1])
put("skin", Image.fromarray((np.clip(plain, 0, 1) * 255).astype(np.uint8)).resize((128, 128), Image.LANCZOS), 0.0)
print("faces: reference skin", np.round(ref * 255).astype(int))

# ---- hair
hair = load("villager_hair.png")
for name, q in (("hair_dark", (0, 0)), ("hair_grey", (0, 1))):
    x, y, w, h = R[name]
    src = quad(hair, *q).resize((w, w), Image.LANCZOS)
    put(name, src.crop((0, 0, w, h)), 0.0)
x, y, w, h = R["braid"]
br = quad(hair, 1, 0)
br = br.crop((0, 0, 128, 512)).resize((w, h * 2), Image.LANCZOS).crop((0, 0, w, h))
put("braid", br, 0.0)

# ---- ornaments: find each item near its expected centre on the green sheet, bleed the background away
orn = arr(quad(hair, 1, 1))
bg = np.median(orn[200:260, 0:30].reshape(-1, 3), axis=0)
cell = R["ornament"][2] // 2
centres = {"blossom_pink": (73, 98), "blossom_white": (71, 251), "leaf": (285, 255), "bead": (75, 392)}
oc = np.zeros((R["ornament"][3], R["ornament"][2], 3), np.float32)
for item, (cx, cy) in centres.items():
    win = orn[max(cy - 70, 0):cy + 70, max(cx - 70, 0):cx + 70]
    d = np.linalg.norm(win - bg, axis=2)
    fg = d > 0.12
    ys, xs = np.nonzero(fg)
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    side = max(y1 - y0, x1 - x0) + 4
    cy2, cx2 = (y0 + y1) // 2, (x0 + x1) // 2
    sq = win[max(cy2 - side // 2, 0):cy2 + side // 2, max(cx2 - side // 2, 0):cx2 + side // 2].copy()
    m = (np.linalg.norm(sq - bg, axis=2) > 0.12).astype(np.float32)
    # bleed: repeatedly average foreground colours into background pixels
    col = sq * m[..., None]
    wsum = m.copy()
    for _ in range(40):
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
    img = Image.fromarray((np.clip(col, 0, 1) * 255).astype(np.uint8)).resize((cell, cell), Image.LANCZOS)
    gx, gy = LAYOUT["ornament_cells"][item]
    oc[gy * cell:(gy + 1) * cell, gx * cell:(gx + 1) * cell] = arr(img)
put("ornament", oc, 0.0)

# ---- props
props = load("villager_props.png")
for name, q in (("wicker", (0, 0)), ("clay", (1, 0)), ("wood", (0, 1)), ("bark", (1, 1))):
    x, y, w, h = R[name]
    put(name, quad(props, *q).resize((w, h), Image.LANCZOS), 0.0)
stone = Image.open(ROOT / "art" / "inbox" / "veg_stone" / "rock_surface.png").convert("RGB")
put("stone", stone.resize((R["stone"][2], R["stone"][3]), Image.LANCZOS), 0.0)
leaves = Image.open(ROOT / "art" / "inbox" / "veg_leaves" / "leaf_bush.png").convert("RGBA")
lw, lh = leaves.size
ground = Image.new("RGBA", leaves.size, (38, 58, 22, 255))
ground.alpha_composite(leaves)
put("greens", ground.convert("RGB").crop((lw // 6, lh // 6, lw * 5 // 6, lh * 5 // 6)).resize((R["greens"][2], R["greens"][3]), Image.LANCZOS), 0.0)

OUT.parent.mkdir(parents=True, exist_ok=True)
Image.fromarray((np.clip(atlas, 0, 1) * 255).astype(np.uint8), "RGBA").save(OUT)
prev = ROOT / "art" / "work" / "villagers" / "atlas_preview.png"
prev.parent.mkdir(parents=True, exist_ok=True)
Image.fromarray((np.clip(atlas[..., :3], 0, 1) * 255).astype(np.uint8)).save(prev)
Image.fromarray((np.clip(atlas[..., 3], 0, 1) * 255).astype(np.uint8)).save(prev.with_name("atlas_mask.png"))
print("wrote", OUT)
