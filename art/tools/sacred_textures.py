"""Installs the sacred part's GPT-image art (art/inbox/sacred_*/, Milestone 8) into the game.
It only cleans up generated images (resize, alpha, normal maps from luminance); it paints nothing.

Runs in Blender's Python, because the build PC has no other Python with image support:
    blender -b --python art/tools/sacred_textures.py [-- job ...]        (default: every job whose source exists)

  stone         site_stone.png, site_stone_n.png    1024 limestone, seamless
  moss          site_moss.png, site_moss_n.png      1024 moss, seamless
  lichen        site_lichen.png                     1024 RGBA, alpha from the black background
  echo          site_echo_face.png                  1024 gold light on black, projected on the 3D echo. (The dialogue
                                                    keeps ui/portraits/echo.png: its hair of light reads better in 2D.)
  bloom         site_bloom.png                      1024 RGBA, 2x2 plant cards, colour bled under the alpha
  vines         site_vines.png                      1024 RGBA, four vines, colour bled under the alpha
  butterflies   fauna/butterflies.png               512 RGBA, 2x2
  birds         fauna/birds_top.png                 1024 RGBA, 2x2
  fish          fauna/fish_top.png                  512 RGBA, 2x2
  fur           fauna/deer_fur.png                  512 fur, seamless
"""
import os
import sys

import bpy
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
INBOX = os.path.join(ROOT, "art", "inbox")
SITES = os.path.join(ROOT, "game", "assets", "textures", "sites")
FAUNA = os.path.join(ROOT, "game", "assets", "textures", "fauna")


def load(job, name, size):
    """RGBA float array [row, col, 4], row 0 at the top of the image, resized to size x size."""
    path = os.path.join(INBOX, job, name)
    img = bpy.data.images.load(path)
    img.colorspace_settings.name = "Non-Color"
    w, h = img.size
    has_alpha = img.depth == 32
    img.scale(size, size)
    px = np.empty(size * size * 4, np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    print(f"{name}: {w}x{h}, {'alpha' if has_alpha else 'opaque'}")
    return px.reshape(size, size, 4)[::-1].copy()


def save(path, rgba):
    """Saves a [row, col, 4] float array (row 0 at the top) as an 8-bit PNG."""
    h, w = rgba.shape[:2]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    has_alpha = float(rgba[..., 3].min()) < 0.999
    img = bpy.data.images.new(os.path.basename(path), w, h, alpha=has_alpha, float_buffer=False)
    img.colorspace_settings.name = "Non-Color"
    img.alpha_mode = "STRAIGHT"
    img.pixels.foreach_set(np.clip(rgba[::-1], 0.0, 1.0).astype(np.float32).ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)
    print("wrote", os.path.relpath(path, ROOT), f"{w}x{h}", "RGBA" if has_alpha else "RGB")


def box_blur(a, r):
    for axis in (0, 1):
        pad = [(0, 0)] * a.ndim
        pad[axis] = (r + 1, r)
        c = np.cumsum(np.pad(a, pad, mode="edge"), axis=axis)
        hi = np.take(c, np.arange(2 * r + 1, c.shape[axis]), axis=axis)
        lo = np.take(c, np.arange(0, c.shape[axis] - 2 * r - 1), axis=axis)
        a = (hi - lo) / (2 * r + 1)
    return a


def normal_from_height(h, strength):
    """Tangent-space normal map (wrapping, so seamless sources stay seamless), +Y up in the image."""
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5
    n = np.stack([-dx * strength, dy * strength, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return np.concatenate([n * 0.5 + 0.5, np.ones_like(h)[..., None]], -1)


def luma(rgb):
    return rgb[..., 0] * 0.2126 + rgb[..., 1] * 0.7152 + rgb[..., 2] * 0.0722


def key_alpha(px):
    """Real alpha when the image has it; otherwise a key on the flat magenta background."""
    a = px[..., 3]
    if float(a.min()) < 0.5:
        return px
    r, g, b = px[..., 0], px[..., 1], px[..., 2]
    mag = np.minimum(r, b) - g                       # 1 on pure magenta, around 0 on anything natural
    alpha = 1.0 - np.clip((mag - 0.22) / 0.42, 0.0, 1.0)
    out = px.copy()
    out[..., 3] = alpha
    # take the magenta that bled into the soft edges back out
    edge = (alpha < 0.98)[..., None]
    k = (1.0 - alpha)[..., None]
    fixed = np.clip((px[..., :3] - k * np.array([1.0, 0.0, 1.0], np.float32)) / np.maximum(alpha[..., None], 0.05), 0.0, 1.0)
    out[..., :3] = np.where(edge, fixed, px[..., :3])
    return out


def bleed(px):
    """Fills transparent pixels with the colour of the nearest opaque ones (no dark mip fringes)."""
    a = px[..., 3]
    known = a > 0.8  # the generator leaves junk colours under low alpha: everything softer takes the colour within
    col = px[..., :3] * known[..., None]
    w = known.astype(np.float32)
    for r in (2, 4, 8, 16, 32, 64):
        cb = box_blur(col, r)
        wb = box_blur(w, r)
        fill = (wb > 1e-4) & ~known
        col[fill] = cb[fill] / wb[fill, None]
        known = known | fill
        w = known.astype(np.float32)
        col = col * known[..., None]
    return np.concatenate([col, a[..., None]], -1)


def opaque_with_normal(job, name, out_dir, out, size, strength, blur=1):
    px = load(job, name, size)
    px[..., 3] = 1.0
    save(os.path.join(out_dir, out + ".png"), px)
    save(os.path.join(out_dir, out + "_n.png"), normal_from_height(box_blur(luma(px), blur), strength))


def stone():
    opaque_with_normal("sacred_01_stone", "site_stone_v2.png", SITES, "site_stone", 1024, 6.0)


def moss():
    opaque_with_normal("sacred_04_moss", "site_moss_v2.png", SITES, "site_moss", 1024, 5.0)


def lichen():
    px = load("sacred_05_lichen", "site_lichen.png", 1024)
    px[..., 3] = np.clip((np.max(px[..., :3], axis=-1) - 0.10) / 0.16, 0.0, 1.0)
    save(os.path.join(SITES, "site_lichen.png"), bleed(px))


def echo():
    px = load("sacred_03_echo_face", "echo_face_light.png", 1024)
    px[..., 3] = 1.0
    save(os.path.join(SITES, "site_echo_face.png"), px)


def fur():
    px = load("sacred_11_fur", "deer_fur.png", 512)
    px[..., 3] = 1.0
    save(os.path.join(FAUNA, "deer_fur.png"), px)


def cards(job, name, out_path, size):
    save(out_path, bleed(key_alpha(load(job, name, size))))


def fauna_cards(job, name, out_path, size):
    """Premium wave 2: butterflies and fish. key_alpha keeps anything under 0.22 of magenta opaque, so the translucent fins and the
    wings' soft edges kept the background's pink (pink fins on every fish in the game). Here a hint of magenta already counts as
    see-through: alpha from 0.05, the magenta taken back out of the colour, and the colour under soft or still pinkish pixels
    bled in from the clean ones where it's still pink or below the shaders' cut (the alpha stays as keyed)."""
    px = load(job, name, size)
    r, g, b = px[..., 0], px[..., 1], px[..., 2]
    mag = np.minimum(r, b) - g
    alpha = 1.0 - np.clip((mag - 0.05) / 0.45, 0.0, 1.0)
    k = (1.0 - alpha)[..., None]
    col = np.clip((px[..., :3] - k * np.array([1.0, 0.0, 1.0], np.float32)) / np.maximum(alpha[..., None], 0.05), 0.0, 1.0)
    out = np.concatenate([col, alpha[..., None]], -1).astype(np.float32)
    m2 = np.minimum(out[..., 0], out[..., 2]) - out[..., 1]
    tmp = out.copy()
    tmp[..., 3] = np.where((m2 > 0.03) | (alpha < 0.4), 0.0, np.maximum(alpha, 0.81))  # (soft fins keep their own, decontaminated colour)
    out2 = bleed(tmp)
    out2[..., 3] = alpha
    save(out_path, out2)


JOBS = {
    "stone": ("sacred_01_stone/site_stone_v2.png", stone),
    "moss": ("sacred_04_moss/site_moss_v2.png", moss),
    "lichen": ("sacred_05_lichen/site_lichen.png", lichen),
    "echo": ("sacred_03_echo_face/echo_face_light.png", echo),
    "bloom": ("sacred_06_bloom/site_bloom.png",
              lambda: cards("sacred_06_bloom", "site_bloom.png", os.path.join(SITES, "site_bloom.png"), 1024)),
    "vines": ("sacred_07_vines/site_vines.png",
              lambda: cards("sacred_07_vines", "site_vines.png", os.path.join(SITES, "site_vines.png"), 1024)),
    "butterflies": ("fauna_r2_butterflies/butterflies.png",  # premium wave 2 (was sacred_08_butterflies at 512)
                    lambda: fauna_cards("fauna_r2_butterflies", "butterflies.png", os.path.join(FAUNA, "butterflies.png"), 1024)),
    "birds": ("sacred_09_birds/birds_top.png",
              lambda: cards("sacred_09_birds", "birds_top.png", os.path.join(FAUNA, "birds_top.png"), 1024)),
    "fish": ("fauna_r2_fish/fish_top.png",  # premium wave 2 (was sacred_10_fish at 512)
             lambda: fauna_cards("fauna_r2_fish", "fish_top.png", os.path.join(FAUNA, "fish_top.png"), 1024)),
    "fur": ("sacred_11_fur/deer_fur.png", fur),
}


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name, (src, fn) in JOBS.items():
        if argv and name not in argv:
            continue
        if not os.path.exists(os.path.join(INBOX, src)):
            print("skipped (no source yet):", name)
            continue
        fn()


if __name__ == "__main__":
    main()
