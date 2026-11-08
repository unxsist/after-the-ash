"""The dais on the ring's recipe (stone rollout): site_dais.py's field and glyph masks, rocks_premium_build.build_stone's bakes, so it gets the ring's second mask: ledges, ochre stain, edge wear, and in alpha a tone per slab.

    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\sites\\site_dais_premium.py -- [--ship] [--voxel=0.022] [--bake=2048]

Outputs in game/assets/models/sites: site_dais.glb, site_dais_n.png, site_dais_mask.png (R crack glow, G AO, B cavity, A glyphs), site_dais_mask2.png (R ledges, G ochre, B edge wear, A slab tone).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in ARGV)

import numpy as np  # noqa: E402

import lib  # noqa: E402
from lib import export, img, shapes  # noqa: E402

import rocks_chisel as rc  # noqa: E402
import rocks_premium_build as rb  # noqa: E402
import site_dais as sd  # noqa: E402

OUT = os.path.join(lib.ROOT, "build/stone/sites/site_dais")


def tone(P):
    # each flagstone a little different: the same cells the joints follow
    ring, seg, joint, r = sd.slab_cells(P[:, 0], P[:, 1])
    return np.clip(0.18 + 0.72 * sd.hash2(seg * 2.1 + 0.3, ring + 5.2), 0.0, 1.0).astype(np.float32)


def main():
    lib.reset()
    lo = (-sd.R_STEP - 0.4, -sd.R_STEP - 0.4, sd.BOTTOM - 0.1)
    hi = (sd.R_STEP + 0.4, sd.R_STEP + 0.4, sd.TOP + 0.25)
    voxel = float(ARGS.get("voxel", "0.022"))
    bake_size = int(ARGS.get("bake", "2048"))
    low, high, maps = rb.build_stone("site_dais", sd.sdf, tone, lo, hi, voxel, 8000, 0.05, 0.16, bake_size, OUT, keep_below=sd.BOTTOM + 0.2, seed=3, extra_masks=sd.masks, uv_angle=70.0, decay_m=1.6, keep_min=400)
    curv = rb.curv_mix(maps)
    cavity = 1.0 - rc.smoothstep(0.26, 0.47, curv)
    wear = rc.smoothstep(0.56, 0.76, curv)
    img.save(os.path.join(OUT, "site_dais_n.png"), maps["normal"][..., :3])
    img.save(os.path.join(OUT, "site_dais_mask.png"), np.stack([maps["crack"], 0.35 + 0.65 * np.clip(maps["ao"], 0, 1), cavity, maps["glyph"]], -1))   # (a floor: the missing slab at the rim baked black and read as a hole in the mesh)
    img.save(os.path.join(OUT, "site_dais_mask2.png"), np.stack([maps["ledge"] * 0.0, np.clip(maps["stain"], 0, 1), wear, maps["tone"]], -1))
    glb = os.path.join(OUT, "site_dais.glb")
    export.export_glb(low, glb, vertex_color="NONE", images="NONE")
    if "ship" in ARGS:
        import shutil
        models = os.path.join(lib.MODELS, "sites")
        shutil.copy(glb, os.path.join(models, "site_dais.glb"))
        for tail in ("_n.png", "_mask.png", "_mask2.png"):
            shutil.copy(os.path.join(OUT, "site_dais" + tail), os.path.join(models, "site_dais" + tail))
        if not os.path.exists(os.path.join(models, "site_dais_mask2.png.import")):
            export.texture_import_settings(os.path.join(models, "site_dais_mask2.png"), normal=False)
        print("shipped to", models)
    print(f"site_dais: {shapes.tri_count(low)} tris, uv {maps['uv']}")


if __name__ == "__main__":
    main()
