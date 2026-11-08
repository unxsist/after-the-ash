"""Shared by the premium props (pa_pottery.py, pa_carved.py): the flower sprigs of the slot pa_flowers.

The atlas comes from the GPT sheet art/inbox/props_17_basket_flowers/basket_flowers.png:
    blender -b --factory-startup --python art/tools/asset_textures.py -- atlas art/inbox/props_17_basket_flowers/basket_flowers.png game/assets/textures/village/pa_flowers --size=1024
pa_flowers.json next to it says where each sprig is; a sprig's class comes from its colours.
"""
import json
import math
import os
import random

import bmesh
import numpy as np
from mathutils import Vector

import lib
from lib import img
import veg_common as vc

SLOT = "pa_flowers"
_CARDS = {}


def cards():
    """{"pink": [card, ...], "gold": [...], "white": [...], "green": [...]}"""
    if _CARDS:
        return _CARDS
    base = os.path.join(lib.TEXTURES, "village", SLOT)
    with open(base + ".json") as f:
        data = json.load(f)
    a = img.load(base + ".png")
    for c in data["cards"]:
        x0, y0, x1, y1 = [int(v) for v in c["rect_px"]]
        px = a[y0:y1, x0:x1]
        seen = px[px[..., 3] > 0.5][..., :3]
        # (the top half: flowers sit up there, the leaves below are alike on all of them)
        top = px[: max(1, (y1 - y0) // 2)]
        top = top[top[..., 3] > 0.5][..., :3]
        # (props wave 2: the muted sheet props_r2_basket_flowers has more leaf than bloom in every sprig, so a mean colour called
        # nearly all of them gold. Count the bloom's own pixels instead.)
        sr = np.clip(seen, 0.0, 1.0) ** (1.0 / 2.2)  # (judged in display values: in linear a warm tan stem looks pink)
        r_, g_, b_ = sr[:, 0], sr[:, 1], sr[:, 2]
        pink_f = float(np.mean((r_ > g_ * 1.15) & (b_ > g_ * 0.85) & (r_ > 0.5)))
        gold_f = float(np.mean((r_ > g_ * 1.0) & (b_ < g_ * 0.6) & (r_ > 0.6)))
        white_f = float(np.mean((np.minimum(np.minimum(r_, g_), b_) > 0.72) & (np.max(sr, 1) - np.min(sr, 1) < 0.2)))
        if pink_f > 0.15:
            kind = "pink"
        elif gold_f > 0.2:
            kind = "gold"
        elif white_f > 0.08:
            kind = "white"
        else:
            kind = "green"
        print("pa_common: card", c["rect_px"], "pink %.3f gold %.3f white %.3f ->" % (pink_f, gold_f, white_f), kind)
        _CARDS.setdefault(kind, []).append(c)
    print("pa_common: sprigs", {k: len(v) for k, v in _CARDS.items()})
    return _CARDS


def seam_ring(ob, n_path, n_sec):
    """A closed sweep (a ring) unrolls only with two cuts: one along the path, one around the section. Its vertices run path index x section index."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    for e in bm.edges:
        a, b = sorted((e.verts[0].index, e.verts[1].index))
        ia, ja = a // n_sec, a % n_sec
        ib, jb = b // n_sec, b % n_sec
        if ja == 0 and jb == 0 and (ib - ia == 1 or (ia == 0 and ib == n_path - 1)):
            e.seam = True
        if ia == 0 and ib == 0:
            e.seam = True
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()


def add_sprig(g, base, lean, height, kind, rng, ao0=0.55, bend=0.1, droop=0.0, cross=False):
    """One sprig card: stalk at `base`, growing along `lean` (a direction), its face toward the sky and the outside. 4 triangles (cross: a second card square to it, for the upright ones, which a side camera would see edge on)."""
    all_cards = cards()
    pool = all_cards.get(kind) or all_cards[next(iter(all_cards))]
    c = rng.choice(pool)
    u0, v0, u1, v1 = c["uv"]
    aspect = (u1 - u0) / max(v1 - v0, 1e-4)
    width = height * aspect
    up = Vector(lean).normalized()
    side = up.cross(Vector((0, 0, 1)))
    if side.length < 0.05:
        side = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0.0))
    side = side.normalized()
    if rng.random() < 0.5:
        side = -side
        u0, u1 = u1, u0
    rot = rng.uniform(-0.35, 0.35)
    side = (side * math.cos(rot) + up.cross(side) * math.sin(rot)).normalized()
    nrm = side.cross(up).normalized()
    if nrm.z < 0:
        nrm = -nrm
    phase = rng.random()
    rows = []
    sag = Vector((0, 0, -droop * height))
    for k, f in enumerate((0.0, 0.5, 1.0)):
        p = Vector(base) + up * (height * f) + sag * (f * f)
        row = []
        for e in (-1, 1):
            q = p + side * (e * width * 0.5)
            uv = (u0 + (u1 - u0) * (0.5 + e * 0.5), v0 + (v1 - v0) * f)
            row.append(g.vert(q, (nrm + up * 0.25).normalized(), uv, (bend * f ** 1.5, phase, ao0 + (1.0 - ao0) * f ** 0.7, f)))
        rows.append(row)
    for k in range(2):
        g.face((rows[k][0], rows[k][1], rows[k + 1][1], rows[k + 1][0]), 0)
    if cross:
        c2 = c
        u0, v0, u1, v1 = c2["uv"]
        rows = []
        for f in (0.0, 0.5, 1.0):
            p = Vector(base) + up * (height * f) + sag * (f * f)
            row = []
            for e in (-1, 1):
                q = p + nrm * (e * width * 0.5)
                uv = (u0 + (u1 - u0) * (0.5 + e * 0.5), v0 + (v1 - v0) * f)
                row.append(g.vert(q, (side + up * 0.25).normalized(), uv, (bend * f ** 1.5, phase, ao0 + (1.0 - ao0) * f ** 0.7, f)))
            rows.append(row)
        for k in range(2):
            g.face((rows[k][0], rows[k][1], rows[k + 1][1], rows[k + 1][0]), 0)


def heap(center, radius, top_z, n_green=9, n_flower=17, seed=5, name="heap", height=(0.2, 0.3), kinds=None):
    """A heaped armful of flowers, a rosette in three layers out of the middle: leaves lying low and far out, flowers over them, the last ones nearly upright, so the camera above sees bloom and no floor. Returns a kit-ready object on slot pa_flowers."""
    rng = random.Random(seed)
    g = vc.Geo([SLOT])
    weights = list(kinds) if kinds else ["pink"] * 6 + ["gold"] * 3 + ["white"] * 2
    c = Vector(center)
    for i in range(n_green + n_flower):
        green = i < n_green
        a = (i * 2.39996 + rng.uniform(-0.2, 0.2))
        # 0 = the outermost, lowest: 1 = the top of the heap
        f = 0.0 if green else (i - n_green) / max(n_flower - 1, 1)
        r = radius * (0.5 - 0.42 * f + rng.uniform(-0.04, 0.04))
        elev = math.radians(30.0 + 46.0 * f + rng.uniform(-5.0, 5.0))  # (from 30 degrees they clear the rim)
        d = Vector((math.cos(a), math.sin(a), 0.0))
        p = c + d * r + Vector((0, 0, top_z + 0.05 * f))
        lean = d * math.cos(elev) + Vector((0, 0, math.sin(elev)))
        add_sprig(g, p, lean, rng.uniform(*height) * (1.0 if green else 0.92), "green" if green or f < 0.3 else rng.choice(weights), rng, cross=f > 0.6)
    # a bed of leaves over the floor of the heap, short enough to stay inside
    for i in range(n_green // 2 + 2):
        a = i * 2.39996 + 0.7
        d = Vector((math.cos(a), math.sin(a), 0.0))
        add_sprig(g, c + d * radius * 0.25 + Vector((0, 0, top_z - 0.015)), d + Vector((0, 0, 0.18)), radius * 0.72, "green", rng, ao0=0.4)
    ob = vc.to_object(g, name)
    ob["part"] = name
    return ob


def armful(center, radius, top_z, n_green=12, n_flower=20, seed=5, name="armful", height=(0.2, 0.3), kinds=("pink",), clusters=3, trail=4, bloom_elev=(52.0, 80.0), green_p=0.12):
    """Props wave 2: flowers as gathered, not heaped. heap()'s rosette is a symmetric dome of the same blossom at one height: from the
    camera a sticker on the pot. Here the blooms stand in a few clumps of their own colour and height, off centre; leaves fan out over
    the rim and some trail down outside it, so the rim is broken; the clumps lean apart, so there are gaps of shade between them."""
    rng = random.Random(seed)
    g = vc.Geo([SLOT])
    c = Vector(center)
    # the clumps: (offset, height factor, kind)
    cl = []
    a0 = rng.uniform(0, 2 * math.pi)
    for k in range(clusters):
        a = a0 + k * 2 * math.pi / clusters + rng.uniform(-0.5, 0.5)
        off = Vector((math.cos(a), math.sin(a), 0.0)) * radius * rng.uniform(0.12, 0.3)  # (closer in: the litter showed between the clumps)
        kind = kinds[k % len(kinds)] if k < len(kinds) else rng.choice(kinds)
        cl.append((off, (1.22, 0.95, 0.8, 1.05)[k % 4] * rng.uniform(0.94, 1.06), kind))
    # leaves round the rim, fanning out and over it; a few trail down outside
    for i in range(n_green):
        a = i * 2.39996 + rng.uniform(-0.25, 0.25)
        d = Vector((math.cos(a), math.sin(a), 0.0))
        trailing = i < trail
        r = radius * (0.82 if trailing else rng.uniform(0.45, 0.7))
        elev = math.radians(rng.uniform(-24.0, -8.0) if trailing else rng.uniform(16.0, 40.0))  # (trailing: they reached the ground and stood out as cards)
        lean = d * math.cos(elev) + Vector((0, 0, math.sin(elev)))
        add_sprig(g, c + d * r + Vector((0, 0, top_z + (0.0 if trailing else 0.01))), lean, rng.uniform(*height) * (0.62 if trailing else 1.0), "green", rng, droop=0.3 if trailing else 0.12, ao0=0.45)
    # the blooms, clump by clump: upright in the middle of a clump, leaning out at its edge
    for i in range(n_flower):
        off, hf, kind = cl[i % clusters]
        j = rng.uniform(0, 2 * math.pi)
        rr = rng.uniform(0.0, radius * 0.24)
        p = c + off + Vector((math.cos(j), math.sin(j), 0.0)) * rr
        out = (off.normalized() if off.length > 1e-4 else Vector((1, 0, 0))) * 0.6 + Vector((math.cos(j), math.sin(j), 0.0)) * (rr / (radius * 0.24 + 1e-6))
        e_ = math.radians(rng.uniform(*bloom_elev))  # (wave 2b: the basket leans its blooms out to face the camera above; upright cards were edges from the plaza)
        lean = out.normalized() * math.cos(e_) + Vector((0, 0, math.sin(e_)))
        kk = kind if rng.random() > green_p else "green"
        add_sprig(g, p + Vector((0, 0, top_z + rng.uniform(-0.02, 0.03))), lean, rng.uniform(*height) * hf, kk, rng, cross=e_ > math.radians(66.0), droop=0.06)
    # a bed of leaves over the floor, short enough to stay inside
    for i in range(n_green // 2 + 2):
        a = i * 2.39996 + 0.7
        d = Vector((math.cos(a), math.sin(a), 0.0))
        add_sprig(g, c + d * radius * 0.25 + Vector((0, 0, top_z - 0.015)), d + Vector((0, 0, 0.18)), radius * 0.72, "green", rng, ao0=0.4)
    ob = vc.to_object(g, name)
    ob["part"] = name
    return ob


def wreath(center, radius, z, n=14, seed=9, name="wreath", height=(0.2, 0.3), kinds=("green", "green", "green", "pink", "pink", "white"), arc=None):
    """Sprigs hanging round a post or a head: stalks inside, tips out and down. arc: (first, last) angle in radians, 0 = +X."""
    rng = random.Random(seed)
    g = vc.Geo([SLOT])
    c = Vector(center)
    a0, a1 = arc if arc else (0.0, 2 * math.pi)
    for i in range(n):
        a = a0 + (a1 - a0) * (i + rng.uniform(0.1, 0.9)) / n
        d = Vector((math.cos(a), math.sin(a), 0.0))
        p = c + d * radius * 0.86 + Vector((0, 0, z + rng.uniform(-0.03, 0.03)))
        lean = d + Vector((0, 0, rng.uniform(-0.75, -0.1)))
        add_sprig(g, p, lean, rng.uniform(*height), rng.choice(kinds), rng, droop=0.15)
    ob = vc.to_object(g, name)
    ob["part"] = name
    return ob
