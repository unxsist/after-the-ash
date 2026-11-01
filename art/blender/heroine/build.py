"""Builds the heroine: skin, clothes, hair and staff, the rig, weights and animations; exports
game/assets/models/heroine/heroine.glb.

    uv run --with numpy --with scipy --with scikit-image python art/blender/heroine/sdf_body.py
    blender -b --python art/blender/heroine/build.py [-- --blend art/work/heroine/heroine.blend] [--no-anim]
    blender -b --python art/blender/heroine/build.py -- --proc-only mantle   (decimate one part, low memory)

The SDF parts (art/work/heroine/*.npz) come from sdf_body.py; everything else is built here.
"""
import os
import sys
import time

import bpy
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import hero_dims as D  # noqa: E402
import hero_mesh as M  # noqa: E402
import sdf_body as S  # noqa: E402
import hero_geo as G  # noqa: E402
import hero_rig as R  # noqa: E402

ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
WORK = os.path.join(ROOT, "art", "work", "heroine")
OUT = os.path.join(ROOT, "game", "assets", "models", "heroine", "heroine.glb")

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def opt(name, default=None):
    if "--" + name in argv:
        i = argv.index("--" + name)
        return argv[i + 1] if i + 1 < len(argv) and not argv[i + 1].startswith("--") else True
    return default


# Triangle budgets of the SDF parts after decimation (the whole figure stays near 25k).
TARGETS = {
    "head": 4400, "arm_r": 960, "arm_l": 960, "foot_r": 360, "foot_l": 360,
    "robe": 1400, "over": 1900, "sash": 600, "mantle": 3800, "hair": 900,
}
GRID = {"robe": 0.0030, "over": 0.0030, "sash": 0.0020, "mantle": 0.0032}
RAW = {"robe": S.u_raw, "over": S.o_raw, "sash": S.s_raw, "mantle": S.m_raw}


def covered(v):
    under_robe = (S.u_raw(v) < -0.003) & (S.clip_u(v) < -0.014)
    under_hair = S.sd_hair(v) < -0.0032
    return under_robe | under_hair


def robe_covered(v):
    return S.clip_o(v) < -0.02


def over_covered(v):
    return (v[:, 2] > 1.16) & (S.clip_m(v) < -0.025)


COVERED = {"head": covered, "robe": robe_covered, "over": over_covered}


def orient_outward(v, f, field, name):
    """Heavy decimation of a thin cloth sheet can flip a few triangles in tight curves (the collar on
    the shoulders); a flipped cloth triangle renders as its dark lining. Turn every face to agree with
    the field's outward gradient at its centre."""
    c = v[f].mean(1)
    n = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    g = np.zeros_like(c)
    for k in range(3):
        d = np.zeros(3)
        d[k] = 0.0015
        g[:, k] = field(c + d) - field(c - d)
    flip = np.einsum("ij,ij->i", n, g) < 0
    if flip.any():
        print(f"  {name}: {flip.sum()} faces turned outward")
        f = f.copy()
        f[flip] = f[flip][:, ::-1]
    return f


def processed(name):
    """Loads an SDF part, strips clip walls (garments), drops crumbs, decimates and smooths it.
    Cached in art/work/heroine/proc_<name>.npz."""
    src = os.path.join(WORK, name + ".npz")
    cache = os.path.join(WORK, f"proc_{name}.npz")
    if os.path.exists(cache) and os.path.getmtime(cache) > os.path.getmtime(src) and not opt("reproc"):
        d = np.load(cache)
        return d["verts"], d["faces"]
    t0 = time.time()
    v, f = M.load_npz(src)
    if name in RAW:
        raw = np.concatenate([RAW[name](v[i:i + 200000]) for i in range(0, len(v), 200000)])
        v, f = M.keep_faces(v, f, raw > -GRID[name] * 0.4)
    if name in COVERED:
        # Surfaces that are never seen (skin under the robe and the hair, the robe under the over-robe,
        # the over-robe under the mantle's shoulders) go: the triangles go where they show, and two
        # layers a few mm apart can't poke through each other after decimation.
        hidden = np.concatenate([COVERED[name](v[i:i + 200000]) for i in range(0, len(v), 200000)])
        v, f = M.keep_faces(v, f, ~hidden)
    v, f = M.largest_components(v, f)
    v, f = M.decimate(v, f, TARGETS[name], name, symmetric=name in ("head", "hair", "robe", "over", "mantle"))
    if name in RAW:
        f = orient_outward(v, f, RAW[name], name)
    pin = M.boundary_mask(v, f)
    v = M.smooth_verts(v, f, iters=1, factor=0.3, pin=pin)
    np.savez(cache, verts=v, faces=f)
    print(f"  {name}: {len(f)} tris ({time.time() - t0:.1f} s)")
    return v, f


def main():
    t0 = time.time()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if opt("proc-only"):
        # Decimate the named SDF parts into their caches and stop (one part per process keeps the
        # memory low: the raw marching-cubes meshes are the heavy part of the build).
        for name in str(opt("proc-only")).split(","):
            processed(name)
        return
    parts = []
    sdf = {n: processed(n) for n in TARGETS}
    parts += G.skin_parts(sdf)
    parts += G.garment_parts(sdf)
    parts += G.hair_parts(sdf)
    parts += G.staff_parts()
    parts += G.accessory_parts()
    rig = R.build_armature()
    R.weight_parts(parts)
    objs = [M.to_object(p) for p in parts]
    tris = sum(len(o.data.polygons) for o in objs)
    counts = sorted(((sum(len(f) - 2 for f in p.faces), p.name) for p in parts), reverse=True)
    print(f"heroine: {len(parts)} parts, ~{sum(c for c, _ in counts)} tris; largest:",
          ", ".join(f"{n} {c}" for c, n in counts[:16]))
    body = R.join_and_bind(objs, rig)
    if not opt("no-anim"):
        R.animate(rig)
    G.preview_materials()
    blend = opt("blend")
    if blend:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ROOT, blend))
    if not opt("no-export"):
        R.export(OUT, rig, body)
    print(f"done in {time.time() - t0:.1f} s")


main()
