"""Growth that appears when the sacred site wakes: moss cushions and flower clumps.

blender -b --python art/blender/sites/site_growth.py

  site_moss.glb          a lumpy moss cushion (~1.2 m), textured triplanar in the game
  site_flowers_star.glb  crossed cards: white star flowers (art/inbox/site_textures/site_flowers.png, top left)
  site_flowers_bell.glb  crossed cards: a sprig of white bells (bottom left)
  site_moss_tuft.glb     crossed cards: a tuft of moss with sporophytes (top right)

Vertex colour A = 0 at the base, 1 at the top (grow-in and sway weight), R = per-card phase.
Origins at the base centre.
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Vector, noise  # noqa: E402

import site_common as sc  # noqa: E402

noise.seed_set(3)
# (u0, v0) of each 2x2 cell in Blender UV space (v up)
CELLS = {"star": (0.0, 0.5), "moss": (0.5, 0.5), "bell": (0.0, 0.0), "single": (0.5, 0.0)}


def colour_layer(me, values):
    a = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(values):
        a.data[i].color = c
    me.color_attributes.active_color = a


def moss():
    sc.reset()
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=14, v_segments=8, radius=1.0)
    for v in bm.verts:
        p = v.co.copy()
        lump = 1.0 + 0.22 * noise.noise(p * 1.7) + 0.08 * noise.noise(p * 4.0)
        v.co = Vector((p.x * 0.62 * lump, p.y * 0.62 * lump, max(p.z, -0.25) * 0.24 * lump))
    bm.normal_update()
    me = bpy.data.meshes.new("mesh")
    bm.to_mesh(me)
    bm.free()
    colour_layer(me, [(0.0, 0.0, 1.0, max(0.0, min(1.0, v.co.z / 0.24))) for v in me.vertices])
    me.materials.append(bpy.data.materials.new("site_moss"))
    for p in me.polygons:
        p.use_smooth = True
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, "site_moss")


def cards(asset_id, cell, count, width, height, seed):
    sc.reset()
    rng = random.Random(seed)
    u0, v0 = CELLS[cell]
    verts, faces, uvs, cols = [], [], [], []
    for k in range(count):
        a = math.pi * k / count + rng.uniform(-0.2, 0.2)
        w = width * rng.uniform(0.85, 1.1)
        h = height * rng.uniform(0.85, 1.1)
        dx, dy = math.cos(a) * w / 2, math.sin(a) * w / 2
        ox, oy = rng.uniform(-0.05, 0.05) * width, rng.uniform(-0.05, 0.05) * width
        lean = Vector((rng.uniform(-0.08, 0.08), rng.uniform(-0.08, 0.08), 0)) * h
        base = len(verts)
        phase = rng.random()
        for (sx, sz) in ((-1, 0), (1, 0), (1, 1), (-1, 1)):
            verts.append(Vector((ox + dx * sx, oy + dy * sx, sz * h - 0.04)) + lean * sz)
            cols.append((phase, 0.0, 1.0, float(sz)))
        faces.append((base, base + 1, base + 2, base + 3))
        margin = 0.02
        uvs.append([(u0 + margin, v0 + margin), (u0 + 0.5 - margin, v0 + margin),
                    (u0 + 0.5 - margin, v0 + 0.5 - margin), (u0 + margin, v0 + 0.5 - margin)])
    me = bpy.data.meshes.new("mesh")
    me.from_pydata([tuple(v) for v in verts], [], faces)
    uvl = me.uv_layers.new(name="UVMap")
    for fi, poly in enumerate(me.polygons):
        for j, li in enumerate(poly.loop_indices):
            uvl.data[li].uv = uvs[fi][j]
    colour_layer(me, cols)
    me.materials.append(bpy.data.materials.new("site_flowers"))
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, asset_id)


if __name__ == "__main__":
    moss()
    cards("site_flowers_star", "star", 3, 0.75, 0.75, 1)
    cards("site_flowers_bell", "bell", 2, 0.6, 0.6, 2)
    cards("site_moss_tuft", "moss", 3, 0.55, 0.5, 3)
