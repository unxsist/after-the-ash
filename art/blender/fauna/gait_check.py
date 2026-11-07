"""Measures the deer's clips without a mesh (seconds): foot slide of the walk and the flee, how far a leg falls short of its target, clearance, frames.

    blender -b --factory-startup --python-exit-code 1 --python art/blender/fauna/gait_check.py -- [--out=build/fauna/gait.json]

A planted toe is held exactly unless its leg can't reach, so slide above a few millimetres means a bad gait or a bad joint. Fails (exit 1) over the gates.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import deer_rig as R  # noqa: E402

ARGS = dict(a[2:].split("=", 1) for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []) if "=" in a)
GATE_SLIDE_CM = 0.5

R.load_fit() if hasattr(R, "load_fit") else None
R.fit_graze()
W, H, table = R.bake_all()
out = {"frames": len(W), "bones": R.NB, "graze_bend": round(R.GRAZE["bend"], 3), "clips": table, "gaits": {n: R.gait_numbers(n) for n in R.GAITS}}
S = R.solve(R.base_pose())
d = float(abs(S.H - R.HEADS).max())
out["rest_error_m"] = round(d, 6)
out["graze_muzzle_z"] = round(float(R.muzzle(R.solve(R.pose_graze(0.0)))[2]), 3)
print(json.dumps(out, indent=1))
path = ARGS.get("out")
if path:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", newline="\n") as f:
        json.dump(out, f, indent=1)
worst = max(g["worst_slide_cm"] for g in out["gaits"].values())
print(f"gait_check: worst slide {worst} cm, rest error {d:.5f} m, {len(W)} frames, {R.NB} bones")
if worst > GATE_SLIDE_CM or d > 0.012:
    raise SystemExit("gait_check: over the gates")
