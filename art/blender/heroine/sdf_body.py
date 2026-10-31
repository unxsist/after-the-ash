"""The heroine's skin as signed distance fields, meshed with marching cubes.

Run with uv (numpy, scipy, scikit-image), from the repo root:
    uv run --with numpy --with scipy --with scikit-image python art/blender/heroine/sdf_body.py [part ...]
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
from scipy import ndimage
from skimage import measure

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

def sd_head(p):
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
    d = smin(d, ell(pm, (0.046, 0.051, 1.574), (0.026, 0.024, 0.018), D.rot((0, 0, 1), -20)), 0.02)
    d = smin(d, sphere(pm, (0.0450, -0.004, 1.528), 0.0125), 0.03)
    d = smin(d, ell(p, (0, 0.036, 1.487), (0.028, 0.032, 0.011)), 0.015)  # under the chin
    d = smin(d, ell(p, (0, 0.078, 1.4895), (0.0165, 0.011, 0.0125)), 0.012)  # chin
    d = smax(d, -ell(pm, (0.089, 0.035, 1.612), (0.018, 0.030, 0.028)), 0.02)  # temples
    d = smin(d, ell(pm, (0.027, 0.075, 1.6055), (0.022, 0.0085, 0.0080), D.rot((0, 0, 1), 4)), 0.012)  # brow

    # Eye sockets, the eyeball's bulge under the lids, and the almond openings.
    ex, ey, ez = D.EYE[1]
    d = smax(d, -ell(pm, (ex, ey + 0.0155, ez + 0.0008), (0.0165, 0.0100, 0.0112)), 0.006)
    d = smin(d, sphere(pm, (ex, ey, ez), D.EYE_R + 0.0013), 0.005)
    lx = (pm[:, 0] - ex) / 0.0146
    up = pm[:, 2] - ez - 0.10 * (pm[:, 0] - ex)
    lz = up / np.where(up > 0, 0.0066, 0.0047)
    opening = (np.sqrt(lx * lx + lz * lz) - 1.0) * 0.0046
    opening = smax(opening, -(pm[:, 1] - ey - 0.004), 0.001)
    d = smax(d, -opening, 0.0010)

    # Nose: a broad base, the bridge, tip, wings and nostrils.
    d = smin(d, ell(p, (0, 0.086, 1.560), (0.014, 0.012, 0.020)), 0.010)
    d = smin(d, cone(p, (0, 0.0835, 1.596), (0, 0.0975, 1.5560), 0.0050, 0.0064), 0.010)
    d = smin(d, sphere(p, (0, 0.0985, 1.5505), 0.0080), 0.006)
    d = smin(d, sphere(pm, (0.0100, 0.0910, 1.5470), 0.0060), 0.0045)
    d = smax(d, -ell(pm, (0.0058, 0.0962, 1.5412), (0.0027, 0.0036, 0.0016), D.rot((0, 0, 1), 20)), 0.0016)

    # Mouth: full lips on the muzzle, the slit, its corners, the philtrum and the under-lip crease.
    d = smin(d, ell(p, (0, 0.0902, 1.5250), (0.0210, 0.0060, 0.0046), D.rot((1, 0, 0), -28)), 0.006)
    d = smin(d, ell(pm, (0.0050, 0.0921, 1.5262), (0.0080, 0.0046, 0.0036), D.rot((1, 0, 0), -28)), 0.004)
    d = smin(d, ell(p, (0, 0.0886, 1.5148), (0.0185, 0.0066, 0.0053), D.rot((1, 0, 0), 22)), 0.006)
    d = smax(d, -ell(p, (0, 0.0975, 1.5199), (0.0220, 0.0100, 0.0008)), 0.0011)
    d = smax(d, -sphere(pm, (0.0208, 0.0885, 1.5202), 0.0019), 0.0024)
    d = smax(d, -ell(p, (0, 0.0930, 1.5035), (0.012, 0.005, 0.0022)), 0.004)
    d = smax(d, -ell(p, (0, 0.0968, 1.5350), (0.0032, 0.0024, 0.0048)), 0.002)

    # Ears, tilted back, with a hollow bowl.
    er = D.rot((1, 0, 0), -14)
    d = smin(d, ell(pm, (0.0725, -0.006, 1.583), (0.0065, 0.0175, 0.028), er), 0.005)
    d = smax(d, -ell(pm, (0.0785, -0.004, 1.585), (0.0035, 0.0118, 0.019), er), 0.003)

    # Neck (a slight forward lean), trapezius slopes, collarbones, chest and shoulders.
    d = smin(d, cone(p, (0, -0.010, 1.520), (0, -0.012, 1.405), 0.0455, 0.054), 0.018)
    d = smin(d, cone(pm, (0.0, -0.035, 1.462), (0.135, -0.022, 1.412), 0.040, 0.030), 0.04)
    d = smin(d, ell(p, (0, -0.004, 1.305), (0.150, 0.094, 0.128)), 0.05)
    d = smin(d, cone(pm, (0.018, 0.048, 1.398), (0.150, 0.010, 1.425), 0.0075, 0.009), 0.012)
    d = smax(d, -ell(p, (0, 0.062, 1.392), (0.014, 0.012, 0.014)), 0.012)  # jugular notch
    d = smin(d, ell(pm, (0.052, 0.054, 1.253), (0.058, 0.050, 0.052)), 0.04)  # bust
    d = smin(d, ell(pm, (0.168, -0.008, 1.372), (0.046, 0.050, 0.062)), 0.035)  # deltoid
    s = D.SHOULDER[1]
    e = D.ELBOW[1]
    d = smin(d, cone(pm, s, s + (e - s) * 0.35, 0.044, 0.040), 0.03)
    # Cut under the bust and at the shoulders (inside the robe; the arm parts overlap from 0.15 m).
    d = smax(d, 1.175 - p[:, 2], 0.01)
    d = smax(d, ax - 0.170, 0.004)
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
    d = smin(d, cone(p, s, e, 0.043, 0.0315), 0.03)
    fwd = D.norm(np.array([0.0, 1.0, 0.0]) - up * up[1])
    d = smin(d, ell(p, s + (e - s) * 0.55 + fwd * 0.010, (0.028, 0.026, 0.07), frame(up, fwd)[:, [0, 2, 1]]), 0.02)
    # Elbow knob, then the forearm: muscle near the elbow, a flatter wrist.
    d = smin(d, sphere(p, e - fo * 0.006, 0.031), 0.012)
    d = smin(d, cone(p, e, w, 0.0335, 0.0205), 0.015)
    d = smin(d, ell(p, e + (w - e) * 0.28, (0.034, 0.030, 0.075), frame(fo, (side, 0, 0))[:, [0, 2, 1]]), 0.025)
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
    d = cone(p, a + (k - a) * 0.75, a + (k - a) * 0.12, 0.045, 0.030)  # calf to ankle
    d = smin(d, ell(p, a + (k - a) * 0.72 - fw * 0.012, (0.048, 0.050, 0.075)), 0.04)  # calf muscle
    d = smin(d, sphere(p, a + sd * 0.016 - np.array([0, 0, 0.004]), 0.020), 0.012)  # outer ankle bone
    d = smin(d, sphere(p, a - sd * 0.014 + np.array([0, 0, 0.002]), 0.019), 0.012)
    heel = a - fw * 0.035 + np.array([0, 0, -0.045])
    d = smin(d, sphere(p, heel, 0.031), 0.02)
    ball = D.BALL[side] + np.array([0, 0, 0.012])
    d = smin(d, cone(p, heel + fw * 0.02 + np.array([0, 0, 0.012]), ball, 0.030, 0.026), 0.025)
    d = smin(d, ell(p, a + fw * 0.06 + np.array([0, 0, -0.03]), (0.034, 0.06, 0.026), yaw), 0.02)  # instep
    # Toes: big toe on the inside, four smaller ones fanning out.
    toes = [(-0.020, 0.054, 0.0115), (-0.003, 0.046, 0.0085), (0.011, 0.041, 0.0080),
            (0.023, 0.035, 0.0075), (0.033, 0.027, 0.0070)]
    for ox, ln, r in toes:
        b = ball + sd * ox + fw * 0.004
        tip = b + fw * ln + np.array([0, 0, -0.006])
        d = smin(d, cone(p, b, tip, r * 1.05, r * 0.85), 0.006)
    # Flatten the sole.
    d = smax(d, 0.0015 - p[:, 2], 0.004)
    d = smax(d, p[:, 2] - (a + (k - a) * 0.85)[2], 0.01)
    return d


# --- Sampling ---------------------------------------------------------------------------------

PARTS = {
    "head": (sd_head, (-0.200, -0.135, 1.165), (0.200, 0.140, 1.715), 0.0011),
    "arm_r": (lambda p: sd_arm(p, 1), (0.130, -0.090, 0.950), (0.420, 0.300, 1.460), 0.0014),
    "arm_l": (lambda p: sd_arm(p, -1), (-0.330, -0.110, 0.660), (-0.130, 0.140, 1.460), 0.0014),
    "foot_r": (lambda p: sd_foot(p, 1), (0.030, -0.090, -0.004), (0.190, 0.210, 0.420), 0.0016),
    "foot_l": (lambda p: sd_foot(p, -1), (-0.190, -0.090, -0.004), (-0.030, 0.210, 0.420), 0.0016),
}


def sample(fn, lo, hi, h, coarse=4):
    lo = np.asarray(lo)
    hc = h * coarse
    nc = np.ceil((np.asarray(hi) - lo) / hc).astype(int) + 1
    n = (nc - 1) * coarse + 1
    axes = [lo[i] + np.arange(nc[i]) * hc for i in range(3)]
    g = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3)
    dc = fn(g).reshape(nc).astype(np.float32)
    # Trilinear upsample (fine index i sits at coarse coordinate i / coarse), then exact values in a
    # band around the surface.
    fine = ndimage.zoom(dc, [n[i] / nc[i] for i in range(3)], order=1, grid_mode=False)
    assert fine.shape == tuple(n), (fine.shape, n)
    idx = np.nonzero(np.abs(fine) < hc * 2.0)
    pts = np.stack([lo[i] + idx[i] * h for i in range(3)], -1)
    vals = np.empty(len(pts), dtype=np.float32)
    step = 400_000
    for i in range(0, len(pts), step):
        vals[i:i + step] = fn(pts[i:i + step])
    fine[idx] = vals
    print(f"  grid {tuple(n)}, band {len(pts) / fine.size * 100:.1f}% ({len(pts)} samples)")
    verts, faces, _, _ = measure.marching_cubes(fine, 0.0, spacing=(h, h, h), allow_degenerate=False)
    verts += lo
    return verts, faces


def main(parts):
    os.makedirs(OUT, exist_ok=True)
    for name in parts:
        fn, lo, hi, h = PARTS[name]
        t0 = time.time()
        verts, faces = sample(fn, lo, hi, h)
        np.savez_compressed(os.path.join(OUT, name + ".npz"), verts=verts.astype(np.float32), faces=faces.astype(np.int32))
        print(f"{name}: {len(verts)} verts, {len(faces)} tris, {time.time() - t0:.1f} s")


if __name__ == "__main__":
    main(sys.argv[1:] or list(PARTS))
