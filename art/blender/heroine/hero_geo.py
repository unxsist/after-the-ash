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
TRIM_W = 0.068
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


def bake_ao(v, n, strength=1.0, step=0.012):
    occ = np.zeros(len(v))
    sca = 1.0
    for k in range(1, 6):
        h = step * k
        d = np.concatenate([scene_sdf(v[i:i + 60000] + n[i:i + 60000] * h) for i in range(0, len(v), 60000)])
        occ += np.maximum(h - d, 0.0) * sca
        sca *= 0.7
    return np.clip(1.0 - occ * 11.0 * strength, 0.22, 1.0)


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
    col = _cols(len(v), ao=np.maximum(bake_ao(v, n, 0.8), 0.6), a=mask)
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
        n0 = M.vertex_normals(v, f)
        fn_ = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
        top = np.abs(fn_[:, 2]) / np.maximum(np.linalg.norm(fn_, axis=1), 1e-12) > 0.42
        v, f, src, lab = M.split_faces(v, f, top.astype(int))
        n = n0[src]
        p = M.Part("skin_" + name, "skin")
        q = v - D.ANKLE[side]
        ang = np.arctan2(q[:, 0], q[:, 1])
        uv0 = np.where(lab[:, None] == 1, v[:, :2] / 0.2, np.stack([ang / TAU * 1.2, v[:, 2] / 0.2], 1))
        p.wrap_u[0] = 1.2
        p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.8)))
        R.weights_foot(p, side)
        out.append(p)
    out += eyes()
    out += lashes()
    return out


IRIS_R = 0.0061      # iris radius on the eyeball (m); heroine_iris.png's iris spans 60% of the image
IRIS_UP = 0.0003     # the upper lid covers the iris's top (a calm gaze), as on the painted face


def eyes():
    """Eyeballs: caps with a slight corneal bulge over the iris. UV = the iris texture (planar along
    the eye's axis), UV2 = the face projection (the shader paints the lid there when she blinks),
    G = occlusion from the lids."""
    out = []
    axis = np.array([0.0, 1.0, 0.0])
    th_i = math.asin(IRIS_R / D.EYE_R)
    for side in (1, -1):
        c = D.EYE[side]
        p = M.Part(f"eye_{'r' if side > 0 else 'l'}", "eye")
        verts, faces = _sphere_cap(c, D.EYE_R, 20, 9, 100.0, axis=axis)
        q = verts - c
        th = np.arccos(np.clip((q @ axis) / D.EYE_R, -1, 1))
        bulge = 0.0008 * np.cos(np.clip(th / th_i, 0, 1) * math.pi / 2) ** 2
        verts = verts + (q / D.EYE_R) * bulge[:, None]
        q = verts - c
        k = 0.30 / IRIS_R
        # Not mirrored: both eyes share one gaze offset in the shader (+u = her right, +v = up).
        uv = np.stack([0.5 + q[:, 0] * k, 0.5 + (q[:, 2] - IRIS_UP) * k], 1)
        n = q / np.linalg.norm(q, axis=1, keepdims=True)
        ao = bake_ao(verts, n, 1.0, step=0.0022)
        p.add(verts, faces, uv, face_uv(verts), _cols(len(verts), ao=ao))
        p.weights["Head"] = np.ones(p.n)
        out.append(p)
    return out


# Where the roots of the lashes run in heroine lashes.png (u, image y from the top), inner corner at the left.
LASH_UP_ROOT = ((0.03, 0.24, 0.49, 0.72, 0.88, 0.95, 0.98), (0.488, 0.423, 0.375, 0.39, 0.439, 0.47, 0.475))
LASH_LOW_ROOT = ((0.03, 0.5, 0.97), (0.585, 0.60, 0.58))


def lashes():
    """M8: eyelashes, cards along the lid margins of the opening (sdf_body.LID_*)."""
    out = M.Part("lashes", "lash")
    ex, ey, ez = D.EYE[1]
    for side in (1, -1):
        for upper in (True, False):
            rows, cols = 4, 13
            verts, uvs = [], []
            dv = 0.37 if upper else 0.13          # atlas height of a strip (image fraction)
            length = 0.0115 if upper else 0.0036  # metres
            for r in range(rows):
                t = r / (rows - 1)
                for c in range(cols):
                    q = -0.97 + 1.94 * c / (cols - 1)
                    root = math.sqrt(max(1.0 - q * q, 0.0))
                    xa = S.LID_X + q * S.LID_W
                    zc = float(S.lid_centre(q))
                    z = ez + zc + (root * S.LID_UP if upper else -root * S.LID_LOW)
                    dx, dz = xa - ex, z - ez
                    rr = D.EYE_R + 0.0012
                    y = ey + math.sqrt(max(rr * rr - dx * dx - dz * dz, 0.0)) + 0.0004
                    # Fanning out from the eye's middle, forward and up (down for the lower lid).
                    fwd = np.array([q * 0.42 * side, 0.74, 0.60 if upper else -0.52])
                    fwd /= np.linalg.norm(fwd)
                    up = np.array([0.0, -0.25, 1.0 if upper else -0.5])
                    pos = np.array([xa * side, y, z]) + fwd * length * t + up * length * 0.30 * t * t
                    verts.append(pos)
                    u = 0.03 + 0.95 * (q + 1.0) / 2.0
                    y0 = float(np.interp(u, *(LASH_UP_ROOT if upper else LASH_LOW_ROOT)))
                    img_y = y0 + 0.012 - dv * t if upper else y0 - 0.008 + dv * t
                    uvs.append([u, 1.0 - img_y])
            verts = np.array(verts)
            base_faces = M.grid_faces(rows, cols)
            out.add(verts, base_faces, np.array(uvs), None, _cols(len(verts), ao=0.8))
    out.weights["Head"] = np.ones(out.n)
    return [out]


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


def _face_mean(a, f):
    return a[f].mean(1)


def _cloth_uv(v, lab_top, scale_u=5.0, v_per=0.30):
    """Tile UVs: around and up the body; surfaces lying flat (shoulders, the cowl's tops) are mapped from above
    instead, or the weave would smear across them."""
    phi = S.azim(v)
    uv = np.stack([phi / TAU * scale_u, v[:, 2] / v_per], 1)
    flat =np.stack([v[:, 0] / v_per, v[:, 1] / v_per], 1)
    return np.where(lab_top[:, None], flat, uv)


def _hem_along(phi, rho, lab_side):
    """Length along a hem, continuous across the back: side 0 runs phi in 0..2pi, side 1 runs -2pi..0."""
    p = np.where(lab_side == 0, np.mod(phi, TAU), -np.mod(-phi, TAU))
    return p * rho


def garment_parts(sdf):
    out = []
    # Under-robe (linen).
    v, f = sdf["robe"]
    n0 = M.vertex_normals(v, f)
    fphi = _face_mean(S.azim(v), f)
    v, f, src, lab = M.split_faces(v, f, (fphi < 0).astype(int))
    n = n0[src]
    phi = S.azim(v)
    z = v[:, 2]
    p = M.Part("robe", "robe")
    uv0 = np.stack([phi / TAU * 5.0, z / 0.30], 1)
    p.wrap_u[0] = 5.0
    ash = ss(0.50, 0.09, z) * (0.75 + 0.25 * np.sin(phi * 11.0 + 0.7))
    col = _cols(len(v), sway=ss(0.95, 0.1, z), ao=bake_ao(v, n), b=ash)
    # UV2: the torn strip above the hem (no gold band on the linen).
    rho = np.hypot(v[:, 0], v[:, 1] - S.AXIS_Y)
    uv1 = _trim_uv(z - (S.hem_u_smooth(phi) + 0.040), _hem_along(phi, rho, lab))
    p.add(v, [tuple(x) for x in f], uv0, uv1, col)
    R.weights_garment(p, "robe")
    out.append(p)

    # Over-robe (wool) with the gold trim along the lapels, the front opening and the hem. Labels: the hem's trim
    # on either side of the back, and the vertical trim; each triangle takes one, so the band turns the corner
    # as a clean mitre.
    v, f = sdf["over"]
    n0 = M.vertex_normals(v, f)
    phi = S.azim(v)
    z = v[:, 2]
    rho = np.hypot(v[:, 0], v[:, 1] - S.AXIS_Y)
    d_hem = z - (S.hem_o(phi) + 0.030)
    d_open = np.where(z < 1.04, (np.abs(phi) - S.open_o(z)) * rho, 9.0)
    d_v = np.where((v[:, 1] > 0) & (z > 1.06), np.abs(v[:, 0]) - 0.25 * (z - 1.105), 9.0)
    d_up = np.minimum(np.maximum(d_open, 0.0), np.maximum(d_v, 0.0))
    fl = np.where(_face_mean(d_hem, f) < _face_mean(d_up, f), np.where(_face_mean(phi, f) >= 0, 0, 1), 2)
    fn = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    ftop = np.abs(fn[:, 2]) / np.maximum(np.linalg.norm(fn, axis=1), 1e-12) > 0.72
    v2, f, src, lab = M.split_faces(v, f, fl + 3 * ftop)
    n = n0[src]
    trim_l, top_l = lab % 3, lab >= 3
    v = v2
    phi, z = phi[src], z[src]
    rho = rho[src]
    uv0 = _cloth_uv(v, top_l)
    p = M.Part("over", "over")
    p.wrap_u[0] = 5.0
    d = np.where(trim_l == 2, d_up[src], d_hem[src])
    along = np.where(trim_l == 2, z, _hem_along(phi, rho, trim_l))
    uv1 = _trim_uv(d, along)
    col = _cols(len(v), sway=ss(0.9, 0.25, z) * 0.8, ao=bake_ao(v, n), b=ss(0.42, 0.2, z) * 0.35, a=1.0)
    p.add(v, [tuple(x) for x in f], uv0, uv1, col)
    R.weights_garment(p, "over")
    out.append(p)

    # Sash (woven ochre): its stripes follow the wraps.
    v, f = sdf["sash"]
    n = M.vertex_normals(v, f)
    phi = S.azim(v)
    p = M.Part("sash", "sash")
    uv0 = np.stack([phi / TAU * 6.0, S.sash_wrap(v)], 1)
    p.wrap_u[0] = 6.0
    p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.7)))
    R.weights_garment(p, "sash")
    out.append(p)
    out += sash_knot()

    # Mantle (darker wool) with the hood on its back; trim down the front edges and along the hem (above its ragged
    # teeth), with the same mitred labels.
    v, f = sdf["mantle"]
    n0 = M.vertex_normals(v, f)
    phi = S.azim(v)
    z = v[:, 2]
    rho = np.hypot(v[:, 0], v[:, 1] - S.AXIS_Y)
    d_edge = (np.abs(phi) - S.mantle_edge(z)) * rho
    d_hem = z - (S.hem_m_smooth(phi) + 0.045)
    d_hem_l = np.where(d_hem > -0.08, d_hem, 9.0)
    fl = np.where(_face_mean(d_hem_l, f) < _face_mean(np.maximum(d_edge, 0.0), f), np.where(_face_mean(phi, f) >= 0, 0, 1), 2)
    fn = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    ftop = np.abs(fn[:, 2]) / np.maximum(np.linalg.norm(fn, axis=1), 1e-12) > 0.62
    v2, f, src, lab = M.split_faces(v, f, fl + 3 * ftop)
    n = n0[src]
    trim_l, top_l = lab % 3, lab >= 3
    v = v2
    phi, z, rho = phi[src], z[src], rho[src]
    p = M.Part("mantle", "mantle")
    uv0 = _cloth_uv(v, top_l)
    p.wrap_u[0] = 5.0
    d = np.where(trim_l == 2, np.maximum(d_edge[src], 0.0), d_hem_l[src])
    along = np.where(trim_l == 2, z, _hem_along(phi, rho, trim_l))
    uv1 = _trim_uv(d, along)
    trim_vis = ss(1.34, 1.26, z)
    sway = ss(1.3, 0.45, z)
    col = _cols(len(v), sway=sway, ao=bake_ao(v, n), b=ss(0.6, 0.42, z) * 0.4, a=trim_vis)
    p.add(v, [tuple(x) for x in f], uv0, uv1, col)
    R.weights_garment(p, "mantle")
    out.append(p)
    out += mantle_motifs(p, n)
    out += hood_charm()
    out += collar_roll()
    out += bracers()
    out += sandals()
    return out


SASH_KNOT_PHI = 0.46   # the knot sits at her right front (as on the concept)


def sash_knot():
    out = []
    phi0 = SASH_KNOT_PHI
    pk = _on_surface(S.s_raw, phi0, 1.045, 0.005)
    p = M.Part("sash_knot", "sash")
    fwd = D.norm(np.array([math.sin(phi0), math.cos(phi0), 0.0]))
    side = np.cross(np.array([0, 0, 1.0]), fwd)
    Rk = np.stack([side, fwd, np.array([0, 0, 1.0])], 1)
    # A knot of two lobes and the wrap that binds them.
    for c, r, sc in (((0.0, 0.003, -0.002), 0.017, (1.0, 0.56, 1.3)), ((-0.026, -0.001, 0.005), 0.020, (1.35, 0.42, 0.82)),
                     ((0.026, -0.002, -0.004), 0.018, (1.3, 0.40, 0.78))):
        verts, faces = sphere(np.zeros(3), r, 14, 9, scale=sc)
        # Pulled creases running around the knot.
        lat = np.arctan2(verts[:, 2], verts[:, 0])
        verts = verts * (1.0 + 0.07 * np.sin(lat * 5.0 + c[0] * 90.0))[:, None]
        verts = verts @ Rk.T + pk + Rk @ np.array(c)
        uv = np.stack([np.arctan2(verts[:, 2] - pk[2], verts[:, 0] - pk[0]) / TAU * 2.0, np.linalg.norm(verts - pk, axis=1) / 0.03], 1)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.85))
    p.weights["Hips"] = np.ones(p.n)
    out.append(p)
    # Two long hanging ends, rippled, frayed at the bottom, in front of the robes.
    for k, (dx, length, width, tilt) in enumerate(((-0.010, 0.43, 0.066, -0.04), (0.022, 0.35, 0.056, 0.10))):
        rows, cols = 22, 7
        verts, uvs, sway = [], [], []
        for r in range(rows):
            t = r / (rows - 1)
            zc = pk[2] - 0.012 - t * length
            for c in range(cols):
                s_ = c / (cols - 1) - 0.5
                w = width * (0.80 + 0.22 * t)
                x = pk[0] + dx + s_ * w + tilt * t * 0.3 * length + 0.006 * math.sin(t * 7.0 + k)
                zz = zc - (0.016 * abs(math.sin(c * 2.3 + k * 1.7)) if r == rows - 1 else 0.0)
                verts.append([x, 0.0, zz])
                uvs.append([zz / 0.094, 0.5 + s_ * 0.98])
                sway.append(t)
        verts = np.array(verts)
        verts[:, 1] = 0.12
        verts = _push_y(verts, lambda q: np.minimum(S.u_raw(q), S.o_raw(q)), 0.010 + 0.005 * k)
        # Soft ripples across the cloth.
        cc = (np.arange(len(verts)) % cols) / (cols - 1)
        rr = (np.arange(len(verts)) // cols) / (rows - 1)
        verts[:, 1] += (0.0045 * np.sin(cc * math.pi * 2 + rr * 7.0 + k) + 0.0022 * np.sin(cc * math.pi * 5 - rr * 11.0)) * (0.35 + rr)
        p = M.Part(f"sash_end{k}", "sash")
        p.add(verts, M.grid_faces(rows, cols), np.array(uvs), None, _cols(len(verts), sway=np.array(sway), ao=0.85))
        # M8: they ride on the robes (the same weights as the cloth under them), so they never sink into it; the shader's
        # flutter keeps them alive.
        R.weights_garment(p, "over")
        out.append(p)
    return out


def _ray_tris(o, d, V, F):
    """Nearest hit of rays (o + t d) with a triangle mesh: (t, triangle index, barycentrics u, v)."""
    v0 = V[F[:, 0]]
    e1 = V[F[:, 1]] - v0
    e2 = V[F[:, 2]] - v0
    out = []
    for oi, di in zip(o, d):
        pv = np.cross(di, e2)
        det = np.einsum("ij,ij->i", e1, pv)
        ok = np.abs(det) > 1e-12
        inv = np.where(ok, 1.0 / np.where(ok, det, 1.0), 0.0)
        tv = oi - v0
        u = np.einsum("ij,ij->i", tv, pv) * inv
        qv = np.cross(tv, e1)
        v = (qv @ di) * inv
        t = np.einsum("ij,ij->i", e2, qv) * inv
        hit = ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 0)
        if not hit.any():
            out.append(None)
            continue
        k = np.where(hit, t, np.inf).argmin()
        out.append((t[k], k, u[k], v[k]))
    return out


MOTIF_W = 0.262   # share of motif.png's width the motif fills (art/tools/heroine_textures.py prints it)
MOTIF_H = 0.92    # and of its height (from the bottom edge)


def mantle_motifs(mantle, normals):
    """The gold vine embroidery on the back of the mantle: decal patches lying on its (decimated)
    surface, with the mantle's own bone weights and sway, so they move as one cloth."""
    V = mantle.verts
    F = np.array([f_ for f_ in mantle.faces if len(f_) == 3])
    W = {b: w for b, w in mantle.weights.items()}
    part = M.Part("mantle_motif", "thread")
    for phi_c, z0, height in ((math.pi, 0.40, 0.54), (math.pi - 0.70, 0.50, 0.36), (-math.pi + 0.70, 0.50, 0.36)):
        # Fine enough to follow the deep folds (a coarser patch cuts through them).
        cols, rows = 15, 41
        span = MOTIF_W + 0.10                  # the patch covers the motif plus a margin (texture units)
        tex_w = span * height / MOTIF_H        # metres
        # Start just above the ragged hem under the whole patch.
        phis = phi_c + np.linspace(-0.5, 0.5, 41) * tex_w / 0.24
        z0 = max(z0, float(S.hem_m(phis).max()) + 0.012)
        o, d, uvs = [], [], []
        for r in range(rows):
            vv = r / (rows - 1)
            z = z0 + vv * height / MOTIF_H
            for c in range(cols):
                uu = c / (cols - 1) - 0.5
                rho = 0.24
                phi = phi_c + uu * tex_w / rho
                o.append([0.0, S.AXIS_Y, z])
                d.append([math.sin(phi), math.cos(phi), 0.0])
                uvs.append([0.5 + uu * span, vv])
        hits = _ray_tris(np.array(o), np.array(d), V, F)
        verts, wts, cols_ = [], {b: [] for b in W}, []
        misses = sum(h is None for h in hits)
        if misses > 6:
            print(f"  mantle motif at {phi_c:.2f}: {misses} rays missed the mantle")
            continue
        for k in range(len(hits)):
            if hits[k] is None:
                near = [hits[j] for j in (k - 1, k + 1, k - cols, k + cols) if 0 <= j < len(hits) and hits[j] is not None]
                hits[k] = near[0]
        for h, oi, di in zip(hits, o, d):
            t, k, bu, bv = h
            tri = F[k]
            bary = np.array([1 - bu - bv, bu, bv])
            nrm = (normals[tri] * bary[:, None]).sum(0)
            nrm /= np.linalg.norm(nrm)
            verts.append(np.asarray(oi) + np.asarray(di) * t + nrm * 0.0022)
            for b in W:
                wts[b].append(float(W[b][tri] @ bary))
            cols_.append(mantle.col[tri].T @ bary)
        base = part.add(np.array(verts), [tuple(reversed(f_)) for f_ in M.grid_faces(rows, cols)], np.array(uvs), None, np.array(cols_))
        for b in W:
            if b not in part.weights:
                part.weights[b] = np.zeros(part.n)
            part.weights[b][base:] = wts[b]
    print(f"  mantle motifs: {part.n} verts")
    return [part] if part.n else []


def hood_charm():
    """A cord of beads and a leaf hanging from the hood's point."""
    tip = S.HOOD_TIP + np.array([0.0, -0.006, -0.004])
    cord = np.array([tip - np.array([0, 0.004 * k / 8, 0.105 * k / 8]) for k in range(9)])
    out = []
    verts, faces, uv = M.tube(cord, 0.0015, 4, v_scale=1 / 0.05)
    c = M.Part("hood_cord", "leather")
    c.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=0.9))
    beads = {"wood": M.Part("hood_beads", "wood"), "amber": M.Part("hood_amber", "amber")}
    for z, r, kind in ((0.020, 0.0075, "wood"), (0.040, 0.0090, "amber"), (0.060, 0.0070, "wood"), (0.077, 0.0062, "amber")):
        verts, faces = sphere(cord[0] - np.array([0, 0, z]), r, 9, 6, scale=(1, 1, 0.85))
        beads[kind].add(verts, faces, np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1), None,
                        _cols(len(verts), sway=1.0, b=0.6))
    lf = M.Part("hood_leaf", "leaf")
    verts, faces, uv = card(cord[-1] + np.array([0, 0, 0.004]), np.array([1.0, 0, 0]), np.array([0, 0.15, -1.0]),
                            0.026, 0.042, "leaf_a", bend=-0.004, rows=3, cols=3, fold=0.15)
    lf.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=0.95))
    for q in (c, beads["wood"], beads["amber"], lf):
        q.weights["HoodCharm"] = np.ones(q.n)
        out.append(q)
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


CLASP_W = 0.078      # the carved leaf at her breastbone, metres long (clasp.png is square; its alpha cuts the shape)


def collar_roll():
    """M8: the carved leaf clasp where the cowl's folds meet in front (clasp.png, alpha-cut, gently domed)."""
    path, _ = S.cowl_path()
    front = path[len(path) // 2]
    up = D.norm(np.array([0.0, 0.25, 1.0]))
    right = np.array([1.0, 0.0, 0.0])
    out_v = np.cross(right, up)      # toward her front
    if out_v[1] < 0:
        out_v = -out_v
    c = push_out((front + out_v * 0.012)[None, :], S.sd_cowl, 0.0035)[0]
    q = M.Part("clasp", "clasp")
    rows, cols = 7, 11
    verts, uvs = [], []
    for r in range(rows):
        t = r / (rows - 1)
        for k in range(cols):
            u = k / (cols - 1)
            x = (u - 0.5) * CLASP_W
            y = (t - 0.5) * CLASP_W
            dome = 0.0060 * (1.0 - (2 * u - 1) ** 2) * (1.0 - (2 * t - 1) ** 2)
            verts.append(c + right * x + up * y + out_v * dome)
            uvs.append([u, t])
    faces = M.grid_faces(rows, cols)
    fn0 = np.cross(np.array(verts[faces[0][1]]) - verts[faces[0][0]], np.array(verts[faces[0][2]]) - verts[faces[0][0]])
    if fn0 @ out_v < 0:
        faces = [tuple(reversed(f)) for f in faces]
    q.add(np.array(verts), faces, np.array(uvs), None, _cols(rows * cols, ao=0.95))
    q.weights["UpperChest"] = np.ones(q.n)
    return [q]


def bracers():
    out = []
    for side in (1, -1):
        e, w = D.ELBOW[side], D.WRIST[side]
        ax = D.norm(w - e)
        e1 = D.norm(np.cross(ax, (0, 0, 1)))
        e2 = np.cross(ax, e1)
        rows, sides = 13, 14
        verts = []
        for r in range(rows):
            t = 0.40 + 0.56 * r / (rows - 1)
            c = e + (w - e) * t
            for k in range(sides + 1):
                a = TAU * k / sides
                d = e1 * math.cos(a) + e2 * math.sin(a)
                # Raised at the cuffs.
                cuff = 0.0012 * (1.0 - min(r, rows - 1 - r) / 2.0) if min(r, rows - 1 - r) < 2 else 0.0
                verts.append(_ray_out(lambda q: S.sd_arm(q, side), c, d, 0.0028 + cuff))
        verts = np.array(verts)
        length = np.linalg.norm(w - e) * 0.56
        uv = np.array([[k / sides * 1.5, r / (rows - 1) * length / 0.075] for r in range(rows) for k in range(sides + 1)])
        faces = [tuple(reversed(f)) for f in M.grid_faces(rows, sides + 1)]
        p = M.Part(f"bracer_{side}", "wrap")
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.9))
        R.weights_arm(p, side)
        out.append(p)
        # Two thin bangles just past the bracer, toward the hand.
        q = M.Part(f"bangles_{side}", "wood")
        for t, r in ((1.0, 0.0024), (1.045, 0.0020)):
            c = e + (w - e) * t
            ring = np.array([_ray_out(lambda q_: S.sd_arm(q_, side), c, e1 * math.cos(a) + e2 * math.sin(a), 0.0036)
                             for a in np.linspace(0, TAU, 17)])
            verts, faces, uv = M.tube(ring, r, 5, v_scale=1 / 0.05)
            q.add(verts, faces, uv, None, _cols(len(verts), ao=0.85))
        R.weights_arm(q, side)
        out.append(q)
    return out


def _ray_out(fn, c, d, clearance):
    r = 0.0
    for _ in range(80):
        val = fn((c + d * r)[None, :])[0]
        if val >= clearance:
            return c + d * r
        r += max(clearance - val, 0.0008)
    return c + d * r


def strap_ribbon(pts, fn, half_w, thick=0.0016):
    """A flat strap lying on a field's surface: verts, faces, uv (across, along), outward facing."""
    pts = np.asarray(pts, float)
    t = np.gradient(pts, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    n = _field_normal(fn, pts)
    n = n - t * np.einsum("ij,ij->i", n, t)[:, None]
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    b = np.cross(t, n)
    corners = ((thick, half_w), (-0.0008, half_w), (-0.0008, -half_w), (thick, -half_w), (thick, half_w))
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))])
    verts, uv = [], []
    for i in range(len(pts)):
        for k, (cn, cb) in enumerate(corners):
            verts.append(pts[i] + n[i] * cn + b[i] * cb)
            uv.append([(0.5 + cb / max(half_w, 1e-6) * 0.5) * 0.25, seg[i] / 0.08])
    faces = [tuple(reversed(f)) for f in M.grid_faces(len(pts), 5)]
    return np.array(verts), faces, np.array(uv)


def sandals():
    """M8: sandals as on the concept: a thin sole following the foot and flat leather straps over the toes and the instep,
    around the heel and criss-crossing up the ankle."""
    out = []
    for side in (1, -1):
        a = D.ANKLE[side]
        yaw = D.rot((0, 0, 1), -side * D.FOOT_YAW)
        fw = yaw @ np.array([0, 1.0, 0])
        sd = yaw @ np.array([side, 0, 0])
        center = a + fw * 0.058
        center[2] = 0.012   # inside the foot, so the outline's rays start from within it
        foot = lambda q, s_=side: S.sd_foot(q, s_)
        # Sole: the foot's footprint (its silhouette from above, toes included) plus a margin, with a small bevel.
        n_out = 44
        outline = []
        radii = np.linspace(0.015, 0.22, 165)
        for k in range(n_out):
            ang = TAU * k / n_out
            d = fw * math.cos(ang) + sd * math.sin(ang)
            best = 0.015
            for zz in (0.008, 0.014, 0.022, 0.032, 0.045):
                q_ = center * [1, 1, 0] + np.outer(radii, d) + np.array([0, 0, zz])
                inside = S.sd_foot(q_, side) < 0.004
                if inside.any():
                    best = max(best, float(radii[np.nonzero(inside)[0].max()]))
            outline.append(center * [1, 1, 0] + d * best)
        outline = np.array(outline)
        # Smooth the outline: the toes leave notches a sole wouldn't follow.
        for _ in range(4):
            outline = outline * 0.5 + (np.roll(outline, 1, 0) + np.roll(outline, -1, 0)) * 0.25
        centre_flat = center * [1, 1, 0]
        rim_in = centre_flat + (outline * [1, 1, 0] - centre_flat) * 0.985
        verts = np.vstack([rim_in + [0, 0, 0.0062], outline * [1, 1, 0] + [0, 0, 0.0045], outline * [1, 1, 0] + [0, 0, -0.0035],
                           [centre_flat + [0, 0, 0.0062], centre_flat + [0, 0, -0.0035]]])
        top_c, bot_c = 3 * n_out, 3 * n_out + 1
        faces = []
        for k in range(n_out):
            k1 = (k + 1) % n_out
            if side > 0:
                faces.append((top_c, k, k1))
                faces.append((k, n_out + k, n_out + k1, k1))
                faces.append((n_out + k, 2 * n_out + k, 2 * n_out + k1, n_out + k1))
                faces.append((bot_c, 2 * n_out + k1, 2 * n_out + k))
            else:
                faces.append((top_c, k1, k))
                faces.append((k1, n_out + k1, n_out + k, k))
                faces.append((n_out + k1, 2 * n_out + k1, 2 * n_out + k, n_out + k))
                faces.append((bot_c, 2 * n_out + k, 2 * n_out + k1))
        p = M.Part(f"sole_{side}", "leather")
        uv = np.stack([verts[:, 0] / 0.09, verts[:, 1] / 0.09], 1)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.75))
        R.weights_foot(p, side)
        out.append(p)
        # Straps.
        straps = []
        for t, w in ((0.122, 0.0060), (0.085, 0.0050), (0.048, 0.0062)):
            c0 = a + fw * t
            c0[2] = 0.018
            pts = []
            for k in range(17):
                ang = math.pi * k / 16
                d = sd * math.cos(ang) + np.array([0, 0, 1.0]) * math.sin(ang)
                pts.append(_ray_out(foot, c0, d, 0.0009))
            # Down to the sole at both ends.
            pts = [pts[0] * [1, 1, 0] + np.array([0, 0, 0.004])] + pts + [pts[-1] * [1, 1, 0] + np.array([0, 0, 0.004])]
            straps.append((resample(np.array(pts), 19), w))
        # Around the heel, from the sole's sides.
        c0 = a - fw * 0.012
        c0[2] = 0.040
        pts = []
        for k in range(17):
            ang = math.pi * k / 16
            d = sd * math.cos(ang) - fw * math.sin(ang)
            pts.append(_ray_out(foot, c0, d, 0.0009))
        straps.append((np.array(pts), 0.0052))
        # Criss-crossing up the ankle.
        for turn in (0.0, math.pi):
            pts = []
            for k in range(31):
                t = k / 30
                zz = 0.050 + t * 0.235
                ang = turn + t * TAU * 1.6 * side
                d = np.array([math.cos(ang), math.sin(ang), 0.0])
                cc = a + (D.KNEE[side] - a) * ((zz - a[2]) / (D.KNEE[side][2] - a[2]))
                cc = np.array([cc[0], cc[1] if zz > a[2] else a[1], zz])
                pts.append(_ray_out(foot, cc, d, 0.0009))
            straps.append((np.array(pts), 0.0044))
        q = M.Part(f"straps_{side}", "leather")
        for pts, w in straps:
            verts, faces, uv = strap_ribbon(pts, foot, w)
            q.add(verts, faces, uv, None, _cols(len(verts), ao=0.88))
        R.weights_foot(q, side)
        out.append(q)
    return out


# --- Hair ----------------------------------------------------------------------------------------

BRAID_CTRL = [(0.056, -0.052, 1.556), (0.068, -0.032, 1.510), (0.080, 0.004, 1.482), (0.092, 0.048, 1.436),
              (0.103, 0.090, 1.345), (0.098, 0.112, 1.205), (0.094, 0.116, 1.075), (0.092, 0.118, 0.985)]


def braid_path(side):
    ctrl = np.array(BRAID_CTRL) * [side, 1, 1]
    path = catmull(ctrl, 110)

    def clear(q):
        d = np.minimum(S.o_raw(q), S.sd_head(q))
        d = np.minimum(d, S.sd_hair(q))
        # The cowl's folds.
        return np.minimum(d, S.sd_cowl(q))
    path = push_out(path, clear, 0.0185)
    # Smooth after the push so the braid flows.
    for _ in range(40):
        path[1:-1] = path[1:-1] * 0.5 + (path[:-2] + path[2:]) * 0.25
    path = push_out(path, clear, 0.015)
    for _ in range(10):
        path[1:-1] = path[1:-1] * 0.5 + (path[:-2] + path[2:]) * 0.25
    return resample(path, 110)


_ROLL = None


def collar_path_cache():
    global _ROLL
    if _ROLL is None:
        _ROLL = S.cowl_path()
    return _ROLL


def braid_lobes(path, r0, r1, rings=(9, 6), sides=(7, 4), seed=0):
    """M8: a plait built from its visible parts: overlapping lobes of hair, slanting left and right in turn around the
    braid, one column on its outer face and one on its inner face. (A tube along each strand folds through itself:
    the strand's curve is tighter than its own radius.) Returns a list of (verts, faces, uv, s, ao) per lobe; `s` is
    the position along the braid (for its weights)."""
    rng = np.random.default_rng(seed)
    t, _, _ = M.frames_along(path, (0, 0, 1))
    # The frame's outward axis points away from the body, so the outer lobes face the viewer.
    out_d = np.stack([path[:, 0], path[:, 1] - S.AXIS_Y + 0.05, np.zeros(len(path))], 1)
    out_d = out_d - t * np.einsum("ij,ij->i", out_d, t)[:, None]
    out_d /= np.maximum(np.linalg.norm(out_d, axis=1, keepdims=True), 1e-9)
    # Smooth the frame along the braid, then re-orthogonalise.
    for _ in range(12):
        out_d[1:-1] = out_d[1:-1] * 0.5 + (out_d[:-2] + out_d[2:]) * 0.25
    out_d = out_d - t * np.einsum("ij,ij->i", out_d, t)[:, None]
    out_d /= np.maximum(np.linalg.norm(out_d, axis=1, keepdims=True), 1e-9)
    lat = np.cross(t, out_d)
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    L = seg[-1]

    def at(arr, sv):
        return np.stack([np.interp(sv, seg, arr[:, k]) for k in range(3)], -1)

    def rad_at(sv):
        return r0 + (r1 - r0) * np.clip(sv / L, 0, 1)

    lobes = []
    for face, ring_n, side_n in ((0, rings[0], sides[0]), (1, rings[1], sides[1])):
        sv = 0.25 * rad_at(0.0) * (1 + face)
        sgn = 1.0
        while sv < L - 0.3 * rad_at(L):
            R_ = rad_at(sv)
            half = 1.42 * R_             # half the lobe's length along the braid
            a = np.linspace(-1.0, 1.0, ring_n)
            # Centre line: a short helical arc around the braid.
            th = (0.0 if face == 0 else np.pi) + sgn * a * np.radians(50.0)
            sa = sv + a * half
            sa_c = np.clip(sa, 0.0, L)
            P, O, La, T = at(path, sa_c), at(out_d, sa_c), at(lat, sa_c), at(t, sa_c)
            # Lobes rise toward their upper... they rest under the next one: the far end dives in.
            prof = np.maximum(1.0 - a * a, 0.0) ** 0.42
            radial = R_ * (0.46 + 0.16 * prof - 0.05 * a)
            C = P + (O * np.cos(th)[:, None] + La * np.sin(th)[:, None]) * radial[:, None]
            axis = np.gradient(C, axis=0)
            axis /= np.maximum(np.linalg.norm(axis, axis=1, keepdims=True), 1e-9)
            out_v = C - P
            out_v = out_v - axis * np.einsum("ij,ij->i", out_v, axis)[:, None]
            out_v /= np.maximum(np.linalg.norm(out_v, axis=1, keepdims=True), 1e-9)
            side_v = np.cross(axis, out_v)
            w = 0.56 * R_ * np.maximum(prof, 0.10)
            h = 0.42 * R_ * np.maximum(prof, 0.10)
            ang = np.linspace(0.0, TAU, side_n + 1)
            ca, sn = np.cos(ang)[None, :, None], np.sin(ang)[None, :, None]
            verts = (C[:, None, :] + side_v[:, None, :] * (w[:, None, None] * ca) + out_v[:, None, :] * (h[:, None, None] * sn)).reshape(-1, 3)
            u0 = float(rng.uniform(0.0, 1.0))
            uv = np.stack(np.meshgrid(u0 + np.linspace(0.0, 0.26, side_n + 1), a * half / 0.22 + float(rng.uniform(0, 1))), -1).reshape(-1, 2)
            faces = M.grid_faces(ring_n, side_n + 1)
            faces = [tuple(reversed(x)) for x in faces]
            s_v = np.repeat(sa_c / L, side_n + 1)
            ao_end = 0.42 + 0.58 * np.repeat(prof, side_n + 1)
            ao_side = 0.74 + 0.26 * np.tile(np.clip(np.sin(ang) * 0.7 + 0.5, 0, 1), ring_n)
            lobes.append((verts, faces, uv, s_v, ao_end * ao_side))
            sv += 0.92 * R_
            sgn = -sgn
    return lobes


def braid_strands(path, r0, r1, period=0.054, sides=5):
    """Three interleaved strands around a centre path. Returns (verts, faces, uv, s, ao) per strand: `ao` darkens
    a strand where it dives under the others and on its side facing them, so the plait reads from afar."""
    t, n1, n2 = M.frames_along(path, (0, 0, 1))
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    L = seg[-1]
    s = seg / L
    R_ = r0 + (r1 - r0) * s
    out = []
    for i in range(3):
        th = TAU * seg / period + TAU * i / 3
        c = path + n1 * (0.46 * R_ * np.sin(th))[:, None] + n2 * (0.30 * R_ * np.sin(2 * th))[:, None]
        # Each strand swells where it crosses over the others and pinches where it dives under.
        rad = 0.66 * R_ * (1.0 + 0.10 * np.cos(2 * th))
        verts, faces, uv = M.tube(c, rad, sides, v_scale=1 / 0.09)
        # 0 where the strand faces the braid's axis, 1 on the outside.
        centre = np.repeat(path, sides + 1, axis=0)
        strand = np.repeat(c, sides + 1, axis=0)
        out_d = verts - strand
        to_axis = centre - strand
        facing = np.einsum("ij,ij->i", out_d, to_axis) / np.maximum(
            np.linalg.norm(out_d, axis=1) * np.linalg.norm(to_axis, axis=1), 1e-9)
        depth = np.repeat(0.5 + 0.5 * np.sin(2 * th), sides + 1)
        ao = (0.42 + 0.58 * ss(0.65, -0.35, facing)) * (0.62 + 0.38 * depth)
        out.append((verts, faces, uv, np.repeat(s, sides + 1), ao))
    return out


# Hair-card atlas (heroine_hair_cards.png after art/tools/heroine_textures.py): 8 locks in columns of
# 1/8 of the width, root at the top (v = 1), tips toward v = 0.05. Columns 0-4 dense, 5-7 wisps.
HAIR_GATHER = np.array([0.0, -0.066, 1.548])


def hair_ribbon(path, nrm, width, col, lift_curl=0.25, cols=3, v_span=(0.99, 0.04)):
    """A hair card along `path` lying on a surface (normals `nrm`): verts, faces, uv, s (0..1)."""
    path = np.asarray(path, float)
    t = np.gradient(path, axis=0)
    t /= np.maximum(np.linalg.norm(t, axis=1, keepdims=True), 1e-9)
    side = np.cross(nrm, t)
    side /= np.maximum(np.linalg.norm(side, axis=1, keepdims=True), 1e-9)
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    sl = seg / max(seg[-1], 1e-9)
    width = np.broadcast_to(np.asarray(width, float), (len(path),))
    verts, uv = [], []
    for i in range(len(path)):
        for c in range(cols):
            a_ = c / (cols - 1) - 0.5
            # The card's edges curl down toward the scalp, so it reads as a rounded lock.
            verts.append(path[i] + side[i] * a_ * width[i] - nrm[i] * lift_curl * (2 * a_) ** 2 * width[i] * 0.25)
            uv.append([(col + 0.5 + a_ * 0.92) / 8.0, v_span[0] + (v_span[1] - v_span[0]) * sl[i]])
    faces = [tuple(reversed(f_)) for f_ in M.grid_faces(len(path), cols)]
    return np.array(verts), faces, np.array(uv), np.repeat(sl, cols)


def _field_normal(fn, p, eps=0.0012):
    g = np.zeros_like(p)
    for k in range(3):
        dp = np.zeros(3)
        dp[k] = eps
        g[:, k] = fn(p + dp) - fn(p - dp)
    return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-12)


def trace_lock(root, length, clearance, fn, step=0.008, target=HAIR_GATHER, droop=0.0, wave=0.0, seed=0.0, part=0.0):
    """Follows the scalp from `root` toward `target` (the gather at the back), `clearance` (a value or
    a function of s) above the surface field `fn`. Returns the path and the surface normals."""
    n = max(int(length / step), 3)
    pts = [np.asarray(root, float)]
    for i in range(1, n):
        p0 = pts[-1]
        nr = _field_normal(fn, p0[None, :])[0]
        # Combed straight back over the crown first (the gather is almost opposite the hairline, so
        # aiming at it from the front would run down the forehead), then toward the gather.
        to_t = D.norm(target - p0)
        k = float(ss(0.03, -0.03, p0[1] - target[1] - 0.04))
        d = np.array([0.0, -1.0, -0.12]) * (1.0 - k) + to_t * k
        d = d + np.array([0.0, 0.0, -droop])
        # The centre part: near the front of the crown the hair first falls away to its side.
        if part:
            d = d + np.array([part * 0.9 * float(ss(0.045, 0.0, abs(p0[0]))) * float(ss(-0.03, 0.04, p0[1]))
                              * float(ss(1.63, 1.665, p0[2])), 0.0, 0.0])
        d = d - nr * np.dot(d, nr)
        d /= max(np.linalg.norm(d), 1e-9)
        side = np.cross(nr, d)
        d = D.norm(d + side * wave * math.sin(i * 0.9 + seed))
        q = p0 + d * step
        cl = clearance(i / (n - 1)) if callable(clearance) else clearance
        q = push_out(q[None, :], fn, cl)[0]
        # Pull back down to the clearance shell (push_out only pushes outward).
        val = fn(q[None, :])[0]
        q = q - _field_normal(fn, q[None, :])[0] * max(val - cl, 0.0)
        pts.append(q)
        if np.linalg.norm(target - q) < 0.022:
            break
    path = np.array(pts)
    return path, _field_normal(fn, path)


# M8: the atlas's columns (hair_locks.png, 8 columns, root at the top): 0-2 dense, 3-4 S-waved, 5 a curl, 6-7 wisps.
BRAID_ROOT = {sd: np.array([sd * 0.054, -0.058, 1.552]) for sd in (1, -1)}


def flow_lock(root, side, max_len, clearance, fn, step=0.011, wave=0.0, seed=0.0, part=1.0):
    """M8: a lock combed from the centre part over the scalp to its side's braid: it follows the direction to the
    braid's root along the surface, so the hair sweeps out from the part, around the temple and back over the ear."""
    target = BRAID_ROOT[side]
    n = max(int(max_len / step), 3)
    pts = [np.asarray(root, float)]
    for i in range(1, n):
        p0 = pts[-1]
        nr = _field_normal(fn, p0[None, :])[0]
        d = target - p0
        d = d / max(np.linalg.norm(d), 1e-9)
        # Near the centre line the hair falls away from the part first.
        d = d + np.array([side * part * 0.3 * float(ss(0.03, 0.0, abs(p0[0]))), 0.0, 0.0])
        d = d - nr * np.dot(d, nr)
        d /= max(np.linalg.norm(d), 1e-9)
        t_side = np.cross(nr, d)
        d = D.norm(d + t_side * wave * math.sin(i * 0.8 + seed))
        q = p0 + d * step
        cl = clearance(i / (n - 1)) if callable(clearance) else clearance
        q = push_out(q[None, :], fn, cl)[0]
        val = fn(q[None, :])[0]
        q = q - _field_normal(fn, q[None, :])[0] * max(val - cl, 0.0)
        pts.append(q)
        if np.linalg.norm(target - q) < 0.016:
            break
    path = np.array(pts)
    return path, _field_normal(fn, path)


def hair_cards(cap_v):
    """M8: the hair as layers of locks flowing from the centre part into the braids: a dense layer, a wavy layer over
    it, a tight row along the hairline, and flyaways. Vertex colour B = the lock's tone (shader)."""
    rng = np.random.default_rng(11)
    fn = S.hair_outer
    cards = M.Part("hair_cards", "hair_card")
    cand = cap_v[(S.hair_edge(cap_v) > 0.0015) & (cap_v[:, 2] > 1.505)].copy()
    rng.shuffle(cand)

    def spread(points, gap):
        out = []
        for c in points:
            if all(np.linalg.norm(c - r) > gap for r in out):
                out.append(c)
        return out

    dense = spread(cand, 0.0125)
    upper = spread(cand[::-1], 0.021)
    line = cap_v[(S.hair_edge(cap_v) > 0.0005) & (S.hair_edge(cap_v) < 0.006) & (cap_v[:, 1] > -0.045)].copy()
    rng.shuffle(line)
    edge = spread(line, 0.0078)
    n_cards = 0

    def add_lock(r, col, width0, width1, clr, ao0, ao1, wave, v_span, cols=2, max_len=0.20, sway=0.0, lift_curl=0.3):
        nonlocal n_cards
        side = 1 if r[0] > 0.0005 else (-1 if r[0] < -0.0005 else int(rng.choice([-1, 1])))
        # Only hair above the braid's root flows to it; hair at the very back runs short.
        path, nrm = flow_lock(r, side, max_len * rng.uniform(0.85, 1.1), clr, fn, wave=wave, seed=float(rng.uniform(0, 6.28)))
        if len(path) < 3:
            return
        width = np.linspace(width0, width1, len(path)) * rng.uniform(0.85, 1.15)
        verts, faces, uv, sl = hair_ribbon(path, nrm, width, col, lift_curl=lift_curl, cols=cols, v_span=v_span)
        tone = float(rng.uniform(0.0, 1.0))
        c = _cols(len(verts), sway=sway * sl, ao=ao0 + (ao1 - ao0) * sl, b=tone)
        cards.add(verts, faces, uv, None, c)
        n_cards += 1

    for r in dense:
        add_lock(r, int(rng.integers(0, 3)), 0.024, 0.016, lambda u: 0.0010 + 0.0010 * u, 0.62, 0.88, 0.05, (0.99, 0.06), cols=3)
    for r in upper:
        add_lock(r, int(rng.integers(0, 5)), 0.021, 0.012, lambda u: 0.0024 + 0.0020 * u, 0.82, 1.0, 0.09, (0.99, 0.05), cols=3)
    # The hairline's row starts right at the edge of the cap and hides it.
    for r in edge:
        add_lock(r, int(rng.integers(0, 5)), 0.015, 0.009, lambda u: 0.0007 + 0.0028 * u, 0.86, 1.0, 0.06, (0.99, 0.06), cols=2, max_len=0.14)
    # Flyaways.
    for r in edge[::3] + upper[::4]:
        add_lock(r, int(rng.integers(6, 8)), 0.019, 0.013, lambda u: 0.002 + 0.0085 * u, 0.95, 1.0, 0.24, (0.97, 0.45), cols=2, max_len=0.10,
                 sway=0.4, lift_curl=0.0)
    cards.weights["Head"] = np.ones(cards.n)
    print(f"  hair cards: {n_cards}, {len(cards.faces)} quads")
    return [cards]


def face_locks():
    """M8: loose locks at the temples, falling past the cheeks to the jaw and the collarbone, framing her face."""
    out = M.Part("face_locks", "hair_card")
    head = lambda q: np.minimum(S.sd_head(q), S.hair_outer(q))
    specs = (  # x, y, z at the temple, length, bow outward, atlas column, width, v_span
        (0.054, 0.056, 1.640, 0.205, 0.016, 3, 0.026, (0.92, 0.10)),
        (0.066, 0.036, 1.628, 0.240, 0.022, 5, 0.022, (0.98, 0.05)),
        (0.058, 0.050, 1.634, 0.150, 0.012, 6, 0.024, (0.95, 0.20)),
        (0.070, 0.016, 1.616, 0.200, 0.018, 4, 0.024, (0.90, 0.15)),
    )
    for side in (1, -1):
        for k, (x0, y0, z0, ln, bow, col, w, vs) in enumerate(specs):
            ctrl = np.array([(x0, y0, z0), (x0 + bow * 0.7, y0 - 0.006, z0 - ln * 0.28), (x0 + bow, y0 - 0.012, z0 - ln * 0.62),
                             (x0 + bow * 0.85, y0 - 0.012, z0 - ln)]) * [side, 1, 1]
            path = catmull(ctrl, 16)
            path = push_out(path, head, 0.0028)
            nrm = D.norm(np.array([side * 0.8, 0.6, 0.0]))
            nrm = np.tile(nrm, (len(path), 1))
            verts, faces, uv, sl = hair_ribbon(path, nrm, np.linspace(w, w * 0.8, len(path)), col, cols=3,
                                               lift_curl=0.12, v_span=vs)
            out.add(verts, faces, uv, None, _cols(len(verts), sway=sl, ao=0.92, b=0.3 + 0.2 * k))
    out.weights["Head"] = np.ones(out.n)
    return [out]


def hair_parts(sdf):
    out = []
    v, f = sdf["hair"]
    n = M.vertex_normals(v, f)
    p = M.Part("hair", "hair")
    # Strands combed back toward the gather (the same pole as the cards).
    A = D.norm(HAIR_GATHER - S.HAIR_C)
    q = v - S.HAIR_C
    qn = q / np.linalg.norm(q, axis=1, keepdims=True)
    theta = np.arccos(np.clip(qn @ -A, -1, 1))
    e1 = D.norm(np.cross(A, (1, 0, 0)))
    e2 = np.cross(A, e1)
    az = np.arctan2(qn @ e2, qn @ e1)
    uv0 = np.stack([az / TAU * 5.0, theta / np.pi * 2.2], 1)
    p.wrap_u[0] = 5.0
    p.add(v, [tuple(x) for x in f], uv0, None, _cols(len(v), ao=bake_ao(v, n, 0.6), b=0.0))
    p.weights["Head"] = np.ones(p.n)
    out.append(p)
    out += hair_cards(v)
    out += face_locks()

    for side in (1, -1):
        tag = "R" if side > 0 else "L"
        path = braid_path(side)
        b = M.Part(f"braid_{tag}", "hair")
        for verts, faces, uv, s, ao in braid_lobes(path, 0.0215, 0.0145, seed=3 if side > 0 else 4):
            b.add(verts, faces, uv, None, _cols(len(verts), sway=s, ao=ao, b=0.5))
            R.weights_chain_tail(b, len(verts), _braid_chain(tag), s)
        # Tie and tassel at the end.
        end, prev = path[-1], path[-4]
        d = D.norm(end - prev)
        tie, faces, uv = M.tube(np.array([end - d * 0.006, end + d * 0.014]), 0.0118, 10, cap0=False)
        b2 = M.Part(f"tie_{tag}", "leather")
        b2.add(tie, faces, uv, None, _cols(len(tie), sway=1.0, ao=0.9))
        b2.weights[_braid_chain(tag)[-1][0]] = np.ones(b2.n)
        out.append(b2)
        out.append(b)
        out += braid_tassel(end, d, tag)
        out += braid_flyaways(path, tag)
        out += braid_ornaments(path, side, tag)

    # Thin braids from the temples back over the ears to the gathered hair.
    for side in (1, -1):
        ctrl = np.array([(0.060, 0.040, 1.618), (0.071, 0.005, 1.606), (0.066, -0.040, 1.590), (0.040, -0.082, 1.572)]) * [side, 1, 1]
        path = catmull(ctrl, 28)
        path = push_out(path, S.hair_outer, 0.0042)
        p = M.Part(f"temple_braid_{side}", "hair")
        for verts, faces, uv, s, ao in braid_lobes(path, 0.0060, 0.0052, rings=(5, 4), sides=(4, 3), seed=7 if side > 0 else 8):
            p.add(verts, faces, uv, None, _cols(len(verts), ao=ao, b=0.5))
        p.weights["Head"] = np.ones(p.n)
        out.append(p)
    out += flower_and_circlet()
    out += earrings()
    return out


def earrings():
    """Leaf earrings (as on the face study): a short gold wire from each lobe, an amber bead and a
    small leaf that turns in the wind."""
    wire = M.Part("earring_wire", "gold")
    bead = M.Part("earring_bead", "amber")
    leaf = M.Part("earring_leaf", "leaf")
    for side in (1, -1):
        lobe = np.array([side * 0.0765, -0.0035, 1.549])
        lobe = push_out(lobe[None, :], S.sd_head, 0.0015)[0]
        path = np.array([lobe + np.array([side * 0.002 * math.sin(u * 2.5), 0.0, -0.016 * u]) for u in np.linspace(0, 1, 6)])
        verts, faces, uv = M.tube(path, 0.0007, 4, v_scale=1 / 0.02)
        wire.add(verts, faces, uv, None, _cols(len(verts), sway=np.repeat(np.linspace(0, 0.5, 6), 5), ao=0.9))
        verts, faces = sphere(path[-1] - np.array([0, 0, 0.004]), 0.0036, 8, 5)
        bead.add(verts, faces, np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1), None,
                 _cols(len(verts), sway=0.6, b=0.8))
        up = D.norm(np.array([side * 0.15, 0.25, -1.0]))
        verts, faces, uv = card(path[-1] - np.array([0, 0, 0.0075]), np.array([0.0, 1.0, 0.0]), up, 0.012, 0.024,
                                "leaf_a", bend=0.002, rows=3, cols=3, fold=0.15)
        leaf.add(verts, faces, uv, None, _cols(len(verts), sway=0.9, ao=0.95))
    for q in (wire, bead, leaf):
        q.weights["Head"] = np.ones(q.n)
    return [wire, bead, leaf]


def braid_tassel(end, d, tag):
    """The loose hair below the tie: a brush of locks fanning out."""
    p = M.Part(f"tassel_{tag}", "hair_card")
    e1 = D.norm(np.cross(d, (1, 0, 0)))
    e2 = np.cross(d, e1)
    for k in range(6):
        a = TAU * k / 6 + 0.4
        o = e1 * math.cos(a) + e2 * math.sin(a)
        ln = 0.065 + 0.018 * math.sin(k * 2.1)
        path = np.array([end + d * (0.004 + ln * u) + o * (0.003 + 0.012 * u) for u in np.linspace(0, 1, 6)])
        nrm = np.tile(o, (len(path), 1))
        verts, faces, uv, sl = hair_ribbon(path, nrm, np.linspace(0.024, 0.020, 6), k % 3, cols=2, lift_curl=0.0,
                                           v_span=(0.42, 0.02))
        p.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=0.9, b=(k % 3) / 2.0))
    p.weights[_braid_chain(tag)[-1][0]] = np.ones(p.n)
    return [p]


def braid_flyaways(path, tag):
    """Fine stray hairs escaping the braid along its length."""
    t, n1, n2 = M.frames_along(path, (0, 0, 1))
    seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    sl = seg / seg[-1]
    p = M.Part(f"braid_wisps_{tag}", "hair_card")
    rng = np.random.default_rng(5 if tag == "R" else 6)
    for k, u in enumerate(np.linspace(0.05, 0.92, 15)):
        i = int(u * (len(path) - 1))
        j = min(i + int(rng.integers(9, 18)), len(path) - 1)
        a = float(rng.uniform(0, TAU))
        o = n1[i] * math.cos(a) + n2[i] * math.sin(a)
        ramp = np.linspace(0, 1, j - i + 1)
        seg_p = path[i:j + 1] + o * (0.015 * (1 - 0.3 * u) + 0.007 * ramp)[:, None]
        nrm = np.tile(o, (len(seg_p), 1))
        verts, faces, uv, s_ = hair_ribbon(seg_p, nrm, 0.014, 6 + k % 2, cols=2, lift_curl=0.0, v_span=(0.8, 0.35))
        p.add(verts, faces, uv, None, _cols(len(verts), sway=u, ao=0.95, b=float(rng.uniform(0.3, 1.0))))
        R.weights_chain_tail(p, len(verts), _braid_chain(tag), np.full(len(verts), u))
    return [p]


def _braid_chain(tag):
    return [("Head", 0.0)] + [(f"Braid{tag}{j}", (j - 0.5) / 5.0) for j in range(1, 6)]


def card(center, right, up, w, h, atlas, bend=0.0, rows=3, fold=0.0, cols=2):
    """A leaf/flower card from the kit atlas: `rows` x `cols` vertices, bent along its length and
    folded along its midrib (`fold`: how far the edges lift, as a share of the width)."""
    right = D.norm(right)
    up = D.norm(up)
    normal = np.cross(right, up)
    verts, uv = [], []
    ox, oy = KIT[atlas]
    for r in range(rows):
        t = r / (rows - 1)
        for c in range(cols):
            s = c / (cols - 1) - 0.5
            lift = fold * w * abs(2 * s) * math.sin(math.pi * min(t * 1.15, 1.0))
            pos = center + right * s * w + up * (t * h) + normal * (bend * t * t + lift)
            verts.append(pos)
            uv.append([ox + 0.03 + 0.44 * (s + 0.5), oy + 0.03 + 0.44 * t])
    faces = M.grid_faces(rows, cols)
    return np.array(verts), faces, np.array(uv)


# Beads along each braid: (position along it, kind, radius). Amber glass, wood and pale clay.
BEADS = ((0.20, "wood", 0.0080), (0.26, "amber", 0.0095), (0.33, "clay", 0.0085), (0.40, "amber", 0.0078),
         (0.47, "wood", 0.0072), (0.54, "amber", 0.0098), (0.61, "clay", 0.0075), (0.68, "amber", 0.0085),
         (0.76, "wood", 0.0078), (0.83, "amber", 0.0092), (0.91, "amber", 0.0075))


def braid_ornaments(path, side, tag):
    out = []
    t, n1, n2 = M.frames_along(path, (0, 0, 1))
    amber = M.Part(f"amber_beads_{tag}", "amber")
    beads_wood = M.Part(f"wood_beads_{tag}", "leather")
    clay = M.Part(f"clay_beads_{tag}", "wood")
    leaves = M.Part(f"braid_leaves_{tag}", "leaf")
    chain = _braid_chain(tag)
    out_dir = lambda i: D.norm(np.array([path[i][0], path[i][1] - S.AXIS_Y + 0.05, 0.0]))
    for k, (u, kind, r) in enumerate(BEADS):
        i = int(u * (len(path) - 1))
        d = out_dir(i)
        d = D.norm(d - t[i] * np.dot(d, t[i]))
        # Threaded on a strand at the braid's surface, alternating a little around it.
        a = (k % 3 - 1) * 0.5
        d = D.norm(d * math.cos(a) + np.cross(t[i], d) * math.sin(a))
        c = path[i] + d * ((0.0215 + (0.0145 - 0.0215) * u) * 1.0 + r * 0.72)
        scale = (1.0, 1.0, 0.82) if kind != "clay" else (1.0, 1.0, 1.25)
        verts, faces = sphere(np.zeros(3), r, 10, 6, scale=scale)
        # Bead axis along the braid.
        Rb = np.stack([np.cross(t[i], d), d, t[i]], 1)
        verts = verts @ Rb.T + c
        part = {"amber": amber, "wood": beads_wood, "clay": clay}[kind]
        uv = np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1)
        part.add(verts, faces, uv, None, _cols(len(verts), sway=u, ao=0.95, b=0.5 + 0.5 * ((k * 37) % 5) / 4.0))
        R.weights_chain_tail(part, len(verts), chain, np.full(len(verts), u))
    for k, (u, atlas, size, flip) in enumerate(((0.16, "leaf_a", 0.048, 1), (0.30, "leaf_b", 0.042, -1),
                                               (0.44, "leaf_a", 0.044, 1), (0.58, "leaf_b", 0.040, -1),
                                               (0.72, "leaf_a", 0.042, 1), (0.88, "leaf_b", 0.036, -1))):
        i = int(u * (len(path) - 1))
        d = out_dir(i)
        d = D.norm(d - t[i] * np.dot(d, t[i]))
        side_v = D.norm(np.cross(t[i], d)) * flip
        up = D.norm(side_v * 0.8 + d * 0.35 - t[i] * 0.45)
        base = path[i] + d * 0.014
        verts, faces, uv = card(base, np.cross(up, d), up, size * 0.58, size, atlas, bend=0.006, rows=4, cols=3, fold=0.18)
        leaves.add(verts, faces, uv, None, _cols(len(verts), sway=u, ao=0.95))
        R.weights_chain_tail(leaves, len(verts), chain, np.full(len(verts), u))
    out += [amber, beads_wood, clay, leaves]
    return out


def flower_and_circlet():
    out = []
    # The cream flower behind her left ear, with two leaves.
    c = np.array([-0.072, -0.020, 1.604])
    p = M.Part("flower", "leaf")
    up = D.norm(np.array([-0.6, 0.15, 0.8]))
    for k in range(3):
        right = D.rot(up, 60 * k + 20) @ D.norm(np.cross(up, (0, 0, 1)))
        right = D.norm(right - up * np.dot(right, up))
        verts, faces, uv = card(c - up * 0.024, right, D.norm(np.cross(right, up) * 0.25 + up), 0.050, 0.050, "flower",
                                bend=-0.006, rows=3, cols=3, fold=-0.06)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=1.0))
    for s_, a_ in ((1, 30.0), (-1, -40.0)):
        lup = D.norm(D.rot(np.array([0, 1.0, 0]), a_) @ np.array([-0.3, -0.6, 0.75]))
        verts, faces, uv = card(c + np.array([0.004, -0.012 * s_, -0.004]), np.cross(lup, up), lup, 0.024, 0.044,
                                "leaf_a", bend=0.004, rows=3, cols=3, fold=0.15)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.9))
    p.weights["Head"] = np.ones(p.n)
    out.append(p)
    # A twig circlet on the hair: two twisted twigs, small leaves along it, an ember between two
    # leaves at its front.
    cen = np.array([0.0, -0.010, 1.684])
    nrm = D.norm(np.array([0.0, 0.24, 0.97]))
    head_hair = lambda q: np.minimum(S.hair_outer(q), S.sd_head(q))
    e1 = D.norm(np.cross(nrm, (0, 1, 0)))
    e2 = np.cross(nrm, e1)
    ring = []
    for k in range(48):
        a = TAU * k / 48
        d = e1 * math.cos(a) + e2 * math.sin(a)
        ring.append(_ray_out(head_hair, cen, d, 0.0065))
    ring = np.array(ring + [ring[0]])
    p = M.Part("circlet", "wood")
    radial = ring - cen
    radial -= np.outer(radial @ nrm, nrm)
    radial /= np.linalg.norm(radial, axis=1, keepdims=True)
    for k in range(2):
        th = np.linspace(0, TAU * 9, len(ring)) + math.pi * k
        tw = ring + (radial * np.cos(th)[:, None] + nrm * np.sin(th)[:, None]) * 0.0022
        verts, faces, uv = M.tube(tw, 0.0024, 4, v_scale=1 / 0.05)
        p.add(verts, faces, uv, None, _cols(len(verts), ao=0.9))
    p.weights["Head"] = np.ones(p.n)
    out.append(p)
    front_i = int(np.argmax(ring[:-1, 1]))
    front = ring[front_i]
    up = D.norm(np.array([0, 0.25, 1.0]))
    gem = M.Part("circlet_ember", "ember")
    verts, faces = crystal(front + up * 0.012, up, 0.0058, 0.008, 0.0145, 6)
    h = (verts - (front + up * 0.012)) @ up
    gem.add(verts, faces, np.stack([np.zeros(len(verts)), (h + 0.008) / 0.0225], 1), None, _cols(len(verts), b=1.0))
    gem.flat = True
    gem.weights["Head"] = np.ones(gem.n)
    out.append(gem)
    lv = M.Part("circlet_leaves", "leaf")
    for s in (1, -1):
        base = front + np.array([s * 0.004, 0.002, 0.004])
        upv = D.norm(np.array([s * 0.75, 0.2, 0.65]))
        verts, faces, uv = card(base, np.cross(upv, (0, 1, 0)), upv, 0.017, 0.030, "leaf_a", bend=0.003, rows=3,
                                cols=3, fold=0.2)
        lv.add(verts, faces, uv, None, _cols(len(verts), ao=1.0))
    # Small leaves along the twig, pointing back.
    for k, frac in enumerate((0.13, 0.22, 0.31, 0.69, 0.78, 0.87)):
        i = (front_i + int(frac * 48)) % 48
        tng = D.norm(ring[(i + 1) % 48] - ring[i - 1])
        if np.dot(tng, np.array([0, -1.0, 0])) < 0:
            tng = -tng
        upv = D.norm(tng + nrm * 0.4)
        verts, faces, uv = card(ring[i] + radial[i] * 0.002, np.cross(upv, radial[i]), upv, 0.012, 0.022,
                                "leaf_b" if k % 2 else "leaf_a", bend=0.002, rows=3, cols=2)
        lv.add(verts, faces, uv, None, _cols(len(verts), ao=0.95))
    lv.weights["Head"] = np.ones(lv.n)
    out.append(lv)
    return out


def crystal(c, axis, r, h_down, h_up, sides):
    """A cut crystal: a pointed crown over a girdle, a shoulder ring of facets above and below it."""
    axis = D.norm(axis)
    e1 = D.norm(np.cross(axis, (1, 0, 0) if abs(axis[0]) < 0.9 else (0, 1, 0)))
    e2 = np.cross(axis, e1)
    tip_d, tip_u = c - axis * h_down, c + axis * h_up
    verts = [tip_d, tip_u]
    rings = ((-0.46 * h_down, 0.62, 0.0), (0.0, 1.0, 0.5), (0.42 * h_up, 0.64, 0.0))
    for h, rr, off in rings:
        for k in range(sides):
            a = TAU * (k + off) / sides
            # Irregular like a real stone.
            jit = 1.0 + 0.10 * math.sin(k * 2.4 + h * 200.0)
            verts.append(c + axis * h + r * rr * jit * (e1 * math.cos(a) + e2 * math.sin(a)))
    faces = []
    for k in range(sides):
        k1 = (k + 1) % sides
        a0, a1 = 2 + k, 2 + k1
        b0, b1 = 2 + sides + k, 2 + sides + k1
        c0, c1 = 2 + 2 * sides + k, 2 + 2 * sides + k1
        faces.append((0, a1, a0))
        faces.append((a0, a1, b0))
        faces.append((a1, b1, b0))
        faces.append((b0, b1, c0))
        faces.append((b1, c1, c0))
        faces.append((c0, c1, 1))
    return np.array(verts), faces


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


STAFF_SHAFT = 1.70   # where the twisted strands open into the crown
CRYSTAL_S = 1.895


def staff_parts():
    A, e1, e2 = staff_frame()
    B = D.STAFF_BOTTOM
    grip_s = float(np.dot(D.GRIP - B, A))
    out = []
    wood = M.Part("staff", "wood")
    # Three strands twisting around each other up the shaft, swelling a little toward the crown.
    n = 110
    s = np.linspace(0.004, STAFF_SHAFT + 0.03, n)
    swell = ss(1.42, 1.70, s)
    for i in range(3):
        th = TAU * s / 0.27 + TAU * i / 3
        off = 0.0098 * ss(0.0, 0.08, s) * (1.0 + 0.30 * swell)
        c = B + np.outer(s, A) + (np.outer(np.cos(th), e1) + np.outer(np.sin(th), e2)) * off[:, None]
        rad = 0.0080 * (0.80 + 0.20 * ss(0.0, 0.1, s)) * (1.0 + 0.12 * swell)
        verts, faces, uv = M.tube(c, rad, 7, cap0=True, v_scale=1 / 0.45)
        ao = np.concatenate([np.repeat(0.82 + 0.1 * ss(0.0, 0.2, s), 8), [0.8]])
        # The grooves between the strands stay dark.
        ring = (np.tile(np.arange(8), n) / 7.0) * TAU
        cen = np.repeat(B + np.outer(s, A), 8, axis=0)
        strand_c = np.repeat(c, 8, axis=0)
        vv = verts[:-1]
        out_c = vv - strand_c
        to_ax = cen - strand_c
        face_ax = np.einsum("ij,ij->i", out_c, to_ax) / np.maximum(np.linalg.norm(out_c, axis=1) * np.linalg.norm(to_ax, axis=1), 1e-9)
        ao[:-1] *= 0.55 + 0.45 * ss(0.85, 0.05, face_ax)
        wood.add(verts, faces, uv * [0.35, 1], None, _cols(len(verts), ao=ao))
    # The crown: five gnarled branches open like fingers around the crystal's base and curl out.
    for k in range(5):
        a = math.radians(18 + 72 * k + 9 * math.sin(k * 2.3))
        d = e1 * math.cos(a) + e2 * math.sin(a)
        tw = D.norm(np.cross(A, d))
        h = 0.010 * math.sin(k * 1.7)
        # Gnarled fingers: out from the shaft, up around the crystal's base, tips curling outward.
        ctrl = [B + A * (STAFF_SHAFT - 0.05) + d * 0.010,
                B + A * (STAFF_SHAFT + 0.02 + h) + d * 0.026 + tw * 0.005,
                B + A * (STAFF_SHAFT + 0.075 + h) + d * 0.034 + tw * 0.007,
                B + A * (STAFF_SHAFT + 0.120 + h) + d * 0.033,
                B + A * (STAFF_SHAFT + 0.150 + h) + d * 0.046 - tw * 0.005]
        path = catmull(ctrl, 22)
        verts, faces, uv = M.tube(path, np.linspace(0.0105, 0.0026, 22), 7, cap1=True, v_scale=1 / 0.45)
        wood.add(verts, faces, uv * [0.35, 1], None, _cols(len(verts), ao=0.95))
    wood.weights["Staff"] = np.ones(wood.n)
    out.append(wood)
    # A green stem rising from the heart of the crown to the crystal.
    stem = M.Part("staff_stem", "leaf")
    path = catmull([B + A * (STAFF_SHAFT + 0.02), B + A * (STAFF_SHAFT + 0.08) + e2 * 0.004,
                    B + A * (CRYSTAL_S - 0.040)], 10)
    verts, faces, uv = M.tube(path, np.linspace(0.0050, 0.0036, 10), 6, v_scale=0.0)
    uv[:] = (0.25, 0.70)   # a solid green spot of the leaf in the kit atlas
    stem.add(verts, faces, uv, None, _cols(len(verts), ao=0.9))
    stem.weights["Staff"] = np.ones(stem.n)
    out.append(stem)
    # M8: carved collars where the strands are bound: lozenges and small leaves cut by a knife (wood_carving.png).
    carve = M.Part("staff_carving", "carving")
    for s0, s1 in ((1.17, 1.31), (0.60, 0.70)):
        path = np.array([B + A * (s0 + (s1 - s0) * k / 6) for k in range(7)])
        # Swelling a little in the middle, as if turned on a lathe.
        rad = 0.0185 + 0.0014 * np.sin(np.linspace(0.0, math.pi, 7))
        verts, faces, uv = M.tube(path, rad, 14, v_scale=1 / 0.11)
        carve.add(verts, faces, uv * [2.0, 1.0], None, _cols(len(verts), ao=0.95))
    carve.weights["Staff"] = np.ones(carve.n)
    out.append(carve)
    # Leather: a long criss-cross wrap at the grip, and thin bands.
    lea = M.Part("staff_wrap", "wrap")
    s0, s1 = grip_s - 0.16, grip_s + 0.10
    path = np.array([B + A * (s0 + (s1 - s0) * k / 8) for k in range(9)])
    verts, faces, uv = M.tube(path, 0.0186, 12, v_scale=1 / 0.06)
    lea.add(verts, faces, uv, None, _cols(len(verts), ao=0.85))
    lea.weights["Staff"] = np.ones(lea.n)
    out.append(lea)
    bands = M.Part("staff_bands", "leather")
    for s0, s1, r in ((grip_s - 0.172, grip_s - 0.160, 0.0196), (grip_s + 0.100, grip_s + 0.112, 0.0194),
                      (0.595, 0.603, 0.0196), (0.697, 0.705, 0.0196), (1.165, 1.173, 0.0196), (1.307, 1.315, 0.0196),
                      (1.45, 1.47, 0.0198), (STAFF_SHAFT - 0.085, STAFF_SHAFT - 0.06, 0.0215)):
        path = np.array([B + A * (s0 + (s1 - s0) * k / 2) for k in range(3)])
        verts, faces, uv = M.tube(path, r, 10, v_scale=1 / 0.06)
        bands.add(verts, faces, uv, None, _cols(len(verts), ao=0.85))
    bands.weights["Staff"] = np.ones(bands.n)
    out.append(bands)
    # The ember crystal, and the two leaves cradling it like cupped hands.
    gem = M.Part("staff_ember", "ember")
    verts, faces = crystal(B + A * CRYSTAL_S, A, 0.025, 0.046, 0.072, 8)
    h = (verts - (B + A * CRYSTAL_S)) @ A
    gem.add(verts, faces, np.stack([np.zeros(len(verts)), (h + 0.046) / 0.118], 1), None, _cols(len(verts), b=1.0))
    gem.flat = True
    gem.weights["Staff"] = np.ones(gem.n)
    out.append(gem)
    lv = M.Part("staff_leaves", "leaf")
    for sgn in (1, -1):
        base = B + A * (STAFF_SHAFT + 0.075) + e1 * sgn * 0.022
        up = D.norm(A + e1 * sgn * 0.40)
        nd = D.norm(-e1 * sgn * 0.6 + e2 * 0.8)
        nd = D.norm(nd - up * np.dot(nd, up))
        right = np.cross(up, nd)
        verts, faces, uv = card(base, right, up, 0.086, 0.185, "leaf_a" if sgn > 0 else "leaf_b", bend=0.045,
                                rows=7, cols=3, fold=0.16)
        lv.add(verts, faces, uv, None, _cols(len(verts), sway=np.linspace(0, 1, len(verts)) * 0.3, ao=1.0))
    lv.weights["Staff"] = np.ones(lv.n)
    out.append(lv)
    # A charm on a cord hanging from below the crown: amber and wooden beads and a dry golden leaf.
    top = B + A * (STAFF_SHAFT - 0.05) + e2 * 0.022
    cord = np.array([top - np.array([0, 0, 0.17 * k / 8]) + e2 * 0.004 * k / 8 for k in range(9)])
    verts, faces, uv = M.tube(cord, 0.0016, 4, v_scale=1 / 0.05)
    ch = M.Part("charm_cord", "leather")
    ch.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=0.9))
    ch.weights["StaffCharm"] = np.ones(ch.n)
    out.append(ch)
    beads = M.Part("charm_beads", "wood")
    amb = M.Part("charm_amber", "amber")
    for z, r, kind in ((0.040, 0.0095, "amber"), (0.068, 0.0125, "amber"), (0.095, 0.0060, "wood"),
                       (0.112, 0.0098, "wood"), (0.132, 0.0058, "amber")):
        c = cord[0] - np.array([0, 0, z])
        verts, faces = sphere(c, r, 10, 6, scale=(1, 1, 0.9))
        tgt = amb if kind == "amber" else beads
        tgt.add(verts, faces, np.stack([verts[:, 0] / 0.03, verts[:, 2] / 0.03], 1), None, _cols(len(verts), sway=1.0, b=0.6))
    beads.weights["StaffCharm"] = np.ones(beads.n)
    amb.weights["StaffCharm"] = np.ones(amb.n)
    out += [beads, amb]
    dl = M.Part("charm_leaf", "leaf")
    verts, faces, uv = card(cord[-1] + np.array([0, 0, 0.004]), e1, np.array([0, 0, -1.0]), 0.034, 0.054, "leaf_dry",
                            bend=0.004, rows=3, cols=3, fold=0.12)
    dl.add(verts, faces, uv, None, _cols(len(verts), sway=1.0, ao=1.0))
    dl.weights["StaffCharm"] = np.ones(dl.n)
    out.append(dl)
    return out


def accessory_parts():
    return []


# --- Preview materials (Workbench colours) ------------------------------------------------------

PREVIEW = {
    "hair_card": (0.07, 0.05, 0.04), "amber": (0.9, 0.45, 0.1), "gold": (0.9, 0.66, 0.28), "thread": (0.85, 0.65, 0.25), "wrap": (0.3, 0.2, 0.12),
    "carving": (0.62, 0.5, 0.36), "clasp": (0.3, 0.2, 0.12), "lash": (0.03, 0.02, 0.02), "skin": (0.55, 0.33, 0.21), "eye": (0.25, 0.16, 0.08), "robe": (0.86, 0.80, 0.66), "over": (0.30, 0.42, 0.20),
    "mantle": (0.22, 0.32, 0.16), "sash": (0.78, 0.53, 0.20), "leather": (0.40, 0.25, 0.14), "hair": (0.07, 0.05, 0.04),
    "wood": (0.62, 0.50, 0.36), "ember": (1.0, 0.5, 0.12), "leaf": (0.35, 0.55, 0.2),
}


def preview_materials():
    import bpy
    for name, c in PREVIEW.items():
        m = bpy.data.materials.get(name)
        if m:
            m.diffuse_color = (*c, 1.0)
