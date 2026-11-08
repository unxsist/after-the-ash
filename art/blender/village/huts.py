"""Round huts and the long hall of the Bloom village: daub walls with a woven wattle band under the
eaves, carved posts, a ring beam, and a thick domed living roof (moss, grass, flowers, trailing ivy)
over a straw thatch lip. Doors face Blender +Y (Godot -Z, a node's forward).

blender -b --python art/blender/village/huts.py [-- id ...]
"""
import math
import random
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vk  # noqa: E402
from vk import C, Vector, lerp, smoothstep  # noqa: E402
import kit_hut  # noqa: E402  (premium buildings: the new round house; Footprint and runs_between_doors moved there)
from kit_hut import Footprint, runs_between_doors  # noqa: E402

DOOR_W = 1.05
DOOR_H = 1.78
DAUB_TOP = 1.42  # cream daub below, the woven wattle band from here up to the eave
WIN_Z = 1.66     # window centre, in the wattle band


def window(g, kit, fp, th, zc, w, h, rng):
    """A small window in the wall at angle th: a glowing opening (the interior material), a pole frame
    with a sill, and a lattice of thin sticks."""
    n = fp.n(th)
    t = fp.t(th)
    up = Vector((0, 0, 1))
    c = fp.p(th, 0.01, zc)
    # the opening: a panel just proud of the wattle, darker at the rim (depth)
    rows, cols = 3, 4
    ids = []
    for i in range(rows + 1):
        row = []
        for j in range(cols + 1):
            u = j / cols - 0.5
            v = i / rows - 0.5
            rim = max(abs(u) * 2, abs(v) * 2)
            p = c + t * (u * w) + up * (v * h) + n * 0.004
            row.append(g.vert(p, n, (u * w + 0.5, v * h + zc), C((1, 1, 1), lerp(1.0, 0.55, rim))))
        ids.append(row)
    for i in range(rows):
        for j in range(cols):
            g.face((ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j]), kit.m("interior"))
    # frame: two jambs, a lintel and a deeper sill
    fr = 0.035
    o = n * 0.045
    corners = [c - t * (w * 0.5 + fr) - up * (h * 0.5 + fr), c + t * (w * 0.5 + fr) - up * (h * 0.5 + fr),
               c + t * (w * 0.5 + fr) + up * (h * 0.5 + fr), c - t * (w * 0.5 + fr) + up * (h * 0.5 + fr)]
    for k in range(4):
        a, b = corners[k] + o, corners[(k + 1) % 4] + o
        ext = (b - a).normalized() * 0.06
        vk.cylinder(g, a - ext, b + ext, fr * (1.4 if k == 0 else 1.0), fr * (1.4 if k == 0 else 1.0), 5,
                    kit.m("wood"), col=C((0.85, 0.78, 0.7), 0.75), cap0=True, cap1=True, frame=n)
    # lattice: two uprights and a cross bar, lashed
    for f in (-0.17, 0.17):
        vk.cylinder(g, c + t * (w * f) - up * (h * 0.5) + n * 0.03, c + t * (w * f) + up * (h * 0.5) + n * 0.03,
                    0.012, 0.012, 4, kit.m("wood"), col=C((0.7, 0.62, 0.52), 0.7), cap1=False, frame=n)
    vk.cylinder(g, c - t * (w * 0.5) + up * (h * 0.08) + n * 0.035, c + t * (w * 0.5) + up * (h * 0.08) + n * 0.035,
                0.012, 0.012, 4, kit.m("wood"), col=C((0.7, 0.62, 0.52), 0.7), cap1=False, frame=n)


STAGES = ("staked", "frame", "walls", "roof")


def roundhouse(asset_id, a, b, wall_h, roof_h, overhang, doors, seed, banner_cells=(0,),
               ribs=(), lanterns_per_door=2, roof_seg=None, windows=(), roof="living", wall="daub",
               painted=True, herbs=3, porch=False, trim_row=0, stage=None):
    """roof: "living" (the moss dome) or "thatch" (golden straw); wall: "daub" (cream daub under a
    wattle band) or "wattle" (woven all the way down); painted: the daub carries the Bloom frieze;
    herbs: drying bundles hanging from the eave by the door; porch: a cloth canopy on carved posts
    over the doorstep; trim_row: the carved trim strip on the door posts.
    stage: None for the finished house, or a construction stage (Milestone 6, the village grows), an
    index into STAGES: 0 a staked plot (pegs and a cord on the wall line, the base stones laid out),
    1 the pole frame (posts, ring beam, door frame, bent rafters and hoops; wattle begun at the foot),
    2 the walls (woven and partly daubed; the roof still a bare frame), 3 the roof (the straw roll and
    the thatch on, turf going onto the lower dome). The parts that exist share the finished house's
    geometry, so the stages grow into it."""
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    g = kit.geo
    S = 9 if stage is None else stage  # every `S >= k` holds for the finished house
    crng = random.Random(seed * 31 + 7 + (stage or 0))  # construction-only randomness (keeps `rng` as before)
    fp = Footprint(a, b)
    runs, gaps = runs_between_doors(fp, doors)
    perim = fp.arc(0, 2 * math.pi, 256)
    sseed = rng.uniform(0, 100)
    daub_tint = (1.0, rng.uniform(0.95, 1.0), rng.uniform(0.9, 1.0))
    meta = {"radius": round(max(a, b) + overhang, 3), "a": a + overhang, "b": b + overhang,
            "wall": [a, b], "height": round(wall_h + roof_h, 3), "doors": [], "lights": [], "lanterns": []}
    if stage is not None:
        meta["stage"] = STAGES[stage]

    # ---- walls: daub below, a recessed wattle band under the eaves, dark interior inside
    daub_rows = [-0.4, 0.05, 0.45, 0.85, 1.2, DAUB_TOP]
    wat_rows = [DAUB_TOP, (DAUB_TOP + wall_h) * 0.5, wall_h + 0.1]

    def daub_d(th, z):
        lump = 0.03 * vk.fbm((math.cos(th) * a, math.sin(th) * b, z), 0.9, sseed, 3)
        return 0.06 - 0.025 * smoothstep(0.0, DAUB_TOP, z) + lump

    def daub_col(th, z):
        dirt = smoothstep(0.42, 0.05, z + 0.12 * vk.n3((th * 4, z, 0), 1.0, sseed))
        tint = tuple(lerp(daub_tint[k], (0.72, 0.62, 0.5)[k], dirt * 0.7) for k in range(3))
        ao = lerp(0.62, 1.0, smoothstep(-0.3, 0.35, z)) * lerp(1.0, 0.85, smoothstep(DAUB_TOP - 0.3, DAUB_TOP, z))
        return C(tint, ao)

    for t0, t1 in runs:
        if S == 1:
            # the frame stage: wattle weaving begun at the foot of the wall, most of the way round
            tm = lerp(t0, t1, 0.7)
            L = fp.arc(t0, tm)
            segs = max(3, int(L / 0.32))
            ths = [lerp(t0, tm, j / segs) for j in range(segs + 1)]
            us = [fp.arc(t0, th, 8) for th in ths]
            tops = [0.45 + 0.4 * smoothstep(0.0, 0.4, j / segs) * smoothstep(1.0, 0.7, j / segs) for j in range(segs + 1)]
            vk.grid(g, 2, segs, lambda i, j: (
                fp.p(ths[j], -0.01 + 0.008 * math.sin(ths[j] * 40), lerp(-0.4, tops[j], i / 2)), fp.n(ths[j]),
                (us[j], lerp(-0.4, tops[j], i / 2)), C((1, 1, 1), lerp(0.6, 0.9, i / 2))), kit.m("wattle"))
            vk.grid(g, 1, segs, lambda i, j: (
                fp.p(ths[segs - j], -0.12, lerp(-0.4, tops[segs - j], i)), -fp.n(ths[segs - j]),
                (us[segs - j], i), C((0.8, 0.8, 0.8), 0.5)), kit.m("wattle"))
        if S < 2:
            continue
        # the walls stage: woven all round, the daub on most of it (the last stretch still bare wattle)
        subs = [(t0, t1, wall, painted)] if S > 2 else [(t0, lerp(t0, t1, 0.62), wall, painted),
                                                        (lerp(t0, t1, 0.62), t1, "bare", False)]
        for s0, s1, wkind, wpaint in subs:
            L = fp.arc(s0, s1)
            segs = max(3, int(L / 0.32))
            ths = [lerp(s0, s1, j / segs) for j in range(segs + 1)]
            us = [fp.arc(t0, th, 8) for th in ths]
            # daub (outer): the painted daub maps one 2.7 m x 1.85 m image (its frieze at hip height) over
            # the wall; plain daub and woven walls tile in metres
            if wkind in ("wattle", "bare"):
                vk.grid(g, len(daub_rows) - 1, segs, lambda i, j: (
                    fp.p(ths[j], -0.01 + 0.008 * math.sin(ths[j] * 40), daub_rows[i]), fp.n(ths[j]),
                    (us[j], daub_rows[i]), C((1, 1, 1), lerp(0.6, 0.95, smoothstep(-0.4, 0.6, daub_rows[i])))),
                    kit.m("wattle"))
            elif wpaint:
                vk.grid(g, len(daub_rows) - 1, segs, lambda i, j: (
                    fp.p(ths[j], daub_d(ths[j], daub_rows[i]), daub_rows[i]), fp.n(ths[j]),
                    (us[j] / 2.7 + sseed, (daub_rows[i] + 0.4) / 1.85), daub_col(ths[j], daub_rows[i])),
                    kit.m("daub_painted"))
            else:
                vk.grid(g, len(daub_rows) - 1, segs, lambda i, j: (
                    fp.p(ths[j], daub_d(ths[j], daub_rows[i]), daub_rows[i]), fp.n(ths[j]), (us[j], daub_rows[i]),
                    daub_col(ths[j], daub_rows[i])), kit.m("daub"))
            # daub ledge (top of the daub, up to the recessed wattle)
            if wkind != "bare":
                vk.grid(g, 1, segs, lambda i, j: (
                    fp.p(ths[j], daub_d(ths[j], DAUB_TOP) if i == 0 else -0.03, DAUB_TOP + 0.03 * i), Vector((0, 0, 1)),
                    (us[j], 0.1 * i), C(daub_tint, 0.85)), kit.m("daub"))
            # wattle band
            vk.grid(g, len(wat_rows) - 1, segs, lambda i, j: (
                fp.p(ths[j], -0.03 + 0.008 * math.sin(ths[j] * 40), wat_rows[i] + (0.03 if i == 0 else 0)), fp.n(ths[j]),
                (us[j], wat_rows[i]), C((1, 1, 1), lerp(0.9, 0.7, i / 2))), kit.m("wattle"))
            # interior (inside of the wall), facing inward
            vk.grid(g, 1, segs, lambda i, j: (
                fp.p(ths[segs - j], -0.2, -0.05 + i * (wall_h + 0.1)), -fp.n(ths[segs - j]),
                (us[segs - j], i * wall_h), C((1, 1, 1), lerp(0.6, 1.0, i))), kit.m("interior"))
        # jambs at the run ends: close the wall thickness
        for th, sgn in ((t0, -1), (t1, 1)):
            tn = fp.t(th) * sgn
            ids = []
            for d, z in ((daub_d(th, 0.0), -0.4), (-0.2, -0.4), (-0.2, wall_h + 0.05), (daub_d(th, 1.3), wall_h + 0.05)):
                ids.append(g.vert(fp.p(th, d, z), tn, (d, z), C(daub_tint, 0.7 if z > 0 else 0.6)))
            g.face(ids if sgn > 0 else ids[::-1], kit.m("daub"))

    # ---- floor inside (dark, catches the hearth glow at night)
    floor_r = [(0.0, 0.03), (1.0, 0.03)]
    if S >= 2:
        vk.grid(g, 1, 24, lambda i, j: (
            fp.p(2 * math.pi * j / 24, -0.2, 0.0) * (i * 1.0) + Vector((0, 0, 0.03)) if i else Vector((0, 0, 0.03)),
            Vector((0, 0, 1)), (j / 24, i), C((0.6, 0.5, 0.4), 0.5)), kit.m("interior"))

    # ---- doors: carved posts, a lintel, wattle over the door, a tied-back cloth, a threshold
    for k, (th, w) in enumerate(doors):
        half = (w * 0.5 + 0.02) / fp.speed(th)
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        door_pos = center + c_out * 0.9
        if S == 0:
            # the staked plot: two tall pegs with ribbon tags mark the doorway
            for sgn in (-1, 1):
                base = fp.p(th + sgn * half, 0.04, -0.3)
                vk.cylinder(g, base, base + Vector((0, 0, 1.25)), 0.035, 0.028, 5, kit.m("wood"),
                            col=C((0.95, 0.86, 0.72), 0.85), cap1=True, cap_mat=kit.m("logend"))
                vk.ribbon(g, base + Vector((0, 0, 0.9)), Vector((0.1 * sgn, 0, -1)), crng.uniform(0.35, 0.5), 0.07,
                          kit.m("ribbon"), crng, tint=vk.PALETTE[("ochre", "leaf")[sgn > 0]])
            meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
            continue
        # wattle above the lintel, outside and inside
        for d, flip in ((-0.03, False), (-0.2, True)):
            if S < 2:
                break
            pts = [fp.p(th - half, d, DOOR_H + 0.08), fp.p(th + half, d, DOOR_H + 0.08),
                   fp.p(th + half, d, wall_h + 0.1), fp.p(th - half, d, wall_h + 0.1)]
            nn = -c_out if flip else c_out
            ids = [g.vert(p, nn, (p.x + p.y, p.z), C((1, 1, 1), 0.55)) for p in pts]
            g.face(ids[::-1] if flip else ids, kit.m("wattle" if not flip else "interior"))
        for sgn in (-1, 1):
            base = fp.p(th + sgn * half, 0.04, -0.4)
            top = base + Vector((0, 0, wall_h + 0.6))
            # carved door posts: the trim sheet's band of spirals / leaves runs up them
            vk.trim_post(g, kit, base, top, 0.16, trim_row, rng, sides=9, plain_foot=0.55, knob=False)
            vk.lathe(g, [(0.15, 0.0), (0.19, 0.07), (0.15, 0.17), (0.06, 0.24), (0.0, 0.26)], 8, kit.m("carved"),
                     lambda i, t, an: C((1, 0.95, 0.85), 0.9), center=top)
        lin0 = fp.p(th - half, 0.07, DOOR_H + 0.06) - tn * 0.25
        lin1 = fp.p(th + half, 0.07, DOOR_H + 0.06) + tn * 0.25
        # the lintel: a squared beam carved with the next band of the trim sheet
        lin_c = (lin0 + lin1) * 0.5
        lin_rot = vk.Matrix.Rotation(th - math.pi / 2, 3, "Z")
        L_lin = (lin1 - lin0).length
        v_l = len(g.co)
        vk.box(g, lin_c, (L_lin, 0.16, 0.2), kit.m("trim"), col=C((1, 0.95, 0.88), 0.95), rot=lin_rot)
        row_l = (trim_row + 1) % 4
        for vi in range(v_l, len(g.co)):
            q = lin_rot.transposed() @ (g.co[vi] - lin_c)
            g.uv[vi] = ((q.x + L_lin / 2) / 1.1, 1.0 - (row_l + 1) * 0.25 + 0.01 + 0.23 * (q.z / 0.2 + 0.5))
        if S < 9:
            if S >= 2:
                vk.box(g, center + c_out * 0.42 + Vector((0, 0, -0.04)), (w + 0.2, 0.62, 0.14), kit.m("stone"),
                       col=C((0.95, 0.92, 0.86), 0.9), rot=vk.Matrix.Rotation(th - math.pi / 2, 3, "Z"))
            meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
            continue
        # cloth: hangs from the lintel, tied back to one side
        cell = banner_cells[k % len(banner_cells)]
        side = 1 if rng.random() < 0.5 else -1
        vk.cloth(g, center + c_out * 0.14 + Vector((0, 0, DOOR_H + 0.02)), tn * side, Vector((0, 0, -1)),
                 w + 0.12, DOOR_H - 0.12, kit.m("cloth"), rng, cols=6, rows=8, fold=0.035, gather=0.55,
                 cell=cell)
        # threshold slab and stepping stones
        vk.box(g, center + c_out * 0.42 + Vector((0, 0, -0.04)), (w + 0.2, 0.62, 0.14), kit.m("stone"),
               col=C((0.95, 0.92, 0.86), 0.9), rot=vk.Matrix.Rotation(th - math.pi / 2, 3, "Z"))
        for s in range(2):
            vk.stone(g, center + c_out * (1.05 + 0.55 * s) + tn * rng.uniform(-0.2, 0.2),
                     (0.26, 0.22, 0.07), rng, kit.m("stone"), subdiv=1, lump=0.15, sink=0.02)
        door_pos = center + c_out * 0.9
        meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
        meta["lights"].append({"pos": vk.to_godot(center - c_out * 0.9 + Vector((0, 0, 1.0))), "kind": "hearth"})
        # gourd lanterns either side of the door, hanging under the eave
        for sgn in ((-1, 1) if lanterns_per_door == 2 else (side * -1,)):
            hp = center + c_out * 0.42 + tn * sgn * (w * 0.5 + 0.42) + Vector((0, 0, wall_h - 0.05))
            glow = vk.gourd_lantern(g, kit, hp, length=rng.uniform(0.22, 0.34), scale=rng.uniform(0.95, 1.1), rng=rng)
            # a short hanger stick into the eave
            vk.rope(g, hp, hp + Vector((0, 0, 0.18)), 0.012, kit.m("wood"), segs=1, sides=4, col=C((0.7, 0.6, 0.5), 0.6))
            meta["lanterns"].append(vk.to_godot(glow))

    # ---- drying bundles hanging under the eave beside the doors (lavender, sage, garlic, chili)
    for th, w in doors:
        if S < 9:
            break
        for k in range(herbs):
            off = (w * 0.5 + 0.75 + k * rng.uniform(0.32, 0.45)) / fp.speed(th)
            ta = th + off * (1 if k % 2 == 0 else -1)
            hp = fp.p(ta, overhang * 0.55, wall_h - 0.02)
            vk.hang_bundle(g, kit, hp, rng, length=rng.uniform(0.36, 0.5))

    # ---- a porch: a cloth canopy on two carved posts over the doorstep, a woven mat under it
    if porch and doors and S >= 1:
        th, w = doors[0]
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        reach = overhang + 1.55
        half_w = w * 0.5 + 0.95
        posts = []
        for sgn in (-1, 1):
            base = center + c_out * reach + tn * (sgn * half_w) + Vector((0, 0, -0.35))
            top = base + Vector((0, 0, 2.25))
            vk.trim_post(g, kit, base, top, 0.1, (trim_row + 2) % 4, rng, sides=7, plain_foot=0.5)
            posts.append(top)
        beam0 = posts[0] - tn * 0.25 - Vector((0, 0, 0.08))
        beam1 = posts[1] + tn * 0.25 - Vector((0, 0, 0.08))
        vk.log_piece(g, beam0, beam1, 0.07, kit, rng, tint=(0.9, 0.84, 0.76))
        meta["porch"] = [vk.to_godot(p) for p in posts]
    if porch and doors and S >= 9:
        th, w = doors[0]
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        reach = overhang + 1.55
        half_w = w * 0.5 + 0.95
        # the canopy: from under the thatch lip down to the beam, sagging a little
        back_l = center + c_out * (overhang * 0.7) - tn * half_w + Vector((0, 0, wall_h + 0.02))
        back_r = center + c_out * (overhang * 0.7) + tn * half_w + Vector((0, 0, wall_h + 0.02))
        front_l = beam0 + tn * 0.2 + Vector((0, 0, 0.06))
        front_r = beam1 - tn * 0.2 + Vector((0, 0, 0.06))
        cols, rows = 6, 5
        # two back-to-back layers (the canopy material is opaque and one-sided)
        for side_sgn in (1, -1):
            ids = []
            for i in range(rows + 1):
                f = i / rows
                row = []
                for j in range(cols + 1):
                    u = j / cols
                    p = back_l.lerp(back_r, u).lerp(front_l.lerp(front_r, u), f)
                    p.z -= math.sin(math.pi * f) * 0.12 * (0.6 + 0.4 * math.sin(math.pi * u)) + 0.012 * side_sgn
                    nn = Vector((0, 0, side_sgn))
                    row.append(g.vert(p, nn, (u * 2 * half_w, f * reach), C((1, 1, 1), 0.95 if side_sgn > 0 else 0.7,
                                                                              sway=0.35 * math.sin(math.pi * f))))
                ids.append(row)
            for i in range(rows):
                for j in range(cols):
                    q = (ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
                    g.face(q[::-1] if side_sgn > 0 else q, kit.m("canopy"))
        # a fringe of short ribbons along the front edge
        for k in range(5):
            p = front_l.lerp(front_r, (k + 0.5) / 5) - Vector((0, 0, 0.02))
            vk.ribbon(g, p, Vector((0, 0, -1)), rng.uniform(0.25, 0.4), 0.07, kit.m("ribbon"), rng,
                      tint=vk.PALETTE[["ochre", "moss", "cream", "clay", "leaf"][k]])
        # a woven mat on the doorstep
        mat_c = center + c_out * (reach * 0.62) + Vector((0, 0, 0.02))
        rot = vk.Matrix.Rotation(th - math.pi / 2, 3, "Z")
        vk.box(g, mat_c, (2 * half_w - 0.5, reach * 0.7, 0.03), kit.m("reed"), col=C((1, 1, 1), 0.92), rot=rot,
               uv_scale=1.0)
        # a gourd lantern hung from the beam's middle
        glow = vk.gourd_lantern(g, kit, (beam0 + beam1) * 0.5 - Vector((0, 0, 0.06)), length=0.3, rng=rng)
        meta["lanterns"].append(vk.to_godot(glow))
        meta["porch"] = [vk.to_godot(p) for p in posts]

    # ---- small lattice windows between the posts (the hearth glows through them at night)
    post_ths = []
    for t0, t1 in runs:
        n = max(1, int(round(fp.arc(t0, t1) / 1.35)))
        post_ths += [lerp(t0, t1, (k + 0.5) / n) for k in range(n)]
    post_ths.sort()
    meta["windows"] = []
    for want in windows:
        # the gap between two posts nearest the wanted angle, away from the doors
        best = None
        for k in range(len(post_ths)):
            a0, a1 = post_ths[k], post_ths[(k + 1) % len(post_ths)] + (2 * math.pi if k == len(post_ths) - 1 else 0)
            mid = (a0 + a1) * 0.5
            if any(g0 - 0.15 < mid % (2 * math.pi) < g1 + 0.15 for g0, g1 in gaps):
                continue
            d = abs(math.atan2(math.sin(mid - want), math.cos(mid - want)))
            if best is None or d < best[0]:
                best = (d, mid)
        if best is None:
            continue
        th = best[1]
        if S < 2:
            continue
        window(g, kit, fp, th, WIN_Z, 0.46, 0.36, rng)
        meta["windows"].append({"pos": vk.to_godot(fp.p(th, 0.05, WIN_Z)), "out": vk.to_godot(fp.n(th))})

    # ---- posts around the wall
    for t0, t1 in runs:
        if S < 1:
            break
        L = fp.arc(t0, t1)
        n = max(1, int(round(L / 1.35)))
        for k in range(n):
            f = (k + 0.5) / n
            th = lerp(t0, t1, f)
            base = fp.p(th, 0.07, -0.4)
            lean = fp.n(th) * rng.uniform(-0.02, 0.03) + fp.t(th) * rng.uniform(-0.03, 0.03)
            top = base + Vector((0, 0, wall_h + 0.5)) + lean
            r = rng.uniform(0.12, 0.14)
            tint = (rng.uniform(0.85, 1.0), rng.uniform(0.82, 0.95), rng.uniform(0.75, 0.9))
            vk.cylinder(g, base, top, r * 1.08, r, 7, kit.m("carved"),
                        col=lambda f, an, tint=tint: C(tint, lerp(0.5, 1.0, smoothstep(0.0, 0.3, f)) * lerp(1.0, 0.7, smoothstep(0.75, 1.0, f))),
                        cap1=True, rings=2, frame=fp.n(th))

    # ---- ring beam on the wall top
    pts = []
    N = max(36, int(perim / 0.65))
    for k in range(N + 1):
        th = 2 * math.pi * k / N
        pts.append(fp.p(th, 0.03, wall_h + 0.12))
    if S >= 1:
        vk.vc.tube(g, pts, [0.09] * len(pts), 6, kit.m("wood"), lambda i, t: C((0.85, 0.8, 0.75), 0.55),
                   uv_scale_v=1.0, u_tiles=1)

    # ---- base stones
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n = int(L / 0.75)
        for k in range(n):
            th = lerp(t0, t1, (k + rng.uniform(0.2, 0.8)) / n)
            if rng.random() < 0.35:
                continue
            s = rng.uniform(0.14, 0.27)
            vk.stone(g, fp.p(th, 0.14 + s * 0.4, 0.0), (s * 1.3, s, s * 0.9), rng, kit.m("stone"), subdiv=1,
                     sink=s * 0.2, half=True, flat=0.6, tint=(1.0, 0.95, 0.86))

    if S == 0:
        # the staked plot: pegs on the wall line joined by a cord, a centre peg with the cord that drew
        # the circle, a few base stones still lying where they were dropped
        for t0, t1 in runs:
            L = fp.arc(t0, t1)
            n = max(2, int(round(L / 1.05)))
            tops = []
            for k in range(n + 1):
                th = lerp(t0, t1, k / n)
                base = fp.p(th, 0.02, -0.25)
                h = crng.uniform(0.5, 0.62)
                lean = fp.n(th) * crng.uniform(-0.03, 0.04)
                vk.cylinder(g, base, base + Vector((0, 0, h)) + lean, 0.03, 0.022, 5, kit.m("wood"),
                            col=C((0.95, 0.86, 0.72), 0.85), cap1=True, cap_mat=kit.m("logend"))
                tops.append(base + Vector((0, 0, h - 0.08)) + lean)
            for k in range(len(tops) - 1):
                vk.rope(g, tops[k], tops[k + 1], 0.008, kit.m("rope"), sag=0.04, segs=3, sides=3,
                        col=C((0.95, 0.85, 0.6), 0.95))
        cpeg = Vector((0, 0, -0.25))
        vk.cylinder(g, cpeg, cpeg + Vector((0, 0, 0.55)), 0.035, 0.03, 5, kit.m("wood"),
                    col=C((0.9, 0.82, 0.7), 0.85), cap1=True, cap_mat=kit.m("logend"))
        th0 = runs[0][0] + 0.6
        vk.rope(g, Vector((0, 0, 0.22)), fp.p(th0, 0.02, 0.24), 0.007, kit.m("rope"), sag=0.12, segs=5, sides=3,
                col=C((0.95, 0.85, 0.6), 0.9))
        for k in range(5):
            a = crng.uniform(0, 2 * math.pi)
            r = crng.uniform(0.6, 1.4)
            sz = crng.uniform(0.14, 0.24)
            vk.stone(g, Vector((math.cos(a) * r, math.sin(a) * r, 0.0)), (sz * 1.3, sz, sz * 0.8), crng,
                     kit.m("stone"), subdiv=1, sink=sz * 0.25, half=True, flat=0.6, tint=(1.0, 0.95, 0.86))
        # M8 world: work under way. From the god camera the plot was an empty earth plate with pegs too thin to see: now
        # a heap of dug earth, a stack of hewn poles on sleepers, bundles of reed for the wall weaving, a heap of
        # footing stones and a basket, with the first grass coming back round the edge.
        t_mid = 0.5 * (runs[0][0] + runs[0][1])
        heap = fp.p(t_mid + 1.0, -0.95, 0.0)
        vk.stone(g, heap, (1.05, 0.8, 0.5), crng, kit.m("earth"), subdiv=2, lump=0.3, half=True, flat=0.5, sink=0.05, ao_base=0.45)
        vk.stone(g, heap + Vector((0.7, 0.45, 0.0)), (0.55, 0.45, 0.28), crng, kit.m("earth"), subdiv=2, lump=0.3, half=True, flat=0.5,
                 sink=0.03, ao_base=0.45)
        sc = fp.p(t_mid - 1.1, -0.8, 0.0)
        along = (fp.p(t_mid - 1.1, 0.0, 0.0) - Vector((0, 0, 0))).normalized()
        across = Vector((-along.y, along.x, 0))
        for off in (-0.55, 0.55):
            p0 = sc + across * off
            vk.log_piece(g, p0 - along * 0.42, p0 + along * 0.42, 0.05, kit, crng, tint=(0.78, 0.7, 0.6), sides=5)
        for row, count in enumerate((5, 4, 2)):
            for k in range(count):
                o = along * ((k - (count - 1) * 0.5) * 0.13 + crng.uniform(-0.01, 0.01))
                p0 = sc + o + Vector((0, 0, 0.11 + row * 0.105))
                d = across * crng.uniform(0.95, 1.2)
                vk.log_piece(g, p0 - d, p0 + d, 0.055, kit, crng, tint=(0.98, 0.92, 0.82), end_tint=(1.0, 0.9, 0.72), sides=5)
        rb = fp.p(t_mid + 2.2, -0.75, 0.0)
        ra = (fp.p(t_mid + 2.2, 0.0, 0.0) - Vector((0, 0, 0))).normalized()
        rs = Vector((-ra.y, ra.x, 0))
        for k, (x, z) in enumerate(((-0.17, 0.09), (0.0, 0.09), (0.17, 0.09), (-0.085, 0.235), (0.085, 0.235))):
            p0 = rb + ra * x + Vector((0, 0, z))
            d = rs * crng.uniform(0.75, 0.95)
            vk.straw_roll(g, kit, p0 - d, p0 + d, 0.085, crng)
        pile = fp.p(t_mid - 2.3, -0.7, 0.0)
        for k in range(9):
            a = crng.uniform(0, 2 * math.pi)
            r = crng.uniform(0.0, 0.5)
            sz = crng.uniform(0.13, 0.22)
            vk.stone(g, pile + Vector((math.cos(a) * r, math.sin(a) * r, 0.04 + 0.1 * (0.5 - r))), (sz * 1.3, sz, sz * 0.8), crng,
                     kit.m("stone"), subdiv=1, sink=sz * 0.1, half=True, flat=0.6, tint=(1.0, 0.95, 0.86))
        vk.basket(g, kit, fp.p(t_mid + 1.0, -1.75, 0.0), crng, radius=0.24, height=0.3)

    # ---- flowers, grass and ferns at the foot of the wall (the village keeps its own garden)
    for t0, t1 in runs:
        if S < 9:
            break
        L = fp.arc(t0, t1)
        for k in range(int(L / 0.55)):
            th = lerp(t0, t1, rng.random())
            d = rng.uniform(0.25, 0.75)
            mat = "flowers" if rng.random() < 0.45 else "grass"
            vk.tuft(g, fp.p(th, d, -0.02), Vector((0, 0, 1)), kit.m(mat), rng, rng.uniform(0.3, 0.5),
                    rng.uniform(0.4, 0.55), cards=2, bend=0.25, ao0=0.5)

    # ---- roof: straw thatch lip and soffit, then the living dome
    A, B = a + overhang, b + overhang
    z_e = wall_h + 0.05
    seg = roof_seg or max(40, int(perim / 0.42))
    p_exp, q_exp = 2.1, 1.55
    rseed = sseed + 7

    # The living dome sits inside the thatch roll, so a golden rim of straw rings it seen from above.
    RA, RB = A - 0.17, B - 0.17

    def dome_xy(th, s):
        # point on the roof at angle th and fraction s (1 = inside the thatch roll, 0 = apex)
        return Vector((RA * math.cos(th) * s, RB * math.sin(th) * s, 0))

    def roof_z(s):
        s = min(max(s, 0.0), 1.0)
        phi = math.acos(s ** (p_exp / 2))
        return z_e + 0.36 + roof_h * math.sin(phi) ** (2 / q_exp)

    lump_k = 1.0 if roof == "living" else 0.3

    def lumps(th, s):
        p = dome_xy(th, s)
        cush = vk.fbm((p.x, p.y, 0), 0.45, rseed, 3)
        return (0.2 * cush + 0.06 * vk.n3((p.x, p.y, 0), 1.8, rseed + 1)) * lump_k

    if S < 3:
        # the roof is still a frame: bent rafters from the ring beam up to a small crown hoop, two
        # hoops lashed across them (the dome's own curve, a hand under where the thatch will lie)
        if S >= 1:
            nr = max(10, int(perim / 0.95))
            crown_s = 0.11
            for k in range(nr):
                th = 2 * math.pi * (k + 0.5) / nr
                pts = [fp.p(th, 0.0, wall_h + 0.1)]
                for q in range(1, 9):
                    s_ = lerp(0.97, crown_s, q / 8)
                    p_ = dome_xy(th, s_)
                    p_.z = roof_z(s_) - 0.12
                    pts.append(p_)
                vk.vc.tube(g, pts, [0.05] * len(pts), 5, kit.m("wood"), lambda i, t: C((0.88, 0.8, 0.7), 0.85),
                           uv_scale_v=1.0, u_tiles=1)
            for s_, r_ in ((crown_s, 0.06), (0.42, 0.04), (0.72, 0.04)):
                hp = []
                nh = max(16, int(perim * s_ / 0.5))
                for k in range(nh + 1):
                    th = 2 * math.pi * k / nh
                    p_ = dome_xy(th, s_)
                    p_.z = roof_z(s_) - 0.1
                    hp.append(p_)
                vk.vc.tube(g, hp, [r_] * len(hp), 5, kit.m("wood"), lambda i, t: C((0.85, 0.78, 0.68), 0.8),
                           uv_scale_v=1.0, u_tiles=1)
            # ribs (bent poles over the hall)
            for x in ribs:
                pts = []
                for k in range(17):
                    y = lerp(-RB * 0.98, RB * 0.98, k / 16)
                    s_ = math.sqrt((x / RA) ** 2 + (y / RB) ** 2)
                    if s_ >= 1.0:
                        continue
                    pts.append(Vector((x, y, roof_z(s_) + 0.1)))
                vk.vc.tube(g, pts, [0.07] * len(pts), 6, kit.m("wood"), lambda i, t: C((0.8, 0.75, 0.7), 0.85),
                           uv_scale_v=1.0, u_tiles=1)
        meta["footprint"] = round(max(a, b) + 0.35, 3)
        meta["eave"] = round(z_e, 3)
        kit.meta = meta
        kit.shape = {"a": a, "b": b, "A": A, "B": B, "z_e": z_e}
        return kit

    # thatch: soffit (underside, from the wall top out to the lip) and the outer lip
    def jag(j):
        return 0.06 * math.sin(j * 2.7) + 0.04 * math.sin(j * 5.1 + 1.0)
    thatch_rows = [  # (offset from the wall line, z): soffit, then the fat straw roll round the moss
        (-0.1, wall_h + 0.2), (overhang * 0.55, z_e - 0.1), (overhang - 0.02, z_e - 0.3),
        (overhang + 0.12, z_e - 0.04), (overhang + 0.12, z_e + 0.2), (overhang - 0.06, z_e + 0.37),
    ]

    def thatch_fn(i, j):
        th = 2 * math.pi * j / seg
        d, z = thatch_rows[i]
        if i == 2:
            z += jag(j)
        p = fp.p(th, d, z)
        n_out = fp.n(th)
        n = (Vector((0, 0, -1)) * (1.0 if i < 2 else 0.2) + n_out * (0.2 if i < 2 else 1.0)).normalized()
        if i == 5:
            n = (n_out * 0.4 + Vector((0, 0, 1))).normalized()
        ao = [0.42, 0.55, 0.8, 1.0, 1.0, 0.92][i]
        u = fp.arc(0, th, 16) if j < seg else perim
        # the roll shows the straw's cut ends (thatch_rim, 1 m tiles: v across the roll)
        return p, n, (u, [0.0, 0.25, 0.0, 0.3, 0.55, 0.8][i]), C((1, 0.96, 0.9), ao)
    v_t = len(g.co)
    f_t = len(g.faces)
    vk.grid(g, len(thatch_rows) - 1, seg, thatch_fn, kit.m("thatch"))
    # the outer rows (the roll) use the cut-ends texture; the soffit underneath stays combed thatch
    for fi in range(f_t + 2 * seg, len(g.faces)):
        g.fmat[fi] = kit.m("thatch_rim")

    # the dome: rows from just above the lip to the apex
    rows = 13
    v0 = len(g.co)
    f0 = len(g.faces)

    def s_of(i):
        return lerp(1.0, 0.0, (i / rows) ** 0.85)

    turf_rows = 6
    thatch_from = turf_rows if (S == 3 and roof == "living") else rows + 1

    def roof_fn(i, j):
        th = 2 * math.pi * j / seg
        s = s_of(i)
        if i == 0:
            p = fp.p(th, overhang - 0.19, z_e + 0.33)  # tucked in behind the top of the roll
        else:
            p = dome_xy(th, s)
            p.z = roof_z(s) + lumps(th, s) * smoothstep(0.0, 0.25, 1 - s + 0.1)
        u = A * math.cos(th), B * math.sin(th)
        ao = lerp(0.82, 1.0, smoothstep(1.0, 0.6, s))
        q = dome_xy(th, s)
        patch = vk.fbm((q.x, q.y, 3.0), 0.5, rseed + 9, 2)
        moss = (0.74, 0.86, 0.56)
        meadow = (1.16, 1.06, 0.72)
        k = smoothstep(-0.25, 0.3, patch)
        tint = tuple(lerp(moss[c], meadow[c], k) for c in range(3))
        sun = smoothstep(0.6, 0.0, s) * 0.12  # the crown is a little sun-bleached
        tint = (tint[0] + sun, tint[1] + sun * 0.8, tint[2] + sun * 0.2)
        if roof != "living" or i >= thatch_from:
            # straw: stalks run from the crown down to the eave (u round the roof, v down its slope)
            tint = (1.0 + sun, 0.96 + sun * 0.8, 0.88)
            return p, Vector((0, 0, 1)), (th * (A + B) * 0.5, (1.0 - s) * (roof_h + A) * 0.7), C(tint, ao)
        return p, Vector((0, 0, 1)), (p.x, p.y), C(tint, ao)
    if thatch_from <= rows:
        # the roof stage: turf sods laid on the lower dome, bare thatch above
        idx = vk.grid(g, turf_rows, seg, roof_fn, kit.m("roof"))
        idx += vk.grid(g, rows - turf_rows, seg, lambda i, j: roof_fn(i + turf_rows, j), kit.m("thatch"))
    else:
        idx = vk.grid(g, rows, seg, roof_fn, kit.m("roof" if roof == "living" else "thatch"))
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        nn = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = nn
        g.no[row[-1]] = nn

    def roof_point(th, s):
        p = dome_xy(th, s)
        p.z = roof_z(s) + lumps(th, s) * smoothstep(0.0, 0.25, 1 - s + 0.1)
        # surface normal by finite differences
        e = 0.01
        pa = dome_xy(th + e, s)
        pa.z = roof_z(s) + lumps(th + e, s) * smoothstep(0.0, 0.25, 1 - s + 0.1)
        s2 = max(s - e, 0.0)
        pb = dome_xy(th, s2)
        pb.z = roof_z(s2) + lumps(th, s2) * smoothstep(0.0, 0.25, 1 - s2 + 0.1)
        n = (pa - p).cross(pb - p)
        if n.z < 0:
            n = -n
        return p, n.normalized() if n.length > 1e-9 else Vector((0, 0, 1))

    # ribs (bent poles over the hall)
    for x in ribs:
        if S < 9:
            break
        pts = []
        for k in range(17):
            y = lerp(-RB * 0.98, RB * 0.98, k / 16)
            s = math.sqrt((x / RA) ** 2 + (y / RB) ** 2)
            if s >= 1.0:
                continue
            pts.append(Vector((x, y, roof_z(s) + 0.1)))
        vk.vc.tube(g, pts, [0.07] * len(pts), 6, kit.m("wood"), lambda i, t: C((0.8, 0.75, 0.7), 0.85),
                   uv_scale_v=1.0, u_tiles=1)

    # chimney pot at the apex (smoke rises from here)
    apex = Vector((0, 0, roof_z(0.0) + lumps(0, 0.0)))

    def lerp_soot(t):  # (M8 world: earthen below, sooted at the lip; it read as a bright red dot on every dome)
        return (lerp(0.74, 0.3, t), lerp(0.7, 0.28, t), lerp(0.66, 0.27, t))
    vk.lathe(g, [(0.24, -0.25), (0.26, 0.05), (0.2, 0.22), (0.15, 0.3), (0.17, 0.36), (0.13, 0.37), (0.12, 0.2)],
             10, kit.m("clay"), lambda i, t, an: C(lerp_soot(t), lerp(0.7, 1.0, t)), center=apex)
    meta["chimney"] = vk.to_godot(apex + Vector((0, 0, 0.4)))
    meta["lights"].append({"pos": vk.to_godot(Vector((0, 0, 1.1))), "kind": "inside"})

    if S == 3 and roof == "living":
        # the edge of the turf: grass standing up from the freshly laid sods, a few loose sods above
        s_t = s_of(turf_rows)
        for k in range(int(perim * 1.6)):
            th = 2 * math.pi * (k + crng.random()) / int(perim * 1.6)
            p, n = roof_point(th, s_t + crng.uniform(-0.02, 0.05))
            vk.tuft(g, p - n * 0.03, (n * 0.6 + Vector((0, 0, 0.4))).normalized(), kit.m("roof_grass"), crng,
                    crng.uniform(0.22, 0.32), 0.42, cards=2, bend=0.2, ao0=0.6)
        for k in range(int(perim / 2.5)):
            th = crng.uniform(0, 2 * math.pi)
            p, n = roof_point(th, s_t * crng.uniform(0.7, 0.9))
            vk.box(g, p + n * 0.05, (0.42, 0.3, 0.1), kit.m("roof"), col=C((0.8, 0.9, 0.62), 0.9),
                   rot=vk.Matrix.Rotation(th + crng.uniform(-0.3, 0.3), 3, "Z"))
        for k in range(int(perim / 1.4)):
            th = crng.uniform(0, 2 * math.pi)
            s_ = crng.uniform(0.5, s_t)
            p, n = roof_point(th, s_)
            vk.tuft(g, p - n * 0.04, n, kit.m("roof_grass"), crng, 0.28, 0.42, cards=2, bend=0.2, ao0=0.6)
    if S < 9:
        meta["footprint"] = round(max(a, b) + 0.35, 3)
        meta["eave"] = round(z_e, 3)
        kit.meta = meta
        kit.shape = {"a": a, "b": b, "A": A, "B": B, "z_e": z_e}
        return kit

    if roof != "living":
        # a straw roof: a grassy knot round the smoke pot and a few tufts that took root on the crown
        for k in range(14):
            th = rng.uniform(0, 2 * math.pi)
            s = math.sqrt(rng.uniform(0.0, 1.0)) * (0.22 if k < 9 else 0.6)
            p, n = roof_point(th, s)
            vk.tuft(g, p - n * 0.04, (n * 0.5 + Vector((0, 0, 0.5))).normalized(), kit.m("roof_grass"), rng,
                    rng.uniform(0.3, 0.42), 0.5, cards=2, bend=0.2, ao0=0.6)
        meta["footprint"] = round(max(a, b) + 0.35, 3)
        meta["eave"] = round(z_e, 3)
        kit.meta = meta
        kit.shape = {"a": a, "b": b, "A": A, "B": B, "z_e": z_e}
        return kit

    # ---- living roof: grass tufts, flower patches, small blossoms on the crown, trailing ivy
    area = math.pi * A * B * 1.25
    n_grass = int(area * 2.6)
    n_flow = int(area * 2.6)
    for k in range(n_grass + n_flow):
        flower = k >= n_grass
        th = rng.uniform(0, 2 * math.pi)
        s = math.sqrt(rng.uniform(0.0, 1.0)) * 0.97
        if flower:
            # flowers gather in patches
            p0, _ = roof_point(th, s)
            if vk.n3((p0.x, p0.y, 0), 0.7, rseed + 4) < -0.05:
                continue
        p, n = roof_point(th, s)
        up = (n * 0.55 + Vector((0, 0, 0.45))).normalized()
        if s > 0.93:
            # a little grass leaning out over the straw roll
            up = (n * 0.6 + fp.n(th) * 0.35).normalized()
        if flower:
            vk.tuft(g, p - n * 0.04, up, kit.m("flowers"), rng, 0.34, 0.42, cards=2, bend=0.15, ao0=0.6)
        else:
            h = lerp(0.42, 0.32, s) * rng.uniform(0.8, 1.25)
            vk.tuft(g, p - n * 0.05, up, kit.m("roof_grass"), rng, h * 1.35, 0.6, cards=2, bend=0.2, ao0=0.55)
    # wildflowers in the roof meadow: daisies and buttercups in patches (the meadow's card atlas)
    for k in range(int(area * 1.1)):
        th = rng.uniform(0, 2 * math.pi)
        s = math.sqrt(rng.uniform(0.0, 1.0)) * 0.92
        p, n = roof_point(th, s)
        patch = vk.n3((p.x, p.y, 2.0), 0.6, rseed + 13)
        if patch < -0.1:
            continue
        up = (n * 0.5 + Vector((0, 0, 0.5))).normalized()
        cell = 1 if patch > 0.15 or k % 3 else 2
        vk.atlas_clump(g, kit, p - n * 0.04, cell, rng, rng.uniform(0.32, 0.44), 0.42, cards=2, bend=0.25, lean=0.2)
    # small cushions of blossom nestled in the moss, gathered in drifts (not big white blobs)
    placed = 0
    # (M8 world: many tiny points, loosely scattered: from 0.2-0.3 m cards in tight drifts, which read as flat pink stickers
    # on the dome from the village camera.)
    for k in range(int(area * 12.0)):
        if placed >= int(area * 3.6) + 6:
            break
        th = rng.uniform(0, 2 * math.pi)
        s = math.sqrt(rng.uniform(0.02, 0.9))
        p, n = roof_point(th, s)
        if vk.n3((p.x, p.y, 1.0), 0.6, rseed + 11) < -0.08:
            continue
        placed += 1
        for c in range(rng.choice((1, 1, 2))):
            q = p + vk.vc.rand_unit(rng) * 0.16
            q = q - n * n.dot(q - p)
            vk.leaf_card(g, q + n * 0.06, (n * 1.6 + vk.vc.rand_unit(rng) * 0.4).normalized(), rng.uniform(0.13, 0.2),
                         kit.m("blossom"), rng, bend=0.05, ao=0.92, flutter=0.3)
    # ivy strands down over the eave (not in front of doors)
    n_ivy = int(perim / 2.2)
    for k in range(n_ivy):
        th = rng.uniform(0, 2 * math.pi)
        if any(g0 - 0.25 < th < g1 + 0.25 or g0 - 0.25 < th + 2 * math.pi < g1 + 0.25 for g0, g1 in gaps):
            continue
        top = fp.p(th, overhang + 0.06, z_e + 0.1)
        length = rng.uniform(0.6, 1.5)
        n_c = int(length / 0.14)
        for c in range(n_c):
            f = c / max(n_c - 1, 1)
            q = top + fp.n(th) * (0.04 + 0.03 * math.sin(c)) + fp.t(th) * (0.06 * math.sin(c * 1.7 + k)) \
                - Vector((0, 0, length * f))
            vk.leaf_card(g, q, (fp.n(th) + vk.vc.rand_unit(rng) * 0.35).normalized(), rng.uniform(0.3, 0.4),
                         kit.m("ivy"), rng, bend=0.15 + 0.3 * f, ao=lerp(0.85, 0.6, f), flutter=0.8,
                         up_hint=Vector((0, 0, 1)))
    meta["footprint"] = round(max(a, b) + 0.35, 3)
    meta["eave"] = round(z_e, 3)  # height of the thatch lip at the eave radius (a, b)
    kit.meta = meta
    kit.shape = {"a": a, "b": b, "A": A, "B": B, "z_e": z_e}
    return kit


def from_godot(v):
    return Vector((v[0], -v[2], v[1]))


HANGING = {"ivy", "herbs_dry", "gourd", "rope", "ribbon"}


def compose(asset_id, parts):
    """One building from several roundhouses: parts = [(kit, offset, angle)], the first at the origin.
    Walls, floors, posts and the clutter at their feet inside another part's wall ellipse are dropped
    (the buildings open into each other), as are eave hangings under another part's roof; the living
    roofs simply run into each other like two merging hillocks."""
    # premium buildings: the out kit keeps its parts (it bakes its AO on export, over the joined house), the roofs get a real junction (kit_hut.Junction)
    out = kit_hut.HutKit(asset_id, parts[0][0].ao_samples)
    g = out.geo
    xf = []
    for kit, off, ang in parts:
        R = vk.Matrix.Rotation(ang, 3, "Z")
        xf.append((R, off, kit.shape))
    junction = kit_hut.Junction([(kit.shape.get("roof"), R, off) for (kit, off, ang), (R, _, _) in zip(parts, xf)])

    def inside(c, k, grow=0.0, use_roof=False):
        R, off, sh = xf[k]
        q = R.transposed() @ (c - off)
        a, b = (sh["A"], sh["B"]) if use_roof else (sh["a"] * 0.97, sh["b"] * 0.97)
        return (q.x / (a + grow)) ** 2 + (q.y / (b + grow)) ** 2 < 1.0

    meta = {"doors": [], "lights": [], "lanterns": [], "windows": [], "chimneys": []}
    for pi, (kit, off, ang) in enumerate(parts):
        R = xf[pi][0]
        src = kit.geo
        base = len(g.co)
        ends = [q[1] for q in kit.parts[1:]] + [len(src.faces)]
        on_roof = set()
        for (name, f0), f1 in zip(kit.parts, ends):
            if name in kit_hut.ROOF_PARTS:
                for f in src.faces[f0:f1]:
                    on_roof.update(f)
        for vi, (co, no, uv, col) in enumerate(zip(src.co, src.no, src.uv, src.col)):
            q = R @ co + off
            g.vert(q + Vector((0, 0, junction.lift(pi, q))) if vi in on_roof else q, R @ no, uv, col)
        for (name, f0), f1 in zip(kit.parts, ends):
            out.part(name)
            for f, m in zip(src.faces[f0:f1], src.fmat[f0:f1]):
                c = sum((g.co[base + i] for i in f), Vector((0, 0, 0))) / len(f)
                drop = False
                for qk in range(len(parts)):
                    if qk == pi:
                        continue
                    z_e = xf[qk][2]["z_e"]
                    if c.z < z_e + 0.25 and inside(c, qk):
                        drop = True
                    elif vk.SURFACES[m] in HANGING and c.z < z_e + 0.6 and inside(c, qk, use_roof=True):
                        drop = True
                    elif name in kit_hut.ROOF_PARTS and junction.under(qk, c):
                        drop = True
                    elif name == "turf_cards" and c.z < z_e + 0.9 and inside(c, qk, 0.7, use_roof=True):
                        drop = True
                if not drop:
                    g.face(tuple(base + i for i in f), m)

        def moved(v):
            return vk.to_godot(R @ from_godot(v) + off)

        def free(v, grow=0.0):
            p = R @ from_godot(v) + off
            return not any(inside(p, qk, grow, use_roof=True) for qk in range(len(parts)) if qk != pi)
        km = kit.meta
        meta["doors"] += [{"pos": moved(d["pos"]), "out": vk.to_godot(R @ from_godot(d["out"]))}
                          for d in km.get("doors", []) if free(d["pos"])]
        meta["windows"] += [{"pos": moved(w["pos"]), "out": vk.to_godot(R @ from_godot(w["out"]))}
                            for w in km.get("windows", []) if free(w["pos"], 0.3)]
        meta["lanterns"] += [moved(l) for l in km.get("lanterns", []) if free(l)]
        meta["lights"] += [{"pos": moved(l["pos"]), "kind": l["kind"]} for l in km.get("lights", [])]
        if "chimney" in km:
            meta["chimneys"].append(moved(km["chimney"]))
        if "porch" in km:
            meta["porch"] = [moved(p) for p in km["porch"]]
    first = parts[0][0].meta
    if meta["chimneys"]:
        meta["chimney"] = meta["chimneys"][0]
    if any("stage" in k.meta for k, _, _ in parts):
        meta["stage"] = parts[0][0].meta.get("stage")
    meta["wall"] = first["wall"]
    meta["eave"] = first["eave"]
    meta["height"] = max(k.meta["height"] for k, _, _ in parts)
    # extent of the union (roofs) and the platform: an ellipse round the walls' union plus a metre
    lo = Vector((1e9, 1e9))
    hi = Vector((-1e9, -1e9))
    for R, off, sh in xf:
        for k in range(64):
            t = 2 * math.pi * k / 64
            p = R @ Vector((math.cos(t) * (sh["a"] + 1.0), math.sin(t) * (sh["b"] + 1.0), 0)) + off
            lo = Vector((min(lo.x, p.x), min(lo.y, p.y)))
            hi = Vector((max(hi.x, p.x), max(hi.y, p.y)))
    c = (lo + hi) * 0.5
    ext = (hi - lo) * 0.5 * 1.05
    meta["plat"] = {"x": round(c.x, 3), "z": round(-c.y, 3), "a": round(ext.x, 3), "b": round(ext.y, 3)}
    meta["radius"] = round(max(off.length + max(sh["A"], sh["B"]) for _, off, sh in xf), 3)
    meta["a"] = first["a"]
    meta["b"] = first["b"]
    # each dome's centre (Godot local x, z) and wall radius: the village keeps clutter out of them
    meta["parts"] = [[round(off.x, 3), round(-off.y, 3), round(max(sh["a"], sh["b"]), 3)] for _, off, sh in xf]
    meta["footprint"] = round(max(off.length + max(sh["a"], sh["b"]) for _, off, sh in xf) + 0.35, 3)
    out.meta = meta
    out.shape = parts[0][0].shape
    if parts[0][0].meta.get("stage", "") in ("", "roof") and all(k.shape.get("roof") for k, _, _ in parts) and not parts[0][0].meta.get("far"):
        out.part("valley")
        junction.valleys(out, parts)
    return out


def _sid(asset_id, stage):
    return asset_id if stage is None else "%s_s%d" % (asset_id, stage)


def _house(far):
    """premium buildings: the round house's builder, near or far (the working notes)."""
    return kit_hut.build_far if far else kit_hut.build


def hut_small(stage=None, far=False):
    return _house(far)(_sid("hut_small", stage) + ("_far" if far else ""), 2.35, 2.35, 2.05, 2.1, 0.55, [(math.pi / 2, DOOR_W)], seed=3,
                       banner_cells=(0,), windows=(-0.25, -math.pi / 2 - 0.4), trim_row=0, herbs=2, stage=stage)


def hut_medium(stage=None, seed=7, far=False):
    return _house(far)(_sid("hut_medium", stage) + ("_far" if far else ""), 2.95, 2.95, 2.15, 2.5, 0.54, [(math.pi / 2, DOOR_W)], seed=seed,
                       banner_cells=(1,), windows=(-0.2, math.pi + 0.2, -math.pi / 2), trim_row=1, stage=stage)


def medium_variant(seed):
    """hut_medium with another seed: for the rig's variant grid (premium buildings)."""
    return hut_medium(None, seed)


def hut_large(stage=None, far=False):
    return _house(far)(_sid("hut_large", stage) + ("_far" if far else ""), 3.6, 3.6, 2.25, 2.95, 0.7, [(math.pi / 2, DOOR_W + 0.1)], seed=13,
                       banner_cells=(2,), windows=(-0.15, math.pi + 0.15, -math.pi / 2), trim_row=3, painted=False,
                       stage=stage)


def hall(stage=None, far=False):
    a, b = 6.4, 3.6
    doors = []
    for x in (-2.5, 2.5):
        th = math.acos(x / a)
        doors.append((th, DOOR_W + 0.2))
    return _house(far)(_sid("hall", stage) + ("_far" if far else ""), a, b, 2.4, 2.9, 0.8, doors, seed=21, banner_cells=(0, 3),
                       ribs=(-3.6, -1.2, 1.2, 3.6), windows=(0.0, math.pi, math.pi / 2, -0.6, -math.pi + 0.6),
                       trim_row=0, herbs=2, stage=stage)


def hut_double(stage=None, far=False):
    """Two living domes grown together, a door in each."""
    a = _house(far)("hut_double", 2.95, 2.95, 2.15, 2.45, 0.62, [(math.pi / 2, DOOR_W)], seed=17,
                    banner_cells=(1,), windows=(math.pi + 0.35, -math.pi / 2 - 0.3), trim_row=1, stage=stage)
    b = _house(far)("hut_double_b", 2.2, 2.2, 2.0, 1.95, 0.52, [(math.pi / 2, DOOR_W)], seed=19,
                    banner_cells=(3,), windows=(-0.3, -math.pi / 2 + 0.2), trim_row=2, lanterns_per_door=1,
                    herbs=2, painted=False, stage=stage)
    return compose(_sid("hut_double", stage) + ("_far" if far else ""), [(a, Vector((0, 0, 0)), 0.0), (b, Vector((4.0, -0.7, 0)), 0.12)])


def hut_annex(stage=None, far=False):
    """A large hut with a small windowed annex dome behind one shoulder (a store room)."""
    a = _house(far)("hut_annex", 3.4, 3.4, 2.2, 2.75, 0.66, [(math.pi / 2, DOOR_W + 0.05)], seed=23,
                    banner_cells=(2,), windows=(-0.1, math.pi + 0.5), trim_row=3, stage=stage)
    b = _house(far)("hut_annex_b", 1.8, 1.8, 1.85, 1.6, 0.45, [], seed=29, windows=(math.pi + 0.2,),
                    painted=False, herbs=0, stage=stage)
    return compose(_sid("hut_annex", stage) + ("_far" if far else ""), [(a, Vector((0, 0, 0)), 0.0), (b, Vector((-3.25, -2.4, 0)), 0.0)])


def hut_porch(stage=None, far=False):
    """A round hut with a cloth canopy on carved posts over the doorstep."""
    kit = _house(far)(_sid("hut_porch", stage) + ("_far" if far else ""), 3.15, 3.15, 2.2, 2.6, 0.64, [(math.pi / 2, DOOR_W)], seed=37,
                      banner_cells=(0,), windows=(-0.25, math.pi + 0.25, -math.pi / 2), trim_row=2, porch=True,
                      herbs=2, stage=stage)
    # the platform reaches out under the porch (Godot local: -z is the front)
    kit.meta["plat"] = {"x": 0.0, "z": -0.95, "a": 4.15, "b": 5.1}
    return kit


def storehouse(far=False):
    """A long, low woven store under a golden straw roof, sacks and baskets by its wide door."""
    kit = _house(far)("storehouse" + ("_far" if far else ""), 2.85, 1.9, 1.7, 1.45, 0.5, [(math.pi / 2, 1.4)], seed=41, banner_cells=(2,),
                      roof="thatch", wall="wattle", herbs=0, lanterns_per_door=1, ribs=(-1.2, 0.0, 1.2))
    if far:
        kit.meta["plat"] = {"x": 0.0, "z": -0.45, "a": 3.85, "b": 3.15}
        return kit
    kit.part("sacks")
    g = kit.geo
    rng = random.Random(43)
    for k, (x, y) in enumerate([(-1.45, 2.45), (-1.1, 2.75), (-1.75, 2.85), (1.35, 2.5), (1.65, 2.8)]):
        if k < 3:
            vk.sack(g, kit, Vector((x, y, -0.02)), rng, height=rng.uniform(0.5, 0.62), radius=rng.uniform(0.2, 0.25))
        else:
            vk.basket(g, kit, Vector((x, y, -0.02)), rng, radius=0.27, height=0.36,
                      filled=("clay" if k == 3 else "herbs", (1.2, 0.95, 0.4) if k == 3 else (0.7, 0.75, 0.5)))
    vk.sack(g, kit, Vector((-1.35, 2.65, 0.5)), rng, height=0.42, radius=0.2, tint=(0.85, 0.78, 0.62))
    kit.meta["plat"] = {"x": 0.0, "z": -0.45, "a": 3.85, "b": 3.15}
    return kit


BUILDERS = {"hut_small": hut_small, "hut_medium": hut_medium, "hut_large": hut_large, "hall": hall,
            "hut_double": hut_double, "hut_annex": hut_annex, "hut_porch": hut_porch, "storehouse": storehouse}
## Homes built in stages as the village grows (Milestone 6): <id>_s0..s3 (STAGES), see roundhouse().
STAGED = ["hut_small", "hut_medium", "hut_large", "hut_porch", "hut_double", "hut_annex", "hall"]

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    jobs = []  # (export id, builder, stage)
    for i in argv or list(BUILDERS) + ["stages"]:
        if i == "stages":
            jobs += [("%s_s%d" % (h, k), BUILDERS[h], k) for h in STAGED for k in range(len(STAGES))]
        elif "_s" in i and i.rsplit("_s", 1)[0] in STAGED:
            h, k = i.rsplit("_s", 1)
            jobs.append((i, BUILDERS[h], int(k)))
        else:
            jobs.append((i, BUILDERS[i], None))
    vk.vc.reset()
    meta = {}
    for i, fn, k in jobs:
        kit = fn() if k is None else fn(k)
        meta[i] = kit.export()
    vk.write_meta(meta)
