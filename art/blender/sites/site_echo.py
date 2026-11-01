"""The echo: the fallen god as an apparition of light, an upright bust with the stone head's face,
long hair flowing back, shoulders and two the chest dissolving into light. Rendered additively in the game
(shaders/sites/site_echo.gdshader), so it needs clean geometry only, no bake.

blender -b --python art/blender/sites/site_echo.py [-- --voxel=0.12 --tris=22000]

site_echo.glb: origin at the base of the chest, Y up in Godot, the face looking toward +Z. Vertex
colour R = how far up the figure (0 at the dissolving base, 1 at the crown), G = hair.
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


if __name__ == "__main__":
    main()
