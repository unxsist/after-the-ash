"""Bakes a villager's clips into vertex animation frames (plain numpy).

Per frame: solve the pose, simulate the braid (a damped chain driven by the head), skin every vertex
(linear blend, up to four bones), push skirts and mantles out of the legs and arms, drape them on the
ground, flare skirts when spinning, and recompute smooth normals (welded across UV seams).
"""
import math

import numpy as np

import vanims
from vrig import IDX, NAMES, PROPS, aim, norm, solve

FPS = 15
# frames per clip, the same for every variant whatever its tempo (the shader interpolates between frames)
CLIP_FRAMES = {"idle": 32, "walk": 16, "carry": 16, "chop": 22, "farm": 28, "pray": 44, "dance": 64, "sit": 40,
               "talk": 40, "stretch": 48,
               # Milestone 6 (villagers v3): slow clips get fewer frames per second to keep the VAT small
               "build": 24, "carry_pole": 16, "cheer": 20, "run": 12, "look_up": 24, "weary": 24, "lie": 28}


class Baked:
    def __init__(self):
        self.pos = []   # per frame (N, 3)
        self.nrm = []
        self.vis = []   # per frame (N,) 1 = visible
        self.clips = []  # dicts: name, start, frames, duration, speed
        self.W = []     # per frame: bone world rotations (B, 3, 3), for rigid columns (M8)
        self.H = []     # per frame: bone heads (B, 3)
        self.bvis = []  # per frame: 1 = bone visible (props can hide) (B,)


def weights_dense(m):
    n = len(m.co)
    idx = np.zeros((n, 4), int)
    w = np.zeros((n, 4))
    for i, wl in enumerate(m.w):
        wl = sorted(wl, key=lambda x: -x[1])[:4]
        tot = sum(x for _, x in wl)
        for k, (b, x) in enumerate(wl):
            idx[i, k] = b
            w[i, k] = x / tot
    return idx, w


def triangles(m):
    tris = []
    for f in m.faces:
        for k in range(1, len(f) - 1):
            tris.append((f[0], f[k], f[k + 1]))
    return np.array(tris, int)


def weld_map(m):
    """Canonical vertex per (smoothing group, rest position): seams share one normal."""
    key_to = {}
    canon = np.zeros(len(m.co), int)
    for i, (p, g) in enumerate(zip(m.co, m.grp)):
        k = (g, round(p[0] * 2000), round(p[1] * 2000), round(p[2] * 2000))
        canon[i] = key_to.setdefault(k, i)
    return canon


def closest_on_segment(p, a, b):
    ab = b - a
    t = np.clip(np.einsum("ij,j->i", p - a, ab) / max(np.dot(ab, ab), 1e-9), 0.0, 1.0)
    return a + t[:, None] * ab


class BraidSim:
    """Three-segment chain hanging from braid1, verlet integrated, kept off the back and head."""

    def __init__(self, sk):
        self.sk = sk
        r = sk.rest
        self.rest_pts = np.array([r[IDX["braid1"]], r[IDX["braid2"]], r[IDX["braid3"]],
                                  r[IDX["braid3"]] + (r[IDX["braid3"]] - r[IDX["braid2"]]) * 0.9])
        self.lens = np.linalg.norm(np.diff(self.rest_pts, axis=0), axis=1)
        self.p = None
        self.prev = None

    def step(self, S, dt):
        hb = IDX["head"]
        anchor = S.H[hb] + S.W[hb] @ (self.rest_pts[0] - self.sk.rest[hb])
        if self.p is None:
            self.p = np.array([S.H[hb] + S.W[hb] @ (q - self.sk.rest[hb]) for q in self.rest_pts])
            self.prev = self.p.copy()
        g = np.array([0, 0, -9.8])
        vel = (self.p - self.prev) * 0.9
        self.prev = self.p.copy()
        self.p = self.p + vel + g * dt * dt
        self.p[0] = anchor
        # back of the body: keep behind the plane of the spine/chest, outside the head
        ch = IDX["chest"]
        back_n = S.W[ch] @ np.array([0, 1.0, 0])
        back_pt = S.H[ch] + back_n * (self.sk.P["chest_d"] * 1.05 + 0.02)
        head_c = S.H[hb] + S.W[hb] @ np.array([0, -0.012, self.sk.P["head"] * 0.31])
        head_r = self.sk.P["head_d"] * 0.52
        for _ in range(4):
            for i in range(3):
                a, b = self.p[i], self.p[i + 1]
                d = b - a
                L = np.linalg.norm(d)
                corr = d * (1 - self.lens[i] / max(L, 1e-9))
                if i == 0:
                    self.p[i + 1] = b - corr
                else:
                    self.p[i] = a + corr * 0.5
                    self.p[i + 1] = b - corr * 0.5
            self.p[0] = anchor
            for i in range(1, 4):
                q = self.p[i]
                dist = np.dot(q - back_pt, back_n)
                if dist < 0 and q[2] < S.H[IDX["neck"]][2]:
                    self.p[i] = q - back_n * dist
                dh = self.p[i] - head_c
                if np.linalg.norm(dh) < head_r:
                    self.p[i] = head_c + norm(dh) * head_r
        return self.p

    def apply(self, S):
        """Turns the chain into braid bone transforms."""
        sk = self.sk
        hb = IDX["head"]
        pole = S.W[hb] @ np.array([0, 1.0, 0])
        for k, name in enumerate(("braid1", "braid2", "braid3")):
            b = IDX[name]
            rest_d = self.rest_pts[k + 1] - self.rest_pts[k]
            S.W[b] = aim(rest_d, [0, 1.0, 0], self.p[k + 1] - self.p[k], pole)
            S.H[b] = self.p[k]


def skin(S, sk, rest_co, idx, w):
    B = len(NAMES)
    mats = np.zeros((B, 3, 4))
    mats[:, :, :3] = S.W
    mats[:, :, 3] = S.H - np.einsum("bij,bj->bi", S.W, sk.rest)
    M = np.einsum("nk,nkij->nij", w, mats[idx])
    return np.einsum("nij,nj->ni", M[:, :, :3], rest_co) + M[:, :, 3]


def cloth_fix(pos, m, S, sk, flare=0.0):
    P = sk.P
    caps_leg = []
    for s in "LR":
        hip, kn, an = (S.H[IDX[n + s]] for n in ("thigh_", "shin_", "foot_"))
        caps_leg.append((hip, kn, P["thigh_r"] * 1.05 + 0.06))
        caps_leg.append((kn, an, P["thigh_r"] * 0.72 + 0.05))
        caps_leg.append((kn, kn, P["thigh_r"] * 0.9 + 0.07))  # the knee
    caps_arm = []
    for s in "LR":
        sh, el, wr = (S.H[IDX[n + s]] for n in ("arm_", "fore_", "hand_"))
        caps_arm.append((sh, el, P["arm_r"] * 1.2 + 0.025))
    pel = S.H[IDX["pelvis"]]
    up = S.W[IDX["pelvis"]] @ np.array([0, 0, 1.0])
    for piece in m.cloth:
        grid = piece["grid"]
        caps = caps_leg if piece["kind"] == "skirt" else caps_arm
        if piece.get("pad"):
            caps = [(a, b, r + piece["pad"]) for a, b, r in caps]
        rows, cols = grid.shape
        carry = np.zeros((cols, 3))
        for i in range(rows):
            ids = grid[i]
            p = pos[ids]
            depth = i / max(rows - 1, 1)
            if piece["kind"] == "skirt" and flare > 0:
                axis_pt = pel + up * np.dot(p - pel, up)[:, None]
                p = p + (p - axis_pt) * flare * depth ** 1.5
                p[:, 2] += flare * 0.12 * depth ** 2
            p = p + carry * (0.9 if piece["hang"] else 0.5)
            orig = pos[ids].copy()
            for a, b, r in caps:
                q = closest_on_segment(p, a, b)
                d = p - q
                dist = np.linalg.norm(d, axis=1)
                hit = dist < r
                if np.any(hit):
                    p[hit] = q[hit] + d[hit] / np.maximum(dist[hit], 1e-6)[:, None] * r
            carry = p - orig
            pos[ids] = p
            last_carry = carry
        if piece.get("inner") is not None:
            for row in piece["inner"]:
                pos[row] += last_carry
        # drape on the ground: fold outward instead of sinking
        allids = grid.reshape(-1)
        if piece.get("inner") is not None:
            allids = np.concatenate([allids, piece["inner"].reshape(-1)])
        q = pos[allids]
        low = q[:, 2] < 0.012
        if np.any(low):
            excess = 0.012 - q[low, 2]
            radial = q[low] - pel
            radial[:, 2] = 0
            rn = np.linalg.norm(radial, axis=1)
            radial = radial / np.maximum(rn, 1e-6)[:, None]
            q[low, 2] = 0.012 + excess * 0.08
            q[low] += radial * (excess * 0.28)[:, None]
            pos[allids] = q


def normals(pos, tris, canon):
    a, b, c = pos[tris[:, 0]], pos[tris[:, 1]], pos[tris[:, 2]]
    fn = np.cross(b - a, c - a)
    acc = np.zeros_like(pos)
    for k in range(3):
        np.add.at(acc, canon[tris[:, k]], fn)
    acc = acc[canon]
    n = np.linalg.norm(acc, axis=1)
    out = acc / np.maximum(n, 1e-12)[:, None]
    out[n < 1e-12] = (0.0, 0.0, 1.0)
    return out


def clip_times(frames, once, warm):
    """(frame, phase t, kept) per simulated step. Looping clips run `warm` loops first so the braid settles
    into the loop. Once-clips (vanims.ONCE) hold their first pose as long, then play once with frame f at
    t = f / (frames - 1), so the last frame is the final pose (the shader holds it)."""
    if once:
        return [(0, 0.0, False)] * (frames * warm) + [(f, f / (frames - 1), True) for f in range(frames)]
    return [(f % frames, (f % frames) / frames, f >= frames * warm) for f in range(frames * (warm + 1))]


def bake(builder, clips=None, fps=FPS, loops_warm=2):
    m = builder.m
    sk = builder.sk
    ctx = vanims.Ctx(builder.variant, sk)
    rest_co = np.array(m.co)
    idx, w = weights_dense(m)
    tris = triangles(m)
    canon = weld_map(m)
    has_braid = any(any(IDX["braid1"] <= b <= IDX["braid3"] for b, _ in wl) for wl in m.w)
    prop_of = np.full(len(m.co), -1)
    for i, wl in enumerate(m.w):
        for b, _ in wl:
            if NAMES[b] in PROPS:
                prop_of[i] = b
    out = Baked()
    start = 0
    for clip in clips or vanims.clips_for(builder.variant):
        fn = vanims.FUNCS[clip]
        dur = ctx.duration(clip)
        frames = CLIP_FRAMES.get(clip) or max(2, int(round(dur * fps)))
        dt = dur / frames
        sim = BraidSim(sk) if has_braid else None
        once = clip in vanims.ONCE
        if once:
            dt = dur / (frames - 1)
        prev_yaw = None
        prev_S = None
        for f, t, kept in clip_times(frames, once, loops_warm):
            pose = fn(ctx, t)
            S = solve(sk, pose, prev_S)
            prev_S = S
            if sim:
                # substeps for stability
                for k in range(3):
                    sim.step(S, dt / 3)
                sim.apply(S)
            yaw = pose.root_yaw
            yaw_rate = 0.0 if prev_yaw is None else abs((yaw - prev_yaw + 180) % 360 - 180) / dt
            prev_yaw = yaw
            if not kept:
                continue
            pos = skin(S, sk, rest_co, idx, w)
            flare = min(yaw_rate / 500.0, 1.0) * 0.35
            cloth_fix(pos, m, S, sk, flare=flare)
            nrm = normals(pos, tris, canon)
            vis = np.ones(len(m.co))
            for pname in PROPS:
                b = IDX[pname]
                if not S.vis[pname]:
                    vis[prop_of == b] = 0.0
            out.pos.append(pos)
            out.nrm.append(nrm)
            out.vis.append(vis)
            out.W.append(S.W.copy())
            out.H.append(S.H.copy())
            bv = np.ones(len(NAMES))
            for pname in PROPS:
                if not S.vis[pname]:
                    bv[IDX[pname]] = 0.0
            out.bvis.append(bv)
        out.clips.append(dict(name=clip, start=start, frames=frames, duration=dur, speed=ctx.speed(clip),
                              side=ctx.side_speed(clip), once=once))
        start += frames
    return out


def rigid_vertices(baked, m, sk):
    """M8: the smoothing groups skinned 100% to one bone need no per-vertex VAT column: the shader moves
    them with that bone's rigid transform (a three-texel column: head + visibility, quaternion, rest head). Head,
    hair, feet, beads and props become almost free in VAT memory, and they stay exactly rigid.

    Returns bone index per vertex (-1 = per-vertex column). Cloth grids are never rigid (the baker pushes
    them), nor are bones whose transform isn't a pure rotation while visible (the stretched stake)."""
    n = len(m.co)
    single = np.full(n, -1)
    for i, wl in enumerate(m.w):
        best = max(wl, key=lambda x: x[1])
        if best[1] > 0.999:
            single[i] = best[0]
    grp = np.array(m.grp)
    for piece in m.cloth:
        for key in ("grid", "inner"):
            arr = piece.get(key)
            if arr is not None:
                single[np.asarray(arr).reshape(-1)] = -1
    W = np.array(baked.W)
    bvis = np.array(baked.bvis)
    pure = {}

    def is_pure(b):
        if b not in pure:
            vis = bvis[:, b] > 0.5
            ok = True
            if vis.any():
                M = W[vis, b]
                ok = np.abs(np.einsum("fki,fkj->fij", M, M) - np.eye(3)).max() < 2e-3
            pure[b] = bool(ok)
        return pure[b]
    out = np.full(n, -1)
    for g in np.unique(grp):
        ids = np.nonzero(grp == g)[0]
        bones = np.unique(single[ids])
        if len(bones) == 1 and bones[0] >= 0 and is_pure(int(bones[0])):
            out[ids] = bones[0]
    return out


def shared_columns(baked, m, sk=None, tol=2e-4):
    """VAT columns: vertices that move exactly alike (UV seams of one smoothing group) share one column,
    and rigid groups use a three-texel bone column after the per-vertex ones.
    Returns (column per vertex, representative vertex per per-vertex column, bone per vertex or -1, rigid bones
    in column order). The first bone column starts at len(representatives)."""
    canon = weld_map(m)
    pos = np.array(baked.pos)
    nrm = np.array(baked.nrm)
    vis = np.array(baked.vis)
    rigid = rigid_vertices(baked, m, sk) if baked.W else np.full(len(canon), -1)
    col = np.full(len(canon), -1)
    reps = []
    for i in range(len(canon)):
        if rigid[i] >= 0:
            continue
        c = canon[i]
        if c != i and col[c] >= 0:
            if (np.abs(pos[:, i] - pos[:, c]).max() < tol and np.abs(nrm[:, i] - nrm[:, c]).max() < 1e-3
                    and np.array_equal(vis[:, i], vis[:, c])):
                col[i] = col[c]
                continue
        col[i] = len(reps)
        reps.append(i)
    bones = sorted(int(b) for b in np.unique(rigid) if b >= 0)
    for k, b in enumerate(bones):
        col[rigid == b] = len(reps) + 3 * k
    return col, np.array(reps, int), rigid, bones


def quat_from_matrices(M):
    """Quaternions (x, y, z, w) of rotation matrices (F, 3, 3)."""
    q = np.zeros((len(M), 4))
    for i, r in enumerate(M):
        t = np.trace(r)
        if t > 0:
            s = math.sqrt(t + 1.0) * 2
            q[i] = [(r[2, 1] - r[1, 2]) / s, (r[0, 2] - r[2, 0]) / s, (r[1, 0] - r[0, 1]) / s, 0.25 * s]
        elif r[0, 0] > r[1, 1] and r[0, 0] > r[2, 2]:
            s = math.sqrt(1.0 + r[0, 0] - r[1, 1] - r[2, 2]) * 2
            q[i] = [0.25 * s, (r[0, 1] + r[1, 0]) / s, (r[0, 2] + r[2, 0]) / s, (r[2, 1] - r[1, 2]) / s]
        elif r[1, 1] > r[2, 2]:
            s = math.sqrt(1.0 + r[1, 1] - r[0, 0] - r[2, 2]) * 2
            q[i] = [(r[0, 1] + r[1, 0]) / s, 0.25 * s, (r[1, 2] + r[2, 1]) / s, (r[0, 2] - r[2, 0]) / s]
        else:
            s = math.sqrt(1.0 + r[2, 2] - r[0, 0] - r[1, 1]) * 2
            q[i] = [(r[0, 2] + r[2, 0]) / s, (r[1, 2] + r[2, 1]) / s, 0.25 * s, (r[1, 0] - r[0, 1]) / s]
    return q
