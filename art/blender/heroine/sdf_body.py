"""The heroine's skin as signed distance fields, meshed with marching cubes.

Run with any Python that has numpy, from the repo root (Blender's own works, numpy is all it needs):
    python art/blender/heroine/sdf_body.py [part ...]
Parts: head (head, neck, chest and shoulders), arm_r, arm_l, foot_r, foot_l. Writes
art/work/heroine/<part>.npz (verts, faces) in Blender space (see hero_dims.py). build.py decimates,
rigs and textures them.

The shapes are smooth unions of ellipsoids and round cones (I. Quilez's formulas). Each part is
sampled on its own grid (finer on the face); the grid seams fall where the robe or the bracers cover
them. Coarse-to-fine: the field is evaluated exactly only in a narrow band around the surface.
"""
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hero_dims as D  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "work", "heroine")


# --- SDF primitives (p: (N, 3)) ----------------------------------------------------------------

def _len(a):
    return np.sqrt(np.einsum("ij,ij->i", a, a))


def ell(p, c, r, R=None):
    """Ellipsoid (approximate distance), centre c, radii r, optional rotation R (local -> world)."""
    q = p - np.asarray(c)
    if R is not None:
        q = q @ np.asarray(R)  # world -> local (R orthonormal)
    q = q / np.asarray(r)
    k0 = _len(q)
    k1 = _len(q / np.asarray(r))
    return k0 * (k0 - 1.0) / np.maximum(k1, 1e-9)


def sphere(p, c, r):
    return _len(p - np.asarray(c)) - r


def cone(p, a, b, r1, r2):
    """Round cone from a (radius r1) to b (radius r2), exact."""
    a = np.asarray(a, dtype=np.float64)
    b = np.asarray(b, dtype=np.float64)
    ba = b - a
    l2 = ba @ ba
    rr = r1 - r2
    a2 = l2 - rr * rr
    il2 = 1.0 / l2
    pa = p - a
    y = pa @ ba
    z = y - l2
    w = pa * l2 - np.outer(y, ba)
    x2 = np.einsum("ij,ij->i", w, w)
    y2 = y * y * l2
    z2 = z * z * l2
    k = np.sign(rr) * rr * rr * x2
    d3 = (np.sqrt(np.maximum(x2 * a2 * il2, 0.0)) + y * rr) * il2 - r1
    d1 = np.sqrt(x2 + z2) * il2 - r2
    d2 = np.sqrt(x2 + y2) * il2 - r1
    return np.where(np.sign(z) * a2 * z2 > k, d1, np.where(np.sign(y) * a2 * y2 < k, d2, d3))


def rbox(p, c, half, R, r):
    """Rounded box: centre, half extents, rotation (columns = local axes in world), rounding."""
    q = (p - np.asarray(c)) @ np.asarray(R)
    q = np.abs(q) - (np.asarray(half) - r)
    return _len(np.maximum(q, 0.0)) + np.minimum(np.max(q, axis=1), 0.0) - r


def smin(a, b, k):
    if k <= 0:
        return np.minimum(a, b)
    h = np.maximum(k - np.abs(a - b), 0.0) / k
    return np.minimum(a, b) - h * h * k * 0.25


def smax(a, b, k):
    return -smin(-a, -b, k)


def frame(f, n):
    """Columns: t (side), f (forward), n (normal) -> 3x3 rotation with local x=t, y=f, z=n."""
    f = D.norm(f)
    n = D.norm(n - f * np.dot(n, f))
    t = np.cross(f, n)
    return np.stack([t, f, n], axis=1)


# --- The head, neck, chest and shoulders ---------------------------------------------------------

# The lower face is lifted to match the painted face texture (heroine_face_front.png): its mouth,
# nose and chin sit a little higher than the primitives below were first placed. FACE_LIFT maps
# height -> upward shift; the field is sampled at p - shift.
FACE_LIFT = ((1.44, 1.487, 1.5245, 1.554, 1.585), (0.0, 0.010, 0.0046, 0.0035, 0.0))


# The opening of the eye in her face's own terms: x from the opening's centre, z above its tilted centre line.
LID_X, LID_W = 0.0302, 0.0133
LID_UP, LID_LOW = 0.0059, 0.0028
EYE_Z = D.EYE[1][2]


def lid_centre(q):
    """Height of the corner line above the eye's centre at q (-1 = inner corner, +1 = outer)."""
    return -0.00285 + 0.00145 * q


def lid_coords(pm):
    q = (pm[:, 0] - LID_X) / LID_W
    return q, pm[:, 2] - EYE_Z - lid_centre(np.clip(q, -1.4, 1.4))


def sd_head(p):
    p0 = p
    p = p.copy()
    p[:, 2] -= np.interp(p[:, 2], *FACE_LIFT)
    x = p[:, 0]
    ax = np.abs(x)
    pm = p.copy()
    pm[:, 0] = ax  # mirrored copy for the symmetric features (defined on the +X side)

    # Skull, then the face as large planes: a mask from brow to chin, a muzzle around the mouth,
    # cheekbones and the corners of the jaw.
    d = ell(p, (0, -0.008, 1.618), (0.0720, 0.090, 0.086))
    d = smin(d, ell(p, (0, 0.030, 1.556), (0.0555, 0.056, 0.074), D.rot((1, 0, 0), 12)), 0.028)
    d = smin(d, ell(p, (0, 0.031, 1.633), (0.060, 0.055, 0.056)), 0.03)  # forehead
    d = smin(d, ell(p, (0, 0.052, 1.513), (0.029, 0.041, 0.031)), 0.02)
    d = smin(d, ell(pm, (0.037, 0.055, 1.545), (0.020, 0.021, 0.021)), 0.02)  # soft cheeks
    d = smin(d, ell(pm, (0.0390, 0.052, 1.574), (0.0225, 0.024, 0.0185), D.rot((0, 0, 1), -20)), 0.024)
    d = smin(d, sphere(pm, (0.0450, -0.004, 1.528), 0.0125), 0.03)
    d = smin(d, ell(pm, (0.0445, 0.048, 1.5660), (0.0195, 0.017, 0.0120), D.rot((0, 1, 0), -18)), 0.020)  # cheekbones
    d = smin(d, cone(pm, (0.0460, 0.000, 1.5235), (0.0175, 0.0705, 1.4905), 0.0105, 0.0085), 0.016)  # jawline
    d = smin(d, ell(p, (0, 0.036, 1.487), (0.028, 0.032, 0.011)), 0.015)  # under the chin
    d = smin(d, ell(p, (0, 0.078, 1.4895), (0.0165, 0.011, 0.0125)), 0.012)  # chin
    d = smax(d, -ell(pm, (0.090, 0.035, 1.612), (0.0165, 0.030, 0.028)), 0.03)  # temples
    d = smin(d, ell(pm, (0.027, 0.075, 1.6055), (0.022, 0.0085, 0.0080), D.rot((0, 0, 1), 4)), 0.012)  # brow

    # Eye sockets, the eyeball's bulge under the lids, and the almond openings.
    ex, ey, ez = D.EYE[1]
    d = smax(d, -ell(pm, (ex, ey + 0.0155, ez + 0.0008), (0.0165, 0.0100, 0.0112)), 0.006)
    d = smin(d, sphere(pm, (ex, ey, ez), D.EYE_R + 0.0013), 0.005)
    # M8: the almond opening measured from the painted eye (heroine_face_front.png): the upper lid covers the
    # top of the iris, the lower lid just touches its bottom, the outer corner sits higher than the inner one.
    lx, up = lid_coords(pm)
    lz = up / np.where(up > 0, LID_UP, LID_LOW)
    opening = (np.sqrt(lx * lx + lz * lz) - 1.0) * 0.0040
    opening = smax(opening, -(pm[:, 1] - ey - 0.004), 0.001)
    d = smax(d, -opening, 0.0009)
    # The upper lid's crease, a shallow groove following the lid's arc (the paint darkens it).
    cre = np.sqrt((lx * 0.86) ** 2 + (up / (LID_UP * 1.42)) ** 2) - 1.0
    d = d + 0.00065 * np.exp(-(cre / 0.075) ** 2) * (up > 0) * (pm[:, 1] > ey)

    # Nose: a broad base, the bridge, tip, wings and nostrils.
    d = smin(d, ell(p, (0, 0.086, 1.560), (0.014, 0.012, 0.020)), 0.010)
    d = smin(d, cone(p, (0, 0.0835, 1.596), (0, 0.0975, 1.5560), 0.0050, 0.0064), 0.010)
    d = smin(d, sphere(p, (0, 0.0985, 1.5505), 0.0080), 0.006)
    d = smin(d, sphere(pm, (0.0094, 0.0905, 1.5470), 0.0056), 0.0045)
    d = smax(d, -ell(pm, (0.0058, 0.0962, 1.5412), (0.0027, 0.0036, 0.0016), D.rot((0, 0, 1), 20)), 0.0016)

    # Mouth: full lips on the muzzle, the slit, its corners, the philtrum and the under-lip crease.
    d = smin(d, ell(p, (0, 0.0904, 1.5250), (0.0224, 0.0066, 0.0050), D.rot((1, 0, 0), -28)), 0.006)
    d = smin(d, ell(pm, (0.0050, 0.0921, 1.5262), (0.0080, 0.0046, 0.0036), D.rot((1, 0, 0), -28)), 0.004)
    d = smin(d, ell(p, (0, 0.0889, 1.5146), (0.0200, 0.0073, 0.0060), D.rot((1, 0, 0), 22)), 0.006)
    d = smax(d, -ell(p, (0, 0.0975, 1.5199), (0.0232, 0.0100, 0.0008)), 0.0011)
    d = smax(d, -sphere(pm, (0.0222, 0.0880, 1.5202), 0.0019), 0.0024)
    d = smax(d, -ell(p, (0, 0.0930, 1.5035), (0.012, 0.005, 0.0022)), 0.004)
    d = smax(d, -ell(p, (0, 0.0968, 1.5350), (0.0032, 0.0024, 0.0048)), 0.002)

    # Ears, tilted back, with a hollow bowl.
    er = D.rot((1, 0, 0), -14)
    d = smin(d, ell(pm, (0.0715, -0.006, 1.570), (0.0060, 0.0150, 0.0225), er), 0.005)
    d = smax(d, -ell(pm, (0.0770, -0.004, 1.572), (0.0032, 0.0100, 0.0155), er), 0.003)

    # Neck (a slight forward lean), trapezius slopes, collarbones, chest and shoulders.
    p = p0
    x = p[:, 0]
    ax = np.abs(x)
    pm = p.copy()
    pm[:, 0] = ax
    d = smin(d, cone(p, (0, -0.010, 1.520), (0, -0.012, 1.405), 0.0455, 0.054), 0.018)
    d = smin(d, cone(pm, (0.0, -0.035, 1.462), (0.135, -0.022, 1.412), 0.040, 0.030), 0.04)
    d = smin(d, ell(p, (0, -0.004, 1.305), (0.150, 0.094, 0.128)), 0.05)
    d = smin(d, cone(pm, (0.018, 0.048, 1.398), (0.150, 0.010, 1.425), 0.0075, 0.009), 0.012)
    d = smax(d, -ell(p, (0, 0.060, 1.398), (0.008, 0.005, 0.008)), 0.008)  # jugular notch
    d = smin(d, ell(pm, (0.050, 0.044, 1.258), (0.050, 0.044, 0.046)), 0.045)  # bust
    d = smin(d, ell(pm, (0.168, -0.008, 1.372), (0.046, 0.050, 0.062)), 0.035)  # deltoid
    s = D.SHOULDER[1]
    e = D.ELBOW[1]
    d = smin(d, cone(pm, s, s + (e - s) * 0.35, 0.040, 0.036), 0.03)
    # Cut under the bust and at the shoulders (inside the robe; the arm parts overlap from 0.15 m).
    d = smax(d, 1.175 - p[:, 2], 0.01)
    d = smax(d, ax - 0.170, 0.004)
    return d


# --- The body under the clothes ----------------------------------------------------------------

def sd_torso(p):
    """Neck to thighs, for fitting clothes (never meshed). Includes the bust, shoulders and hips."""
    ax = np.abs(p[:, 0])
    pm = p.copy()
    pm[:, 0] = ax
    d = cone(p, (0, -0.010, 1.52), (0, -0.012, 1.405), 0.0455, 0.054)
    d = smin(d, cone(pm, (0.0, -0.035, 1.462), (0.135, -0.022, 1.412), 0.040, 0.030), 0.04)
    d = smin(d, ell(p, (0, -0.004, 1.305), (0.150, 0.094, 0.128)), 0.05)
    d = smin(d, ell(p, (0, -0.006, 1.215), (0.128, 0.088, 0.13)), 0.05)
    d = smin(d, ell(pm, (0.050, 0.044, 1.258), (0.050, 0.044, 0.046)), 0.045)
    d = smin(d, ell(pm, (0.168, -0.008, 1.372), (0.046, 0.050, 0.062)), 0.035)
    d = smin(d, ell(p, (0, -0.006, 1.065), (0.112, 0.080, 0.11)), 0.06)
    d = smin(d, ell(p, (0, -0.014, 0.925), (0.162, 0.112, 0.125)), 0.06)
    d = smin(d, ell(pm, (0.088, 0.0, 0.80), (0.075, 0.080, 0.16)), 0.05)  # thighs
    return d


# --- Arms and hands ---------------------------------------------------------------------------

def _finger(d, p, base, dirs, lens, radii, k=0.004):
    a = np.asarray(base, dtype=np.float64)
    for i, (u, ln) in enumerate(zip(dirs, lens)):
        b = a + D.norm(u) * ln
        d = smin(d, cone(p, a, b, radii[i], radii[i + 1]), k if i == 0 else 0.002)
        a = b
    return d


def _curl(f, n, t, angles):
    """Directions of three phalanges flexed by cumulative angles (degrees) toward the palm."""
    out = []
    acc = 0.0
    for ang in angles:
        acc += ang
        out.append(D.rot(t, -acc) @ f)  # rotating f toward n around the thumb axis
    return out


def sd_arm(p, side):
    s = D.SHOULDER[side]
    e = D.ELBOW[side]
    w = D.WRIST[side]
    up = D.norm(e - s)
    fo = D.norm(w - e)
    pm = p.copy()
    if side < 0:
        pm[:, 0] = -pm[:, 0]  # deltoid and torso defined on +X
    d = ell(pm, (0.168, -0.008, 1.372), (0.046, 0.050, 0.062))
    d = smin(d, ell(p, (0, -0.004, 1.305), (0.150, 0.094, 0.128)), 0.05)
    # Upper arm: a tapered round cone, biceps in front, triceps behind.
    d = smin(d, cone(p, s, e, 0.038, 0.0285), 0.03)
    fwd = D.norm(np.array([0.0, 1.0, 0.0]) - up * up[1])
    d = smin(d, ell(p, s + (e - s) * 0.55 + fwd * 0.008, (0.0245, 0.0225, 0.07), frame(up, fwd)[:, [0, 2, 1]]), 0.02)
    # Elbow knob, then the forearm: muscle near the elbow, a flatter wrist.
    d = smin(d, sphere(p, e - fo * 0.006, 0.0275), 0.012)
    d = smin(d, cone(p, e, w, 0.0300, 0.0195), 0.015)
    d = smin(d, ell(p, e + (w - e) * 0.28, (0.0295, 0.0265, 0.075), frame(fo, (side, 0, 0))[:, [0, 2, 1]]), 0.025)
    H = D.HAND[side]
    f, n, t = H["f"], H["n"], H["t"]
    # Wrist and palm (a rounded box), the thenar pad under the thumb.
    pc = w + f * 0.046
    R = np.stack([t, f, n], axis=1)
    d = smin(d, ell(p, w + f * 0.004, (0.026, 0.012, 0.0175), R[:, [0, 1, 2]]), 0.012)
    d = smin(d, rbox(p, pc, (D.PALM_HALF[1], D.PALM_HALF[0], D.PALM_HALF[2]), R, 0.010), 0.012)
    d = smin(d, ell(p, w + f * 0.030 + t * 0.022 + n * 0.006, (0.014, 0.024, 0.012), R), 0.01)
    knuck = w + f * 0.086
    offs = [0.026, 0.0085, -0.0085, -0.025]
    lens = [(0.041, 0.025, 0.021), (0.046, 0.028, 0.022), (0.043, 0.027, 0.021), (0.033, 0.021, 0.019)]
    rads = [(0.0088, 0.0080, 0.0072, 0.0062), (0.0092, 0.0083, 0.0074, 0.0064),
            (0.0086, 0.0078, 0.0070, 0.0060), (0.0076, 0.0068, 0.0062, 0.0054)]
    pull = [-0.006, 0.0, -0.002, -0.008]  # knuckle line arcs back at the sides
    if side < 0:
        # Relaxed, softly curled fingers; the thumb rests along the index finger.
        curls = [(10, 16, 10), (14, 20, 12), (18, 22, 14), (22, 24, 14)]
        for i in range(4):
            spread = D.rot(n, (i - 1.5) * -3.0) @ f
            base = knuck + t * offs[i] + f * pull[i]
            d = _finger(d, p, base - f * 0.012, _curl(spread, n, t, curls[i]), lens[i], rads[i])
        tb = w + f * 0.018 + t * 0.020 + n * 0.006
        td = D.norm(f * 0.75 + t * 0.55 + n * 0.35)
        dirs = [td, D.norm(f * 0.9 + t * 0.25 + n * 0.45), D.norm(f * 0.85 + t * 0.1 + n * 0.55)]
        d = _finger(d, p, tb, dirs, (0.040, 0.031, 0.026), (0.0125, 0.0105, 0.0088, 0.0074), 0.01)
    else:
        # A fist around the staff: each finger wraps the shaft in a horizontal arc.
        c = D.GRIP
        ax = D.STAFF_AXIS
        rr = D.STAFF_R + 0.0082
        for i in range(4):
            h = offs[i] * 1.02
            base = knuck + t * offs[i] + f * pull[i]
            # From the knuckle, around the far side of the shaft and back toward the palm.
            cz = c + ax * h
            v0 = base - cz
            v0 = v0 - ax * np.dot(v0, ax)
            a0 = np.arctan2(np.dot(v0, np.cross(ax, n)), np.dot(v0, -n))
            pts = []
            for k, ang in enumerate((0.0, 75.0, 150.0, 210.0)):
                r = np.linalg.norm(v0) if k == 0 else rr + (0.0015 if k < 3 else 0.0)
                a = a0 + np.radians(ang) * (1 if np.dot(np.cross(v0, f), ax) < 0 else -1)
                pts.append(cz + (-n * np.cos(a) + np.cross(ax, n) * np.sin(a)) * r)
            pts[0] = base
            for k in range(3):
                d = smin(d, cone(p, pts[k] - (f * 0.012 if k == 0 else 0), pts[k + 1], rads[i][k], rads[i][k + 1]),
                         0.004 if k == 0 else 0.0018)
        # Thumb: from the ball of the thumb around the back of the shaft, over the index finger.
        tb = w + f * 0.022 + t * 0.020 - n * 0.002
        p1 = c + ax * 0.028 - n * 0.026 - f * 0.022
        p2 = c + ax * 0.034 - f * 0.026 + n * 0.004
        p3 = c + ax * 0.031 + n * 0.020 - f * 0.010
        for a, b, r1, r2 in ((tb, p1, 0.0125, 0.0105), (p1, p2, 0.0105, 0.0088), (p2, p3, 0.0088, 0.0074)):
            d = smin(d, cone(p, a, b, r1, r2), 0.006)
    # Cut at the shoulder, inside the robe's armhole (the head part covers the rest).
    d = smax(d, 0.150 - side * p[:, 0], 0.004)
    return d


# --- Feet --------------------------------------------------------------------------------------

def sd_foot(p, side):
    a = D.ANKLE[side]
    k = D.KNEE[side]
    yaw = D.rot((0, 0, 1), -side * D.FOOT_YAW)
    fw = yaw @ np.array([0, 1.0, 0])
    sd = yaw @ np.array([side, 0, 0])  # toward the little toe
    # The shin ends well under the robe (a longer one swung its cut top through the cloth mid-stride).
    d = cone(p, a + (k - a) * 0.58, a + (k - a) * 0.12, 0.042, 0.030)  # calf to ankle
    d = smin(d, ell(p, a + (k - a) * 0.50 - fw * 0.010, (0.042, 0.044, 0.062)), 0.04)  # calf muscle
    d = smin(d, sphere(p, a + sd * 0.016 - np.array([0, 0, 0.004]), 0.020), 0.012)  # outer ankle bone
    d = smin(d, sphere(p, a - sd * 0.014 + np.array([0, 0, 0.002]), 0.019), 0.012)
    heel = a - fw * 0.035 + np.array([0, 0, -0.045])
    d = smin(d, sphere(p, heel, 0.031), 0.02)
    ball = D.BALL[side] + np.array([0, 0, 0.012])
    d = smin(d, cone(p, heel + fw * 0.02 + np.array([0, 0, 0.012]), ball, 0.030, 0.026), 0.025)
    d = smin(d, ell(p, a + fw * 0.06 + np.array([0, 0, -0.03]), (0.034, 0.06, 0.026), yaw), 0.02)  # instep
    # Toes: big toe on the inside, four smaller ones fanning out.
    toes = [(-0.021, 0.056, 0.0108), (-0.002, 0.050, 0.0072), (0.0115, 0.044, 0.0068),
            (0.0235, 0.037, 0.0064), (0.0335, 0.028, 0.0060)]
    for ox, ln, r in toes:
        b = ball + sd * ox + fw * 0.004
        tip = b + fw * ln + np.array([0, 0, -0.006])
        d = smin(d, cone(p, b, tip, r * 1.05, r * 0.85), 0.0032)
    # Flatten the sole.
    d = smax(d, 0.0015 - p[:, 2], 0.004)
    d = smax(d, p[:, 2] - (a + (k - a) * 0.54)[2], 0.01)
    return d


# --- Clothing and hair shells ---------------------------------------------------------------------
# Offset surfaces of the body, clipped to the garment's region. build.py keeps only the faces on the
# offset surface (the clip walls go), so the garment edges follow the clip curves cleanly.

def _keep(*ds):
    out = ds[0]
    for d in ds[1:]:
        out = np.maximum(out, d)
    return out


def neck_hole(p, r, z0):
    rho = np.sqrt(p[:, 0] ** 2 + (p[:, 1] + 0.010) ** 2)
    return -np.maximum(rho - r, z0 - p[:, 2])  # >0 inside the hole (removed)


def v_neck(p, z_bottom, slope):
    w = slope * (p[:, 2] - z_bottom)
    return -np.maximum(np.abs(p[:, 0]) - w, -p[:, 1])  # >0 inside the V (removed)


AXIS_Y = -0.010  # the body's vertical axis (y) for azimuths


def azim(p):
    """Azimuth around the body axis: 0 = front (+Y), +pi/2 = her right (+X), +-pi = back."""
    return np.arctan2(p[:, 0], p[:, 1] - AXIS_Y)


def _ring(p, a, b):
    x = p[:, 0]
    y = p[:, 1] - AXIS_Y
    return np.sqrt((x / a) ** 2 + (y / b) ** 2)


def _ss(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def _ridge(x):
    """A fold's profile, -1..1: round ridges, narrow valleys (hanging cloth), period pi."""
    return 2.0 * np.abs(np.sin(x)) ** 0.75 - 1.0


def folds(phi, seed=0.0, z=None):
    """M8: falling folds of uneven width that wander a little as they drop."""
    w = phi
    if z is not None:
        w = phi + 0.055 * np.sin(z * 5.1 + phi * 2.0 + seed) + 0.025 * np.sin(z * 11.0 + phi * 5.0)
    return (0.56 * _ridge(3.5 * w + 0.3 + seed) + 0.30 * _ridge(6.5 * w + 1.7 + seed * 2.1)
            + 0.14 * _ridge(10.5 * w + 0.4 + seed * 0.7))


def teeth(phi, n, amp, seed=0.0):
    """A ragged edge, 0..amp: torn tongues of uneven width and depth, with an occasional deep tear."""
    x = phi / (2 * np.pi) * n + 0.45 * np.sin(phi * 3 + seed) + 0.3 * np.sin(phi * 7 + 2 * seed)
    k = np.floor(x)
    f = x - k
    # Per-tongue randomness from the tongue's index (a hash), so neighbours differ.
    h1 = np.abs(np.sin(k * 12.9898 + seed * 78.233) * 43758.5453) % 1.0
    h2 = np.abs(np.sin(k * 39.3468 + seed * 11.135) * 24634.6345) % 1.0
    peak = 0.3 + 0.4 * h1                      # where the tongue's tip sits within its cell
    tri = np.where(f < peak, f / peak, (1.0 - f) / (1.0 - peak))
    tri = np.clip(tri, 0.0, 1.0) ** 0.8
    # Notch depth per tongue (0 at the tongue's tip), a few deep tears.
    depth = 0.5 + 0.5 * h2 + 0.7 * (h2 > 0.86)
    return amp * depth * (1.0 - tri)


SKIRT = ((0.00, 0.20, 0.45, 0.70, 0.90, 1.00, 1.10),
         (0.262, 0.226, 0.194, 0.176, 0.166, 0.145, 0.125),   # half width
         (0.214, 0.180, 0.152, 0.136, 0.124, 0.106, 0.095),   # front depth
         (0.224, 0.190, 0.162, 0.146, 0.132, 0.112, 0.095))   # back depth


def sd_skirt_cone(p):
    z = p[:, 2]
    phi = azim(p)
    a = np.interp(z, SKIRT[0], SKIRT[1])
    b = np.interp(z, SKIRT[0], SKIRT[3]) + (np.interp(z, SKIRT[0], SKIRT[2]) - np.interp(z, SKIRT[0], SKIRT[3])) * (0.5 + 0.5 * np.cos(phi))
    amp = (0.045 + 0.095 * _ss(0.95, 0.25, z)) * _ss(1.06, 0.92, z)
    d = (_ring(p, a, b) - (1.0 + amp * folds(phi, z=z))) * np.minimum(a, b) * 0.95
    return smax(d, z - 1.04, 0.03)


def u_raw(p):
    """The under-robe's volume before clipping: the torso 4.5 mm out, and the long skirt."""
    return smin(sd_torso(p) - 0.0045, sd_skirt_cone(p), 0.05)


def o_raw(p):
    """The over-robe: 9.5 mm outside the under-robe, with its own soft ridges."""
    phi = azim(p)
    ridge = np.maximum(0.6 * np.sin(5 * phi + 2.2) + 0.4 * np.sin(9 * phi + 0.6), 0.0) * 0.008 * _ss(1.0, 0.4, p[:, 2])
    return u_raw(p) - 0.0095 - ridge


def neck_hole(p, r, z0):
    rho = np.sqrt(p[:, 0] ** 2 + (p[:, 1] + 0.010) ** 2)
    return -np.maximum(rho - r, z0 - p[:, 2])  # >0 inside the hole (removed)


def v_neck(p, z_bottom, slope):
    w = slope * (p[:, 2] - z_bottom)
    return -np.maximum(np.abs(p[:, 0]) - w, -p[:, 1])  # >0 inside the V (removed)


def armholes(p, x0):
    return np.minimum(np.abs(p[:, 0]) - x0, p[:, 2] - 1.17)  # >0 in the armhole (removed)


def hem_u_smooth(phi):
    return 0.080 + 0.028 * np.maximum(np.cos(phi), 0.0) ** 2


def hem_u(phi):
    return hem_u_smooth(phi) + teeth(phi, 38, 0.034, 0.4)


def open_o(z):
    """Half-angle of the over-robe's front opening below the sash (radians)."""
    return np.radians(3.0 + 27.0 * _ss(1.04, 0.55, z))


def hem_o(phi):
    edge = np.radians(30.0)
    a = np.abs(phi)
    return 0.25 + 0.08 * np.sin(phi) ** 2 - 0.038 * (1.0 - _ss(edge, edge + 0.3, a))


def clip_u(p):
    phi = azim(p)
    return _keep(p[:, 2] - 1.49, neck_hole(p, 0.064, 1.37), v_neck(p, 1.272, 0.36), armholes(p, 0.153),
                 hem_u(phi) - p[:, 2])


def clip_o(p):
    phi = azim(p)
    z = p[:, 2]
    front = np.minimum((open_o(z) - np.abs(phi)) * 0.2, 1.04 - z)
    return _keep(z - 1.50, neck_hole(p, 0.074, 1.37), v_neck(p, 1.105, 0.25), armholes(p, 0.158),
                 hem_o(phi) + teeth(phi, 30, 0.030, 2.1) - z, front)


def sd_robe(p):
    return _keep(u_raw(p), clip_u(p))


def sd_over(p):
    return _keep(o_raw(p), clip_o(p))


SASH = (0.998, 1.092)


def sash_wrap(p):
    """Where a point is across the sash's wraps: 0..3, slanting a little around the body (one wrap = one unit)."""
    z = p[:, 2]
    return (z - SASH[0]) / (SASH[1] - SASH[0]) * 3.0 + 0.32 * np.sin(azim(p) + 0.6)


def s_raw(p):
    z = p[:, 2]
    phi = azim(p)
    f = np.mod(sash_wrap(p), 1.0)
    # M8: rounded wraps with a crease between them, tension wrinkles running around them.
    bulge = 0.0034 * np.sqrt(np.maximum(np.sin(np.pi * f), 0.0))
    wrinkle = 0.0011 * np.sin(phi * 11.0 + z * 70.0) + 0.0007 * np.sin(phi * 23.0 - z * 95.0)
    return o_raw(p) - 0.0065 - bulge - wrinkle


def clip_s(p):
    return np.maximum(SASH[0] - p[:, 2], p[:, 2] - SASH[1])


def sd_sash(p):
    return np.maximum(s_raw(p), clip_s(p))


# The mantle: a heavy felted cloak hanging from the shoulders behind the arms, its hem dipping to a
# point at the back (mid-calf) and rising to the knees at its front edges.
MANTLE = ((0.25, 0.45, 0.80, 1.15, 1.42),
          (0.292, 0.272, 0.240, 0.232, 0.190),   # half width: behind the arms, flaring toward the hem
          (0.262, 0.240, 0.196, 0.152, 0.105))   # depth behind the axis
# The front edge: behind the arms below, over the whole top of the shoulders above (the cut used to run
# across the shoulder tops and opened a gap under the collar).
MANTLE_EDGE = ((1.15, 1.24, 1.30, 1.35, 1.39, 1.44), (106.0, 102.0, 92.0, 72.0, 56.0, 46.0))
HEM_M_EDGE = 106.0


def mantle_edge(z):
    return np.radians(np.interp(z, *MANTLE_EDGE))


def hem_m_smooth(phi):
    e = np.radians(HEM_M_EDGE)
    k = np.clip((np.pi - np.abs(phi)) / (np.pi - e), 0.0, 1.0)
    return 0.26 + 0.42 * k ** 0.95


def hem_m(phi):
    return hem_m_smooth(phi) + teeth(phi, 34, 0.048, 1.3)


def mantle_folds(phi, z=None):
    """Heavy wool: a few deep folds, uneven, wandering as they fall."""
    w = phi
    if z is not None:
        w = phi + 0.07 * np.sin(z * 4.3 + phi * 2.0) + 0.03 * np.sin(z * 9.7 + phi * 3.0)
    return 0.62 * _ridge(4.5 * w + 0.5) + 0.30 * _ridge(7.5 * w + 1.9) + 0.16 * _ridge(12.0 * w + 0.3)


def _cowl_rest(path, rad):
    """Rests a roll's centre line on the over-robe and shoulders (sunk in a little, so it reads as one cloth)."""
    body = lambda q: np.minimum(o_raw(q) - 0.0125, sd_head(q))
    for _ in range(40):
        val = body(path)
        need = rad * 0.7 - val
        if (need <= 1e-5).all():
            break
        g = np.zeros_like(path)
        for k in range(3):
            dp = np.zeros(3)
            dp[k] = 0.0015
            g[:, k] = (body(path + dp) - body(path - dp)) / 0.003
        g /= np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-9)
        path += g * np.maximum(need, 0.0)[:, None]
    for _ in range(3):
        path[1:-1] = path[1:-1] * 0.5 + (path[:-2] + path[2:]) * 0.25
    path[0] = path[-1] = (path[0] + path[-1]) * 0.5
    return path


# M8: the cowl is three soft folds of wool lying on each other around the neck. Each: extra distance from the
# neck, how far below the top fold, its radius at the clasp and at the back, its lumps' seed.
COWL_ROLLS = ((0.000, 0.000, 0.0125, 0.0250, 0.4),
              (0.026, 0.016, 0.0080, 0.0235, 1.9),
              (0.052, 0.034, 0.0030, 0.0200, 3.3))


def cowl_path(roll=0):
    """The centre line of a fold of the cowl around the neck, dipping to the clasp at the breastbone."""
    dr, dz, _, _, seed = COWL_ROLLS[roll]
    phis = np.linspace(-np.pi, np.pi, 61)
    a = np.abs(phis) / np.pi
    t = np.clip(a / 0.55, 0.0, 1.0)
    zc = 1.372 + (1.446 - 1.372) * t * t * (3 - 2 * t) - dz + 0.004 * np.sin(a * 9.0 + seed)
    rho = np.interp(a, (0.0, 0.15, 0.5, 1.0), (0.070, 0.080, 0.094, 0.084)) + dr * np.clip(a / 0.3, 0.25, 1.0)
    path = np.stack([np.sin(phis) * rho, AXIS_Y + np.cos(phis) * rho, zc], 1)
    return _cowl_rest(path, cowl_radius(a, roll)), a


def cowl_radius(a, roll=0):
    """Thick wool over the shoulders and the back, thinning toward the clasp."""
    _, _, r0, r1, _ = COWL_ROLLS[roll]
    return r0 + (r1 - r0) * np.clip((a - 0.04) / 0.5, 0, 1)


_COWL = {}


def sd_cowl_roll(p, roll):
    if roll not in _COWL:
        _COWL[roll] = cowl_path(roll)
    path, a = _COWL[roll]
    seed = COWL_ROLLS[roll][4]
    best = np.full(len(p), 1e9)
    rad = np.zeros(len(p))
    for i in range(len(path) - 1):
        a0, b0 = path[i], path[i + 1]
        ab = b0 - a0
        t = np.clip(((p - a0) @ ab) / (ab @ ab), 0.0, 1.0)
        # Flatter than round: the wool lies on the shoulders.
        d = np.linalg.norm((p - (a0 + np.outer(t, ab))) * [1.0, 1.0, 1.25], axis=1)
        k = d < best
        best = np.where(k, d, best)
        aa = a[i] + (a[i + 1] - a[i]) * t
        # Gathered unevenly: soft lumps and pinches along the fold.
        bunch = 1.0 + 0.13 * np.sin(aa * 11.0 + seed) + 0.07 * np.sin(aa * 27.0 + seed * 2.3) + 0.03 * np.sin(aa * 57.0 + seed)
        rad = np.where(k, cowl_radius(aa, roll) * bunch, rad)
    return best - rad


def sd_cowl(p):
    """The folds of the cowl, creased where they meet. Far from the neck nothing is evaluated (it is costly)."""
    out = np.full(len(p), 0.3)
    near = (p[:, 2] > 1.25) & (p[:, 2] < 1.56) & (np.hypot(p[:, 0], p[:, 1] - AXIS_Y) < 0.26)
    if near.any():
        q = p[near]
        d = sd_cowl_roll(q, 0)
        for roll in range(1, len(COWL_ROLLS)):
            d = smin(d, sd_cowl_roll(q, roll), 0.007)
        out[near] = d
    return out


HOOD_TIP = np.array([0.0, -0.176, 1.125])


def sd_hood(p):
    """The hood, lowered: a soft pouch lying on the upper back under the rim, bunched at the top,
    folds running down to its point, a dished opening between the rim and the pouch."""
    z = p[:, 2]
    upper = ell(p, (0, -0.124, 1.368), (0.126, 0.034, 0.066))
    # The lower pouch: a flat round cone along the back, from under the rim to the point.
    yc = np.interp(z, (HOOD_TIP[2], 1.34), (HOOD_TIP[1], -0.148))
    q = p.copy()
    q[:, 1] = yc + (p[:, 1] - yc) * 2.4
    lower = cone(q, (0, -0.148, 1.34), HOOD_TIP, 0.104, 0.009)
    d = smin(upper, lower, 0.06)
    ang = np.arctan2(p[:, 0], z - (HOOD_TIP[2] - 0.03))
    # Folds gathering toward the point, deeper in the middle of the pouch.
    fold = 0.65 * _ridge(ang * 7.0 + 0.7) + 0.35 * _ridge(ang * 12.0 + 2.1)
    d -= 0.0125 * fold * _ss(1.44, 1.28, z) * _ss(HOOD_TIP[2] - 0.01, HOOD_TIP[2] + 0.10, z)
    return d


def m_raw(p):
    z = p[:, 2]
    phi = azim(p)
    top = smax(o_raw(p) - 0.0125, 1.12 - z, 0.06)
    # Capped just under the collar roll: inside the roll the cloak would otherwise follow the neck up and
    # be cut open by the neck hole, and from above you would look down into it.
    t = np.clip(np.abs(phi) / np.pi / 0.55, 0.0, 1.0)
    z_cap = 1.372 + (1.446 - 1.372) * t * t * (3 - 2 * t) - 0.008
    top = smax(top, z - z_cap, 0.012)
    for sd in (1, -1):
        s_ = D.SHOULDER[sd]
        e_ = D.ELBOW[sd]
        top = smin(top, cone(p, s_ + (s_ - e_) * 0.04, s_ + (e_ - s_) * 0.16, 0.0485, 0.045), 0.03)
    a = np.interp(z, MANTLE[0], MANTLE[1])
    b = np.interp(z, MANTLE[0], MANTLE[2])
    amp = 0.165 * _ss(1.36, 0.42, z)
    cone_d = (_ring(p, a, b) - (1.0 + amp * mantle_folds(phi, z))) * np.minimum(a, b) * 0.95
    cone_d = smax(cone_d, z - 1.40, 0.04)
    d = smin(top, cone_d, 0.06)
    d = smin(d, sd_hood(p), 0.016)
    d = smin(d, sd_cowl(p), 0.008)
    return d


def clip_m(p):
    z = p[:, 2]
    phi = azim(p)
    front = (mantle_edge(z) - np.abs(phi)) * 0.2
    # The cowl survives the front opening and the neck hole, with a margin of cloth around it (so no
    # gap opens between the roll and the shoulders).
    keep_cowl = sd_cowl(p) - 0.009
    return _keep(z - 1.50, np.minimum(neck_hole(p, 0.064, 1.38), keep_cowl), hem_m(phi) - z,
                 np.minimum(front, sd_cowl(p) - 0.0015))


def sd_mantle(p):
    return _keep(m_raw(p), clip_m(p))


# Hairline (matched to heroine_face_front.png): height of the hair's front edge by azimuth around the
# head (0 = forehead, 180 = nape).
HAIRLINE = ((0, 18, 30, 45, 60, 75, 90, 105, 120, 140, 160, 180),
            (1.654, 1.650, 1.640, 1.618, 1.600, 1.594, 1.602, 1.578, 1.548, 1.515, 1.497, 1.492))
HAIR_C = np.array([0.0, -0.008, 1.595])


def hair_edge(p):
    """Height of the point above the hairline (m); positive where hair grows."""
    q = p - HAIR_C
    az = np.degrees(np.abs(np.arctan2(q[:, 0], q[:, 1])))
    return p[:, 2] - np.interp(az, *HAIRLINE)


def _hair_thickness(p):
    q = p - HAIR_C
    above = hair_edge(p)
    # Thin at the hairline, fuller on the crown and the back where it is gathered.
    t = 0.0012 + 0.0095 * np.clip(above / 0.030, 0.0, 1.0)
    t += 0.0045 * np.clip((q[:, 2] + 0.01) / 0.08, 0.0, 1.0) * np.clip((-q[:, 1] + 0.02) / 0.08, 0.0, 1.0)
    return t, above


def hair_outer(p):
    """The hair's outer surface without its clips (the hair cards and ornaments rest on it)."""
    t, _ = _hair_thickness(p)
    d = sd_head(p) - t
    return smin(d, ell(p, (0, -0.070, 1.560), (0.050, 0.026, 0.030)), 0.03)  # gathered at the back


def sd_hair(p):
    q = p - HAIR_C
    t, above = _hair_thickness(p)
    # Combed back: shallow grooves between locks, running toward the gather at the back (the same
    # pole as the hair's UVs and cards in hero_geo.hair_parts).
    A = np.array([0.0, -0.058, -0.047]) / np.linalg.norm([0.0, -0.058, -0.047])
    e1 = np.cross(A, (1.0, 0.0, 0.0))
    e1 /= np.linalg.norm(e1)
    e2 = np.cross(A, e1)
    qn = q / np.maximum(np.linalg.norm(q, axis=1, keepdims=True), 1e-9)
    az = np.arctan2(qn @ e2, qn @ e1)
    groove = 0.0016 * (0.6 * np.sin(az * 23.0) + 0.4 * np.sin(az * 37.0 + 1.3)) * np.clip(above / 0.02, 0.0, 1.0)
    d = sd_head(p) - t - groove
    d = smin(d, ell(p, (0, -0.070, 1.560), (0.050, 0.026, 0.030)), 0.03)  # gathered at the back
    return _keep(d, -(above + 0.0005), -(p[:, 2] - 1.47))


# --- Sampling ---------------------------------------------------------------------------------

PARTS = {
    "head": (sd_head, (-0.200, -0.135, 1.165), (0.200, 0.140, 1.715), 0.0011),
    "arm_r": (lambda p: sd_arm(p, 1), (0.130, -0.090, 0.950), (0.420, 0.300, 1.460), 0.0014),
    "arm_l": (lambda p: sd_arm(p, -1), (-0.330, -0.110, 0.660), (-0.130, 0.140, 1.460), 0.0014),
    "foot_r": (lambda p: sd_foot(p, 1), (0.030, -0.090, -0.004), (0.190, 0.210, 0.420), 0.0012),
    "foot_l": (lambda p: sd_foot(p, -1), (-0.190, -0.090, -0.004), (-0.030, 0.210, 0.420), 0.0012),
    "robe": (sd_robe, (-0.290, -0.250, 0.040), (0.290, 0.240, 1.500), 0.0030),
    "over": (sd_over, (-0.300, -0.260, 0.180), (0.300, 0.250, 1.510), 0.0030),
    "sash": (sd_sash, (-0.200, -0.170, 0.970), (0.200, 0.170, 1.120), 0.0020),
    "mantle": (sd_mantle, (-0.385, -0.335, 0.200), (0.385, 0.200, 1.500), 0.0032),
    "hair": (sd_hair, (-0.100, -0.140, 1.460), (0.100, 0.110, 1.735), 0.0016),
}


def _upsample(dc, coarse):
    """Trilinear upsample by an integer factor (fine index i sits at coarse coordinate i / coarse)."""
    out = dc
    for ax in range(3):
        n = (out.shape[ax] - 1) * coarse + 1
        t = np.arange(n, dtype=np.float32) / coarse
        i0 = np.minimum(t.astype(np.int64), out.shape[ax] - 2)
        t = (t - i0).reshape([-1 if k == ax else 1 for k in range(3)])
        out = np.take(out, i0, axis=ax) * (1.0 - t) + np.take(out, i0 + 1, axis=ax) * t
    return out


def surface_nets(vol, h):
    """Naive surface nets on a grid (negative inside), numpy only (the build PC has no scikit-image): one vertex
    per cell the surface crosses, at the mean of its edge crossings, and a quad per crossed grid edge.
    Returns verts (grid spacing h, origin at the grid's first sample) and triangles, outward facing."""
    inside = vol < 0.0
    shape = np.array(vol.shape)
    cells = shape - 1
    acc = np.zeros((*cells, 3), dtype=np.float32)
    cnt = np.zeros(cells, dtype=np.uint8)
    crossings = []
    for a in range(3):
        o1, o2 = (a + 1) % 3, (a + 2) % 3
        s0 = [slice(None)] * 3
        s1 = [slice(None)] * 3
        s0[a] = slice(0, -1)
        s1[a] = slice(1, None)
        idx = np.nonzero(inside[tuple(s0)] != inside[tuple(s1)])
        i0 = np.stack(idx, 1)
        v0 = vol[tuple(i0.T)]
        i1 = i0.copy()
        i1[:, a] += 1
        v1 = vol[tuple(i1.T)]
        pos = i0.astype(np.float32)
        pos[:, a] += v0 / (v0 - v1)
        crossings.append((a, o1, o2, i0, inside[tuple(i0.T)]))
        # Each edge touches the (up to) four cells around it.
        for d1 in (0, 1):
            for d2 in (0, 1):
                c = i0.copy()
                c[:, o1] -= d1
                c[:, o2] -= d2
                ok = (c >= 0).all(1) & (c < cells).all(1)
                ci = tuple(c[ok].T)
                np.add.at(acc, ci, pos[ok])
                np.add.at(cnt, ci, 1)
    used = np.nonzero(cnt)
    index = np.full(cells, -1, dtype=np.int64)
    index[used] = np.arange(len(used[0]))
    verts = acc[used] / cnt[used][:, None] * h
    tris = []
    for a, o1, o2, i0, flip in crossings:
        ok = (i0[:, o1] >= 1) & (i0[:, o2] >= 1) & (i0[:, o1] < cells[o1]) & (i0[:, o2] < cells[o2]) & (i0[:, a] < cells[a])
        i0 = i0[ok]
        flip = flip[ok]
        q = []
        for d1, d2 in ((1, 1), (0, 1), (0, 0), (1, 0)):
            c = i0.copy()
            c[:, o1] -= d1
            c[:, o2] -= d2
            q.append(index[tuple(c.T)])
        q = np.stack(q, 1)
        q[~flip] = q[~flip][:, ::-1]
        tris.append(q[:, [0, 1, 2]])
        tris.append(q[:, [0, 2, 3]])
    return verts, np.concatenate(tris)


def sample(fn, lo, hi, h, coarse=4):
    lo = np.asarray(lo)
    hc = h * coarse
    nc = np.ceil((np.asarray(hi) - lo) / hc).astype(int) + 1
    n = (nc - 1) * coarse + 1
    axes = [lo[i] + np.arange(nc[i]) * hc for i in range(3)]
    g = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3)
    dc = np.concatenate([fn(g[i:i + 400_000]) for i in range(0, len(g), 400_000)]).reshape(nc).astype(np.float32)
    # Trilinear upsample, then exact values in a band around the surface.
    fine = _upsample(dc, coarse)
    assert fine.shape == tuple(n), (fine.shape, n)
    idx = np.nonzero(np.abs(fine) < hc * 2.0)
    pts = np.stack([lo[i] + idx[i] * h for i in range(3)], -1)
    vals = np.empty(len(pts), dtype=np.float32)
    step = 400_000
    for i in range(0, len(pts), step):
        vals[i:i + step] = fn(pts[i:i + step])
    fine[idx] = vals
    print(f"  grid {tuple(n)}, band {len(pts) / fine.size * 100:.1f}% ({len(pts)} samples)")
    verts, faces = surface_nets(fine, h)
    verts += lo
    return verts, faces


def main(parts, scale=1.0, suffix=""):
    """scale > 1 samples a coarser grid (quick shape previews, saved as <part><suffix>.npz)."""
    os.makedirs(OUT, exist_ok=True)
    for name in parts:
        fn, lo, hi, h = PARTS[name]
        t0 = time.time()
        verts, faces = sample(fn, lo, hi, h * scale)
        np.savez_compressed(os.path.join(OUT, name + suffix + ".npz"), verts=verts.astype(np.float32), faces=faces.astype(np.int32))
        print(f"{name}: {len(verts)} verts, {len(faces)} tris, {time.time() - t0:.1f} s")


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--") and "=" in a)
    main(args or list(PARTS), float(opts.get("scale", "1")), opts.get("suffix", ""))
