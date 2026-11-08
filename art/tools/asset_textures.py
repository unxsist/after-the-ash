"""Texture processing for the premium asset pass, under Blender's bundled Python (the build PC has no system Python; numpy only):

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python art\\tools\\asset_textures.py -- <command> ...

It only cleans up GPT-image sources and derives maps from them: it never paints anything.

Commands (paths relative to the repo root or absolute):
  seam IN                     seam score of a swatch (below 1.3 tiles invisibly; 1.0 = the seam is as busy as any row of pixels)
  swatch IN OUT --tile-m=X [--size=1024] [--normal=1.0] [--rough=0.85,-0.08,0.04] [--delight=0.125] [--bands=default|fine|coarse] [--no-heal]
                              the whole recipe: delight, heal the seams, delight again, height, normal, roughness; writes OUT.png (albedo, sRGB), OUT_n.png (OpenGL +Y),
                              OUT_r.png, OUT_h.png, OUT.json (scores and scale), OUT_tile3x3.jpg (look at this one)
  heal IN OUT                 only make it tile (min-error seams on both axes)
  delight IN OUT [--radius=0.125]  only divide out the heavy blur of its luminance, rescaled to the mean
  normal IN OUT [--strength=1.0]   height from luminance (high-passed), normals from height
  key IN OUT [--key=00FF00] [--tol=0.12,0.32]   chroma key: RGBA with colour dilated into the transparent pixels
  atlas IN OUT [--size=1024] [--pad=12] [--min-area=400] [--key=00FF00]   keyed cut-outs packed by connected component (each sprig upright, stalk down): OUT.png, OUT.json
                              (rect, uv and stalk point per card; UV v up)
  strip IN OUT [--overlap=0.1]   one trim strip: delight, heal along its length only
  trim OUT --size=2048 --px-per-m=512 --gutter=12 name=PATH:HEIGHT_M:WIDTH_M ...
                              compose strips into a trim sheet with bled gutters: OUT.png, OUT_n.png, OUT_r.png, OUT.json (trim.json: per strip v0, v1, texels_per_m, tile_m, height_m)
Everything importable: `from asset_textures import seam_score, heal, delight, height_from_luma, normal_from_height, roughness_rules, chroma_key, pack_atlas, compose_trim`.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "art", "blender"))

import numpy as np  # noqa: E402

from lib import img  # noqa: E402

BANDS = {"default": ((0.7, 3.0, 1.0), (3.0, 12.0, 0.7), (12.0, 48.0, 0.4)), "fine": ((0.7, 2.5, 1.0), (2.5, 10.0, 0.8), (10.0, 40.0, 0.25)),
         "coarse": ((0.7, 3.0, 0.5), (3.0, 16.0, 1.0), (16.0, 64.0, 0.9))}


# ---------------------------------------------------------------- scoring

def seam_score(rgb):
    """How visible the tiling seams are. Returns {"x", "y", "score", "lowfreq"}: x and y compare the wrap-around edge difference with the image's typical neighbouring-pixel difference (1 = invisible);
    lowfreq is the spread of the quadrants' mean brightness, relative to the mean (the big lighting gradients that make repetition show)."""
    y = img.luma(rgb)
    inner_x = float(np.abs(y[:, 1:] - y[:, :-1]).mean())
    inner_y = float(np.abs(y[1:] - y[:-1]).mean())
    sx = float(np.abs(y[:, 0] - y[:, -1]).mean()) / max(inner_x, 1e-6)
    sy = float(np.abs(y[0] - y[-1]).mean()) / max(inner_y, 1e-6)
    h, w = y.shape
    q = [y[:h // 2, :w // 2].mean(), y[:h // 2, w // 2:].mean(), y[h // 2:, :w // 2].mean(), y[h // 2:, w // 2:].mean()]
    return {"x": round(sx, 3), "y": round(sy, 3), "score": round(max(sx, sy), 3), "lowfreq": round(float(np.std(q) / max(np.mean(q), 1e-6)), 4)}


# ---------------------------------------------------------------- seams (from art/tools/texture_tools.py, without its scipy)

def _min_cut(cost, cyclic):
    """Cheapest path through cost (L, ov), one column per row, moving at most one column per row. cyclic: it must also wrap."""
    L, ov = cost.shape
    inf = np.float32(1e30)
    if cyclic:
        acc = np.full((ov, ov), inf, np.float32)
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
        ends = np.stack([np.roll(acc, 1, 1)[s, s], acc[s, s], np.roll(acc, -1, 1)[s, s]])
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


def _seam_x(a, ov, cyclic, feather=2.0):
    """Makes `a` tile horizontally: the right ov columns move to the left and meet the left edge along a minimum-error cut. Returns width w - ov."""
    h, w = a.shape[:2]
    p, q = a[:, w - ov:], a[:, :ov]
    diff = img.blur(p, 1.0, wrap=False) - img.blur(q, 1.0, wrap=False)
    cost = (diff ** 2).sum(-1).astype(np.float32)
    margin = int(3 * feather) + 1
    cost[:, :margin] += 1e3
    cost[:, ov - margin:] += 1e3
    path = _min_cut(cost, cyclic)
    mask = (np.arange(ov)[None, :] >= path[:, None]).astype(np.float32)
    mask = img.blur(mask, feather, wrap=False)
    mask[:, 0], mask[:, -1] = 0.0, 1.0
    out = a[:, :w - ov].copy()
    out[:, :ov] = p * (1 - mask[..., None]) + q * mask[..., None]
    return out


def resize_periodic(a, w, h):
    """Lanczos resize of a tileable image that keeps it tiling (resizes a 3x3 repeat, keeps the middle)."""
    big = np.tile(a, (3, 3) + (1,) * (a.ndim - 2))
    r = img.resize(big, w * 3, h * 3, "lanczos")
    return r[h:2 * h, w:2 * w]


def heal(rgb, overlap=0.1, axes="xy", keep_size=True):
    """The offset-and-heal step, by quilting: the image's far edges overlap its near edges and meet along a minimum-error cut, so no feature is smeared. It loses `overlap` of the image's
    width and height, then scales back. axes "x" heals only along u (for trim strips)."""
    h, w = rgb.shape[:2]
    ov = int(min(h, w) * overlap)
    out = rgb
    if "x" in axes:
        out = _seam_x(out, ov, cyclic=False)
    if "y" in axes:
        t = out.transpose(1, 0, 2)
        out = _seam_x(t, ov, cyclic="x" in axes).transpose(1, 0, 2)
    if keep_size and out.shape[:2] != (h, w):
        if axes == "x":
            big = np.concatenate([out, out, out], 1)
            out = img.resize(big, w * 3, h, "lanczos")[:, w:2 * w]
        else:
            out = resize_periodic(out, w, h)
    return out


# ---------------------------------------------------------------- light

def delight(rgb, radius=0.125, strength=1.0, wrap=True):
    """Removes large-scale and directional lighting: divides the luminance by a heavily blurred copy (radius as a fraction of the image) and rescales to the original mean, in linear light. Small-scale
    cavity darkening stays, the chroma stays. Run with wrap=False on a source that doesn't tile yet."""
    lin = img.to_lin(rgb)
    y = np.maximum(img.luma(lin), 1e-4)
    low = np.maximum(img.blur(y, min(rgb.shape[:2]) * radius, wrap=wrap), 1e-4)
    k = (float(y.mean()) / low) ** strength
    return img.to_srgb(lin * k[..., None])


# ---------------------------------------------------------------- derived maps

def height_from_luma(rgb, bands=BANDS["default"], gamma=1.0):
    """Height from luminance, high-passed: weighted band-passes in pixels (bright is high), normalized to 0..1. Good enough for chiselled and painted materials; dark-but-raised features come out inverted."""
    p = np.sqrt(np.maximum(img.luma(img.to_lin(rgb)), 0.0))
    out = np.zeros_like(p)
    for lo, hi, wgt in bands:
        band = img.blur(p, lo) - img.blur(p, hi)
        out += wgt * (band - band.mean()) / (band.std() + 1e-6)
    a, b = np.percentile(out, [0.5, 99.5])
    out = np.clip((out - a) / max(b - a, 1e-6), 0.0, 1.0)
    return out ** gamma if gamma != 1.0 else out


def normal_from_height(h, strength=1.0):
    """A tangent-space normal map, OpenGL (+Y up the image), as RGB in 0..1, tiling. Strength 1: a full 0..1 height change over 48 px of a 1024 image is 45 degrees."""
    s = strength * h.shape[0] / 48.0
    hs = img.blur(h, 0.6)
    gx = (np.roll(hs, -1, 1) - np.roll(hs, 1, 1)) * 0.5 * s
    gy = (np.roll(hs, -1, 0) - np.roll(hs, 1, 0)) * 0.5 * s
    n = np.stack([-gx, gy, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return n * 0.5 + 0.5


def roughness_rules(rgb, h, base=0.85, var=-0.08, noise=0.04):
    """Authored roughness, not guessed: base value (stone 0.8-0.95, wood 0.8, clay 0.75, wet 0.4), varying with height (var over the 0..1 range; negative: crevices rougher) and fine albedo detail."""
    p = np.sqrt(np.maximum(img.luma(img.to_lin(rgb)), 0.0))
    fine = img.blur(p, 0.7) - img.blur(p, 4.0)
    r = base + var * (h - 0.5) * 2.0 - noise * fine / (fine.std() * 2.5 + 1e-6)
    return np.clip(r, 0.05, 1.0)


def albedo_range(rgb):
    """Checks a colour map's values: share of pixels below sRGB 30/255 or above 240/255 (keep albedo away from pure black and white; light is what makes them)."""
    y = img.luma(rgb)
    return {"mean": round(float(y.mean()), 3), "too_dark": round(float((y < 30 / 255).mean()), 4), "too_bright": round(float((y > 240 / 255).mean()), 4)}


# ---------------------------------------------------------------- chroma key

def chroma_key(rgb, key=(0.0, 1.0, 0.0), tol=(0.12, 0.32)):
    """Keys out a saturated background colour. Returns RGBA with the fringe despilled and colour dilated into the transparent pixels, so mipmaps never average in the key colour. tol: the key strength where alpha starts to fall and where it is fully gone."""
    k = np.asarray(key, np.float32)
    main = int(np.argmax(k))
    others = [i for i in range(3) if i != main]
    # how much of the key's channel stands above the other two
    if k[others[0]] < 0.5 and k[others[1]] < 0.5:
        s = rgb[..., main] - np.maximum(rgb[..., others[0]], rgb[..., others[1]])
    else:  # magenta and friends: two strong channels
        strong = [i for i in range(3) if k[i] >= 0.5]
        weak = [i for i in range(3) if k[i] < 0.5][0]
        s = np.minimum(rgb[..., strong[0]], rgb[..., strong[1]]) - rgb[..., weak]
    t = np.clip((s - tol[0]) / max(tol[1] - tol[0], 1e-6), 0.0, 1.0)
    alpha = 1.0 - t * t * (3 - 2 * t)
    out = rgb.copy()
    if k[others[0]] < 0.5 and k[others[1]] < 0.5:
        out[..., main] = np.minimum(out[..., main], np.maximum(out[..., others[0]], out[..., others[1]]) * 1.05 + 0.02 * (1 - alpha))
    solid = (alpha > 0.98).astype(np.float32)
    col = img.bleed(out, solid)
    col = np.where(alpha[..., None] > 0.98, out, col)
    return np.concatenate([col, alpha[..., None]], -1).astype(np.float32)


# ---------------------------------------------------------------- atlas

def _rotate(a, ang, bg=0.0):
    """Rotates an array by ang radians around its centre onto an enlarged canvas, bilinear."""
    h, w = a.shape[:2]
    c, s = math.cos(ang), math.sin(ang)
    nw = int(abs(w * c) + abs(h * s)) + 2
    nh = int(abs(w * s) + abs(h * c)) + 2
    ys, xs = np.mgrid[0:nh, 0:nw].astype(np.float32)
    xr = xs - nw / 2
    yr = ys - nh / 2
    sx = c * xr + s * yr + w / 2 - 0.5
    sy = -s * xr + c * yr + h / 2 - 0.5
    x0 = np.clip(np.floor(sx).astype(int), 0, w - 2)
    y0 = np.clip(np.floor(sy).astype(int), 0, h - 2)
    fx = np.clip(sx - x0, 0, 1)
    fy = np.clip(sy - y0, 0, 1)
    inside = (sx >= -1) & (sx <= w) & (sy >= -1) & (sy <= h)
    if a.ndim == 3:
        fx, fy, inside = fx[..., None], fy[..., None], inside[..., None]
    out = (a[y0, x0] * (1 - fx) * (1 - fy) + a[y0, x0 + 1] * fx * (1 - fy) + a[y0 + 1, x0] * (1 - fx) * fy + a[y0 + 1, x0 + 1] * fx * fy)
    return np.where(inside, out, bg).astype(np.float32)


def _upright(cut):
    """Rotates a cut-out (RGBA) so its main axis is vertical and its thin end (the stalk) points down. Returns (rotated, stalk x fraction)."""
    al = cut[..., 3] > 0.5
    ys, xs = np.nonzero(al)
    if len(xs) < 8:
        return cut, 0.5
    P = np.stack([xs - xs.mean(), ys - ys.mean()], 1).astype(np.float64)
    vals, vecs = np.linalg.eigh(P.T @ P)
    ax = vecs[:, 1]  # main axis in (x, y); y grows downward in the image
    t = P @ ax
    lo, hi = t.min(), t.max()
    # the stalk's end has the least foliage: compare the pixels in the last 10% of the length at either end
    n_low = (t < lo + (hi - lo) * 0.1).sum()
    n_high = (t > hi - (hi - lo) * 0.1).sum()
    # the thin end goes to +y (down): rotate so that d lands on (0, 1)
    d = ax if n_high < n_low else -ax
    r = _rotate(cut, math.atan2(d[0], d[1]), 0.0)
    ys, xs = np.nonzero(r[..., 3] > 0.5)
    r = r[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    bottom = r[-max(3, r.shape[0] // 20):, :, 3] > 0.5
    cols = np.flatnonzero(bottom.any(0))
    stalk = (cols.mean() + 0.5) / r.shape[1] if len(cols) else 0.5
    return r, float(stalk)


def pack_atlas(rgba, size=1024, pad=12, min_area=400, upright=True):
    """Packs connected components of a keyed image into a square atlas (shelf packing, at one scale that makes them all fit). Returns (atlas RGBA, atlas dict). atlas["cards"][i]: rect_px [x0, y0, x1, y1] (top-left origin), uv [u0, v0, u1, v1] (Blender UVs, v up), stalk_uv
    [u, v], size_px. The colour under transparency is dilated."""
    mask = rgba[..., 3] > 0.5
    comps, lab = img.components(mask, min_area)
    cuts = []
    for c in comps:
        x0, y0, x1, y1 = c["rect"]
        m = (lab[y0:y1, x0:x1] == c["label"])[..., None]
        cut = rgba[y0:y1, x0:x1].copy()
        cut[..., 3:4] = np.where(img.dilate(m[..., 0], 2)[..., None], cut[..., 3:4], 0.0)
        cut = np.pad(cut, ((4, 4), (4, 4), (0, 0)), mode="constant")
        if upright:
            cut, st = _upright(cut)
        else:
            st = 0.5
        cuts.append((cut, st))
    if not cuts:
        raise ValueError("pack_atlas: no components above min_area")
    scale = 1.0
    placed = None
    for _ in range(20):
        order = sorted(range(len(cuts)), key=lambda i: -cuts[i][0].shape[0])
        x, y, shelf = pad, pad, 0
        placed = {}
        ok = True
        for i in order:
            h = max(1, int(cuts[i][0].shape[0] * scale))
            w = max(1, int(cuts[i][0].shape[1] * scale))
            if x + w + pad > size:
                x, y = pad, y + shelf + pad
                shelf = 0
            if y + h + pad > size or w + 2 * pad > size:
                ok = False
                break
            placed[i] = (x, y, w, h)
            x += w + pad
            shelf = max(shelf, h)
        if ok:
            break
        scale *= 0.92
    atlas = np.zeros((size, size, 4), np.float32)
    cards = []
    for i, (x, y, w, h) in sorted(placed.items()):
        cut, st = cuts[i]
        small = img.resize(cut, w, h, "lanczos") if scale != 1.0 else cut
        atlas[y:y + h, x:x + w][small[..., 3] > 0.0] = small[small[..., 3] > 0.0]
        cards.append({"rect_px": [x, y, x + w, y + h], "uv": [round(x / size, 5), round(1 - (y + h) / size, 5), round((x + w) / size, 5), round(1 - y / size, 5)],
                      "stalk_uv": [round((x + st * w) / size, 5), round(1 - (y + h) / size, 5)], "size_px": [w, h]})
    al = atlas[..., 3]
    atlas[..., :3] = img.bleed(atlas[..., :3], (al > 0.98).astype(np.float32))
    return atlas, {"size": size, "pad": pad, "scale": round(scale, 3), "cards": cards}


# ---------------------------------------------------------------- trim sheets

def process_strip(rgb, overlap=0.1):
    """One strip: delight, heal along its length only (top and bottom don't need to match)."""
    a = delight(rgb, 0.125, wrap=False)
    a = heal(a, overlap, axes="x")
    return a


def compose_trim(strips, size=2048, px_per_m=512.0, gutter=12, base_rough=0.85):
    """Stacks strips into one sheet, strips[i] = {"name", "rgb" [h, w, 3] or "path", "height_m", "width_m"}. Each strip spans the full sheet width and tiles along u; its height in pixels comes from height_m x px_per_m, and its source repeats a whole number of times across the width (so tiling holds).
    The gutters bleed each strip's edge rows, so mipmaps don't mix strips. Returns (albedo, normal, roughness, trim dict): trim["strips"][name]: v0, v1 (UV, v up, gutters excluded), y0, y1 (pixels from the top), texels_per_m, height_m, tile_m."""
    albedo = np.zeros((size, size, 3), np.float32)
    normal = np.zeros((size, size, 3), np.float32)
    normal[...] = (0.5, 0.5, 1.0)
    rough = np.full((size, size), base_rough, np.float32)
    trim = {"size": size, "px_per_m": px_per_m, "gutter": gutter, "strips": {}}
    y = gutter
    for s in strips:
        rgb = s["rgb"] if "rgb" in s else img.load(_p(s["path"]))[..., :3]
        rgb = process_strip(rgb)
        h_px = max(8, int(round(s["height_m"] * px_per_m)))
        one = s["width_m"] * px_per_m
        n = max(1, int(round(size / max(one, 1))))
        tile_w = size // n
        cols = img.resize(rgb, tile_w, h_px, "lanczos")
        if tile_w * n != size:
            tile_w_exact = size / n
            cols = img.resize(rgb, int(round(tile_w_exact)), h_px, "lanczos")
        a = np.tile(cols, (1, n + 1, 1))[:, :size]
        if y + h_px + gutter > size:
            raise ValueError(f"compose_trim: strip {s['name']} doesn't fit: {y + h_px + gutter} px of {size}")
        h = height_from_luma(a, BANDS["fine"])
        albedo[y:y + h_px] = a
        normal[y:y + h_px] = normal_from_height(h, s.get("normal", 1.0))
        rough[y:y + h_px] = roughness_rules(a, h, s.get("rough", base_rough))
        # bleed the edge rows into the gutters
        for g in range(1, gutter + 1):
            if y - g >= 0:
                albedo[y - g] = a[0]
                normal[y - g] = normal[y]
                rough[y - g] = rough[y]
            albedo[y + h_px + g - 1] = a[-1]
            normal[y + h_px + g - 1] = normal[y + h_px - 1]
            rough[y + h_px + g - 1] = rough[y + h_px - 1]
        trim["strips"][s["name"]] = {"y0": y, "y1": y + h_px, "v0": round(1 - (y + h_px) / size, 6), "v1": round(1 - y / size, 6), "texels_per_m": px_per_m, "height_m": round(h_px / px_per_m, 4),
                                     "tile_m": round(size / px_per_m, 4), "repeats": n}
        y += h_px + gutter
    return albedo, normal, rough, trim


# ---------------------------------------------------------------- commands

def _p(path):
    return path if os.path.isabs(path) else os.path.join(ROOT, path)


def _opts(args):
    opt, pos = {}, []
    for a in args:
        if a.startswith("--"):
            k, _, v = a[2:].partition("=")
            opt[k] = v if v else "1"
        else:
            pos.append(a)
    return opt, pos


def process_swatch(rgb, tile_m, size=1024, normal=1.0, rough=(0.85, -0.08, 0.04), delight_radius=0.125, bands="default", do_heal=True):
    """The whole swatch recipe on an RGB array. Returns (albedo, normal RGB, roughness, height, info)."""
    n = min(rgb.shape[:2])
    rgb = rgb[(rgb.shape[0] - n) // 2:(rgb.shape[0] + n) // 2, (rgb.shape[1] - n) // 2:(rgb.shape[1] + n) // 2]
    before = seam_score(rgb)
    a = delight(rgb, delight_radius, wrap=False) if delight_radius else rgb
    if do_heal:
        a = heal(a)
    if delight_radius:
        a = delight(a, delight_radius, 0.8, wrap=True)
    if a.shape[0] != size:
        a = resize_periodic(a, size, size)
    after = seam_score(a)
    h = height_from_luma(a, BANDS[bands])
    nrm = normal_from_height(h, normal)
    r = roughness_rules(a, h, *rough)
    px_per_m = size / tile_m
    info = {"seam_before": before, "seam_after": after, "tile_m": tile_m, "texels_per_m": round(px_per_m, 1), "albedo": albedo_range(a), "normal_mean": nrm.reshape(-1, 3).mean(0).round(3).tolist(),
            "roughness_mean": round(float(r.mean()), 3), "gates": {"seam_ok": after["score"] < 1.3, "normal_ok": bool(np.abs(nrm.reshape(-1, 3).mean(0) - [0.5, 0.5, 1.0]).max() < 0.15), "albedo_ok": albedo_range(a)["too_dark"] < 0.02 and albedo_range(a)["too_bright"] < 0.02}}
    return a, nrm, r, h, info


def cmd_seam(args):
    opt, pos = _opts(args)
    s = seam_score(img.load(_p(pos[0]))[..., :3])
    print(json.dumps(s))
    return s


def cmd_swatch(args):
    opt, pos = _opts(args)
    src = img.load(_p(pos[0]))[..., :3]
    out = _p(pos[1])
    tile_m = float(opt.get("tile-m", "1.0"))
    rough = tuple(float(x) for x in opt.get("rough", "0.85,-0.08,0.04").split(","))
    a, n, r, h, info = process_swatch(src, tile_m, int(opt.get("size", "1024")), float(opt.get("normal", "1.0")), rough, float(opt.get("delight", "0.125")), opt.get("bands", "default"), "no-heal" not in opt)
    img.save(out + ".png", a)
    img.save(out + "_n.png", n)
    img.save(out + "_r.png", r)
    img.save(out + "_h.png", h)
    with open(out + ".json", "w", newline="\n") as f:
        json.dump(info, f, indent=1)
    t = np.tile(img.resize(a, 512, 512, "box"), (3, 3, 1))
    img.save_jpg(out + "_tile3x3.jpg", t, 85)
    print(json.dumps(info))
    return info


def cmd_heal(args):
    opt, pos = _opts(args)
    a = img.load(_p(pos[0]))[..., :3]
    b = heal(a, float(opt.get("overlap", "0.1")))
    img.save(_p(pos[1]), b)
    print("seam", seam_score(a)["score"], "->", seam_score(b)["score"])


def cmd_delight(args):
    opt, pos = _opts(args)
    a = img.load(_p(pos[0]))[..., :3]
    img.save(_p(pos[1]), delight(a, float(opt.get("radius", "0.125")), wrap=False))


def cmd_normal(args):
    opt, pos = _opts(args)
    a = img.load(_p(pos[0]))[..., :3]
    img.save(_p(pos[1]), normal_from_height(height_from_luma(a), float(opt.get("strength", "1.0"))))


def _key_arg(s):
    return tuple(int(s[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def cmd_key(args):
    opt, pos = _opts(args)
    tol = tuple(float(x) for x in opt.get("tol", "0.12,0.32").split(","))
    r = chroma_key(img.load(_p(pos[0]))[..., :3], _key_arg(opt.get("key", "00FF00")), tol)
    img.save(_p(pos[1]), r)
    print(f"opaque {float((r[..., 3] > 0.5).mean()) * 100:.1f}%")


def cmd_atlas(args):
    opt, pos = _opts(args)
    tol = tuple(float(x) for x in opt.get("tol", "0.12,0.32").split(","))
    keyed = chroma_key(img.load(_p(pos[0]))[..., :3], _key_arg(opt.get("key", "00FF00")), tol)
    atlas, data = pack_atlas(keyed, int(opt.get("size", "1024")), int(opt.get("pad", "12")), int(opt.get("min-area", "400")), upright="no-upright" not in opt)  # (--no-upright: the sheet already has its stalks down)
    out = _p(pos[1])
    img.save(out + ".png", atlas)
    with open(out + ".json", "w", newline="\n") as f:
        json.dump(data, f, indent=1)
    print(f"atlas: {len(data['cards'])} cards at scale {data['scale']}")
    return data


def cmd_strip(args):
    opt, pos = _opts(args)
    a = img.load(_p(pos[0]))[..., :3]
    b = process_strip(a, float(opt.get("overlap", "0.1")))
    img.save(_p(pos[1]), b)
    print("seam x", seam_score(a)["x"], "->", seam_score(b)["x"])


def cmd_trim(args):
    opt, pos = _opts(args)
    strips = []
    for item in pos[1:]:
        name, _, rest = item.partition("=")
        path, hm, wm = rest.rsplit(":", 2)
        strips.append({"name": name, "path": path, "height_m": float(hm), "width_m": float(wm)})
    a, n, r, t = compose_trim(strips, int(opt.get("size", "2048")), float(opt.get("px-per-m", "512")), int(opt.get("gutter", "12")))
    out = _p(pos[0])
    img.save(out + ".png", a)
    img.save(out + "_n.png", n)
    img.save(out + "_r.png", r)
    with open(out + ".json", "w", newline="\n") as f:
        json.dump(t, f, indent=1)
    print(json.dumps(t))
    return t


COMMANDS = {"seam": cmd_seam, "swatch": cmd_swatch, "heal": cmd_heal, "delight": cmd_delight, "normal": cmd_normal, "key": cmd_key, "atlas": cmd_atlas, "strip": cmd_strip, "trim": cmd_trim}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if not argv or argv[0] not in COMMANDS:
        print(__doc__)
    else:
        COMMANDS[argv[0]](argv[1:])
