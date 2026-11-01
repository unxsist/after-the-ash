"""Installs the heroine's GPT textures (art/inbox/heroine_tex) into game/assets/textures/heroine.

    uv run --with pillow --with numpy --with scipy python art/tools/heroine_textures.py [--godot]

- face.png: the frontal face (projected onto the head), skin.png: the skin tile colour-matched to it
- cloth/hair/wood/leather tiles, each with a normal map (<name>_n.png) from its luminance
- trim.png: the gold embroidery band re-laid so it spans u 0.35..0.65 (hero_geo.TRIM_*)
- kit.png: leaves and the flower, each turned upright (stem down) into its own quadrant, colour bled
  under the alpha for clean mipmaps
- aura.png: the ground glow (additive, on black)
From the polish pass (art/inbox/heroine_polish):
- hair_cards.png: eight locks re-laid into columns of 1/8 of the width, root at the top (hero_geo.hair_ribbon)
- iris.png, mantle_wool.png (+ _n), wrap.png (+ _n, the leather wrap), hem_mask.png (the torn hem, L)
- motif.png: the back embroidery, its height filling hero_geo.MOTIF_H of the texture from the bottom
--godot: after `godot --headless --import`, sets VRAM compression + mipmaps (normal maps as RG).
"""
import os
import re
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SRC = os.path.join(ROOT, "art", "inbox", "heroine_tex")
POLISH = os.path.join(ROOT, "art", "inbox", "heroine_polish")
DST = os.path.join(ROOT, "game", "assets", "textures", "heroine")


def load(name, mode="RGB", src=SRC, size=None):
    im = Image.open(os.path.join(src, f"heroine_{name}.png")).convert(mode)
    if size:
        im = im.resize((size, size), Image.LANCZOS)
    return np.asarray(im).astype(np.float32) / 255.0


def save(arr, name, mode="RGB"):
    arr = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(arr, mode).save(os.path.join(DST, name + ".png"), optimize=True)


def srgb_to_lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def lin_to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def normal_map(rgb, strength, blur=1.0):
    lum = rgb @ np.array([0.3, 0.59, 0.11], np.float32)
    lum = ndimage.gaussian_filter(lum, blur, mode="wrap")
    gx = ndimage.sobel(lum, axis=1, mode="wrap")
    gy = ndimage.sobel(lum, axis=0, mode="wrap")
    n = np.stack([-gx * strength, gy * strength, np.ones_like(lum)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return n * 0.5 + 0.5


def bleed(rgba, iters=24):
    """Spreads colour from opaque pixels into transparent ones (mipmaps and filtering stay clean)."""
    rgb = rgba[..., :3].copy()
    a = rgba[..., 3] > 0.05
    filled = a.copy()
    for _ in range(iters):
        acc = np.zeros_like(rgb)
        cnt = np.zeros(rgb.shape[:2], np.float32)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            sh = np.roll(filled, (dy, dx), (0, 1))
            acc += np.roll(rgb, (dy, dx), (0, 1)) * sh[..., None]
            cnt += sh
        new = (~filled) & (cnt > 0)
        rgb[new] = acc[new] / cnt[new][:, None]
        filled |= new
    out = rgba.copy()
    out[..., :3] = rgb
    return out


def face_and_skin():
    face = load("face_front")
    save(face, "face")
    # Skin tone of the face: patches on the cheeks below the paint, the chin and the neck.
    patches = [(560, 600, 330, 380), (560, 600, 645, 695), (690, 735, 470, 555), (780, 860, 430, 600)]
    samples = np.concatenate([face[y0:y1, x0:x1].reshape(-1, 3) for y0, y1, x0, x1 in patches])
    target = srgb_to_lin(np.median(samples, axis=0))
    skin = srgb_to_lin(load("skin"))
    mean = skin.reshape(-1, 3).mean(0)
    skin = lin_to_srgb(skin * (target / mean))
    save(skin, "skin")
    save(normal_map(skin, 2.5, 0.8), "skin_n")
    print("skin tone", np.round(lin_to_srgb(target) * 255))


TILES = {"wool": 4.0, "linen": 5.0, "hair": 3.0, "wood": 4.0, "leather": 5.0, "sash": 5.0}


def tiles():
    for name, strength in TILES.items():
        rgb = load(name)
        save(rgb, name)
        save(normal_map(rgb, strength), name + "_n")


def trim():
    t = load("trim", "RGBA")
    x0, x1 = 405, 620  # the band (outer stitch lines) in the source
    h, w = t.shape[:2]
    band = Image.fromarray((t[:, x0:x1] * 255).astype(np.uint8), "RGBA")
    nx0, nx1 = int(0.35 * 1024), int(0.65 * 1024)
    band = band.resize((nx1 - nx0, 1024), Image.LANCZOS)
    out = np.zeros((1024, 1024, 4), np.float32)
    out[:, nx0:nx1] = np.asarray(band).astype(np.float32) / 255.0
    out = bleed(out, 40)
    save(out, "trim", "RGBA")


# Quadrants of the kit (rows, cols in the source) and how to stand each sprite up: the angle (deg,
# counter-clockwise) that puts its stem at the bottom.
KIT = {
    "leaf_a": ((48, 497), (100, 424), "tl"),
    "leaf_b": ((47, 511), (529, 992), "tr"),
    "flower": ((525, 977), (60, 521), "bl"),
    "leaf_dry": ((531, 961), (626, 934), "br"),
}
KIT_ROT = {"leaf_a": 35.0, "leaf_b": -10.0, "flower": 0.0, "leaf_dry": 35.0}


def kit(debug=False):
    src = load("kit", "RGBA")
    # Shave the 1-2 px colour fringe off the generated alpha edges.
    src[..., 3] = ndimage.minimum_filter(src[..., 3], size=3)
    out = np.zeros((1024, 1024, 4), np.float32)
    for name, ((r0, r1), (c0, c1), quad) in KIT.items():
        pad = 12
        crop = src[max(r0 - pad, 0):r1 + pad, max(c0 - pad, 0):c1 + pad]
        im = Image.fromarray((crop * 255).astype(np.uint8), "RGBA")
        im = im.rotate(KIT_ROT[name], resample=Image.BICUBIC, expand=True)
        a = np.asarray(im)[..., 3]
        ys, xs = np.nonzero(a > 10)
        im = im.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))
        # Fit into the quadrant's inner box (0.03..0.47 of the atlas), bottom-centred (stem at the
        # bottom edge of the box).
        box = int(0.44 * 1024)
        s = min(box / im.width, box / im.height)
        im = im.resize((max(1, int(im.width * s)), max(1, int(im.height * s))), Image.LANCZOS)
        qx = 0 if quad[1] == "l" else 512
        qy = 0 if quad[0] == "t" else 512
        x = qx + int(0.03 * 1024) + (box - im.width) // 2
        y = qy + int(0.03 * 1024) + (box - im.height)
        arr = np.asarray(im).astype(np.float32) / 255.0
        out[y:y + im.height, x:x + im.width] = arr
    out = bleed(out, 40)
    save(out, "kit", "RGBA")


def aura():
    a = load("aura")
    save(a, "aura")


def godot_settings():
    for f in sorted(os.listdir(DST)):
        if not f.endswith(".png.import"):
            continue
        path = os.path.join(DST, f)
        s = open(path).read()
        normal = f.endswith("_n.png.import")
        sets = {"compress/mode": "2", "compress/high_quality": "false",
                "compress/normal_map": "1" if normal else "2", "mipmaps/generate": "true",
                "detect_3d/compress_to": "0", "process/fix_alpha_border": "true"}
        for k, v in sets.items():
            s = re.sub(rf"^{re.escape(k)}=.*$", f"{k}={v}", s, flags=re.M)
        open(path, "w").write(s)
    glb = os.path.join(ROOT, "game", "assets", "models", "heroine", "heroine.glb.import")
    if os.path.exists(glb):
        s = open(glb).read()
        s = re.sub(r"meshes/generate_lods=\w+", "meshes/generate_lods=true", s)
        s = re.sub(r"meshes/create_shadow_meshes=\w+", "meshes/create_shadow_meshes=true", s)
        s = re.sub(r"meshes/light_baking=\d+", "meshes/light_baking=0", s)
        s = re.sub(r"animation/remove_immutable_tracks=\w+", "animation/remove_immutable_tracks=false", s)
        open(glb, "w").write(s)
    print("import settings written")


def hair_cards():
    src = load("hair_cards", "RGBA", POLISH)
    h, w = src.shape[:2]
    a = src[..., 3]
    # Columns: runs of x where the alpha has any coverage, split at the emptiest gaps.
    cov = ndimage.uniform_filter1d(a.mean(0), 9)
    edges = np.linspace(0, w, 9).astype(int)
    for k in range(1, 8):
        lo, hi = edges[k] - w // 24, edges[k] + w // 24
        edges[k] = lo + int(np.argmin(cov[lo:hi]))
    out = np.zeros((1024, 1024, 4), np.float32)
    for k in range(8):
        lock = src[:, edges[k]:edges[k + 1]]
        cols = np.nonzero(lock[..., 3].max(0) > 0.1)[0]
        rows = np.nonzero(lock[..., 3].max(1) > 0.1)[0]
        lock = lock[:rows.max() + 1, cols.min():cols.max() + 1]
        im = Image.fromarray((lock * 255).astype(np.uint8), "RGBA").resize((128 - 6, 1024), Image.LANCZOS)
        out[:, k * 128 + 3:(k + 1) * 128 - 3] = np.asarray(im).astype(np.float32) / 255.0
    out = bleed(out, 30)
    # Colour under zero alpha: the average hair colour (no fringes in the mipmaps).
    save(out, "hair_cards", "RGBA")
    print("hair card columns", edges)


def motif():
    src = load("vine_motif", "RGBA", POLISH)
    a = src[..., 3]
    rows = np.nonzero(a.max(1) > 0.05)[0]
    cols = np.nonzero(a.max(0) > 0.05)[0]
    crop = src[rows.min():rows.max() + 1, cols.min():cols.max() + 1]
    H = 0.92 * 1024
    W = H * crop.shape[1] / crop.shape[0]
    im = Image.fromarray((crop * 255).astype(np.uint8), "RGBA").resize((int(W), int(H)), Image.LANCZOS)
    out = np.zeros((1024, 1024, 4), np.float32)
    x0 = (1024 - im.width) // 2
    out[1024 - im.height:, x0:x0 + im.width] = np.asarray(im).astype(np.float32) / 255.0
    out = bleed(out, 30)
    save(out, "motif", "RGBA")
    print(f"motif: MOTIF_W = {im.width / 1024:.3f}, MOTIF_H = {im.height / 1024:.3f}")


def polish():
    save(load("iris", "RGB", POLISH, 512), "iris")
    wool = load("mantle_wool", "RGB", POLISH, 1024)
    save(wool, "mantle_wool")
    save(normal_map(wool, 4.0), "mantle_wool_n")
    wrap = load("leather_wrap", "RGB", POLISH, 1024)
    save(wrap, "wrap")
    save(normal_map(wrap, 6.0, 1.2), "wrap_n")
    hem = load("hem_mask", "L", POLISH, 1024)
    save(hem, "hem_mask", "L")
    hair_cards()
    motif()


if __name__ == "__main__":
    os.makedirs(DST, exist_ok=True)
    if "--godot" in sys.argv:
        godot_settings()
    elif "--polish" in sys.argv:
        polish()
    else:
        face_and_skin()
        tiles()
        trim()
        kit()
        aura()
        polish()
        print("textures written to", DST)
