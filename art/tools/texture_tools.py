#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "pillow", "scipy"]
# ///
"""Post-processing for After the Ash's generated 2D art.

The images come from GPT image. This script only cleans
them up for the game; it never paints anything itself.

  terrain [names]   art/inbox/terrain_<name>/<source> -> game/assets/textures/terrain/<name>_{albedo,nrm}.png,
                    materials.json, and previews in build/terrain/
  variants [names]  every raw take of a material, made seamless and tiled 3x3, in art/work/terrain_variants/
  logo [file]       art/inbox/logo/<file> (default LOGO) -> game/assets/ui/logo.png (trimmed, clean alpha, >= 2048 wide)
  keyart [name=file]  the chosen takes in KEYART -> docs/art/key_<name>.jpg (1600 px wide)

Run with: uv run art/tools/texture_tools.py terrain

Terrain maps (1024x1024, tileable):
  <name>_albedo.png  RGB albedo (sRGB), A = height 0..1 (linear; 0.5 is the average ground level)
  <name>_nrm.png     RGB tangent-space normal (OpenGL convention, +Y = up in the image), A = roughness (linear)
"""

import json
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
OUT = ROOT / "game/assets/textures/terrain"
PREVIEW = ROOT / "art/work/terrain_previews"
WORK = ROOT / "art/work"
SIZE = 1024
LUMA = np.array([0.2126, 0.7152, 0.0722], np.float32)


@dataclass
class Material:
    name: str
    source: str               # file in art/inbox/terrain_<name>/
    tile_m: float             # meters of ground one tile covers
    albedo: float             # target mean albedo (linear luminance)
    sat: float = 1.0          # saturation multiplier
    tint: tuple = (1.0, 1.0, 1.0)  # linear RGB multiplier (before the albedo target), to pull the set together
    contrast: float = 1.0     # < 1 softens local contrast (baked occlusion in the source)
    flatten: float = 0.9      # how much low-frequency light/colour variation to remove (0..1)
    flatten_sigma: float = 0.06  # size of "low frequency", as a fraction of the tile
    # Height = weighted luminance band-passes (sigmas in px): bright is high, unless a band's optional 4th
    # entry says "inv" (dark is high), "abs" (anything paler or darker than its surroundings is low, e.g. cracks) or
    # "smooth" (smooth surfaces such as polished pebbles are high, gritty ones low, whatever their colour).
    bands: tuple = ((0.7, 3.0, 1.0), (3.0, 12.0, 0.7), (12.0, 48.0, 0.4))
    height_gamma: float = 1.0
    normal: float = 1.0       # baked normal strength
    rough: float = 0.9        # base roughness
    rough_var: float = -0.06  # roughness change from low to high ground (negative: crevices rougher)
    rough_noise: float = 0.04  # roughness variation from fine albedo detail
    glints: float = 0.0       # bright specks become glossy crystal glints (0..1)
    notes: str = ""


# Priority order (also the order in materials.json). M8: ash, ash_crust and cliff are now built from newer images by
# art/tools/world_textures.py (run on the build PC, in Blender); running `terrain` for those three here brings the old ones back.
MATERIALS = [
    Material("ash", "ash_v3_a.png", 5.0, albedo=0.46, sat=0.35, tint=(0.97, 0.99, 1.03), contrast=0.95,
             bands=((0.7, 3.0, 0.25), (3.0, 14.0, 0.9), (14.0, 60.0, 1.0)), normal=1.0,
             rough=0.93, rough_var=-0.04, glints=1.0,
             notes="Settled powdery ash (v3, M7): soft low wind ripples whose crests run along the image Y axis (the "
                   "wind blew along +X), so the shader turns the top-down projection with the prevailing wind. "
                   "Bright specks are crystal glints: roughness drops to ~0.15 there, so they sparkle under a low sun."),
    Material("rock", "rock_a.png", 6.0, albedo=0.19, sat=0.62, contrast=0.85,
             bands=((0.7, 3.0, 0.6), (3.0, 16.0, 1.0), (16.0, 64.0, 0.9)), normal=1.4,
             rough=0.82, rough_var=-0.08,
             notes="Layered cliff stone for steep slopes. Strata run along the image X axis: in a triplanar "
                   "blend, map texture V to the local up direction on the side projections."),
    Material("grass", "grass_c.png", 4.0, albedo=0.12, sat=1.0, contrast=0.9,
             bands=((0.7, 2.5, 1.0), (2.5, 10.0, 0.8), (10.0, 40.0, 0.3)), normal=0.9,
             rough=0.78, rough_var=-0.10,
             notes="Lush short meadow with clover and tiny flowers. Height is high on blades and flowers, so a "
                   "height blend lets grass poke through soil or ash at the edges."),
    Material("soil", "soil_c.png", 4.0, albedo=0.07, sat=0.9, contrast=0.9, normal=1.1,
             rough=0.86, rough_var=-0.10,
             notes="Dark fertile loam (v2, M7) with crumbs, pebbles, rootlets, leaf bits and a few seedlings: the ground under new life and fields."),
    Material("sand", "sand_a.png", 5.0, albedo=0.33, sat=0.85,
             bands=((0.7, 3.0, 0.7), (3.0, 14.0, 1.0), (14.0, 60.0, 0.6)), normal=0.8,
             rough=0.9, rough_var=-0.04,
             notes="Warm beach sand with faint ripples, for shores."),
    Material("riverbed", "riverbed_c.png", 3.0, albedo=0.08, sat=0.95, contrast=0.9,
             bands=((0.7, 3.0, 0.4), (1.0, 4.0, 1.0, "smooth"), (3.0, 16.0, 0.6)), normal=1.2,
             rough=0.38, rough_var=0.18, rough_noise=0.05,
             notes="Rounded wet river pebbles in dark silt. Glossy (roughness ~0.3 in the mud, drier pebble tops "
                   "~0.5): use under and along running water."),
    Material("moss", "moss_e.png", 3.0, albedo=0.09, sat=0.9, contrast=0.9, normal=1.0,
             bands=((0.7, 3.0, 0.8), (3.0, 12.0, 0.8), (12.0, 48.0, 0.8)),
             rough=0.85, rough_var=-0.06,
             notes="Velvety cushion moss with a little leaf litter, for forest floors, under trees and damp shade."),
    Material("ash_crust", "ash_crust_b.png", 5.0, albedo=0.24, sat=0.3, tint=(0.97, 0.99, 1.03), contrast=0.9,
             bands=((0.7, 3.0, 0.5), (2.0, 10.0, 1.0, "abs"), (10.0, 40.0, 0.6, "inv")), normal=1.2,
             rough=0.86, rough_var=-0.05, glints=0.6,
             notes="Hardened, cracked ash plates: old blight, flats and dried basins."),
    Material("basalt", "basalt_c.png", 5.0, albedo=0.05, sat=0.8, contrast=0.9,
             bands=((0.7, 3.0, 0.8), (3.0, 16.0, 1.0), (16.0, 64.0, 0.8)), normal=1.4,
             rough=0.72, rough_var=-0.10, glints=0.3,
             notes="Dark volcanic rock for the Ember world and cooled lava."),
    # Texture set v2 (assets pass 1): coasts, cliffs, river banks and the living ground.
    Material("cliff", "cliff_a.png", 10.0, albedo=0.2, sat=0.85, contrast=0.95, flatten=0.8,
             bands=((0.7, 3.0, 0.6), (3.0, 16.0, 1.0), (16.0, 64.0, 0.9)), normal=1.5,
             rough=0.82, rough_var=-0.08,
             notes="Stratified cliff face seen straight on: buff sandstone, grey siltstone, shale partings and rusty "
                   "iron bands. Strata run along the image X axis; the shader maps V to the height (up the planet)."),
    Material("wet_sand", "wet_sand_a.png", 4.0, albedo=0.17, sat=0.85, contrast=0.95,
             bands=((0.7, 3.0, 0.6), (3.0, 14.0, 0.8), (14.0, 60.0, 0.4)), normal=0.6,
             rough=0.42, rough_var=-0.05, rough_noise=0.06,
             notes="Firm wet sand of the swash zone with faint swash arcs, bubble holes and shell grit. Glossy."),
    Material("pebbles", "pebbles_a.png", 2.5, albedo=0.15, sat=0.9, contrast=0.92,
             bands=((0.7, 3.0, 0.4), (1.0, 4.0, 1.0, "smooth"), (3.0, 16.0, 0.6)), normal=1.2,
             rough=0.7, rough_var=-0.12, rough_noise=0.05,
             notes="Shingle and river gravel: rounded pebbles and cobbles in coarse sand, for steep beaches and gravel bars."),
    Material("shore_rock", "shore_rock_a.png", 4.0, albedo=0.07, sat=0.9, contrast=0.92,
             bands=((0.7, 3.0, 0.6), (3.0, 16.0, 1.0), (16.0, 64.0, 0.8)), normal=1.3,
             rough=0.45, rough_var=0.15, rough_noise=0.05,
             notes="Tide-line rock with barnacles, limpets, dark weed and small pools. Wet crevices glossy, tops drier."),
    Material("mud", "mud_b.png", 3.0, albedo=0.06, sat=0.9, contrast=0.92,
             bands=((0.7, 3.0, 0.5), (3.0, 14.0, 1.0), (14.0, 60.0, 0.6)), normal=0.8,
             rough=0.4, rough_var=0.2, rough_noise=0.04,
             notes="Wet riverbank mud with pocks, drying lumps and reed fragments. Glossy in the hollows."),
    Material("forest_floor", "forest_floor_a.png", 3.0, albedo=0.08, sat=0.9, contrast=0.9,
             bands=((0.7, 2.5, 1.0), (2.5, 10.0, 0.9), (10.0, 40.0, 0.4)), normal=1.0,
             rough=0.85, rough_var=-0.08,
             notes="Leaf litter, twigs and moss under old trees."),
    Material("meadow", "meadow_b.png", 4.0, albedo=0.12, sat=1.0, contrast=0.9,
             bands=((0.7, 2.5, 1.0), (2.5, 10.0, 0.8), (10.0, 40.0, 0.3)), normal=0.9,
             rough=0.78, rough_var=-0.10,
             notes="Flowering meadow (v2, M7): the grass layer's turf with daisies, buttercups, violets and clover heads."),
    Material("burnt", "burnt_a.png", 5.0, albedo=0.035, sat=0.6, contrast=0.92,
             bands=((0.7, 3.0, 0.6), (2.0, 10.0, 0.8, "abs"), (10.0, 40.0, 0.5)), normal=1.1,
             rough=0.9, rough_var=-0.04,
             notes="Burn scar on the ash plains: charred crust, charcoal and pale ash flakes."),
]
BY_NAME = {m.name: m for m in MATERIALS}


# ---------------------------------------------------------------------------------------------- basics

def srgb_to_linear(c):
    c = np.asarray(c, np.float32)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4).astype(np.float32)


def linear_to_srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055).astype(np.float32)


def load_rgb(path):
    return np.asarray(Image.open(path).convert("RGB"), np.float32) / 255.0


def to8(a):
    return (np.clip(a, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)


def blur(a, sigma, mode="wrap"):
    sig = (sigma, sigma) + (0,) * (a.ndim - 2)
    return ndimage.gaussian_filter(a, sig, mode=mode)


def luma(rgb):
    return rgb @ LUMA


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def resize_periodic(a, size):
    """Lanczos-resample a tileable image without breaking its wrap (resize a 3x3 tiling, keep the middle)."""
    h, w = a.shape[:2]
    big = np.tile(a, (3, 3) + (1,) * (a.ndim - 2))
    chans = [big] if a.ndim == 2 else [big[..., i] for i in range(a.shape[2])]
    out = [np.asarray(Image.fromarray(np.ascontiguousarray(c, np.float32)).resize((3 * size, 3 * size), Image.LANCZOS))
           [size:2 * size, size:2 * size] for c in chans]
    return out[0] if a.ndim == 2 else np.stack(out, -1)


# ---------------------------------------------------------------------------------------------- seamless

def _min_cut(cost, cyclic):
    """Cheapest path through cost (L, ov), one column per row, moving at most one column per row.

    cyclic: the path must also wrap (its last column is next to its first), for an image that already tiles
    along the path direction."""
    L, ov = cost.shape
    inf = np.float32(1e30)
    if cyclic:
        acc = np.full((ov, ov), inf, np.float32)  # [start column, current column]
        acc[np.arange(ov), np.arange(ov)] = cost[0]
    else:
        acc = cost[0][None].copy()
    back = np.zeros((L,) + acc.shape, np.int8)
    for i in range(1, L):
        left = np.concatenate([np.full((acc.shape[0], 1), inf, np.float32), acc[:, :-1]], 1)
        right = np.concatenate([acc[:, 1:], np.full((acc.shape[0], 1), inf, np.float32)], 1)
        stack = np.stack([left, acc, right])
        k = stack.argmin(0)
        acc = np.take_along_axis(stack, k[None], 0)[0] + cost[i]
        back[i] = k - 1
    if cyclic:
        s = np.arange(ov)
        ends = np.stack([np.roll(acc, 1, 1)[s, s], acc[s, s], np.roll(acc, -1, 1)[s, s]])  # end at s-1, s, s+1
        ends[0, 0] = ends[2, -1] = inf
        k, start = np.unravel_index(ends.argmin(), ends.shape)
        row, c = start, start + k - 1
    else:
        row, c = 0, int(acc[0].argmin())
    path = np.empty(L, int)
    path[-1] = c
    for i in range(L - 1, 0, -1):
        path[i - 1] = path[i] + back[i, row, path[i]]
    return path


def _seam_x(img, ov, cyclic, feather=2.0):
    """Make img tile horizontally: the right ov columns move to the left and meet the left edge along a
    minimum-error cut. Returns width w - ov."""
    h, w, _ = img.shape
    a, b = img[:, w - ov:], img[:, :ov]  # a continues the right edge, b leads into the interior
    diff = blur(a, 1.0, "nearest") - blur(b, 1.0, "nearest")
    cost = (diff ** 2).sum(-1)
    margin = int(3 * feather) + 1
    cost[:, :margin] += 1e3
    cost[:, ov - margin:] += 1e3
    path = _min_cut(cost.astype(np.float32), cyclic)
    mask = (np.arange(ov)[None, :] >= path[:, None]).astype(np.float32)
    mask = ndimage.gaussian_filter(mask, feather, mode=("wrap" if cyclic else "nearest", "nearest"))
    mask[:, 0], mask[:, -1] = 0.0, 1.0
    out = img[:, :w - ov].copy()
    out[:, :ov] = a * (1 - mask[..., None]) + b * mask[..., None]
    return out


def make_seamless(img, ov_frac=0.12):
    ov = int(min(img.shape[:2]) * ov_frac)
    img = _seam_x(img, ov, cyclic=False)
    return _seam_x(img.transpose(1, 0, 2), ov, cyclic=True).transpose(1, 0, 2)


def flatten(lin, strength, sigma, mode):
    """Divide out low-frequency light and colour variation (per channel, in linear light)."""
    if strength <= 0:
        return lin
    low = np.maximum(blur(lin, sigma, mode), 1e-4)
    return lin * (lin.reshape(-1, 3).mean(0) / low) ** strength


# ---------------------------------------------------------------------------------------------- material

def square_source(img):
    h, w = img.shape[:2]
    s = min(h, w)
    y, x = (h - s) // 2, (w - s) // 2
    return img[y:y + s, x:x + s]


def build_albedo(m, src, size=SIZE):
    lin = srgb_to_linear(square_source(src))
    n = lin.shape[0]
    lin = flatten(lin, m.flatten, n * m.flatten_sigma, "reflect")
    lin = make_seamless(lin)
    lin = flatten(lin, m.flatten, lin.shape[0] * m.flatten_sigma, "wrap")
    lin = np.maximum(resize_periodic(lin, size), 0.0)
    # Local contrast (around a ~2.5% neighbourhood), saturation, palette tint, target albedo.
    y = np.maximum(luma(lin), 1e-4)
    if m.contrast != 1.0:
        lin = lin * ((y / np.maximum(blur(y, size * 0.025), 1e-4)) ** (m.contrast - 1))[..., None]
        y = np.maximum(luma(lin), 1e-4)
    lin = y[..., None] + (lin - y[..., None]) * m.sat
    lin = np.maximum(lin * np.array(m.tint, np.float32), 0.0)
    lin *= m.albedo / luma(lin).mean()
    # Keep it physically plausible: soft shoulder above 0.7, floor at 0.02.
    hi = 0.7
    lin = np.where(lin > hi, hi + 0.2 * np.tanh((lin - hi) / 0.2), lin)
    return np.clip(lin, 0.02, 0.9)


def build_height(m, lin):
    p = np.sqrt(luma(lin))  # perceptual brightness
    h = np.zeros_like(p)
    for lo, hi, wgt, *mode in m.bands:
        band = blur(p, lo) - blur(p, hi)
        if mode == ["inv"]:
            band = -band
        elif mode == ["abs"]:
            band = -blur(np.abs(band), lo)
        elif mode == ["smooth"]:
            band = -blur(np.abs(band), hi)
        h += wgt * (band - band.mean()) / (band.std() + 1e-6)
    lo, hi = np.percentile(h, [0.5, 99.5])
    h = np.clip((h - lo) / (hi - lo), 0.0, 1.0)
    if m.height_gamma != 1.0:
        h = h ** m.height_gamma
    return h


def build_normal(m, h):
    s = m.normal * h.shape[0] / 48.0  # strength 1: a full 0..1 height change over 48 px is a 45 degree slope
    hs = blur(h, 0.6)
    gx = (np.roll(hs, -1, 1) - np.roll(hs, 1, 1)) * 0.5 * s
    gy = (np.roll(hs, -1, 0) - np.roll(hs, 1, 0)) * 0.5 * s  # d/d(row): rows grow downwards
    n = np.stack([-gx, gy, np.ones_like(h)], -1)  # OpenGL: +Y points up the image
    return n / np.linalg.norm(n, axis=-1, keepdims=True)


def glint_mask(lin):
    """Tiny bright specks (crystal grains): much brighter than their immediate surroundings."""
    y = luma(lin)
    local = blur(y, 3.0)
    spread = np.sqrt(np.maximum(blur((y - local) ** 2, 6.0), 1e-8))
    z = (y - local) / spread
    return smoothstep(2.2, 3.5, z) * smoothstep(1.02, 1.12, y / np.maximum(blur(y, 24.0), 1e-4))


def build_roughness(m, lin, h):
    p = np.sqrt(luma(lin))
    fine = blur(p, 0.7) - blur(p, 4.0)
    r = m.rough + m.rough_var * (h - 0.5) * 2.0 - m.rough_noise * fine / (fine.std() * 2.5 + 1e-6)
    if m.glints > 0:
        g = glint_mask(lin) * m.glints
        r = r * (1 - g) + 0.15 * g
    return np.clip(r, 0.05, 1.0)


def build(m):
    src = INBOX / f"terrain_{m.name}" / m.source
    lin = build_albedo(m, load_rgb(src))
    h = build_height(m, lin)
    n = build_normal(m, h)
    r = build_roughness(m, lin, h)
    return lin, h, n, r


def save_maps(m, lin, h, n, r):
    OUT.mkdir(parents=True, exist_ok=True)
    albedo = np.dstack([to8(linear_to_srgb(lin)), to8(h)])
    Image.fromarray(albedo).save(OUT / f"{m.name}_albedo.png", optimize=True)
    nrm = np.dstack([to8(n * 0.5 + 0.5), to8(r)])
    Image.fromarray(nrm).save(OUT / f"{m.name}_nrm.png", optimize=True)


def write_json():
    data = [{"name": m.name, "tile_m": m.tile_m, "normal_strength": 1.0, "roughness": m.rough,
             "albedo": f"{m.name}_albedo.png", "normal": f"{m.name}_nrm.png", "notes": m.notes}
            for m in MATERIALS]
    (OUT / "materials.json").write_text(json.dumps(data, indent=2) + "\n")


# ---------------------------------------------------------------------------------------------- previews

SUN = np.array([-0.55, 0.45, 0.70], np.float32)  # from the upper left, ~45 degrees up
SUN /= np.linalg.norm(SUN)


def shade(lin, n, r):
    """Quick lit preview: Lambert plus a GGX-ish specular lobe, camera straight down."""
    ndl = np.clip(n @ SUN, 0.0, 1.0)
    hv = SUN + np.array([0, 0, 1], np.float32)
    hv /= np.linalg.norm(hv)
    ndh = np.clip(n @ hv, 0.0, 1.0)
    a2 = np.maximum(r * r, 0.02) ** 2
    d = a2 / (np.pi * ((ndh * ndh) * (a2 - 1) + 1) ** 2)
    spec = 0.04 * d * ndl * 0.25
    col = lin * (0.22 + 1.1 * ndl)[..., None] + spec[..., None]
    return linear_to_srgb(col / (1 + col * 0.15))


def tile(a, k):
    return np.tile(a, (k, k) + (1,) * (a.ndim - 2))


def img(a):
    a = to8(a)
    return Image.fromarray(a)


def font(size):
    try:
        return ImageFont.load_default(size)
    except TypeError:
        return ImageFont.load_default()


def save_previews(m, lin, h, n, r):
    PREVIEW.mkdir(parents=True, exist_ok=True)
    cell = 512
    srgb = img(linear_to_srgb(lin)).resize((cell, cell), Image.LANCZOS)
    lit = img(shade(lin, n, r)).resize((cell, cell), Image.LANCZOS)
    sheet = Image.new("RGB", (cell * 6 + 16, cell * 3), (24, 24, 26))
    for i in range(3):
        for j in range(3):
            sheet.paste(srgb, (j * cell, i * cell))
            sheet.paste(lit, (cell * 3 + 16 + j * cell, i * cell))
    d = ImageDraw.Draw(sheet)
    d.text((12, 8), f"{m.name}  albedo 3x3 ({m.tile_m:g} m tiles)", fill=(255, 255, 255), font=font(28),
           stroke_width=2, stroke_fill=(0, 0, 0))
    d.text((cell * 3 + 28, 8), "lit (normal + roughness)", fill=(255, 255, 255), font=font(28),
           stroke_width=2, stroke_fill=(0, 0, 0))
    sheet.save(PREVIEW / f"{m.name}_tile3x3.jpg", quality=88)


def contact_sheet(maps):
    cell, label = 256, 150
    cols = ["albedo", "height", "normal", "roughness", "lit", "lit 2x2"]
    sheet = Image.new("RGB", (label + cell * len(cols), 40 + cell * len(maps)), (24, 24, 26))
    d = ImageDraw.Draw(sheet)
    for j, c in enumerate(cols):
        d.text((label + j * cell + 8, 10), c, fill=(220, 220, 220), font=font(20))
    for i, (m, lin, h, n, r) in enumerate(maps):
        y = 40 + i * cell
        lit = shade(lin, n, r)
        tiles = [linear_to_srgb(lin), h, n * 0.5 + 0.5, r, lit, tile(lit, 2)]
        for j, t in enumerate(tiles):
            sheet.paste(img(t).resize((cell - 4, cell - 4), Image.LANCZOS), (label + j * cell, y))
        mean = linear_to_srgb(lin.reshape(-1, 3).mean(0))
        d.text((10, y + 8), m.name, fill=(255, 255, 255), font=font(22))
        d.text((10, y + 40), f"{m.tile_m:g} m tile", fill=(180, 180, 180), font=font(16))
        d.text((10, y + 62), f"albedo {luma(lin).mean():.3f}", fill=(180, 180, 180), font=font(16))
        d.rectangle([10, y + 92, 60, y + 132], fill=tuple(int(v * 255) for v in mean))
    sheet.save(PREVIEW / "contact_sheet.jpg", quality=88)


# ---------------------------------------------------------------------------------------------- commands

def cmd_terrain(names):
    todo = [BY_NAME[n] for n in names] if names else MATERIALS
    for m in todo:
        if not (INBOX / f"terrain_{m.name}" / m.source).exists():
            print(f"skip {m.name}: no {m.source}")
            continue
        maps = build(m)
        save_maps(m, *maps)
        save_previews(m, *maps)
        print(f"{m.name}: albedo {luma(maps[0]).mean():.3f}, roughness {maps[3].mean():.2f}")
    OUT.mkdir(parents=True, exist_ok=True)
    write_json()
    # The contact sheet always shows the whole set, read back from the saved maps.
    rows = []
    for m in MATERIALS:
        a, b = OUT / f"{m.name}_albedo.png", OUT / f"{m.name}_nrm.png"
        if a.exists() and b.exists():
            al = np.asarray(Image.open(a), np.float32) / 255.0
            nr = np.asarray(Image.open(b), np.float32) / 255.0
            n = nr[..., :3] * 2 - 1
            rows.append((m, srgb_to_linear(al[..., :3]), al[..., 3], n / np.linalg.norm(n, axis=-1, keepdims=True),
                         nr[..., 3]))
    if rows:
        contact_sheet(rows)


def cmd_variants(names):
    out = WORK / "terrain_variants"
    out.mkdir(parents=True, exist_ok=True)
    for m in ([BY_NAME[n] for n in names] if names else MATERIALS):
        srcs = sorted((INBOX / f"terrain_{m.name}").glob(f"{m.name}_*.png"))
        panels = []
        for s in srcs:
            lin = build_albedo(m, load_rgb(s), size=512)
            p = img(linear_to_srgb(tile(lin, 3))).resize((900, 900), Image.LANCZOS)
            ImageDraw.Draw(p).text((10, 6), s.name, fill=(255, 255, 255), font=font(26), stroke_width=2,
                                   stroke_fill=(0, 0, 0))
            panels.append(p)
        if not panels:
            continue
        sheet = Image.new("RGB", (910 * len(panels), 900), (24, 24, 26))
        for i, p in enumerate(panels):
            sheet.paste(p, (i * 910, 0))
        sheet.save(out / f"{m.name}.jpg", quality=85)
        print(out / f"{m.name}.jpg")


def cmd_logo(args):
    src = INBOX / "logo" / (args[0] if args else LOGO)
    im = np.asarray(Image.open(src).convert("RGBA"), np.float32) / 255.0
    rgb, a = im[..., :3], im[..., 3]
    # Clean alpha: drop faint haze, keep only components that are part of the wordmark (not stray specks).
    a = np.where(a < 0.03, 0.0, a)
    lab, k = ndimage.label(a > 0.25)
    if k:
        sizes = ndimage.sum(np.ones_like(a), lab, range(1, k + 1))
        keep = np.isin(lab, 1 + np.flatnonzero(sizes >= max(40, sizes.max() * 0.0005)))
        near = ndimage.binary_dilation(keep, iterations=6)
        a = np.where(near, a, 0.0)
    # Bleed opaque colour into the soft edge so it never shows a light or dark fringe when filtered.
    solid = a > 0.9
    if solid.any() and not solid.all():
        idx = ndimage.distance_transform_edt(~solid, return_distances=False, return_indices=True)
        bled = rgb[idx[0], idx[1]]
        edge = (a > 0) & ~solid
        rgb = np.where(edge[..., None], bled, rgb)
    ys, xs = np.nonzero(a > 0.02)
    tight = np.dstack([rgb, a])[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    pad = int(0.03 * tight.shape[1])  # transparent margin, also where the art touched the source's edge
    out = np.pad(tight, ((pad, pad), (pad, pad), (0, 0)), mode="edge")
    out[:pad, :, 3] = out[-pad:, :, 3] = out[:, :pad, 3] = out[:, -pad:, 3] = 0.0
    pil = Image.fromarray(to8(out))
    if pil.width < 2048:  # the generator caps around 1.6 MP; upscale the trimmed wordmark to the target width
        pil = pil.resize((2048, round(pil.height * 2048 / pil.width)), Image.LANCZOS)
    dst = ROOT / "game/assets/ui/logo.png"
    dst.parent.mkdir(parents=True, exist_ok=True)
    pil.save(dst, optimize=True)
    # Preview on dark and light grounds.
    PREVIEW.mkdir(parents=True, exist_ok=True)
    w = 1200
    small = pil.resize((w, round(pil.height * w / pil.width)), Image.LANCZOS)
    prev = Image.new("RGB", (w, small.height * 2), (18, 20, 24))
    prev.paste((214, 208, 196), (0, small.height, w, small.height * 2))
    prev.paste(small, (0, 0), small)
    prev.paste(small, (0, small.height), small)
    prev.save(PREVIEW / "logo_check.jpg", quality=88)
    print(f"{dst}: {pil.width}x{pil.height}")


KEYART = {"orbit": ("key_orbit", "key_orbit_c.png"), "ground": ("key_ground", "key_ground_a.png")}  # chosen takes
LOGO = "logo_a.png"


def cmd_keyart(args):
    picks = dict(a.split("=", 1) for a in args)  # override a pick, e.g. orbit=key_orbit_b.png
    dst = ROOT / "docs/art"
    dst.mkdir(parents=True, exist_ok=True)
    for name, (job, default) in KEYART.items():
        pick = picks.get(name, default)
        src = INBOX / job / pick
        if not src.exists():
            print(f"skip {name}: no {src}")
            continue
        im = Image.open(src).convert("RGB")
        if im.width != 1600:
            im = im.resize((1600, round(im.height * 1600 / im.width)), Image.LANCZOS)
        im.save(dst / f"{job}.jpg", quality=90, optimize=True)
        print(dst / f"{job}.jpg", im.size, "from", pick)


if __name__ == "__main__":
    cmd, *rest = sys.argv[1:] or ["terrain"]
    {"terrain": cmd_terrain, "variants": cmd_variants, "logo": cmd_logo, "keyart": cmd_keyart}[cmd](rest)
