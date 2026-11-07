"""Liora's staff (2026-11-07, for the Meshy Liora; meshy_liora.py moves it onto her resting hand): as in her portrait, a
staff of three strands of wood twisted round each other, opening at the top into carved branch prongs that hold a cut amber
crystal (the ember: `StaffTip`), two green leaves cupping it, carved collars and leather bands, a long wrapped grip, and a
charm of amber and wooden beads with a dry leaf on a cord (`StaffCharm`).

Built in the holding pose of hero_dims (D.STAFF_BOTTOM along D.STAFF_AXIS, the grip at D.GRIP), with the heroine's
materials (wood, carving, wrap, leather, leaf, amber, ember: src/heroine/heroine_looks.gd)."""
import math

import numpy as np

import hero_dims as D
import hero_geo as G
import hero_mesh as M

TAU = 2 * math.pi
SHAFT = 1.72        # where the strands open into the crown (m from the foot, along the axis)
CRYSTAL_S = 1.925   # the crystal's girdle
STRAND_R = 0.0094
STRAND_OFF = 0.0108


def frame():
    A = D.STAFF_AXIS
    e1 = D.norm(np.cross(A, (0, 1, 0)))
    e2 = np.cross(A, e1)
    return A, e1, e2


def charm_top():
    A, e1, e2 = frame()
    return D.STAFF_BOTTOM + A * (SHAFT - 0.07) + e2 * 0.026


def _strands(wood, B, A, e1, e2):
    n = 140
    s = np.linspace(0.004, SHAFT + 0.03, n)
    swell = G.ss(1.40, SHAFT, s)
    for i in range(3):
        # a slow, slightly uneven twist, like a grown vine rather than a lathe
        th = TAU * s / 0.30 + TAU * i / 3 + 0.35 * np.sin(s * 7.0 + i)
        off = STRAND_OFF * G.ss(0.0, 0.08, s) * (1.0 + 0.35 * swell)
        c = B + np.outer(s, A) + (np.outer(np.cos(th), e1) + np.outer(np.sin(th), e2)) * off[:, None]
        rad = STRAND_R * (0.80 + 0.20 * G.ss(0.0, 0.1, s)) * (1.0 + 0.16 * swell) * (1.0 + 0.06 * np.sin(s * 23.0 + i * 2))
        verts, faces, uv = M.tube(c, rad, 9, cap0=True, v_scale=1 / 0.45)
        sides = 10
        ao = np.concatenate([np.repeat(0.84 + 0.1 * G.ss(0.0, 0.2, s), sides), [0.8]])
        cen = np.repeat(B + np.outer(s, A), sides, axis=0)
        strand_c = np.repeat(c, sides, axis=0)
        vv = verts[:-1]
        out_c = vv - strand_c
        to_ax = cen - strand_c
        face_ax = np.einsum("ij,ij->i", out_c, to_ax) / np.maximum(np.linalg.norm(out_c, axis=1) * np.linalg.norm(to_ax, axis=1), 1e-9)
        ao[:-1] *= 0.5 + 0.5 * G.ss(0.85, 0.05, face_ax)
        wood.add(verts, faces, uv * [0.35, 1], None, G._cols(len(verts), ao=ao))


def _crown(wood, B, A, e1, e2):
    """Five gnarled prongs out of the strands, up round the crystal, their tips curling out; a smaller one between
    each pair, and knots where they leave the shaft."""
    for k in range(5):
        a = math.radians(18 + 72 * k + 9 * math.sin(k * 2.3))
        d = e1 * math.cos(a) + e2 * math.sin(a)
        tw = D.norm(np.cross(A, d))
        h = 0.012 * math.sin(k * 1.7)
        ctrl = [B + A * (SHAFT - 0.06) + d * 0.012,
                B + A * (SHAFT + 0.02 + h) + d * 0.032 + tw * 0.006,
                B + A * (SHAFT + 0.09 + h) + d * 0.044 + tw * 0.008,
                B + A * (SHAFT + 0.150 + h) + d * 0.040,
                B + A * (SHAFT + 0.196 + h) + d * 0.050 - tw * 0.006,
                B + A * (SHAFT + 0.215 + h) + d * 0.066 - tw * 0.004]
        path = G.catmull(ctrl, 30)
        rad = np.linspace(0.0118, 0.0028, 30) * (1.0 + 0.12 * np.sin(np.linspace(0, 9, 30) + k))
        verts, faces, uv = M.tube(path, rad, 8, cap1=True, v_scale=1 / 0.45)
        wood.add(verts, faces, uv * [0.35, 1], None, G._cols(len(verts), ao=np.linspace(0.8, 1.0, len(verts))))
        # a short twig between this prong and the next
        a2 = a + math.radians(36)
        d2 = e1 * math.cos(a2) + e2 * math.sin(a2)
        ctrl = [B + A * (SHAFT + 0.01) + d2 * 0.018,
                B + A * (SHAFT + 0.05) + d2 * 0.034,
                B + A * (SHAFT + 0.085) + d2 * 0.05 + A * 0.004]
        path = G.catmull(ctrl, 12)
        verts, faces, uv = M.tube(path, np.linspace(0.0062, 0.0018, 12), 6, cap1=True, v_scale=1 / 0.45)
        wood.add(verts, faces, uv * [0.35, 1], None, G._cols(len(verts), ao=0.92))


def staff_parts():
    A, e1, e2 = frame()
    B = D.STAFF_BOTTOM
    grip_s = float(np.dot(D.GRIP - B, A))
    out = []
    wood = M.Part("staff", "wood")
    _strands(wood, B, A, e1, e2)
    _crown(wood, B, A, e1, e2)
    wood.weights["Staff"] = np.ones(wood.n)
    out.append(wood)
    # a green stem from the heart of the crown up to the crystal
    stem = M.Part("staff_stem", "leaf")
    path = G.catmull([B + A * (SHAFT + 0.02), B + A * (SHAFT + 0.09) + e2 * 0.004, B + A * (CRYSTAL_S - 0.05)], 10)
    verts, faces, uv = M.tube(path, np.linspace(0.0062, 0.0042, 10), 6, v_scale=0.0)
    uv[:] = (0.25, 0.70)
    stem.add(verts, faces, uv, None, G._cols(len(verts), ao=0.9))
    stem.weights["Staff"] = np.ones(stem.n)
    out.append(stem)
    # carved collars where the strands are bound (wood_carving.png), swelling as if turned
    carve = M.Part("staff_carving", "carving")
    for s0, s1 in ((1.20, 1.33), (0.60, 0.69), (SHAFT - 0.10, SHAFT - 0.045)):
        path = np.array([B + A * (s0 + (s1 - s0) * k / 6) for k in range(7)])
        rad = 0.0215 + 0.0018 * np.sin(np.linspace(0.0, math.pi, 7))
        if s0 > 1.5:
            rad = rad * 1.12
        verts, faces, uv = M.tube(path, rad, 16, v_scale=1 / 0.11)
        carve.add(verts, faces, uv * [2.0, 1.0], None, G._cols(len(verts), ao=0.95))
    carve.weights["Staff"] = np.ones(carve.n)
    out.append(carve)
    # the grip: a long criss-cross leather wrap, and thin bands
    lea = M.Part("staff_wrap", "wrap")
    s0, s1 = grip_s - 0.17, grip_s + 0.11
    path = np.array([B + A * (s0 + (s1 - s0) * k / 10) for k in range(11)])
    verts, faces, uv = M.tube(path, 0.0205, 14, v_scale=1 / 0.06)
    lea.add(verts, faces, uv, None, G._cols(len(verts), ao=0.85))
    lea.weights["Staff"] = np.ones(lea.n)
    out.append(lea)
    bands = M.Part("staff_bands", "leather")
    for s0, s1, r in ((grip_s - 0.182, grip_s - 0.168, 0.0216), (grip_s + 0.108, grip_s + 0.122, 0.0214),
                      (0.594, 0.604, 0.0222), (0.686, 0.696, 0.0222), (1.195, 1.205, 0.0222), (1.325, 1.335, 0.0222),
                      (1.46, 1.48, 0.0222)):
        path = np.array([B + A * (s0 + (s1 - s0) * k / 2) for k in range(3)])
        verts, faces, uv = M.tube(path, r, 12, v_scale=1 / 0.06)
        bands.add(verts, faces, uv, None, G._cols(len(verts), ao=0.85))
    bands.weights["Staff"] = np.ones(bands.n)
    out.append(bands)
    # the ember crystal: long and pointed, held in the prongs
    gem = M.Part("staff_ember", "ember")
    verts, faces = G.crystal(B + A * CRYSTAL_S, A, 0.031, 0.056, 0.098, 9)
    hh = (verts - (B + A * CRYSTAL_S)) @ A
    gem.add(verts, faces, np.stack([np.zeros(len(verts)), (hh + 0.056) / 0.154], 1), None, G._cols(len(verts), b=1.0))
    gem.flat = True
    gem.weights["Staff"] = np.ones(gem.n)
    out.append(gem)
    # two leaves cupping it, and two small ones low on the crown
    lv = M.Part("staff_leaves", "leaf")
    for sgn, s_, size, lean in ((1, SHAFT + 0.07, (0.10, 0.215), 0.42), (-1, SHAFT + 0.07, (0.10, 0.215), 0.42),
                                (1, SHAFT - 0.03, (0.05, 0.10), 0.9), (-1, SHAFT - 0.02, (0.05, 0.10), 0.9)):
        side = e1 if size[0] > 0.07 else e2
        base = B + A * s_ + side * sgn * 0.026
        up = D.norm(A + side * sgn * lean)
        nd = D.norm(-side * sgn * 0.6 + (e2 if side is e1 else e1) * 0.8)
        nd = D.norm(nd - up * np.dot(nd, up))
        right = np.cross(up, nd)
        verts, faces, uv = G.card(base, right, up, size[0], size[1], "leaf_a" if sgn > 0 else "leaf_b", bend=0.05 * size[1] / 0.2,
                                  rows=7, cols=3, fold=0.16)
        lv.add(verts, faces, uv, None, G._cols(len(verts), sway=np.linspace(0, 1, len(verts)) * 0.3, ao=1.0))
    lv.weights["Staff"] = np.ones(lv.n)
    out.append(lv)
    # the charm: a cord from under the crown, amber and wooden beads, a dry golden leaf
    top = charm_top()
    cord = np.array([top - np.array([0, 0, 0.20 * k / 10]) + e2 * 0.004 * k / 10 for k in range(11)])
    verts, faces, uv = M.tube(cord, 0.0017, 5, v_scale=1 / 0.05)
    ch = M.Part("charm_cord", "leather")
    ch.add(verts, faces, uv, None, G._cols(len(verts), sway=1.0, ao=0.9))
    ch.weights["StaffCharm"] = np.ones(ch.n)
    out.append(ch)
    beads = M.Part("charm_beads", "wood")
    amb = M.Part("charm_amber", "amber")
    for z, r, kind in ((0.034, 0.0105, "amber"), (0.060, 0.0136, "amber"), (0.086, 0.0068, "wood"), (0.104, 0.0108, "wood"),
                       (0.126, 0.0092, "amber"), (0.148, 0.0064, "wood"), (0.166, 0.0115, "amber")):
        c = cord[0] - np.array([0, 0, z])
        verts, faces = G.sphere(c, r, 12, 7, scale=(1, 1, 0.88))
        tgt = amb if kind == "amber" else beads
        tgt.add(verts, faces, np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1), None, G._cols(len(verts), sway=1.0, b=0.6))
    beads.weights["StaffCharm"] = np.ones(beads.n)
    amb.weights["StaffCharm"] = np.ones(amb.n)
    out += [beads, amb]
    dl = M.Part("charm_leaf", "leaf")
    verts, faces, uv = G.card(cord[-1] + np.array([0, 0, 0.004]), e1, np.array([0, 0, -1.0]), 0.038, 0.06, "leaf_dry",
                              bend=0.004, rows=3, cols=3, fold=0.12)
    dl.add(verts, faces, uv, None, G._cols(len(verts), sway=1.0, ao=1.0))
    dl.weights["StaffCharm"] = np.ones(dl.n)
    out.append(dl)
    # amber beads strung round the crown's base, as in the portrait
    ring = M.Part("crown_beads", "amber")
    for k in range(9):
        a = TAU * k / 9 + 0.2
        c = B + A * (SHAFT - 0.035 + 0.006 * math.sin(k * 1.9)) + (e1 * math.cos(a) + e2 * math.sin(a)) * 0.029
        verts, faces = G.sphere(c, 0.0068 if k % 2 else 0.0058, 10, 6)
        ring.add(verts, faces, np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1), None, G._cols(len(verts), b=0.6))
    ring.weights["Staff"] = np.ones(ring.n)
    out.append(ring)
    return out
