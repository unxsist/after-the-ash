"""Numpy image helpers for Blender's bundled Python (no PIL, no scipy on the build PC).

Convention: images are float32 arrays [row, col, channels] with row 0 at the TOP, values as stored in the file (an sRGB
PNG stays sRGB). load() and save() do the conversion from and to Blender's bottom-up order. Nothing in here makes art: it
loads, filters, composes and labels (contact sheets are diagnostics, not game assets).
"""
import math
import os
import struct
import zlib
from pathlib import Path

import numpy as np

LUMA = np.array([0.2126, 0.7152, 0.0722], np.float32)


# ---------------------------------------------------------------- files

def load(path):
    """Any image Blender can read as RGBA float32 [row, col, 4], top row first, values as stored."""
    import bpy
    im = bpy.data.images.load(os.path.abspath(str(path)), check_existing=False)  # (a relative path would be relative to Blender, not the working directory)
    im.colorspace_settings.name = "Non-Color"
    im.alpha_mode = "STRAIGHT"
    w, h = im.size
    a = np.empty(w * h * 4, np.float32)
    im.pixels.foreach_get(a)
    bpy.data.images.remove(im)
    return a.reshape(h, w, 4)[::-1].copy()


def save(path, a):
    """A PNG (8 bits; [row, col] or 1, 3 or 4 channels, 0..1), filtered and deflated in plain Python."""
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
           + chunk(b"IDAT", zlib.compress(rows.tobytes(), 6)) + chunk(b"IEND", b""))
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_bytes(png)
    return str(path)


def save_jpg(path, a, quality=88):
    """A JPEG through Blender (for docs/progress), from RGB or RGBA in 0..1."""
    import bpy
    if a.ndim == 2:
        a = np.stack([a, a, a], -1)
    h, w = a.shape[:2]
    rgba = np.ones((h, w, 4), np.float32)
    rgba[..., :3] = a[..., :3]
    im = bpy.data.images.new("_jpg", w, h, alpha=False)
    im.colorspace_settings.name = "Non-Color"
    im.pixels.foreach_set(rgba[::-1].ravel())
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    st = scene.render.image_settings
    old = (st.file_format, st.color_mode, st.quality)
    if hasattr(st, "media_type"):
        st.media_type = "IMAGE"
    st.file_format, st.color_mode, st.quality = "JPEG", "RGB", quality
    im.save_render(os.path.abspath(str(path)), scene=scene)
    st.file_format, st.color_mode, st.quality = old
    bpy.data.images.remove(im)
    return str(path)


# ---------------------------------------------------------------- colour

def to_lin(c):
    """sRGB to linear."""
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4).astype(np.float32)


def to_srgb(c):
    """Linear to sRGB."""
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055).astype(np.float32)


def luma(rgb):
    """Rec. 709 luminance of the first three channels."""
    return rgb[..., :3] @ LUMA


def over(rgba, bg=(0.5, 0.5, 0.5)):
    """RGB of a straight-alpha RGBA image composited over a flat colour."""
    al = rgba[..., 3:4]
    return rgba[..., :3] * al + np.asarray(bg, np.float32) * (1 - al)


# ---------------------------------------------------------------- filters

def blur(a, sigma, wrap=True):
    """Gaussian blur through the FFT. wrap=True for tiling textures; wrap=False pads by mirroring first."""
    if sigma <= 0:
        return a.copy()
    if a.ndim == 3:
        return np.stack([blur(a[..., i], sigma, wrap) for i in range(a.shape[2])], -1)
    if not wrap:
        pad = int(min(sigma * 3 + 1, min(a.shape) - 1))
        p = np.pad(a, pad, mode="reflect")
        return blur(p, sigma, True)[pad:-pad, pad:-pad]
    h, w = a.shape
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.rfftfreq(w)[None, :]
    g = np.exp(-2.0 * (np.pi * sigma) ** 2 * (fx * fx + fy * fy))
    return np.fft.irfft2(np.fft.rfft2(a) * g, s=(h, w)).astype(np.float32)


def _kernel_resize_axis(a, n_out, axis, kernel, support):
    n_in = a.shape[axis]
    if n_in == n_out:
        return a
    scale = n_in / n_out
    filt = max(scale, 1.0)
    rad = support * filt
    centers = (np.arange(n_out) + 0.5) * scale - 0.5
    left = np.floor(centers - rad).astype(int)
    width = int(math.ceil(rad * 2)) + 2
    idx = left[:, None] + np.arange(width)[None, :]
    w = kernel((idx - centers[:, None]) / filt)
    w /= np.maximum(w.sum(1, keepdims=True), 1e-8)
    idx = np.clip(idx, 0, n_in - 1)
    b = np.moveaxis(a, axis, 0)
    shape = (n_out, width) + (1,) * (b.ndim - 1)
    out = (b[idx] * w.reshape(shape)).sum(1)
    return np.moveaxis(out, 0, axis).astype(np.float32)


def resize(a, w, h, filter="lanczos"):
    """Separable resize to (h, w): filter is nearest, box (area), bilinear or lanczos."""
    if filter == "nearest":
        ys = ((np.arange(h) + 0.5) * a.shape[0] / h).astype(int)
        xs = ((np.arange(w) + 0.5) * a.shape[1] / w).astype(int)
        return a[ys][:, xs]
    if filter == "box":
        kernel, support = (lambda x: (np.abs(x) <= 0.5).astype(np.float32)), 0.5
    elif filter == "bilinear":
        kernel, support = (lambda x: np.maximum(1.0 - np.abs(x), 0.0)), 1.0
    else:
        def kernel(x):
            x = np.abs(x)
            return np.where(x < 3.0, np.sinc(x) * np.sinc(x / 3.0), 0.0)
        support = 3.0
    return _kernel_resize_axis(_kernel_resize_axis(a, h, 0, kernel, support), w, 1, kernel, support)


def upscale_nearest(a, k):
    """Integer nearest-neighbour upscale (the thumbnail test)."""
    return np.repeat(np.repeat(a, k, 0), k, 1)


def fit(a, w, h, filter="lanczos", bg=None):
    """Resizes to fit inside w x h keeping the aspect ratio, centred on a bg-filled canvas if bg is given."""
    s = min(w / a.shape[1], h / a.shape[0])
    nw, nh = max(1, round(a.shape[1] * s)), max(1, round(a.shape[0] * s))
    r = resize(a, nw, nh, filter)
    if bg is None:
        return r
    canvas = np.empty((h, w) + a.shape[2:], np.float32)
    canvas[...] = bg
    y, x = (h - nh) // 2, (w - nw) // 2
    canvas[y:y + nh, x:x + nw] = r
    return canvas


# ---------------------------------------------------------------- masks

def label(mask):
    """Connected components of a boolean mask (4-connected), run based. Returns (labels int32 with 0 = background,
    count)."""
    h, w = mask.shape
    parent = [0]

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    labels = np.zeros((h, w), np.int32)
    runs_prev = []
    for y in range(h):
        row = mask[y]
        d = np.diff(row.astype(np.int8), prepend=0, append=0)
        starts = np.flatnonzero(d == 1)
        ends = np.flatnonzero(d == -1)
        runs = []
        j = 0
        for s, e in zip(starts.tolist(), ends.tolist()):
            lab = 0
            while j < len(runs_prev) and runs_prev[j][1] <= s:
                j += 1
            k = j
            while k < len(runs_prev) and runs_prev[k][0] < e:
                other = find(runs_prev[k][2])
                if lab == 0:
                    lab = other
                elif other != lab:
                    parent[other] = lab
                k += 1
            if lab == 0:
                parent.append(len(parent))
                lab = len(parent) - 1
            runs.append((s, e, lab))
            labels[y, s:e] = lab
        runs_prev = runs
    roots = np.array([find(i) for i in range(len(parent))], np.int32)
    uniq, compact = np.unique(roots, return_inverse=True)
    if uniq[0] != 0:  # keep background = 0
        compact = compact + 1
    return compact[labels].astype(np.int32), int(compact.max()) if len(compact) else 0


def components(mask, min_area=1):
    """Boxes of connected components, largest first: [{"label", "area", "rect": (x0, y0, x1, y1)}] (x1, y1 exclusive),
    plus the label image."""
    lab, n = label(mask)
    if n == 0:
        return [], lab
    areas = np.bincount(lab.ravel(), minlength=n + 1)
    out = []
    ys, xs = np.nonzero(lab)
    ls = lab[ys, xs]
    x0 = np.full(n + 1, 10 ** 9)
    y0 = np.full(n + 1, 10 ** 9)
    x1 = np.full(n + 1, -1)
    y1 = np.full(n + 1, -1)
    np.minimum.at(x0, ls, xs)
    np.minimum.at(y0, ls, ys)
    np.maximum.at(x1, ls, xs)
    np.maximum.at(y1, ls, ys)
    for i in range(1, n + 1):
        if areas[i] >= min_area:
            out.append({"label": i, "area": int(areas[i]), "rect": (int(x0[i]), int(y0[i]), int(x1[i]) + 1, int(y1[i]) + 1)})
    out.sort(key=lambda c: -c["area"])
    return out, lab


def dilate(mask, r=1):
    """Binary dilation by r pixels (square)."""
    m = mask.copy()
    for _ in range(int(r)):
        p = m.copy()
        p[1:] |= m[:-1]
        p[:-1] |= m[1:]
        p[:, 1:] |= m[:, :-1]
        p[:, :-1] |= m[:, 1:]
        m = p
    return m


def erode(mask, r=1):
    """Binary erosion by r pixels (square)."""
    return ~dilate(~mask, r)


def fill_holes(mask):
    """Fills enclosed background regions of a boolean mask."""
    pad = np.pad(~mask, 1, constant_values=True)
    lab, _ = label(pad)
    outside = lab == lab[0, 0]
    return ~outside[1:-1, 1:-1]


def bleed(rgb, weight, levels=None):
    """Push-pull colour dilation: fills pixels where weight is 0 with colour from the nearest covered pixels, so mipmaps
    never average in a background colour. rgb [h, w, 3], weight [h, w] in 0..1. Covered pixels keep their colour."""
    h, w = weight.shape
    levels = levels or int(math.ceil(math.log2(max(h, w)))) + 1
    pre = [rgb * weight[..., None]]
    wts = [weight.astype(np.float32)]
    for _ in range(levels):
        a, b = pre[-1], wts[-1]
        if min(a.shape[:2]) < 2:
            break
        hh, ww = a.shape[0] // 2, a.shape[1] // 2
        pre.append(a[:hh * 2:2, :ww * 2:2] * 0.25 + a[1:hh * 2:2, :ww * 2:2] * 0.25
                   + a[:hh * 2:2, 1:ww * 2:2] * 0.25 + a[1:hh * 2:2, 1:ww * 2:2] * 0.25)
        wts.append(b[:hh * 2:2, :ww * 2:2] * 0.25 + b[1:hh * 2:2, :ww * 2:2] * 0.25
                   + b[:hh * 2:2, 1:ww * 2:2] * 0.25 + b[1:hh * 2:2, 1:ww * 2:2] * 0.25)
    col = pre[-1] / np.maximum(wts[-1][..., None], 1e-6)
    for lv in range(len(pre) - 2, -1, -1):
        hh, ww = pre[lv].shape[:2]
        up = resize(col, ww, hh, "bilinear")
        wt = wts[lv][..., None]
        have = pre[lv] / np.maximum(wt, 1e-6)
        k = np.clip(wt * 4.0 if lv else (wt > 0).astype(np.float32), 0.0, 1.0)
        col = have * k + up * (1 - k)
    return col.astype(np.float32)


# ---------------------------------------------------------------- drawing on diagnostic sheets

_FONT = {
    " ": "00000000000000000000000000000000000",
    "0": "01110100011001110101110011000101110", "1": "00100011000010000100001000010001110",
    "2": "01110100010000100010001000100011111", "3": "11111000100010000010000011000101110",
    "4": "00010001100101010010111110001000010", "5": "11111100001111000001000011000101110",
    "6": "00110010001000011110100011000101110", "7": "11111000010001000100010000100001000",
    "8": "01110100011000101110100011000101110", "9": "01110100011000101111000010001001100",
    "A": "01110100011000110001111111000110001", "B": "11110100011000111110100011000111110",
    "C": "01110100011000010000100001000101110", "D": "11100100101000110001100011001011100",
    "E": "11111100001000011110100001000011111", "F": "11111100001000011110100001000010000",
    "G": "01110100011000010111100011000101111", "H": "10001100011000111111100011000110001",
    "I": "01110001000010000100001000010001110", "J": "00111000100001000010000101001001100",
    "K": "10001100101010011000101001001010001", "L": "10000100001000010000100001000011111",
    "M": "10001110111010110101100011000110001", "N": "10001100011100110101100111000110001",
    "O": "01110100011000110001100011000101110", "P": "11110100011000111110100001000010000",
    "Q": "01110100011000110001101011001001101", "R": "11110100011000111110101001001010001",
    "S": "01111100001000001110000010000111110", "T": "11111001000010000100001000010000100",
    "U": "10001100011000110001100011000101110", "V": "10001100011000110001100010101000100",
    "W": "10001100011000110101101011010101010", "X": "10001100010101000100010101000110001",
    "Y": "10001100011000101010001000010000100", "Z": "11111000010001000100010001000011111",
    ".": "00000000000000000000000000110001100", ",": "00000000000000000000011000010001000",
    ":": "00000011000110000000011000110000000", ";": "00000011000110000000011000010001000",
    "-": "00000000000000011111000000000000000", "+": "00000001000010011111001000010000000",
    "=": "00000000001111100000111110000000000", "/": "00000000010001000100010001000000000",
    "%": "11000110010001000100010001001100011", "(": "00010001000100001000010000010000010",
    ")": "01000001000001000010000100010001000", "'": "01100001000100000000000000000000000",
    "<": "00010001000100010000010000010000010", ">": "01000001000001000001000100010001000",
    "_": "00000000000000000000000000000011111", "#": "01010010101111101010111110101001010",
    "?": "01110100010000100010001000000000100", "!": "00100001000010000100001000000000100",
    "*": "00000001001010101110101010010000000",
    "[": "01110010000100001000010000100001110", "]": "01110000100001000010000100001001110",
    "{": "00010001000010001000001000010000010", "}": "01000001000010000010001000010001000",
    "~": "00000000000100010101000100000000000", "|": "00100001000010000100001000010000100",
    '"': "01010010100101000000000000000000000", "&": "01100100101010001000101011001001101",
    "^": "00100010101000100000000000000000000", "$": "00100011111010001110001011111000100",
    "@": "01110100010000101101101011010101110",
}


def text(sheet, x, y, s, color=(1.0, 1.0, 1.0), scale=2, shadow=True):
    """Draws a label on an RGB(A) sheet with a built-in 5x7 bitmap font (no PIL here). Lowercase prints as capitals."""
    s = str(s).upper()
    h, w = sheet.shape[:2]
    col = np.asarray(color, np.float32)

    def stamp(px, py, c):
        x0, y0 = max(px, 0), max(py, 0)
        x1, y1 = min(px + scale, w), min(py + scale, h)
        if x0 < x1 and y0 < y1:
            sheet[y0:y1, x0:x1, :3] = c

    if shadow:
        text(sheet, x + scale, y + scale, s, (0.0, 0.0, 0.0), scale, shadow=False)
    cx = x
    for ch in s:
        glyph = _FONT.get(ch, _FONT["?"])
        for i in range(35):
            if glyph[i] == "1":
                stamp(cx + (i % 5) * scale, y + (i // 5) * scale, col)
        cx += 6 * scale
    return cx


def text_width(s, scale=2):
    """Width in pixels of a label drawn by text()."""
    return len(str(s)) * 6 * scale


def paste(sheet, a, x, y):
    """Pastes an RGB, RGBA (composited) or grey image onto an RGB sheet at (x, y), clipped to the sheet."""
    if a.ndim == 2:
        a = np.stack([a, a, a], -1)
    h, w = a.shape[:2]
    H, W = sheet.shape[:2]
    x0, y0 = max(x, 0), max(y, 0)
    x1, y1 = min(x + w, W), min(y + h, H)
    if x0 >= x1 or y0 >= y1:
        return
    src = a[y0 - y:y1 - y, x0 - x:x1 - x]
    if src.shape[2] == 4:
        al = src[..., 3:4]
        sheet[y0:y1, x0:x1, :3] = src[..., :3] * al + sheet[y0:y1, x0:x1, :3] * (1 - al)
    else:
        sheet[y0:y1, x0:x1, :3] = src[..., :3]


def rect(sheet, x0, y0, x1, y1, color, fill=True, width=1):
    """A filled or outlined rectangle on an RGB sheet."""
    c = np.asarray(color, np.float32)
    x0, y0 = max(int(x0), 0), max(int(y0), 0)
    x1, y1 = min(int(x1), sheet.shape[1]), min(int(y1), sheet.shape[0])
    if fill:
        sheet[y0:y1, x0:x1, :3] = c
    else:
        sheet[y0:y0 + width, x0:x1, :3] = c
        sheet[y1 - width:y1, x0:x1, :3] = c
        sheet[y0:y1, x0:x0 + width, :3] = c
        sheet[y0:y1, x1 - width:x1, :3] = c


def outline(mask):
    """The one-pixel inner outline of a boolean mask."""
    return mask & ~erode(mask, 1)
