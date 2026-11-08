"""Milestone 6, the village grows: what a building site needs (a stack of poles, a pile of thatch bundles
and turf sods, a small cooking fire, a lashed pole scaffold, plot stakes), the field being laid out (tools,
seedlings), the player's two Bloom totems (prayer and "build here") and a hamlet's small hearth.
The construction stages of the homes themselves are huts.py (`roundhouse(stage=...)`, `<id>_s0..s3`).
Fronts face Blender +Y (Godot -Z).

blender -b --python art/blender/village/growth.py [-- id ...]
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vk  # noqa: E402
from vk import C, Matrix, Vector, lerp, smoothstep  # noqa: E402

PAL = vk.PALETTE
RIBBON_TINTS = [PAL["cream"], PAL["ochre"], PAL["moss"], PAL["clay"], PAL["leaf"], PAL["gold"]]
LEAF_TINT = (0.85, 0.95, 0.7)
WOOD_TINT = (0.92, 0.84, 0.72)


def ring_points(n, r, z=0.0, jitter=0.0, rng=None, a0=0.0):
    out = []
    for k in range(n):
        a = a0 + 2 * math.pi * k / n + (rng.uniform(-jitter, jitter) if rng else 0)
        out.append((a, Vector((math.cos(a) * r, math.sin(a) * r, z))))
    return out


def pole(g, kit, p0, p1, r, tint=WOOD_TINT, ao=0.85, sides=6):
    vk.cylinder(g, p0, p1, r * 1.05, r, sides, kit.m("wood"), col=C(tint, ao), cap0=True, cap1=True,
                cap_mat=kit.m("logend"), cap_col=C((1.0, 0.88, 0.7)))


def lash(g, kit, p, axis, r=0.05):
    a = axis.normalized()
    vk.rope(g, p - a * 0.05, p + a * 0.05, r, kit.m("rope"), segs=1, sides=5, col=C((0.8, 0.7, 0.5), 0.85))


def footing(g, kit, rng, n=7, r=0.4):
    for a, p in ring_points(n, r, 0.0, 0.12, rng):
        s = rng.uniform(0.14, 0.22)
        vk.stone(g, p, (s * 1.2, s, s * 0.8), rng, kit.m("stone"), subdiv=1, sink=s * 0.3, half=True)


def frame_of(normal):
    """Two unit axes spanning the plane facing `normal`."""
    n = normal.normalized()
    u = n.cross(Vector((0, 0, 1)))
    u = u.normalized() if u.length > 1e-5 else Vector((1, 0, 0))
    return u, n.cross(u).normalized()


def disc(g, kit, center, normal, radius, mat, tint=(1, 1, 1), ao=1.0, sides=14, bulge=0.0):
    """A flat (or slightly domed) disc facing `normal`."""
    u, v = frame_of(normal)
    n = normal.normalized()
    c = g.vert(center + n * bulge, n, (0.5, 0.5), C(tint, ao))
    ring = []
    for k in range(sides + 1):
        a = 2 * math.pi * k / sides
        d = u * math.cos(a) + v * math.sin(a)
        ring.append(g.vert(center + d * radius, (n + d * 0.3).normalized(),
                           (0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)), C(tint, ao * 0.85)))
    for k in range(sides):
        g.face((ring[k], ring[k + 1], c), mat)


def ring_tube(g, kit, center, normal, radius, r_tube, mat, tint=(1, 1, 1), ao=0.9, n=18):
    u, v = frame_of(normal)
    pts = [center + (u * math.cos(2 * math.pi * k / n) + v * math.sin(2 * math.pi * k / n)) * radius for k in range(n + 1)]
    vk.vc.tube(g, pts, [r_tube] * len(pts), 6, mat, lambda i, t: C(tint, ao), uv_scale_v=1.0, u_tiles=1)


def leaf_blade(g, kit, base, tip, width, face, tint=LEAF_TINT, mat="carved"):
    """A carved leaf blade from `base` to `tip`, double-sided, its flat side facing `face`."""
    along = (tip - base).normalized()
    side = along.cross(face).normalized()
    nrm = side.cross(along).normalized()
    mid = base.lerp(tip, 0.45)
    pts = [base - side * width * 0.25, base + side * width * 0.25, mid + side * width * 0.5, tip,
           mid - side * width * 0.5]
    for sgn in (1, -1):
        nn = nrm * sgn
        ids = [g.vert(p + nn * 0.012, nn, (p.x * 2 + p.y, p.z * 2), C(tint, 0.92 if sgn > 0 else 0.7)) for p in pts]
        if sgn > 0:
            g.face([ids[0], ids[1], ids[2], ids[3]], kit.m(mat))
            g.face([ids[0], ids[3], ids[4]], kit.m(mat))
        else:
            g.face([ids[3], ids[2], ids[1], ids[0]], kit.m(mat))
            g.face([ids[4], ids[3], ids[0]], kit.m(mat))
    # the midrib
    vk.cylinder(g, base, base.lerp(tip, 0.85), width * 0.06, width * 0.02, 4, kit.m(mat), col=C(tint, 0.8), cap1=False)


def ember_heart(g, kit, center, normal, r, rng, petals=8):
    """The Bloom's ember motif: a glowing ember set in a carved ring, carved leaves radiating round it."""
    n = normal.normalized()
    disc(g, kit, center + n * 0.01, n, r * 0.82, kit.m("ember"), bulge=r * 0.25)
    ring_tube(g, kit, center + n * 0.02, n, r * 0.9, r * 0.16, kit.m("carved"), tint=(1.0, 0.92, 0.8))
    u, v = frame_of(n)
    for k in range(petals):
        a = 2 * math.pi * (k + 0.5) / petals
        d = u * math.cos(a) + v * math.sin(a)
        leaf_blade(g, kit, center + d * r * 1.0 + n * 0.02, center + d * r * 1.9 + n * 0.05, r * 0.55, n)


def crown(g, kit, top, n=7, reach=0.3, height=0.6, width=0.15):
    for k in range(n):
        a = 2 * math.pi * k / n
        d = Vector((math.cos(a), math.sin(a), 0))
        base = top + d * 0.1
        tip = base + d * reach + Vector((0, 0, height * (0.9 + 0.15 * math.cos(a * 2))))
        leaf_blade(g, kit, base, tip, width, d.cross(Vector((0, 0, 1))).cross(tip - base).normalized())


def clay_bowl(g, kit, center, r, h, ember=False):
    vk.lathe(g, [(0.0, 0.0), (r * 0.7, 0.0), (r, h * 0.6), (r * 1.02, h), (r * 0.9, h * 1.02), (r * 0.82, h * 0.5),
                 (0.0, h * 0.3)], 10, kit.m("clay"), lambda i, t, a: C((0.95, 0.75, 0.6), lerp(0.6, 1.0, t)), center=center)
    if ember:
        vk.lathe(g, [(r * 0.8, h * 0.6), (r * 0.5, h * 0.85), (0.0, h * 0.95)], 8, kit.m("ember"),
                 lambda i, t, a: C((1, 1, 1), 1.0), center=center)


def helix_band(g, kit, z0, z1, radius, turns, width, tint, phase=0.0, sgn=1):
    """A ribbon wound round a post (a flat band hugging it), for the woven ribbons."""
    n = int(turns * 18) + 1
    top, bot = [], []
    for k in range(n + 1):
        f = k / n
        a = phase + sgn * 2 * math.pi * turns * f
        d = Vector((math.cos(a), math.sin(a), 0))
        z = lerp(z0, z1, f)
        top.append(g.vert(d * radius + Vector((0, 0, z + width * 0.5)), d, (f * 4.0, 1.0), C(tint, 0.95)))
        bot.append(g.vert(d * radius + Vector((0, 0, z - width * 0.5)), d, (f * 4.0, 0.0), C(tint, 0.85)))
    for k in range(n):
        g.face((bot[k], bot[k + 1], top[k + 1], top[k]) if sgn > 0 else (bot[k + 1], bot[k], top[k], top[k + 1]),
               kit.m("ribbon"))


# ---------------------------------------------------------------- totems

def totem_prayer():
    """The prayer totem: a stout carved post (the leaf band of the trim sheet), a glowing ember heart in a
    sun of carved leaves, a crown of leaf blades round an ember bowl, a gourd lantern on a carved arm,
    ribbons, and a low offering stone before it with clay bowls, an ember lamp and flowers."""
    rng = random.Random(301)
    kit = vk.Kit("totem_prayer")
    g = kit.geo
    H = 2.75
    footing(g, kit, rng, 8, 0.42)
    vk.trim_post(g, kit, Vector((0, 0, -0.4)), Vector((0, 0, H)), 0.17, 1, rng, sides=10, plain_foot=0.75, knob=False)
    ember_heart(g, kit, Vector((0, 0.17, 1.72)), Vector((0, 1, 0)), 0.15, rng)
    ember_heart(g, kit, Vector((0, -0.17, 1.72)), Vector((0, -1, 0)), 0.12, rng, petals=6)
    # collar, crown and the ember bowl on top
    vk.cylinder(g, Vector((0, 0, H - 0.03)), Vector((0, 0, H + 0.1)), 0.2, 0.19, 12, kit.m("carved"),
                col=C((0.95, 0.85, 0.7), 0.9), cap1=True)
    crown(g, kit, Vector((0, 0, H + 0.08)), n=8, reach=0.3, height=0.55, width=0.16)
    clay_bowl(g, kit, Vector((0, 0, H + 0.1)), 0.13, 0.12, ember=True)
    # a carved arm with a gourd lantern
    arm0, arm1 = Vector((0.12, 0, H - 0.4)), Vector((0.62, 0.0, H - 0.28))
    pole(g, kit, arm0, arm1, 0.04, tint=(1.0, 0.92, 0.8))
    leaf_blade(g, kit, arm1, arm1 + Vector((0.16, 0, 0.18)), 0.09, Vector((0, 1, 0)))
    glow = vk.gourd_lantern(g, kit, arm1 - Vector((0.03, 0, 0.02)), length=0.28, scale=1.05, rng=rng)
    # ribbons tied under the collar
    for k in range(4):
        a = 2 * math.pi * k / 4 + 0.6
        top = Vector((math.cos(a) * 0.19, math.sin(a) * 0.19, H - 0.12))
        vk.ribbon(g, top, Vector((math.cos(a) * 0.15, math.sin(a) * 0.15, -1)), rng.uniform(0.7, 1.1), 0.08,
                  kit.m("ribbon"), rng, tint=RIBBON_TINTS[(k * 2 + 1) % 6])
    # the offering stone before it
    off = Vector((0, 0.78, 0))
    vk.stone(g, off + Vector((0, 0, 0.02)), (0.46, 0.34, 0.2), rng, kit.m("stone"), subdiv=2, lump=0.12, flat=0.3,
             sink=0.06, tint=(1.0, 0.97, 0.9))
    top_z = 0.2
    clay_bowl(g, kit, off + Vector((-0.15, 0.02, top_z)), 0.1, 0.08, ember=True)
    clay_bowl(g, kit, off + Vector((0.16, -0.04, top_z - 0.01)), 0.09, 0.07)
    vk.basket(g, kit, off + Vector((0.18, -0.04, top_z + 0.02)), rng, radius=0.07, height=0.05,
              filled=("flowers", (1, 1, 1)))
    for k in range(4):
        a = rng.uniform(0, 2 * math.pi)
        p = off + Vector((math.cos(a) * 0.5, math.sin(a) * 0.38, 0.0))
        vk.tuft(g, p, Vector((0, 0, 1)), kit.m("flowers"), rng, 0.3, 0.32, cards=2)
    kit.meta = {"radius": 1.1, "footprint": 0.55, "height": round(H + 0.7, 3), "lanterns": [vk.to_godot(glow)],
                "lamps": [vk.to_godot(off + Vector((-0.15, 0.02, top_z + 0.1))), vk.to_godot(Vector((0, 0, H + 0.24)))],
                "offering": vk.to_godot(off)}
    return kit


def totem_build():
    """The "build here" totem: a carved post (chevrons) wound with woven ribbons, an ember inlay, leaf
    blades on top, a gourd lantern; a ring of marking stakes with ribbon tags round its foot, a bundle of
    stakes tied to it and a coil of cord."""
    rng = random.Random(311)
    kit = vk.Kit("totem_build")
    g = kit.geo
    H = 2.5
    footing(g, kit, rng, 7, 0.36)
    vk.trim_post(g, kit, Vector((0, 0, -0.4)), Vector((0, 0, H)), 0.14, 2, rng, sides=9, plain_foot=0.6, knob=False)
    # woven ribbons: bands wound both ways (a maypole weave), tails hanging from the top
    for k, (tint, sgn) in enumerate([(PAL["ochre"], 1), (PAL["leaf"], -1), (PAL["cream"], 1)]):
        helix_band(g, kit, 0.9, 2.15, 0.152 + 0.004 * k, 1.6, 0.07, tint, phase=k * 2.1, sgn=sgn)
    for k in range(5):
        a = 2 * math.pi * k / 5 + 0.3
        top = Vector((math.cos(a) * 0.16, math.sin(a) * 0.16, H - 0.15))
        vk.ribbon(g, top, Vector((math.cos(a) * 0.25, math.sin(a) * 0.25, -1)), rng.uniform(0.8, 1.3), 0.08,
                  kit.m("ribbon"), rng, tint=RIBBON_TINTS[k % 6])
    ember_heart(g, kit, Vector((0, 0.145, 2.3)), Vector((0, 1, 0)), 0.1, rng, petals=6)
    vk.cylinder(g, Vector((0, 0, H - 0.03)), Vector((0, 0, H + 0.08)), 0.17, 0.16, 10, kit.m("carved"),
                col=C((0.95, 0.85, 0.7), 0.9), cap1=True)
    crown(g, kit, Vector((0, 0, H + 0.06)), n=5, reach=0.12, height=0.5, width=0.14)
    # a gourd lantern on a short arm
    arm0, arm1 = Vector((-0.1, 0, H - 0.35)), Vector((-0.55, 0.05, H - 0.22))
    pole(g, kit, arm0, arm1, 0.035, tint=(1.0, 0.92, 0.8))
    glow = vk.gourd_lantern(g, kit, arm1, length=0.25, rng=rng)
    # marking stakes round the foot, each with a ribbon tag
    for k, (a, p) in enumerate(ring_points(7, 0.85, 0.0, 0.2, rng, a0=0.4)):
        d = Vector((math.cos(a), math.sin(a), 0))
        h = rng.uniform(0.6, 0.95)
        base = p - Vector((0, 0, 0.25))
        tip = base + Vector((0, 0, h + 0.25)) + d * rng.uniform(0.0, 0.08)
        vk.cylinder(g, base, tip, 0.03, 0.022, 5, kit.m("wood"), col=C((0.95, 0.86, 0.72), 0.85), cap1=True,
                    cap_mat=kit.m("logend"))
        vk.ribbon(g, tip - Vector((0, 0, 0.08)), Vector((d.x * 0.2, d.y * 0.2, -1)), rng.uniform(0.25, 0.4), 0.06,
                  kit.m("ribbon"), rng, tint=RIBBON_TINTS[(k + 2) % 6])
    # a bundle of stakes tied to the post, a coil of cord at its foot
    for k in range(4):
        a = -0.9 + k * 0.18
        foot = Vector((math.cos(a) * 0.32, math.sin(a) * 0.32, -0.05))
        top = Vector((math.cos(a) * 0.17, math.sin(a) * 0.17, 1.35 + rng.uniform(-0.1, 0.1)))
        pole(g, kit, foot, top, 0.025, tint=(0.95, 0.86, 0.72))
    lash(g, kit, Vector((0.12, -0.13, 1.0)), Vector((0, 0, 1)), r=0.17)
    for k in range(3):
        c = Vector((0.45, 0.42, 0.03 + k * 0.025))
        ring_tube(g, kit, c, Vector((0, 0, 1)), 0.16 - k * 0.012, 0.018, kit.m("rope"), tint=(0.85, 0.75, 0.55))
    kit.meta = {"radius": 1.15, "footprint": 0.5, "height": round(H + 0.6, 3), "lanterns": [vk.to_godot(glow)],
                "lamps": [vk.to_godot(Vector((0, 0.15, 2.3)))]}
    return kit


# ---------------------------------------------------------------- the building site

def site_poles():
    """A stack of fresh poles on two sleeper logs, a few leaning against it, tied with cord."""
    rng = random.Random(321)
    kit = vk.Kit("site_poles")
    g = kit.geo
    L = 3.4
    for y in (-1.0, 1.0):
        vk.log_piece(g, Vector((-0.65, y, 0.06)), Vector((0.65, y, 0.06)), 0.09, kit, rng, tint=(0.9, 0.82, 0.74),
                     end_tint=(1.0, 0.86, 0.66))
    z = 0.15 + 0.055
    for row, n in enumerate((6, 5, 3)):
        for k in range(n):
            x = (k - (n - 1) / 2) * 0.115 + rng.uniform(-0.01, 0.01)
            r = rng.uniform(0.045, 0.058)
            y0 = -L / 2 + rng.uniform(-0.12, 0.12)
            pole(g, kit, Vector((x, y0, z)), Vector((x + rng.uniform(-0.04, 0.04), y0 + L, z + rng.uniform(-0.02, 0.02))), r,
                 tint=(rng.uniform(0.88, 1.0), rng.uniform(0.8, 0.9), rng.uniform(0.68, 0.78)))
        z += 0.098
    for y in (-0.7, 0.7):
        lash(g, kit, Vector((0, y, 0.3)), Vector((0, 1, 0)), r=0.2)
    for k in range(2):
        foot = Vector((0.7 + k * 0.2, -1.2 + k * 0.5, 0.0))
        pole(g, kit, foot, foot + Vector((-0.45, 0.6, 2.0)), 0.045)
    kit.meta = {"radius": 1.9, "footprint": 1.0, "work": [vk.to_godot(Vector((0.8, 0, 0)))]}
    return kit


def site_thatch():
    """Bundles of straw for the roof roll and the thatch, and a stack of turf sods for the living roof."""
    rng = random.Random(331)
    kit = vk.Kit("site_thatch")
    g = kit.geo
    for row, n in enumerate((4, 3)):
        for k in range(n):
            x = (k - (n - 1) / 2) * 0.3
            z = 0.14 + row * 0.24
            p0 = Vector((x, -0.6 + rng.uniform(-0.08, 0.08), z))
            vk.straw_roll(g, kit, p0, p0 + Vector((rng.uniform(-0.05, 0.05), 1.2, 0)), 0.15, rng)
            for f in (0.3, 0.7):
                ring_tube(g, kit, p0.lerp(p0 + Vector((0, 1.2, 0)), f), Vector((0, 1, 0)), 0.15, 0.015, kit.m("rope"),
                          tint=(0.8, 0.7, 0.5), n=10)
    # turf sods: squares of living roof, grass and a flower or two on top
    for k in range(5):
        c = Vector((0.95 + (k % 2) * 0.05, -0.3 + (k // 2) * 0.05, 0.06 + (k // 2) * 0.11)) if k < 4 else Vector((0.9, 0.42, 0.06))
        rot = Matrix.Rotation(rng.uniform(-0.2, 0.2), 3, "Z")
        vk.box(g, c, (0.5, 0.42, 0.1), kit.m("roof"), col=C((0.8, 0.9, 0.62), 0.9), rot=rot)
        for t in range(3):
            q = c + rot @ Vector((rng.uniform(-0.2, 0.2), rng.uniform(-0.16, 0.16), 0.05))
            vk.tuft(g, q, Vector((0, 0, 1)), kit.m("roof_grass" if t else "flowers"), rng, 0.2, 0.3, cards=2)
    kit.meta = {"radius": 1.3, "footprint": 0.9}
    return kit


def site_fire():
    """The builders' small cooking fire: a ring of stones, embers, a few logs, a pot on a tripod."""
    rng = random.Random(341)
    kit = vk.Kit("site_fire")
    g = kit.geo
    for a, p in ring_points(9, 0.44, 0.0, 0.1, rng):
        s = rng.uniform(0.11, 0.16)
        vk.stone(g, p, (s * 1.25, s, s * 0.85), rng, kit.m("stone"), subdiv=1, lump=0.2, sink=s * 0.2,
                 tint=(0.85, 0.8, 0.75), half=True)
    vk.lathe(g, [(0.0, 0.07), (0.2, 0.06), (0.36, 0.03), (0.4, -0.04)], 12, kit.m("ember"),
             lambda i, t, a: C((1, 1, 1), 1.0), rfn=lambda i, a, p: 0.02 * vk.n3(p, 5.0, 2.0) if i < 3 else 0.0)
    for k in range(5):
        a = 2 * math.pi * k / 5 + rng.uniform(-0.2, 0.2)
        foot = Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, 0.04))
        top = Vector((math.cos(a + 0.5) * 0.05, math.sin(a + 0.5) * 0.05, 0.38))
        mid = foot.lerp(top, 0.5)
        vk.cylinder(g, foot, mid, 0.04, 0.038, 5, kit.m("ember"), cap0=True, cap1=False)
        vk.cylinder(g, mid, top, 0.038, 0.03, 5, kit.m("wood"), col=lambda f, an: C((0.45, 0.38, 0.33), lerp(0.6, 1.0, f)),
                    cap1=True, cap_mat=kit.m("ember"))
    apex = Vector((0, 0, 1.15))
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.5
        pole(g, kit, Vector((math.cos(a) * 0.62, math.sin(a) * 0.62, -0.1)), apex + Vector((math.cos(a), math.sin(a), 0)) * 0.03,
             0.025, tint=(0.8, 0.72, 0.62))
    lash(g, kit, apex - Vector((0, 0, 0.05)), Vector((0, 0, 1)), r=0.045)
    vk.rope(g, apex - Vector((0, 0, 0.05)), Vector((0, 0, 0.72)), 0.008, kit.m("rope"), segs=2)
    vk.lathe(g, [(0.0, 0.0), (0.12, 0.01), (0.17, 0.08), (0.16, 0.17), (0.12, 0.21), (0.13, 0.23), (0.1, 0.2)], 10,
             kit.m("clay"), lambda i, t, a: C((0.6, 0.45, 0.38), lerp(0.5, 0.9, t)), center=Vector((0, 0, 0.5)))
    vk.log_piece(g, Vector((0.55, 0.35, 0.07)), Vector((0.9, 0.0, 0.07)), 0.07, kit, rng, tint=(0.95, 0.88, 0.8))
    kit.meta = {"radius": 0.8, "footprint": 0.6, "light": vk.to_godot(Vector((0, 0, 0.35))),
                "flame": vk.to_godot(Vector((0, 0, 0.1)))}
    return kit


def site_scaffold():
    """A lashed pole scaffold for the walls and the roof: two trestles, ledger poles, a plank platform."""
    rng = random.Random(351)
    kit = vk.Kit("site_scaffold")
    g = kit.geo
    W = 2.2
    plat_z = 1.3
    for x in (-W / 2, W / 2):
        feet = [Vector((x, -0.45, -0.2)), Vector((x, 0.45, -0.2))]
        top = Vector((x, 0.0, 2.25))
        for f in feet:
            pole(g, kit, f, top + (f - Vector((x, 0, -0.2))) * 0.05, 0.045)
        pole(g, kit, Vector((x - 0.05, -0.36, plat_z - 0.08)), Vector((x - 0.05, 0.36, plat_z - 0.08)), 0.035)
        lash(g, kit, top - Vector((0, 0, 0.05)), Vector((1, 0, 0)), r=0.06)
    for y in (-0.22, 0.22):
        pole(g, kit, Vector((-W / 2 - 0.3, y, plat_z - 0.02)), Vector((W / 2 + 0.3, y, plat_z - 0.02)), 0.04)
    for k in range(3):
        vk.plank(g, kit, Vector((-0.6 + k * 0.6 + rng.uniform(-0.05, 0.05), 0, plat_z + 0.05)), (0.56, 0.62, 0.05),
                 rot=rng.uniform(-0.04, 0.04))
    # a long brace and a bundle of withies on the platform
    pole(g, kit, Vector((-W / 2, 0.45, -0.1)), Vector((W / 2, 0.38, plat_z - 0.1)), 0.03)
    for k in range(4):
        y = -0.12 + k * 0.07
        pole(g, kit, Vector((-0.8, y, plat_z + 0.1)), Vector((0.7, y + 0.03, plat_z + 0.1)), 0.012, tint=(0.8, 0.85, 0.6))
    kit.meta = {"radius": 1.5, "footprint": 1.2, "height": 2.3}
    return kit


def site_stake():
    """A plot peg with a ribbon tag (fields and plots are laid out with them)."""
    rng = random.Random(361)
    kit = vk.Kit("site_stake")
    g = kit.geo
    vk.cylinder(g, Vector((0, 0, -0.25)), Vector((0, 0, 0.55)), 0.03, 0.022, 5, kit.m("wood"),
                col=C((0.95, 0.86, 0.72), 0.85), cap1=True, cap_mat=kit.m("logend"))
    vk.ribbon(g, Vector((0, 0.02, 0.48)), Vector((0.1, 0.1, -1)), 0.32, 0.06, kit.m("ribbon"), rng, tint=PAL["ochre"])
    kit.meta = {"radius": 0.12, "height": 0.55}
    return kit


def field_tools():
    """Laying out a field: a hoe and a digging stick, a basket of seed and a sack."""
    rng = random.Random(371)
    kit = vk.Kit("field_tools")
    g = kit.geo
    vk.basket(g, kit, Vector((0, 0, 0)), rng, radius=0.24, height=0.26, filled=("clay", (1.1, 0.95, 0.55)))
    vk.sack(g, kit, Vector((0.42, 0.12, 0)), rng, height=0.48, radius=0.2)
    # the hoe: a bent handle, a stone blade lashed on, lying across the furrows
    h0, h1 = Vector((-0.2, 0.35, 0.04)), Vector((0.9, 0.62, 0.04))
    pole(g, kit, h0, h1, 0.022, tint=(1.0, 0.86, 0.66))
    vk.box(g, h1 + Vector((0.05, 0.08, 0.02)), (0.08, 0.2, 0.03), kit.m("stone"), col=C((0.6, 0.58, 0.55), 0.9),
           rot=Matrix.Rotation(0.3, 3, "Z"))
    lash(g, kit, h1, h1 - h0, r=0.03)
    # the digging stick, leaning on the basket
    pole(g, kit, Vector((-0.65, -0.3, 0.0)), Vector((-0.15, -0.05, 0.42)), 0.025, tint=(0.9, 0.78, 0.62))
    kit.meta = {"radius": 0.8, "footprint": 0.6}
    return kit


def crop(asset_id, cell, height, width, cards=3, seed=0):
    """Crossed cards from the crop atlas (as props.py's crops)."""
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    g = kit.geo
    u0 = (cell % 2) * 0.5
    v0 = 0.5 if cell < 2 else 0.0
    a0 = rng.uniform(0, math.pi)
    for c in range(cards):
        a = a0 + c * math.pi / cards + rng.uniform(-0.2, 0.2)
        side = Vector((math.cos(a), math.sin(a), 0))
        h = height * rng.uniform(0.85, 1.1)
        w = width * rng.uniform(0.85, 1.1)
        phase = rng.random()
        rows = []
        for s in range(3):
            f = s / 2
            row = []
            for e in (-1, 1):
                p = side * (e * w * 0.5) + Vector((0, 0, h * f - 0.03))
                n = (Vector((0, 0, 1)) * 0.75 + side.cross(Vector((0, 0, 1))) * 0.25).normalized()
                uv = (u0 + (e * 0.5 + 0.5) * 0.5, v0 + 0.02 + f * 0.46)
                row.append(g.vert(p, n, uv, (0.4 * f ** 1.5, phase, lerp(0.55, 1.0, f), f)))
            rows.append(row)
        for s in range(2):
            g.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), kit.m("crop"))
    kit.meta = {"radius": width * 0.5, "height": height}
    return kit


def crop_sprout():
    """Seedlings in a freshly sown row (the bean cell, small)."""
    return crop("crop_sprout", 1, 0.24, 0.26, cards=2, seed=7)


# ---------------------------------------------------------------- a hamlet's hearth

def hearth_small():
    """A hamlet's fire: a ring of stones round an ember bed and a low log teepee, spare logs beside it."""
    rng = random.Random(381)
    kit = vk.Kit("hearth_small")
    g = kit.geo
    for a, p in ring_points(11, 0.78, 0.0, 0.08, rng):
        s = rng.uniform(0.16, 0.24)
        vk.stone(g, p, (s * 1.25, s, s * 0.85), rng, kit.m("stone"), subdiv=1, lump=0.2, sink=s * 0.2,
                 tint=(0.9, 0.86, 0.8), half=True, rot=Matrix.Rotation(a + rng.uniform(-0.3, 0.3), 3, "Z"))
    vk.lathe(g, [(0.0, 0.08), (0.3, 0.07), (0.55, 0.04), (0.68, 0.0), (0.72, -0.05)], 14, kit.m("ember"),
             lambda i, t, a: C((1, 1, 1), 1.0), rfn=lambda i, a, p: 0.03 * vk.n3(p, 4.0, 3.0) if i < 4 else 0.0)
    for k in range(6):
        a = 2 * math.pi * k / 6 + rng.uniform(-0.15, 0.15)
        foot = Vector((math.cos(a) * 0.46, math.sin(a) * 0.46, 0.05))
        top = Vector((math.cos(a + 0.4) * 0.06, math.sin(a + 0.4) * 0.06, 0.66 + rng.uniform(-0.08, 0.08)))
        mid = foot.lerp(top, 0.45)
        r = rng.uniform(0.05, 0.07)
        vk.cylinder(g, foot, mid, r, r * 0.95, 6, kit.m("ember"), cap0=True, cap1=False)
        vk.cylinder(g, mid, top, r * 0.95, r * 0.75, 6, kit.m("wood"),
                    col=lambda f, an: C((0.45, 0.38, 0.33), lerp(0.6, 1.0, f)), cap1=True, cap_mat=kit.m("ember"))
    for k in range(2):
        a = 2.0 + k * 0.4
        p0 = Vector((math.cos(a) * 1.15, math.sin(a) * 1.15, 0.07))
        d = Vector((-math.sin(a), math.cos(a), 0)) * 0.38
        vk.log_piece(g, p0 - d, p0 + d, 0.07, kit, rng, tint=(0.95, 0.88, 0.8), end_tint=(0.95, 0.85, 0.7))
    kit.meta = {"radius": 1.3, "light": vk.to_godot(Vector((0, 0, 0.6))), "flame": vk.to_godot(Vector((0, 0, 0.1)))}
    return kit


BUILDERS = {
    "totem_prayer": totem_prayer, "totem_build": totem_build, "site_poles": site_poles, "site_thatch": site_thatch,
    "site_fire": site_fire, "site_scaffold": site_scaffold, "site_stake": site_stake, "field_tools": field_tools,
    "crop_sprout": crop_sprout, "hearth_small": hearth_small,
}

# premium buildings: these now come from kit_work.py (the functions above are the old models)
import kit_work  # noqa: E402
BUILDERS["site_poles"] = kit_work.site_poles
BUILDERS["site_thatch"] = kit_work.site_thatch
BUILDERS["site_scaffold"] = kit_work.site_scaffold
BUILDERS["site_fire"] = kit_work.site_fire
BUILDERS["site_stake"] = kit_work.site_stake

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    # premium props: these now come from pa_pottery.py, pa_carved.py, pa_totem.py, pa_wood.py and pa_gate_totems.py; a full rebuild must not overwrite them (name one explicitly to get the old model)
    ids = argv or [k for k in BUILDERS if k not in {"totem_prayer", "totem_build"}]
    vk.vc.reset()
    meta = {}
    for i in ids:
        kit = BUILDERS[i]()
        meta[i] = kit.export()
    vk.write_meta(meta)
