"""Signed distance fields in numpy, meshed with OpenVDB (bundled with Blender): the road to rocks, standing stones and the head.

The primitives and the mesher are `site_common`'s (art/blender/sites/site_common.py), re-exported here so stone and everything
else share one implementation; this module adds what was missing: more primitives, the operators by name, Voronoi noise, voxel
remesh, decimate (collapse and planar), and the chiseled-stone recipe.

A field is a function fn(P) -> distances in metres, P an (N, 3) float32 array (negative inside). Compose with union/subtract.

Blobby or chiseled is the decision that matters: blobs come from displacing a sphere with low-frequency noise; chiseled forms
come from planar cuts FIRST (planar_breakup), with only small-amplitude noise afterwards.
"""
import math
import os
import random
import sys

import bpy
import numpy as np

from . import compat

_SITES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "sites")
if _SITES not in sys.path:
    sys.path.insert(0, _SITES)

from site_common import (Noise, box, capsule, ellipsoid, length, mesh_object, polyline2, rot_matrix,  # noqa: E402,F401
                         sdf_ao, sdf_to_mesh, smax, smin, sphere)


# ---------------------------------------------------------------- more primitives

def cylinder(p, a, b, r):
    """Capped cylinder from point a to point b."""
    a = np.asarray(a, np.float32)
    ba = np.asarray(b, np.float32) - a
    bb = float(ba @ ba)
    pa = p - a
    t = pa @ ba / bb
    radial = length(pa - t[:, None] * ba) - r
    axial = (np.abs(t - 0.5) - 0.5) * math.sqrt(bb)
    return np.minimum(np.maximum(radial, axial), 0.0) + np.sqrt(np.maximum(radial, 0.0) ** 2 + np.maximum(axial, 0.0) ** 2)


def rounded_cone(p, a, b, ra, rb):
    """A cone between two spheres of radius ra at a and rb at b (site_common's capsule with a taper)."""
    return capsule(p, a, b, ra, rb)


def torus(p, c, major, minor, axis=(0, 0, 1)):
    """A torus around `axis`."""
    ax = np.asarray(axis, np.float32)
    ax = ax / np.linalg.norm(ax)
    q = p - np.asarray(c, np.float32)
    h = q @ ax
    rad = length(q - h[:, None] * ax)
    return np.sqrt((rad - major) ** 2 + h * h) - minor


def plane(p, point, normal):
    """Half space: negative on the side the normal points away from."""
    n = np.asarray(normal, np.float32)
    n = n / np.linalg.norm(n)
    return (p - np.asarray(point, np.float32)) @ n


def union(*fields, k=0.0):
    """Union of distance arrays, smooth when k > 0 (k is about 5-15% of the size for organic blends)."""
    d = fields[0]
    for f in fields[1:]:
        d = smin(d, f, k) if k > 0 else np.minimum(d, f)
    return d


def subtract(a, b, k=0.0):
    """a minus b; sharp by default (eye sockets, cuts), smooth with k > 0."""
    return smax(a, -b, k) if k > 0 else np.maximum(a, -b)


def intersect(a, b, k=0.0):
    """Where both fields are inside; smooth with k > 0."""
    return smax(a, b, k) if k > 0 else np.maximum(a, b)


def planes_cut(d, P, planes, k=0.0):
    """Cuts a field with half spaces [(point, normal)]: the SDF version of shapes.planar_slice: everything on the normal's side
    is removed. Planar breakup in the field itself, before meshing."""
    for co, no in planes:
        d = intersect(d, plane(P, co, no), k)
    return d


# ---------------------------------------------------------------- voronoi (for facets and cracks)

def voronoi(P, seed=0):
    """3D Voronoi over (N, 3) float32 points (one cell per unit): returns (F1, F2, cell random 0..1). F2 - F1 near 0 at the
    cell borders: use it for crack lines. The per-cell random gives fractured facets."""
    P = np.asarray(P, np.float32)
    base = np.floor(P).astype(np.int64)
    best1 = np.full(len(P), 1e9, np.float32)
    best2 = np.full(len(P), 1e9, np.float32)
    cell = np.zeros(len(P), np.float32)
    s = int(seed) * 1013 + 7

    def h(ix, iy, iz, k):
        v = (ix * 73856093 ^ iy * 19349663 ^ iz * 83492791 ^ (s + k * 2654435761)) & 0x7FFFFFFF
        v = (v * 1103515245 + 12345) & 0x7FFFFFFF
        v = (v * 1103515245 + 12345) & 0x7FFFFFFF
        return (v / 0x7FFFFFFF).astype(np.float32)

    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                ix, iy, iz = base[:, 0] + dx, base[:, 1] + dy, base[:, 2] + dz
                fx = ix + h(ix, iy, iz, 1)
                fy = iy + h(ix, iy, iz, 2)
                fz = iz + h(ix, iy, iz, 3)
                d = np.sqrt((P[:, 0] - fx) ** 2 + (P[:, 1] - fy) ** 2 + (P[:, 2] - fz) ** 2)
                closer = d < best1
                best2 = np.where(closer, best1, np.minimum(best2, d))
                cell = np.where(closer, h(ix, iy, iz, 4), cell)
                best1 = np.where(closer, d, best1)
    return best1, best2, cell


# ---------------------------------------------------------------- meshing

def mesh(fn, lo, hi, voxel, name="sdf", mat=None, part=None):
    """Meshes a field over the box lo..hi at voxel metres (about 1/150-1/300 of the object's size) into a mesh object. Quads, one
    voxel across: treat it as the high poly. Mind the grid size: print-outs tell you the voxel count; over 100 M, go coarser."""
    verts, quads = sdf_to_mesh(fn, lo, hi, voxel)
    ob = mesh_object(name, verts, quads)
    ob["part"] = part or name
    ob.data.shade_smooth()
    if mat:
        from .shapes import set_material
        set_material(ob, mat)
    return ob


def voxel_remesh(ob, voxel=0.02, smooth=True):
    """Voxel remesh of a closed mesh (unifies overlapping parts into one skin). Applies immediately."""
    m = ob.modifiers.new("remesh", "REMESH")
    m.mode = "VOXEL"
    m.voxel_size = voxel
    m.use_smooth_shade = smooth
    compat.apply_modifier(ob, m.name)
    return ob


def decimate(ob, tris=None, ratio=None, triangulate=True):
    """Collapse decimation to a triangle target (or a ratio), repeated so the target really holds. Applies. Keeps UVs if present."""
    from .shapes import tri_count
    if ratio is None:
        ratio = min(1.0, tris / max(tri_count(ob), 1))
    m = ob.modifiers.new("dec", "DECIMATE")
    m.decimate_type = "COLLAPSE"
    m.ratio = ratio
    m.use_collapse_triangulate = triangulate
    compat.apply_modifier(ob, m.name)
    if tris is not None:
        for _ in range(3):
            t = tri_count(ob)
            if t <= tris:
                break
            m = ob.modifiers.new("dec", "DECIMATE")
            m.ratio = tris / t * 0.995
            compat.apply_modifier(ob, m.name)
    return ob


def decimate_planar(ob, angle=25.0, boundaries=True):
    """Planar decimation: dissolves faces within `angle` degrees into flat n-gons. Applied after a collapse pass, the leftover random
    triangles merge into nice geometric shapes (Greg Zaal's stack)."""
    m = ob.modifiers.new("planar", "DECIMATE")
    m.decimate_type = "DISSOLVE"
    m.angle_limit = math.radians(angle)
    m.use_dissolve_boundaries = boundaries
    compat.apply_modifier(ob, m.name)
    return ob


def planar_breakup(ob, collapse=0.08, planar=25.0, seed=0, jitter=0.0):
    """The chiseled-stone recipe on a dense mesh (Zaal): decimate-collapse hard "to kill the topology", planar-decimate so the
    remaining triangles merge into big flat facets, optionally jitter. Use the result (or a bake target) as the low poly, or
    as a guide. collapse = fraction of triangles kept; planar = degrees."""
    decimate(ob, ratio=collapse)
    decimate_planar(ob, planar)
    if jitter:
        from .shapes import jitter_verts
        jitter_verts(ob, jitter, seed)
    return ob


def low_from_high(high, tris, name="low"):
    """A decimated copy of a high poly as the game mesh (the high stays for baking)."""
    from .shapes import duplicate
    low = duplicate(high, name)
    decimate(low, tris)
    low.data.shade_smooth()
    return low


def scoops(P, count, size, seed=0, region=None, depth=0.01):
    """Chisel marks for a field: returns an offset array to ADD to a distance array, from `count` oriented ellipsoid scoops of radius
    `size` scattered over the box region (lo, hi). Positive offset = material removed."""
    rng = random.Random(seed)
    lo, hi = region
    out = np.zeros(len(P), np.float32)
    for _ in range(count):
        c = np.array([rng.uniform(lo[i], hi[i]) for i in range(3)], np.float32)
        ax = rot_matrix(tuple(np.random.RandomState(rng.randrange(1 << 30)).normal(size=3) / 1.8), rng.uniform(0, 180))
        q = (P - c) @ ax
        r = np.array([size * rng.uniform(1.0, 2.2), size * rng.uniform(0.5, 1.0), size * rng.uniform(0.4, 0.8)], np.float32)
        k = (q / r)
        d = np.einsum("ij,ij->i", k, k)
        out += depth * np.clip(1.0 - d, 0.0, 1.0) ** 2
    return out
