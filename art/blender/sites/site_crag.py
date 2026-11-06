"""The crag that holds the fallen god's head: bedded limestone, swallowing the nape and the back of the skull and running
down to the land on every side, so the head rests on the hill instead of hanging off it.

blender -b --python art/blender/sites/site_crag.py [-- --voxel=0.14 --tris=12000 --bake=1024]

Same origin as site_head.glb (SacredSite puts them in the same place), same outputs as every stone:
site_crag.glb, site_crag_n.png, site_crag_mask.png (R 0, G ambient occlusion, B cavity, A 0).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
import site_head as sh  # noqa: E402
from site_common import ellipsoid, smax, smin  # noqa: E402

ARGS = dict(a[2:].split("=", 1) for a in sys.argv[sys.argv.index("--") + 1:] if a.startswith("--") and "=" in a) \
    if "--" in sys.argv else {}
VOXEL = float(ARGS.get("voxel", "0.14"))
TRIS = int(ARGS.get("tris", "12000"))
BAKE = int(ARGS.get("bake", "1024"))
BOTTOM = -36.0

NZ = sc.Noise(77)


def hash1(i):
    return np.modf(np.sin(i * 12.9898 + 4.1) * 43758.5453)[0] % 1.0


def mass(p):
    w = np.stack([NZ.perlin(p * 0.05 + 3.0), NZ.perlin(p * 0.05 + 9.0), NZ.perlin(p * 0.05 + 17.0)], 1) * 6.0
    q = p + w
    d = ellipsoid(q, (0.0, 15.0, -13.0), (20.0, 22.0, 18.0))
    d = smin(d, ellipsoid(q, (8.0, 11.0, -26.0), (18.0, 20.0, 15.0)), 5.0)    # running down into the ravine
    d = smin(d, ellipsoid(q, (-10.0, 18.0, -22.0), (15.0, 16.0, 14.0)), 5.0)
    d = smin(d, ellipsoid(q, (0.0, 14.0, -40.0), (30.0, 30.0, 16.0)), 7.0)    # the roots of the hill
    return d


def crag(p):
    """Blender frame: x, y (-y is where the head's face looks), z up; metres from the head's origin."""
    d = mass(p)
    near = np.abs(d) < 4.5
    if near.any():
        d[near] = d[near] + rock_detail(p[near])
    return smax(d, BOTTOM - p[:, 2], 0.5)


def rock_detail(p):
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    # beds of uneven thickness, tilted the way the head rolled; each bed sits a little in or out of its neighbours,
    # and that fades in and out along it, so no ledge runs all the way around
    zw = z + 0.16 * x + 0.07 * y + 2.2 * NZ.perlin(p * 0.04 + 40.0)
    zw = zw + 1.3 * np.sin(zw * 0.31) + 0.7 * np.sin(zw * 0.83)
    idx = np.floor(zw / 2.7)
    fr = zw / 2.7 - idx
    offset = hash1(idx) - 0.5
    along = np.clip(NZ.perlin(np.stack([x * 0.07, y * 0.07, idx * 0.61], 1)) * 2.4 + 0.1, 0.0, 1.0)
    d = offset * 2.3 * along
    # the sharp undercut joint between two beds, broken in places
    d = d + np.clip((0.12 - fr) / 0.12, 0.0, 1.0) * 0.35 * along
    # vertical joints: tall blocks with narrow fissures
    wall = sh.worley_crazing(p * np.array([1.0, 1.0, 0.22], np.float32), 0.11)
    d = d + np.clip(1.0 - wall / 0.55, 0.0, 1.0) ** 2 * 1.1
    # weathering
    d = d + 0.55 * NZ.fbm(p * 0.26 + 2.0, 3) + 0.10 * NZ.fbm(p * 1.3 + 6.0, 3)
    return d


def masks(p):
    zeros = np.zeros(len(p), np.float32)
    return zeros, zeros


def main():
    sc.reset()
    lo = np.array([-40.0, -18.0, BOTTOM - 0.5], np.float32)
    hi = np.array([40.0, 52.0, 10.0], np.float32)
    sc.build_asset("site_crag", crag, masks, lo, hi, VOXEL, TRIS, BAKE, extrusion=0.35, ray=0.9,
                   ao_steps=(0.25, 0.6, 1.4, 3.2), ao_strength=1.3, uv_angle=66.0, smooth_iters=30,
                   keep_below=BOTTOM + 0.6)


if __name__ == "__main__":
    main()
