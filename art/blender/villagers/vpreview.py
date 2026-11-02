"""Quick clay contact sheets of villager clips without Blender (numpy + PIL, a second or two per sheet).

Poses are solved and skinned exactly as the baker does (vbake: braid simulation, cloth pushed out of the legs),
then drawn as flat-shaded triangles (painter's order) from a three-quarter view. Rows are variants, columns
phases of the clip. For iterating on clips; the real check is the game lineup (Crowd + villager.gdshader).

.venv/bin/python art/blender/villagers/vpreview.py CLIP [--variants=woman,man]
    [--phases=6] [--yaw=35] [--out=art/work/villagers6/CLIP.png] [--cell=180x260] [--side]
"""
import math
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import numpy as np  # noqa: E402
from PIL import Image, ImageDraw  # noqa: E402

import vanims  # noqa: E402
import vbake  # noqa: E402
import vbody  # noqa: E402
from vrig import IDX, NAMES, PROPS, solve  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
ALL = ["woman", "man", "elder_woman", "elder_man", "girl", "boy", "keeper", "gatherer", "mother", "toddler"]
PAL = {0: (0.62, 0.42, 0.3), 1: (0.12, 0.09, 0.08), 2: (0.36, 0.5, 0.26), 3: (0.88, 0.83, 0.7), 4: (0.8, 0.56, 0.26),
       5: (0.5, 0.36, 0.24), 6: (0.95, 0.6, 0.7), 7: (0.66, 0.38, 0.26)}


def frames_of(b, clip, phases, warm=2):
    """Skinned vertex positions and prop visibility at each phase (the braid simulation warmed up like the bake)."""
    m, sk = b.m, b.sk
    ctx = vanims.Ctx(b.variant, sk)
    rest = np.array(m.co)
    idx, w = vbake.weights_dense(m)
    fn = vanims.FUNCS[clip]
    once = clip in vanims.ONCE
    frames = vbake.CLIP_FRAMES.get(clip, 24)
    dur = ctx.duration(clip)
    dt = dur / frames
    sim = vbake.BraidSim(sk) if any(any(IDX["braid1"] <= bb <= IDX["braid3"] for bb, _ in wl) for wl in m.w) else None
    prop_of = np.full(len(m.co), -1)
    for i, wl in enumerate(m.w):
        for bb, _ in wl:
            if NAMES[bb] in PROPS:
                prop_of[i] = bb
    want = {}
    for ph in phases:
        f = int(round(ph * (frames - 1 if once else frames))) % (frames if not once else frames + 1)
        want.setdefault(f, []).append(ph)
    out = {}
    seq = vbake.clip_times(frames, once, warm)
    for k, (f, t, keep) in enumerate(seq):
        pose = fn(ctx, t)
        S = solve(sk, pose)
        if sim:
            for _ in range(3):
                sim.step(S, dt / 3)
            sim.apply(S)
        if not keep or f not in want:
            continue
        pos = vbake.skin(S, sk, rest, idx, w)
        vbake.cloth_fix(pos, m, S, sk)
        vis = np.ones(len(m.co), bool)
        for pn in PROPS:
            if not S.vis[pn]:
                vis[prop_of == IDX[pn]] = False
        for ph in want[f]:
            out[ph] = (pos, vis)
    return [out[ph] for ph in phases]


def draw_figure(img, zbuf_draw, b, pos, vis, ox, oy, scale, yaw, load_show):
    m = b.m
    tris = vbake.triangles(m)
    c, s = math.cos(math.radians(yaw)), math.sin(math.radians(yaw))
    # camera looks at the figure's front (-Y) from the front-right, slightly from above
    x = pos[:, 0] * c + pos[:, 1] * s
    depth = -pos[:, 0] * s + pos[:, 1] * c
    elev = math.radians(float(ARGS.get("elev", "12")))
    y2 = pos[:, 2] * math.cos(elev) + depth * math.sin(elev)
    dep = depth * math.cos(elev) - pos[:, 2] * math.sin(elev)
    sx = ox + x * scale
    sy = oy - y2 * scale
    loads = np.array(m.load)
    show = vis & ((loads == 0) | (loads == load_show))
    keep = show[tris].all(axis=1)
    tris = tris[keep]
    a, bb, cc = pos[tris[:, 0]], pos[tris[:, 1]], pos[tris[:, 2]]
    n = np.cross(bb - a, cc - a)
    nl = np.linalg.norm(n, axis=1)
    n = n / np.maximum(nl, 1e-12)[:, None]
    light = np.array([0.45, -0.55, 0.7])
    light /= np.linalg.norm(light)
    lam = np.abs(n @ light) * 0.75 + 0.3
    order = np.argsort(-dep[tris].mean(axis=1))
    mats = np.array(m.mat)
    for t in order:
        i0, i1, i2 = tris[t]
        col = np.array(PAL.get(int(mats[i0]) % 8, (1, 0, 1))) * lam[t]
        col = tuple(int(min(255, v * 255)) for v in col)
        zbuf_draw.polygon([(sx[i0], sy[i0]), (sx[i1], sy[i1]), (sx[i2], sy[i2])], fill=col)


ARGS = {}


def main():
    args = ARGS
    pos_args = []
    for a in sys.argv[1:]:
        if a.startswith("--"):
            k, _, v = a[2:].partition("=")
            args[k] = v
        else:
            pos_args.append(a)
    clip = pos_args[0] if pos_args else "build"
    variants = args.get("variants", ",".join(ALL)).split(",")
    nph = int(args.get("phases", "6"))
    if "at" in args:
        phases = [float(x) for x in args["at"].split(",")]
    else:
        once = clip in vanims.ONCE
        phases = [i / (nph - 1 if once else nph) for i in range(nph)]
    cw, ch = (int(v) for v in args.get("cell", "170x250").split("x"))
    yaw = float(args.get("yaw", "35"))
    if "side" in args:
        yaw = 90.0
    scale = ch / 2.3
    W, H = cw * len(phases) + 120, ch * len(variants) + 40
    img = Image.new("RGB", (W, H), (150, 160, 170))
    d = ImageDraw.Draw(img)
    for r, v in enumerate(variants):
        b = vbody.build(v)
        fr = frames_of(b, clip, phases)
        gy = 30 + ch * (r + 1) - 18
        d.text((6, gy - ch // 2), v, fill=(20, 20, 20))
        for k, (pos, vis) in enumerate(fr):
            ox = 120 + cw * k + cw / 2
            d.line([(ox - cw * 0.42, gy), (ox + cw * 0.42, gy)], fill=(95, 90, 80), width=2)
            draw_figure(img, d, b, pos, vis, ox, gy, scale, yaw, 3 if v in ("man", "elder_man", "boy", "gatherer") else 2)
            if r == 0:
                d.text((ox - 12, 8), f"{phases[k]:.2f}", fill=(20, 20, 20))
    out = args.get("out", os.path.join(ROOT, "art", "work", "villagers6", f"{clip}.png"))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out)
    print(out)


if __name__ == "__main__":
    main()
