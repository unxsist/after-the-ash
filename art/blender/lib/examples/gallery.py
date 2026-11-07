"""What each builder of lib/shapes.py and lib/sdf.py looks like: one Workbench and one Cycles view per builder, composed into one sheet. Run it after changing a builder, and look.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python art\\blender\\lib\\examples\\gallery.py -- [--out=docs/art/lib_gallery.jpg]

Each builder is called as a generator would call it, with the kit's slot names (the rig previews those with the game's textures). Every entry prints its triangle count and report verdict.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import lib  # noqa: E402
from lib import bake, img, rig, sdf, shapes, uv  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "docs/art/lib_gallery.jpg"))
CELL = 420


def lathe():
    return shapes.lathe([(0, 0), (.14, 0), (.2, .06), (.23, .2), (.17, .36), (.13, .42), (.16, .47), (.13, .47), (.11, .4), (0, .34)], 32, name="lathe", mat="clay", seed=3, wobble=.03, wobble_freq=1.4, lean=2, lean_dir=30, rim=.01, rim_band=.05, subdiv=2)


def sweep():
    path = [(-.6, 0, .02), (-.3, .2, .03), (0, .1, .04), (.3, -.2, .02), (.6, -.1, .03)]
    return shapes.sweep(shapes.circle_section(.06, 10, .08, 2), path, scale=lambda t: 1.0 - .5 * t, twist=lambda t: t, name="sweep", mat="wood", path_subdiv=4)


def bridge():
    rng = np.random.RandomState(5)
    loops = []
    for i, (z, r) in enumerate(((0, .22), (.4, .2), (.8, .16), (1.1, .1))):
        a = np.linspace(0, 2 * math.pi, 7, endpoint=False) + i * .1
        loops.append([(r * (1 + rng.uniform(-.12, .12)) * math.cos(t), r * .7 * (1 + rng.uniform(-.12, .12)) * math.sin(t), z) for t in a])
    return shapes.bridge_loops(loops, "bridge", "stone", cap_start=True, cap_end=True)


def planar():
    b = shapes.chamfered_box((1.0, .7, .6), .02, name="planar", mat="stone")
    v = shapes.verts_of(b)
    v[:, 2] += .3
    shapes.set_verts(b, v)
    shapes.planar_slice(b, shapes.random_planes((.55, .4, .35), 5, seed=3, center=(0, 0, .3), up_bias=1.0))
    b.data.shade_flat()
    uv.box_metres(b)  # (the cut faces have no UVs of their own)
    return b


def hull():
    return shapes.hull_rock((1.3, 1.0, .85), 26, 7, seed=4, name="hull", mat="stone")


def hull_bevel():
    r = shapes.hull_rock((1.3, 1.0, .85), 26, 7, seed=4, name="hull_bev", mat="stone")
    shapes.bevel_stack(r, frac=.05, segments=2, angle=25)
    return r


def chipped():
    b = shapes.chamfered_box((.9, .5, .5), .02, name="chipped", mat="stone")
    v = shapes.verts_of(b)
    v[:, 2] += .25
    shapes.set_verts(b, v)
    shapes.chip_edges(b, 5, .05, seed=3, min_angle=20, where=lambda p: p.z > .35)
    shapes.smooth_shade(b, 25)
    return b


def post():
    b = shapes.bridge_loops([[(x, y, z) for x, y in ((-.09, -.09), (.09, -.09), (.09, .09), (-.09, .09))] for z in np.linspace(0, 1.8, 7)], "post", "wood", cap_start=True, cap_end=True)
    shapes.taper(b, .25)
    shapes.bend(b, 6, "Z", "X")
    shapes.lattice_jitter(b, .025, seed=2)
    shapes.bevel_stack(b, frac=.08, segments=2, angle=30)
    return b


def displaced():
    b = shapes.hull_rock((1.2, 1.0, 1.0), 40, 5, seed=8, name="displaced", mat="stone")
    shapes.subdivide(b, 3)
    shapes.displace(b, [{"freq": 2.5, "amp": .025}, {"kind": "voronoi", "freq": 5.0, "amp": .012}, {"kind": "cracks", "freq": 3.0, "amp": .012}, {"freq": 16, "amp": .004}], seed=3)
    shapes.smooth_shade(b, 180)
    return b


def array():
    def unit(i, rng):
        o = shapes.chamfered_box((.22 * rng.uniform(.8, 1.2), .12, .3 * rng.uniform(.8, 1.2)), .015, .006, i, name=f"u{i}")
        o.location.z = .15
        shapes.apply_transform(o)
        return o
    pts = [(math.cos(a) * .9, math.sin(a) * .9, 0) for a in np.linspace(.2, 3.4, 9)]
    return shapes.array_along_curve(unit, pts, count=11, jitter_rot=4, jitter_scale=.08, seed=2, name="array", mat="stone")


def wall():
    return shapes.stacked_stones(2.6, 1.1, .45, 4, seed=3, name="wall", mat="stone")


def planks():
    r = shapes.plank_row(1.8, .2, .05, 6, seed=2, sag=.01, name="planks", mat="wood")
    r.location.z = .08
    return r


def thatch():
    return shapes.thatch_courses(2.6, 2.0, 5, 72, thick=.12, overhang=.1, shag=.09, seed=3, name="thatch", mat="thatch", apex_offset=(.1, .05))


def lashing():
    p = shapes.bridge_loops([[(.08 * math.cos(a), .08 * math.sin(a), z) for a in np.linspace(0, 2 * math.pi, 10, endpoint=False)] for z in (0, 1.2)], "pole", "wood", cap_start=True, cap_end=True)
    l = shapes.rope_lashing((0, 0, .75), (0, 0, 1), .08, 6, .012, seed=1, name="lashing", mat="rope")
    return shapes.join([p, l], "lashed")


def sdf_stone():
    def f(P):
        d = sdf.box(P, (0, 0, .95), (.42, .3, 1.0), .05)
        d = sdf.planes_cut(d, P, [((.1, 0, 1.9), (.5, .1, 1)), ((.35, .2, 1.2), (1, .7, .2)), ((-.38, -.2, 1.5), (-1, -.5, .3))])
        nz = sdf.Noise(4)
        return d + .012 * nz.fbm(P * 4.0, 3) - .005 * nz.ridged(P * 9.0, 2)
    high = sdf.mesh(f, (-.7, -.6, -.05), (.7, .6, 2.1), .012, name="sdf_stone", mat="stone")
    return high


def breakup():
    def f(P):
        nz = sdf.Noise(6)
        return sdf.ellipsoid(P, (0, 0, .4), (.65, .5, .45)) + .08 * nz.fbm(P * 2.5, 2)
    o = sdf.mesh(f, (-.9, -.8, -.2), (.9, .8, 1.0), .015, name="breakup", mat="stone")
    sdf.planar_breakup(o, collapse=.012, planar=22, seed=2)
    o.data.shade_flat()
    return o


ENTRIES = [("lathe", lathe), ("sweep", sweep), ("bridge_loops", bridge), ("planar_slice", planar), ("hull_rock", hull), ("hull_rock + bevel_stack", hull_bevel), ("chip_edges", chipped), ("taper bend lattice bevel", post),
           ("displace on a hull", displaced), ("array_along_curve", array), ("stacked_stones", wall), ("plank_row", planks), ("thatch_courses", thatch), ("rope_lashing", lashing), ("sdf + planes_cut", sdf_stone), ("sdf + planar_breakup", breakup)]


def main():
    cols = 4
    rows = math.ceil(len(ENTRIES) / cols)
    pad = 6
    sheet = np.full((rows * (CELL + 30) + pad, cols * (CELL * 2 + pad) + pad, 3), 0.2, np.float32)
    tmp = os.path.join(lib.BUILD, "lib_gallery")
    os.makedirs(tmp, exist_ok=True)
    for i, (name, fn) in enumerate(ENTRIES):
        lib.reset()
        ob = fn()
        if not isinstance(ob, (list, tuple)):
            ob = [ob]
        shapes.snap_to_ground(ob, sink=.01)
        tris = sum(shapes.tri_count(o) for o in ob)
        print(f"{name}: {tris} tris")
        p = os.path.join(tmp, f"{i}.png")
        rig.render_view(ob, p, az=35, el=28, res=CELL, samples=24)
        look = img.load(p)[..., :3]
        n = rig._Rig(ob, tmp, 8)
        try:
            n.aim(35, 28)
            n.proxy.hide_render = True
            clay = img.over(n.workbench(CELL, "clay"), (0.32, 0.32, 0.34))
        finally:
            n.cleanup()
        x = pad + (i % cols) * (CELL * 2 + pad)
        y = pad + (i // cols) * (CELL + 30)
        img.text(sheet, x + 2, y + 4, f"{name}: {tris} TRIS", (1, 0.9, 0.7), 2, shadow=False)
        img.paste(sheet, clay, x, y + 24)
        img.paste(sheet, look, x + CELL, y + 24)
    img.save_jpg(OUT, sheet, 85)
    print("wrote", OUT)


main()
