"""Lobed crowns (the premium asset pass): a crown is a handful of big foliage lobes with light and shadow sides and real gaps,
not a cloud of cards. See the working notes for the recipe; bloom_premium.py builds the assets on this.

The parts, in the order they are built:
  skeleton   a deliberate branch tree (veg_tree.Node, pipe-model radii): trunk, great limbs with gravitropism, branches and twigs that
             gather into brooms. The species' script places the lobes (bloom_premium.py: the concept's pads, refined on the twig tips).
  skin       WoodSkin: trunk, limbs and roots as one distance field, so a fork is a fillet; sinews wound round the wood make the bark's big
             shapes and run down into the roots. add_skin decimates it and maps the bark along its chains. Twigs stay tubes (build_wood).
  LobeField  the smooth proxy: per lobe an ellipsoid with a flattened underside and a few sub-mounds, unioned with a small k so the
             valleys between lobes stay crisp. Its gradient is every foliage normal, its distance gives the AO.
  blob       the opaque inner body: the field's level set a little inside, decimated (no alpha, no overdraw, no see-through holes).
  cards      large cluster cards (1-3 m) on the field's surface, Poisson-spaced, with normals from their own lobe. The foliage shader
             tilts each card toward the camera (card_billboard), so silhouettes stay leafy and no card is ever seen edge on.
  shadow     the blob and the coarse wood: an opaque mesh only for the shadow passes (cards cast nothing).

Vertex data (read by foliage.gdshader, foliage_blob.gdshader, foliage_shadow.gdshader and bark.gdshader):
  COLOR    R bend weight, G phase (per lobe plus a little per card), B AO, A flutter weight (0 at the card's centre, 1 at its corners)
  UV       the atlas (cards); UV2 the card's local coordinates, -1..1
  CUSTOM0  xyz = the vertex minus its pivot, in Godot axes (pivot: the card's centre, or for blob and shadow the lobe's centre: winter and
           growth shrink a lobe toward it), w = the lobe's sway phase. Exported as TEXCOORD_2 and _3.
  CUSTOM1  xyz = the card's own normal in Godot axes (billboarding turns it toward the camera), w = when the card leaves or arrives in the LOD
           hand-over (0..1). Exported as TEXCOORD_4 and _5.
"""
import math
import random

import bpy
import numpy as np
from mathutils import Vector

import veg_common as vc
import veg_tree as vt
from lib import sdf as libsdf

UP = np.array((0.0, 0.0, 1.0), np.float32)


def to_godot(v):
    """Blender (Z up) to Godot (Y up) axes, for the data glTF doesn't convert (UV layers)."""
    return (v[0], v[2], -v[1])


class GeoX(vc.Geo):
    """veg_common.Geo plus the premium layers: UV2, CUSTOM0 and CUSTOM1."""

    def __init__(self, materials):
        super().__init__(materials)
        self.uv2 = []
        self.c0 = []
        self.c1 = []

    def vert(self, co, no=(0, 0, 1), uv=(0, 0), col=(0, 0, 1, 1), uv2=(0, 0), c0=(0, 0, 0, 0), c1=(0, 0, 0, 0)):
        self.uv2.append(uv2)
        self.c0.append(c0)
        self.c1.append(c1)
        return super().vert(co, no, uv, col)


def geo_object(geo, name):
    """A mesh object from a GeoX. The extra UV layers follow the glTF order: UVMap, uv2, c0a, c0b, c1a, c1b. glTF's exporter writes v as
    1 - v, so 1 - value goes in here and the plain value lands in the glb."""
    ob = vc.to_object(geo, name)
    me = ob.data
    vidx = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", vidx)
    uv2 = np.array(geo.uv2, np.float32).reshape(-1, 2)
    c0 = np.array(geo.c0, np.float32).reshape(-1, 4)
    c1 = np.array(geo.c1, np.float32).reshape(-1, 4)

    def layer(lname, values):
        lay = me.uv_layers.new(name=lname)
        d = values[vidx].copy()
        d[:, 1] = 1.0 - d[:, 1]
        lay.data.foreach_set("uv", d.ravel())
    layer("uv2", uv2)
    layer("c0a", c0[:, :2])
    layer("c0b", c0[:, 2:])
    layer("c1a", c1[:, :2])
    layer("c1b", c1[:, 2:])
    me.uv_layers.active_index = 0
    me.uv_layers[0].active_render = True
    me.update()
    return ob


# ---------------------------------------------------------------- the skeleton

class Tree:
    """A branch tree in veg_tree.Node form: nodes[0] is the root; `tips` are the twig ends."""

    def __init__(self):
        self.nodes = []
        self.tips = []
        self.order = []


def polyline(tree, parent, pts):
    last = parent
    for p in pts:
        n = vt.Node(Vector(p), last)
        if last is not None:
            last.children.append(n)
        tree.nodes.append(n)
        last = n
    return last


def grow_branch(tree, start, d, length, step, rng, tropism=0.25, wander=0.12, children=None, inside=None, level=1, tips_level=3):
    """One branch from node `start`, direction `d`, in `step` metre segments. Gravitropism bends it up, more toward its end; `inside(p)` (> 1 =
    outside the envelope) steers it back in. `children(level, t, node, d, k)` may start side branches at each node."""
    up = Vector((0, 0, 1))
    n = max(2, round(length / step))
    d = d.normalized()
    node = start
    for s in range(n):
        t = (s + 1) / n
        d = (d + up * tropism * step * (0.35 + 1.3 * t) + vc.rand_unit(rng) * wander * step).normalized()
        p = node.p + d * step
        if inside is not None:
            q = inside(p)
            if q > 1.0:
                # turn along the envelope instead of leaving it
                out = Vector((p.x, p.y, (p.z - inside.cz) * 1.6)).normalized()
                d = (d - out * max(d.dot(out), 0.0) * 1.2).normalized()
                p = node.p + d * step * 0.7
        m = vt.Node(p, node)
        node.children.append(m)
        tree.nodes.append(m)
        node = m
        if children:
            children(level, t, node, d, s)
    if level >= tips_level:
        tree.tips.append(node.p.copy())
    return node


# ---------------------------------------------------------------- the proxy

class Lobe:
    def __init__(self, c, r, phase, bumps=()):
        self.c = np.array(c, np.float32)
        self.r = np.array(r, np.float32)
        self.phase = phase
        self.bumps = list(bumps)  # [(centre, radius)]


def _smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
    return b + (a - b) * h - k * h * (1.0 - h)


class LobeField:
    """The crown's smooth proxy."""

    def __init__(self, lobes, k_union=0.25, k_bump=0.55, underside=0.5, under_k=0.4, wobble=(0.0, 1.0, 0.0), crown_grad=0.0, seed=0, hollow=None):
        self.lobes = lobes
        self.hollow = hollow  # (centre, radii, k): an ellipsoid carved out of the crown's underside, so the rim hangs below the limbs and the crown is a canopy, not a solid
        self.k_union = k_union
        self.k_bump = k_bump
        self.underside = underside
        self.under_k = under_k
        self.wobble = wobble  # (amplitude m, frequency /m, phase): low-frequency noise on the surface: no lobe is an ellipsoid
        self.crown_grad = crown_grad  # the crown's own value gradient: how much darker its lowest point is than its top
        self.ph = np.random.default_rng(seed).uniform(0.0, 6.28, 6).astype(np.float32)
        self.zlo = float(min(L.c[2] - L.r[2] for L in lobes))
        self.zhi = float(max(L.c[2] + L.r[2] for L in lobes))
        self.notches = []  # (centre, radius, k): spheres bitten out of the outline (add_notches): bays and sky gaps, so the edge isn't one smooth balloon

    def _wob(self, P):
        a, f, _ = self.wobble
        if a <= 0.0:
            return 0.0
        ph = self.ph
        n1 = np.sin(P[:, 0] * f + ph[0]) * np.sin(P[:, 1] * f * 1.1 + ph[1]) * np.sin(P[:, 2] * f * 1.3 + ph[2])
        g = f * 2.3
        n2 = np.sin(P[:, 0] * g + ph[3] + P[:, 2]) * np.sin(P[:, 1] * g + ph[4]) * np.sin(P[:, 2] * g + ph[5] + P[:, 0])
        return a * n1 * 2.0 + a * 0.9 * n2

    def lobe_d(self, P, i):
        L = self.lobes[i]
        q = P - L.c
        k0 = np.linalg.norm(q / L.r, axis=1)
        k1 = np.linalg.norm(q / (L.r * L.r), axis=1)
        d = k0 * (k0 - 1.0) / np.maximum(k1, 1e-5)
        for bc, br in L.bumps:
            db = np.linalg.norm(P - bc, axis=1) - br
            d = _smin(d, db, self.k_bump)
        # the flat, shaded underside of a cloud
        floor = (L.c[2] - L.r[2] * self.underside) - P[:, 2]
        d = -_smin(-d, -floor, self.under_k)
        if self.hollow is not None:
            hc, hr, hk = self.hollow
            q = P - np.array(hc, np.float32)
            hr = np.array(hr, np.float32)
            h0 = np.linalg.norm(q / hr, axis=1)
            h1 = np.linalg.norm(q / (hr * hr), axis=1)
            d = -_smin(-d, h0 * (h0 - 1.0) / np.maximum(h1, 1e-5), hk)
        for nc, nr, nk in self.notches:
            d = -_smin(-d, np.linalg.norm(P - nc, axis=1) - nr, nk)
        return d + self._wob(P)

    def d(self, P):
        out = None
        for i in range(len(self.lobes)):
            di = self.lobe_d(P, i)
            out = di if out is None else _smin(out, di, self.k_union)
        return out

    def nearest(self, P):
        ds = np.stack([self.lobe_d(P, i) for i in range(len(self.lobes))], 1)
        return np.argmin(ds, axis=1)

    def _grad(self, fn, P, h):
        g = np.empty_like(P)
        for a in range(3):
            e = np.zeros(3, np.float32)
            e[a] = h
            g[:, a] = fn(P + e) - fn(P - e)
        n = np.linalg.norm(g, axis=1, keepdims=True)
        return g / np.maximum(n, 1e-6)

    def normal(self, P, h=0.3):
        return self._grad(self.d, P, h)

    def lobe_normal(self, P, i, h=0.3):
        return self._grad(lambda Q: self.lobe_d(Q, i), P, h)

    def ao(self, P, N, steps=(0.5, 1.1, 2.0, 3.2), strength=0.9, sky=0.5):
        """1 = open, toward 0 in valleys and under the crown: the field's distance along the normal, then a look straight up."""
        occ = np.zeros(len(P), np.float32)
        tot = 0.0
        for i, s in enumerate(steps):
            w = 1.0 / (1.0 + i * 0.5)
            occ += w * np.clip((s - self.d(P + N * s)) / s, 0.0, 1.0)
            tot += w
        a = np.clip(1.0 - strength * occ / tot, 0.0, 1.0)
        # is there crown above this point?
        up = np.zeros(len(P), np.float32)
        tot = 0.0
        for i, s in enumerate((0.7, 1.5, 2.6, 4.0, 5.5)):
            w = 1.0
            q = P + UP * s
            up += w * np.clip(0.5 - self.d(q) / 1.4, 0.0, 1.0)
            tot += w
        return a * (1.0 - sky * up / tot)

    def lobe_grad(self, P, strength):
        """Each lobe a little cloud: light on top, dark underneath, whatever the sun does (the value group the eye reads first). 1 - strength at
        the underside, 1 from three quarters of the way up."""
        idx = self.nearest(P)
        c = np.array([self.lobes[int(i)].c for i in idx], np.float32)
        r = np.array([self.lobes[int(i)].r for i in idx], np.float32)
        low = c[:, 2] - r[:, 2] * self.underside
        t = np.clip((P[:, 2] - low) / (r[:, 2] * (1.0 + self.underside) * 0.75), 0.0, 1.0)
        crown = 1.0 - self.crown_grad * (1.0 - np.clip((P[:, 2] - self.zlo) / max(self.zhi - self.zlo, 0.1), 0.0, 1.0))
        return (1.0 - strength * (1.0 - t * t * (3.0 - 2.0 * t))) * crown

    def crease(self, P, width, strength):
        """A painter's fold between masses: 1 on a mass, 1 - strength where two masses meet (a shallow valley reads as a dark line only if something draws it)."""
        if strength <= 0.0:
            return np.ones(len(P), np.float32)
        ds = np.sort(np.stack([self.lobe_d(P, i) for i in range(len(self.lobes))], 1), axis=1)
        t = np.clip((ds[:, 1] - ds[:, 0]) / width, 0.0, 1.0)
        return 1.0 - strength * (1.0 - t * t * (3.0 - 2.0 * t))

    def surface_points(self, n_try, lo, hi, rng, level=0.0, iters=5):
        """Points on the level set: random points in the box pulled onto it along the gradient."""
        P = rng.uniform(lo, hi, (n_try, 3)).astype(np.float32)
        P = P[self.d(P) < 3.0]
        for _ in range(iters):
            P = P - self.normal(P, 0.2) * (self.d(P) - level)[:, None]
        return P[np.abs(self.d(P) - level) < 0.15]

    def bbox(self, margin=0.5):
        lo = np.min([L.c - L.r for L in self.lobes], axis=0) - margin
        hi = np.max([L.c + L.r for L in self.lobes], axis=0) + margin
        for L in self.lobes:
            for bc, br in L.bumps:
                lo = np.minimum(lo, np.array(bc) - br - margin)
                hi = np.maximum(hi, np.array(bc) + br + margin)
        return lo, hi


def add_notches(field, rng, count, radius=(1.0, 1.9), deep=0.3, sep=2.6, z_min=0.35, k=0.45):
    """Bites out of a crown's outline (rollout wave 1b: the merged canopy read as a smooth balloon). Centres sit on the surface where it faces sideways or up, at least
    `sep` apart, above `z_min` of the crown's height (the underside is hollow already); a share `deep` of them sits inside and cuts through to the sky between masses."""
    lo, hi = field.bbox(0.3)
    P = field.surface_points(20000, lo, hi, rng)
    N = field.normal(P)
    zr = (P[:, 2] - field.zlo) / max(field.zhi - field.zlo, 0.1)
    ok = (zr > z_min) & (N[:, 2] < 0.75)
    P, N = P[ok], N[ok]
    out = []
    for i in rng.permutation(len(P)):
        if len(out) >= count:
            break
        if any(np.linalg.norm(P[i] - q[0]) < sep for q in out):
            continue
        r = float(rng.uniform(*radius))
        dp = len(out) < round(count * deep)
        c = P[i] + N[i] * (r * (-0.15 if dp else 0.35))
        out.append((c.astype(np.float32), r * (1.15 if dp else 1.0), k))
    field.notches = out
    return out


def add_bumps(lobe, rng, count, frac=(0.32, 0.5), top_bias=0.25):
    """Sub-mounds on a lobe's upper surface, so that it reads as a cauliflower from close and as a soft mound from far."""
    rr = float(np.min(lobe.r))
    pts = []
    tries = 0
    while len(pts) < count and tries < 400:
        tries += 1
        v = rng.normal(size=3)
        v /= np.linalg.norm(v)
        v[2] = abs(v[2]) * (1.0 - top_bias) + top_bias * 0.8
        v /= np.linalg.norm(v)
        p = lobe.c + lobe.r * v * 0.78
        if any(np.linalg.norm(p - q[0]) < rr * 0.62 for q in pts):
            continue
        pts.append((p.astype(np.float32), float(rr * rng.uniform(*frac))))
    lobe.bumps = pts


# ---------------------------------------------------------------- the crown's parts

def bend_weight(P, height, reach):
    """As veg_tree.bend_weight, vectorized: the wood and the foliage must agree (the leaves stay on their branches)."""
    h = np.clip(P[:, 2], 0.0, None) / height
    side = np.linalg.norm(P[:, :2], axis=1) / max(reach, 0.1)
    return np.minimum(1.0, 0.75 * h ** 1.6 + 0.45 * side ** 1.3)


def add_blob(geo, field, mat, inset, tris, voxel, height, reach, ao_floor=0.12, up_bias=0.1, name="blob", lobe_grad=0.5, crease=(1.0, 0.0)):
    """The opaque inner body: the field's level set `inset` metres inside, decimated. Normals from the field, the lobe's centre in CUSTOM0."""
    lo, hi = field.bbox(0.6)
    ob = libsdf.mesh(lambda P: field.d(P.astype(np.float32)) + inset, lo.tolist(), hi.tolist(), voxel, name=name)
    libsdf.decimate(ob, tris=tris)
    me = ob.data
    n = len(me.vertices)
    co = np.empty(n * 3, np.float32)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    faces = [tuple(p.vertices) for p in me.polygons]
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    N = field.normal(co)
    N = N + UP * up_bias
    N /= np.linalg.norm(N, axis=1, keepdims=True)
    ao = np.maximum(field.ao(co, N) * field.lobe_grad(co, lobe_grad) * field.crease(co, *crease), ao_floor)
    w = bend_weight(co, height, reach)
    near = field.nearest(co)
    base = len(geo.co)
    for i in range(n):
        L = field.lobes[int(near[i])]
        off = to_godot(co[i] - L.c)
        geo.vert(tuple(co[i]), tuple(N[i]), (0.0, 0.0), (float(w[i]), 0.5 + (L.phase - 0.5) * 0.7, float(ao[i]), 0.0),
                 c0=(float(off[0]), float(off[1]), float(off[2]), L.phase))
    for f in faces:
        geo.face(tuple(base + v for v in f), mat)
    return len(faces)


def poisson_cards(field, rng, spacing, level, under_keep=0.45, n_try=40000, fill=0.76, rim_only=False, where=None):
    """Evenly spaced spots on the proxy: (position, lobe index). Fewer on the undersides (the god camera looks down). Dart throwing leaves holes a card wide, which show as
    dark pits in a crown, so a second pass at `fill` x spacing takes what's left."""
    lo, hi = field.bbox(0.3)
    P = field.surface_points(n_try, lo, hi, rng, level=level)
    N = field.normal(P)
    keep = under_keep + (1.0 - under_keep) * np.clip((N[:, 2] + 0.75) / 0.6, 0.0, 1.0)
    P = P[rng.uniform(size=len(P)) < keep]
    if rim_only:
        # (sprigs past the outline: only where a card's outline shows against the sky or the ground, not on the tops)
        P = P[np.abs(field.normal(P)[:, 2]) < 0.6]
    if where is not None:
        P = P[where(P)]  # (a part of the crown only: a blossom tree's young leaves, low on the rim)
    rng.shuffle(P)
    out = np.empty((0, 3), np.float32)
    for sp in (spacing, spacing * fill):
        s2 = sp * sp
        for p in P:
            if len(out) and (np.sum((out - p) ** 2, axis=1) < s2).any():
                continue
            out = np.vstack((out, p[None]))
    return out, field.nearest(out)


def add_cards(geo, field, mat, spacing, size, level, height, reach, seed, quads=4, aspect=1.0, roll=0.45, jitter=0.2, lobe_mix=0.9,
              ao_floor=0.16, up_bias=0.1, edge_ao=0.92, under_keep_far=False, lobe_grad=0.45, tuft=0.26, rim_only=False, n_jit=0.0, under_keep=0.45, crease=(1.0, 0.0), project=0.0, phase_jit=0.15, where=None, size_pow=1.0):
    """(size_pow > 1: most cards small and a few big, so same-size cards don't tile into fish scales.) Cluster cards on the proxy: each a 5-vertex quad (4 triangles) with the proxy's normals. Painted top up, a little rolled. `tuft`: each card is one tuft, darker
    along its lower edge, so overlapping cards stack into scallops like the concept's crown (the atlas itself is painted flat)."""
    rng = np.random.default_rng(seed)
    P, lab = poisson_cards(field, rng, spacing, level, under_keep=0.2 if under_keep_far else under_keep, rim_only=rim_only, where=where)
    up = Vector((0, 0, 1))
    count = 0
    atlas_n = int(round(math.sqrt(quads)))
    order = rng.permutation(quads * (len(P) // quads + 1)) % quads
    for ci, (p, li) in enumerate(zip(P, lab)):
        L = field.lobes[int(li)]
        pv = Vector(p)
        n0 = field.lobe_normal(p[None], int(li))[0]
        n = (Vector(n0) + Vector(rng.normal(size=3)) * jitter).normalized()
        u = up - n * up.dot(n)
        if u.length < 0.25:
            outward = Vector((p[0], p[1], 0.0))
            u = (u + (outward.normalized() if outward.length > 0.1 else Vector((1, 0, 0))) * 0.5)
        u.normalize()
        u = vc.rot_about(u, n, float(rng.uniform(-roll, roll)))
        t = u.cross(n).normalized()
        s = float(size[0] + (size[1] - size[0]) * rng.uniform() ** size_pow)
        if p[2] < L.c[2] - 0.3 * L.r[2]:
            s *= 0.85  # undersides: a little smaller
        hw, hh = s * 0.5, s * 0.5 * aspect
        q = int(order[ci])
        qx, qy = q % atlas_n, q // atlas_n
        mirror = rng.uniform() < 0.5
        corners = [(-1, -1), (1, -1), (1, 1), (-1, 1), (0, 0)]
        co = np.array([tuple(pv + t * (cx * hw) + u * (cy * hh)) for cx, cy in corners], np.float32)
        # normals: the card's own lobe, blended with the whole crown (valleys stay soft), a little upward
        # (project, metres: the normal's blur. Light and AO come from the proxy's surface under each corner, not from out in the air where a big card's corner reaches: overlapping
        # cards then agree on their value, so a crown shades as one soft form, and only the atlas's outlines draw on it. Without it every card shows as a scale with its own value.)
        qo = co
        if project > 0.0:
            for _ in range(3):
                qo = qo - field.normal(qo, 0.25) * field.d(qo)[:, None]
            nl = field.lobe_normal(qo, int(li), project)
            nu = field.normal(qo, project)
        else:
            nl = field.lobe_normal(co, int(li))
            nu = field.normal(co)
        # (n_jit: each card tips a little its own way, so a mound isn't lit like one smooth ball)
        nn = nl * lobe_mix + nu * (1.0 - lobe_mix) + UP * up_bias + np.array(rng.normal(size=3), np.float32) * n_jit
        nn /= np.linalg.norm(nn, axis=1, keepdims=True)
        ao = np.maximum(field.ao(qo, nn) * field.lobe_grad(qo, lobe_grad) * field.crease(qo, *crease), ao_floor)
        w0 = float(bend_weight(p[None], height, reach)[0])
        g = float(np.clip(0.5 + (L.phase - 0.5) * 0.7 + float(rng.uniform(-phase_jit, phase_jit)), 0.0, 1.0))
        ng = to_godot(tuple(n))
        hand_over = float(rng.uniform(0.0, 1.0))  # when this card leaves or arrives in the LOD hand-over (CUSTOM1.w)
        ids = []
        for i, (cx, cy) in enumerate(corners):
            uu = cx * 0.5 + 0.5
            if mirror:
                uu = 1.0 - uu
            vv = 1.0 - (cy * 0.5 + 0.5)
            uvp = ((qx + uu) / atlas_n, 1.0 - (qy + vv) / atlas_n)
            off = to_godot(tuple(co[i] - p))
            flut = 0.0 if i == 4 else 1.0
            a = float(ao[i]) * (1.0 if i == 4 else edge_ao) * (1.0 - tuft * (0.5 - 0.5 * cy))
            ids.append(geo.vert(tuple(co[i]), tuple(nn[i]), uvp, (w0, g, a, flut), uv2=(float(cx), float(cy)),
                                c0=(float(off[0]), float(off[1]), float(off[2]), L.phase),
                                c1=(float(ng[0]), float(ng[1]), float(ng[2]), hand_over)))
        for i in range(4):
            geo.face((ids[i], ids[(i + 1) % 4], ids[4]), mat)
        count += 1
    return count


def skin_nodes(ch, skin_min, min_len=0.9):
    """How many of a chain's first nodes belong to the WoodSkin: those at least skin_min thick. A chain that's thick for less than min_len metres stays a twig (0): as a stub on
    the skin it decimates to a spike."""
    n = len(ch)
    for i, nd in enumerate(ch):
        if i > 0 and nd.r < skin_min:
            n = i
            break
    length = sum((ch[i + 1].p - ch[i].p).length for i in range(n - 1))
    return n if length >= min_len or ch[0].parent is None else 0


def build_wood(geo, nodes, mat, height, reach, min_radius, crown, rng, sides_for, bark_tile=0.6, flare=0.8, ridges=0.08, lobes=7, ao_floor=0.5, step_k=1.0, collar=0.55, skin_min=None):
    """Bark tubes along the tree's chains (as veg_tree.build_bark): smoothed paths, more rings on thick wood, and a collar where a branch leaves its parent, so
    a fork reads as growing out of the wood rather than as one tube stuck through another. `skin_min`: wood thicker than this belongs to the WoodSkin, so a
    chain's tube starts at the last node inside the skin."""
    root = nodes[0]
    for ch in vt.chains(root, min_radius):
        if skin_min is not None:
            first = skin_nodes(ch, skin_min)
            if first == len(ch):
                continue
            ch = ch[max(first - 2, 0):]  # (starts well inside the skin: the skin's end must not show the tube's open start)
            if len(ch) < 2:
                continue
        pts = [n.p.copy() for n in ch]
        radii = [n.r for n in ch]
        is_trunk = ch[0] is root
        parent_r = ch[0].r
        if not is_trunk:
            radii[0] = radii[1]
        r0 = radii[0]
        for _ in range(2):
            if len(pts) > 3:
                pts = [pts[0]] + [(pts[i - 1] + pts[i] * 2.0 + pts[i + 1]) * 0.25 for i in range(1, len(pts) - 1)] + [pts[-1]]
        rp, rr = vc.resample(pts, radii, (max(0.3, min(0.65, r0 * 1.8)) if r0 > 0.2 else 0.9) * step_k)
        if is_trunk:
            for i, p in enumerate(rp):
                rr[i] *= 1.0 + flare * 0.6 * math.exp(-max(p.z, 0) / 0.5)
        else:
            s = 0.0
            for i in range(len(rp)):
                if i:
                    s += (rp[i] - rp[i - 1]).length
                rr[i] *= 1.0 + collar * math.exp(-s / (parent_r * 1.6 + 0.05))
        if skin_min is not None:
            # a thin limb narrower than the skin it leaves, and tapering to a closed point: a chain ends where its children get too thin to build, and a full-width end reads as sawn off
            for i in range(len(rr)):
                rr[i] *= 0.82 * vc.lerp(1.0, 0.3, vc.smoothstep(0.5, 1.0, i / max(len(rr) - 1, 1)))
        phase = rng.random()

        def col(i, t, rp=rp, ch=ch, phase=phase):
            p = rp[i]
            best = min(ch, key=lambda n: (n.p - p).length_squared)
            w = vt.bend_weight(best, height, reach)
            d = crown.depth(p)
            ao = vc.lerp(ao_floor, 1.0, vc.smoothstep(0.2, 1.05, d))
            if p.z < 0.6:
                ao *= vc.lerp(0.55, 1.0, max(p.z, 0) / 0.6)
            return (w, phase, ao, 0.0)
        rf = None
        if is_trunk and flare > 0:
            rf = vc.buttress(lobes, flare * 1.2, 0.6, seed=rng.random() * 6, ridges=ridges)
        elif ridges > 0 and r0 > 0.18:
            rf = vc.buttress(1, 0.0, 1.0, seed=rng.random() * 6, ridges=ridges * 0.7)
        vc.tube(geo, rp, rr, sides_for(r0), mat, col, uv_scale_v=bark_tile, u_tiles=max(1, round(2 * math.pi * r0 / bark_tile)), cap_end=r0 < 0.12 or skin_min is not None, radius_fn=rf)


def add_skirt(geo, field, mat, count, height, seed, r_max, size=(0.42, 0.7), rise=(0.32, 0.55)):
    """Tufts of the meadow's own grass round a plant's foot (crossed quads), dark where they meet it: what grounds a shrub on the grass. They stand just outside the field's
    outline at knee height, inside `r_max` (the footprint)."""
    rng = np.random.default_rng(seed)
    n = 0
    a0 = float(rng.uniform(0, math.tau))
    for k in range(count):
        a = a0 + (k + float(rng.uniform(-0.3, 0.3))) * math.tau / count
        d = np.array((math.cos(a), math.sin(a), 0.0), np.float32)
        # the outline: the farthest point of the mounds along this bearing, at any height (they have flat undersides, so knee height alone finds nothing)
        rs = np.linspace(0.1, r_max, 40, dtype=np.float32)
        r0 = 0.5
        for z in (0.25, 0.45, 0.7, 0.95):
            ins = np.nonzero(field.d(rs[:, None] * d[None, :] + np.array((0.0, 0.0, z), np.float32)) < 0.0)[0]
            if len(ins):
                r0 = max(r0, float(rs[ins[-1]]))
        c = d * min(r0 + float(rng.uniform(0.05, 0.28)), r_max - 0.12)
        w, h = float(rng.uniform(*size)) * 0.5, float(rng.uniform(*rise))
        q = float(rng.uniform(0, math.pi))
        phase = float(rng.uniform(0, 1))
        hand = float(rng.uniform(0, 1))
        for t in (q, q + math.pi * 0.5):
            e = np.array((math.cos(t), math.sin(t), 0.0), np.float32) * w
            ids = []
            for (cx, cz) in ((-1, 0), (1, 0), (1, 1), (-1, 1)):
                co = c + e * cx + np.array((0.0, 0.0, cz * h - 0.04), np.float32)
                nn = (Vector((d[0] * 0.35, d[1] * 0.35, 1.0))).normalized()
                ids.append(geo.vert(tuple(co), tuple(nn), (cx * 0.5 + 0.5, float(cz)), (0.12 * cz, phase, 0.3 + 0.62 * cz, float(cz)), c1=(0.0, 1.0, 0.0, hand)))
            geo.face((ids[0], ids[1], ids[2]), mat)
            geo.face((ids[0], ids[2], ids[3]), mat)
            n += 2
    return n


# ---------------------------------------------------------------- one skin for the thick wood

class WoodSkin:
    """Trunk, great limbs and roots as ONE surface: capsule chains ("strands") rasterized into a distance grid and smooth-unioned, so a fork is a fillet instead of a
    tube through a tube. Thin strands wound around a thick chain are its sinews, and the trunk's sinews run on down into the roots, which is what makes the flare."""

    def __init__(self, lo, hi, h, far=1.0):
        self.lo = np.array(lo, np.float32)
        self.h = float(h)
        self.n = (np.ceil((np.array(hi, np.float32) - self.lo) / self.h).astype(int) + 1)
        self.hi = self.lo + (self.n - 1) * self.h
        self.far = far
        self.grid = np.full(self.n, far, np.float32)
        self.cores = []

    def add(self, pts, radii, k, core=False, margin=0.25):
        """A strand: pts (N, 3), radii (N), smooth-unioned with k. A core also carries the bark's UVs (see add_skin)."""
        pts = np.asarray(pts, np.float32)
        radii = np.asarray(radii, np.float32)
        m = max(k * 2.0, margin) + self.h * 2
        rmax = float(radii.max())
        i0 = np.maximum(np.floor((pts.min(0) - rmax - m - self.lo) / self.h).astype(int), 0)
        i1 = np.minimum(np.ceil((pts.max(0) + rmax + m - self.lo) / self.h).astype(int) + 1, self.n)
        sub = np.full(i1 - i0, self.far, np.float32)
        for a, b, ra, rb in zip(pts[:-1], pts[1:], radii[:-1], radii[1:]):
            r = max(ra, rb) + m
            j0 = np.maximum(np.floor((np.minimum(a, b) - r - self.lo) / self.h).astype(int), i0)
            j1 = np.minimum(np.ceil((np.maximum(a, b) + r - self.lo) / self.h).astype(int) + 1, i1)
            if (j1 <= j0).any():
                continue
            xs = [self.lo[c] + np.arange(j0[c], j1[c], dtype=np.float32) * self.h for c in range(3)]
            X, Y, Z = np.meshgrid(*xs, indexing="ij", sparse=True)
            ba = b - a
            bb = max(float(ba @ ba), 1e-8)
            t = np.clip(((X - a[0]) * ba[0] + (Y - a[1]) * ba[1] + (Z - a[2]) * ba[2]) / bb, 0.0, 1.0)
            dx, dy, dz = X - a[0] - t * ba[0], Y - a[1] - t * ba[1], Z - a[2] - t * ba[2]
            d = np.sqrt(dx * dx + dy * dy + dz * dz) - (ra + (rb - ra) * t)
            sl = tuple(slice(j0[c] - i0[c], j1[c] - i0[c]) for c in range(3))
            sub[sl] = np.minimum(sub[sl], d)
        box = tuple(slice(i0[c], i1[c]) for c in range(3))
        g = self.grid[box]
        # (smooth only near the surface: far from it, the union must not creep down with every strand)
        self.grid[box] = np.where(np.minimum(g, sub) < k * 1.5, _smin(g, sub, k), np.minimum(g, sub))
        if core:
            self.cores.append((pts, radii))

    def sample(self, P):
        """Trilinear look-up: the field at (N, 3) points."""
        q = np.clip((np.asarray(P, np.float32) - self.lo) / self.h, 0.0, self.n - 1.001)
        i = q.astype(int)
        f = q - i
        out = 0.0
        for dx in (0, 1):
            wx = f[:, 0] if dx else 1.0 - f[:, 0]
            for dy in (0, 1):
                wy = f[:, 1] if dy else 1.0 - f[:, 1]
                for dz in (0, 1):
                    wz = f[:, 2] if dz else 1.0 - f[:, 2]
                    out = out + self.grid[i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz] * wx * wy * wz
        return out

    def normal(self, P, e=None):
        e = e or self.h * 1.2
        g = np.empty((len(P), 3), np.float32)
        for a in range(3):
            o = np.zeros(3, np.float32)
            o[a] = e
            g[:, a] = self.sample(P + o) - self.sample(P - o)
        return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-6)

    def high(self):
        return libsdf.mesh(self.sample, self.lo.tolist(), self.hi.tolist(), self.h, name="wood_skin")


def chaikin(pts, radii, rounds=2):
    """Corner cutting: a chain with no corners at its nodes, so the field (and the limb's silhouette, once decimated) has none either. The ends stay put."""
    P, R = np.asarray(pts, np.float32), np.asarray(radii, np.float32)
    for _ in range(rounds):
        if len(P) < 3:
            break
        q = np.stack((P[:-1] * 0.75 + P[1:] * 0.25, P[:-1] * 0.25 + P[1:] * 0.75), 1).reshape(-1, 3)
        r = np.stack((R[:-1] * 0.75 + R[1:] * 0.25, R[:-1] * 0.25 + R[1:] * 0.75), 1).reshape(-1)
        P = np.vstack((P[:1], q, P[-1:]))
        R = np.concatenate((R[:1], r, R[-1:]))
    return P, R


def _chain_frames(pts):
    """Parallel-transported frames along a polyline: (tangents, n1, n2, arc length)."""
    T = np.gradient(pts, axis=0)
    T /= np.maximum(np.linalg.norm(T, axis=1, keepdims=True), 1e-6)
    n1 = np.zeros_like(pts)
    a = np.array((1.0, 0.0, 0.0), np.float32) if abs(T[0][0]) < 0.8 else np.array((0.0, 1.0, 0.0), np.float32)
    v = a - T[0] * float(a @ T[0])
    n1[0] = v / np.linalg.norm(v)
    for i in range(1, len(pts)):
        v = n1[i - 1] - T[i] * float(n1[i - 1] @ T[i])
        n1[i] = v / max(float(np.linalg.norm(v)), 1e-6)
    n2 = np.cross(T, n1)
    s = np.concatenate(([0.0], np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))))
    return T, n1, n2, s


def add_skin(geo, skin, mat, tris, height, reach, crown, tile=0.6, ao_floor=0.42, cut_below=-0.5, floor_z=-0.75, u_twist=0.1, first_bias=0.5, crotch_w=0.3, crotch_ao=0.5):
    """The skin as a game mesh: decimated, field normals, and bark UVs from its cores: u around the nearest core (a whole number of tiles, so it closes), v along it, one
    chain per face (the texture changes chain at a fork's crease; the normals don't). The first core (the trunk) wins faces up to `first_bias` metres further than the others:
    sinews stand well off its core, and without this the trunk's bark changes chain in plain sight. Past a chain's ends v keeps running (clamped, it streaks). Returns the triangle count."""
    ob = skin.high()
    libsdf.decimate(ob, tris=int(tris * 1.15))
    me = ob.data
    co = np.empty(len(me.vertices) * 3, np.float32)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    faces = [tuple(p.vertices) for p in me.polygons if len(p.vertices) == 3]
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    # (what's deep underground goes; enough stays that a tree on a slope still meets the ground on its downhill side)
    faces = [f for f in faces if max(co[f[0]][2], co[f[1]][2], co[f[2]][2]) > cut_below]
    co[:, 2] = np.maximum(co[:, 2], floor_z)
    N = skin.normal(co)
    open_up = np.clip(skin.sample(co + N * 0.2) / 0.2, 0.0, 1.0)
    w = bend_weight(co, height, reach)
    # all core segments, for the nearest core of each face
    A, B, RA, RB, CH = [], [], [], [], []
    frames = []
    for ci, (pts, radii) in enumerate(skin.cores):
        frames.append(_chain_frames(pts))
        A.append(pts[:-1])
        B.append(pts[1:])
        RA.append(radii[:-1])
        RB.append(radii[1:])
        CH.append(np.full(len(pts) - 1, ci))
    A, B, RA, RB, CH = np.concatenate(A), np.concatenate(B), np.concatenate(RA), np.concatenate(RB), np.concatenate(CH)
    U = [max(1, round(2.0 * math.pi * float(np.mean(r)) * 0.8 / tile)) for _, r in skin.cores]

    def closest(P, seg_ids):
        a, b = A[seg_ids], B[seg_ids]
        ba = b - a
        t = np.clip(((P[:, None, :] - a[None, :, :]) * ba[None, :, :]).sum(2) / np.maximum((ba * ba).sum(1), 1e-8)[None, :], 0.0, 1.0)
        q = a[None, :, :] + t[:, :, None] * ba[None, :, :]
        d = np.linalg.norm(P[:, None, :] - q, axis=2) - (RA[seg_ids][None, :] + (RB[seg_ids] - RA[seg_ids])[None, :] * t)
        return d, t
    cent = co[np.array(faces)].mean(1)
    # per face: its chains, nearest first
    n_ch = len(skin.cores)
    rank = np.zeros((len(faces), n_ch), np.float32)
    for i0 in range(0, len(faces), 256):
        d, _ = closest(cent[i0:i0 + 256], np.arange(len(A)))
        d = d - first_bias * (CH == 0)[None, :]
        for ci in range(n_ch):
            rank[i0:i0 + 256, ci] = d[:, CH == ci].min(1)
    order = np.argsort(rank, axis=1)[:, :4]

    def uvs_on(f, ci):
        """The face's three UVs on chain ci, and how anisotropic the mapping is (ratio of the singular values)."""
        ids = np.nonzero(CH == ci)[0]
        P = co[list(f)]
        d, t = closest(P, ids)
        seg = np.argmin(d, axis=1)
        T, n1, n2, s = frames[ci]
        pts = skin.cores[ci][0]
        th0 = None
        out = []
        for k in range(3):
            j = int(seg[k])
            i = int(ids[j] - ids[0])
            tt = float(t[k, j])
            ba = pts[i + 1] - pts[i]
            if (i == 0 and tt <= 0.0) or (i == len(pts) - 2 and tt >= 1.0):
                tt = float((P[k] - pts[i]) @ ba / max(float(ba @ ba), 1e-8))
            q = P[k] - (pts[i] + ba * tt)
            th = math.atan2(float(q @ n2[i]), float(q @ n1[i]))
            if th0 is None:
                th0 = th
            wrap = round((th0 - th) / (2.0 * math.pi))
            th += wrap * 2.0 * math.pi
            sv = float(s[i] + (s[i + 1] - s[i]) * tt)
            out.append(((th / (2.0 * math.pi) * U[ci] + sv * u_twist, sv / tile), int(wrap)))
        e1, e2 = P[1] - P[0], P[2] - P[0]
        l1 = max(float(np.linalg.norm(e1)), 1e-6)
        x = e1 / l1
        y = e2 - x * float(e2 @ x)
        ly = max(float(np.linalg.norm(y)), 1e-6)
        uv = [o[0] for o in out]
        J = np.array(((uv[1][0] - uv[0][0], uv[2][0] - uv[0][0]), (uv[1][1] - uv[0][1], uv[2][1] - uv[0][1])), np.float32) @ np.linalg.inv(np.array(((l1, float(e2 @ x)), (0.0, ly)), np.float32))
        sv_ = np.linalg.svd(J, compute_uv=False)
        return out, float(sv_[0] / max(float(sv_[1]), 1e-5))

    # crotches: where two chains meet, the bark changes chain. Dark there, as a real crotch is, and the change doesn't show
    crotch = np.zeros(len(co), np.float32)
    if n_ch > 1:
        for i0 in range(0, len(co), 256):
            d, _ = closest(co[i0:i0 + 256], np.arange(len(A)))
            per = np.stack([d[:, CH == ci].min(1) for ci in range(n_ch)], 1)
            per.sort(axis=1)
            crotch[i0:i0 + 256] = 1.0 - np.clip((per[:, 1] - per[:, 0]) / crotch_w, 0.0, 1.0)
    remap = {}
    moved = 0
    for fi, f in enumerate(faces):
        # the nearest chain, unless it stretches the bark and another chain doesn't (a face across a chain's bend or start)
        best = None
        for rk, ci in enumerate(order[fi]):
            ci = int(ci)
            got, an = uvs_on(f, ci)
            if best is None or an < best[1]:
                best = (got, an, ci, rk)
            if an < 3.5:
                break
        got, an, ci, rk = best
        moved += rk > 0
        idx = []
        for (uv_, wrap), v in zip(got, f):
            key = (v, ci, wrap)
            if key not in remap:
                ao = max(ao_floor, crown_ao(crown, co[v], ao_floor) * (0.5 + 0.5 * float(open_up[v])) * crown.sky(co[v]))
                if co[v][2] < 0.25:
                    ao *= 0.7 + 0.3 * max(float(co[v][2]), 0.0) / 0.25
                ao *= 1.0 - crotch_ao * float(crotch[v]) ** 2
                remap[key] = geo.vert(tuple(co[v]), tuple(N[v]), uv_, (float(w[v]), 0.5, ao, 0.0))
            idx.append(remap[key])
        geo.face(tuple(idx), mat)
    print(f"  skin: {len(faces)} faces on {n_ch} chains, {moved} moved to a less stretched chain")
    return len(faces)


def crown_ao(crown, p, floor):
    return vc.lerp(floor, 1.0, vc.smoothstep(0.2, 1.05, crown.depth(p)))


class WoodCrown:
    """What veg_tree.build_bark needs of a crown: depth (0 deep inside .. 1 at the surface) for the wood's AO."""

    def __init__(self, field, deep=3.0, under=1.0):
        self.field = field
        self.deep = deep
        self.under = under

    def depth(self, p):
        d = float(self.field.d(np.array([tuple(p)], np.float32))[0])
        return min(1.3, 1.0 + d / self.deep)

    def normal(self, p):
        return Vector(tuple(self.field.normal(np.array([tuple(p)], np.float32))[0]))

    def sky(self, p):
        """How much sky a piece of wood sees past the crown above it: 1 = open, `under` = right under a canopy. Default 1: older assets keep their look."""
        if self.under >= 1.0:
            return 1.0
        P = np.array([(p[0], p[1], p[2] + s) for s in (1.0, 2.5, 4.0, 6.0, 8.0)], np.float32)
        return vc.lerp(1.0, self.under, float(np.mean(self.field.d(P) < 0.2)) ** 0.6)
