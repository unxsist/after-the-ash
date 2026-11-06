"""Milestone 8: installs Liora's beauty-pass textures (art/inbox/liora_*, GPT image through the relay) into
game/assets/textures/heroine. Runs in Blender (numpy and PNG files, no PIL or scipy, so it works on the build PC):

    blender -b --python art/tools/heroine_beauty.py -- [names...] [--godot]

- hair_locks: the lock atlas keyed out of its white background (colour unmixed, RGBA), hair_strands (+ _n)
- lashes: the eyelash atlas keyed out of white
- iris: re-laid so the iris spans 60% of the image (hero_geo.IRIS_R), as the eye shader expects
- face: heroine_face_front.png with everything outside the face and neck (hair, background) replaced by skin
  grown in from the face, so nothing dark or grey ends up on the temples, jaw or neck where the projection stretches
- wool2, linen2, sash2, wood2, bracer, wood_carving: tiles with normal maps from their luminance
- clasp: the carved leaf keyed out of white (+ _n); ash_stain: the dust map
--godot (after `godot --headless --import`): sets VRAM compression and mipmaps on every heroine texture.
"""
import os
import re
import sys

import bpy
import numpy as np

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
INBOX = os.path.join(ROOT, "art", "inbox")
DST = os.path.join(ROOT, "game", "assets", "textures", "heroine")


# --- Images ---------------------------------------------------------------------------------------

def load(path):
    im = bpy.data.images.load(path)
    im.colorspace_settings.name = "Non-Color"
    w, h = im.size
    px = np.zeros(w * h * 4, dtype=np.float32)
    im.pixels.foreach_get(px)
    bpy.data.images.remove(im)
    return px.reshape(h, w, 4)[::-1].copy()


def save(arr, name):
    """arr: (h, w, 3 or 4) in 0..1, row 0 at the top."""
    h, w = arr.shape[:2]
    if arr.shape[2] == 3:
        arr = np.dstack([arr, np.ones((h, w))])
    im = bpy.data.images.new(name, w, h, alpha=True, float_buffer=False)
    im.colorspace_settings.name = "Non-Color"
    im.alpha_mode = "STRAIGHT"
    im.pixels.foreach_set(np.clip(arr[::-1], 0, 1).astype(np.float32).ravel())
    im.filepath_raw = os.path.join(DST, name + ".png")
    im.file_format = "PNG"
    im.save()
    bpy.data.images.remove(im)
    print("wrote", name, w, h)


def _weights(n_in, n_out, a=3.0):
    scale = n_out / n_in
    kscale = min(scale, 1.0)
    support = a / kscale
    xs = (np.arange(n_out) + 0.5) / scale - 0.5
    i0 = np.floor(xs - support).astype(int) + 1
    k = int(np.ceil(support * 2))
    idx = i0[:, None] + np.arange(k)
    d = (idx - xs[:, None]) * kscale
    w = np.sinc(d) * np.sinc(d / a) * (np.abs(d) < a)
    w /= w.sum(1, keepdims=True)
    return idx, w


def resize(arr, h, w, wrap=False):
    """Lanczos, one axis at a time (wrap = the image tiles)."""
    out = arr
    for ax, n in ((0, h), (1, w)):
        n0 = out.shape[ax]
        if n0 == n:
            continue
        idx, wt = _weights(n0, n)
        idx = np.mod(idx, n0) if wrap else np.clip(idx, 0, n0 - 1)
        m = np.moveaxis(out, ax, 0)
        res = np.zeros((n, *m.shape[1:]), dtype=np.float32)
        for i in range(n):
            res[i] = np.tensordot(wt[i], m[idx[i]], axes=(0, 0))
        out = np.moveaxis(res, 0, ax)
    return out


def blur(arr, sigma, wrap=True):
    """Gaussian blur through the FFT (arr: (h, w) or (h, w, c)); wrap=False pads by edge copies."""
    if sigma <= 0:
        return arr
    pad = 0 if wrap else int(sigma * 3) + 1
    a = arr if wrap else np.pad(arr, [(pad, pad), (pad, pad)] + [(0, 0)] * (arr.ndim - 2), mode="edge")
    h, w = a.shape[:2]
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.rfftfreq(w)[None, :]
    g = np.exp(-2 * (np.pi * sigma) ** 2 * (fy * fy + fx * fx))
    if a.ndim == 3:
        g = g[..., None]
    out = np.fft.irfft2(np.fft.rfft2(a, axes=(0, 1)) * g, s=(h, w), axes=(0, 1))
    return out[pad:h - pad, pad:w - pad] if pad else out


LUM = np.array([0.3, 0.59, 0.11], np.float32)


def normal_map(rgb, strength, sigma=1.0):
    lum = blur(rgb[..., :3] @ LUM, sigma)
    gx = (np.roll(lum, -1, 1) - np.roll(lum, 1, 1)) * 2.0 + (np.roll(np.roll(lum, -1, 1), 1, 0) - np.roll(np.roll(lum, 1, 1), 1, 0)) \
        + (np.roll(np.roll(lum, -1, 1), -1, 0) - np.roll(np.roll(lum, 1, 1), -1, 0))
    gy = (np.roll(lum, -1, 0) - np.roll(lum, 1, 0)) * 2.0 + (np.roll(np.roll(lum, -1, 0), 1, 1) - np.roll(np.roll(lum, 1, 0), 1, 1)) \
        + (np.roll(np.roll(lum, -1, 0), -1, 1) - np.roll(np.roll(lum, 1, 0), -1, 1))
    n = np.stack([-gx * strength, gy * strength, np.ones_like(lum)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return n * 0.5 + 0.5


def bleed(rgba, iters=48):
    """Spreads colour from opaque pixels into transparent ones (mipmaps and filtering stay clean)."""
    rgb = rgba[..., :3].copy()
    filled = rgba[..., 3] > 0.05
    for _ in range(iters):
        acc = np.zeros_like(rgb)
        cnt = np.zeros(rgb.shape[:2], np.float32)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            sh = np.roll(filled, (dy, dx), (0, 1))
            acc += np.roll(rgb, (dy, dx), (0, 1)) * sh[..., None]
            cnt += sh
        new = (~filled) & (cnt > 0)
        if not new.any():
            break
        rgb[new] = acc[new] / cnt[new][:, None]
        filled |= new
    # Anything still unreached: the mean colour.
    rgb[~filled] = rgba[..., :3][rgba[..., 3] > 0.5].mean(0) if (rgba[..., 3] > 0.5).any() else 0
    out = rgba.copy()
    out[..., :3] = rgb
    return out


def key_white(rgb, far=0.12, gain=1.0):
    """Alpha and colour of a dark subject drawn on pure white: C = a F + (1 - a). `far` is the blue channel of
    the subject at full coverage (blue is the channel where hair and white differ most)."""
    a = np.clip((1.0 - rgb[..., 2]) / (1.0 - far) * gain, 0.0, 1.0)
    f = (rgb[..., :3] - (1.0 - a[..., None])) / np.maximum(a[..., None], 0.04)
    return np.dstack([np.clip(f, 0, 1), a])


def inbox(job, name):
    return load(os.path.join(INBOX, job, name))


def job_exists(job):
    return os.path.isdir(os.path.join(INBOX, job))


# --- The textures --------------------------------------------------------------------------------

def hair_locks():
    rgba = key_white(inbox("liora_01_hair_locks", "liora_hair_locks.png"), far=0.10)
    rgba = resize(rgba, 1248, 1248)
    # Coverage of the fine hairs holds up in the mipmaps through hero_hair_card's distance-scaled cut.
    rgba[..., 3] = np.clip(rgba[..., 3] * 1.05, 0, 1)
    rgba = bleed(rgba)
    save(rgba, "hair_locks")


def hair_strands():
    rgb = inbox("liora_02_hair_strands", "liora_hair_strands.png")[..., :3]
    rgb = resize(rgb, 1024, 1024, wrap=True)
    save(rgb, "hair_strands")
    save(normal_map(rgb, 5.0, 0.7), "hair_strands_n")


def lashes():
    rgba = key_white(inbox("liora_04_lashes", "liora_lashes.png"), far=0.08, gain=1.25)
    rgba = resize(rgba, 1024, 1024)
    rgba = bleed(rgba)
    save(rgba, "lashes")


def iris():
    src = inbox("liora_03_iris", "liora_iris.png")[..., :3]
    h, w = src.shape[:2]
    # Measure the iris: where a row and a column through the middle stop being sclera.
    lum = src @ LUM
    row, col = lum[h // 2], lum[:, w // 2]
    xs = np.nonzero(row < row[:40].mean() * 0.8)[0]
    ys = np.nonzero(col < col[:40].mean() * 0.8)[0]
    cx, cy = (xs[0] + xs[-1]) / 2, (ys[0] + ys[-1]) / 2
    diam = (xs[-1] - xs[0] + ys[-1] - ys[0]) / 2
    print(f"iris centre {cx:.0f},{cy:.0f}, diameter {diam:.0f} of {w}")
    # Sample a 512 image where the iris spans 60%, in the source's pixels; the sclera repeats beyond its edges.
    n = 512
    s = diam / (0.60 * n)
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    sx = np.clip(cx + (xx + 0.5 - n / 2) * s, 0, w - 1.001)
    sy = np.clip(cy + (yy + 0.5 - n / 2) * s, 0, h - 1.001)
    x0, y0 = sx.astype(int), sy.astype(int)
    tx, ty = (sx - x0)[..., None], (sy - y0)[..., None]
    out = (src[y0, x0] * (1 - tx) * (1 - ty) + src[y0, x0 + 1] * tx * (1 - ty)
           + src[y0 + 1, x0] * (1 - tx) * ty + src[y0 + 1, x0 + 1] * tx * ty)
    save(out, "iris2")


# The painted face's skin in heroine_face_front.png (1024 px): inside the hairline, the jaw, the neck, down
# to the shoulders. Everything outside it (hair, background) is replaced by skin grown in from inside.
FACE_POLY = [(296, 405), (303, 332), (333, 272), (398, 218), (470, 186), (512, 180), (554, 186), (626, 218),
             (691, 272), (721, 332), (728, 405), (734, 470), (716, 560), (690, 640), (664, 700), (672, 800), (722, 870),
             (802, 920), (1024, 985), (1024, 1024), (0, 1024), (0, 985), (222, 920), (302, 870), (352, 800),
             (360, 700), (334, 640), (308, 560), (290, 470)]


def _poly_mask(poly, h, w):
    yy, xx = np.mgrid[0:h, 0:w]
    inside = np.zeros((h, w), bool)
    n = len(poly)
    for i in range(n):
        x0, y0 = poly[i]
        x1, y1 = poly[(i + 1) % n]
        cond = (y0 > yy) != (y1 > yy)
        xint = (x1 - x0) * (yy - y0) / (y1 - y0 if y1 != y0 else 1e-9) + x0
        inside ^= cond & (xx < xint)
    return inside


def face():
    src = load(os.path.join(INBOX, "heroine_tex", "heroine_face_front.png"))[..., :3]
    h, w = src.shape[:2]
    mask = _poly_mask(FACE_POLY, h, w).astype(np.float32)
    keep = blur(mask, 7.0, wrap=False)
    keep = np.clip((keep - 0.5) * 2.0, 0.0, 1.0)  # feathered inward only
    # Normalised convolution from coarse to fine: the skin's colour spreads smoothly outward.
    fill = None
    for sigma in (160.0, 80.0, 40.0, 20.0, 10.0, 5.0):
        num = blur(src * keep[..., None], sigma, wrap=False)
        den = blur(keep, sigma, wrap=False)[..., None]
        est = num / np.maximum(den, 1e-3)
        conf = np.clip(den * 3.0, 0.0, 1.0)
        fill = est if fill is None else fill * (1 - conf) + est * conf
    out = src * keep[..., None] + fill * (1 - keep[..., None])
    save(out, "face2")


def tile(job, fname, name, strength, sigma=0.9, size=1024):
    rgb = inbox(job, fname)[..., :3]
    rgb = resize(rgb, size, size, wrap=True)
    save(rgb, name)
    save(normal_map(rgb, strength, sigma), name + "_n")


def clasp():
    rgba = key_white(inbox("liora_10_clasp", "liora_clasp.png"), far=0.32, gain=3.0)
    rgb = inbox("liora_10_clasp", "liora_clasp.png")[..., :3]
    rgba[..., :3] = rgb
    h, w = rgba.shape[:2]
    a = rgba[..., 3]
    ys, xs = np.nonzero(a > 0.5)
    print("clasp bbox", xs.min(), xs.max(), ys.min(), ys.max(), "of", w, h)
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    crop = rgba[y0:y1, x0:x1]
    # A square texture: the leaf fills the width, centred in height (hero_geo.collar_roll maps it).
    n = crop.shape[1]
    out = np.zeros((n, n, 4), np.float32)
    top = (n - crop.shape[0]) // 2
    out[top:top + crop.shape[0]] = crop
    out = resize(bleed(out), 512, 512)
    print(f"clasp: height/width {crop.shape[0] / crop.shape[1]:.3f}")
    save(out, "clasp")
    save(normal_map(out, 6.0, 0.8), "clasp_n")


def ash_stain():
    g = inbox("liora_11_ash_stain", "liora_ash_stain.png")[..., :3]
    g = resize(g, 512, 512, wrap=True)
    save(g, "ash_stain")


JOBS = {
    "hair_locks": ("liora_01_hair_locks", hair_locks),
    "hair_strands": ("liora_02_hair_strands", hair_strands),
    "iris": ("liora_03_iris", iris),
    "lashes": ("liora_04_lashes", lashes),
    "face": ("heroine_tex", face),
    "wool": ("liora_05_wool_moss", lambda: tile("liora_05_wool_moss", "liora_wool_moss.png", "wool2", 4.0)),
    "linen": ("liora_06_linen", lambda: tile("liora_06_linen", "liora_linen.png", "linen2", 3.0, 0.7)),
    "sash": ("liora_07_sash", lambda: tile("liora_07_sash", "liora_sash.png", "sash2", 4.0, 0.7)),
    "wood": ("liora_08_wood", lambda: tile("liora_08_wood", "liora_wood.png", "wood2", 5.0)),
    "bracer": ("liora_09_bracer", lambda: tile("liora_09_bracer", "liora_bracer.png", "bracer", 7.0, 1.0)),
    "clasp": ("liora_10_clasp", clasp),
    "ash_stain": ("liora_11_ash_stain", ash_stain),
    "wood_carving": ("liora_12_wood_carving", lambda: tile("liora_12_wood_carving", "liora_wood_carving.png", "wood_carving", 9.0, 1.0)),
}


def godot_settings():
    for f in sorted(os.listdir(DST)):
        if not f.endswith(".png.import"):
            continue
        path = os.path.join(DST, f)
        s = open(path, newline="").read()
        normal = f.endswith("_n.png.import")
        sets = {"compress/mode": "2", "compress/high_quality": "false",
                "compress/normal_map": "1" if normal else "2", "mipmaps/generate": "true",
                "detect_3d/compress_to": "0", "process/fix_alpha_border": "true"}
        for k, v in sets.items():
            s = re.sub(rf"^{re.escape(k)}=.*$", f"{k}={v}", s, flags=re.M)
        open(path, "w", newline="").write(s)
    print("import settings written")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    os.makedirs(DST, exist_ok=True)
    if "--godot" in argv:
        godot_settings()
        return
    names = [a for a in argv if not a.startswith("--")] or list(JOBS)
    for n in names:
        job, fn = JOBS[n]
        if job_exists(job):
            fn()
        else:
            print("not there yet:", n)


main()
