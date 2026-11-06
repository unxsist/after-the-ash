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
    rgb = seamless(source("world_timber", "timber.png"))
    lin = flatten(to_lin(rgb), 120.0, 0.7)
    save(VILLAGE / "village_timber.png", to_srgb(lin))
    h = height_of(lin, ((0.7, 3.0, 0.7), (3.0, 14.0, 1.0), (14.0, 50.0, 0.4)))
    save(VILLAGE / "village_timber_n.png", normal_of(h, 1.2) * 0.5 + 0.5)


def cmd_yard():
    rgb = seamless(source("world_yard_earth", "yard_earth.png"))
    lin = flatten(to_lin(rgb), 140.0, 0.7)
    save(VILLAGE / "village_yard.png", to_srgb(lin))
    h = height_of(lin, ((0.7, 3.0, 0.8), (3.0, 14.0, 1.0), (14.0, 50.0, 0.5)))
    save(VILLAGE / "village_yard_n.png", normal_of(h, 1.0) * 0.5 + 0.5)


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
        "cliff": cmd_cliff, "daub": cmd_daub, "stone": cmd_stone, "arrays": cmd_arrays}

for arg in sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []:
    print("==", arg)
    CMDS[arg]()
