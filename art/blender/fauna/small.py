"""The smallest life: butterfly wings and a fish's bending strip. Their looks come from generated textures
(game/assets/textures/fauna/, GPT image), their motion from shaders (game/shaders/fauna/).

    blender -b --python art/blender/fauna/small.py

  butterfly.glb   two hinged wings, 1 unit across, 0.72 long, nose toward Godot -Z. Vertex colour A = 1 away from the hinge.
  fish.glb        a strip 1 unit long, 0.5 wide (ten segments), nose toward Godot -Z. Vertex colour A = 0 at the nose, 1 at the tail.
UV spans one atlas cell, the nose at the top of the image; the shader picks the species' cell.
"""
from pathlib import Path

import bpy

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "game/assets/models/fauna"


def write(name, verts, faces, uvs, cols):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    uvl = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            uvl.data[li].uv = uvs[me.loops[li].vertex_index]
    ca = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(cols):
        ca.data[i].color = c
    me.color_attributes.active_color = ca
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    me.materials.append(mat)
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    bpy.ops.object.select_all(action="SELECT")
    OUT.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=str(OUT / f"{name}.glb"), export_format="GLB", export_vertex_color="ACTIVE",
        export_materials="PLACEHOLDER", export_yup=True, export_apply=True)
    print("wrote", name)


def butterfly():
    verts, faces, uvs, cols = [], [], [], []
    ys = (-0.5, 0.5)
    xs = (-0.5, 0.0, 0.5)
    for y in ys:
        for x in xs:
            verts.append((x, y, 0.0))
            uvs.append((x + 0.5, y + 0.5))
            cols.append((0.0, 0.0, 0.0, abs(x) * 2.0))
    faces = [(0, 1, 4, 3), (1, 2, 5, 4)]
    write("butterfly", verts, faces, uvs, cols)


def fish():
    verts, faces, uvs, cols = [], [], [], []
    n = 10
    for j in range(n + 1):
        t = j / n
        y = 0.5 - t
        for x in (-0.25, 0.25):
            verts.append((x, y, 0.0))
            uvs.append((x + 0.5, y + 0.5))
            cols.append((0.0, 0.0, 0.0, t))
    for j in range(n):
        a = j * 2
        faces.append((a, a + 2, a + 3, a + 1))
    write("fish", verts, faces, uvs, cols)


butterfly()
fish()
