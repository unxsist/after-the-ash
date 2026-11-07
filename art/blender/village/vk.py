"""Geometry helpers for the Bloom village kit (huts, hall, shrine, props).

Builds on art/blender/veg_common.py (Geo, export). Blender is Z-up; glTF export turns it into Godot's
Y-up, so Blender +Y (where doors face) becomes Godot -Z (a node's forward).

Material slots are referenced by name; game/src/tribe/village_kit.gd maps each name to a material.

Vertex colour conventions:
  village surfaces (daub, wattle, wood, carved, roof, thatch, stone, cloth, gourd, ...):
      RGB = tint times ambient occlusion, A = sway weight (cloth and hanging things; 0 = rigid)
  foliage surfaces (grass, flowers, ivy, leaves, blossom, herbs, crop; drawn by foliage.gdshader):
      R = bend weight, G = flutter phase, B = ambient occlusion, A = flutter weight
UVs of tiling materials are in metres; the shaders scale them per material.
"""
import json
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import veg_common as vc  # noqa: E402
from mathutils import Matrix, Vector, noise  # noqa: E402
from veg_common import Geo, lerp, smoothstep  # noqa: E402,F401

CATEGORY = "village"
OUT_DIR = os.path.join(vc.MODELS, CATEGORY)

# Every material slot the kit uses (village_kit.gd has a material for each).
SURFACES = ["daub", "wattle", "wood", "carved", "roof", "thatch", "stone", "carved_stone", "cloth",
            "gourd", "rope", "interior", "logend", "ember", "earth", "clay", "water", "totem",
            "grass", "flowers", "ivy", "leaves", "blossom", "herbs", "bark", "stonewall", "ribbon", "crop",
            "shrine_floor", "roof_grass",
            # village v2: painted pottery atlas, daub with a painted frieze, the straw roll's cut ends,
            # woven reed (screens, mats, granary), carved trim sheet, striped canopy linen, hanging drying
            # bundles and meadow clumps (both card atlases on the foliage shader)
            "pottery", "daub_painted", "thatch_rim", "reed", "trim", "canopy", "herbs_dry", "meadow",
            # premium buildings: the hut trim sheet (thatch, cut ends, timber, wattle), the turf, daub panels, and the turf and straw card atlas
            "hut_trim", "turf", "daub_panels", "hut_cards", "fieldstone", "hut_straw", "curtain"]
FOLIAGE = {"grass", "flowers", "ivy", "leaves", "blossom", "herbs", "crop", "roof_grass", "herbs_dry", "meadow", "hut_cards", "hut_straw"}  # premium buildings: hut_cards, hut_straw

PALETTE = {
    "moss": (0.33, 0.45, 0.22), "leaf": (0.5, 0.66, 0.3), "cream": (0.9, 0.85, 0.72),
    "ochre": (0.78, 0.55, 0.24), "clay": (0.62, 0.36, 0.24), "bark": (0.34, 0.24, 0.17),
    "gold": (0.85, 0.66, 0.3), "blossom": (0.95, 0.78, 0.8),
}


def C(tint=(1.0, 1.0, 1.0), ao=1.0, sway=0.0):
    return (tint[0] * ao, tint[1] * ao, tint[2] * ao, sway)


def to_godot(v):
    """Blender (Z-up) position to Godot (Y-up), as the glTF exporter converts it."""
    return [round(v[0], 4), round(v[2], 4), round(-v[1], 4)]


class Kit:
    """Collects one asset's geometry by material name and exports it."""

    def __init__(self, asset_id):
        self.id = asset_id
        self.geo = Geo(SURFACES)
        self.meta = {}

    def m(self, name):
        return SURFACES.index(name)

    def export(self):
        if os.environ.get("VK_REPORT"):
            print(self.id, report(self.geo))
        # Drop unused material slots (keeps the glb tidy and the surface count low).
        used = sorted(set(self.geo.fmat))
        remap = {old: new for new, old in enumerate(used)}
        g = Geo([SURFACES[i] for i in used])
        g.co, g.no, g.uv, g.col = self.geo.co, self.geo.no, self.geo.uv, self.geo.col
        g.faces = self.geo.faces
        g.fmat = [remap[m] for m in self.geo.fmat]
        ob = vc.to_object(g, "mesh")
        export_glb(ob, self.id)
        # glTF primitives keep the material slot order; Godot maps them by index (no imported
        # materials: compiling a StandardMaterial3D per slot at load time is slow).
        self.meta["surfaces"] = [SURFACES[i] for i in used]
        tris = g.tri_count()
        for o in list(vc.bpy.data.objects):
            vc.bpy.data.objects.remove(o)
        for me in list(vc.bpy.data.meshes):
            vc.bpy.data.meshes.remove(me)
        print(f"{self.id}: {tris} tris, surfaces {[SURFACES[i] for i in used]}")
        self.meta["tris"] = tris
        return self.meta


def export_glb(ob, asset_id):
    os.makedirs(OUT_DIR, exist_ok=True)
    for o in vc.bpy.context.scene.objects:
        o.select_set(o == ob)
    vc.bpy.context.view_layer.objects.active = ob
    path = os.path.join(OUT_DIR, asset_id + ".glb")
    vc.bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
        export_normals=True, export_tangents=False, export_texcoords=True, export_vertex_color="ACTIVE",
        export_all_vertex_colors=False, export_materials="PLACEHOLDER", export_image_format="NONE")
    return path


def write_meta(meta):
    """Merges per-asset anchors (Godot coordinates) into kit.json."""
    path = os.path.join(OUT_DIR, "kit.json")
    old = {}
    if os.path.exists(path):
        with open(path) as f:
            old = json.load(f)
    old.update(meta)
    with open(path, "w") as f:
        json.dump(old, f, indent=1, sort_keys=True)


# ---------------------------------------------------------------- noise

def n3(p, scale=1.0, seed=0.0):
    return noise.noise(Vector((p[0] * scale + seed * 17.1, p[1] * scale - seed * 5.3, p[2] * scale + seed * 3.7)))


def fbm(p, scale=1.0, seed=0.0, octaves=3):
    a, s, t = 0.0, 1.0, 0.0
    for i in range(octaves):
        t += n3(p, scale * (2 ** i), seed + i * 1.7) * s
        a += s
        s *= 0.5
    return t / a


# ---------------------------------------------------------------- normals

def smooth_normals(geo, v0=0, f0=0):
    """Recomputes area-weighted vertex normals for vertices >= v0 from faces >= f0."""
    acc = {}
    for f in geo.faces[f0:]:
        pts = [geo.co[i] for i in f]
        n = Vector((0, 0, 0))
        for k in range(1, len(pts) - 1):
            n += (pts[k] - pts[0]).cross(pts[k + 1] - pts[0])
        for i in f:
            if i >= v0:
                acc[i] = acc.get(i, Vector((0, 0, 0))) + n
    for i, n in acc.items():
        if n.length > 1e-12:
            geo.no[i] = n.normalized()


# ---------------------------------------------------------------- primitives

def grid(geo, rows, cols, fn, mat, close_u=False):
    """A (rows+1) x (cols+1) vertex grid. fn(i, j) -> (pos, normal, uv, col), i along v, j along u.
    close_u: the last column reuses the first column's positions but keeps its own UVs."""
    idx = []
    for i in range(rows + 1):
        row = []
        for j in range(cols + 1):
            p, n, uv, c = fn(i, j)
            row.append(geo.vert(p, n, uv, c))
        idx.append(row)
    for i in range(rows):
        for j in range(cols):
            geo.face((idx[i][j], idx[i][j + 1], idx[i + 1][j + 1], idx[i + 1][j]), mat)
    return idx


def lathe(geo, profile, sides, mat, col_fn=None, center=Vector((0, 0, 0)), uv_u=None, rfn=None,
          a0=0.0, a1=2 * math.pi, smooth=True):
    """Surface of revolution around Z. profile: [(r, z)] from bottom to top (outward-facing when
    the profile runs upward on the outside). col_fn(i, t, ang) -> RGBA; rfn(i, ang, p) -> offset
    along the normal (lumps). uv: u = arc metres (or uv_u * fraction), v = profile length."""
    v0 = len(geo.co)
    f0 = len(geo.faces)
    vs = [0.0]
    for k in range(1, len(profile)):
        vs.append(vs[-1] + math.hypot(profile[k][0] - profile[k - 1][0], profile[k][1] - profile[k - 1][1]))
    rmax = max(r for r, _ in profile)
    full = abs(a1 - a0 - 2 * math.pi) < 1e-6

    def fn(i, j):
        r, z = profile[i]
        ang = a0 + (a1 - a0) * j / sides
        d = Vector((math.cos(ang), math.sin(ang), 0))
        p = center + d * r + Vector((0, 0, z))
        # profile normal
        ra, za = profile[max(i - 1, 0)]
        rb, zb = profile[min(i + 1, len(profile) - 1)]
        tn = Vector((rb - ra, zb - za))
        nn = Vector((tn.y, -tn.x)).normalized() if tn.length > 1e-9 else Vector((1, 0))
        n = d * nn.x + Vector((0, 0, nn.y))
        if rfn:
            p = p + n * rfn(i, ang, p)
        u = (uv_u if uv_u else rmax * (a1 - a0)) * j / sides
        c = col_fn(i, i / max(len(profile) - 1, 1), ang) if col_fn else (1, 1, 1, 0)
        return p, n, (u, vs[i]), c

    idx = grid(geo, len(profile) - 1, sides, fn, mat)
    if smooth:
        smooth_normals(geo, v0, f0)
        if full:
            # weld the seam's normals
            for row in idx:
                a, b = row[0], row[-1]
                n = (geo.no[a] + geo.no[b]).normalized()
                geo.no[a] = n
                geo.no[b] = n
    return idx


def cylinder(geo, p0, p1, r0, r1, sides, mat, col=(1, 1, 1, 0), cap0=False, cap1=True, cap_mat=None,
             u_tiles=None, rings=1, rfn=None, frame=None, cap_col=None):
    """A straight (tapered) cylinder; UV u = circumference metres, v = length metres. Caps use
    cap_mat (end grain) with planar UVs."""
    axis = (p1 - p0)
    L = axis.length
    t = axis.normalized()
    side = frame if frame is not None else vc.any_perp(t)
    side = (side - t * side.dot(t)).normalized()
    up = t.cross(side)
    circ = 2 * math.pi * max(r0, r1)
    ring_ids = []
    v0 = len(geo.co)
    for k in range(rings + 1):
        f = k / rings
        c = p0 + axis * f
        r = lerp(r0, r1, f)
        row = []
        for s in range(sides + 1):
            a = 2 * math.pi * s / sides
            d = side * math.cos(a) + up * math.sin(a)
            rr = r * (rfn(f, a) if rfn else 1.0)
            n = (d + t * ((r0 - r1) / max(L, 1e-6))).normalized()
            u = (u_tiles if u_tiles else circ) * s / sides
            cc = col(f, a) if callable(col) else col
            row.append(geo.vert(c + d * rr, n, (u, f * L), cc))
        ring_ids.append(row)
    for k in range(rings):
        for s in range(sides):
            geo.face((ring_ids[k][s], ring_ids[k][s + 1], ring_ids[k + 1][s + 1], ring_ids[k + 1][s]), mat)
    cm = cap_mat if cap_mat is not None else mat
    for which, (c, r, nn) in enumerate([(p0, r0, -t), (p1, r1, t)]):
        if (which == 0 and not cap0) or (which == 1 and not cap1):
            continue
        k = 0 if which == 0 else rings
        ids = []
        cc = cap_col if cap_col else (col(float(which), 0.0) if callable(col) else col)
        for s in range(sides):
            a = 2 * math.pi * s / sides
            d = side * math.cos(a) + up * math.sin(a)
            p = geo.co[ring_ids[k][s]]
            ids.append(geo.vert(p, nn, (0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)), cc))
        center = geo.vert(c, nn, (0.5, 0.5), cc)
        for s in range(sides):
            a, b = ids[s], ids[(s + 1) % sides]
            geo.face((a, b, center) if which == 1 else (b, a, center), cm)
    return ring_ids


def box(geo, center, size, mat, col=(1, 1, 1, 0), rot=None, uv_scale=1.0):
    """An axis box (optionally rotated) with flat faces; UVs in metres."""
    rot = rot or Matrix.Identity(3)
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    faces = [
        ((1, 0, 0), [(hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz), (hx, -hy, hz)], (1, 2)),
        ((-1, 0, 0), [(-hx, hy, -hz), (-hx, -hy, -hz), (-hx, -hy, hz), (-hx, hy, hz)], (1, 2)),
        ((0, 1, 0), [(hx, hy, -hz), (-hx, hy, -hz), (-hx, hy, hz), (hx, hy, hz)], (0, 2)),
        ((0, -1, 0), [(-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz), (-hx, -hy, hz)], (0, 2)),
        ((0, 0, 1), [(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)], (0, 1)),
        ((0, 0, -1), [(-hx, hy, -hz), (hx, hy, -hz), (hx, -hy, -hz), (-hx, -hy, -hz)], (0, 1)),
    ]
    for n, corners, (ua, va) in faces:
        ids = []
        for c in corners:
            p = center + rot @ Vector(c)
            cc = col(Vector(c)) if callable(col) else col
            ids.append(geo.vert(p, rot @ Vector(n), (c[ua] * uv_scale, c[va] * uv_scale), cc))
        geo.face(ids, mat)


def icosphere(subdiv):
    t = (1 + math.sqrt(5)) / 2
    v = [Vector(p).normalized() for p in [(-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0), (0, -1, t), (0, 1, t),
                                          (0, -1, -t), (0, 1, -t), (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1)]]
    f = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2),
         (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11),
         (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    for _ in range(subdiv):
        mid = {}
        nf = []

        def m(a, b):
            k = (min(a, b), max(a, b))
            if k not in mid:
                v.append(((v[a] + v[b]) / 2).normalized())
                mid[k] = len(v) - 1
            return mid[k]
        for a, b, c in f:
            ab, bc, ca = m(a, b), m(b, c), m(c, a)
            nf += [(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)]
        f = nf
    return v, f


def stone(geo, center, radii, rng, mat, subdiv=1, lump=0.22, flat=0.35, tint=(1, 1, 1), ao_base=0.55,
          rot=None, sink=0.0, half=False):
    """A rounded fieldstone: a displaced icosphere, flattened underneath, AO darker at the bottom."""
    verts, faces = icosphere(subdiv)
    seed = rng.uniform(0, 100)
    rot = rot or Matrix.Rotation(rng.uniform(0, 6.28), 3, "Z")
    v0 = len(geo.co)
    f0 = len(geo.faces)
    ids = []
    for d in verts:
        k = 1.0 + lump * fbm(d, 1.3, seed, 2) + 0.08 * n3(d, 3.1, seed + 3)
        p = Vector((d.x * radii[0], d.y * radii[1], d.z * radii[2])) * k
        if p.z < 0:
            p.z *= flat
        p = rot @ p
        h = smoothstep(-radii[2] * flat, radii[2], p.z)
        ao = lerp(ao_base, 1.0, h)
        ids.append(geo.vert(center + p - Vector((0, 0, sink)), d, (0, 0), C(tint, ao)))
    for a, b, c in faces:
        if half and max(verts[a].z, verts[b].z, verts[c].z) < -0.2:
            continue  # buried underside
        geo.face((ids[a], ids[b], ids[c]), mat)
    smooth_normals(geo, v0, f0)
    return ids


def rope(geo, p0, p1, r, mat, sag=0.0, segs=4, sides=3, col=(0.85, 0.75, 0.55, 0)):
    pts = []
    for k in range(segs + 1):
        t = k / segs
        p = p0.lerp(p1, t) - Vector((0, 0, sag * 4 * t * (1 - t)))
        pts.append(p)
    vc.tube(geo, pts, [r] * len(pts), sides, mat, lambda i, t: col, uv_scale_v=0.2, u_tiles=1)


def log_piece(geo, p0, p1, r, kit, rng, bark_mat="wood", tint=(1, 1, 1), sides=7, ao_end=1.0,
              split=False, end_tint=(1, 1, 1)):
    """A cut log with end grain on both ends (split = a half log with a flat face)."""
    t = (p1 - p0).normalized()
    side = vc.any_perp(t)
    seed = rng.uniform(0, 50)

    def rfn(f, a):
        return 1.0 + 0.06 * n3((math.cos(a), math.sin(a), f * 3), 1.5, seed)
    if not split:
        cylinder(geo, p0, p1, r, r * rng.uniform(0.9, 1.0), sides, kit.m(bark_mat),
                 col=lambda f, a: C(tint, lerp(0.75, 1.0, 0.5 + 0.5 * math.sin(a))),
                 cap0=True, cap1=True, cap_mat=kit.m("logend"), rfn=rfn, frame=side,
                 cap_col=C(end_tint, ao_end))
        return
    # half log: bark arc + flat split face + end caps
    up = t.cross(side)
    arc = []
    n = sides
    for k in range(n + 1):
        a = math.pi * k / n
        arc.append((math.cos(a), math.sin(a)))
    L = (p1 - p0).length
    for e in range(2):
        pass
    rows = []
    for e, c in enumerate((p0, p1)):
        row = []
        for k, (x, y) in enumerate(arc):
            d = side * x + up * y
            row.append(geo.vert(c + d * r, d, (k / n * math.pi * r, e * L), C(tint, lerp(0.7, 1.0, y))))
        rows.append(row)
    for k in range(n):
        geo.face((rows[0][k], rows[0][k + 1], rows[1][k + 1], rows[1][k]), kit.m(bark_mat))
    # split face (pale wood, use the end-grain material)
    a, b = p0 + side * r, p0 - side * r
    c2, d2 = p1 - side * r, p1 + side * r
    nn = -up
    ids = [geo.vert(a, nn, (0, 0), C(end_tint)), geo.vert(b, nn, (2 * r, 0), C(end_tint)),
           geo.vert(c2, nn, (2 * r, L), C(end_tint)), geo.vert(d2, nn, (0, L), C(end_tint))]
    geo.face(ids[::-1], kit.m("logend"))  # wound to face -up, like its normal
    for e, (c, nn) in enumerate(((p0, -t), (p1, t))):
        ids = [geo.vert(c + side * x * r + up * y * r, nn, (0.5 + 0.5 * x, 0.5 * y), C(end_tint)) for x, y in arc]
        center = geo.vert(c, nn, (0.5, 0.0), C(end_tint))
        for k in range(n):
            if e == 0:
                geo.face((ids[k + 1], ids[k], center), kit.m("logend"))
            else:
                geo.face((ids[k], ids[k + 1], center), kit.m("logend"))


# ---------------------------------------------------------------- foliage cards

def tuft(geo, base, up, mat, rng, height, width, cards=2, bend=0.25, ao0=0.5, lean=0.25, segs=1):
    """Crossed upright grass/flower cards standing on `base` along `up` (foliage convention)."""
    up = up.normalized()
    t0 = vc.any_perp(up)
    a0 = rng.uniform(0, math.pi)
    phase = rng.random()
    for c in range(cards):
        a = a0 + c * math.pi / cards + rng.uniform(-0.3, 0.3)
        side = vc.rot_about(t0, up, a)
        fwd = up.cross(side)
        h = height * rng.uniform(0.8, 1.15)
        w = width * rng.uniform(0.85, 1.1)
        tilt = rng.uniform(-lean, lean)
        rows = []
        for s in range(segs + 1):
            f = s / segs
            p_mid = base + up * (h * f) + fwd * (math.sin(tilt) * h * f * f) - up * (0.06 * (1 - f))
            row = []
            for e in (-1, 1):
                p = p_mid + side * (e * w * 0.5 * (1 + 0.2 * f))
                nrm = (up * 0.8 + fwd * 0.2 * (1 if tilt >= 0 else -1)).normalized()
                row.append(geo.vert(p, nrm, (e * 0.5 + 0.5, f), (bend * f ** 1.5, phase, lerp(ao0, 1.0, f ** 0.7), f)))
            rows.append(row)
        for s in range(segs):
            geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), mat)


def leaf_card(geo, center, normal, size, mat, rng, bend=0.2, ao=1.0, flutter=1.0, aspect=1.0, up_hint=None):
    """A flat leaf card (foliage convention), square, facing `normal`."""
    n = normal.normalized()
    t = vc.any_perp(n) if up_hint is None else (up_hint - n * up_hint.dot(n)).normalized()
    t = vc.rot_about(t, n, rng.uniform(-0.6, 0.6))
    b = n.cross(t)
    h = size * 0.5
    phase = rng.random()
    ids = []
    for cx, cy in [(-1, -1), (1, -1), (1, 1), (-1, 1)]:
        p = center + b * (cx * h) + t * (cy * h * aspect)
        ids.append(geo.vert(p, n, (cx * 0.5 + 0.5, cy * 0.5 + 0.5), (bend, phase, ao, flutter * (0.5 + 0.5 * cy))))
    geo.face(ids, mat)


# ---------------------------------------------------------------- cloth

def cloth(geo, top_center, right, down, width, height, mat, rng, cols=5, rows=7, fold=0.05,
          gather=0.0, cell=0, cells=4, tint=(1, 1, 1), ao=1.0, billow=0.0, sway_pow=1.3, uv_cell=True):
    """A hanging cloth panel: top edge fixed, folds across, optionally gathered toward the right at the
    bottom (a curtain tied back). UVs map onto one cell of the banner atlas (cell of `cells`)."""
    right = right.normalized()
    down = down.normalized()
    out = right.cross(down).normalized()  # toward the viewer when right x down
    seed = rng.uniform(0, 10)

    def fn(i, j):
        v = i / rows
        u = j / cols
        # gathering: the bottom pulls toward u = 1 (right), the cloth narrows and bunches
        g = gather * smoothstep(0.1, 1.0, v)
        x = (u - 0.5) * width
        x = lerp(x, width * 0.5 - (1 - u) * width * 0.25, g)
        folds = math.sin(u * math.pi * (3.0 + 2 * g) + seed) * fold * (0.4 + 0.6 * v + 1.5 * g)
        bulge = billow * math.sin(math.pi * u) * v
        p = top_center + right * x + down * (v * height * (1 - 0.06 * g)) + out * (folds + bulge)
        dfx = math.cos(u * math.pi * (3.0 + 2 * g) + seed) * fold * math.pi * 3.0 / width
        n = (out - right * dfx).normalized()
        if uv_cell:
            uv = ((cell + u) / cells, 1.0 - v)
        else:
            uv = (u * width, (1 - v) * height)
        a = lerp(ao * 0.8, ao, 1 - v * 0.3)
        return p, n, uv, C(tint, a, sway=v ** sway_pow)
    return grid(geo, rows, cols, fn, mat)


def ribbon(geo, top, down, length, width, mat, rng, tint=(1, 1, 1), segs=5, cloth_v=(0.0, 1.0)):
    """A narrow hanging ribbon (strip of quads), free end sways most."""
    down = down.normalized()
    side = vc.any_perp(down)
    side = vc.rot_about(side, down, rng.uniform(0, 6.28))
    twist = rng.uniform(-0.8, 0.8)
    rows = []
    for s in range(segs + 1):
        f = s / segs
        sd = vc.rot_about(side, down, twist * f)
        c = top + down * (length * f) + sd.cross(down) * 0.04 * math.sin(f * 3 + twist)
        n = sd.cross(down).normalized()
        row = []
        for e in (-1, 1):
            p = c + sd * (e * width * 0.5)
            u = cloth_v[0] + (cloth_v[1] - cloth_v[0]) * (0.5 + 0.5 * e)
            row.append(geo.vert(p, n, (u, f * length * 2.0), C(tint, 1.0, sway=f ** 1.2)))
        rows.append(row)
    for s in range(segs):
        geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), mat)


# ---------------------------------------------------------------- props

GOURD_PROFILE = [(0.0, 0.0), (0.08, 0.012), (0.125, 0.06), (0.125, 0.14), (0.085, 0.21),
                 (0.058, 0.26), (0.06, 0.31), (0.03, 0.36), (0.012, 0.38)]


def gourd_lantern(geo, kit, hang_point, length=0.35, scale=1.0, rng=None, tint=(1.0, 0.9, 0.75)):
    """A hanging gourd lantern: rope from `hang_point` down `length`, then the gourd. Returns the
    glow centre (Blender coordinates)."""
    rng = rng or random.Random(1)
    s = scale
    top = hang_point - Vector((0, 0, length))
    prof = [(r * s, z * s) for r, z in GOURD_PROFILE]
    h = prof[-1][1]
    base = top - Vector((0, 0, h))
    sway = 1.0

    def col(i, t, a):
        return C(tint, lerp(0.75, 1.0, t), sway=0.6 * sway)
    lathe(geo, prof, 9, kit.m("gourd"), col, center=base, uv_u=1.0)
    # a little woven cap and the rope
    lathe(geo, [(0.02 * s, h * 0.95), (0.05 * s, h * 0.9), (0.045 * s, h * 1.02), (0.0, h * 1.06)], 6,
          kit.m("rope"), lambda i, t, a: C((0.8, 0.68, 0.48), 0.85, sway=0.5), center=base)
    rope(geo, hang_point, top + Vector((0, 0, 0.02)), 0.008, kit.m("rope"), segs=2, sides=3,
         col=C((0.8, 0.7, 0.5), 0.9, sway=0.3))
    return base + Vector((0, 0, h * 0.45))


def jar(geo, kit, center, rng, height=0.6, tint=(1, 1, 1), shape=0):
    profiles = [
        [(0.0, 0.0), (0.16, 0.0), (0.24, 0.12), (0.27, 0.3), (0.22, 0.48), (0.13, 0.56), (0.12, 0.6),
         (0.15, 0.64), (0.11, 0.645), (0.1, 0.58)],
        [(0.0, 0.0), (0.12, 0.0), (0.2, 0.08), (0.23, 0.2), (0.2, 0.33), (0.1, 0.4), (0.09, 0.44),
         (0.12, 0.47), (0.08, 0.475), (0.07, 0.42)],
    ]
    p = profiles[shape % len(profiles)]
    k = height / p[-3][1]
    prof = [(r * k * 0.9, z * k) for r, z in p]
    lathe(geo, prof, 12, kit.m("clay"), lambda i, t, a: C(tint, lerp(0.6, 1.0, smoothstep(0.0, 0.4, t))),
          center=center, uv_u=1.0)


def basket(geo, kit, center, rng, radius=0.28, height=0.3, tint=(1, 1, 1), filled=None):
    prof = [(0.0, 0.0), (radius * 0.75, 0.0), (radius * 0.92, height * 0.3), (radius, height * 0.85),
            (radius * 1.03, height), (radius * 0.95, height * 1.02), (radius * 0.9, height * 0.9)]
    lathe(geo, prof, 12, kit.m("wattle"), lambda i, t, a: C(tint, lerp(0.55, 1.0, t)), center=center)
    if filled:
        mat, col = filled
        lathe(geo, [(radius * 0.9, height * 0.88), (radius * 0.6, height * 1.05), (0.0, height * 1.12)], 10,
              kit.m(mat), lambda i, t, a: C(col, 0.9), center=center)


def report(geo):
    """Triangles per material (for budgets)."""
    out = {}
    for f, m in zip(geo.faces, geo.fmat):
        out[geo.materials[m]] = out.get(geo.materials[m], 0) + len(f) - 2
    return dict(sorted(out.items(), key=lambda kv: -kv[1]))


# ---------------------------------------------------------------- village v2 helpers

# Painted pot profiles [(r, z)] (unit height: scaled to the pot's height), foot to lip, outside then a
# short way down the inside of the lip.
POT_SHAPES = {
    "amphora": [(0.0, 0.0), (0.1, 0.0), (0.2, 0.08), (0.3, 0.3), (0.31, 0.45), (0.25, 0.66), (0.12, 0.8),
                (0.1, 0.9), (0.14, 0.97), (0.12, 1.0), (0.1, 0.94)],
    "round": [(0.0, 0.0), (0.2, 0.0), (0.38, 0.12), (0.46, 0.38), (0.42, 0.66), (0.3, 0.86), (0.28, 0.93),
              (0.33, 1.0), (0.29, 1.0), (0.27, 0.92)],
    "bowl": [(0.0, 0.0), (0.3, 0.0), (0.5, 0.2), (0.62, 0.62), (0.66, 1.0), (0.6, 1.0), (0.56, 0.7)],
    "jug": [(0.0, 0.0), (0.22, 0.0), (0.33, 0.14), (0.36, 0.38), (0.28, 0.62), (0.15, 0.78), (0.16, 0.92),
            (0.21, 1.0), (0.17, 1.0), (0.14, 0.9)],
    "storage": [(0.0, 0.0), (0.28, 0.0), (0.4, 0.15), (0.44, 0.5), (0.4, 0.78), (0.3, 0.9), (0.28, 0.95),
                (0.3, 1.0), (0.26, 1.0)],
    "cup": [(0.0, 0.0), (0.32, 0.0), (0.42, 0.25), (0.48, 0.8), (0.52, 1.0), (0.46, 1.0), (0.42, 0.75)],
}


def pot(geo, kit, center, shape, height, row, rng, tint=(1, 1, 1), sides=14, lid=False, handle=False,
        rot=0.0, wraps=1.0):
    """A painted clay pot on the pottery atlas: `row` (0..3, top to bottom of the atlas) is its design,
    u runs once (or `wraps` times) around, v from the foot (bottom of the strip) to the lip (top)."""
    prof = [(r * height, z * height) for r, z in POT_SHAPES[shape]]
    idx = lathe(geo, prof, sides, kit.m("pottery"),
                lambda i, t, a: C(tint, lerp(0.62, 1.0, smoothstep(0.0, 0.35, t))), center=center,
                a0=rot, a1=rot + 2 * math.pi)
    # profile fraction along the outside (up to the lip's top) -> the strip's height
    lip_k = next(k for k in range(len(prof)) if prof[k][1] >= height * 0.999)
    cum = [0.0]
    for k in range(1, len(prof)):
        cum.append(cum[-1] + math.hypot(prof[k][0] - prof[k - 1][0], prof[k][1] - prof[k - 1][1]))
    out_len = cum[lip_k] if cum[lip_k] > 0 else 1.0
    # as many strips up the pot as keep the paint undistorted (the atlas is 1024 px around, 256 px a
    # strip): tall pots get two or three bands of design, squat cups one
    circ = 2 * math.pi * max(r for r, _ in prof) / wraps
    k = max(1, min(4, round(4.0 * out_len / circ)))
    row = min(row, 4 - k)
    vb = 1.0 - (row + k) * 0.25 + 0.006
    for i, ring in enumerate(idx):
        f = min(cum[i] / out_len, 1.0) if i <= lip_k else 1.0
        for j, vi in enumerate(ring):
            geo.uv[vi] = (wraps * j / (len(ring) - 1), vb + f * (0.25 * k - 0.012))
    if lid:
        r_lid = prof[-2][0] * 1.05
        lathe(geo, [(r_lid, height), (r_lid * 0.85, height + height * 0.06), (r_lid * 0.25, height + height * 0.1),
                    (r_lid * 0.2, height + height * 0.16), (0.0, height + height * 0.17)], sides, kit.m("clay"),
              lambda i, t, a: C((tint[0] * 0.95, tint[1] * 0.88, tint[2] * 0.82), 0.9), center=center)
    if handle:
        # a loop handle on the jug's shoulder (Blender -X side)
        a = rot + math.pi
        d = Vector((math.cos(a), math.sin(a), 0))
        pts = []
        for k in range(7):
            f = k / 6
            z = lerp(0.82, 0.42, f) * height
            r = lerp(0.17, 0.33, f) * height + math.sin(f * math.pi) * 0.14 * height
            pts.append(center + d * r + Vector((0, 0, z)))
        vc.tube(geo, pts, [0.028 * height / 0.5] * len(pts), 5, kit.m("clay"),
                lambda i, t: C((tint[0] * 0.95, tint[1] * 0.85, tint[2] * 0.78), 0.85), uv_scale_v=0.2, u_tiles=1)
    return idx


def hang_bundle(geo, kit, hang_point, rng, cell=None, length=None, cards=2, twine=0.06):
    """A drying bundle hanging from `hang_point`: crossed cards on one cell of the herb atlas
    (0 lavender, 1 sage, 2 garlic, 3 chili; top-left, top-right, bottom-left, bottom-right)."""
    cell = rng.randrange(4) if cell is None else cell
    length = length or rng.uniform(0.38, 0.55)
    u0 = (cell % 2) * 0.5
    v_top = 1.0 if cell < 2 else 0.5  # Blender UV: v = 1 at the image top
    a0 = rng.uniform(0, math.pi)
    top = hang_point - Vector((0, 0, twine))
    rope(geo, hang_point, top + Vector((0, 0, 0.01)), 0.006, kit.m("rope"), segs=1, sides=3,
         col=C((0.8, 0.7, 0.5), 0.85))
    phase = rng.random()
    w = length * 0.62
    for c in range(cards):
        a = a0 + c * math.pi / cards
        side = Vector((math.cos(a), math.sin(a), 0))
        nrm = side.cross(Vector((0, 0, 1)))
        rows = []
        for s in range(3):
            f = s / 2
            row = []
            for e in (-1, 1):
                p = top + side * (e * w * 0.5) - Vector((0, 0, length * f))
                uv = (u0 + 0.5 * (0.5 + 0.5 * e), v_top - 0.01 - f * 0.48)
                # foliage colour: R bend (the free end swings), G phase, B AO, A flutter
                row.append(geo.vert(p, nrm, uv, (0.25 * f, phase, lerp(0.75, 1.0, f), 0.3 * f)))
            rows.append(row)
        for s in range(2):
            geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), kit.m("herbs_dry"))


def atlas_clump(geo, kit, base, cell, rng, height, width, cards=3, mat="meadow", bend=0.4, lean=0.12):
    """Crossed upright cards showing one cell of a 2x2 atlas (bottom of the cell at the base)."""
    u0 = (cell % 2) * 0.5
    v0 = 0.5 if cell < 2 else 0.0
    a0 = rng.uniform(0, math.pi)
    for c in range(cards):
        a = a0 + c * math.pi / cards + rng.uniform(-0.25, 0.25)
        side = Vector((math.cos(a), math.sin(a), 0))
        fwd = side.cross(Vector((0, 0, 1)))
        h = height * rng.uniform(0.85, 1.12)
        w = width * rng.uniform(0.85, 1.1)
        tilt = rng.uniform(-lean, lean)
        phase = rng.random()
        rows = []
        for s in range(3):
            f = s / 2
            row = []
            for e in (-1, 1):
                p = base + side * (e * w * 0.5) + Vector((0, 0, h * f - 0.03)) + fwd * (tilt * h * f * f)
                n = (Vector((0, 0, 1)) * 0.7 + fwd * 0.3 * (1 if tilt >= 0 else -1)).normalized()
                uv = (u0 + (e * 0.5 + 0.5) * 0.5, v0 + 0.004 + f * 0.49)
                row.append(geo.vert(p, n, uv, (bend * f ** 1.5, phase, lerp(0.5, 1.0, f ** 0.8), f)))
            rows.append(row)
        for s in range(2):
            geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), kit.m(mat))


def trim_post(geo, kit, base, top, r, row, rng, sides=8, tint=(1, 1, 1), plain_foot=0.45, knob=True):
    """A carved post: plain foot, then the carved trim sheet's strip `row` (0 spirals, 1 leaves,
    2 chevrons, 3 braid) wrapped around it with the band running up the post."""
    t = (top - base).normalized()
    L = (top - base).length
    mid = base + t * min(plain_foot, L * 0.4)
    cylinder(geo, base, mid, r * 1.06, r, sides, kit.m("wood"), col=C((0.78, 0.7, 0.6), 0.6), cap1=False)
    rings = cylinder(geo, mid, top, r, r * 0.94, sides, kit.m("trim"),
                     col=lambda f, a: C(tint, lerp(0.7, 1.0, smoothstep(0.0, 0.3, f))), cap1=True,
                     cap_mat=kit.m("logend"), rings=2, frame=vc.any_perp(t))
    # trim strip: the band (u in the atlas) runs along the post, v across one strip (wrapping twice)
    seg_len = (top - mid).length
    vb = 1.0 - (row + 1) * 0.25
    for k, ring in enumerate(rings):
        f = k / (len(rings) - 1)
        for s, vi in enumerate(ring):
            geo.uv[vi] = (f * seg_len / 1.1, vb + 0.004 + 0.242 * abs(((s / (len(ring) - 1)) * 2.0) % 2.0 - 1.0))
    if knob:
        lathe(geo, [(r * 0.95, 0.0), (r * 1.2, 0.05), (r * 0.9, 0.12), (r * 0.4, 0.17), (0.0, 0.19)], sides,
              kit.m("carved"), lambda i, tt, a: C((1, 0.95, 0.85), 0.9), center=top)


def ladder(geo, kit, foot, top, rng, width=0.5, rung=0.32):
    """A pole ladder from `foot` to `top` (rails either side of the line, rungs lashed across)."""
    axis = (top - foot)
    L = axis.length
    t = axis.normalized()
    side = t.cross(Vector((0, 0, 1)))
    side = side.normalized() if side.length > 1e-6 else Vector((1, 0, 0))
    for e in (-1, 1):
        p0 = foot + side * (e * width * 0.5)
        p1 = top + side * (e * width * 0.46) + t * 0.12
        cylinder(geo, p0, p1, 0.035, 0.03, 5, kit.m("wood"), col=C((0.92, 0.84, 0.74), 0.85), cap1=True,
                 cap_mat=kit.m("logend"))
    n = int((L - 0.2) / rung)
    for k in range(n):
        f = (k + 0.7) / (n + 0.4)
        c = foot.lerp(top, f)
        w = lerp(width * 0.5, width * 0.46, f) + 0.04
        cylinder(geo, c - side * w, c + side * w, 0.022, 0.022, 4, kit.m("wood"),
                 col=C((0.85, 0.76, 0.66), 0.8), cap0=True, cap1=True, cap_mat=kit.m("logend"))
        for e in (-1, 1):
            q = c + side * (e * (w - 0.05))
            rope(geo, q - t * 0.04, q + t * 0.04, 0.028, kit.m("rope"), segs=1, sides=4,
                 col=C((0.8, 0.7, 0.5), 0.8))


def sack(geo, kit, center, rng, height=0.55, radius=0.24, tint=(0.92, 0.86, 0.72)):
    """A tied grain sack (lumpy linen)."""
    seed = rng.uniform(0, 20)
    prof = [(0.0, 0.0), (radius * 0.8, 0.0), (radius, height * 0.12), (radius * 1.04, height * 0.45),
            (radius * 0.88, height * 0.75), (radius * 0.35, height * 0.9), (radius * 0.18, height * 0.93),
            (radius * 0.3, height * 1.05), (radius * 0.05, height * 1.08)]
    lathe(geo, prof, 10, kit.m("canopy"), lambda i, t, a: C(tint, lerp(0.6, 1.0, smoothstep(0.0, 0.4, t))),
          center=center, rfn=lambda i, a, p: 0.03 * n3(p, 5.0, seed) if 0 < i < 6 else 0.0)


def plank(geo, kit, center, size, mat="wood", rot=0.0, tint=(0.9, 0.82, 0.72), ao=0.9):
    box(geo, center, size, kit.m(mat), col=C(tint, ao), rot=Matrix.Rotation(rot, 3, "Z"))


def cone_roof(geo, kit, center, radius, height, rng, mat="thatch", sides=20, lip=0.08, grass_top=True,
              ao_under=0.4):
    """A conical thatch roof: thick lip, underside, a grassy knot at the top."""
    prof = [(radius * 0.9, -lip * 1.5), (radius, -lip), (radius * 1.02, 0.0), (radius * 0.55, height * 0.5),
            (radius * 0.12, height * 0.93), (0.0, height)]
    idx = lathe(geo, prof, sides, kit.m(mat), lambda i, t, a: C((1, 0.95, 0.85), lerp(0.75, 1.0, t)),
                center=center, rfn=lambda i, a, p: 0.03 * math.sin(a * 13 + i) if 1 < i < 5 else 0.0)
    # thatch stalks run down the slope: u around, v down the cone
    for i, ring in enumerate(idx):
        for j, vi in enumerate(ring):
            geo.uv[vi] = (radius * 2 * math.pi * j / sides, (len(idx) - 1 - i) * 0.4)
    lathe(geo, [(0.0, -lip * 2.2), (radius * 0.9, -lip * 1.5)], sides, kit.m(mat),
          lambda i, t, a: C((0.9, 0.85, 0.75), ao_under), center=center)
    if grass_top:
        top = center + Vector((0, 0, height * 0.9))
        for k in range(5):
            tuft(geo, top + vc.rand_unit(rng) * 0.08, Vector((0, 0, 1)) + vc.rand_unit(rng) * 0.3,
                 kit.m("roof_grass"), rng, 0.32, 0.4, cards=2, bend=0.2, ao0=0.6)


def thatch_roof(geo, kit, rng, eave0, eave1, ridge1, ridge0, courses=5, thick=0.09, tufts=0, tint=(1.0, 0.97, 0.9)):
    """M8 world: a thatched roof panel with real depth: overlapping courses of straw, each standing proud at its shaggy
    butt end and tucked under the next one up, on a slightly sagging, lumpy surface. It replaced a flat quad with a
    moss texture framed by bound rolls, which read as a green rectangle in a rope frame from the god camera. About 200
    triangles a panel. eave0-eave1 is the low edge, ridge0-ridge1 the high one (above eave0 and eave1)."""
    if (eave1 - eave0).cross(ridge0 - eave0).z < 0:
        eave0, eave1, ridge0, ridge1 = eave1, eave0, ridge1, ridge0
    L = (eave1 - eave0).length
    S = (ridge0 - eave0).length
    e = (eave1 - eave0).normalized()
    n = (eave1 - eave0).cross(ridge0 - eave0).normalized()
    down = (eave0 - ridge0).normalized()
    seg = max(4, int(L / 0.32))
    seed = rng.uniform(0, 50)
    mat = kit.m("thatch")

    def P(u, v):
        p = eave0.lerp(eave1, u).lerp(ridge0.lerp(ridge1, u), max(min(v, 1.0), -0.3))
        return p + n * (0.04 * math.sin(math.pi * min(max(v, 0.0), 1.0)) + 0.03 * n3((u * L, v * S, 0.0), 1.1, seed))

    for k in range(courses):
        v0 = k / courses
        v1 = min((k + 1.35) / courses, 1.0)
        tone = rng.uniform(0.9, 1.05)
        col = (tint[0] * tone, tint[1] * tone, tint[2] * tone)
        over = (0.14 if k == 0 else 0.07) / S  # how far the butt ends hang over the course below
        rows = []
        for j in range(seg + 1):
            u = j / seg
            shag = over * (1.0 + 0.8 * n3((u * L * 2.7, k * 3.1, 0.0), 1.0, seed + 5.0))
            vb = v0 - shag
            rows.append((
                geo.vert(P(u, vb) + n * thick * 0.12, (down * 0.7 + n * 0.7).normalized(), (u * L + k * 0.41, -vb * S), C(col, 0.58)),
                geo.vert(P(u, vb + 0.03 / S) + n * thick, (down * 0.35 + n).normalized(), (u * L + k * 0.41, -vb * S - 0.03), C(col, 0.86)),
                geo.vert(P(u, v0 + 0.45 / courses) + n * thick * 0.62, n, (u * L + k * 0.41, -(v0 + 0.45 / courses) * S), C(col, 0.98)),
                geo.vert(P(u, v1) + n * thick * 0.2, (n - down * 0.12).normalized(), (u * L + k * 0.41, -v1 * S), C(col, 0.8)),
            ))
        for j in range(seg):
            for r in range(3):
                geo.face((rows[j][r], rows[j + 1][r], rows[j + 1][r + 1], rows[j][r + 1]), mat)
        # the gable ends of this course
        for u, side in ((0.0, -e), (1.0, e)):
            vb = v0 - over
            pts = [P(u, vb) + n * thick * 0.12, P(u, v1) + n * thick * 0.2, P(u, v0 + 0.45 / courses) + n * thick * 0.62,
                   P(u, vb + 0.03 / S) + n * thick]
            ids = [geo.vert(p, side, ((p - eave0).dot(down) * -1.0, (p - eave0).dot(n)), C(col, 0.6)) for p in pts]
            geo.face(ids if u > 0.5 else ids[::-1], mat)
    # the underside
    under = [eave0 - n * 0.02, eave1 - n * 0.02, ridge1 - n * 0.02, ridge0 - n * 0.02]
    ids = [geo.vert(p, -n, ((p - eave0).dot(e), (p - eave0).dot(down)), C((1.0, 0.96, 0.88), 0.4)) for p in under]
    geo.face(ids[::-1], mat)
    for k in range(tufts):
        p = P(rng.random(), rng.choice((0.04, 0.12, 0.3, 0.5, 0.85, 0.95))) + n * thick * 0.7
        tuft(geo, p, (n + Vector((0, 0, 0.6))).normalized(), kit.m("roof_grass"), rng, rng.uniform(0.2, 0.32), 0.34,
             cards=2, bend=0.2, ao0=0.6)


def straw_roll(geo, kit, p0, p1, r, rng, segs=None):
    """A bound straw roll from p0 to p1 (roof edges): stalks run along it, twine rings round it (the
    thatch_rim texture: v along the roll, u around)."""
    L = (p1 - p0).length
    t = (p1 - p0).normalized()
    p0 = p0 - t * r * 0.6
    p1 = p1 + t * r * 0.6
    n = segs or max(3, int(L / 0.35))
    seed = rng.uniform(0, 30)
    pts = [p0.lerp(p1, k / n) for k in range(n + 1)]
    radii = [r * (0.82 + 0.18 * math.sin(math.pi * k / n)) * (1 + 0.06 * n3((k, 0, 0), 0.9, seed)) for k in range(n + 1)]
    vc.tube(geo, pts, radii, 8, kit.m("thatch_rim"), lambda i, tt: C((1, 0.96, 0.88), 0.9), uv_scale_v=1.0,
            u_tiles=1.0, cap_end=True)
