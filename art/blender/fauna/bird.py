"""A small seabird / swallow for distant flocks: body, tail and two wings, about 60 triangles.

    blender -b --python art/blender/fauna/bird.py

Vertex colours: RGB = plumage (white belly, grey back, dark wingtips); alpha = how far from the body
a vertex sits along the wing (0 at the shoulder, 1 at the tip), which the flock shader uses to flap.
Exports game/assets/models/fauna/bird.glb (1 unit = 1 m, about 0.6 m wingspan, nose toward -Z).
"""
import bpy
import bmesh
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "game/assets/models/fauna/bird.glb"

bpy.ops.wm.read_factory_settings(use_empty=True)
mesh = bpy.data.meshes.new("bird")
obj = bpy.data.objects.new("bird", mesh)
bpy.context.scene.collection.objects.link(obj)
bm = bmesh.new()
col = bm.loops.layers.color.new("Col")

BELLY = (0.92, 0.92, 0.9)
BACK = (0.45, 0.47, 0.5)
TIP = (0.12, 0.12, 0.14)


def face(pts, colors, flaps):
    vs = [bm.verts.new(p) for p in pts]
    f = bm.faces.new(vs)
    for loop, c, a in zip(f.loops, colors, flaps):
        loop[col] = (*c, a)
    return f


# Body: a slim double-pyramid (nose at -Z, tail at +Z).
nose = (0.0, 0.0, -0.17)
tail = (0.0, 0.0, 0.12)
ring = [(0.0, 0.035, -0.02), (0.035, 0.0, -0.02), (0.0, -0.03, -0.02), (-0.035, 0.0, -0.02)]
ring_c = [BACK, BACK, BELLY, BACK]
for i in range(4):
    a, b = ring[i], ring[(i + 1) % 4]
    face([nose, a, b], [BACK, ring_c[i], ring_c[(i + 1) % 4]], [0, 0, 0])
    face([tail, b, a], [BACK, ring_c[(i + 1) % 4], ring_c[i]], [0, 0, 0])
# Forked tail.
for s in (-1, 1):
    face([(0.0, 0.0, 0.08), (0.05 * s, 0.0, 0.24), (0.012 * s, 0.0, 0.16)], [BACK, TIP, BACK], [0, 0, 0])
# Wings: swept, two segments each (inner and outer) so the tips can lag the flap.
for s in (-1, 1):
    sh0 = (0.03 * s, 0.01, -0.06)
    sh1 = (0.03 * s, 0.01, 0.02)
    el0 = (0.17 * s, 0.015, -0.03)
    el1 = (0.16 * s, 0.015, 0.05)
    tip = (0.31 * s, 0.0, 0.07)
    pts = [sh0, el0, el1, sh1] if s > 0 else [sh0, sh1, el1, el0]
    cs = [BACK, BACK, BACK, BACK]
    fl = [0.0, 0.55, 0.55, 0.0] if s > 0 else [0.0, 0.0, 0.55, 0.55]
    face(pts, cs, fl)
    face([el0, tip, el1] if s > 0 else [el0, el1, tip], [BACK, TIP, BACK] if s > 0 else [BACK, BACK, TIP],
        [0.55, 1.0, 0.55] if s > 0 else [0.55, 0.55, 1.0])
bm.to_mesh(mesh)
bm.free()
mesh.update()
# Double-sided look comes from the material (cull disabled); flat shading reads best at this size.
for p in mesh.polygons:
    p.use_smooth = False
mat = bpy.data.materials.new("bird")
mat.use_nodes = True
mesh.materials.append(mat)
OUT.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(filepath=str(OUT), export_format="GLB", export_vertex_color="ACTIVE",
    export_materials="PLACEHOLDER", export_yup=True, export_apply=True)
print("wrote", OUT)
