"""Checks the walk and run clips numerically (no mesh, a few seconds): how far each planted foot slides on
the ground (the body moves at the clip's speed), how much the leg IK falls short of its target, and the
swing clearance.

    blender -b --python art/blender/heroine/gait_check.py [-- --old]

Since 2026-11-07 it checks the Meshy Liora's fitted skeleton (meshy_liora.rig_only); --old builds the SDF heroine's.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bpy  # noqa: E402
import hero_rig as R  # noqa: E402

bpy.ops.wm.read_factory_settings(use_empty=True)
if "--old" in sys.argv:
    R.build_armature()
else:
    import meshy_liora
    meshy_liora.rig_only()
for name, fn, v in (("walk", R.pose_walk, R.WALK_SPEED), ("run", R.pose_run, R.RUN_SPEED)):
    T = R.CLIPS[name]
    n = int(round(T * R.FPS))
    sub = 4
    gait = R.WALK_GAIT if name == "walk" else R.RUN_GAIT
    rows = []
    planted_kind = {}
    for i in range(n * sub):
        t = i / (R.FPS * sub)
        ph = (t / T) % 1.0
        feet = R._gait_feet(ph, T, v, gait)
        pose = fn(t)
        R.fk(pose)
        for s, P in ((1, "Right"), (-1, "Left")):
            want, _, planted = feet[s]
            got = pose.pos[P + "Foot"]
            toe = pose.pos[P + "Toes"]
            # The contact point: the heel while the toes are up, the ball once the heel lifts.
            Rw = pose.world[P + "Foot"]
            pitch = np.degrees(np.arctan2(Rw[2, 1], Rw[1, 1]))
            heel = got + Rw @ np.array([0, -0.045, -0.06])
            kind = 1 if pitch > 0.5 else (-1 if pitch < -0.5 else 0)
            pivot = heel if kind > 0 else (toe if kind < 0 else (heel + toe) * 0.5)
            rows.append((s, t, planted, pivot[1] + v * t, got[2], np.linalg.norm(got - want), toe[2], pose.hips[2], kind))
    print(f"== {name}: {v:.3f} m/s, {n} frames, cadence {2 / T * 60:.0f} steps/min")
    for s in (1, -1):
        r = [x for x in rows if x[0] == s]
        err = max(x[5] for x in r)
        # Slide: the ankle's world position along the walk while planted, per stance (first contact run).
        st = [x for x in r if x[2]]
        ys = np.array([x[3] for x in st])
        # split into contiguous stance runs (wrap-around)
        ts = np.array([x[1] for x in st])
        kinds = np.array([x[8] for x in st])
        breaks = np.where((np.diff(ts) > 1.5 / (R.FPS * sub)) | (np.diff(kinds) != 0))[0]
        runs = np.split(np.arange(len(ts)), breaks + 1)
        slides = [float(ys[k].max() - ys[k].min()) for k in runs if len(k) > 1]
        swing = [x for x in r if not x[2]]
        print(f"  {'R' if s > 0 else 'L'}: max IK miss {err * 100:.1f} cm, contact slide {max(slides) * 100:.1f} cm"
              f" (ankle rises {100 * (max(x[4] for x in st) - 0.075):.1f} cm at toe-off), swing toe min {min(x[6] for x in swing) * 100:.1f} cm,"
              f" ankle max {max(x[4] for x in swing) * 100:.0f} cm, hips z {min(x[7] for x in r) * 100:.1f}..{max(x[7] for x in r) * 100:.1f} cm")
        bad = [x for x in r if x[5] > 0.01]
        if bad:
            print(f"    misses > 1 cm at phases {sorted(set(round((x[1] / T) % 1.0, 2) for x in bad))[:12]}")
