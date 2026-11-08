"""Skin weights of the deer as a function of position, so every LOD gets them from the same rule, and CPU skinning that does what the shader does.

A vertex's bones are the ones nearest to it among the parts it lies on: each bone's score falls with its distance from the vertex and with how much further the bone's part's surface is
than the nearest part's (deer_sculpt.parts), so a thigh never pulls on the belly beyond the crease and the two legs never mix.
"""
import numpy as np

import deer_rig as R
import deer_sculpt as S

PART_BONES = {
    "torso": ["root", "pelvis", "spine1", "spine2"],
    "neck": ["spine2", "neck1", "neck2", "neck3"],
    "head": ["neck3", "head", "jaw"],
    "tail": ["pelvis", "tail1", "tail2"],
    "fore.R": ["scap.R", "hum.R", "rad.R", "can.R", "fhoof.R"],
    "fore.L": ["scap.L", "hum.L", "rad.L", "can.L", "fhoof.L"],
    "hind.R": ["fem.R", "tib.R", "met.R", "hhoof.R"],
    "hind.L": ["fem.L", "tib.L", "met.L", "hhoof.L"],
    "ear.R": ["ear.R"],
    "ear.L": ["ear.L"],
    "antler": ["head"],
}
# How far a part's influence reaches past the nearest part's surface (m), and how hard the score falls with distance
SOFT = {"torso": 0.03, "neck": 0.05, "head": 0.016, "tail": 0.012, "fore.R": 0.022, "fore.L": 0.022, "hind.R": 0.03, "hind.L": 0.03, "ear.R": 0.01, "ear.L": 0.01, "antler": 0.008}
POWER = 4.0


def _seg_dist(P, a, b):
    ab = b - a
    t = np.clip(((P - a) @ ab) / max(float(ab @ ab), 1e-9), 0.0, 1.0)
    d = P - a - t[:, None] * ab
    return np.sqrt((d * d).sum(1)), t


def weights(V):
    """(N, 3) rest positions -> bones (N, 4), weights (N, 4)."""
    P = np.asarray(V, np.float32)
    pt = S.parts(P)
    dmin = np.min(np.stack(list(pt.values()), 1), 1)
    n = len(P)
    scores = np.zeros((n, R.NB), np.float64)
    for part, bones in PART_BONES.items():
        if part not in pt:
            continue
        fall = np.exp(-np.maximum(pt[part] - dmin, 0.0) / SOFT[part])
        for b in bones:
            i = R.IDX[b]
            d, _ = _seg_dist(P, R.HEADS[i].astype(np.float32), R.TAILS[i].astype(np.float32))
            s = (1.0 / (d + 0.012)) ** POWER * fall
            scores[:, i] = np.maximum(scores[:, i], s)
    # The croup above the hip joint is the pelvis's: a thigh swung far forward in the gallop's gather dragged it into a bulge (most on the stag). Fades in over 10 cm above the joint.
    for side in (("R", "L") if S.VARIANT == "stag" else ()):  # (the stag only so far: the doe and fawn weren't seen to bulge)
        i = R.IDX["fem." + side]
        hz = float(R.HEADS[i][2])
        k = 0.3 + 0.7 * np.clip((hz + 0.02 - P[:, 2]) / 0.1, 0.0, 1.0)
        scores[:, i] *= k
    # The jaw takes only what's below the mouth line, the skull the rest
    jaw_i, head_i = R.IDX["jaw"], R.IDX["head"]
    a = np.array((R.Yd(1150), R.Zd(178)))
    b = np.array((R.Yd(1304), R.Zd(167)))
    e = b - a
    Pd = S.head_space(P)  # (the jaw line is on the doe's head)
    rel = Pd[:, 1:3] - a
    below = (rel[:, 0] * e[1] - rel[:, 1] * e[0]) / np.linalg.norm(e)  # positive below the line
    k = np.clip(below / 0.012 + 0.5, 0.0, 1.0)
    in_front = np.clip((Pd[:, 1] - R.Yd(1140)) / 0.04, 0.0, 1.0)
    head_like = scores[:, jaw_i] + scores[:, head_i]
    scores[:, jaw_i] = head_like * k * in_front
    scores[:, head_i] = head_like * (1.0 - k * in_front)
    # antlers are bone: all head, whatever's near
    if "antler" in pt:
        ant = pt["antler"] < dmin + 0.002
        scores[ant] = 0.0
        scores[ant, head_i] = 1.0
    # the top four
    order = np.argsort(-scores, axis=1)[:, :4]
    top = np.take_along_axis(scores, order, 1)
    # thin the weak ones so a bone doesn't pull a far vertex by a hair
    top = np.where(top < top[:, :1] * 0.02, 0.0, top)
    top /= np.maximum(top.sum(1, keepdims=True), 1e-12)
    return order, top


def skin(V, bones, wts, solved):
    """Linear blend skinning, as the shader does it."""
    X = np.asarray(V, np.float64)
    out = np.zeros_like(X)
    for k in range(4):
        b = bones[:, k]
        w = wts[:, k:k + 1]
        out += w * (np.einsum("nij,nj->ni", solved.W[b], X - R.HEADS[b]) + solved.H[b])
    return out
