"""Roots and vines on the fallen god's head. Walked over the head's own distance field, so they hug the sculpt:
long roots climb from the crag over the jaw, the ear and the hair (never over the eyes, nose or mouth), with branches.

blender -b --python art/blender/sites/site_roots.py

  site_head_roots.glb   bark tubes. Vertex colour R = how far along its root (0..1), G = phase. Dead and pale while the
                        god sleeps; alive and dark once it wakes (shaders/sites/site_root.gdshader).
  site_head_vines.glb   leaf ribbons lying on the same paths (site_vines.png, a column per ribbon): grow in on waking
                        (shaders/sites/site_growth.gdshader, mode 2). Vertex colour R = along.
  site_head_growth.json anchors for flower clumps on the head, along the roots (position, normal; Godot coordinates).
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
import site_head as sh  # noqa: E402


def sdf(p):
    return sh.head_sdf_site(np.asarray(p, np.float32))


def grad(p, e=0.08):
    p = np.asarray(p, np.float32)
    g = np.zeros_like(p)
    for k in range(3):
        o = np.zeros(3, np.float32)
        o[k] = e
        g[:, k] = sdf(p + o) - sdf(p - o)
    return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-6)


def repel(q):
    """Keeps paths off the features of the face (local units: x, f, z), pushing them sideways."""
    out = np.zeros_like(q)
    front = (q[:, 1] > 0.3) & (q[:, 2] > -0.92) & (q[:, 2] < 0.48)
    near = np.clip((0.56 - np.abs(q[:, 0])) / 0.2, 0.0, 1.0) * front
    out[:, 0] = np.sign(q[:, 0] + 1e-4) * near * 2.0
    return out


def walk(starts, heads, lengths, step=0.42, rng=None, meander=0.5):
    """March many paths at once over the surface. Returns a list of arrays of points (site frame)."""
    n = len(starts)
    p = np.array(starts, np.float32)
    d = np.array(heads, np.float32)
    steps = int(max(lengths) / step)
    paths = [[] for _ in range(n)]
    normals = [[] for _ in range(n)]
    phase = rng.uniform(0, 6.28, n)
    bias = rng.uniform(0.15, 0.45, n)
    for i in range(steps):
        # snap to the surface, a hand above it
        for _ in range(2):
            nrm = grad(p)
            p = p - nrm * (sdf(p) - 0.06)[:, None]
        nrm = grad(p)
        # sideways meander, a pull upward, off the face
        side = np.cross(nrm, d)
        side /= np.maximum(np.linalg.norm(side, axis=1, keepdims=True), 1e-6)
        wander = np.sin(i * 0.09 + phase) * meander + np.sin(i * 0.23 + phase * 2.0) * meander * 0.4
        up = np.array([0.0, 0.0, 1.0], np.float32)
        d = d + side * wander[:, None] * 0.5 + up * bias[:, None] * 0.3
        q = sh.to_local(p)
        rp = repel(q)
        if rp.any():
            d = d + (rp @ sh.R.T) * 0.9
        d = d - nrm * (d * nrm).sum(1, keepdims=True)
        d /= np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-6)
        for k in range(n):
            if i * step <= lengths[k]:
                paths[k].append(p[k].copy())
                normals[k].append(nrm[k].copy())
        p = p + d * step
    return [np.array(a) for a in paths], [np.array(a) for a in normals]


def add_tube(geo, path, nrm, r0, r1, phase):
    verts, faces, uvs, cols = geo
    sides = 5
    m = len(path)
    base = len(verts)
    length = 0.0
    for i in range(m):
        t = i / max(m - 1, 1)
        tang = path[min(i + 1, m - 1)] - path[max(i - 1, 0)]
        tang /= max(np.linalg.norm(tang), 1e-6)
        a = np.cross(tang, nrm[i])
        a /= max(np.linalg.norm(a), 1e-6)
        b = np.cross(a, tang)
        r = r0 + (r1 - r0) * t
        # a knobbly, half-sunken root: flatter toward the stone
        r *= 1.0 + 0.14 * math.sin(i * 0.9 + phase * 8.0)
        if i > 0:
            length += float(np.linalg.norm(path[i] - path[i - 1]))
        for s in range(sides):
            ang = s / sides * math.tau
            v = path[i] + a * math.cos(ang) * r + b * math.sin(ang) * r * 0.72 + nrm[i] * r * 0.25
            verts.append(sh.site_to_blender(v))
            uvs.append((s / sides * 1.5, length * 0.4))
            cols.append((t, phase, 0.0, 1.0))
    for i in range(m - 1):
        for s in range(sides):
            a0 = base + i * sides + s
            a1 = base + i * sides + (s + 1) % sides
            b0 = a0 + sides
            b1 = a1 + sides
            faces.append((a0, b0, b1, a1))


def add_ribbon(geo, path, nrm, width, column, phase):
    verts, faces, uvs, cols = geo
    m = len(path)
    base = len(verts)
    length = 0.0
    u0 = column / 4.0
    du = 0.25
    for i in range(m):
        t = i / max(m - 1, 1)
        tang = path[min(i + 1, m - 1)] - path[max(i - 1, 0)]
        tang /= max(np.linalg.norm(tang), 1e-6)
        a = np.cross(tang, nrm[i])
        a /= max(np.linalg.norm(a), 1e-6)
        if i > 0:
            length += float(np.linalg.norm(path[i] - path[i - 1]))
        for sgn in (-1, 1):
            v = path[i] + a * sgn * width * 0.5 + nrm[i] * (0.12 + 0.1 * abs(math.sin(i * 0.6 + phase * 9.0)))
            verts.append(sh.site_to_blender(v))
            # one vine image runs over 8 m of ribbon, and mirrors at each repeat so it never shows a seam
            vv = (length / 8.0) % 2.0
            vv = vv if vv < 1.0 else 2.0 - vv
            uvs.append((u0 + du * (sgn + 1) * 0.5, vv))
            cols.append((t, phase, 0.0, 1.0))
    for i in range(m - 1):
        a = base + i * 2
        faces.append((a, a + 2, a + 3, a + 1))


def write_mesh(geo, asset_id, mat_name):
    verts, faces, uvs, cols = geo
    me = bpy.data.meshes.new("mesh")
    me.from_pydata([tuple(float(c) for c in v) for v in verts], [], faces)
    uvl = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            uvl.data[li].uv = uvs[me.loops[li].vertex_index]
    ca = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    ca.data.foreach_set("color", np.array(cols, np.float32).ravel())
    me.color_attributes.active_color = ca
    me.materials.append(bpy.data.materials.new(mat_name))
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    ob = bpy.data.objects.new("mesh", me)
    bpy.context.scene.collection.objects.link(ob)
    sc.export_glb(ob, asset_id)
    bpy.data.objects.remove(ob)


def main():
    sc.reset()
    sh.seat()
    rng = np.random.RandomState(21)
    # starts: around the back of the jaw, the neck and the sides of the head, where it meets the crag
    starts, heads, lengths = [], [], []
    for k in range(16):
        side = -1.0 if k % 2 else 1.0
        phi = rng.uniform(0.0, 1.0)
        q = np.array([side * rng.uniform(0.5, 0.82), rng.uniform(-0.75, 0.25), rng.uniform(-1.1, -0.4)], np.float32)
        p = sh.to_site(q[None, :])[0]
        p[2] = max(p[2], rng.uniform(-1.0, 3.0))
        starts.append(p)
        heads.append(np.array([side * rng.uniform(-0.2, 0.3), rng.uniform(-0.4, 0.1), 1.0], np.float32))
        lengths.append(float(rng.uniform(12.0, 25.0)))
    paths, nrms = walk(starts, heads, lengths, rng=rng, meander=0.13)
    # branches off the long roots
    bs, bh, bl = [], [], []
    owners = []
    for ri, path in enumerate(paths):
        for b in range(int(rng.randint(2, 5))):
            i = int(rng.uniform(0.15, 0.85) * len(path))
            tang = path[min(i + 1, len(path) - 1)] - path[i]
            side = np.cross(tang, nrms[ri][i])
            side /= max(np.linalg.norm(side), 1e-6)
            sgn = 1.0 if rng.uniform() < 0.5 else -1.0
            bs.append(path[i])
            bh.append(tang / max(np.linalg.norm(tang), 1e-6) * 0.5 + side * sgn)
            bl.append(float(rng.uniform(3.5, 9.0)))
            owners.append(i / len(path))
    bpaths, bnrms = walk(bs, bh, bl, rng=rng, meander=0.18)
    roots = ([], [], [], [])
    vines = ([], [], [], [])
    anchors = []
    for path, nrm in zip(paths, nrms):
        if len(path) < 4:
            continue
        phase = float(rng.uniform())
        add_tube(roots, path, nrm, float(rng.uniform(0.22, 0.36)), 0.05, phase)
        add_ribbon(vines, path, nrm, float(rng.uniform(0.9, 1.5)), int(rng.randint(0, 4)), phase)
    for path, nrm in zip(bpaths, bnrms):
        if len(path) < 3:
            continue
        phase = float(rng.uniform())
        add_tube(roots, path, nrm, float(rng.uniform(0.08, 0.14)), 0.025, phase)
        if rng.uniform() < 0.6:
            add_ribbon(vines, path, nrm, float(rng.uniform(0.6, 1.0)), int(rng.randint(0, 4)), phase)
        i = int(rng.uniform(0.4, 1.0) * (len(path) - 1))
        anchors.append({"pos": sc.to_godot(sh.site_to_blender(path[i])), "normal": sc.to_godot(sh.site_to_blender(nrm[i])),
                        "along": round(i / max(len(path) - 1, 1), 3)})
    for path, nrm in zip(paths, nrms):
        for i in range(2, len(path), 7):
            anchors.append({"pos": sc.to_godot(sh.site_to_blender(path[i])), "normal": sc.to_godot(sh.site_to_blender(nrm[i])),
                            "along": round(i / max(len(path) - 1, 1), 3)})
    write_mesh(roots, "site_head_roots", "site_root")
    write_mesh(vines, "site_head_vines", "site_vines")
    with open(os.path.join(sc.MODELS, "site_head_growth.json"), "w") as fh:
        json.dump({"anchors": anchors}, fh)
    print(f"roots: {len(roots[2])} verts, vines {len(vines[2])} verts, {len(anchors)} anchors")


if __name__ == "__main__":
    main()
