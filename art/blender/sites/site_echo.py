"""The echo: the fallen god as a face of light. Rendered additively in the game (shaders/sites/site_echo.gdshader):
the generated face (art/inbox/sacred_03_echo_face/, GPT image) is projected from the front onto a smooth 3D face, the
god's own, so it has real depth when the camera moves. No body: it dissolves into light below the chin.

blender -b --python art/blender/sites/site_echo.py [-- --voxel=0.13 --tris=9000]

site_echo.glb: origin at the eye line, Y up in Godot, the face looking toward +Z, 1 local unit = 12 m (the shader
maps local x and z to the image). Vertex colour R = how far up the figure (0 at the throat, 1 at the crown), G = hair.
site_echo_hair.glb: long ribbons of light flowing out from around the head (same origin and scale), two crossed
strips per strand. UV.y runs along the strand (0 at the root); vertex colour R = along, G = strand phase.

blender -b --python art/blender/sites/site_echo.py -- --hair-only   (just the ribbons)
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
import site_head as sh  # noqa: E402
from site_common import smax  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) for a in ARGV if a.startswith("--") and "=" in a)
VOXEL = float(ARGS.get("voxel", "0.13"))
TRIS = int(ARGS.get("tris", "9000"))
S = 12.0
BASE = -1.24  # local z where the throat ends


def echo_sdf_local(q):
    d = sh.base_head(q)
    d = smax(d, BASE - q[:, 2], 0.08)
    return smax(d, -0.05 - q[:, 1], 0.05)    # only the front of the head: the back is never lit


def sdf(p):
    return echo_sdf_local(p / S) * S


def main():
    sc.reset()
    lo = np.array([-1.0, -0.2, BASE - 0.1], np.float32) * S
    hi = np.array([1.0, 1.15, 1.15], np.float32) * S
    verts, quads = sc.sdf_to_mesh(sdf, lo, hi, VOXEL)
    # local (x, f, z) -> Blender (x, -f, z): mirrors, so flip the winding
    bverts = np.stack([verts[:, 0], -verts[:, 1], verts[:, 2]], 1)
    high = sc.mesh_object("high", bverts, quads[:, ::-1])
    q = verts / S
    height = np.clip((q[:, 2] - BASE) / (1.05 - BASE), 0, 1)
    hair = np.clip((sh.hair_edge(q[:, 2]) - q[:, 1]) / 0.1, 0, 1)
    sc.set_point_colors(high, "Color", np.stack([height, hair, np.zeros_like(height), np.ones_like(height)], 1))
    low = sc.decimate_copy(high, "mesh", TRIS)
    sc.triangulate(low)
    import bpy
    low.data.materials.append(bpy.data.materials.new("site_echo"))
    low.data.color_attributes.active_color = low.data.color_attributes["Color"]
    bpy.data.objects.remove(high)
    sc.export_glb(low, "site_echo")


def hair():
    """Strands rooted along the hairline and around the temples, flowing out, up and back as if under water."""
    import bpy
    sc.reset()
    rng = np.random.RandomState(9)
    verts, faces, uvs, cols = [], [], [], []
    segs = 24
    for k in range(64):
        side = -1.0 if k % 2 else 1.0
        ang = rng.uniform(0.0, 1.0)                       # 0 over the brow .. 1 down by the jaw
        root = np.array([side * (0.12 + 0.56 * math.sin(ang * math.pi * 0.55)), 0.30 - 0.5 * ang, 0.66 - 1.15 * ang], np.float32)
        length = rng.uniform(1.3, 3.1) * (1.0 - 0.25 * ang)
        out = np.array([side * (0.45 + 0.5 * ang), -0.6, 0.55 - 0.95 * ang], np.float32)
        out /= np.linalg.norm(out)
        phase = rng.uniform()
        width = rng.uniform(0.03, 0.12)
        curl = rng.uniform(0.35, 0.8)
        pts = []
        for i in range(segs + 1):
            t = i / segs
            p = root + out * length * t
            # long slow S curves that lift at the ends, like hair adrift
            p = p + np.array([side, 0.0, 0.0], np.float32) * math.sin(t * 4.5 + phase * 6.0) * curl * t
            p = p + np.array([0.0, 0.0, 1.0], np.float32) * (math.sin(t * 3.3 + phase * 4.0) * curl * t + 0.5 * t * t * length * 0.35)
            pts.append(p)
        pts = np.array(pts)
        for cross in range(2):
            base = len(verts)
            for i, p in enumerate(pts):
                t = i / segs
                tang = pts[min(i + 1, segs)] - pts[max(i - 1, 0)]
                tang /= np.linalg.norm(tang)
                side_v = np.cross(tang, out if cross == 0 else np.cross(tang, out))
                side_v /= max(np.linalg.norm(side_v), 1e-6)
                w = width * (0.35 + 0.65 * math.sin(math.pi * min(t * 1.3, 1.0))) * (1.0 + t)
                for sgn in (-1, 1):
                    q = (p + side_v * w * 0.5 * sgn) * S
                    verts.append((q[0], -q[1], q[2]))
                    uvs.append(((sgn + 1) * 0.5, t))
                    cols.append((t, phase, 0.0, 1.0))
            for i in range(segs):
                a = base + i * 2
                faces.append((a, a + 1, a + 3, a + 2))
    me = bpy.data.meshes.new("mesh")
    me.from_pydata(verts, [], faces)
    uvl = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            uvl.data[li].uv = uvs[me.loops[li].vertex_index]
    ca = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(cols):
        ca.data[i].color = c
    me.color_attributes.active_color = ca
    me.materials.append(bpy.data.materials.new("site_echo_hair"))
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, "site_echo_hair")


if __name__ == "__main__":
    if "--hair-only" not in sys.argv:
        main()
    hair()
