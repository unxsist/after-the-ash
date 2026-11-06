"""A small deer for healed land: an SDF sculpt decimated to about 1500 triangles, smooth shaded, furred by its shader.

    blender -b --python art/blender/fauna/deer.py [-- --voxel=0.012 --tris=1500]

Exports game/assets/models/fauna/deer.glb (1 unit = 1 m, about 1.0 m at the shoulder, nose toward Godot -Z, feet at Y = 0).
Vertex colour: R = leg weight (0 on the body, 1 at the hoof), G = neck and head weight (they bend down to graze),
B = which pair of legs (0 or 1: the two diagonals of a walk), A = ambient occlusion.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sites"))
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
from site_common import capsule, ellipsoid, smax, smin  # noqa: E402

ARGS = dict(a[2:].split("=", 1) for a in sys.argv[sys.argv.index("--") + 1:] if a.startswith("--") and "=" in a) \
    if "--" in sys.argv else {}
VOXEL = float(ARGS.get("voxel", "0.012"))
TRIS = int(ARGS.get("tris", "1500"))
OUT = os.path.join(sc.ROOT, "game", "assets", "models", "fauna")


def deer(p):
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    ax = np.abs(x)
    q = np.stack([ax, y, z], 1)
    # the barrel, a deep chest, a round rump
    d = capsule(p, (0.0, -0.38, 0.80), (0.0, 0.34, 0.80), 0.235, 0.255)
    d = smin(d, ellipsoid(p, (0.0, 0.42, 0.76), (0.195, 0.26, 0.29)), 0.1)
    d = smin(d, ellipsoid(p, (0.0, -0.50, 0.83), (0.225, 0.27, 0.27)), 0.1)
    # the belly tucks up behind the ribs
    d = smax(d, -ellipsoid(p, (0.0, -0.28, 0.44), (0.3, 0.3, 0.16)), 0.08)
    # the neck, and a slender head with a long muzzle
    d = smin(d, capsule(p, (0.0, 0.46, 0.90), (0.0, 0.76, 1.33), 0.165, 0.082), 0.08)
    d = smin(d, ellipsoid(p, (0.0, 0.875, 1.41), (0.082, 0.135, 0.092)), 0.04)
    d = smin(d, capsule(p, (0.0, 0.95, 1.385), (0.0, 1.09, 1.33), 0.058, 0.036), 0.03)
    d = smin(d, ellipsoid(q, (0.016, 1.122, 1.325), (0.018, 0.018, 0.016)), 0.01)     # the nose
    # big soft ears
    ear = capsule(q, (0.05, 0.80, 1.46), (0.098, 0.785, 1.535), 0.016, 0.037)
    ear = smin(ear, capsule(q, (0.098, 0.785, 1.535), (0.132, 0.775, 1.605), 0.037, 0.006), 0.01)
    ear = smax(ear, np.abs(y - 0.782) - 0.018, 0.006)       # a flat leaf, not a club
    d = smin(d, ear, 0.012)
    # front legs: shoulder, knee, fetlock, hoof
    d = smin(d, capsule(q, (0.115, 0.44, 0.72), (0.112, 0.47, 0.42), 0.075, 0.036), 0.05)
    d = smin(d, capsule(q, (0.112, 0.47, 0.42), (0.11, 0.455, 0.09), 0.033, 0.021), 0.012)
    d = smin(d, ellipsoid(q, (0.11, 0.47, 0.035), (0.03, 0.043, 0.038)), 0.012)
    # hind legs: haunch, hock, cannon, hoof
    d = smin(d, capsule(q, (0.125, -0.52, 0.78), (0.128, -0.67, 0.48), 0.105, 0.042), 0.05)
    d = smin(d, capsule(q, (0.128, -0.67, 0.48), (0.118, -0.60, 0.09), 0.033, 0.021), 0.012)
    d = smin(d, ellipsoid(q, (0.118, -0.59, 0.035), (0.03, 0.043, 0.038)), 0.012)
    # a little tail
    d = smin(d, ellipsoid(p, (0.0, -0.765, 0.93), (0.033, 0.05, 0.085)), 0.025)
    return smax(d, -z, 0.005)


def main():
    sc.reset()
    lo = np.array([-0.32, -0.95, -0.03], np.float32)
    hi = np.array([0.32, 1.22, 1.72], np.float32)
    verts, quads = sc.sdf_to_mesh(deer, lo, hi, VOXEL)
    high = sc.mesh_object("high", verts, quads)
    low = sc.decimate_copy(high, "mesh", TRIS)
    bpy.data.objects.remove(high)
    sc.triangulate(low)
    v = sc.vert_array(low)
    n = sc.vert_normals(low)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    leg = np.clip((0.58 - z) / 0.55, 0.0, 1.0) * ((np.abs(x) > 0.02) | (z < 0.4))
    leg = leg * ((y > 0.25) | (y < -0.35))
    head = np.clip((z - 0.86) / 0.3, 0.0, 1.0) * np.clip((y - 0.48) / 0.18, 0.0, 1.0)
    pair = ((x > 0) == (y > 0)).astype(np.float32)
    ao = sc.sdf_ao(deer, v, n, steps=(0.02, 0.05, 0.12, 0.25), strength=1.2)
    ao *= np.clip(0.55 + z / 0.5, 0.0, 1.0)
    sc.set_point_colors(low, "Color", np.stack([leg, head, pair, ao], 1))
    low.data.color_attributes.active_color = low.data.color_attributes["Color"]
    low.data.materials.append(bpy.data.materials.new("deer"))
    low.data.polygons.foreach_set("use_smooth", [True] * len(low.data.polygons))
    sc.select_only(low)
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "deer.glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
        export_normals=True, export_tangents=False, export_vertex_color="ACTIVE", export_materials="PLACEHOLDER")
    print(f"wrote {path}: {sc.tri_count(low)} tris")


if __name__ == "__main__":
    main()
