"""The colossal head of the fallen god, half buried and lying back in the ash.

blender -b --python art/blender/sites/site_head.py [-- --voxel=0.06 --tris=19500 --bake=2048]

The face is a signed distance field (site_common): ellipsoids and capsules blended with smooth
unions (cranium, jaw, cheekbones, brow, closed eyelids, long nose, calm lips, long-lobed ears), a
flattened facial plane, a raised circlet band carved with ring medallions, plaited hair, weathering
noise and V-shaped cracks. It is posed in the site's frame (lying back, rolled to one side, clipped
below the ground), meshed at a few centimetres and decimated into the game mesh; the sculpt is baked
into:
  site_head_n.png     tangent-space normal map
  site_head_mask.png  R = crack glow, G = ambient occlusion, B = cavity, A = glyphs (circlet medallions,
                      eyelid seams, the forehead jewel)
plus site_head.json: crystal anchors (position, normal, size, kind) along the cracks and the crown, in
Godot coordinates (Y up, the face looking toward +Z).
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
from site_common import capsule, ellipsoid, smax, smin, sphere  # noqa: E402

ARGS = dict(a[2:].split("=", 1) for a in sys.argv[sys.argv.index("--") + 1:] if a.startswith("--") and "=" in a) \
    if "--" in sys.argv else {}
SCALE = 12.0          # metres per normalized unit (the head is 2 units from chin to crown)
TILT = 50.0           # lying back (degrees): the face looks up at the sky
ROLL = 14.0           # rolled onto its right cheek
CLIP = -1.6           # the mesh ends this far below the ground
VOXEL = float(ARGS.get("voxel", "0.06"))
TRIS = int(ARGS.get("tris", "19500"))
BAKE = int(ARGS.get("bake", "2048"))

NZ = sc.Noise(11)

# Crack paths. Each: projection axis (the groove is cut along it), 2D points in the other two local
# axes, surface width at the start and the end, depth, and the side of the head it may cut.
#   axis "f": points are (x, z); "z": (x, f); "x": (f, z).
CRACKS = [
    ("f", [(0.07, 0.98), (0.11, 0.70), (0.16, 0.47), (0.26, 0.28), (0.235, 0.12), (0.285, 0.0),
           (0.35, -0.2), (0.33, -0.42), (0.41, -0.64), (0.39, -0.92)], 0.032, 0.012, 0.075, ("f", 0.15)),
    ("f", [(0.29, -0.02), (0.40, -0.05), (0.47, -0.12), (0.58, -0.17)], 0.018, 0.008, 0.05, ("f", 0.1)),
    ("f", [(-0.10, -0.97), (-0.21, -0.80), (-0.35, -0.67), (-0.46, -0.47), (-0.55, -0.30)], 0.022, 0.01,
     0.055, ("f", 0.0)),
    ("z", [(-0.40, 0.30), (-0.22, 0.10), (-0.07, -0.12), (0.05, -0.40), (0.0, -0.72)], 0.035, 0.015, 0.08,
     ("z", 0.35)),
    ("x", [(0.48, 0.58), (0.36, 0.36), (0.24, 0.18), (0.12, 0.02)], 0.02, 0.008, 0.05, ("-x", -0.3)),
]


def band_z(f):
    """Centre height of the circlet around the head (local units)."""
    return 0.42 + 0.10 * f


BAND_HALF = 0.085


def nose(q):
    """A trapezoid wedge (a narrow dorsum, sloping side planes) from the root between the eyes to the
    tip, with a rounded tip, wings and nostrils."""
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    z_root, z_tip = 0.15, -0.30
    t = np.clip((z_root - z) / (z_root - z_tip), 0.0, 1.0)
    f_d = 0.66 + 0.25 * t ** 1.1                         # the dorsum line
    w_top = 0.02 + 0.016 * t                              # half-width of the dorsum
    w_base = 0.06 + 0.05 * t                              # half-width 0.2 behind it
    h = 0.2
    nf = w_base - w_top
    side = ((ax - w_top) * h + (f - f_d) * nf) / np.sqrt(h * h + nf * nf)
    d = smax(side, f - f_d, 0.03)
    under = (-0.352 + 0.3 * (f - 0.80)) - z              # the underside, rising to the tip
    d = smax(d, under, 0.025)
    d = smax(d, z - (z_root + 0.08), 0.08)
    d = smax(d, (f_d - 0.3) - f, 0.05)                    # the wedge ends inside the face
    d = smin(d, ellipsoid(q, (0, 0.872, -0.298), (0.056, 0.06, 0.058)), 0.03)          # tip
    qa = np.stack([ax, f, z], 1)
    d = smin(d, ellipsoid(qa, (0.07, 0.775, -0.333), (0.05, 0.06, 0.045)), 0.03)       # wings
    d = smax(d, -ellipsoid(qa, (0.04, 0.82, -0.368), (0.022, 0.04, 0.016)), 0.012)     # nostrils
    return d


def base_head(q):
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    qa = np.stack([ax, f, z], 1)
    d = ellipsoid(q, (0, -0.12, 0.22), (0.62, 0.80, 0.80))                      # cranium
    d = smin(d, ellipsoid(q, (0, 0.17, -0.30), (0.50, 0.56, 0.68)), 0.28)        # face mass
    d = smin(d, ellipsoid(qa, (0.36, -0.02, -0.62), (0.13, 0.22, 0.16)), 0.18)   # jaw angles
    d = smin(d, ellipsoid(q, (0, 0.30, -0.74), (0.34, 0.40, 0.26)), 0.18)        # jaw
    d = smin(d, ellipsoid(q, (0, 0.56, -0.87), (0.17, 0.13, 0.13)), 0.12)        # chin
    d = smin(d, capsule(q, (0, -0.10, -0.70), (0, -0.12, -2.2), 0.40), 0.15)     # neck
    # hair: a fuller crown and locks falling behind the ears
    d = smin(d, ellipsoid(q, (0, -0.20, 0.24), (0.67, 0.80, 0.86)), 0.08)
    d = smin(d, ellipsoid(qa, (0.48, -0.32, -0.35), (0.20, 0.42, 0.62)), 0.10)
    # the face turns back at the sides
    front = f - (0.68 - 1.05 * x * x - 0.10 * (z + 0.1) ** 2)
    d = smax(d, front, 0.11)
    # forehead, a little fuller
    d = smin(d, ellipsoid(q, (0, 0.45, 0.42), (0.40, 0.22, 0.25)), 0.12)
    d = smin(d, ellipsoid(qa, (0.33, 0.45, -0.07), (0.19, 0.19, 0.13)), 0.12)    # cheekbones
    d = smax(d, -ellipsoid(qa, (0.52, 0.30, 0.16), (0.08, 0.18, 0.15)), 0.08)    # temples
    # brow ridge, arched
    d = smin(d, capsule(qa, (0.0, 0.64, 0.205), (0.22, 0.615, 0.22), 0.065), 0.08)
    d = smin(d, capsule(qa, (0.22, 0.615, 0.22), (0.42, 0.47, 0.15), 0.055), 0.08)
    # deep sockets and full closed lids over the eyeballs
    d = smax(d, -ellipsoid(qa, (0.245, 0.75, 0.04), (0.215, 0.18, 0.135)), 0.07)
    d = smin(d, ellipsoid(qa, (0.245, 0.505, 0.035), (0.178, 0.16, 0.118)), 0.035)
    d = smin(d, nose(q), 0.04)
    # the mouth: a forward muzzle, cupid's bow, full lips, the hollow under the lower lip
    d = smin(d, ellipsoid(q, (0, 0.55, -0.55), (0.24, 0.15, 0.17)), 0.08)
    d = smin(d, ellipsoid(q, (0, 0.70, -0.508), (0.185, 0.075, 0.048)), 0.03)
    d = smin(d, ellipsoid(qa, (0.048, 0.712, -0.494), (0.06, 0.055, 0.036)), 0.02)
    d = smin(d, ellipsoid(q, (0, 0.69, -0.598), (0.152, 0.078, 0.054)), 0.03)
    d = smax(d, -ellipsoid(q, (0, 0.72, -0.675), (0.12, 0.045, 0.026)), 0.03)
    d = smax(d, -ellipsoid(qa, (0.2, 0.70, -0.555), (0.03, 0.05, 0.03)), 0.02)   # mouth corners
    # long-lobed ears
    ear = ellipsoid(qa, (0.60, -0.02, -0.10), (0.07, 0.17, 0.34))
    ear = smin(ear, ellipsoid(qa, (0.595, 0.03, -0.45), (0.075, 0.11, 0.13)), 0.06)
    ear = smax(ear, -ellipsoid(qa, (0.66, 0.0, -0.03), (0.035, 0.10, 0.19)), 0.02)
    ear = smax(ear, -ellipsoid(qa, (0.63, 0.04, -0.47), (0.03, 0.035, 0.05)), 0.01)  # pierced lobe
    d = smin(d, ear, 0.04)
    return d


def groove(d, dist, width, depth):
    """A V-shaped groove (dist = distance to its centre line) cut into the surface d."""
    r = dist - width * np.clip(1.0 + d / depth, 0.0, 1.0)
    region = np.maximum(r, -(d + depth))
    return smax(d, -region, 0.004)


def band_coords(q):
    """Circlet coordinates: azimuth (0 at the face), arc length (local units) and height in the band."""
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    phi = np.arctan2(x, f)
    rho = np.sqrt(x * x + f * f)
    return phi, rho, z - band_z(f)


MEDAL_STEP = 0.29  # radians between circlet medallions


def details(q, d):
    """Band, carvings, hair, weathering and cracks on the points near the surface. Returns d and
    the masks (crack, glyph) for these points."""
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    phi, rho, dz = band_coords(q)
    # circlet: a raised band hugging the head
    on_band = np.abs(dz) - BAND_HALF
    band = np.maximum(d - 0.032, on_band)
    d = smin(d, band, 0.006)
    in_band = (on_band < 0.0) & (np.abs(phi) < 2.6)
    # medallions: ring + dot, and two border lines
    cell = np.round(phi / MEDAL_STEP)
    du = (phi - cell * MEDAL_STEP) * rho
    r = np.sqrt(du * du + dz * dz)
    rings = np.minimum(np.abs(r - 0.048), np.abs(r - 0.024))
    rings = np.minimum(rings, np.maximum(r - 0.009, 0.0))
    borders = np.abs(np.abs(dz) - 0.068)
    glyph_dist = np.where(in_band, np.minimum(rings, borders), 1.0)
    d = np.where(in_band, groove(d, glyph_dist, 0.0065, 0.016), d)
    # the forehead jewel socket (a crystal sits in it)
    jewel_c = np.array([0.0, 0.70, band_z(0.70)], np.float32)
    dj = sphere(q, jewel_c, 0.062)
    d = smax(d, -dj, 0.01)
    # eyelid seams: the line of the closed eye, curving down
    lid_z = 0.012 - 1.25 * (ax - 0.245) ** 2 - 0.07 * (ax - 0.245)
    lid = np.where((np.abs(ax - 0.245) < 0.15) & (f > 0.45), np.abs(z - lid_z), 1.0)
    d = groove(d, lid, 0.009, 0.026)
    # the soft crease of the upper lid
    crease = np.where((np.abs(ax - 0.245) < 0.14) & (f > 0.45), np.abs(z - (lid_z + 0.085 - 1.1 * (ax - 0.245) ** 2)), 1.0)
    d = groove(d, crease, 0.013, 0.006)
    # the lower lid fold, softer
    low_lid = np.where((np.abs(ax - 0.245) < 0.12) & (f > 0.45), np.abs(z - (lid_z - 0.05 + 0.6 * (ax - 0.245) ** 2)), 1.0)
    d = groove(d, low_lid, 0.006, 0.008)
    # mouth line, the corners lifting a little
    mouth = np.where((ax < 0.2) & (f > 0.55), np.abs(z - (-0.553 + 0.5 * x * x - 0.006 * np.exp(-x * x / 0.002))), 1.0)
    d = groove(d, mouth, 0.011, 0.03)
    # philtrum
    phil = np.where((z < -0.39) & (z > -0.475) & (f > 0.7), np.abs(x) * 1.0, 1.0)
    d = groove(d, phil, 0.02, 0.008)
    # nasolabial folds, faint
    nl, _ = sc.polyline2(ax, z, [(0.115, -0.31), (0.17, -0.42), (0.215, -0.54)])
    d = np.where(f > 0.5, groove(d, nl, 0.02, 0.006), d)
    # hair: plaits running back from the circlet, locks down the sides
    above = dz > BAND_HALF
    theta = np.arctan2(dz, rho)
    plait_n = 26.0
    pc = phi * plait_n / math.pi
    pf = pc - np.floor(pc)
    across = np.abs(pf - 0.5) * 2.0          # 0 at the plait's centre, 1 between plaits
    along = theta * 30.0 + across * 2.2 * np.sign(pf - 0.5)
    chevron = np.abs((along - np.floor(along)) - 0.5) * 2.0
    hair_crest = across ** 3 * 0.012 + (1.0 - chevron) ** 4 * 0.0 * (1.0 - across)  # chevrons ring at the crown
    # the plaits converge at the crown: fade them out there (no rings)
    fade_top = np.clip((0.78 - (z - 0.2)) / 0.3, 0.0, 1.0) * np.clip((rho - 0.12) / 0.25, 0.0, 1.0)
    d = np.where(above, d + hair_crest * fade_top, d)
    side_hair = (dz < -BAND_HALF) & (f < 0.12) & (ax > 0.35)
    strands = 0.5 + 0.5 * np.cos(f * 140.0 + np.sin(z * 9.0) * 1.5)
    d = np.where(side_hair, d + strands ** 3 * 0.007, d)
    # weathering: broad undulation, erosion and pits
    d = d + 0.010 * NZ.perlin(q * 2.6) + 0.0042 * NZ.fbm(q * 7.0, 3) + 0.0014 * NZ.fbm(q * 24.0, 2)
    pits = np.maximum(NZ.perlin(q * 34.0 + 5.0) - 0.45, 0.0)
    d = d + pits * 0.012
    # cracks
    crack = np.zeros(len(q), np.float32)
    jag = NZ.fbm(q * 22.0 + 3.0, 2) * 0.008
    for axis, pts, w0, w1, depth, side in CRACKS:
        if axis == "f":
            u, v = x, z
        elif axis == "z":
            u, v = x, f
        else:
            u, v = f, z
        dist, s = sc.polyline2(u, v, pts)
        dist = dist + jag
        w = w0 + (w1 - w0) * s
        sax, sv = side
        coord = {"f": f, "z": z, "x": x, "-x": -x}[sax]
        ok = coord > (sv if sax != "-x" else -sv)
        dist = np.where(ok, dist, 1.0)
        d = groove(d, dist, w, depth)
        crack = np.maximum(crack, np.clip(1.0 - dist / (w * 1.35), 0.0, 1.0) * ok)
    glyph = np.clip(1.0 - glyph_dist / 0.009, 0.0, 1.0)
    glyph = np.maximum(glyph, np.clip(1.0 - lid / 0.009, 0.0, 1.0) * (f > 0.45))
    glyph = np.maximum(glyph, np.clip(1.0 - (dj + 0.01) / 0.02, 0.0, 1.0))
    # a broken crown: the top-left sheared off along a rough plane
    n = np.array([-0.62, -0.05, 0.78], np.float32)
    n /= np.linalg.norm(n)
    cut = q @ n - 0.70 + 0.014 * NZ.fbm(q * 6.0 + 9.0, 3)
    d = smax(d, cut, 0.012)
    return d, crack, glyph


# ---------------------------------------------------------------- pose

R_TILT = sc.rot_matrix((1, 0, 0), TILT)       # local (x, f, z): rotates the face up
R_ROLL = sc.rot_matrix((0, 1, 0), -ROLL)      # about the face axis
R = R_TILT @ R_ROLL
OFFSET = np.zeros(3, np.float32)


def to_local(p_site):
    """Site frame (x, f, z) metres -> head local (normalized)."""
    return ((p_site - OFFSET) @ R) / SCALE


def to_site(q):
    return (q * SCALE) @ R.T + OFFSET


def head_sdf_site(p, with_masks=False):
    """Signed distance (m) in the site frame (x, f, z with f = the face's horizontal direction)."""
    q = to_local(p).astype(np.float32)
    d = base_head(q)
    near = np.abs(d) < 0.07
    crack = np.zeros(len(q), np.float32)
    glyph = np.zeros(len(q), np.float32)
    if near.any():
        dn, cn, gn = details(q[near], d[near])
        d[near] = dn
        crack[near] = cn
        glyph[near] = gn
    dist = d * SCALE
    dist = np.maximum(dist, -(p[:, 2] - CLIP))
    if with_masks:
        return dist, crack, glyph
    return dist


def surface_along(origin_local, direction_local, t_max=2.0):
    """First surface hit (local units) marching from origin along direction, by bisection."""
    o = np.asarray(origin_local, np.float32)
    dvec = np.asarray(direction_local, np.float32)
    dvec = dvec / np.linalg.norm(dvec)
    ts = np.linspace(0.0, t_max, 400, dtype=np.float32)
    pts = o[None, :] + ts[:, None] * dvec[None, :]
    vals = head_sdf_site(to_site(pts))
    inside = np.nonzero(vals < 0.0)[0]
    if len(inside) == 0:
        return None
    i = inside[0]
    if i == 0:
        return None
    a, b = ts[i - 1], ts[i]
    for _ in range(20):
        m = (a + b) * 0.5
        if head_sdf_site(to_site((o + m * dvec)[None, :]))[0] < 0.0:
            b = m
        else:
            a = m
    return o + a * dvec


def gradient_site(p, e=0.03):
    p = np.asarray(p, np.float32)
    offs = np.eye(3, dtype=np.float32) * e
    pts = np.concatenate([p[None, :] + offs, p[None, :] - offs])
    v = head_sdf_site(pts)
    g = v[:3] - v[3:]
    return g / max(np.linalg.norm(g), 1e-6)


def crystal_anchors():
    """Crystal positions along the cracks and in a crown behind the circlet (site frame, metres)."""
    rng = np.random.RandomState(5)
    anchors = []

    def add(local_hit, size, kind):
        if local_hit is None:
            return
        p = to_site(local_hit[None, :])[0]
        if p[2] < -0.3:
            return
        n = gradient_site(p)
        anchors.append({"pos": p, "normal": n, "size": size, "kind": kind})

    for ci, (axis, pts, w0, w1, depth, side) in enumerate(CRACKS):
        pts = np.asarray(pts, np.float32)
        seg = np.sqrt((np.diff(pts, axis=0) ** 2).sum(1))
        total = seg.sum()
        count = max(3, int(total / 0.09))
        for k in range(count):
            s = (k + rng.uniform(0.2, 0.8)) / count
            # point at arc length s
            target = s * total
            acc = 0.0
            for i, l in enumerate(seg):
                if acc + l >= target:
                    t = (target - acc) / l
                    uv = pts[i] + (pts[i + 1] - pts[i]) * t
                    break
                acc += l
            if axis == "f":
                o = np.array([uv[0], 1.6, uv[1]], np.float32)
                dvec = (0, -1, 0)
            elif axis == "z":
                o = np.array([uv[0], uv[1], 1.6], np.float32)
                dvec = (0, 0, -1)
            else:
                o = np.array([-1.6, uv[0], uv[1]], np.float32)
                dvec = (1, 0, 0)
            hit = surface_along(o, dvec, 3.2)
            if hit is None:
                continue
            hit = hit + np.asarray(dvec, np.float32) * 0.03  # seat it inside the crack
            w = w0 + (w1 - w0) * s
            add(hit, float(w * SCALE * rng.uniform(2.0, 3.6)), "crack")
    # the crown: a ring of crystals growing out of the hair behind the circlet
    for i in range(30):
        phi = -2.5 + 5.0 * (i + rng.uniform(0.2, 0.8)) / 30
        el = rng.uniform(0.28, 0.5)
        dirv = np.array([math.sin(phi) * math.cos(el), math.cos(phi) * math.cos(el) - 0.15, math.sin(el)],
                        np.float32)
        hit = surface_along(np.array([0, -0.12, 0.25], np.float32) + dirv * 1.6, -dirv, 1.6)
        add(hit, float(rng.uniform(0.9, 2.0) * (1.0 + 0.5 * math.cos(phi))), "crown")
    # the forehead jewel
    jewel = np.array([0.0, 0.70, band_z(0.70)], np.float32)
    add(jewel, 1.4, "jewel")
    return anchors


def site_to_blender(p):
    """Site (x, f, z) -> Blender (x, y = -f, z): the face looks toward Blender -Y."""
    p = np.asarray(p, np.float32)
    return np.stack([p[..., 0], -p[..., 1], p[..., 2]], -1)


def main():
    global OFFSET
    sc.reset()
    # Seat the head: the chin just clear of the ground.
    chin = to_site(np.array([[0.0, 0.55, -0.98]], np.float32))[0]
    OFFSET = np.array([0.0, 0.0, 0.4 - chin[2]], np.float32)
    # Bounds: the local box posed into the site, clipped below the ground.
    corners = np.array([[x, f, z] for x in (-0.82, 0.82) for f in (-1.05, 1.08) for z in (-1.15, 1.12)],
                       np.float32)
    cs = to_site(corners)
    lo = cs.min(0) - 0.4
    hi = cs.max(0) + 0.4
    lo[2] = CLIP - 0.3
    verts, quads = sc.sdf_to_mesh(head_sdf_site, lo, hi, VOXEL)
    _, crack, glyph = head_sdf_site(verts, with_masks=True)
    # cavity: how much the surface is enclosed at ~0.4 m (Laplacian of the distance field)
    e = 0.4
    lap = np.zeros(len(verts), np.float32)
    for k in range(3):
        o = np.zeros(3, np.float32)
        o[k] = e
        lap += head_sdf_site(verts + o) + head_sdf_site(verts - o)
    cav = np.clip(lap / 6.0 / e * 2.5, 0.0, 1.0)  # >0 in hollows
    # site -> Blender mirrors Y, which flips the winding back
    high = sc.mesh_object("high", site_to_blender(verts), quads[:, ::-1])
    nrm = sc.vert_normals(high)
    nrm_site = np.stack([nrm[:, 0], -nrm[:, 1], nrm[:, 2]], 1)
    ao = sc.sdf_ao(head_sdf_site, verts, nrm_site, strength=1.6)
    # the ground occludes too
    ao *= np.clip(0.55 + verts[:, 2] / 4.0, 0.0, 1.0) ** 0.5
    one = np.ones_like(crack)
    sc.set_point_colors(high, "mask_a", np.stack([crack, ao, cav, one], 1))
    sc.set_point_colors(high, "mask_b", np.stack([glyph, glyph, glyph, one], 1))
    print(f"high: {sc.tri_count(high)} tris")
    low = sc.decimate_copy(high, "mesh", TRIS)
    # drop the buried underside
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(low.data)
    bm.normal_update()
    dead = [fc for fc in bm.faces if fc.calc_center_median().z < CLIP + 0.25 and fc.normal.z < -0.7]
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    bm.to_mesh(low.data)
    bm.free()
    sc.triangulate(low)
    low.data.materials.append(bpy.data.materials.new("site_stone"))
    sc.smart_uv(low, 66.0, 0.003, smooth_iters=40)
    print(f"low: {sc.tri_count(low)} tris")
    baked = sc.bake_set(low, high, BAKE, extrusion=0.12, ray=0.45, emit_attr=["mask_a", "mask_b"], ao=False)
    os.makedirs(sc.MODELS, exist_ok=True)
    sc.save_png(os.path.join(sc.MODELS, "site_head_n.png"), baked["normal"], "RGB")
    a, b = baked["mask_a"], baked["mask_b"]
    mask = np.stack([a[..., 0], a[..., 1], a[..., 2], b[..., 0]], -1)
    sc.save_png(os.path.join(sc.MODELS, "site_head_mask.png"), mask, "RGBA")
    # crystals
    anchors = crystal_anchors()
    out = [{"pos": sc.to_godot(site_to_blender(a["pos"])), "normal": sc.to_godot(site_to_blender(a["normal"])),
            "size": round(a["size"], 3), "kind": a["kind"]} for a in anchors]
    top = float(verts[:, 2].max())
    info = {"height": round(top, 2), "scale": SCALE, "tilt": TILT, "roll": ROLL, "crystals": out,
            "jewel": out[-1]["pos"] if out and out[-1]["kind"] == "jewel" else None}
    with open(os.path.join(sc.MODELS, "site_head.json"), "w") as fh:
        json.dump(info, fh, indent=1)
    print(f"head: top {top:.1f} m, {len(out)} crystal anchors")
    bpy.data.objects.remove(high)
    low.data.materials.clear()
    low.data.materials.append(bpy.data.materials.new("site_stone"))
    sc.export_glb(low, "site_head")


if __name__ == "__main__":
    main()
