"""Birds for the flocks (premium wave 2): a lofted body under jointed card wings, cut to each species' feathered
silhouette by its plumage (GPT image, one top view per species, art/inbox/fauna_r2_bird_<species>_top/).

    blender -b --factory-startup --python-exit-code 1 --python art/blender/fauna/bird.py [-- --no-atlas]

The mesh: one bird for all four species (the outline is the texture's alpha), 1 unit = 1 m of wingspan, nose toward Godot -Z.
- The wings and tail are a grid in the card's plane, with columns on the joints the shader bends: shoulder |x| = 0.045,
  elbow 0.22, wrist 0.36 (shaders/fauna/bird.gdshader flaps, folds and glides them).
- The body is a loft (a spindle, deeper below than above) from the tail's root to the head, narrow enough to stay inside
  every species' painted body from above, so the bird has volume from the side and from below.
- UV: the card's top view (u = x + 0.5, v = 0.5 - y) inside one atlas cell; the shader picks the species' cell.
- Vertex colour A = how far out along the wing (0 body .. 1 tip), R = 1 on the body loft.

The atlas (game/assets/textures/fauna/birds_top.png, 2048 px, 2x2 cells: tern, swallow / egret, kestrel, the SPECIES order in
src/fauna/fauna.gd): each top view keyed off its magenta, centred on its body's axis, the wingspan scaled to the cell, and
the colour bled under the alpha (no dark mip fringes).
"""
import math
import os
import sys
from pathlib import Path

import bpy
import numpy as np

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "game/assets/models/fauna/bird.glb"
ATLAS = ROOT / "game/assets/textures/fauna/birds_top.png"
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
SPECIES = ["tern", "swallow", "egret", "kestrel"]
CELL = 1024

sys.path.insert(0, str(ROOT / "art" / "tools"))


def build_mesh():
    XS = [0.0, 0.045, 0.09, 0.15, 0.22, 0.29, 0.36, 0.43, 0.5]
    XS = [-x for x in reversed(XS[1:])] + XS
    YS = [-0.5, -0.36, -0.22, -0.1, 0.0, 0.1, 0.2, 0.3, 0.4, 0.5]
    verts, faces, uvs, cols = [], [], [], []
    for y in YS:
        for x in XS:
            ax = abs(x)
            # a little camber: the wing bows down to its edges; a slight dihedral
            z = 0.012 * math.exp(-((ax / 0.06) ** 2)) - 0.03 * (ax ** 2) + 0.008 * math.sin(math.pi * min(ax / 0.5, 1.0))
            verts.append((x, y, z))
            uvs.append((x + 0.5, y + 0.5))
            cols.append((0.0, 0.0, 0.0, min(1.0, ax / 0.5)))
    nx = len(XS)
    for j in range(len(YS) - 1):
        for i in range(nx - 1):
            a = j * nx + i
            faces.append((a, a + 1, a + nx + 1, a + nx))
    # the body: a spindle from the tail's root (y -0.12) to the head (0.33), elliptic sections, deeper below (the belly)
    o = len(verts)
    rings, around = 12, 10
    y0, y1 = -0.12, 0.33
    verts.append((0.0, y0 - 0.01, 0.0))
    uvs.append((0.5, y0 - 0.01 + 0.5))
    cols.append((1.0, 0.0, 0.0, 0.0))
    for r in range(1, rings):
        t = r / rings
        y = y0 + (y1 - y0) * t
        # widest a little ahead of the middle (the breast); a rounder head at the front
        w = 0.034 * math.sin(math.pi * t) ** 0.55 * (1.0 - 0.25 * max(0.0, t - 0.75) / 0.25)
        for k in range(around):
            a = 2 * math.pi * k / around
            sx, sz = math.cos(a), math.sin(a)
            x = w * sx
            z = w * (0.75 if sz > 0 else 1.05) * sz
            verts.append((x, y, z))
            uvs.append((x + 0.5, y + 0.5))
            cols.append((1.0, 0.0, 0.0, 0.0))
    verts.append((0.0, y1 + 0.01, 0.002))
    uvs.append((0.5, y1 + 0.01 + 0.5))
    cols.append((1.0, 0.0, 0.0, 0.0))
    last = len(verts) - 1
    for k in range(around):
        faces.append((o, o + 1 + k, o + 1 + (k + 1) % around))
    for r in range(rings - 2):
        b0 = o + 1 + r * around
        b1 = b0 + around
        for k in range(around):
            faces.append((b0 + k, b1 + k, b1 + (k + 1) % around, b0 + (k + 1) % around))
    b0 = o + 1 + (rings - 2) * around
    for k in range(around):
        faces.append((b0 + (k + 1) % around, b0 + k, last))
    me = bpy.data.meshes.new("bird")
    me.from_pydata(verts, [], faces)
    me.validate()
    uvl = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            uvl.data[li].uv = uvs[me.loops[li].vertex_index]
    ca = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(cols):
        ca.data[i].color = c
    me.color_attributes.active_color = ca
    me.shade_smooth()
    mat = bpy.data.materials.new("bird")
    mat.use_nodes = True
    me.materials.append(mat)
    obj = bpy.data.objects.new("bird", me)
    bpy.context.scene.collection.objects.link(obj)
    bpy.ops.object.select_all(action="SELECT")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=str(OUT), export_format="GLB", export_vertex_color="ACTIVE",
                              export_materials="PLACEHOLDER", export_yup=True, export_apply=True)
    me.calc_loop_triangles()
    print("wrote", OUT, len(me.loop_triangles), "tris")


def build_atlas():
    import sacred_textures as T  # load (resize, rows top-down), key_alpha (magenta), bleed, save
    atlas = np.zeros((CELL * 2, CELL * 2, 4), np.float32)
    for i, sp in enumerate(SPECIES):
        job = f"fauna_r2_bird_{sp}_top"
        px = T.key_alpha(T.load(job, f"{sp}_top.png", CELL))
        a = px[..., 3]
        cols = np.nonzero(a.max(0) > 0.5)[0]
        rows = np.nonzero(a.max(1) > 0.5)[0]
        # centre the bird on its body's axis (the alpha's centre of mass across x), wingspan to 96% of the cell, the body's
        # middle on the cell's centre line (the mesh's body spans card y -0.12..0.33, so the bird's mass sits a little high)
        xs = np.arange(CELL)
        cx = float((a.sum(0) * xs).sum() / a.sum())
        span = max(cx - cols[0], cols[-1] - cx) * 2.0
        s = 0.96 * CELL / span
        # the wing's leading edge to the card's y = 0.3 (the mesh's head end): the wing root row is where the alpha is widest
        width = (a > 0.5).sum(1)
        wing_row = float(np.median(np.nonzero(width > 0.8 * width.max())[0]))
        out = np.zeros((CELL, CELL, 4), np.float32)
        yy, xx = np.mgrid[0:CELL, 0:CELL].astype(np.float32)
        # target pixel -> source pixel: the wing row lands at v = 0.5 - 0.12 (card y = 0.12)
        sx = cx + (xx - CELL / 2) / s
        sy = wing_row + (yy - CELL * 0.38) / s
        x0 = np.clip(np.floor(sx).astype(int), 0, CELL - 2)
        y0 = np.clip(np.floor(sy).astype(int), 0, CELL - 2)
        fx = np.clip(sx - x0, 0, 1)[..., None]
        fy = np.clip(sy - y0, 0, 1)[..., None]
        v = (px[y0, x0] * (1 - fx) * (1 - fy) + px[y0, x0 + 1] * fx * (1 - fy) + px[y0 + 1, x0] * (1 - fx) * fy + px[y0 + 1, x0 + 1] * fx * fy)
        inside = ((sx >= 0) & (sx < CELL - 1) & (sy >= 0) & (sy < CELL - 1))[..., None]
        out = np.where(inside, v, 0.0)
        # (the mirror's average: the generator's birds are near symmetric, and the wings must flap as a pair)
        out = 0.5 * (out + out[:, ::-1])
        # the edge pixels keep a trace of the magenta (a pink rim on the white tern and egret in the mips): the colour under every
        # soft or pinkish pixel comes from the clean feathers inside, the alpha stays as keyed
        a = out[..., 3].copy()
        mag = np.minimum(out[..., 0], out[..., 2]) - out[..., 1]
        tmp = out.copy()
        tmp[..., 3] = np.where((mag > 0.03) | (a < 0.97), 0.0, a)
        out = T.bleed(tmp)
        out[..., 3] = a
        r, c = divmod(i, 2)
        atlas[r * CELL:(r + 1) * CELL, c * CELL:(c + 1) * CELL] = out
        print(f"{sp}: span {span:.0f} px -> scale {s:.3f}, axis {cx:.1f}, wing row {wing_row:.0f}")
    T.save(str(ATLAS), atlas)
    print("wrote", ATLAS)


bpy.ops.wm.read_factory_settings(use_empty=True)
build_mesh()
if "--no-atlas" not in ARGS:
    build_atlas()
