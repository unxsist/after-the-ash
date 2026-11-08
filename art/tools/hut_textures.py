"""The hut kit's textures, from the GPT images in art/inbox/buildings_*: only cleans them up, tiles, keys and derives maps; it paints nothing.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python art\\tools\\hut_textures.py -- [panels] [turf] [trim] [cards]

  panels  buildings_daub_panels  ->  village_daub_panels(.png, _n.png), art/blender/village/hut_panels.json (the eight cells in UV)
  turf    buildings_swatch_turf  ->  village_turf(.png, _n.png): tile 2.5 m
  trim    buildings_trim_*       ->  village_hut_trim(.png, _n.png), art/blender/village/hut_trim.json
  cards   buildings_sprig_turf, _sprig_ivy, buildings_blossom_drifts, _blossom_sprigs, buildings_grass_wisps  ->  village_hut_cards.png, art/blender/village/hut_cards.json (rects by kind)
  straw   buildings_straw_swaths ->  village_hut_straw.png, art/blender/village/hut_straw.json (fresh and weathered swaths)
  curtain buildings_curtain_cloth -> village_curtain(.png, _n.png): 1 x 2 m
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "art", "blender"))
sys.path.insert(0, HERE)

import numpy as np  # noqa: E402

from lib import export, img  # noqa: E402
import asset_textures as tex  # noqa: E402

TEX = os.path.join(ROOT, "game", "assets", "textures", "village")
VILLAGE = os.path.join(ROOT, "art", "blender", "village")
INBOX = os.path.join(ROOT, "art", "inbox")
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def save(name, a, normal=False):
    path = os.path.join(TEX, name + ".png")
    img.save(path, a)
    export.texture_import_settings(path, normal=normal)
    return path


def panels():
    # Two sheets of the same panels from the relay: buildings_r_daub_worn (the weathering is right, the paint almost gone, the clay grey) and buildings_r_daub_worn2 (readable paint, warm clay, too clean).
    # Mixed by the worn sheet's own relief: its raised flakes show it, its hollows and cracks keep the second sheet's paint and clay, so the paint breaks along the surface. Only a mix of the two images.
    a1 = img.load(os.path.join(INBOX, "buildings_r_daub_worn", "daub_worn.png"))[..., :3]
    a2 = img.load(os.path.join(INBOX, "buildings_r_daub_worn2", "daub_worn2.png"))[..., :3]
    h1, w1 = a1.shape[:2]
    lum = a1 @ np.array((0.3, 0.59, 0.11), np.float32)
    blur = img.resize(img.resize(lum[..., None], w1 // 24, h1 // 24, "box"), w1, h1, "lanczos")[..., 0]
    hp = lum - blur
    keep = np.clip(0.62 - hp * 7.0, 0.0, 1.0)[..., None]
    keep = keep * 0.8 + 0.2
    a = a2 * keep + a1 * (1.0 - keep)
    a = np.clip(a, 0.0, 1.0)
    h, w = a.shape[:2]
    img.save_jpg(os.path.join(ROOT, "build", "bu", "daub_mix.jpg"), a)
    nrm = tex.normal_from_height(tex.height_from_luma(a, tex.BANDS["coarse"]), 0.7)  # ("fine" brought out the painted stipple: orange peel at 4 m)
    save("village_daub_panels", a)
    save("village_daub_panels_n", nrm, normal=True)
    cells = []
    for row in range(2):
        for col in range(4):
            # (u0, v0, u1, v1); v0 = the panel's bottom edge, the ground
            cells.append([round(col / 4 + 0.004, 5), round(1 - (row + 1) / 2 + 0.006, 5), round((col + 1) / 4 - 0.004, 5), round(1 - row / 2 - 0.006, 5)])
    with open(os.path.join(VILLAGE, "hut_panels.json"), "w", newline="\n") as f:
        json.dump({"source": "art/inbox/buildings_r_daub_worn/daub_worn.png", "panel_m": [1.35, 1.8], "panels": cells}, f, indent=1)
    print("panels:", w, h)


def turf():
    a = img.load(os.path.join(INBOX, "buildings_r_swatch_moss", "swatch_moss.png"))[..., :3]
    albedo, nrm, rough, height, info = tex.process_swatch(a, 2.5, 1024, 1.3, (0.95, -0.05, 0.03))
    print("turf: seam", info["seam_before"], "->", info["seam_after"], info["gates"])
    save("village_turf", albedo)
    save("village_turf_n", nrm, normal=True)
    img.save_jpg(os.path.join(ROOT, "build", "bu", "turf_tile3x3.jpg"), np.tile(img.resize(albedo, 512, 512, "box"), (3, 3, 1)))


def trim():
    strips = [
        {"name": "thatch", "path": os.path.join(INBOX, "buildings_trim_thatch", "trim_thatch.png"), "height_m": 1.0, "width_m": 1.5, "normal": 1.4, "rough": 0.95},
        # (buildings_r_trim_old_timber took the unused edge strip's place, same height, so the others' rows don't move)
        {"name": "timber_old", "path": os.path.join(INBOX, "buildings_r_trim_old_timber", "trim_old_timber.png"), "height_m": 0.5, "width_m": 1.5, "normal": 1.5, "rough": 0.9},
        # (buildings_trim_log, not _timber: at 8 m the first strip read as smooth plank)
        {"name": "timber", "path": os.path.join(INBOX, "buildings_trim_log", "trim_log.png"), "height_m": 0.5, "width_m": 1.5, "normal": 1.5, "rough": 0.88},
        {"name": "wattle", "path": os.path.join(INBOX, "buildings_trim_wattle", "trim_wattle.png"), "height_m": 0.75, "width_m": 1.5, "normal": 1.3, "rough": 0.9},
        # (buildings_trim_stone came back letterboxed on white, and the fieldstones read better on the triplanar rock texture: not in the sheet)
        {"name": "rope", "path": os.path.join(INBOX, "buildings_trim_rope", "trim_rope.png"), "height_m": 0.25, "width_m": 0.4, "normal": 1.2, "rough": 0.92},
    ]
    strips = [st for st in strips if os.path.exists(st["path"])]
    albedo, nrm, rough, t = tex.compose_trim(strips, size=2048, px_per_m=640.0, gutter=16)
    # the log strip is a saturated red-brown as drawn, the posts read as red from the game camera: graded towards the concepts' warm tan
    for name_, grade in (("timber", (0.86, 0.98, 1.16)), ("wattle", (1.3, 1.45, 1.55))):  # (wave 2: wattle from 0.84, 1.0, 1.2: woven walls read dark red (storehouse, granary). Vertex tints over 1 clamp in the glb, so only the strip can lighten it)
        s_ = t["strips"][name_]
        y0, y1 = int((1.0 - s_["v1"]) * albedo.shape[0]), int((1.0 - s_["v0"]) * albedo.shape[0])
        albedo[y0:y1, :, :3] = img.to_srgb(img.to_lin(albedo[y0:y1, :, :3]) * np.array(grade, np.float32))
    save("village_hut_trim", albedo)
    save("village_hut_trim_n", nrm, normal=True)
    with open(os.path.join(VILLAGE, "hut_trim.json"), "w", newline="\n") as f:
        json.dump(t, f, indent=1)
    print("trim:", {k: (v["v0"], v["v1"]) for k, v in t["strips"].items()})


# The turf sheet's pieces by where they stand in it (x, y of the piece's centre, 0..1, top left origin), read off the sheet by eye: nearest wins.
TURF_KINDS = [(0.25, 0.11, "tussock"), (0.75, 0.11, "tussock"), (0.25, 0.30, "flowers"), (0.75, 0.30, "flowers"), (0.25, 0.49, "yellow"), (0.75, 0.49, "leafy"),
              (0.25, 0.68, "tussock"), (0.75, 0.68, "fern"), (0.25, 0.87, "yellow"), (0.75, 0.87, "tussock")]


def _sprigs(job, name, size):
    """The sprig sheet stays as drawn, one card per grid cell: its thin stems fall apart into separate pieces under a connected-components packer, and a lone flower head as a card of its own is a giant blossom."""
    a = img.load(os.path.join(INBOX, job, name))[..., :3]
    k = tex.chroma_key(a, key=GRASS_KEY, tol=(0.05, 0.2))
    if k.shape[0] != size:
        k = img.resize(k, size, size, "lanczos")
    out = {}
    for r, s_name in enumerate(("low", "cluster", "spray", "tall")):
        for c, col in enumerate(("pink", "white", "mixed", "gold")):
            x0, y0 = c * size // 4, r * size // 4
            cell = k[y0:y0 + size // 4, x0:x0 + size // 4, 3] > 0.3
            ys, xs = np.nonzero(cell)
            xa, xb, ya, yb = x0 + xs.min() - 3, x0 + xs.max() + 4, y0 + ys.min() - 3, y0 + ys.max() + 4
            out.setdefault(s_name + "_" + col, []).append({"uv": [round(xa / size, 5), round(1 - yb / size, 5), round(xb / size, 5), round(1 - ya / size, 5)], "aspect": round((yb - ya) / max(xb - xa, 1), 3)})
    print(job, {n: v[0]["aspect"] for n, v in out.items()})
    return k, out


def _masses(job, name, size):
    """The flower masses, one card per grid cell: rows are colours (MASS_ROWS). The colour is theirs: only the key and its despill."""
    a = img.load(os.path.join(INBOX, job, name))[..., :3]
    k = tex.chroma_key(a, key=GRASS_KEY, tol=(0.05, 0.2))
    if k.shape[0] != size:
        k = img.resize(k, size, size, "lanczos")
    out = {}
    # (graded down in linear light, the white most: full value burned out next to the moss. The second column, the round ones, read as cauliflowers on the roof: not used)
    lin = img.to_lin(k[..., :3])
    for r, gain in enumerate((0.92, 0.88, 0.72, 0.8)):
        y0, y1 = r * size // 4, (r + 1) * size // 4
        lin[y0:y1] *= gain
    k[..., :3] = img.to_srgb(lin)
    for r, col in enumerate(MASS_ROWS):
        for c in (0, 2, 3):
            x0, y0 = c * size // 4, r * size // 4
            cell = k[y0:y0 + size // 4, x0:x0 + size // 4, 3] > 0.3
            ys, xs = np.nonzero(cell)
            xa, xb, ya, yb = x0 + xs.min() - 2, x0 + xs.max() + 3, y0 + ys.min() - 2, y0 + ys.max() + 3
            out.setdefault("mass_" + col, []).append({"uv": [round(xa / size, 5), round(1 - yb / size, 5), round(xb / size, 5), round(1 - ya / size, 5)], "aspect": round((yb - ya) / max(xb - xa, 1), 3)})
    return k, out


def _strips(job, name, w_out, h_out):
    """The lip fringe's long strips, each squeezed into one row of a w_out x h_out block, all its pixels between its top and bottom. Returns (RGBA block, {"fringe": [...]}), UVs inside the block."""
    a = img.load(os.path.join(INBOX, job, name))[..., :3]
    k = tex.chroma_key(a, key=GRASS_KEY, tol=(0.05, 0.2))
    k[..., 0] = np.minimum(k[..., 0], k[..., 1] * 1.25)
    k[..., 2] = np.minimum(k[..., 2], k[..., 1] * 0.8)
    # (darker and greener than the sheet: as drawn it was a pale grey collar between the moss and the straw)
    k[..., :3] = img.to_srgb(img.to_lin(k[..., :3]) * np.array((0.82, 0.88, 0.6), np.float32))
    al = k[..., 3] > 0.5
    rows = al.mean(1) > 0.015
    bands = []
    y = 0
    while y < len(rows):
        if rows[y]:
            y1 = y
            while y1 < len(rows) and rows[y1]:
                y1 += 1
            if y1 - y > 30:
                bands.append((y, y1))
            y = y1
        else:
            y += 1
    print(job, "bands", bands)
    out = np.zeros((h_out, w_out, 4), np.float32)
    table = []
    rh = h_out // len(bands)
    for i, (y0, y1) in enumerate(bands):
        y0, y1 = max(y0 - 3, 0), min(y1 + 3, k.shape[0])
        band = k[y0:y1]
        block = img.resize(band, w_out, rh - 6, "lanczos")
        out[i * rh + 3:i * rh + 3 + block.shape[0]] = block
        aspect = (y1 - y0) / k.shape[1]
        table.append({"uv": [0.004, round(1 - (i * rh + 3 + block.shape[0]) / h_out, 5), 0.996, round(1 - (i * rh + 3) / h_out, 5)], "aspect": round(aspect, 3)})
    return out, {"fringe": table}


def _pack(job, name, size, kinds=None, default="straw", key=(0.0, 1.0, 0.0), min_area=None):
    """Keys one sheet and packs it upright as drawn. Returns (atlas RGBA, {kind: [{"uv", "aspect"}]}) with UVs inside its own square."""
    a = img.load(os.path.join(INBOX, job, name))[..., :3]
    k = tex.chroma_key(a, key=key)
    if job.endswith("wisps"):  # (not the sprigs: their petals are pink on purpose, and chroma_key's bleed already cleans their edges)
        # (asset_textures.chroma_key despills only single-channel keys: without this, the wisps keep a pink fringe)
        k[..., 0] = np.minimum(k[..., 0], k[..., 1] * 1.08)
        k[..., 2] = np.minimum(k[..., 2], k[..., 1] * 0.7)
    if k.shape[0] != size:
        k = img.resize(k, size, size, "lanczos")
    min_area = min_area or int(900 * (size / 1024) ** 2)
    comps, _ = img.components(k[..., 3] > 0.5, min_area)
    atlas, info = tex.pack_atlas(k, size=size, pad=14 if size > 512 else 8, min_area=min_area, upright=False)
    out = {}
    for c, card in zip(comps, info["cards"]):
        x0, y0, x1, y1 = c["rect"]
        cx, cy = (x0 + x1) * 0.5 / size, (y0 + y1) * 0.5 / size
        kind = default
        if kinds:
            kind = min(kinds, key=lambda e: (e[0] - cx) ** 2 + (e[1] - cy) ** 2)[2]
        w, h = card["size_px"]
        out.setdefault(kind, []).append({"uv": card["uv"], "aspect": round(h / max(w, 1), 3), "src": [round(cx, 2), round(cy, 2)]})
    print(job, {k: len(v) for k, v in out.items()})
    return atlas, out


def straw():
    """The combed straw swaths, in their own atlas: 3 x 2 on green in the sheet, the top row fresh, the bottom row weathered.
    Cleanup, all from the image: the swaths' mean colours are brought close together (a roof of them must not read as patchwork), and their straight top and sides are eaten away along the strands' own light and dark,
    so no card ever shows a rectangle's edge."""
    a = img.load(os.path.join(INBOX, "buildings_straw_swaths", "straw_swaths.png"))[..., :3]
    a = img.resize(a, 2048, 1024, "lanczos")
    # (a tight key: pixels between the tips are straw and green mixed, and at the default tolerance they stay in as lime specks in the roof)
    k = tex.chroma_key(a, tol=(-0.07, 0.06))
    k[..., 1] = np.minimum(k[..., 1], k[..., 0] * 0.76)  # straw is always redder than green (0.86, then 0.8: faint green-yellow flecks along the rows at 5 m; 0.76 in wave 2)
    comps, _ = img.components(k[..., 3] > 0.5, 3000)
    table = {"fresh": [], "old": []}
    h, w = k.shape[:2]
    lin = img.to_lin(k[..., :3])
    lum0 = lin @ np.array((0.3, 0.59, 0.11), np.float32)
    alpha = k[..., 3].copy()
    for c in comps:
        x0, y0, x1, y1 = c["rect"]
        fresh = (y0 + y1) * 0.5 < h * 0.5
        box = lin[y0:y1, x0:x1]
        mask = k[y0:y1, x0:x1, 3] > 0.9
        mean = box[mask].mean(0)
        target = np.array(STRAW_FRESH if fresh else STRAW_OLD, np.float32)
        lin[y0:y1, x0:x1] = box * (target / mean)
        # the eaten edges: how far in from the top and the sides, plus the strands' own value, against a threshold
        hh, ww = y1 - y0, x1 - x0
        ys, xs = np.mgrid[0:hh, 0:ww].astype(np.float32)
        lum = lum0[y0:y1, x0:x1]
        strand = (lum - lum[mask].mean()) / max(lum[mask].std(), 1e-3)
        d = np.minimum(np.minimum(xs, ww - 1 - xs) / (0.18 * ww), ys / (0.2 * hh))
        keep = np.clip((d * 1.35 + strand * 0.3 - 0.3) * 3.5, 0.0, 1.0)
        alpha[y0:y1, x0:x1] *= keep
        table["fresh" if fresh else "old"].append({"uv": [round(x0 / w, 5), round(1 - y1 / h, 5), round(x1 / w, 5), round(1 - y0 / h, 5)], "aspect": round(hh / max(ww, 1), 3)})
    k[..., :3] = img.to_srgb(lin)
    k[..., 3] = alpha
    k[..., :3] = img.bleed(k[..., :3], (alpha > 0.9).astype(np.float32))
    save("village_hut_straw", k)
    with open(os.path.join(VILLAGE, "hut_straw.json"), "w", newline="\n") as f:
        json.dump(table, f, indent=1)
    print("straw:", {n: len(v) for n, v in table.items()}, "of", len(comps))
    print("straw alpha_mip_scale:", tex_mip_scales(k[..., 3]))


# mean linear colours of a swath, what the roof averages to in the sun
STRAW_FRESH = (0.42, 0.262, 0.078)
STRAW_OLD = (0.385, 0.25, 0.088)


def tex_mip_scales(alpha, cut=0.44, n=12):
    """Per-mip multipliers that keep the coverage of mip 0 at the alpha cut (foliage.gdshader's alpha_mip_scale)."""
    target = float((alpha > cut).mean())
    out = []
    a = alpha.astype(np.float32)
    for level in range(n):
        lo, hi = 0.5, 6.0
        for _ in range(16):
            m = 0.5 * (lo + hi)
            if float((a * m > cut).mean()) > target:
                hi = m
            else:
                lo = m
        out.append(round(0.5 * (lo + hi), 3))
        if min(a.shape) < 4:
            out += [out[-1]] * (n - len(out))
            break
        hh, ww = a.shape[0] // 2 * 2, a.shape[1] // 2 * 2
        a = a[:hh, :ww].reshape(hh // 2, 2, ww // 2, 2).mean((1, 3))
    return out


def curtain():
    """Wave 2: two pages side by side, 2048 x 1024: the door linen (left) and the four worn emblem cloths (right, buildings_r2_emblem_worn, same cells as village_banners).
    HutKit.merge_slots maps the curtain's u to the left half and the emblem cloth's to the right."""
    a = img.load(os.path.join(INBOX, "buildings_curtain_cloth", "curtain_cloth.png"))[..., :3]
    e = img.load(os.path.join(INBOX, "buildings_r2_emblem_worn", "emblem_worn.png"))[..., :3]
    a = np.concatenate([img.resize(a, 1024, 1024, "lanczos"), img.resize(e, 1024, 1024, "lanczos")], axis=1)
    save("village_curtain", a)
    nrm = tex.normal_from_height(tex.height_from_luma(a, tex.BANDS["fine"]), 0.5)
    save("village_curtain_n", nrm, normal=True)
    print("curtain:", a.shape)


def awning():
    """Wave 2: the shade linen (canopy, the porch's awning, bolts and covers on the canopy slot): sun-faded homespun with a few woven bands and a patch (buildings_r2_awning_linen).
    The old village_canopy read as new deck-chair stripes. Seamless as drawn."""
    a = img.load(os.path.join(INBOX, "buildings_r2_awning_linen", "awning_linen.png"))[..., :3]
    save("village_canopy", a)
    print("awning:", a.shape)


GRASS_KEY = (1.0, 0.0, 1.0)
# (the blossom sheet's rows, top down)
BLOSSOM_KINDS = [(0.5, 0.125, "blossom_pink"), (0.5, 0.375, "blossom_white"), (0.5, 0.625, "blossom_mixed"), (0.5, 0.875, "blossom_gold")]
# (the sprig sheet: rows are sizes, columns colours)
MASS_ROWS = ("pink", "mixed", "white", "gold")
SPRIG_KINDS = [(0.125 + 0.25 * c, 0.125 + 0.25 * r, s + "_" + col) for r, s in enumerate(("low", "cluster", "spray", "tall")) for c, col in enumerate(("pink", "white", "mixed", "gold"))]


def cards():
    """One 2048 atlas. Top left: the lip fringe's strips (1024 x 512), under it the turf sheet's pieces and the flower masses (512 squares). Ivy top right, the blossom sprigs bottom left, grass wisps bottom right."""
    canvas = np.zeros((2048, 2048, 4), np.float32)
    table = {}
    if os.path.exists(os.path.join(INBOX, "buildings_r_lip_fringe", "lip_fringe.png")):
        strip_block, strip_tab = _strips("buildings_r_lip_fringe", "lip_fringe.png", 1024, 512)
        canvas[0:512, 0:1024] = strip_block
        for c in strip_tab["fringe"]:
            u0, v0, u1, v1 = c["uv"]
            c["uv"] = [round(u0 * 0.5, 5), round(0.75 + v0 * 0.25, 5), round(u1 * 0.5, 5), round(0.75 + v1 * 0.25, 5)]
        table["fringe"] = strip_tab["fringe"]
    for job, name, kinds, default, (ox, oy), size in (("buildings_sprig_turf", "sprig_turf.png", TURF_KINDS, "tussock", (0, 512), 512), ("buildings_r_flower_masses", "flower_masses.png", None, "x", (512, 512), 512), ("buildings_sprig_ivy", "sprig_ivy.png", None, "ivy", (1024, 0), 1024), ("buildings_blossom_sprigs", "blossom_sprigs.png", SPRIG_KINDS, "cluster_mixed", (0, 1024), 1024), ("buildings_grass_wisps", "grass_wisps.png", None, "wisp", (1024, 1024), 1024)):
        atlas, out = _masses(job, name, size) if job.endswith("masses") else _sprigs(job, name, size) if job.endswith("sprigs") else _pack(job, name, size, kinds, default, GRASS_KEY if job.endswith("wisps") else (0.0, 1.0, 0.0))
        if job.endswith("turf"):
            # graded down in linear light: the foliage shader's sun and translucency burn these out next to the dark moss
            lin = img.to_lin(atlas[..., :3])
            # (the flowers keep their brightness: pixels redder than green, or pale)
            pale = np.clip((lin.min(-1) - 0.35) * 5.0, 0.0, 1.0)
            warm = np.clip((lin[..., 0] - lin[..., 1] - 0.14) * 8.0, 0.0, 1.0)
            keep = np.maximum(pale, warm)[..., None]
            lin = lin * (np.array((0.42, 0.42, 0.26), np.float32) * (1 - keep) + keep)  # (from 0.72, 0.76, 0.5: lime at the foot of the wall)
            atlas[..., :3] = img.to_srgb(lin)
        elif job.endswith("wisps"):
            lin = img.to_lin(atlas[..., :3]) * np.array((0.4, 0.45, 0.28), np.float32)  # (from 0.5, 0.6, 0.4: lime at the foot of the wall)
            atlas[..., :3] = img.to_srgb(lin)
        elif job.endswith("ivy"):
            lin = img.to_lin(atlas[..., :3]) * np.array((0.56, 0.58, 0.4), np.float32)
            atlas[..., :3] = img.to_srgb(lin)
        canvas[oy:oy + size, ox:ox + size] = atlas
        # into the big atlas: UV v is up, the square's top row is at 1 - oy / 2048
        for kind, lst in out.items():
            for c in lst:
                u0, v0, u1, v1 = c["uv"]
                k_s = size / 2048
                c["uv"] = [round(ox / 2048 + u0 * k_s, 5), round(1 - (oy + size) / 2048 + v0 * k_s, 5), round(ox / 2048 + u1 * k_s, 5), round(1 - (oy + size) / 2048 + v1 * k_s, 5)]
                table.setdefault(kind, []).append(c)
    al = canvas[..., 3]
    canvas[..., :3] = img.bleed(canvas[..., :3], (al > 0.98).astype(np.float32))
    save("village_hut_cards", canvas)
    with open(os.path.join(VILLAGE, "hut_cards.json"), "w", newline="\n") as f:
        json.dump(table, f, indent=1)
    print("cards:", {k: len(v) for k, v in table.items()})
    print("cards alpha_mip_scale:", tex_mip_scales(canvas[..., 3], cut=0.48))


for name in ARGS:
    {"panels": panels, "turf": turf, "trim": trim, "cards": cards, "straw": straw, "curtain": curtain, "awning": awning}[name]()
