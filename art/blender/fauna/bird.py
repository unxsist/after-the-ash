"""A bird for distant flocks: a gently shaped grid that flaps, cut to a feathered silhouette by its texture
(game/assets/textures/fauna/birds_top.png, GPT image, four species seen from above). 54 triangles.

    blender -b --python art/blender/fauna/bird.py

Vertex colour A = how far out along the wing (0 at the body, 1 at the tip), which the flock shader flaps.
UV spans one atlas cell, the bird's nose at the top of the image; the shader picks the species' cell.
Exports game/assets/models/fauna/bird.glb (1 unit = 1 m wingspan, nose toward Godot -Z).
"""
import math
from pathlib import Path

import bpy

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "game/assets/models/fauna/bird.glb"

bpy.ops.wm.read_factory_settings(use_empty=True)
XS = [-0.5, -0.37, -0.24, -0.11, -0.035, 0.035, 0.11, 0.24, 0.37, 0.5]
YS = [-0.5, -0.12, 0.2, 0.5]
verts, faces, uvs, cols = [], [], [], []
for j, y in enumerate(YS):
    for i, x in enumerate(XS):
        # a keel of a body along the middle; wings bowed a little
        body = 0.028 * math.exp(-((x / 0.05) ** 2)) * (1.0 if y < 0.42 else 0.4)
        dihedral = -0.05 * (abs(x) ** 2) * 2.0
        verts.append((x, y, body + dihedral))
        uvs.append((x + 0.5, y + 0.5))
        w = min(1.0, abs(x) * 2.0)
        cols.append((0.0, 0.0, 0.0, w))
nx = len(XS)
for j in range(len(YS) - 1):
    for i in range(nx - 1):
        a = j * nx + i
        faces.append((a, a + 1, a + nx + 1, a + nx))
me = bpy.data.meshes.new("bird")
me.from_pydata(verts, [], faces)
uvl = me.uv_layers.new(name="UVMap")
for poly in me.polygons:
    for li in poly.loop_indices:
        uvl.data[li].uv = uvs[me.loops[li].vertex_index]
ca = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
for i, c in enumerate(cols):
    ca.data[i].color = c
me.color_attributes.active_color = ca
mat = bpy.data.materials.new("bird")
mat.use_nodes = True
me.materials.append(mat)
obj = bpy.data.objects.new("bird", me)
bpy.context.scene.collection.objects.link(obj)
bpy.ops.object.select_all(action="SELECT")
OUT.parent.mkdir(parents=True, exist_ok=True)
bpy.ops.export_scene.gltf(filepath=str(OUT), export_format="GLB", export_vertex_color="ACTIVE",
    export_materials="PLACEHOLDER", export_yup=True, export_apply=True)
print("wrote", OUT)
