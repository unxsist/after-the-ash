"""The echo: the fallen god as an apparition of light, an upright bust with the stone head's face,
long hair flowing back, shoulders and two the chest dissolving into light. Rendered additively in the game
(shaders/sites/site_echo.gdshader), so it needs clean geometry only, no bake.

blender -b --python art/blender/sites/site_echo.py [-- --voxel=0.12 --tris=22000]

site_echo.glb: origin at the base of the chest, Y up in Godot, the face looking toward +Z. Vertex
colour R = how far up the figure (0 at the dissolving base, 1 at the crown), G = hair.
site_echo_hair.glb: long ribbons of light flowing back from the head (same origin and scale), two
crossed strips per strand. UV.y runs along the strand (0 at the root); vertex colour R = along,
G = strand phase.

blender -b --python art/blender/sites/site_echo.py -- --hair-only   (just the ribbons)
"""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
import site_head as sh  # noqa: E402
from site_common import capsule, ellipsoid, smax, smin  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) for a in ARGV if a.startswith("--") and "=" in a)
VOXEL = float(ARGS.get("voxel", "0.14"))
TRIS = int(ARGS.get("tris", "22000"))
S = 12.0
BASE = -2.75  # local z of the dissolving base


def hand(q, side):
    """An open hand, palm up, fingers spread a little, raised at the side (local units)."""
    x = q[:, 0] * side
    p = np.stack([x, q[:, 1], q[:, 2]], 1)
    c = np.array([1.95, 0.80, -1.62], np.float32)
    d = ellipsoid(p, c, (0.20, 0.24, 0.06))                         # palm
    tips = [(0.10, 0.36, 0.10), (0.03, 0.42, 0.11), (-0.05, 0.40, 0.10), (-0.12, 0.33, 0.09)]
    for i, (dx, dy, dz) in enumerate(tips):
        a = c + np.array([dx * 0.8, 0.18, 0.02], np.float32)
        b = c + np.array([dx * 1.2, dy + 0.2, dz], np.float32)
        d = smin(d, capsule(p, a, b, 0.045, 0.035), 0.04)
    d = smin(d, capsule(p, c + np.array([0.17, 0.0, 0.0], np.float32), c + np.array([0.33, 0.24, 0.10], np.float32),
                        0.05, 0.04), 0.04)                          # thumb
    return d


def echo_sdf_local(q):
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    qa = np.stack([ax, f, z], 1)
    d = sh.base_head(q)
    # the circlet, smooth (no carving)
    phi, rho, dz = sh.band_coords(q)
    d = smin(d, np.maximum(d - 0.03, np.abs(dz) - sh.BAND_HALF), 0.01)
    # neck, shoulders, chest
    body = capsule(q, (0, -0.08, -0.7), (0, -0.04, -1.45), 0.34)
    body = smin(body, ellipsoid(q, (0, -0.12, -1.85), (1.0, 0.5, 0.5)), 0.3)
    body = smin(body, ellipsoid(qa, (0.86, -0.12, -1.78), (0.3, 0.34, 0.36)), 0.2)
    body = smin(body, ellipsoid(q, (0, 0.05, -2.3), (0.85, 0.5, 0.6)), 0.3)
    d = smin(d, body, 0.12)
    # long hair flowing back and down over the shoulders
    hair = ellipsoid(q, (0, -0.55, -0.35), (0.66, 0.5, 1.05))
    hair = smin(hair, ellipsoid(qa, (0.62, -0.62, -1.3), (0.42, 0.45, 0.9)), 0.25)
    hair = smin(hair, ellipsoid(q, (0, -0.95, -1.5), (0.7, 0.4, 1.0)), 0.25)
    d = smin(d, hair, 0.12)
    d = smax(d, -(z - BASE), 0.2)
    return d


def sdf(p):
    return echo_sdf_local(p / S) * S


def main():
    sc.reset()
    lo = np.array([-1.75, -2.05, BASE - 0.1], np.float32) * S
    hi = np.array([1.75, 1.3, 1.45], np.float32) * S
    verts, quads = sc.sdf_to_mesh(sdf, lo, hi, VOXEL)
    # local (x, f, z) -> Blender (x, -f, z): mirrors, so flip the winding
    bverts = np.stack([verts[:, 0], -verts[:, 1], verts[:, 2] - BASE * S], 1)
    high = sc.mesh_object("high", bverts, quads[:, ::-1])
    q = verts / S
    height = np.clip((q[:, 2] - BASE) / (1.1 - BASE), 0, 1)
    hair = np.clip(1.0 - (q[:, 1] + 0.35) / 0.3, 0, 1) * (q[:, 2] < 0.6)
    hands = np.zeros_like(height)
    sc.set_point_colors(high, "Color", np.stack([height, hair, hands, np.ones_like(height)], 1))
    low = sc.decimate_copy(high, "mesh", TRIS)
    sc.triangulate(low)
    import bpy
    low.data.materials.append(bpy.data.materials.new("site_echo"))
    low.data.color_attributes.active_color = low.data.color_attributes["Color"]
    bpy.data.objects.remove(high)
    sc.export_glb(low, "site_echo")


def hair():
    """Strands rooted around the back of the head, flowing back, down and out in slow S curves."""
    import bpy
    import math
    sc.reset()
    rng = np.random.RandomState(9)
    verts, faces, uvs, cols = [], [], [], []
    for k in range(34):
        phi = rng.uniform(-2.3, 2.3)                      # around the head, 0 = the face
        if abs(phi) < 0.9:
            phi = math.copysign(0.9 + rng.uniform(0, 0.4), phi)
        el = rng.uniform(0.15, 0.85)
        root = np.array([math.sin(phi) * 0.62 * math.cos(el), -0.12 + math.cos(phi) * 0.75 * math.cos(el),
                         0.2 + 0.8 * math.sin(el)], np.float32)
        length = rng.uniform(1.8, 3.4)
        out = np.array([math.sin(phi), math.cos(phi), 0.0], np.float32)
        back = np.array([0.0, -1.0, 0.0], np.float32)
        phase = rng.uniform()
        width = rng.uniform(0.07, 0.2)
        pts = []
        for i in range(25):
            t = i / 24
            p = root + (back * 0.55 + out * 0.35) * length * t + np.array([0, 0, -1.6], np.float32) * t * t * length * 0.45
            p = p + out * math.sin(t * 5.0 + phase * 6.0) * 0.18 * t + np.array([0, 0, 1], np.float32) * math.sin(t * 3.0 + phase * 4.0) * 0.12 * t
            pts.append(p)
        pts = np.array(pts)
        for cross in range(2):
            base = len(verts)
            for i, p in enumerate(pts):
                t = i / 24
                tang = pts[min(i + 1, 24)] - pts[max(i - 1, 0)]
                tang /= np.linalg.norm(tang)
                side = np.cross(tang, out if cross == 0 else np.cross(tang, out))
                side /= max(np.linalg.norm(side), 1e-6)
                w = width * (0.35 + 0.65 * math.sin(math.pi * min(t * 1.3, 1.0))) * (1.0 + t)
                for sgn in (-1, 1):
                    q = (p + side * w * 0.5 * sgn) * S
                    verts.append((q[0], -q[1], q[2] - BASE * S))
                    uvs.append(((sgn + 1) * 0.5, t))
                    cols.append((t, phase, 0.0, 1.0))
            for i in range(24):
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
