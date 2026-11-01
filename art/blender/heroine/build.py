"""Builds the heroine: skin, clothes, hair and staff, the rig, weights and animations; exports
game/assets/models/heroine/heroine.glb.

    uv run --with numpy --with scipy --with scikit-image python art/blender/heroine/sdf_body.py
    blender -b --python art/blender/heroine/build.py [-- --blend art/work/heroine/heroine.blend] [--no-anim]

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
    "head": 4200, "arm_r": 1250, "arm_l": 1250, "foot_r": 420, "foot_l": 420,
    "robe": 2300, "over": 2300, "sash": 520, "mantle": 2500, "hair": 1500,
}
GRID = {"robe": 0.0030, "over": 0.0030, "sash": 0.0020, "mantle": 0.0032}
RAW = {"robe": S.u_raw, "over": S.o_raw, "sash": S.s_raw, "mantle": S.m_raw}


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
    v, f = M.largest_components(v, f)
    v, f = M.decimate(v, f, TARGETS[name], name, symmetric=name in ("head", "hair", "robe", "over", "sash", "mantle"))
    pin = M.boundary_mask(v, f)
    v = M.smooth_verts(v, f, iters=1, factor=0.3, pin=pin)
    np.savez(cache, verts=v, faces=f)
    print(f"  {name}: {len(f)} tris ({time.time() - t0:.1f} s)")
    return v, f


def main():
    t0 = time.time()
    bpy.ops.wm.read_factory_settings(use_empty=True)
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
    print(f"heroine: {len(parts)} parts, ~{sum(sum(len(f) - 2 for f in p.faces) for p in parts)} tris")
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
