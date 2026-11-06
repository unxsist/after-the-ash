"""Growth that appears when the sacred site wakes: moss mats, flower clumps and vine strips.

blender -b --python art/blender/sites/site_growth.py

  site_moss.glb         a low, lumpy moss mat (about 2.4 m across). Textured triplanar in the game, its rim torn away by the
                        moss's own detail (vertex colour B = 1 in the middle, 0 at the rim)
  site_bloom_star.glb   crossed cards from game/assets/textures/sites/site_bloom.png (GPT image): white star flowers
  site_bloom_lily.glb   the tall pale-gold lilies
  site_bloom_daisy.glb  the low cushion of daisies
  site_bloom_fern.glb   the young ferns
  site_vine_strip.glb   a bent ribbon, 1 m wide and 1 m tall, for vines climbing the stones. UV.x spans one column of
                        site_vines.png (the shader adds the column), vertex colour R = along (0 base, 1 tip)

Vertex colour A = 0 at the base, 1 at the top (grow-in and sway weight), R = per-card phase.
Origins at the base centre.
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bpy  # noqa: E402
from mathutils import Vector, noise  # noqa: E402

import site_common as sc  # noqa: E402

noise.seed_set(3)
# (u0, v0) of each 2x2 cell in Blender UV space (v up)
CELLS = {"star": (0.0, 0.5), "lily": (0.5, 0.5), "daisy": (0.0, 0.0), "fern": (0.5, 0.0)}


def colour_layer(me, values):
    a = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(values):
        a.data[i].color = c
    me.color_attributes.active_color = a


def moss():
    sc.reset()
    rings, sectors = 6, 18
    verts, cols, faces = [(0.0, 0.0, 0.11)], [(0.0, 0.0, 1.0, 1.0)], []
    for r in range(1, rings + 1):
        t = r / rings
        for s in range(sectors):
            a = s / sectors * math.tau
            p = Vector((math.cos(a), math.sin(a), 0.0))
            outline = 1.0 + 0.32 * noise.noise(p * 1.9 + Vector((3.0, 0.0, 0.0))) + 0.14 * noise.noise(p * 5.0)
            q = p * t * 1.2 * outline
            lump = 0.5 + 0.5 * noise.noise(q * 1.8 + Vector((0.0, 0.0, 3.0)))
            z = (1.0 - t ** 2.2) * (0.07 + 0.09 * lump) - 0.015
            verts.append((q.x, q.y, z))
            cols.append((0.0, 0.0, 1.0 - t ** 1.5, min(1.0, max(0.0, 1.0 - t))))
    for s in range(sectors):
        faces.append((0, 1 + s, 1 + (s + 1) % sectors))
    for r in range(rings - 1):
        for s in range(sectors):
            a = 1 + r * sectors + s
            b = 1 + r * sectors + (s + 1) % sectors
            faces.append((a, a + sectors, b + sectors, b))
    me = bpy.data.meshes.new("mesh")
    me.from_pydata(verts, [], faces)
    colour_layer(me, cols)
    me.materials.append(bpy.data.materials.new("site_moss"))
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, "site_moss")


def cards(asset_id, cell, count, width, height, seed):
    sc.reset()
    rng = random.Random(seed)
    u0, v0 = CELLS[cell]
    verts, faces, uvs, cols = [], [], [], []
    margin = 0.012
    cell_uv = [(u0 + margin, v0 + margin), (u0 + 0.5 - margin, v0 + margin),
               (u0 + 0.5 - margin, v0 + 0.5 - margin), (u0 + margin, v0 + 0.5 - margin)]
    for k in range(count):
        a = math.pi * k / count + rng.uniform(-0.2, 0.2)
        w = width * rng.uniform(0.9, 1.1)
        h = height * rng.uniform(0.9, 1.1)
        dx, dy = math.cos(a) * w / 2, math.sin(a) * w / 2
        ox, oy = rng.uniform(-0.05, 0.05) * width, rng.uniform(-0.05, 0.05) * width
        lean = Vector((rng.uniform(-0.08, 0.08), rng.uniform(-0.08, 0.08), 0)) * h
        base = len(verts)
        phase = rng.random()
        for (sx, sz) in ((-1, 0), (1, 0), (1, 1), (-1, 1)):
            verts.append(Vector((ox + dx * sx, oy + dy * sx, sz * h - 0.05)) + lean * sz)
            cols.append((phase, 0.0, 1.0, float(sz)))
        faces.append((base, base + 1, base + 2, base + 3))
        uvs.append(cell_uv)
    # a low card lying nearly flat over the clump, so it still reads as a clump from the high cameras
    a = rng.uniform(0.0, math.pi)
    fw = width * 0.98
    px, py = math.cos(a) * fw * 0.5, math.sin(a) * fw * 0.5
    qx, qy = -math.sin(a) * fw * 0.5, math.cos(a) * fw * 0.5
    base = len(verts)
    phase = rng.random()
    top = height * 0.42
    for (sx, sy, weight) in ((-1, -1, 0.35), (1, -1, 0.35), (1, 1, 1.0), (-1, 1, 1.0)):
        verts.append(Vector((px * sx + qx * sy, py * sx + qy * sy, top * (0.72 + 0.28 * sy))))
        cols.append((phase, 0.0, 1.0, weight))
    faces.append((base, base + 1, base + 2, base + 3))
    uvs.append(cell_uv)
    me = bpy.data.meshes.new("mesh")
    me.from_pydata([tuple(v) for v in verts], [], faces)
    uvl = me.uv_layers.new(name="UVMap")
    for fi, poly in enumerate(me.polygons):
        for j, li in enumerate(poly.loop_indices):
            uvl.data[li].uv = uvs[fi][j]
    colour_layer(me, cols)
    me.materials.append(bpy.data.materials.new("site_bloom"))
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, asset_id)


def vine_strip():
    sc.reset()
    segs = 10
    verts, faces, uvs, cols = [], [], [], []
    for i in range(segs + 1):
        t = i / segs
        # standing off the stone at the foot, closer higher up
        off = 0.10 * (1.0 - t) + 0.04
        bend = math.sin(t * 5.0) * 0.06
        for sx in (-0.5, 0.5):
            verts.append((sx + bend, -off, t))
            uvs.append((sx + 0.5, t))
            cols.append((t, 0.3, 1.0, t))
    for i in range(segs):
        a = i * 2
        faces.append((a, a + 1, a + 3, a + 2))
    me = bpy.data.meshes.new("mesh")
    me.from_pydata(verts, [], faces)
    uvl = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            uvl.data[li].uv = uvs[me.loops[li].vertex_index]
    colour_layer(me, cols)
    me.materials.append(bpy.data.materials.new("site_vines"))
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, "site_vine_strip")


if __name__ == "__main__":
    moss()
    cards("site_bloom_star", "star", 3, 1.15, 0.85, 1)
    cards("site_bloom_lily", "lily", 3, 0.95, 1.35, 2)
    cards("site_bloom_daisy", "daisy", 3, 1.15, 0.62, 3)
    cards("site_bloom_fern", "fern", 3, 1.05, 0.95, 4)
    vine_strip()
