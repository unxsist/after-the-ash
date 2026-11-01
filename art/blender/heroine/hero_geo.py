"""The heroine's pieces as Parts (numpy): skin, clothes, hair, staff and accessories, with UVs,
vertex colours and bone weights.

Vertex colour channels (all materials): R = sway (wind flutter weight in the shader), G = ambient
occlusion (baked from the signed distance fields), B = ash dust (robe hems) or glow (ember),
A = face projection mask (skin) or trim visibility (wool).
UV2 = the face projection (skin, eyes) or the gold trim band (wool garments).
"""
import math

import numpy as np

import hero_dims as D
import hero_mesh as M
import hero_rig as R
import sdf_body as S

TAU = 2 * math.pi

# Face texture projection (heroine_face_front.png: eyes 222 px apart at row 398).
FACE_PX_PER_M = 222.0 / (2 * D.EYE[1][0])
FACE_S = FACE_PX_PER_M / 1024.0
FACE_V_EYE = 398.0 / 1024.0

# Kit atlas (heroine_kit.png after art/tools/heroine_textures.py): quadrants.
# Blender UV convention (origin bottom-left): leaf_a top-left, leaf_b top-right, flower bottom-left.
KIT = {"leaf_a": (0.0, 0.5), "leaf_b": (0.5, 0.5), "flower": (0.0, 0.0), "leaf_dry": (0.5, 0.0)}

# Trim texture: the band occupies u 0.35..0.65; one texture height spans this many metres for a
# band TRIM_W wide.
TRIM_W = 0.055
TRIM_V = TRIM_W * 1024.0 / (0.30 * 1024.0)


def ss(e0, e1, x):
    t = np.clip((np.asarray(x, float) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def face_uv(v):
    """Front projection onto heroine_face_front.png, in Blender's UV convention (v up)."""
    u = 0.5 - v[:, 0] * FACE_S
    w = FACE_V_EYE + (D.EYE[1][2] - v[:, 2]) * FACE_S
    return np.stack([u, 1.0 - w], 1)


# --- Ambient occlusion from the fields ---------------------------------------------------------

def scene_sdf(p):
    d = S.sd_head(p)
    for fn in (S.sd_hair, S.sd_robe, S.sd_over, S.sd_sash, S.sd_mantle):
        d = np.minimum(d, fn(p))
    for s in (1, -1):
        d = np.minimum(d, S.sd_arm(p, s))
        d = np.minimum(d, S.sd_foot(p, s))
    return d


def bake_ao(v, n, strength=1.0, step=0.011):
    occ = np.zeros(len(v))
    sca = 1.0
    for k in range(1, 6):
        h = step * k
        d = np.concatenate([scene_sdf(v[i:i + 60000] + n[i:i + 60000] * h) for i in range(0, len(v), 60000)])
        occ += np.maximum(h - d, 0.0) * sca
        sca *= 0.7
    return np.clip(1.0 - occ * 9.0 * strength, 0.25, 1.0)


def _cols(n, sway=0.0, ao=1.0, b=0.0, a=0.0):
    c = np.zeros((n, 4))
    c[:, 0] = sway
    c[:, 1] = ao
    c[:, 2] = b
    c[:, 3] = a
    return c


# --- Skin --------------------------------------------------------------------------------------

def skin_parts(sdf):
    out = []
    v, f = sdf["head"]
    n = M.vertex_normals(v, f)
    p = M.Part("skin_head", "skin")
    phi = np.arctan2(v[:, 0], v[:, 1])
    uv0 = np.stack([phi / TAU * 3.0, v[:, 2] / 0.18], 1)
    p.wrap_u[0] = 3.0
    mask = ss(0.05, 0.4, n[:, 1]) * ss(1.405, 1.43, v[:, 2]) * (1.0 - ss(0.074, 0.088, np.abs(v[:, 0])))
    col = _cols(len(v), ao=bake_ao(v, n, 0.8), a=mask)
    p.add(v, [tuple(x) for x in f], uv0, face_uv(v), col)
    R.weights_head(p)
    out.append(p)
    for side, name in ((1, "arm_r"), (-1, "arm_l")):
        v, f = sdf[name]
        n = M.vertex_normals(v, f)
        p = M.Part("skin_" + name, "skin")
        s, w = D.SHOULDER[side], D.WRIST[side]
        ax = D.norm(w - s)
        e1 = D.norm(np.cross(ax, (0, 1, 0)))
        e2 = np.cross(ax, e1)
        q = v - s
        ang = np.arctan2(q @ e2, q @ e1)
        uv0 = np.stack([ang / TAU * 1.0, (q @ ax) / 0.2], 1)
        p.wrap_u[0] = 1.0
        p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.8)))
        R.weights_arm(p, side)
        out.append(p)
    for side, name in ((1, "foot_r"), (-1, "foot_l")):
        v, f = sdf[name]
        n = M.vertex_normals(v, f)
        p = M.Part("skin_" + name, "skin")
        q = v - D.ANKLE[side]
        ang = np.arctan2(q[:, 0], q[:, 1])
        uv0 = np.stack([ang / TAU, v[:, 2] / 0.2], 1)
        p.wrap_u[0] = 1.0
        p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.8)))
        R.weights_foot(p, side)
        out.append(p)
    # Eyes: front-facing caps of the eyeballs, textured by the same face projection.
    for side in (1, -1):
        p = M.Part(f"eye_{'r' if side > 0 else 'l'}", "eye")
        verts, faces = _sphere_cap(D.EYE[side], D.EYE_R, 14, 7, 115.0, axis=(0, 1, 0))
        p.add(verts, faces, None, face_uv(verts), _cols(len(verts)))
        p.weights["Head"] = np.ones(p.n)
        out.append(p)
    return out


def _sphere_cap(c, r, seg, rings, max_deg, axis=(0, 0, 1)):
    """A sphere cap around `axis` from the pole to max_deg (pole first)."""
    a = D.norm(axis)
    e1 = D.norm(np.cross(a, (0, 0, 1) if abs(a[2]) < 0.9 else (1, 0, 0)))
    e2 = np.cross(a, e1)
    verts = [np.asarray(c) + a * r]
    for i in range(1, rings + 1):
        th = math.radians(max_deg) * i / rings
        for k in range(seg):
            ph = TAU * k / seg
            verts.append(np.asarray(c) + r * (a * math.cos(th) + math.sin(th) * (e1 * math.cos(ph) + e2 * math.sin(ph))))
    faces = []
    for k in range(seg):
        faces.append((0, 1 + k, 1 + (k + 1) % seg))
    for i in range(rings - 1):
        b0 = 1 + i * seg
        b1 = b0 + seg
        for k in range(seg):
            k1 = (k + 1) % seg
            faces.append((b0 + k, b1 + k, b1 + k1, b0 + k1))
    return np.array(verts), faces


def sphere(c, r, seg=8, rings=5, scale=(1, 1, 1)):
    verts = [np.asarray(c) + np.array([0, 0, -r]) * scale]
    for i in range(1, rings):
        th = math.pi * i / rings
        for k in range(seg):
            ph = TAU * k / seg
            verts.append(np.asarray(c) + np.array([math.sin(th) * math.cos(ph), math.sin(th) * math.sin(ph), -math.cos(th)]) * r * np.asarray(scale))
    verts.append(np.asarray(c) + np.array([0, 0, r]) * scale)
    top = len(verts) - 1
    faces = [(0, 1 + (k + 1) % seg, 1 + k) for k in range(seg)]
    for i in range(rings - 2):
        b0 = 1 + i * seg
        b1 = b0 + seg
        for k in range(seg):
            k1 = (k + 1) % seg
            faces.append((b0 + k, b0 + k1, b1 + k1, b1 + k))
    b0 = 1 + (rings - 2) * seg
    faces += [(b0 + k, b0 + (k + 1) % seg, top) for k in range(seg)]
    return np.array(verts), faces


# --- Clothes -----------------------------------------------------------------------------------

def _trim_uv(d, along, valid=None):
    u = 0.35 + 0.30 * (d - 0.004) / TRIM_W
    out = np.stack([u, along / TRIM_V], 1)
    if valid is not None:
        out[~valid] = (-4.0, 0.0)
    return out


def garment_parts(sdf):
    out = []
    # Under-robe (linen).
    v, f = sdf["robe"]
    n = M.vertex_normals(v, f)
    phi = S.azim(v)
    z = v[:, 2]
    p = M.Part("robe", "robe")
    uv0 = np.stack([phi / TAU * 5.0, z / 0.30], 1)
    p.wrap_u[0] = 5.0
    ash = ss(0.45, 0.09, z) * (0.75 + 0.25 * np.sin(phi * 11.0 + 0.7))
    col = _cols(len(v), sway=ss(0.95, 0.1, z), ao=bake_ao(v, n), b=ash)
    p.add(v, [tuple(x) for x in f], uv0, None, col)
    R.weights_garment(p, "robe")
    out.append(p)

    # Over-robe (wool) with the gold trim along the lapels, the front opening and the hem.
    v, f = sdf["over"]
    n = M.vertex_normals(v, f)
    phi = S.azim(v)
    z = v[:, 2]
    rho = np.hypot(v[:, 0], v[:, 1] - S.AXIS_Y)
    p = M.Part("over", "over")
    uv0 = np.stack([phi / TAU * 5.0, z / 0.30], 1)
    p.wrap_u[0] = 5.0
    d_hem = z - S.hem_o(phi)
    d_open = np.where(z < 1.04, (np.abs(phi) - S.open_o(z)) * rho, 9.0)
    d_v = np.where((v[:, 1] > 0) & (z > 1.06), np.abs(v[:, 0]) - 0.25 * (z - 1.105), 9.0)
    along_hem = phi * rho
    d = np.minimum(np.minimum(d_hem, d_open), d_v)
    along = np.where(d == d_hem, along_hem, z)
    uv1 = _trim_uv(d, along)
    col = _cols(len(v), sway=ss(0.9, 0.25, z) * 0.8, ao=bake_ao(v, n), b=ss(0.4, 0.2, z) * 0.35, a=1.0)
    p.add(v, [tuple(x) for x in f], uv0, uv1, col)
    R.weights_garment(p, "over")
    out.append(p)

    # Sash (woven ochre).
    v, f = sdf["sash"]
    n = M.vertex_normals(v, f)
    phi = S.azim(v)
    p = M.Part("sash", "sash")
    uv0 = np.stack([phi / TAU * 6.0, v[:, 2] / 0.14], 1)
    p.wrap_u[0] = 6.0
    p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.7)))
    R.weights_garment(p, "sash")
    out.append(p)
    out += sash_knot()

    # Mantle (darker wool) with the hood on its back; trim down the front edges and the centre back.
    v, f = sdf["mantle"]
    n = M.vertex_normals(v, f)
    phi = S.azim(v)
    z = v[:, 2]
    rho = np.hypot(v[:, 0], v[:, 1] - S.AXIS_Y)
    p = M.Part("mantle", "mantle")
    uv0 = np.stack([phi / TAU * 5.0, z / 0.30], 1)
    p.wrap_u[0] = 5.0
    # Gold trim down the front edges and along the hem (above its ragged teeth); the band coordinate
    # is a min of distances, so it stays continuous across faces.
    d_edge = (np.abs(phi) - S.mantle_edge(z)) * rho
    d_hem = z - (S.hem_m_smooth(phi) + 0.045)
    d = np.minimum(d_edge, np.where(d_hem > -0.01, d_hem, 9.0))
    along = np.where(d == d_edge, z, phi * rho)
    uv1 = _trim_uv(d, along)
    trim_vis = ss(1.34, 1.26, z)
    sway = ss(1.3, 0.45, z)
    col = _cols(len(v), sway=sway, ao=bake_ao(v, n), b=ss(0.6, 0.42, z) * 0.4, a=trim_vis)
    p.add(v, [tuple(x) for x in f], uv0, uv1, col)
    R.weights_garment(p, "mantle")
    out.append(p)
    out += collar_roll()
    out += bracers()
    out += sandals()
    return out


def sash_knot():
    out = []
    phi0 = -0.22
    pk = _on_surface(S.s_raw, phi0, 1.045, 0.010)
    p = M.Part("sash_knot", "sash")
    verts, faces = sphere(pk, 0.026, 8, 5, scale=(1.05, 0.42, 0.75))
    uv = np.stack([verts[:, 0] / 0.1, verts[:, 2] / 0.1], 1)
    p.add(verts, faces, uv, None, _cols(len(verts), ao=0.9))
    p.weights["Hips"] = np.ones(p.n)
    out.append(p)
    # Two hanging ends, ragged at the bottom, in front of the robes.
    for k, (dx, length, width, tilt) in enumerate(((-0.012, 0.37, 0.068, -0.05), (0.020, 0.31, 0.058, 0.09))):
        rows, cols = 12, 4
        verts, uvs, sway = [], [], []
        for r in range(rows):
            t = r / (rows - 1)
            zc = pk[2] - 0.01 - t * length
            for c in range(cols):
                s = c / (cols - 1) - 0.5
                w = width * (0.85 + 0.25 * t)
                x = pk[0] + dx + s * w + tilt * t * 0.3 * length
                zz = zc - (0.018 * abs(math.sin(c * 2.1 + k)) if r == rows - 1 else 0.0)
                verts.append([x, 0.0, zz])
                uvs.append([s * w / 0.14, zz / 0.14])
                sway.append(t)
        verts = np.array(verts)
        # Rest the ribbon on the clothes (in front of the robe / over-robe).
        for i in range(len(verts)):
            verts[i, 1] = 0.10
        verts = _push_y(verts, lambda q: np.minimum(S.u_raw(q), S.o_raw(q)), 0.009 + 0.004 * k)
        p = M.Part(f"sash_end{k}", "sash")
        p.add(verts, M.grid_faces(rows, cols), np.array(uvs), None, _cols(len(verts), sway=np.array(sway), ao=0.85))
        R.weights_chain(p, [("Hips", 0.0)] + [(f"SashEnd{j}", (j - 0.5) / 2.0) for j in (1, 2)], np.array(sway))
        out.append(p)
    return out


def _on_surface(fn, phi, z, clearance):
    """The point on a garment field's surface at an azimuth and height, pushed out by clearance."""
    d = np.array([math.sin(phi), math.cos(phi), 0.0])
    o = np.array([0.0, S.AXIS_Y, z])
    r = 0.05
    for _ in range(60):
        q = (o + d * r)[None, :]
        val = fn(q)[0]
        if val >= clearance:
            break
        r += max(clearance - val, 0.0015)
    return o + d * r


def _push_y(verts, fn, clearance):
    """Moves points backward (toward -Y) onto a field's surface + clearance from in front."""
    out = verts.copy()
    for _ in range(40):
        val = fn(out)
        out[:, 1] -= np.clip(val - clearance, -0.004, 0.02)
    return out


def push_out(pts, fn, clearance, iters=30, eps=0.0015):
    """Pushes points out along the field gradient until fn >= clearance."""
    p = np.asarray(pts, float).copy()
    for _ in range(iters):
        val = fn(p)
        need = clearance - val
        if (need <= 1e-5).all():
            break
        g = np.zeros_like(p)
        for k in range(3):
            dp = np.zeros(3)
            dp[k] = eps
            g[:, k] = (fn(p + dp) - fn(p - dp)) / (2 * eps)
        g /= np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-9)
        p += g * np.maximum(need, 0.0)[:, None]
    return p


def catmull(ctrl, n):
    ctrl = np.asarray(ctrl, float)
    pts = np.vstack([ctrl[0] * 2 - ctrl[1], ctrl, ctrl[-1] * 2 - ctrl[-2]])
    seg = len(ctrl) - 1
    out = []
    for i in range(n):
        t = i / (n - 1) * seg
        k = min(int(t), seg - 1)
        u = t - k
        p0, p1, p2, p3 = pts[k], pts[k + 1], pts[k + 2], pts[k + 3]
        out.append(0.5 * ((2 * p1) + (-p0 + p2) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u * u
                          + (-p0 + 3 * p1 - 3 * p2 + p3) * u ** 3))
    return np.array(out)


def resample(path, n):
    seg = np.linalg.norm(np.diff(path, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.linspace(0, s[-1], n)
    return np.stack([np.interp(t, s, path[:, k]) for k in range(3)], 1)


def collar_roll():
    """The hood's thick rolled edge around the neck, dipping to the clasp at the breastbone."""
    n = 60
    phis = np.linspace(-np.pi, np.pi, n)
    a = np.abs(phis) / np.pi
    zc = 1.386 + (1.446 - 1.386) * ss(0.0, 0.55, a)
    rho = np.interp(a, (0.0, 0.15, 0.5, 1.0), (0.084, 0.092, 0.104, 0.092))
    path = np.stack([np.sin(phis) * rho, S.AXIS_Y + np.cos(phis) * rho, zc], 1)
    path = push_out(path, lambda q: np.minimum(S.m_raw(q), S.sd_head(q)), 0.012)
    path = resample(catmull(path[::3], 48), 48)
    path[-1] = path[0]
    pa = np.abs(np.linspace(-1, 1, len(path)))
    radii = (0.0095 + 0.008 * ss(0.1, 0.7, pa)) * (1.0 + 0.12 * np.sin(np.linspace(0, TAU * 9, len(path))))
    verts, faces, uv = M.tube(path, radii, 7, scale_xy=np.tile([1.0, 0.62], (len(path), 1)), v_scale=1 / 0.3,
                              n1_hint=(0, 0, 1))
    p = M.Part("collar", "mantle")
    p.add(verts, faces, uv * [4, 1], None, _cols(len(verts), ao=0.92, a=0.0))
    R.weights_rigid(p, {"UpperChest": 0.8, "Neck": 0.2})
    out = [p]
    # The carved leaf clasp where the roll meets at the front.
    c = path[0] + np.array([0.0, 0.022, -0.004])
    q = M.Part("clasp", "wood")
    verts, faces = sphere(c, 0.026, 10, 5, scale=(1.0, 0.33, 0.55))
    q.add(verts, faces, np.stack([verts[:, 0] / 0.05 + 0.5, verts[:, 2] / 0.05], 1), None, _cols(len(verts), ao=0.95))
    q.weights["UpperChest"] = np.ones(q.n)
    out.append(q)
    return out


def bracers():
    out = []
    for side in (1, -1):
        e, w = D.ELBOW[side], D.WRIST[side]
        ax = D.norm(w - e)
        e1 = D.norm(np.cross(ax, (0, 0, 1)))
        e2 = np.cross(ax, e1)
        rows, sides = 11, 12
        verts = []
        for r in range(rows):
            t = 0.42 + 0.55 * r / (rows - 1)
            c = e + (w - e) * t
            for k in range(sides + 1):
                a = TAU * k / sides
                d = e1 * math.cos(a) + e2 * math.sin(a)
                verts.append(_ray_out(lambda q: S.sd_arm(q, side), c, d, 0.0028))
        verts = np.array(verts)
        uv = np.array([[k / sides * 2.0, r / (rows - 1) * 0.9] for r in range(rows) for k in range(sides + 1)])
        faces = [tuple(reversed(f)) for f in M.grid_faces(rows, sides + 1)]
        p = M.Part(f"bracer_{side}", "leather")
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.9))
        R.weights_arm(p, side)
        out.append(p)
    return out


def _ray_out(fn, c, d, clearance):
    r = 0.0
    for _ in range(80):
        val = fn((c + d * r)[None, :])[0]
        if val >= clearance:
            return c + d * r
        r += max(clearance - val, 0.0008)
    return c + d * r


def sandals():
    out = []
    for side in (1, -1):
        a = D.ANKLE[side]
        yaw = D.rot((0, 0, 1), -side * D.FOOT_YAW)
        fw = yaw @ np.array([0, 1.0, 0])
        sd = yaw @ np.array([side, 0, 0])
        center = a + fw * 0.055
        center[2] = 0.004
        foot = lambda q, s=side: S.sd_foot(q, s)
        # Sole: the foot's outline at the ground plus a margin, a thin slab.
        n_out = 22
        outline = []
        for k in range(n_out):
            ang = TAU * k / n_out
            d = fw * math.cos(ang) + sd * math.sin(ang)
            outline.append(_ray_out(foot, center, d, 0.004))
        outline = np.array(outline)
        verts = np.vstack([outline * [1, 1, 0] + [0, 0, 0.007], outline * [1, 1, 0] + [0, 0, -0.003],
                           [center * [1, 1, 0] + [0, 0, 0.007], center * [1, 1, 0] + [0, 0, -0.003]]])
        top_c, bot_c = 2 * n_out, 2 * n_out + 1
        faces = []
        for k in range(n_out):
            k1 = (k + 1) % n_out
            faces.append((top_c, k, k1) if side > 0 else (top_c, k1, k))
            faces.append((bot_c, n_out + k1, n_out + k) if side > 0 else (bot_c, n_out + k, n_out + k1))
            faces.append((k, n_out + k, n_out + k1, k1) if side > 0 else (k1, n_out + k1, n_out + k, k))
        p = M.Part(f"sole_{side}", "leather")
        uv = np.stack([verts[:, 0] / 0.12, verts[:, 1] / 0.12], 1)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.7))
        R.weights_foot(p, side)
        out.append(p)
        # Straps: across the toes, over the instep, and criss-crossing up the ankle.
        straps = []
        for t, h in ((0.118, 0.0), (0.07, 0.0)):
            c0 = a + fw * t
            c0[2] = 0.0
            pts = []
            for k in range(11):
                ang = math.pi * k / 10
                d = sd * math.cos(ang) + np.array([0, 0, 1.0]) * math.sin(ang)
                pts.append(_ray_out(foot, c0 + [0, 0, 0.004], d, 0.0025))
            straps.append(np.array(pts))
        for turn in (0.0, math.pi):
            pts = []
            for k in range(19):
                t = k / 18
                zz = 0.035 + t * 0.20
                ang = turn + t * TAU * 1.35 * side
                d = np.array([math.cos(ang), math.sin(ang), 0.0])
                cc = a + (D.KNEE[side] - a) * ((zz - a[2]) / (D.KNEE[side][2] - a[2]))
                cc = np.array([cc[0], cc[1] if zz > a[2] else a[1], zz])
                pts.append(_ray_out(foot, cc, d, 0.0022))
            straps.append(np.array(pts))
        q = M.Part(f"straps_{side}", "leather")
        for pts in straps:
            verts, faces, uv = M.tube(pts, 0.0052, 4, scale_xy=np.tile([1.0, 0.28], (len(pts), 1)), v_scale=1 / 0.05)
            q.add(verts, faces, uv * [0.3, 1], None, _cols(len(verts), ao=0.85))
        R.weights_foot(q, side)
        out.append(q)
    return out


# --- Hair ----------------------------------------------------------------------------------------

BRAID_CTRL = [(0.058, -0.050, 1.556), (0.074, -0.028, 1.492), (0.094, 0.010, 1.428), (0.103, 0.060, 1.345),
              (0.098, 0.096, 1.235), (0.094, 0.110, 1.105), (0.092, 0.114, 0.995)]


def braid_path(side):
    ctrl = np.array(BRAID_CTRL) * [side, 1, 1]
    path = catmull(ctrl, 64)
    roll = collar_path_cache()

    def clear(q):
        d = np.minimum(S.o_raw(q), S.sd_head(q))
        d = np.minimum(d, S.sd_hair(q))
        # Distance to the collar roll's centre line, minus its radius.
        dr = np.min(np.linalg.norm(q[:, None, :] - roll[None, :, :], axis=2), axis=1) - 0.022
        return np.minimum(d, dr)
    path = push_out(path, clear, 0.020)
    # Smooth after the push so the braid flows.
    for _ in range(6):
        path[1:-1] = path[1:-1] * 0.5 + (path[:-2] + path[2:]) * 0.25
    path = push_out(path, clear, 0.019)
    return resample(path, 64)


_ROLL = None


def collar_path_cache():
    global _ROLL
    if _ROLL is None:
        n = 40
        phis = np.linspace(-np.pi, np.pi, n)
        a = np.abs(phis) / np.pi
        zc = 1.386 + (1.446 - 1.386) * ss(0.0, 0.55, a)
        rho = np.interp(a, (0.0, 0.15, 0.5, 1.0), (0.084, 0.092, 0.104, 0.092))
        path = np.stack([np.sin(phis) * rho, S.AXIS_Y + np.cos(phis) * rho, zc], 1)
        _ROLL = push_out(path, lambda q: np.minimum(S.m_raw(q), S.sd_head(q)), 0.012)
    return _ROLL


def braid_strands(path, r0, r1, period=0.052, sides=5):
    """Three interleaved strands around a centre path. Returns (verts, faces, uv, s) lists per strand."""
    t, n1, n2 = M.frames_along(path, (0, 0, 1))
    # n1 should face away from the body (outward) for a pleasing front view.
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    L = seg[-1]
    s = seg / L
    R_ = r0 + (r1 - r0) * s
    out = []
    for i in range(3):
        th = TAU * seg / period + TAU * i / 3
        c = path + n1 * (0.48 * R_ * np.sin(th))[:, None] + n2 * (0.28 * R_ * np.sin(2 * th))[:, None]
        verts, faces, uv = M.tube(c, 0.62 * R_, sides, v_scale=1 / 0.09)
        out.append((verts, faces, uv, np.repeat(s, sides + 1)))
    return out


def hair_parts(sdf):
    out = []
    v, f = sdf["hair"]
    n = M.vertex_normals(v, f)
    p = M.Part("hair", "hair")
    A = D.norm(np.array([0.0, -0.78, -0.62]))
    q = v - S.HAIR_C
    qn = q / np.linalg.norm(q, axis=1, keepdims=True)
    theta = np.arccos(np.clip(qn @ -A, -1, 1))
    e1 = D.norm(np.cross(A, (1, 0, 0)))
    e2 = np.cross(A, e1)
    az = np.arctan2(qn @ e2, qn @ e1)
    uv0 = np.stack([az / TAU * 5.0, theta / np.pi * 2.2], 1)
    p.wrap_u[0] = 5.0
    p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.6)))
    p.weights["Head"] = np.ones(p.n)
    out.append(p)

    for side in (1, -1):
        tag = "R" if side > 0 else "L"
        path = braid_path(side)
        b = M.Part(f"braid_{tag}", "hair")
        for verts, faces, uv, s in braid_strands(path, 0.0215, 0.0145):
            b.add(verts, faces, uv * [0.5, 1], None, _cols(len(verts), sway=s, ao=0.85 + 0.15 * s))
            R.weights_chain_tail(b, len(verts), _braid_chain(tag), s)
        # Tie and tassel at the end.
        end, prev = path[-1], path[-4]
        d = D.norm(end - prev)
        tie, faces, uv = M.tube(np.array([end - d * 0.006, end + d * 0.012]), 0.0125, 8, cap0=False)
        b2 = M.Part(f"tie_{tag}", "leather")
        b2.add(tie, faces, uv, None, _cols(len(tie), sway=1.0, ao=0.9))
        b2.weights[_braid_chain(tag)[-1][0]] = np.ones(b2.n)
        out.append(b2)
        tassel = np.array([end + d * 0.010, end + d * 0.03, end + d * 0.055])
        verts, faces, uv = M.tube(tassel, np.array([0.011, 0.012, 0.003]), 6, cap1=True, v_scale=1 / 0.09)
        b.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=0.8))
        R.weights_chain_tail(b, len(verts), _braid_chain(tag), np.ones(len(verts)))
        out.append(b)
        out += braid_ornaments(path, side, tag)

    # Thin braids from the temples back over the ears to the gathered hair.
    for side in (1, -1):
        ctrl = np.array([(0.060, 0.040, 1.618), (0.071, 0.005, 1.606), (0.066, -0.040, 1.590), (0.040, -0.082, 1.572)]) * [side, 1, 1]
        path = catmull(ctrl, 30)
        path = push_out(path, S.sd_hair, 0.0035)
        verts, faces, uv = M.tube(path, 0.0048, 5, v_scale=1 / 0.03)
        p = M.Part(f"temple_braid_{side}", "hair")
        p.add(verts, faces, uv * [0.3, 1], None, _cols(len(verts), ao=0.9))
        p.weights["Head"] = np.ones(p.n)
        out.append(p)
    # Loose strands framing the face.
    for side in (1, -1):
        for k, (x0, z0, sway) in enumerate(((0.054, 1.628, 0.0), (0.063, 1.612, 0.004))):
            ctrl = np.array([(x0, 0.055, z0), (x0 + 0.012, 0.050, z0 - 0.04), (x0 + 0.016, 0.040, z0 - 0.09),
                             (x0 + 0.012 + sway, 0.034, z0 - 0.14)]) * [side, 1, 1]
            path = catmull(ctrl, 16)
            path = push_out(path, lambda q: np.minimum(S.sd_head(q), S.sd_hair(q)), 0.003)
            radii = np.linspace(0.0024, 0.0007, len(path))
            verts, faces, uv = M.tube(path, radii, 4, v_scale=1 / 0.06)
            p = M.Part(f"strand_{side}_{k}", "hair")
            sw = np.repeat(np.linspace(0, 1, len(path)), 5)
            p.add(verts, faces, uv * [0.15, 1], None, _cols(len(verts), sway=sw, ao=0.9))
            p.weights["Head"] = np.ones(p.n)
            out.append(p)
    out += flower_and_circlet()
    return out


def _braid_chain(tag):
    return [("Head", 0.0)] + [(f"Braid{tag}{j}", (j - 0.5) / 5.0) for j in range(1, 6)]


def card(center, right, up, w, h, atlas, bend=0.0, rows=3):
    """A leaf/flower card from the kit atlas: `rows` x 2 vertices, bent along its length."""
    right = D.norm(right)
    up = D.norm(up)
    normal = np.cross(right, up)
    verts, uv = [], []
    ox, oy = KIT[atlas]
    for r in range(rows):
        t = r / (rows - 1)
        for c in range(2):
            s = c - 0.5
            pos = center + right * s * w + up * (t * h) + normal * bend * t * t
            verts.append(pos)
            uv.append([ox + 0.03 + 0.44 * c, oy + 0.03 + 0.44 * t])
    faces = M.grid_faces(rows, 2)
    return np.array(verts), faces, np.array(uv)


def braid_ornaments(path, side, tag):
    out = []
    t, n1, n2 = M.frames_along(path, (0, 0, 1))
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    s = seg / seg[-1]
    beads_ember = M.Part(f"ember_beads_{tag}", "ember")
    beads_wood = M.Part(f"wood_beads_{tag}", "wood")
    leaves = M.Part(f"braid_leaves_{tag}", "leaf")
    chain = _braid_chain(tag)
    out_dir = lambda i: D.norm(np.array([path[i][0], path[i][1] - S.AXIS_Y + 0.05, 0.0]))
    for k, (u, kind, r) in enumerate(((0.30, "wood", 0.0085), (0.38, "ember", 0.0075), (0.47, "wood", 0.007),
                                      (0.56, "ember", 0.0080), (0.66, "wood", 0.0075), (0.75, "ember", 0.0085),
                                      (0.86, "ember", 0.0070))):
        i = int(u * (len(path) - 1))
        d = out_dir(i)
        d = D.norm(d - t[i] * np.dot(d, t[i]))
        c = path[i] + d * (0.0175 * (1 - 0.3 * u) + r * 0.45)
        verts, faces = sphere(c, r, 7, 4)
        part = beads_ember if kind == "ember" else beads_wood
        uv = np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1)
        part.add(verts, faces, uv, None, _cols(len(verts), sway=u, ao=0.95, b=0.55 + 0.4 * ((k * 37) % 5) / 4.0))
        R.weights_chain_tail(part, len(verts), chain, np.full(len(verts), u))
    for k, (u, atlas, size, flip) in enumerate(((0.22, "leaf_a", 0.045, 1), (0.42, "leaf_b", 0.04, -1),
                                               (0.61, "leaf_a", 0.04, 1), (0.80, "leaf_b", 0.036, -1))):
        i = int(u * (len(path) - 1))
        d = out_dir(i)
        d = D.norm(d - t[i] * np.dot(d, t[i]))
        side_v = D.norm(np.cross(t[i], d)) * flip
        up = D.norm(side_v * 0.8 + d * 0.3 - t[i] * 0.4)
        base = path[i] + d * 0.012
        verts, faces, uv = card(base, np.cross(up, d), up, size * 0.6, size, atlas, bend=0.006)
        leaves.add(verts, faces, uv, None, _cols(len(verts), sway=u, ao=0.95))
        R.weights_chain_tail(leaves, len(verts), chain, np.full(len(verts), u))
    out += [beads_ember, beads_wood, leaves]
    return out


def flower_and_circlet():
    out = []
    # The cream flower behind her left ear.
    c = np.array([-0.071, -0.022, 1.603])
    p = M.Part("flower", "leaf")
    for k in range(2):
        right = D.rot((0, 0, 1), 90 * k + 20) @ np.array([0, 1.0, 0])
        up = D.norm(np.array([-0.6, 0.15, 0.8]))
        right = D.norm(right - up * np.dot(right, up))
        verts, faces, uv = card(c - up * 0.022, right, up, 0.046, 0.046, "flower", bend=-0.004)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=1.0))
    p.weights["Head"] = np.ones(p.n)
    out.append(p)
    # A twig circlet on the hair, an ember between two small leaves at its front.
    cen = np.array([0.0, -0.010, 1.684])
    nrm = D.norm(np.array([0.0, 0.24, 0.97]))
    head_hair = lambda q: np.minimum(S.sd_hair(q), S.sd_head(q))
    e1 = D.norm(np.cross(nrm, (0, 1, 0)))
    e2 = np.cross(nrm, e1)
    ring = []
    for k in range(48):
        a = TAU * k / 48
        d = e1 * math.cos(a) + e2 * math.sin(a)
        ring.append(_ray_out(head_hair, cen, d, 0.0025))
    ring = np.array(ring + [ring[0]])
    wobble = np.sin(np.linspace(0, TAU * 7, len(ring)))[:, None] * nrm * 0.0012
    verts, faces, uv = M.tube(ring + wobble, 0.0026, 6, v_scale=1 / 0.05)
    p = M.Part("circlet", "wood")
    p.add(verts, faces, uv, None, _cols(len(verts), ao=0.95))
    p.weights["Head"] = np.ones(p.n)
    out.append(p)
    front = ring[np.argmax(ring[:, 1])]
    up = D.norm(np.array([0, 0.25, 1.0]))
    gem = M.Part("circlet_ember", "ember")
    verts, faces = bipyramid(front + up * 0.012, up, 0.0055, 0.008, 0.011, 6)
    gem.add(verts, faces, None, None, _cols(len(verts), b=1.0))
    gem.flat = True
    gem.weights["Head"] = np.ones(gem.n)
    out.append(gem)
    lv = M.Part("circlet_leaves", "leaf")
    for s in (1, -1):
        base = front + np.array([s * 0.004, 0.0, 0.004])
        upv = D.norm(np.array([s * 0.8, 0.15, 0.6]))
        verts, faces, uv = card(base, np.cross(upv, (0, 1, 0)), upv, 0.014, 0.024, "leaf_a", bend=0.002)
        lv.add(verts, faces, uv, None, _cols(len(verts), ao=1.0))
    lv.weights["Head"] = np.ones(lv.n)
    out.append(lv)
    return out


def bipyramid(c, axis, r, h_down, h_up, sides):
    axis = D.norm(axis)
    e1 = D.norm(np.cross(axis, (1, 0, 0) if abs(axis[0]) < 0.9 else (0, 1, 0)))
    e2 = np.cross(axis, e1)
    verts = [c - axis * h_down, c + axis * h_up]
    for k in range(sides):
        a = TAU * k / sides
        verts.append(c + r * (e1 * math.cos(a) + e2 * math.sin(a)))
    faces = []
    for k in range(sides):
        a, b = 2 + k, 2 + (k + 1) % sides
        faces.append((1, a, b))
        faces.append((0, b, a))
    return np.array(verts), faces


# --- Staff -----------------------------------------------------------------------------------

def staff_frame():
    A = D.STAFF_AXIS
    e1 = D.norm(np.cross(A, (0, 1, 0)))  # sideways (her left/right)
    e2 = np.cross(A, e1)
    return A, e1, e2


STAFF_SHAFT = 1.76
CRYSTAL_S = 1.895


def staff_parts():
    A, e1, e2 = staff_frame()
    B = D.STAFF_BOTTOM
    grip_s = float(np.dot(D.GRIP - B, A))
    out = []
    wood = M.Part("staff", "wood")
    # Two strands twisting around each other up the shaft, splitting into four branches at the crown.
    n = 60
    s = np.linspace(0.004, STAFF_SHAFT, n)
    for i in range(2):
        th = TAU * s / 0.34 + math.pi * i
        off = 0.0068 * ss(0.0, 0.08, s)
        c = B + np.outer(s, A) + (np.outer(np.cos(th), e1) + np.outer(np.sin(th), e2)) * off[:, None]
        rad = 0.0108 * (0.82 + 0.18 * ss(0.0, 0.1, s))
        verts, faces, uv = M.tube(c, rad, 5, cap0=True, v_scale=1 / 0.45)
        wood.add(verts, faces, uv * [0.35, 1], None, _cols(len(verts), ao=0.9))
    for k in range(4):
        a = math.radians(45 + 90 * k)
        d = e1 * math.cos(a) + e2 * math.sin(a)
        ctrl = [B + A * (STAFF_SHAFT - 0.05) + d * 0.006, B + A * (STAFF_SHAFT + 0.03) + d * 0.026,
                B + A * (STAFF_SHAFT + 0.11) + d * 0.036, B + A * (STAFF_SHAFT + 0.19) + d * 0.022]
        path = catmull(ctrl, 14)
        verts, faces, uv = M.tube(path, np.linspace(0.0085, 0.0018, 14), 5, cap1=True, v_scale=1 / 0.45)
        wood.add(verts, faces, uv * [0.35, 1], None, _cols(len(verts), ao=0.95))
    wood.weights["Staff"] = np.ones(wood.n)
    out.append(wood)
    # Leather: the grip and two thin bands.
    lea = M.Part("staff_leather", "leather")
    for s0, s1, r in ((grip_s - 0.095, grip_s + 0.088, 0.0186), (0.55, 0.585, 0.0178), (1.42, 1.455, 0.0178),
                      (STAFF_SHAFT - 0.07, STAFF_SHAFT - 0.035, 0.0176)):
        path = np.array([B + A * (s0 + (s1 - s0) * k / 4) for k in range(5)])
        verts, faces, uv = M.tube(path, r, 10, v_scale=1 / 0.06)
        lea.add(verts, faces, uv, None, _cols(len(verts), ao=0.85))
    lea.weights["Staff"] = np.ones(lea.n)
    out.append(lea)
    # The ember crystal and the two leaves cradling it.
    gem = M.Part("staff_ember", "ember")
    verts, faces = bipyramid(B + A * CRYSTAL_S, A, 0.022, 0.042, 0.056, 6)
    gem.add(verts, faces, None, None, _cols(len(verts), b=1.0))
    gem.flat = True
    gem.weights["Staff"] = np.ones(gem.n)
    out.append(gem)
    lv = M.Part("staff_leaves", "leaf")
    for sgn in (1, -1):
        base = B + A * (STAFF_SHAFT + 0.03) + e1 * sgn * 0.02
        up = D.norm(A + e1 * sgn * 0.42)
        right = D.norm(np.cross(up, e2)) * sgn
        verts, faces, uv = card(base, right, up, 0.075, 0.16, "leaf_a" if sgn > 0 else "leaf_b", bend=-0.03, rows=5)
        # Cup the leaf toward the crystal.
        lv.add(verts, faces, uv, None, _cols(len(verts), sway=np.linspace(0, 1, len(verts)) * 0.4, ao=1.0))
    lv.weights["Staff"] = np.ones(lv.n)
    out.append(lv)
    # A charm on a cord hanging from the crown: beads and a dry golden leaf.
    top = B + A * (STAFF_SHAFT - 0.03) + e2 * 0.02
    cord = np.array([top - np.array([0, 0, 0.17 * k / 8]) + e2 * 0.004 * k / 8 for k in range(9)])
    verts, faces, uv = M.tube(cord, 0.0016, 4, v_scale=1 / 0.05)
    ch = M.Part("charm_cord", "leather")
    ch.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=0.9))
    ch.weights["StaffCharm"] = np.ones(ch.n)
    out.append(ch)
    beads = M.Part("charm_beads", "wood")
    emb = M.Part("charm_ember", "ember")
    for z, r, kind in ((0.045, 0.0085, "ember"), (0.075, 0.011, "wood"), (0.104, 0.008, "wood"), (0.128, 0.0065, "ember")):
        c = cord[0] - np.array([0, 0, z])
        verts, faces = sphere(c, r, 8, 5)
        tgt = emb if kind == "ember" else beads
        tgt.add(verts, faces, np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1), None, _cols(len(verts), sway=1.0, b=0.45))
    beads.weights["StaffCharm"] = np.ones(beads.n)
    emb.weights["StaffCharm"] = np.ones(emb.n)
    out += [beads, emb]
    dl = M.Part("charm_leaf", "leaf")
    verts, faces, uv = card(cord[-1] + np.array([0, 0, 0.004]), e1, np.array([0, 0, -1.0]), 0.032, 0.05, "leaf_dry", bend=0.004)
    dl.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=1.0))
    dl.weights["StaffCharm"] = np.ones(dl.n)
    out.append(dl)
    return out


def accessory_parts():
    return []


# --- Preview materials (Workbench colours) ------------------------------------------------------

PREVIEW = {
    "skin": (0.55, 0.33, 0.21), "eye": (0.25, 0.16, 0.08), "robe": (0.86, 0.80, 0.66), "over": (0.30, 0.42, 0.20),
    "mantle": (0.22, 0.32, 0.16), "sash": (0.78, 0.53, 0.20), "leather": (0.40, 0.25, 0.14), "hair": (0.07, 0.05, 0.04),
    "wood": (0.62, 0.50, 0.36), "ember": (1.0, 0.5, 0.12), "leaf": (0.35, 0.55, 0.2),
}


def preview_materials():
    import bpy
    for name, c in PREVIEW.items():
        m = bpy.data.materials.get(name)
        if m:
            m.diffuse_color = (*c, 1.0)
