"""The buildings pilot's harness: hut_medium and its stages through the workflow's gates (the working notes).

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\hut_pilot.py -- [--ids=hut_medium,hut_medium_s0] [--export] [--sheet] [--fast] [--out=build/bu/pilot]

  --export   writes the glb and kit.json into the game (the same as `huts.py hut_medium stages`)
  --sheet    the critique sheet (with --fast: Workbench panels only, 2 s)
  --views=az:el,az:el  extra Cycles renders from stated cameras, for the pairwise critique
Without flags: only the geometry report (a few seconds).
"""
import json
import re
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

import lib  # noqa: E402
from lib import report, rig  # noqa: E402

import vk  # noqa: E402
import huts  # noqa: E402
import kit_hut  # noqa: E402
import kit_work  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/bu/pilot"))
IDS = ARGS.get("ids", "hut_medium").split(",")
CONCEPT = os.path.join(lib.ROOT, "art", "inbox", "buildings_hut_turnaround", "hut_turnaround.png")
os.makedirs(OUT, exist_ok=True)


def plan_for(asset):
    """The part plan: bboxes for the medium hut (metres, base centre at the origin). Almost everything is an open shell or carries cards, so `open` is the rule here; the
    stages share the finished house's parts. Plain pegs and the earth heap are `allow_primitive`: a 3 cm peg's cross-section is below every camera's resolution."""
    stage = int(asset[-1]) if re.search(r"_s[0-9]$", asset) else 9
    free = {"attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "tol": 3.0, "allow_primitive": True}
    parts = [{"name": "stones", "center": [0, 0, 0.0], "size": [7.2, 7.2, 0.9], "attach": "ground", "islands": [10, 90], "repeat": "stones", "open": True, "tol": 0.6}]
    if stage == 0:
        parts += [{"name": "plot", "attach": "ground", "islands": [10, 160], "open": True, "tol": 3.0, "flat_ok": True, "allow_primitive": True},
                  {"name": "door", "attach": "ground", "islands": [2, 40], "open": True, "tol": 3.0, "flat_ok": True, "allow_primitive": True}]
        return {"asset": asset, "budget_tris": [800, 7000], "ground": {"sink_min": 0.0, "sink_max": 0.6}, "parts": parts}
    wall = {"name": "wall", "center": [0, 0, 0.9], "size": [6.1, 6.1, 2.7], "attach": "posts", "islands": [6, 400], "open": True, "tol": 0.4}
    if stage == 1:
        wall.update({"center": [0, 0, 0.1], "size": [6.1, 6.1, 1.2], "tol": 0.8})
    if stage >= 2:
        # the inside of the wall, the floor and ceiling: curved shells you only glimpse through a door
        parts += [dict(free, name="inside")]
    parts += [wall, {"name": "posts", "center": [0, 0, 0.9], "size": [6.3, 6.3, 3.05], "attach": "ground", "islands": [20, 200], "open": True, "tol": 0.25},
              {"name": "ring_beam", "center": [0, 0, 2.3], "size": [6.3, 6.3, 0.3], "attach": "posts", "islands": [10, 90], "open": True, "tol": 0.4},
              {"name": "door", "attach": "ground", "islands": [2, 90], "open": True, "tol": 3.0, "flat_ok": True, "allow_primitive": True}]
    if stage >= 2:
        parts += [dict(free, name="windows")]
    if stage == 2:
        parts += [dict(free, name="ladder", attach="ground")]
    if stage < 3:
        parts += [{"name": "rafters", "center": [0, 0, 3.4], "size": [6.6, 6.6, 2.7], "attach": "ring_beam", "islands": [10, 90], "open": True, "tol": 0.5}]
    else:
        parts += [{"name": "eave", "center": [0, 0, 2.3], "size": [7.2, 7.2, 0.6], "attach": "ring_beam", "islands": [10, 40], "open": True, "tol": 0.5},
                  {"name": "thatch", "center": [0, 0, 2.95], "size": [7.3, 7.3, 1.6], "attach": "eave", "islands": [1, 8], "open": True, "kind": "hut", "tol": 0.5},
                  # the swaths are hair cards on the body: they don't have to touch, and a card's few normals aren't a raw box (the workflow's own rule for leaf cards)
                  dict(free, name="straw", attach="thatch", repeat="swaths")]
    if stage == 3:
        parts += [{"name": "rafters", "center": [0, 0, 3.9], "size": [5.2, 5.2, 1.8], "attach": "thatch", "islands": [10, 90], "open": True, "tol": 0.6},
                  dict(free, name="sods", attach="thatch"),
                  {"name": "crown", "center": [0, 0, 4.95], "size": [1.2, 1.2, 0.8], "attach": "rafters", "islands": [1, 10], "open": True, "tol": 0.9}]
    if stage == 9:
        parts += [{"name": "turf", "center": [0, 0, 3.7], "size": [5.6, 5.6, 2.1], "attach": "thatch", "tol": 0.35, "open": True, "islands": [6, 70], "repeat": "cushions"},
                  {"name": "crown", "center": [0, 0, 4.6], "size": [1.6, 1.6, 1.4], "attach": "turf", "islands": [3, 90], "open": True, "tol": 0.6},
                  dict(free, name="turf_cards"), dict(free, name="foot"), dict(free, name="herbs"), dict(free, name="mound_stones", attach="turf")]
    return {"asset": asset, "budget_tris": [800, 14000], "ground": {"sink_min": 0.0, "sink_max": 0.6}, "parts": parts}


def trim_stretch(kit):
    """uv.stats on a part mixes strips, end grain and lashings, whose texel densities differ on purpose. This is the gate's real question, per part and strip of the hut trim sheet:
    how far from true size (the strip's 640 texels per metre) a quad's texture is. p95 of max(d, 1/d); d = 1 is true size."""
    import numpy as np
    with open(os.path.join(HERE, "hut_trim.json")) as f:
        t = json.load(f)
    strips = t["strips"]
    size = float(t["size"])
    m = vk.SURFACES.index("hut_trim")
    ends = [p[1] for p in kit.parts[1:]] + [len(kit.geo.faces)]
    out = {}
    g = kit.geo
    for (name, f0), f1 in zip(kit.parts, ends):
        for f, fm in zip(g.faces[f0:f1], g.fmat[f0:f1]):
            if fm != m:
                continue
            vm = sum(g.uv[i][1] for i in f) / len(f)
            strip = next((k for k, v in strips.items() if v["v0"] - 0.002 <= vm <= v["v1"] + 0.002), "?")
            a3 = au = 0.0
            for k in range(1, len(f) - 1):
                p0, p1, p2 = g.co[f[0]], g.co[f[k]], g.co[f[k + 1]]
                a3 += (p1 - p0).cross(p2 - p0).length * 0.5
                u0, u1, u2 = g.uv[f[0]], g.uv[f[k]], g.uv[f[k + 1]]
                au += abs((u1[0] - u0[0]) * (u2[1] - u0[1]) - (u1[1] - u0[1]) * (u2[0] - u0[0])) * 0.5
            if a3 > 1e-6:
                out.setdefault(name + "/" + strip, []).append(math.sqrt(au / a3) * size / 640.0)
    res = {}
    for k, v in sorted(out.items()):
        d = np.array(v)
        d = np.maximum(d, 1e-3)
        res[k] = {"n": len(v), "median": round(float(np.median(d)), 2), "p95": round(float(np.percentile(np.maximum(d, 1 / d), 95)), 2)}
    return res


def run(asset):
    if re.search(r"_s[0-9]$", asset):
        h, k = asset.rsplit("_s", 1)
        kit = huts.BUILDERS[h](int(k))
    else:
        kit = (huts.BUILDERS.get(asset) or kit_work.BUILDERS[asset])()
    print(asset, "faces", len(kit.geo.faces), "tris", kit.geo.tri_count())
    per = {}
    for f, m in zip(kit.geo.faces, kit.geo.fmat):
        per[vk.SURFACES[m]] = per.get(vk.SURFACES[m], 0) + len(f) - 2
    print("  tris by slot:", dict(sorted(per.items(), key=lambda kv: -kv[1])))
    ends = [p[1] for p in kit.parts[1:]] + [len(kit.geo.faces)]
    by = {}
    for (name, f0), f1 in zip(kit.parts, ends):
        t = sum(len(f) - 2 for f in kit.geo.faces[f0:f1])
        by[name] = by.get(name, 0) + t
    print("  tris by part:", dict(sorted(by.items(), key=lambda kv: -kv[1])))
    result = {}
    if "report" in ARGS or "sheet" in ARGS or "views" in ARGS:
        parts = kit.part_objects()
        rep = None
        if "report" in ARGS or "sheet" in ARGS:
            plan = plan_for(asset)
            if not asset.startswith("hut_medium"):
                # (the bboxes are the medium hut's: for the others the report checks everything but them)
                ends_ = [q[1] for q in kit.parts[1:]] + [len(kit.geo.faces)]
                built = {q[0] for q, e_ in zip(kit.parts, ends_) if e_ > q[1]}
                free_ = {"attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "tol": 3.0, "allow_primitive": True}
                plan["parts"] = [p_ for p_ in plan["parts"] if p_["name"] in built]
                names = {p_["name"] for p_ in plan["parts"]}
                plan["parts"] += [dict(free_, name=n_) for n_ in built - names]
                for p_ in plan["parts"]:
                    p_.pop("center", None)
                    p_.pop("size", None)
                    p_.pop("kind", None)  # (the REAL_SIZES table's "hut" stops at 7.5 m: the hall is 14)
                    if p_.get("attach") not in names and p_.get("attach") not in ("ground", "free"):
                        p_["attach"] = "free"
                    if p_["name"] in ("eave", "posts", "ring_beam", "stones", "wall", "rafters", "thatch", "turf"):
                        p_["islands"] = [1, 600]
                    if asset in kit_work.BUILDERS:
                        # (the granary's body stands on its floor, its hatch on the body; a 5 cm pole's five flats aren't a raw primitive to any camera)
                        if p_["name"] in ("wall", "door"):
                            p_["attach"] = "free"
                        if p_["name"] in ("posts", "crown"):
                            p_["allow_primitive"] = True
                plan["budget_tris"] = [800, 26000]
            rep = report.check(parts, plan, out=os.path.join(OUT, asset + "_report.json"))
            result["report"] = rep["pass"]
            result["failed"] = rep["failed"]
            # the workflow's stage 7 and 9 gates. UVs: only the parts that map metres to a tiling or trim texture (cards and atlas cells have their own rects)
            from lib import export, uv
            # (a part object carries the kit's whole slot list; Kit.export writes only the used ones, so "unused slots" means nothing here)
            result["check_asset"] = [p for p in export.check_asset(parts, asset.replace("-", "_"), sink_max=0.6) if "unused material slots" not in p]
            result["trim_stretch"] = trim_stretch(kit)
            result["uv"] = {}
            for o in parts:
                if o["part"] in ("posts", "ring_beam", "rafters", "thatch", "turf", "wall", "eave"):  # (the stones are triplanar: no UVs)
                    st = uv.stats(o)
                    result["uv"][o["part"]] = {k: st.get(k) for k in ("stretch_p95", "stretch_max", "unsolved", "flipped", "degenerate", "px_per_m") if k in st}
        if "sheet" in ARGS:
            concept = CONCEPT if os.path.exists(CONCEPT) else None

            def builder(seed):
                return huts.medium_variant(seed).part_objects()
            # (Workbench panels ignore alpha: on the fast sheet cards would be rectangles, and they aren't the form anyway)
            shown = [o for o in parts if o["part"] not in ("turf_cards", "foot", "herbs")] if "fast" in ARGS else parts
            n = rig.critique_sheet(shown, os.path.join(OUT, asset + "_sheet.png"), asset.upper(), concept, report=rep, rubric=rig.RUBRICS["building"], fast="fast" in ARGS, builder=builder if "grid" in ARGS else None)
            result["sheet"] = n.get("concept", {}).get("iou_min")
        if "views" in ARGS:
            for spec in ARGS["views"].split(","):
                az, el = spec.split(":")
                rig.render_view(parts, os.path.join(OUT, f"{asset}_{az}_{el}.png"), az=float(az), el=float(el), res=int(ARGS.get("res", 900)), samples=int(ARGS.get("samples", 32)))
        for o in parts:
            lib.shapes.remove(o) if hasattr(lib, "shapes") else None
    if "export" in ARGS:
        m = kit.export()
        return m, result
    return None, result


def far_kit(asset):
    import inspect
    h, st = (asset[:-3], int(asset[-1])) if re.search(r"_s[0-9]$", asset) else (asset, None)
    fn = huts.BUILDERS.get(h) or kit_work.BUILDERS.get(h)
    if fn is None or "far" not in inspect.signature(fn).parameters:
        return None
    return fn(st, far=True) if "stage" in inspect.signature(fn).parameters else fn(far=True)


def main():
    from lib import shapes  # noqa: F401
    vk.vc.reset()
    if "variants" in ARGS:
        # roundhouse()'s other options, through the new builder, into OUT: the same call as hut_medium, one thing changed each
        vk.OUT_DIR = OUT
        common = dict(a=2.95, b=2.95, wall_h=2.15, roof_h=2.5, overhang=0.54, doors=[(math.pi / 2, huts.DOOR_W)], seed=7, banner_cells=(1,), windows=(-0.2, math.pi + 0.2, -math.pi / 2), trim_row=1)
        cases = {"v_thatch": dict(roof="thatch"), "v_wattle": dict(wall="wattle", roof="thatch", herbs=0), "v_plain": dict(painted=False), "v_porch": dict(porch=True, herbs=2, trim_row=2), "v_oval": dict(a=2.85, b=1.9, roof_h=1.45, overhang=0.5, ribs=(-1.2, 0.0, 1.2), roof="thatch", wall="wattle", lanterns_per_door=1)}
        for name, kw in cases.items():
            m = kit_hut.build(name, **dict(common, **kw)).export()
            print("VARIANT", name, m["tris"], ",".join(m["surfaces"]), "chimney", m.get("chimney"), "eave", m.get("eave"))
        return
    meta = {}
    out = {}
    for i in IDS:
        m, r = run(i)
        out[i] = r
        if m:
            meta[i] = m
            # the far mesh, whenever the builder has one
            fm = far_kit(i)
            if fm is not None:
                fn = fm.id
                meta[fn] = fm.export()
    if meta:
        vk.write_meta(meta)
    print("RESULT", json.dumps(out))


main()
