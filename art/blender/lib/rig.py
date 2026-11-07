"""The render rig: one call renders a critique sheet for an asset. The sheet is what you judge; the JSON is what you measure.

    from lib import rig
    numbers = rig.critique_sheet(objects, "docs/progress/2026-11-07-premium/foo_sheet.png", concept="art/inbox/foo/foo_turnaround.png",
                                 builder=lambda seed: build_foo(seed), report=report_dict)

Panels (every view has a 1.7 m human proxy beside the asset, except the passes that measure the asset alone: value and concept overlays):
  clay (Workbench matcap with cavity) from two sides; black silhouette front, side and from the game camera; an eye-level perspective;
  six oblique views in RGB and in normals (GPTEval3D: RGB plus normals is the best input for judging geometry);
  the asset at TRUE IN-GAME PIXEL SIZE: 1544/d px per metre at 1440p with the game's 50 degree vertical FOV, for d = 20, 50, 100 m,
  pitched 45 degrees, upscaled nearest-neighbour, with the 1:1 render inset (the thumbnail test);
  the value pass: grey, posterized to 4 levels, histogram (the squint test);
  overlays on the concept with the silhouette IoU after alignment and where the outline is too wide or too narrow;
  a 9-16 seed variant grid; a moving-sun strip (baked light shows up here); a UV checker;
  the geometry report's verdicts, and the numbers.

Blender's Workbench is for clay and silhouettes, Cycles on the RX card (HIP) for the look passes: on the build PC a Cycles frame takes about a
second. fast=True skips the look passes (seconds, for shape iteration).
The look is an approximation: Godot's own lighting (asset_view.tscn) is the final judge.
"""
import json
import math
import os
import shutil
import tempfile
import time

import bpy
import numpy as np
from mathutils import Matrix, Vector

from . import compat, img, sdf, shapes

CELL = 384
PAD = 8
LABEL = 22
GAME_PX_PER_M_AT_1M = 1544.0  # 1440 / (2 tan 25 deg)
OBLIQUE = [30, 90, 150, 210, 270, 330]
BG = (0.2, 0.2, 0.21)

# Preview look per kit slot: (texture under game/assets/textures, uv scale, base colour multiplier, roughness). From game/src/tribe/village_kit.gd.
SLOT_LOOK = {
    "daub": ("village/village_daub_wall", 0.5, (1.12, 1.0, 0.8), 0.95), "wattle": ("village/village_wattle", 1.1, (1, 1, 1), 0.9),
    "wood": ("village/village_timber", 1.2, (0.92, 0.86, 0.8), 0.82), "carved": ("village/village_wood_carved", 2.4, (1.05, 0.98, 0.9), 0.8),
    "roof": ("village/village_living_roof", 0.62, (1.18, 1.08, 0.74), 0.95), "thatch": ("village/village_thatch", 1.0, (1.0, 0.98, 0.92), 0.95),
    "stone": ("vegetation/rock_surface", 1.4, (1.0, 0.97, 0.92), 0.85), "stonewall": ("village/village_stone_wall", 0.5, (1.4, 1.4, 1.4), 0.9),
    "carved_stone": ("village/village_carved_stone", 1.0, (1, 1, 1), 0.85), "rope": ("village/village_thatch", 3.0, (0.85, 0.75, 0.55), 0.9),
    "logend": ("village/village_thatch", 0.5, (1.0, 0.86, 0.66), 0.9), "clay": ("village/village_daub", 1.5, (0.8, 0.56, 0.44), 0.75),
    "earth": ("village/village_yard", 0.4, (0.82, 0.82, 0.82), 1.0), "totem": ("village/village_totem", 1.0, (1, 1, 1), 0.8),
    "pottery": ("village/village_pottery", 1.0, (1, 1, 1), 0.62), "reed": ("village/village_reed_mat", 1.0, (1, 1, 1), 0.9),
    "canopy": ("village/village_canopy", 0.66, (1, 1, 1), 0.95), "trim": ("village/village_carved_trim", 1.0, (1.08, 1.0, 0.92), 0.8),
    # premium buildings
    "hut_trim": ("village/village_hut_trim", 1.0, (1, 1, 1), 0.92), "turf": ("village/village_turf", 0.4, (1, 1, 1), 0.96), "daub_panels": ("village/village_daub_panels", 1.0, (1, 1, 1), 0.95),
    "fieldstone": ("vegetation/rock_surface", 1.1, (1.32, 1.2, 1.02), 0.88), "daub_painted": ("village/village_daub_painted", 1.0, (1, 1, 1), 0.95),
}
SLOT_COLOR = {"grass": (0.32, 0.5, 0.16), "leaves": (0.3, 0.5, 0.18), "bark": (0.3, 0.22, 0.16), "gourd": (0.85, 0.55, 0.25), "cloth": (0.85, 0.8, 0.66),
              "ember": (0.08, 0.05, 0.04), "interior": (0.12, 0.08, 0.05), "water": (0.1, 0.18, 0.2)}
# Foliage cards: alpha-tested, and their vertex colours mean wind and AO, not tint (art/blender/README.md). Rocks use the same channels differently too.
FOLIAGE_LOOK = {"grass": "vegetation/grass_clump", "roof_grass": "vegetation/grass_clump", "flowers": "vegetation/flowers_clump", "ivy": "vegetation/leaf_bush", "leaves": "vegetation/leaf_broad_a",
                "blossom": "vegetation/leaf_blossom", "herbs": "vegetation/fern_frond", "crop": "village/village_crops", "herbs_dry": "village/village_herbs", "meadow": "village/village_wildflowers", "hut_cards": "village/village_hut_cards", "hut_straw": "village/village_hut_straw"}
PLAIN_LOOK = {"rock": ("vegetation/rock_surface", 1.0, (1, 1, 1), 0.85), "bark": ("vegetation/bark_broadleaf", 1.0, (1, 1, 1), 0.85)}


# Yes/no checklists per asset class, big shapes first (ask them in that order, in separate passes: surface noise distracts from bad big shapes). Pass rubric=RUBRICS["prop"] to print them on the sheet.
_BIG = ["BIG SHAPE: at the 20 and 50 m panels, can you say what it is without being told?",
        "BIG SHAPE: can you name primitives it's made of (sphere, cylinder, box, torus)? A yes fails.",
        "BIG SHAPE: at least three value groups in the posterized panel (light tops, mid body, dark undersides and contact)?"]
_DETAIL = ["DETAIL: is wear where use and weather would put it, in 1-3 clusters, with calm areas between?",
           "DETAIL: does it stand on the ground (contact shadow, a sunk base, nothing hovering)?",
           "DETAIL: does anything look machine-made: identical copies, perfect circles, parallel lines?"]
_PAIR = ["PAIRWISE: concept vs render, then render vs concept (rig.pair): which has the better form, which the better materials? Keep only verdicts that agree in both orders."]
RUBRICS = {
    "prop": _BIG + ["BIG SHAPE: does the identifying feature read first (a belly and a thick lip; a basket's rim; a lantern's head)?"] + _DETAIL + ["DETAIL: do handles, lids and straps grow out of the body, or look stuck on?", "DETAIL: is there one story detail (a chip, a repair, a stain)?"] + _PAIR,
    "building": _BIG + ["BIG SHAPE: from 45 degrees up, does the roof carry the read: overhang, thick eave, a shape you'd know from above?", "BIG SHAPE: is the door right against the 1.7 m person (1.8-2.0 m)?"] + _DETAIL + ["DETAIL: is the thatch in visible courses, with a ragged drip edge and a shadow line under each?", "DETAIL: do posts lean, beams sag, lashings hold the joints?"] + _PAIR,
    "stone": _BIG + ["BIG SHAPE: chiseled planes or a soft blob? (a blob fails)", "BIG SHAPE: does the silhouette have corners and rhythm, not an even lumpy outline?"] + _DETAIL + ["DETAIL: is the noise small against the planes? Are cracks few and meaningful?", "DETAIL: moss and dirt on top-facing ledges and the base only?"] + _PAIR,
    "vegetation": _BIG + ["BIG SHAPE: does the canopy read as 3-9 large lobes with gaps, a light and a dark side, at 50 and 100 m?", "BIG SHAPE: does the trunk's gesture carry into the crown?"] + ["DETAIL: no see-through holes in the blob, no card edges at 20 m?", "DETAIL: leaf frequency low enough not to turn to noise at 50 m?", "DETAIL: do repeated instances (the variant grid) look like one species, not one tree?"] + _PAIR,
    "fauna": _BIG + ["BIG SHAPE: side silhouette: barrel chest, long neck, big ears, thin jointed legs? Is it a deer at 40 px?", "BIG SHAPE: is the head big enough to read, and the posture alive, not a sawhorse?"] + _DETAIL + ["DETAIL: at the rig's joints, does anything tear or collapse in the walk cycle (judge in Godot)?"] + _PAIR,
}


# ---------------------------------------------------------------- the proxy person

def human_proxy(height=1.7):
    """A 1.7 m person (SDF, about 8k tris): grey, plain, unmistakably a scale figure."""
    h = height / 1.7

    def f(P):
        P = P / h
        hip, chest, neck = (0, 0, 0.95), (0, 0, 1.3), (0, 0, 1.47)
        d = sdf.ellipsoid(P, (0, 0, 1.6), (0.095, 0.105, 0.125))
        d = sdf.smin(d, sdf.capsule(P, neck, (0, 0, 1.55), 0.05, 0.045), 0.03)
        d = sdf.smin(d, sdf.capsule(P, hip, chest, 0.135, 0.165), 0.06)
        d = sdf.smin(d, sdf.capsule(P, chest, neck, 0.13, 0.05), 0.05)
        for s in (-1, 1):
            d = sdf.smin(d, sdf.capsule(P, (0.1 * s, 0, 0.92), (0.11 * s, 0.01, 0.48), 0.082, 0.052), 0.05)
            d = sdf.smin(d, sdf.capsule(P, (0.11 * s, 0.01, 0.48), (0.12 * s, 0, 0.06), 0.05, 0.035), 0.03)
            d = sdf.smin(d, sdf.capsule(P, (0.12 * s, 0, 0.04), (0.12 * s, 0.13, 0.03), 0.04, 0.035), 0.02)
            d = sdf.smin(d, sdf.capsule(P, (0.19 * s, 0, 1.38), (0.24 * s, 0.01, 1.08), 0.05, 0.04), 0.04)
            d = sdf.smin(d, sdf.capsule(P, (0.24 * s, 0.01, 1.08), (0.26 * s, 0.05, 0.82), 0.038, 0.03), 0.02)
        return d * h

    ob = sdf.mesh(f, (-0.45 * h, -0.25 * h, -0.02 * h), (0.45 * h, 0.3 * h, 1.78 * h), 0.016 * h, name="_rig_proxy")
    return ob


# ---------------------------------------------------------------- the scene

class _Rig:
    def __init__(self, objects, tmp, samples=32, use_gpu=True):
        self.objects = list(objects)
        self.tmp = tmp
        self.samples = samples
        self.count = 0
        sc = bpy.context.scene
        self.scene = sc
        self.state = {}
        self.hidden = []
        for o in sc.objects:
            if o not in self.objects:
                self.hidden.append((o, o.hide_render))
                o.hide_render = True
        self.saved_settings = (sc.render.engine, sc.render.resolution_x, sc.render.resolution_y, sc.render.film_transparent,
                               sc.view_settings.view_transform, sc.view_settings.look, sc.camera, sc.world)
        sc.view_settings.view_transform = "Standard"
        sc.view_settings.look = "None"
        sc.view_settings.exposure = 0.0
        sc.view_settings.gamma = 1.0
        sc.render.resolution_percentage = 100
        sc.render.use_persistent_data = False
        self.device = compat.setup_hip(sc, use_gpu)
        compat.set_image_format(sc.render.image_settings, "PNG", "RGBA")
        cam = bpy.data.cameras.new("_rig_cam")
        cam.type = "ORTHO"
        cam.clip_start = 0.01
        self.cam = bpy.data.objects.new("_rig_cam", cam)
        sc.collection.objects.link(self.cam)
        sc.camera = self.cam
        lo, hi = shapes.bounds(self.objects)
        self.lo, self.hi = lo, hi
        self.size = max(hi - lo)
        # The ground is a solid block, so buried parts stay hidden even from a dead-level camera (which stays outside it).
        self.gsize = max(self.size * 40, 60.0)
        self.ground = self._ground()
        self.proxy = human_proxy()
        self.proxy.color = (0, 0, 1, 1)
        self.proxy.data.materials.append(self._flat_mat("_rig_proxy_m", (0.3, 0.34, 0.42)))
        self.proxy.hide_render = True
        self.world = bpy.data.worlds.new("_rig_world")
        self.world.use_nodes = True
        self.world.node_tree.nodes["Background"].inputs[0].default_value = (0.62, 0.72, 0.9, 1)
        self.world.node_tree.nodes["Background"].inputs[1].default_value = 0.55
        sc.world = self.world
        sun = bpy.data.lights.new("_rig_sun", "SUN")
        sun.energy = 3.2
        sun.color = (1.0, 0.9, 0.76)
        sun.angle = math.radians(4.0)
        self.sun = bpy.data.objects.new("_rig_sun", sun)
        sc.collection.objects.link(self.sun)
        self.set_sun(135.0, 38.0)
        self.material_swap = []

    def _flat_mat(self, name, col, rough=0.9):
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = (*col, 1)
        b.inputs["Roughness"].default_value = rough
        return m

    def _ground(self):
        g = self.gsize
        ob = shapes.from_arrays("_rig_ground", [(-g, -g, -g), (g, -g, -g), (g, g, -g), (-g, g, -g), (-g, -g, 0), (g, -g, 0), (g, g, 0), (-g, g, 0)],
                                [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)], smooth=False)
        ob.data.materials.append(self._flat_mat("_rig_ground_m", (0.26, 0.24, 0.2), 1.0))
        ob.color = (1, 1, 1, 1)
        return ob

    def set_sun(self, az, el):
        """Sun direction: azimuth from +Y toward +X, elevation above the horizon."""
        a, e = math.radians(az), math.radians(el)
        d = Vector((math.sin(a) * math.cos(e), math.cos(a) * math.cos(e), math.sin(e)))
        self.sun.rotation_euler = d.to_track_quat("Z", "Y").to_euler()

    # ---- cameras

    def _dir(self, az, el):
        a, e = math.radians(az), math.radians(el)
        return Vector((math.sin(a) * math.cos(e), math.cos(a) * math.cos(e), math.sin(e)))

    def aim(self, az, el, margin=1.12, include_proxy=False, scale=None, close=False):
        """Points the orthographic camera; fits the asset (and proxy) unless a fixed ortho scale is given. close: frame on the asset even if the proxy doesn't fit, for small assets next to a tall person
        (the proxy's legs stay in frame beside it, which is scale enough, and the asset gets the pixels)."""
        d = self._dir(az, el)
        q = (-d).to_track_quat("-Z", "Y")
        R = q.to_matrix()
        right, up = R @ Vector((1, 0, 0)), R @ Vector((0, 1, 0))
        pts = self.corners()
        xs = [p.dot(right) for p in pts]
        ys = [p.dot(up) for p in pts]
        cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
        wid = max(xs) - min(xs)
        hei = max(ys) - min(ys)
        if include_proxy:
            # The proxy stands beside the asset on the camera's right, on the ground, facing the camera.
            base = Vector(((self.lo.x + self.hi.x) / 2, (self.lo.y + self.hi.y) / 2, 0)) + Vector((right.x, right.y, 0)).normalized() * (self._half_width(right) + 0.36)
            self.proxy.matrix_world = Matrix.Translation(base) @ Matrix.Rotation(math.atan2(d.x, -d.y) + math.pi, 4, "Z")
            self.proxy.hide_render = False
            bpy.context.view_layer.update()
            px = [p.dot(right) for p in self.proxy_corners()]
            py = [p.dot(up) for p in self.proxy_corners()]
            lx, hx = min(min(xs), min(px)), max(max(xs), max(px))
            ly, hy = min(min(ys), min(py)), max(max(ys), max(py))
            if close and hei < 1.1:
                # the asset fills about 70% of the frame, its bottom near the bottom edge; the person's legs reach in from the right
                side = max(wid, hei) * 1.4
                cx = min(xs) + side * 0.48
                cy = min(ys) + side * 0.44
                wid = hei = side / margin
            else:
                cx, cy = (lx + hx) / 2, (ly + hy) / 2
                wid, hei = hx - lx, hy - ly
        else:
            self.proxy.hide_render = True
        cam = self.cam.data
        cam.type = "ORTHO"
        cam.ortho_scale = scale if scale else max(wid, hei) * margin
        dist = self.gsize * 2.0 + self.size
        center = right * cx + up * cy
        self.cam.matrix_world = Matrix.Translation(center + d * dist) @ q.to_matrix().to_4x4()
        cam.clip_end = dist * 3.0
        cam.clip_start = dist * 0.2
        bpy.context.view_layer.update()
        return wid, hei

    def _half_width(self, right):
        ext = (self.hi - self.lo) / 2
        return abs(right.x) * ext.x + abs(right.y) * ext.y

    def aim_eye(self, az=25.0, eye=1.6, fov=38.0):
        """A perspective camera at eye height, looking at the asset's middle (what a person standing there sees)."""
        c = (self.lo + self.hi) / 2
        c.z = max(self.hi.z * 0.45, 0.2)
        size = max(self.hi.x - self.lo.x, self.hi.y - self.lo.y, self.hi.z)
        dist = max(size * 1.0 / math.tan(math.radians(fov / 2)) * 0.62, 1.2)
        d = self._dir(az, 0.0)
        pos = c + d * dist
        pos.z = max(eye, self.hi.z * 0.6)
        view = c - pos
        self.cam.data.type = "PERSP"
        self.cam.data.angle = math.radians(fov)
        self.cam.data.clip_start = 0.05
        self.cam.data.clip_end = self.gsize * 8
        self.cam.matrix_world = Matrix.Translation(pos) @ view.to_track_quat("-Z", "Y").to_matrix().to_4x4()
        right = view.to_track_quat("-Z", "Y").to_matrix() @ Vector((1, 0, 0))
        base = Vector(((self.lo.x + self.hi.x) / 2, (self.lo.y + self.hi.y) / 2, 0)) + Vector((right.x, right.y, 0)).normalized() * (self._half_width(right) + 0.36)
        self.proxy.matrix_world = Matrix.Translation(base) @ Matrix.Rotation(math.atan2(d.x, -d.y) + math.pi, 4, "Z")
        self.proxy.hide_render = False
        bpy.context.view_layer.update()

    def corners(self):
        lo, hi = self.lo, self.hi
        z0 = max(lo.z, 0.0)  # what's underground doesn't count for framing
        return [Vector((x, y, z)) for x in (lo.x, hi.x) for y in (lo.y, hi.y) for z in (z0, max(hi.z, z0 + 1e-3))]

    def proxy_corners(self):
        lo, hi = shapes.bounds(self.proxy)
        return [Vector((x, y, z)) for x in (lo.x, hi.x) for y in (lo.y, hi.y) for z in (lo.z, hi.z)]

    # ---- rendering

    def _path(self, tag):
        self.count += 1
        return os.path.join(self.tmp, f"{self.count:03d}_{tag}.png")

    def _size(self, w, h=None):
        sc = self.scene
        sc.render.resolution_x = int(w)
        sc.render.resolution_y = int(h or w)

    def _write(self, tag):
        p = self._path(tag)
        self.scene.render.filepath = p
        bpy.ops.render.render(write_still=True)
        return img.load(p)

    def workbench(self, res, mode="clay", tag="wb"):
        """mode: clay (matcap + cavity), normal (normal matcap), flat (object colours: for masks). Returns RGBA."""
        sc = self.scene
        sc.render.engine = "BLENDER_WORKBENCH"
        sc.display.render_aa = "8"
        sc.render.film_transparent = True
        s = sc.display.shading
        s.show_shadows = False
        s.show_specular_highlight = mode == "clay"
        s.show_object_outline = False
        if mode == "flat":
            s.light = "FLAT"
            s.color_type = "OBJECT"
            s.show_cavity = False
        else:
            s.light = "MATCAP"
            s.studio_light = "clay_studio.exr" if mode == "clay" else "check_normal+y.exr"
            s.color_type = "SINGLE"
            s.single_color = (0.75, 0.75, 0.75) if mode == "clay" else (1, 1, 1)
            s.show_cavity = mode == "clay"
            if mode == "clay":
                s.cavity_type = "BOTH"
                s.cavity_ridge_factor = 1.0
                s.cavity_valley_factor = 1.0
                s.curvature_ridge_factor = 1.0
                s.curvature_valley_factor = 1.0
        self._size(res)
        return self._write(tag)

    def cycles(self, res, samples=None, denoise=True, tag="cy"):
        sc = self.scene
        sc.render.engine = "CYCLES"
        c = sc.cycles
        c.samples = samples or self.samples
        c.use_denoising = denoise
        c.max_bounces = 4
        c.diffuse_bounces = 2
        c.glossy_bounces = 1
        c.transmission_bounces = 0
        c.use_adaptive_sampling = False
        sc.render.film_transparent = False
        self._size(res)
        return self._write(tag)

    def mask(self, res):
        """Boolean [row, col]: pixels of the asset (buried parts and proxy excluded), from the current camera."""
        for o in self.objects:
            o.color = (0, 0, 0, 1)
        self.ground.color = (1, 1, 1, 1)
        a = self.workbench(res, "flat", "mask")
        return (a[..., 3] > 0.5) & (a[..., :3].max(-1) < 0.5)

    # ---- material preview for placeholder slots

    def look_materials(self, objects=None):
        """Slots without image textures get a preview from SLOT_LOOK: game texture x vertex colour. Undone by restore_materials."""
        for ob in objects or self.objects:
            me = ob.data
            for i, m in enumerate(me.materials):
                if m is None or _has_textures(m):
                    continue
                pv = _preview_material(m.name, me)
                self.material_swap.append((me, i, m))
                me.materials[i] = pv
            if not me.materials:
                pv = self._flat_mat("_rig_default", (0.55, 0.5, 0.45))
                me.materials.append(pv)
                self.material_swap.append((me, 0, None))

    def restore_materials(self):
        for me, i, m in reversed(self.material_swap):
            if m is None:
                me.materials.clear()
            else:
                me.materials[i] = m
        self.material_swap = []

    def cleanup(self):
        self.restore_materials()
        sc = self.scene
        (sc.render.engine, sc.render.resolution_x, sc.render.resolution_y, sc.render.film_transparent,
         sc.view_settings.view_transform, sc.view_settings.look, sc.camera, sc.world) = self.saved_settings
        for o in (self.ground, self.proxy, self.cam, self.sun):
            data = o.data
            bpy.data.objects.remove(o)
            if data.users == 0:
                if isinstance(data, bpy.types.Mesh):
                    bpy.data.meshes.remove(data)
                elif isinstance(data, bpy.types.Camera):
                    bpy.data.cameras.remove(data)
                elif isinstance(data, bpy.types.Light):
                    bpy.data.lights.remove(data)
        bpy.data.worlds.remove(self.world)
        for o, h in self.hidden:
            o.hide_render = h


def _has_textures(m):
    if not m.use_nodes or not m.node_tree:
        return False
    return any(n.type == "TEX_IMAGE" for n in m.node_tree.nodes)


def _preview_material(name, me):
    """A preview material for a kit slot name: its game texture at the game's UV scale, times the vertex colour if there is one."""
    from . import TEXTURES
    key = "_rig_pv_" + name
    m = bpy.data.materials.get(key)
    if m:
        return m
    m = bpy.data.materials.new(key)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if name in FOLIAGE_LOOK:
        path = os.path.join(TEXTURES, FOLIAGE_LOOK[name] + ".png")
        if os.path.exists(path):
            im = nt.nodes.new("ShaderNodeTexImage")
            im.image = bpy.data.images.load(path, check_existing=True)
            nt.links.new(im.outputs["Color"], bsdf.inputs["Base Color"])
            nt.links.new(im.outputs["Alpha"], bsdf.inputs["Alpha"])
            bsdf.inputs["Roughness"].default_value = 0.8
            return m
    spec = SLOT_LOOK.get(name) or PLAIN_LOOK.get(name)
    path = os.path.join(TEXTURES, spec[0] + ".png") if spec else ""
    col_out = None
    if spec and os.path.exists(path):
        im = nt.nodes.new("ShaderNodeTexImage")
        im.image = bpy.data.images.load(path, check_existing=True)
        uv = nt.nodes.new("ShaderNodeUVMap")
        mp = nt.nodes.new("ShaderNodeMapping")
        mp.inputs["Scale"].default_value = (spec[1], spec[1], 1.0)
        nt.links.new(uv.outputs["UV"], mp.inputs["Vector"])
        nt.links.new(mp.outputs["Vector"], im.inputs["Vector"])
        tint = nt.nodes.new("ShaderNodeMix")
        tint.data_type = "RGBA"
        tint.blend_type = "MULTIPLY"
        tint.inputs[0].default_value = 1.0
        tint.inputs[7].default_value = (*spec[2], 1)
        nt.links.new(im.outputs["Color"], tint.inputs[6])
        col_out = tint.outputs[2]
        bsdf.inputs["Roughness"].default_value = spec[3]
    else:
        bsdf.inputs["Base Color"].default_value = (*SLOT_COLOR.get(name, (0.55, 0.5, 0.45)), 1)
        bsdf.inputs["Roughness"].default_value = 0.85
    if me.color_attributes.get("Color") is not None and name in SLOT_LOOK:  # (the kit's convention: RGB = tint x AO)
        attr = nt.nodes.new("ShaderNodeVertexColor")
        attr.layer_name = "Color"
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.blend_type = "MULTIPLY"
        mix.inputs[0].default_value = 1.0
        if col_out is not None:
            nt.links.new(col_out, mix.inputs[6])
        else:
            mix.inputs[6].default_value = bsdf.inputs["Base Color"].default_value
        nt.links.new(attr.outputs["Color"], mix.inputs[7])
        col_out = mix.outputs[2]
    if col_out is not None:
        nt.links.new(col_out, bsdf.inputs["Base Color"])
    return m


def _checker_material(metres):
    m = bpy.data.materials.get("_rig_checker") or bpy.data.materials.new("_rig_checker")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    ck = nt.nodes.new("ShaderNodeTexChecker")
    uv = nt.nodes.new("ShaderNodeUVMap")
    ck.inputs["Color1"].default_value = (0.9, 0.9, 0.85, 1)
    ck.inputs["Color2"].default_value = (0.12, 0.14, 0.2, 1)
    ck.inputs["Scale"].default_value = 10.0 if metres else 24.0  # 10 cm squares on metre UVs, 24 squares across a normalized atlas
    nt.links.new(uv.outputs["UV"], ck.inputs["Vector"])
    nt.links.new(ck.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return m


# ---------------------------------------------------------------- concept matching

def _concept_mask(rgb, tol=0.09):
    """The foreground of a concept on a flat background: differs from the median border colour."""
    h, w = rgb.shape[:2]
    border = np.concatenate([rgb[:8].reshape(-1, 3), rgb[-8:].reshape(-1, 3), rgb[:, :8].reshape(-1, 3), rgb[:, -8:].reshape(-1, 3)])
    bg = np.median(border, axis=0)
    m = np.abs(rgb - bg).max(-1) > tol
    m = img.erode(img.dilate(m, 1), 1)  # close pinholes
    return m, bg


def concept_views(path, min_area=0.004, human=True):
    """Finds the separate views on a concept sheet. Returns (views, human, rgb), views being left-to-right [{rect, area}] with holes filled.
    The rightmost tall thin component is taken as the 1.7 m human silhouette: {rect, px_per_m}."""
    a = img.load(path)
    rgb = a[..., :3]
    m, bg = _concept_mask(rgb)
    comps, lab = img.components(m, int(min_area * m.size))
    comps.sort(key=lambda c: c["rect"][0])
    views, person = [], None
    for c in comps:
        c = dict(c)
        c.pop("label")
        views.append(c)
    if human and views:
        last = views[-1]
        x0, y0, x1, y1 = last["rect"]
        others = views[:-1]
        if others and (y1 - y0) > 1.3 * (x1 - x0) and (y1 - y0) >= max(v["rect"][3] - v["rect"][1] for v in others) * 0.9:
            person = {"rect": last["rect"], "px_per_m": (y1 - y0) / 1.7}
            views = others
    return views, person, rgb


def _crop_mask(rgb, rect, pad=0):
    x0, y0, x1, y1 = rect
    m, _ = _concept_mask(rgb)
    lab, n = img.label(m[y0:y1, x0:x1])
    if n == 0:
        return np.zeros((y1 - y0, x1 - x0), bool)
    areas = np.bincount(lab.ravel())
    areas[0] = 0
    return img.fill_holes(lab == int(areas.argmax()))


def _mask_box(m):
    ys = np.flatnonzero(m.any(1))
    xs = np.flatnonzero(m.any(0))
    return xs[0], ys[0], xs[-1] + 1, ys[-1] + 1


def align_iou(render_mask, target_mask, canvas=256, search=True):
    """Silhouette IoU after alignment. Scales and moves the render's mask onto the target (bounding box first, then a small search),
    on a square canvas. Returns (iou, aligned render mask, target mask, details)."""
    tb = _mask_box(target_mask)
    rb = _mask_box(render_mask)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    s = (canvas * 0.86) / max(tw, th)
    tgt = img.resize(target_mask[tb[1]:tb[3], tb[0]:tb[2]].astype(np.float32), max(1, round(tw * s)), max(1, round(th * s)), "box") > 0.5
    T = np.zeros((canvas, canvas), bool)
    oy, ox = (canvas - tgt.shape[0]) // 2, (canvas - tgt.shape[1]) // 2
    T[oy:oy + tgt.shape[0], ox:ox + tgt.shape[1]] = tgt
    rm = render_mask[rb[1]:rb[3], rb[0]:rb[2]].astype(np.float32)
    rw, rh = rb[2] - rb[0], rb[3] - rb[1]
    best = (-1.0, None, 0, 0, 1.0)
    base_s = math.sqrt(tgt.sum() / max(rm.sum(), 1.0))  # equal areas
    scales = [base_s * k for k in (0.9, 0.94, 0.97, 1.0, 1.03, 1.06, 1.1)] if search else [base_s]
    total_t = np.count_nonzero(T)
    for sc in scales:
        nw, nh = max(1, round(rw * sc)), max(1, round(rh * sc))
        R = img.resize(rm, nw, nh, "box") > 0.5
        total_r = np.count_nonzero(R)
        # baseline aligned: the bottoms of the silhouettes coincide, then a search over offsets. A render that doesn't fit the canvas is clipped.
        y_base = oy + tgt.shape[0] - nh
        x_base = (canvas - nw) // 2
        for dy in range(-6, 7, 2) if search else [0]:
            for dx in range(-8, 9, 2) if search else [0]:
                y, x = y_base + dy, x_base + dx
                y0c, x0c = max(y, 0), max(x, 0)
                y1c, x1c = min(y + nh, canvas), min(x + nw, canvas)
                if y1c <= y0c or x1c <= x0c:
                    continue
                inter = np.count_nonzero(T[y0c:y1c, x0c:x1c] & R[y0c - y:y1c - y, x0c - x:x1c - x])
                iou = inter / max(total_t + total_r - inter, 1)
                if iou > best[0]:
                    best = (iou, R, x, y, sc)
    iou, R, x, y, sc = best
    A = np.zeros((canvas, canvas), bool)
    if R is not None:
        y0c, x0c = max(y, 0), max(x, 0)
        y1c, x1c = min(y + R.shape[0], canvas), min(x + R.shape[1], canvas)
        A[y0c:y1c, x0c:x1c] = R[y0c - y:y1c - y, x0c - x:x1c - x]
    # where is it too wide or too narrow? Width per horizontal band, from the top.
    bands = []
    ys = np.flatnonzero(T.any(1))
    y0, y1 = ys[0], ys[-1] + 1
    for k in range(8):
        a, b = y0 + (y1 - y0) * k // 8, y0 + (y1 - y0) * (k + 1) // 8
        wr = A[a:b].any(0).sum()
        wt = T[a:b].any(0).sum()
        bands.append(round(float(wr) / max(float(wt), 1.0), 2))
    return float(iou), A, T, {"width_ratio_by_band_top_down": bands, "scale": round(float(sc), 3),
                              "aspect_render": round(rw / max(rh, 1), 3), "aspect_concept": round(tw / max(th, 1), 3)}


# ---------------------------------------------------------------- panels

class _Sheet:
    def __init__(self, cols=6, cell=CELL):
        self.cell = cell
        self.cols = cols
        self.items = []

    def add(self, label, a, span=1, bg=BG):
        self.items.append((label, a, span))

    def compose(self, title=None, footer=None, footer_cols=2):
        cols, cell = self.cols, self.cell
        w = cols * cell + (cols + 1) * PAD
        rows = []
        cur, used = [], 0
        for it in self.items:
            if used + it[2] > cols:
                rows.append(cur)
                cur, used = [], 0
            cur.append(it)
            used += it[2]
        if cur:
            rows.append(cur)
        head = 44 if title else 0
        fh = 0
        lines = footer or []
        if lines:
            per = math.ceil(len(lines) / footer_cols)
            fh = per * 18 + 16
        h = head + len(rows) * (cell + LABEL + PAD) + PAD + fh
        sheet = np.empty((h, w, 3), np.float32)
        sheet[...] = BG
        if title:
            img.text(sheet, PAD, 10, title, (1.0, 0.92, 0.7), 3)
        y = head + PAD
        for row in rows:
            x = PAD
            for label, a, span in row:
                pw = cell * span + PAD * (span - 1)
                img.text(sheet, x + 2, y + 3, label, (0.86, 0.86, 0.86), 2, shadow=False)
                if a is not None:
                    fitted = a if (a.shape[1] <= pw and a.shape[0] <= cell) else img.fit(a, pw, cell)
                    img.paste(sheet, fitted, x + (pw - fitted.shape[1]) // 2, y + LABEL + (cell - fitted.shape[0]) // 2)
                x += pw + PAD
            y += cell + LABEL + PAD
        if lines:
            per = math.ceil(len(lines) / footer_cols)
            for i, (txt, col) in enumerate(lines):
                cx = PAD + (i // per) * (w // footer_cols)
                cy = y + 4 + (i % per) * 18
                img.text(sheet, cx, cy, txt[:(w // footer_cols - 16) // 12], col, 2, shadow=False)
        return sheet


def _value_panels(rgb, mask, size):
    """Grey, posterized 4 levels, histogram; returns (grey, poster, hist, numbers)."""
    y = img.luma(rgb)
    grey = np.where(mask, y, 0.12)
    levels = np.clip((y * 4).astype(int), 0, 3)
    poster = np.where(mask, (levels + 0.5) / 4.0, 0.12)
    v = y[mask]
    if not len(v):
        return grey, poster, None, {"bands": [0, 0, 0, 0], "max_band": 1.0, "range": 0.0, "pass": False}
    bands = np.bincount(levels[mask], minlength=4) / len(v)
    h = np.full((size, size, 3), 0.14, np.float32)
    hist, _ = np.histogram(v, bins=32, range=(0, 1))
    hist = hist / max(hist.max(), 1)
    bw = size // 32
    for i, k in enumerate(hist):
        band = min(i // 8, 3)
        c = (0.35 + band * 0.2,) * 3
        img.rect(h, i * bw, size - 30 - int(k * (size - 90)), (i + 1) * bw - 1, size - 30, c)
    for i in range(4):
        img.text(h, 6 + i * size // 4, size - 22, f"{bands[i] * 100:.0f}%", (1, 0.85, 0.5), 2, shadow=False)
    p5, p95 = np.percentile(v, [5, 95])
    numbers = {"bands": [round(float(b), 3) for b in bands], "max_band": round(float(bands.max()), 3),
               "range_p5_p95": round(float(p95 - p5), 3), "mean": round(float(v.mean()), 3)}
    numbers["pass"] = bool(bands.max() <= 0.75 and p95 - p5 >= 0.2)
    img.text(h, 6, 8, f"MAX BAND {bands.max() * 100:.0f}%  RANGE {p95 - p5:.2f}", (1, 1, 1), 2, shadow=False)
    img.text(h, 6, 30, "PASS" if numbers["pass"] else "FAIL: FLAT VALUES", (0.5, 1, 0.5) if numbers["pass"] else (1, 0.4, 0.4), 2, shadow=False)
    return grey, poster, h, numbers


def _overlay(concept_crop, aligned, target, iou, canvas):
    """The concept crop, with the render's silhouette as a tinted fill and an outline."""
    tb = _mask_box(target)
    # the crop was scaled the same way as the target
    h, w = concept_crop.shape[:2]
    s = (canvas * 0.86) / max(w, h)
    nw, nh = max(1, round(w * s)), max(1, round(h * s))
    small = img.resize(concept_crop, nw, nh, "bilinear")
    out = np.full((canvas, canvas, 3), 0.28, np.float32)
    oy, ox = (canvas - nh) // 2, (canvas - nw) // 2
    out[oy:oy + nh, ox:ox + nw] = small
    tint = np.array((0.1, 0.8, 1.0), np.float32)
    out = np.where(aligned[..., None], out * 0.85 + tint * 0.15, out)
    edge = img.outline(aligned)
    out[edge] = tint
    edge2 = img.outline(target)
    out[edge2 & ~edge] = (1.0, 0.75, 0.2)
    return out


# ---------------------------------------------------------------- single views and pairs for the critique

def render_view(objects, out, az=35.0, el=20.0, res=768, samples=48, proxy=False, close=True, use_gpu=True):
    """One look render of the asset with the rig's light, from a stated camera : for comparing against the concept or another candidate."""
    objects = [o for o in (objects if isinstance(objects, (list, tuple)) else [objects])]
    tmp = tempfile.mkdtemp(prefix="rig_")
    r = _Rig(objects, tmp, samples, use_gpu)
    try:
        r.look_materials()
        r.aim(az, el, include_proxy=proxy, close=close and proxy)
        a = r.cycles(res, tag="view")[..., :3]
        os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
        img.save(out, a)
        return out
    finally:
        r.cleanup()
        shutil.rmtree(tmp, ignore_errors=True)


def concept_crop(path, index=0, out=None, pad=24):
    """One view cut out of a concept sheet, as an RGB array (and PNG): the reference half of a pairwise critique."""
    found, person, rgb = concept_views(path)
    x0, y0, x1, y1 = found[index]["rect"]
    h, w = rgb.shape[:2]
    a = rgb[max(y0 - pad, 0):min(y1 + pad, h), max(x0 - pad, 0):min(x1 + pad, w)]
    if out:
        img.save(out, a)
    return a


def pair(a, b, out_base, labels=("A", "B"), height=720):
    """Writes the two orders of a pairwise critique: <out_base>_ab.jpg and <out_base>_ba.jpg. a and b are image paths or arrays. About 26% of a judge's verdicts flip when the order is swapped: judge both, keep the ones that agree."""
    def load(x):
        return (img.load(x)[..., :3] if isinstance(x, str) else x[..., :3]).astype(np.float32)

    ia, ib = load(a), load(b)
    fa = img.fit(ia, height, height, bg=0.25)
    fb = img.fit(ib, height, height, bg=0.25)
    out = []
    for (first, second), (l1, l2), tag in (((fa, fb), labels, "ab"), ((fb, fa), labels[::-1], "ba")):
        sheet = np.concatenate([first, np.full((height, 12, 3), 0.1, np.float32), second], 1)
        img.text(sheet, 8, 8, str(l1), (1, 1, 0.6), 3)
        img.text(sheet, height + 20, 8, str(l2), (1, 1, 0.6), 3)
        path = f"{out_base}_{tag}.jpg"
        img.save_jpg(path, sheet, 88)
        out.append(path)
    return out


# ---------------------------------------------------------------- the sheet

def critique_sheet(objects, out, title=None, concept=None, views=None, builder=None, seeds=None, report=None, samples=32, fast=False, pitch=45.0,
                   distances=(20, 50, 100), rubric=None, use_gpu=True, keep_tmp=False, jpg=True):
    """Renders the critique sheet of an asset. Returns the numbers (also written next to the sheet as <out>.json).
      objects   the asset's mesh objects (with their real materials; placeholder slots get a preview of the kit's textures)
      out       the PNG path (a .jpg is written too, for docs/progress)
      concept   a concept sheet image : enables the IoU overlays
      views     which concept view is what: {"front": {"az": 0, "el": 0, "index": 0}, "side": {"az": 90, "el": 0, "index": 1}, ...}.
                az 0 = camera on +Y (the village's door side), az 90 = camera on +X. Default: front, side, and three-quarter at el 20.
      builder   builder(seed) -> objects, for the variant grid (seeds: default 9)
      report    a report.check() dict: its verdicts are printed on the sheet
      fast      skip the look passes (Workbench only: seconds)
      pitch     the game camera's pitch for the in-game-size and value panels
      rubric    list of yes/no questions printed on the sheet for the critique
    """
    t_start = time.time()
    objects = [o for o in (objects if isinstance(objects, (list, tuple)) else [objects])]
    tmp = tempfile.mkdtemp(prefix="rig_")
    rig = _Rig(objects, tmp, samples, use_gpu)
    numbers = {"asset": title or os.path.splitext(os.path.basename(out))[0], "device": rig.device, "bbox_size": [round(x, 3) for x in (rig.hi - rig.lo)],
               "height_above_ground": round(rig.hi.z, 3)}
    sheet = _Sheet()
    cell = CELL
    try:
        rig.look_materials()
        grey = (0.32, 0.32, 0.34)
        # clay and silhouettes
        rig.ground.hide_render = False
        for az, label, close in ((35.0, "CLAY MATCAP + CAVITY, 3/4", False), (215.0, "CLAY, BACK, CLOSE", True)):
            rig.aim(az, 22.0, include_proxy=True, close=close)
            sheet.add(label, img.over(rig.workbench(cell, "clay"), grey))
        for az, el, label in ((0.0, 0.0, "SILHOUETTE FRONT"), (90.0, 0.0, "SILHOUETTE SIDE"), (35.0, pitch, f"SILHOUETTE GAME {pitch:.0f} DEG")):
            rig.aim(az, el, include_proxy=True)
            for o in objects:
                o.color = (0, 0, 0, 1)
            a = rig.workbench(cell, "flat")
            sheet.add(label, img.over(a, (1, 1, 1)))
        # eye level
        if fast:
            rig.aim_eye()
            sheet.add("EYE LEVEL 1.6 M (CLAY)", img.over(rig.workbench(cell, "clay"), grey))
        else:
            rig.aim_eye()
            sheet.add("EYE LEVEL 1.6 M", rig.cycles(cell, tag="eye")[..., :3])
        # six oblique: RGB, normal
        if not fast:
            for az in OBLIQUE:
                rig.aim(az, 30.0, include_proxy=True, close=True)
                sheet.add(f"RGB AZ {az}", rig.cycles(cell, tag=f"rgb{az}")[..., :3])
        rig.ground.hide_render = True
        for az in OBLIQUE:
            rig.aim(az, 30.0, include_proxy=True, close=True)
            sheet.add(f"NORMALS AZ {az}", img.over(rig.workbench(cell, "normal"), grey))
        rig.ground.hide_render = False
        # true in-game size
        numbers["ingame"] = {}
        for d in distances:
            ppm = GAME_PX_PER_M_AT_1M / d
            wid, hei = rig.aim(35.0, pitch, include_proxy=True)
            extent = max(wid, hei) * 1.08
            res = max(8, int(math.ceil(extent * ppm)))
            rig.aim(35.0, pitch, include_proxy=True, scale=res / ppm)
            if fast:
                a = img.over(rig.workbench(res, "clay"), (0.28, 0.26, 0.22))
            else:
                a = rig.cycles(res, samples=64, denoise=False, tag=f"game{d}")[..., :3]
            k = max(1, cell // res)
            big = img.upscale_nearest(a, k)
            canvas = np.full((cell, cell, 3), 0.14, np.float32)
            img.paste(canvas, big, (cell - big.shape[1]) // 2, (cell - big.shape[0]) // 2)
            if k >= 3:
                img.paste(canvas, a, 4, cell - a.shape[0] - 4)  # the 1:1 render
            hpx = rig.hi.z * ppm * math.cos(math.radians(pitch))
            wpx = max(rig.hi.x - rig.lo.x, rig.hi.y - rig.lo.y) * ppm
            img.text(canvas, 6, 6, f"{ppm:.0f} PX/M  ~{wpx:.0f} PX WIDE", (1, 1, 0.7), 2)
            sheet.add(f"TRUE SIZE {d} M (X{k})" + (", CROPPED" if res > cell else ""), canvas)
            numbers["ingame"][str(d)] = {"px_per_m": round(ppm, 1), "asset_width_px": round(wpx, 1), "asset_height_px_at_pitch": round(hpx, 1), "render_px": res,
                                         "human_px": round(1.7 * ppm, 1)}
        # value: the asset only, from the game camera
        rig.aim(35.0, pitch, include_proxy=False)
        msk = rig.mask(cell)
        if fast:
            vis = img.over(rig.workbench(cell, "clay"), grey)
        else:
            rig.proxy.hide_render = True
            vis = rig.cycles(cell, tag="value")[..., :3]
        g, p, h, val = _value_panels(vis, msk, cell)
        numbers["value"] = val
        sheet.add("VALUE GREY", g)
        sheet.add("VALUE 4 LEVELS", p)
        sheet.add("VALUE HISTOGRAM", h)
        numbers["silhouette"] = _silhouette_numbers(msk)
        # concept overlays
        numbers["concept"] = _concept_panels(rig, concept, views, sheet, cell)
        # variants, sun, checker
        if builder:
            n = len(list(seeds)) if seeds is not None else 9
            sheet.add(f"VARIANTS ({n} SEEDS)", _variant_grid(rig, builder, seeds, fast, cell))
        if not fast:
            strip = []
            rig.aim(35.0, pitch, include_proxy=True, close=True)
            for saz in (45.0, 135.0, 225.0, 315.0):
                rig.set_sun(saz, 30.0)
                strip.append(rig.cycles(cell // 2, tag="sun")[..., :3])
            rig.set_sun(135.0, 38.0)
            sheet.add("MOVING SUN (4 AZIMUTHS)", np.concatenate([np.concatenate(strip[:2], 1), np.concatenate(strip[2:], 1)], 0))
        chk = _checker_panel(rig, objects, cell)
        if chk is not None:
            sheet.add("UV CHECKER", chk)
        # footer
        footer = _footer(numbers, report, rubric)
        s = sheet.compose(title or numbers["asset"], footer)
        os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
        img.save(out, s)
        if jpg:
            img.save_jpg(os.path.splitext(out)[0] + ".jpg", s, 85)
        numbers["render_seconds"] = round(time.time() - t_start, 1)
        with open(os.path.splitext(out)[0] + ".json", "w", encoding="utf-8", newline="\n") as f:
            json.dump(numbers, f, indent=1)
        print(f"rig: {out} ({numbers['render_seconds']} s on {rig.device})")
        return numbers
    finally:
        rig.cleanup()
        if keep_tmp:
            print("rig tmp:", tmp)
        else:
            shutil.rmtree(tmp, ignore_errors=True)


def _silhouette_numbers(mask):
    """Solidity of the game-camera silhouette: area / bounding box; perimeter^2 / area grows with outline detail."""
    if not mask.any():
        return {}
    x0, y0, x1, y1 = _mask_box(mask)
    area = int(mask.sum())
    per = int(img.outline(mask).sum())
    return {"coverage_of_box": round(area / max((x1 - x0) * (y1 - y0), 1), 3), "perimeter2_over_area": round(per * per / max(area, 1), 1)}


def _concept_panels(rig, concept, views, sheet, cell):
    if not concept:
        return {}
    found, person, rgb = concept_views(concept)
    out = {"file": os.path.basename(str(concept)), "components": len(found), "views": {}}
    if person:
        out["human_px_per_m"] = round(person["px_per_m"], 1)
    views = views or {"front": {"az": 0.0, "el": 0.0, "index": 0}, "side": {"az": 90.0, "el": 0.0, "index": 1}, "three_quarter": {"az": 35.0, "el": 20.0, "index": 2}}
    ious = []
    for name, v in views.items():
        idx = v.get("index", 0)
        if idx >= len(found):
            continue
        rect = v.get("rect") or found[idx]["rect"]
        target = _crop_mask(rgb, rect)
        rig.aim(v.get("az", 0.0), v.get("el", 0.0), include_proxy=False)
        m = rig.mask(768)
        if not m.any():
            continue
        iou, A, T, det = align_iou(m, target, cell)
        x0, y0, x1, y1 = rect
        crop = rgb[y0:y1, x0:x1]
        tb = _mask_box(target)
        crop = crop[tb[1]:tb[3], tb[0]:tb[2]]
        panel = _overlay(crop, A, T, iou, cell)
        img.text(panel, 6, 6, f"IOU {iou:.3f}", (1, 1, 0.5), 3)
        img.text(panel, 6, cell - 22, "BLUE RENDER  ORANGE CONCEPT", (1, 1, 1), 2)
        sheet.add(f"CONCEPT {name.upper()}", panel)
        rec = {"iou": round(iou, 3), **det}
        if person:
            rec["concept_height_m"] = round((tb[3] - tb[1]) / person["px_per_m"], 3)
            rec["concept_width_m"] = round((tb[2] - tb[0]) / person["px_per_m"], 3)
        out["views"][name] = rec
        ious.append(iou)
    if ious:
        out["iou_mean"] = round(sum(ious) / len(ious), 3)
        out["iou_min"] = round(min(ious), 3)
        out["pass"] = bool(min(ious) >= 0.85)
    return out


def _variant_grid(rig, builder, seeds, fast, cell):
    seeds = list(seeds) if seeds is not None else list(range(9))
    n = len(seeds)
    cols = int(math.ceil(math.sqrt(n)))
    sp = max(rig.hi.x - rig.lo.x, rig.hi.y - rig.lo.y, 0.4) * 1.3
    made = []
    for o in rig.objects:
        o.hide_render = True
    before = set(bpy.context.scene.objects)
    for i, s in enumerate(seeds):
        objs = builder(s)
        objs = list(objs) if isinstance(objs, (list, tuple)) else [objs]
        x = (i % cols - (cols - 1) / 2) * sp
        y = ((i // cols) - (cols - 1) / 2) * sp
        for o in objs:
            o.matrix_world = Matrix.Translation((x, y, 0)) @ o.matrix_world
            o.color = (0, 0, 0, 1)
            o.hide_render = False
        made += objs
    rig.look_materials(made)
    lo, hi = shapes.bounds(made)
    saved = rig.lo, rig.hi, rig.size
    rig.lo, rig.hi = lo, hi
    rig.aim(35.0, 35.0, include_proxy=True)
    a = img.over(rig.workbench(cell * 2, "clay"), (0.3, 0.3, 0.32)) if fast else rig.cycles(cell * 2, samples=rig.samples, tag="variants")[..., :3]
    rig.lo, rig.hi, rig.size = saved
    for o in made:
        rig.material_swap = [t for t in rig.material_swap if t[0] is not o.data]
    extras = set(bpy.context.scene.objects) - before
    for o in extras:
        shapes.remove(o)
    for o in rig.objects:
        o.hide_render = False
    return a


def _checker_panel(rig, objects, cell):
    obs = [o for o in objects if o.data.uv_layers.active]
    if not obs:
        return None
    uv, _ = compat.active_uv_data(obs[0])
    metres = bool(np.abs(uv).max() > 1.5)
    ck = _checker_material(metres)
    saved = []
    for o in objects:
        me = o.data
        saved.append((me, list(me.materials)))
        me.materials.clear()
        me.materials.append(ck)
    rig.aim(35.0, 25.0, include_proxy=True, close=True)
    try:
        a = rig.cycles(cell, samples=8, denoise=False, tag="checker")[..., :3]
    finally:
        for me, ms in saved:
            me.materials.clear()
            for m in ms:
                me.materials.append(m)
    return a


def _wrap(lines, width=92):
    out = []
    for txt, col in lines:
        while len(txt) > width:
            cut = txt.rfind(" ", 0, width)
            cut = cut if cut > 20 else width
            out.append((txt[:cut], col))
            txt = "      " + txt[cut:].strip()
        out.append((txt, col))
    return out


def _footer(numbers, report, rubric):
    good, bad, plain = (0.55, 1.0, 0.55), (1.0, 0.45, 0.4), (0.82, 0.82, 0.82)
    lines = []
    val = numbers.get("value", {})
    if val:
        lines.append((f"VALUE {'PASS' if val.get('pass') else 'FAIL'}: BANDS {val.get('bands')} RANGE {val.get('range_p5_p95')}", good if val.get("pass") else bad))
    con = numbers.get("concept", {})
    if con.get("views"):
        lines.append((f"CONCEPT {'PASS' if con.get('pass') else 'FAIL'}: IOU MIN {con.get('iou_min')} MEAN {con.get('iou_mean')} (GATE 0.85)", good if con.get("pass") else bad))
    if report:
        lines.append((f"GEOMETRY REPORT {'PASS' if report['pass'] else 'FAIL'}: {report.get('tris')} TRIS  LOWEST Z {report.get('ground', {}).get('lowest_z')}  MIRROR {report.get('mirror_score')}", good if report["pass"] else bad))
        for c in report["checks"]:
            lines.append((f"{'  OK ' if c['pass'] else 'FAIL '}{c['check']}: {c['detail']}", plain if c["pass"] else bad))
    for q in rubric or []:
        lines.append((f"RUBRIC: {q}", (0.75, 0.85, 1.0)))
    return _wrap(lines)
