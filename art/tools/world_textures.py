"""M8 world: post-processing for the world part's generated textures, on the build PC (no system Python there):

    blender -b --python art/tools/world_textures.py -- ash_macro foam timber yard ash arrays

It only cleans up GPT-image sources from art/inbox/world_*/ and derives maps from them (height, normal, roughness). It
never paints anything. Blender's own Python and numpy do the work: bpy loads the PNGs, a small writer saves them.

  ash_macro  art/inbox/world_ash_macro/ash_macro.png -> game/assets/textures/terrain/ash_macro.png + ash_macro_n.png
  foam       art/inbox/world_foam_lace/foam_lace.png -> game/assets/textures/terrain/foam_lace.png (a single-channel mask)
  timber     art/inbox/world_timber/timber.png -> game/assets/textures/village/village_timber.png + _n.png
  yard       art/inbox/world_yard_earth/yard_earth.png -> game/assets/textures/village/village_yard.png + _n.png
  ash        art/inbox/world_ash_powder + world_ash_crust -> terrain/ash_{albedo,nrm}.png, ash_crust_{albedo,nrm}.png
  arrays     re-packs terrain/arrays/{albedo,normal}_array.png (as art/tools/pack_terrain_arrays.py; only changed slices)
"""
import json
import struct
import sys
import zlib
from pathlib import Path

import bpy
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art/inbox"
TERRAIN = ROOT / "game/assets/textures/terrain"
VILLAGE = ROOT / "game/assets/textures/village"
LUMA = np.array([0.2126, 0.7152, 0.0722], np.float32)


def load(path):
    """RGBA float32, rows top to bottom, values exactly as stored (sRGB colour stays sRGB)."""
    img = bpy.data.images.load(str(path), check_existing=False)
    img.colorspace_settings.name = "Non-Color"
    img.alpha_mode = "STRAIGHT"
    w, h = img.size
    a = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(a)
    bpy.data.images.remove(img)
    return a.reshape(h, w, 4)[::-1].copy()


def save(path, a):
    """A PNG (8 bits; 1, 3 or 4 channels), with the "up" filter on every row."""
    a = np.clip(a, 0.0, 1.0)
    u8 = (a * 255.0 + 0.5).astype(np.uint8)
    if u8.ndim == 2:
        u8 = u8[..., None]
    h, w, c = u8.shape
    ctype = {1: 0, 3: 2, 4: 6}[c]
    up = u8.astype(np.int16)
    up[1:] -= u8[:-1].astype(np.int16)
    up = (up & 255).astype(np.uint8).reshape(h, w * c)
    rows = np.empty((h, w * c + 1), np.uint8)
    rows[:, 0] = 2
    rows[:, 1:] = up
    rows[0, 0] = 0
    rows[0, 1:] = u8[0].reshape(-1)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, ctype, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(rows.tobytes(), 7)) + chunk(b"IEND", b""))
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_bytes(png)
    print(f"  {Path(path).relative_to(ROOT)} ({len(png) / 1e6:.1f} MB)")


def to_lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def to_srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def blur(a, sigma):
    """Gaussian blur that wraps around (the textures tile), through the FFT."""
    h, w = a.shape[:2]
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.rfftfreq(w)[None, :]
    g = np.exp(-2.0 * (np.pi * sigma) ** 2 * (fx * fx + fy * fy))
    if a.ndim == 2:
        return np.fft.irfft2(np.fft.rfft2(a) * g, s=(h, w)).astype(np.float32)
    return np.stack([blur(a[..., i], sigma) for i in range(a.shape[2])], -1)


def seamless(a, frac=0.1):
    """A soft cross-blend over the seams, for sources that don't quite tile: each edge band fades into the
    continuation from across the image, only as far as the mismatch asks."""
    h, w = a.shape[:2]
    out = a.copy()
    for axis, n in ((1, w), (0, h)):
        ov = int(n * frac)
        ramp = np.linspace(0.0, 1.0, ov, dtype=np.float32)
        ramp = ramp * ramp * (3 - 2 * ramp)
        shape = [1, 1] + [1] * (a.ndim - 2)
        shape[axis] = ov
        ramp = ramp.reshape(shape)
        wrapped = np.roll(out, n // 2, axis=axis)  # the seam is in the middle now
        take = [slice(None)] * a.ndim
        take[axis] = slice(n // 2 - ov // 2, n // 2 - ov // 2 + ov)
        # Replace the band around the seam by a blend of the image and a shifted copy (no seam in that band).
        other = np.roll(wrapped, n // 3, axis=axis)
        band = wrapped[tuple(take)]
        o = other[tuple(take)]
        k = 1.0 - np.abs(ramp * 2.0 - 1.0)
        wrapped[tuple(take)] = band * (1.0 - k) + o * k
        out = np.roll(wrapped, -(n // 2), axis=axis)
    return out


def seam_error(a):
    y = a[..., :3] @ LUMA
    inner = 0.5 * (np.abs(y[:, 1:] - y[:, :-1]).mean() + np.abs(y[1:] - y[:-1]).mean())
    edge = 0.5 * (np.abs(y[:, 0] - y[:, -1]).mean() + np.abs(y[0] - y[-1]).mean())
    return edge / max(inner, 1e-6)


def source(job, name):
    rgb = load(INBOX / job / name)[..., :3]
    print(f"{job}/{name}: {rgb.shape[1]}x{rgb.shape[0]}, seam {seam_error(rgb):.2f} x the neighbour difference")
    if rgb.shape[0] != rgb.shape[1]:
        n = min(rgb.shape[:2])
        rgb = rgb[:n, :n]
    return rgb


def height_of(lin, bands):
    p = np.sqrt(lin @ LUMA)
    h = np.zeros_like(p)
    for lo, hi, wgt, *mode in bands:
        band = blur(p, lo) - blur(p, hi)
        if mode == ["abs"]:
            band = -blur(np.abs(band), lo)
        elif mode == ["inv"]:
            band = -band
        h += wgt * (band - band.mean()) / (band.std() + 1e-6)
    lo, hi = np.percentile(h, [0.5, 99.5])
    return np.clip((h - lo) / (hi - lo), 0.0, 1.0)


def normal_of(h, strength):
    s = strength * h.shape[0] / 48.0
    hs = blur(h, 0.6)
    gx = (np.roll(hs, -1, 1) - np.roll(hs, 1, 1)) * 0.5 * s
    gy = (np.roll(hs, -1, 0) - np.roll(hs, 1, 0)) * 0.5 * s
    n = np.stack([-gx, gy, np.ones_like(h)], -1)  # OpenGL: +Y points up the image
    return n / np.linalg.norm(n, axis=-1, keepdims=True)


def flatten(lin, sigma, strength=1.0):
    """Takes out large-scale brightness drift, which would show as repeats when tiled."""
    y = lin @ LUMA
    low = blur(y, sigma)
    k = (y.mean() / np.maximum(low, 1e-4)) ** strength
    return lin * k[..., None]


def cmd_ash_macro():
    rgb = seamless(source("world_ash_macro", "ash_macro.png"))
    lin = to_lin(rgb)
    print(f"  macro mean linear {float((lin @ LUMA).mean()):.3f}")
    save(TERRAIN / "ash_macro.png", to_srgb(lin))
    h = height_of(lin, ((1.0, 5.0, 0.7), (5.0, 24.0, 1.0), (24.0, 90.0, 0.8)))
    save(TERRAIN / "ash_macro_n.png", normal_of(h, 1.5) * 0.5 + 0.5)
    for f in ("ash_macro", "ash_macro_n"):
        p = TERRAIN / f"{f}.png.import"
        if p.exists():
            p.unlink()  # (Godot's defaults have no mipmaps)
    imports(TERRAIN / "ash_macro.png")
    imports(TERRAIN / "ash_macro_n.png", normal=True)


def cmd_foam():
    rgb = seamless(source("world_foam_lace", "foam_lace.png"))
    save(TERRAIN / "foam_lace.png", rgb @ LUMA)
    imports(TERRAIN / "foam_lace.png")


def cmd_timber():
    surface("world_timber", "timber.png", "village_timber", 1.2, ((0.7, 3.0, 0.7), (3.0, 14.0, 1.0), (14.0, 50.0, 0.4)))


def cmd_yard():
    surface("world_yard_earth", "yard_earth.png", "village_yard", 1.0, ((0.7, 3.0, 0.8), (3.0, 14.0, 1.0), (14.0, 50.0, 0.5)),
            flat=140.0)


def terrain_maps(name, job, file, bands, nstr, rough, rough_var, target, glints=0.0):
    rgb = seamless(source(job, file))
    lin = flatten(to_lin(rgb), 150.0, 0.8)
    lin = lin * (target / float((lin @ LUMA).mean()))
    h = height_of(lin, bands)
    n = normal_of(h, nstr)
    r = rough + rough_var * (h - 0.5) * 2.0
    if glints > 0.0:
        y = lin @ LUMA
        z = (y - blur(y, 3.0)) / np.sqrt(np.maximum(blur((y - blur(y, 3.0)) ** 2, 6.0), 1e-8))
        g = np.clip((z - 2.2) / 1.3, 0.0, 1.0) * glints
        r = r * (1 - g) + 0.15 * g
    save(TERRAIN / f"{name}_albedo.png", np.concatenate([to_srgb(lin), h[..., None]], -1))
    save(TERRAIN / f"{name}_nrm.png", np.concatenate([n * 0.5 + 0.5, np.clip(r, 0.05, 1.0)[..., None]], -1))


def cmd_ash():
    # The ash: powder keeps its pale colour, crust its dark cracks (the height follows the luminance, cracks low).
    terrain_maps("ash", "world_ash_powder", "ash_powder.png", ((0.7, 3.0, 0.3), (3.0, 14.0, 0.9), (14.0, 60.0, 1.0)),
                 1.0, 0.93, -0.04, 0.46, glints=1.0)
    terrain_maps("ash_crust", "world_ash_crust", "ash_crust.png", ((0.7, 3.0, 0.5), (2.0, 10.0, 1.0), (10.0, 40.0, 0.6)),
                 1.25, 0.86, -0.05, 0.34, glints=0.5)


IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality={hq}
compress/lossy_quality=0.7
compress/normal_map={nm}
mipmaps/generate=true
mipmaps/limit=-1
process/fix_alpha_border=true
detect_3d/compress_to=0
"""


def imports(path, normal=False):
    """A VRAM-compressed import with mipmaps, kept if Godot already wrote one with those settings."""
    imp = Path(str(path) + ".import")
    if imp.exists() and "compress/mode=2" in imp.read_text():
        return
    imp.write_text(IMPORT.format(hq="false", nm=1 if normal else 0))  # (as the kit's other textures)


def surface(job, file, out, nstr, bands, flat=120.0, flat_k=0.7):
    rgb = seamless(source(job, file))
    lin = flatten(to_lin(rgb), flat, flat_k)
    a = VILLAGE / f"{out}.png"
    n = VILLAGE / f"{out}_n.png"
    save(a, to_srgb(lin))
    save(n, normal_of(height_of(lin, bands), nstr) * 0.5 + 0.5)
    imports(a)
    imports(n, normal=True)


def cmd_daub():
    surface("world_daub_wall", "daub_wall.png", "village_daub_wall", 0.8, ((0.7, 3.0, 0.7), (3.0, 14.0, 1.0), (14.0, 60.0, 0.7)))


def cmd_stone():
    # (Flatter than the others: the joints must stay dark but no stone may stand out when it repeats.)
    surface("world_stone_wall", "stone_wall.png", "village_stone_wall", 1.3, ((0.7, 3.0, 0.5), (3.0, 14.0, 1.0), (14.0, 60.0, 1.0)),
            flat=90.0, flat_k=0.85)


VEG = ROOT / "game/assets/textures/vegetation"
BLOOM_MATS = ROOT / "game/assets/models/bloom/materials"


def cmd_thatch():
    surface("world_thatch", "thatch.png", "village_thatch", 1.3, ((0.7, 3.0, 0.8), (3.0, 12.0, 1.0), (12.0, 48.0, 0.6)))


def cmd_reed():
    surface("world_reed_mat", "reed_mat.png", "village_reed_mat", 1.0, ((0.7, 2.5, 0.8), (2.5, 10.0, 1.0), (10.0, 40.0, 0.3)))


def cmd_pottery():
    # Four strips, each wrapping left to right: seamless only across X, per strip, and nothing bleeds between strips.
    rgb = source("world_pottery", "pottery.png")
    lin = to_lin(rgb)
    h = height_of(lin, ((0.7, 2.5, 0.7), (2.5, 10.0, 1.0)))
    save(VILLAGE / "village_pottery.png", to_srgb(lin))
    save(VILLAGE / "village_pottery_n.png", normal_of(h, 0.45) * 0.5 + 0.5)


def cmd_cloth():
    rgb = seamless(source("world_cloth", "cloth.png"))
    save(VILLAGE / "village_cloth.png", to_srgb(flatten(to_lin(rgb), 150.0, 0.5)))


def cmd_canopy():
    rgb = seamless(source("world_canopy", "canopy.png"))
    save(VILLAGE / "village_canopy.png", to_srgb(to_lin(rgb)))


def cmd_bark():
    rgb = seamless(source("world_bark_broad", "bark_broad.png"))
    lin = flatten(to_lin(rgb), 150.0, 0.7)
    save(VEG / "bark_broadleaf7.png", to_srgb(lin))
    h = height_of(lin, ((0.7, 3.0, 0.5), (3.0, 16.0, 1.0), (16.0, 60.0, 0.8)))
    save(VEG / "bark_broadleaf7_n.png", normal_of(h, 1.5) * 0.5 + 0.5)


def cmd_rock():
    rgb = seamless(source("world_rock_warm", "rock_warm.png"))
    lin = flatten(to_lin(rgb), 150.0, 0.8)
    save(VEG / "rock_warm.png", to_srgb(lin))
    h = height_of(lin, ((0.7, 3.0, 0.7), (3.0, 16.0, 1.0), (16.0, 60.0, 0.7)))
    save(VEG / "rock_warm_n.png", normal_of(h, 1.2) * 0.5 + 0.5)
    imports(VEG / "rock_warm.png")
    imports(VEG / "rock_warm_n.png", normal=True)


# --- Foliage atlases (as art/tools/veg_process.py, which needs scipy and PIL; the build PC has only Blender's numpy) ---------

ISO = 0.5
RAMP_PX = 5


def neighbours(a):
    return [np.roll(a, s, ax) for ax in (0, 1) for s in (-1, 1)]


def near_distance(mask, n):
    """Distance in pixels to the nearest True pixel, up to n (4-neighbour steps, good enough for a short ramp)."""
    d = np.where(mask, 0.0, float(n + 1))
    for _ in range(n + 1):
        nb = np.min(np.stack(neighbours(d), 0), 0) + 1.0
        d = np.minimum(d, nb)
    return d


def bleed(rgb, a):
    """Push-pull fill: transparent pixels get the colour of the nearest solid ones (no dark or key-coloured mip edges)."""
    w = (a > 0.5).astype(np.float32)
    levels = [(rgb * w[..., None], w)]
    while levels[-1][1].shape[0] > 1:
        c, ww = levels[-1]
        h = c.shape[0] // 2
        levels.append((c.reshape(h, 2, h, 2, 3).sum((1, 3)), ww.reshape(h, 2, h, 2).sum((1, 3))))
    col = levels[-1][0] / np.maximum(levels[-1][1], 1e-6)[..., None]
    for c, ww in reversed(levels[:-1]):
        up = col.repeat(2, 0).repeat(2, 1)
        mine = c / np.maximum(ww, 1e-6)[..., None]
        k = np.clip(ww, 0, 1)[..., None]
        col = mine * k + up * (1 - k)
    return np.where((a > 0.5)[..., None], rgb, col)


def resample(tile, w, h):
    """Bilinear resize of an H x W x C array."""
    sh, sw = tile.shape[:2]
    ys = np.clip((np.arange(h) + 0.5) / h * sh - 0.5, 0, sh - 1)
    xs = np.clip((np.arange(w) + 0.5) / w * sw - 0.5, 0, sw - 1)
    y0, x0 = np.floor(ys).astype(int), np.floor(xs).astype(int)
    y1, x1 = np.minimum(y0 + 1, sh - 1), np.minimum(x0 + 1, sw - 1)
    fy, fx = (ys - y0)[:, None, None], (xs - x0)[None, :, None]
    return (tile[y0][:, x0] * (1 - fx) + tile[y0][:, x1] * fx) * (1 - fy) + (tile[y1][:, x0] * (1 - fx) + tile[y1][:, x1] * fx) * fy


def mip_chain(a):
    out = [a]
    while out[-1].shape[0] > 1:
        x = out[-1]
        h = x.shape[0] // 2
        out.append(x.reshape(h, 2, h, 2).mean((1, 3)))
    return out


def coverage_scales(alpha, levels=12):
    """Per mip, the alpha multiplier that keeps mip 0's coverage at the cut (see veg_process.py)."""
    chain = mip_chain(alpha)
    c0 = (chain[0] >= ISO).mean()

    def bound(a, upper):
        lo, hi = 0.25, 6.0
        for _ in range(30):
            mid = (lo + hi) * 0.5
            c = (a * mid >= ISO).mean()
            if c < c0 or (upper and c <= c0):
                lo = mid
            else:
                hi = mid
        return lo if upper else hi
    out = [min(0.5 * (bound(a, False) + bound(a, True)), 4.0) for a in chain[:levels]]
    while len(out) < levels:
        out.append(out[-1])
    return [round(min(x / out[0], 4.0), 4) for x in out]


def spray_atlas(job, file, key, name, margin=10):
    """A 2 x 2 spray atlas from a flat key colour: each spray re-laid to fill its quadrant, resting on its bottom edge,
    with a crisp silhouette, colour bled under the alpha, a distance ramp in the alpha (mips keep the shape), and the
    stalk points and coverage that the Blender scripts and the foliage shader use."""
    rgb = load(INBOX / job / file)[..., :3]
    print(f"{job}/{file}: {rgb.shape[1]}x{rgb.shape[0]}")
    bg = np.array(key, np.float32) / 255.0
    a = np.clip((np.linalg.norm(rgb - bg, axis=-1) - 0.18) / 0.22, 0.0, 1.0)
    if bg[1] > 0.5:  # green key: only at the edge, or the young leaves lose their colour
        spill = np.clip(rgb[..., 1] - np.maximum(rgb[..., 0], rgb[..., 2]), 0.0, None)
        rgb = rgb.copy()
        rgb[..., 1] -= spill * (1.0 - a)
    else:  # magenta
        spill = np.clip(np.minimum(rgb[..., 0], rgb[..., 2]) - rgb[..., 1], 0.0, None)
        rgb = rgb - spill[..., None] * np.array([1.0, 0.0, 1.0], np.float32) * (1.0 - a[..., None] * 0.5)
    rgba = np.dstack([np.clip(rgb, 0.0, 1.0), a])
    n = rgba.shape[0]
    q = n // 2
    out = np.zeros_like(rgba)
    stalks = []
    for qy in range(2):
        for qx in range(2):
            tile = rgba[qy * q:(qy + 1) * q, qx * q:(qx + 1) * q]
            m = tile[..., 3] > 0.5
            rows = np.nonzero(m.sum(1) >= 2)[0]
            cols = np.nonzero(m.sum(0) >= 2)[0]
            y0, y1, x0, x1 = rows.min(), rows.max() + 1, cols.min(), cols.max() + 1
            bx = np.nonzero(m[y1 - 7:y1].any(0))[0].mean()
            sc = min((q - 2 * margin) / (y1 - y0), (q - 2 * margin) / (x1 - x0))
            w, h = max(1, round((x1 - x0) * sc)), max(1, round((y1 - y0) * sc))
            kx, ky = (q - w) // 2, q - margin - h
            out[qy * q + ky:qy * q + ky + h, qx * q + kx:qx * q + kx + w] = resample(tile[y0:y1, x0:x1], w, h)
            stalks.append([round(float((kx + (bx - x0) * sc) / q), 4), round(float((ky + h) / q), 4)])
    m = out[..., 3] > 0.55
    eroded = np.min(np.stack(neighbours(m), 0), 0)
    mask = eroded | (out[..., 3] > 0.97)
    col = bleed(out[..., :3], mask.astype(np.float32))
    sd = np.where(mask, near_distance(~mask, RAMP_PX + 2) - 0.5, -(near_distance(mask, RAMP_PX + 2) - 0.5))
    alpha = np.clip(ISO + sd / (2 * RAMP_PX), 0.0, 1.0).astype(np.float32)
    # Sprays are authored in sRGB and stay there (the importer treats the PNG as colour).
    save(VEG / f"{name}.png", np.dstack([col, alpha]))
    cov = coverage_scales(alpha)
    # atlas.json (the stalk points) and coverage.json for the build scripts, the materials for the shader.
    ap = VEG / "atlas.json"
    atlas = json.loads(ap.read_text())
    atlas[name]["stalk"] = stalks
    ap.write_text(json.dumps(atlas, indent=1, sort_keys=True) + "\n")
    cp = VEG / "coverage.json"
    covs = json.loads(cp.read_text())
    covs[name] = cov
    cp.write_text(json.dumps(covs, indent=1, sort_keys=True) + "\n")
    arr = "PackedFloat32Array(" + ", ".join(str(x) for x in cov) + ")"
    for mat in BLOOM_MATS.glob("*.tres"):
        s = mat.read_text()
        if f"vegetation/{name}.png" in s and "alpha_mip_scale" in s:
            import re
            mat.write_text(re.sub(r"shader_parameter/alpha_mip_scale = PackedFloat32Array\([^)]*\)",
                                  f"shader_parameter/alpha_mip_scale = {arr}", s))
            print(f"  coverage in {mat.name}")
    print(f"  stalks {stalks}")


def cmd_leaf_oak():
    spray_atlas("world_leaf_oak", "leaf_oak.png", (255, 0, 255), "leaf_oak7")


def cmd_leaf_blossom():
    spray_atlas("world_leaf_blossom", "leaf_blossom.png", (0, 255, 0), "leaf_blossom7")


def cmd_leaf_birch():
    spray_atlas("world_leaf_birch", "leaf_birch.png", (255, 0, 255), "leaf_birch7")


def cmd_leaf_bush():
    spray_atlas("world_leaf_bush", "leaf_bush.png", (255, 0, 255), "leaf_bush7")


def cmd_wattle():
    surface("world_wattle", "wattle.png", "village_wattle", 1.2, ((0.7, 3.0, 0.7), (3.0, 12.0, 1.0), (12.0, 48.0, 0.5)))


def cmd_cliff():
    # Strata along the image X axis, as the shader's side projections want them.
    terrain_maps("cliff", "world_cliff_face", "cliff_face.png", ((0.7, 3.0, 0.6), (3.0, 16.0, 1.0), (16.0, 64.0, 0.9)),
                 1.5, 0.82, -0.08, 0.2)


def cmd_arrays():
    """Rewrites only the changed slices' bytes in the big strips (the other slices stay as they were)."""
    mats = json.loads((TERRAIN / "materials.json").read_text())
    for kind, key in (("albedo", "albedo"), ("normal", "normal")):
        path = TERRAIN / "arrays" / f"{kind}_array.png"
        strip = load(path)
        h = strip.shape[1]
        for i, m in enumerate(mats):
            if m["name"] in ("ash", "ash_crust", "cliff"):
                strip[i * h:(i + 1) * h] = load(TERRAIN / m[key])
                print(f"  slice {i}: {m['name']}")
        save(path, strip)


CMDS = {"ash_macro": cmd_ash_macro, "foam": cmd_foam, "timber": cmd_timber, "yard": cmd_yard, "ash": cmd_ash,
        "cliff": cmd_cliff, "daub": cmd_daub, "stone": cmd_stone, "thatch": cmd_thatch, "reed": cmd_reed,
        "pottery": cmd_pottery, "cloth": cmd_cloth, "canopy": cmd_canopy, "bark": cmd_bark, "rock": cmd_rock,
        "leaf_oak": cmd_leaf_oak, "leaf_blossom": cmd_leaf_blossom, "leaf_birch": cmd_leaf_birch, "leaf_bush": cmd_leaf_bush,
        "wattle": cmd_wattle, "arrays": cmd_arrays}

for arg in sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []:
    print("==", arg)
    CMDS[arg]()
