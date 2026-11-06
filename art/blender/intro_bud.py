"""The opening's bud (M8, src/intro/opening_fx.gd): a seedling that opens in Liora's palm.

    blender -b --python art/blender/intro_bud.py

Writes game/assets/models/intro/bud.glb: four objects parented to an empty `Bud` at the foot of the stem, so the
game can grow and open it:
  Stem    a short curved stem (about 3.6 cm), its foot at the origin
  LeafR / LeafL   two cupped cotyledon leaves, each with its origin at the top of the stem (the hinge); exported OPEN
          (spread about 25 degrees above level). The game folds them shut by turning them about their local Z
          (glTF axes: +65 degrees for LeafR, -65 for LeafL) and opens them back to rest.
  Tip     the small closed bud between the leaves, origin at the top of the stem.
Vertex colours carry the look (pale yellow-green stem, leaves from a yellow-green base to fresh leaf green with
lighter edges); the game gives them one double-sided material with a little emission.
"""

import math
import os

import bpy
import bmesh
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.abspath(os.path.join(HERE, "..", "..", "game", "assets", "models", "intro", "bud.glb"))

STEM_LEN = 0.036
TOP = Vector((0.0, 0.004, STEM_LEN))  # the hinge (Blender: z up, y toward the viewer's back)
LEAF_LEN = 0.031
LEAF_W = 0.0175
LEAF_RISE = math.radians(25.0)


def _clear() -> None:
	bpy.ops.wm.read_factory_settings(use_empty=True)


def _mesh(name: str, bm: bmesh.types.BMesh) -> bpy.types.Object:
	me = bpy.data.meshes.new(name)
	bm.to_mesh(me)
	bm.free()
	# The colours as the one active and render colour attribute (else glTF gets a white COLOR_0 first).
	col = me.color_attributes.get("Col")
	if col:
		me.color_attributes.active_color = col
		me.color_attributes.render_color_index = me.color_attributes.active_color_index
	ob = bpy.data.objects.new(name, me)
	bpy.context.scene.collection.objects.link(ob)
	return ob


def _colour(bm: bmesh.types.BMesh, fn) -> None:
	layer = bm.loops.layers.color.new("Col")
	for f in bm.faces:
		for loop in f.loops:
			loop[layer] = fn(loop.vert.co)


def _lerp(a, b, t):
	return tuple(a[i] + (b[i] - a[i]) * t for i in range(len(a)))


def stem() -> bpy.types.Object:
	"""A tapered tube along a gentle curve, its foot at the origin and its top at TOP."""
	bm = bmesh.new()
	sides, segs = 8, 7
	rings = []
	for s in range(segs + 1):
		t = s / segs
		# A soft S-curve toward TOP.
		c = Vector((0.0012 * math.sin(t * math.pi), TOP.y * t * t, STEM_LEN * t))
		r = 0.0026 * (1.0 - 0.35 * t)
		ring = []
		for k in range(sides):
			a = 2 * math.pi * k / sides
			ring.append(bm.verts.new(c + Vector((math.cos(a) * r, math.sin(a) * r, 0.0))))
		rings.append(ring)
	for s in range(segs):
		for k in range(sides):
			k2 = (k + 1) % sides
			bm.faces.new((rings[s][k], rings[s][k2], rings[s + 1][k2], rings[s + 1][k]))
	bm.faces.new(list(reversed(rings[0])))
	bm.normal_update()
	_colour(bm, lambda co: _lerp((0.78, 0.82, 0.48, 1.0), (0.55, 0.74, 0.34, 1.0), min(co.z / STEM_LEN, 1.0)))
	return _mesh("Stem", bm)


def leaf(side: int) -> bpy.types.Object:
	"""A cupped cotyledon pointing along +x (side 1) or -x (side -1), its hinge at the origin, risen LEAF_RISE."""
	bm = bmesh.new()
	nu, nv = 12, 6
	grid = []
	for i in range(nu + 1):
		u = i / nu
		half = LEAF_W * 0.5 * math.sin(math.pi * min(u ** 0.8, 1.0)) ** 0.85 + 0.0006
		row = []
		for j in range(nv + 1):
			v = j / nv * 2.0 - 1.0
			x = u * LEAF_LEN
			y = v * half
			# Cupped: the edges rise; a soft midrib crease; the tip curls up a little.
			z = 0.32 * (v * v) * half + 0.0012 * abs(v) + 0.004 * u * u
			row.append(bm.verts.new(Vector((x, y, z))))
		grid.append(row)
	for i in range(nu):
		for j in range(nv):
			bm.faces.new((grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]))
	# Rise and side.
	for vtx in bm.verts:
		co = vtx.co.copy()
		x = co.x * math.cos(LEAF_RISE) - co.z * math.sin(LEAF_RISE)
		z = co.x * math.sin(LEAF_RISE) + co.z * math.cos(LEAF_RISE)
		vtx.co = Vector((x * side, co.y, z))
	if side < 0:
		for f in bm.faces:
			f.normal_flip()
	bm.normal_update()

	def col(co):
		u = min(abs(co.x) / (LEAF_LEN * math.cos(LEAF_RISE)), 1.0)
		edge = min(abs(co.y) / (LEAF_W * 0.5), 1.0)
		base = _lerp((0.72, 0.8, 0.36, 1.0), (0.47, 0.71, 0.27, 1.0), min(u * 1.6, 1.0))
		return _lerp(base, (0.66, 0.86, 0.42, 1.0), edge ** 3 * 0.6)

	_colour(bm, col)
	return _mesh("LeafR" if side > 0 else "LeafL", bm)


def tip() -> bpy.types.Object:
	"""A small closed bud, a teardrop sitting on the hinge."""
	bm = bmesh.new()
	sides, segs = 8, 6
	rings = []
	for s in range(segs + 1):
		t = s / segs
		r = 0.0034 * math.sin(math.pi * min(t * 1.05, 1.0)) ** 0.7 * (1.0 - 0.4 * t) + 0.0002
		ring = []
		for k in range(sides):
			a = 2 * math.pi * k / sides
			ring.append(bm.verts.new(Vector((math.cos(a) * r, math.sin(a) * r, 0.0105 * t - 0.001))))
		rings.append(ring)
	for s in range(segs):
		for k in range(sides):
			k2 = (k + 1) % sides
			bm.faces.new((rings[s][k], rings[s][k2], rings[s + 1][k2], rings[s + 1][k]))
	bm.faces.new(list(reversed(rings[0])))
	bm.faces.new(rings[segs])
	bm.normal_update()
	_colour(bm, lambda co: _lerp((0.6, 0.78, 0.36, 1.0), (0.86, 0.9, 0.55, 1.0), min(co.z / 0.0105, 1.0)))
	return _mesh("Tip", bm)


def main() -> None:
	_clear()
	root = bpy.data.objects.new("Bud", None)
	bpy.context.scene.collection.objects.link(root)
	mat = bpy.data.materials.new("bud")
	mat.use_nodes = True
	parts = [stem(), leaf(1), leaf(-1), tip()]
	for ob in parts:
		ob.data.materials.append(mat)
		ob.parent = root
		if ob.name != "Stem":
			ob.location = TOP
	for ob in bpy.context.scene.objects:
		ob.select_set(True)
	os.makedirs(os.path.dirname(OUT), exist_ok=True)
	bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
		export_normals=True, export_texcoords=False, export_vertex_color="ACTIVE", export_all_vertex_colors=False,
		export_materials="EXPORT",
		export_image_format="NONE", export_animations=False)
	print("wrote", OUT)


main()
