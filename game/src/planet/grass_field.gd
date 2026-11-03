class_name GrassField
extends Node3D
## M7 nature: dense grass blades near the camera, on living ground. Scatter makes one in setup().
##
## Everything is placed on the GPU (shaders/grass_field.gdshader): each ring is a MultiMeshInstance3D of
## GRID x GRID identity instances; the shader turns instance i into a point of a world-locked lattice on
## the focus's cube face (equal-angle steps, so spacing is even on the sphere), reads height, life, ash,
## water and the village's cleared ground from the cubemaps, and builds the clump there or collapses it.
## Rings double their spacing and clump size outward and cross-fade by size, so the carpet reaches far
## at a fixed instance count. The spacing itself doubles with the camera's distance to its focus
## (lattice points of the coarser spacing are a subset, so most clumps stay put while zooming).
##
## Per quality (GameSettings.quality): Low none; Medium 2 rings of 80^2; High 3 rings of 112^2;
## Ultra 3 rings of 144^2 at a finer spacing. The near ring uses the 11-blade clump, outer rings the
## 7-blade one (see `instances()` for counts).

const NEAR_MESH := "res://assets/models/bloom/bloom_grass_blades.glb"
const FAR_MESH := "res://assets/models/bloom/bloom_grass_blades_far.glb"
const BLADES := "res://assets/textures/vegetation/grass_blades7.png"
## Per preset: [grid, rings, base spacing (m)].
const PRESETS := [[0, 0, 0.0], [80, 2, 0.36], [112, 3, 0.32], [144, 3, 0.28]]
## Beyond this camera distance to the focus the field is off (blades would be sub-pixel anyway).
const MAX_DISTANCE := 260.0

var data: PlanetData
var scatter: Node

var _mat: ShaderMaterial
var _rings: Array[MultiMeshInstance3D] = []
var _grid := 0
var _base := 0.3
var _excl: Cubemap
var _excl_dirty := false
var _water_bound := false
var _face := -1  # the cube face the lattice lives on (kept a little past its edge, see _process)


func setup(planet_data: PlanetData, owner_scatter: Node) -> void:
	data = planet_data
	scatter = owner_scatter
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/grass_field.gdshader")
	_mat.set_shader_parameter("height_map", data.height_texture)
	_mat.set_shader_parameter("surface_map", data.surface_texture)
	_mat.set_shader_parameter("blade_tex", load(BLADES))
	_mat.set_shader_parameter("texel_angle", PI * 0.5 / PlanetData.FACE_SIZE)
	apply_quality(GameSettings.quality)


## Rebuilds the rings for a quality preset (0..3).
func apply_quality(q: int) -> void:
	var p: Array = PRESETS[clampi(q, 0, 3)]
	if p[0] == _grid and p[1] == _rings.size():
		return
	for r in _rings:
		r.queue_free()
	_rings.clear()
	_grid = p[0]
	_base = p[2]
	_mat.set_shader_parameter("grid", _grid)
	if _grid == 0:
		return
	var near_mesh := _mesh(NEAR_MESH)
	var far_mesh := _mesh(FAR_MESH)
	if near_mesh == null or far_mesh == null:
		push_warning("grass field: missing clump meshes")
		return
	for k in int(p[1]):
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = near_mesh if k == 0 else far_mesh
		mm.instance_count = _grid * _grid
		mm.buffer = _identity_buffer(_grid * _grid)  # identity transforms: the shader places everything
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "GrassRing%d" % k
		mmi.multimesh = mm
		mmi.material_override = _mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		mmi.visible = false
		add_child(mmi)
		_rings.append(mmi)


## Instances and triangles the field submits per frame (the rings' totals; most collapse off living land).
func instances() -> Vector2i:
	var n := 0
	var tris := 0
	for r in _rings:
		var c := r.multimesh.instance_count
		n += c
		var m := r.multimesh.mesh
		for i in m.get_surface_count():
			tris += c * (m.surface_get_array_index_len(i) / 3)
	return Vector2i(n, tris)


static func _identity_buffer(count: int) -> PackedFloat32Array:
	var buf := PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0])
	while buf.size() < count * 12:
		buf.append_array(buf.slice(0, mini(buf.size(), count * 12 - buf.size())))
	return buf


static func _mesh(path: String) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var root := (load(path) as PackedScene).instantiate()
	var found: Mesh = null
	var stack: Array[Node] = [root]
	while not stack.is_empty() and found == null:
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			found = (n as MeshInstance3D).mesh
		stack.append_array(n.get_children())
	root.free()
	return found


## Scatter calls this when its exclusion mask changed (villages, paths, fields).
func exclusion_changed() -> void:
	_excl_dirty = true


func _process(_delta: float) -> void:
	if _rings.is_empty() or data == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	_bind_water()
	if _excl_dirty:
		_upload_exclusion()
	var focus := _focus(cam)
	var ground := focus * (data.radius + maxf(data.height_at(focus), 0.0))
	var dist := cam.global_position.distance_to(ground)
	var on := dist < MAX_DISTANCE
	for r in _rings:
		r.visible = on
	if not on:
		return
	# spacing doubles with the camera's distance (powers of two keep coarser lattices a subset)
	var level := maxi(0, int(floor(log(maxf(dist, 1.0) / 26.0) / log(2.0) + 0.5)))
	var sp := _base * pow(2.0, level)
	# The lattice stays on its face until the focus is well past the edge (the lattice reaches across
	# the seam fine), so a camera on a face seam doesn't flip the whole field back and forth.
	var own := int(PlanetData.face_st(focus).x)
	var fp := _face_ab(_face, focus) if _face >= 0 else Vector3.ZERO
	if _face < 0 or fp.z <= 0.0 or maxf(absf(fp.x), absf(fp.y)) > 1.3 * fp.z:
		_face = own
		fp = _face_ab(_face, focus)
	var a := atan(fp.x / fp.z)
	var b := atan(fp.y / fp.z)
	_mat.set_shader_parameter("face", _face)
	_mat.set_shader_parameter("focus_dir", focus)
	var inner := 0.0
	for k in _rings.size():
		var spk := sp * pow(2.0, k)
		var step := spk / data.radius  # radians per lattice step
		var half := _grid * 0.5
		var i0 := int(floor(a / step - half))
		var j0 := int(floor(b / step - half))
		var outer := half * spk * 0.92
		var r := _rings[k]
		r.set_instance_shader_parameter("lattice", Vector4(i0, j0, step, k))
		# ring k fades in where ring k-1 fades out, and out toward its own edge
		r.set_instance_shader_parameter("rings", Vector4(inner * 0.72 if k > 0 else -1.0, inner, outer * 0.72, outer))
		var grow := sqrt(spk / 0.32)
		r.set_instance_shader_parameter("clump", Vector4(grow * (1.0 if k == 0 else 1.25), pow(grow, 0.35), 0, 0))
		r.custom_aabb = AABB(ground - Vector3.ONE * (outer + 20.0), Vector3.ONE * (outer + 20.0) * 2.0)
		inner = outer


## A direction on face f's plane: (a, b, major) with face_dir(f, a / major, b / major) along it (the
## inverse of the shader's face_dir; major <= 0 = the far side).
static func _face_ab(f: int, d: Vector3) -> Vector3:
	match f:
		0: return Vector3(-d.z, -d.y, d.x)
		1: return Vector3(d.z, -d.y, -d.x)
		2: return Vector3(d.x, d.z, d.y)
		3: return Vector3(d.x, -d.z, -d.y)
		4: return Vector3(d.x, -d.y, d.z)
		_: return Vector3(-d.x, -d.y, -d.z)


func _focus(cam: Camera3D) -> Vector3:
	if "focus" in cam:
		return (cam.get("focus") as Vector3).normalized()
	# any other camera: where its view ray meets the sphere, else straight below it
	var o := cam.global_position
	var d := -cam.global_transform.basis.z
	var r := data.radius
	var bq := o.dot(d)
	var c := o.length_squared() - r * r
	var disc := bq * bq - c
	if disc > 0.0:
		var t := -bq - sqrt(disc)
		if t > 0.0:
			return (o + d * t).normalized()
	return o.normalized()


func _bind_water() -> void:
	if _water_bound:
		return
	var ws := get_tree().current_scene.get_node_or_null("WorldSim") if get_tree().current_scene else null
	if ws and "water_texture" in ws:
		_mat.set_shader_parameter("water_map", ws.get("water_texture"))
		_mat.set_shader_parameter("has_water", true)
		_water_bound = true


## The village's cleared ground (Scatter's exclusion mask) as a cubemap the shader samples by direction.
func _upload_exclusion() -> void:
	_excl_dirty = false
	var masks: Array = scatter.get("_exclusion") if scatter else []
	if masks.size() != 6:
		return
	var n := PlanetData.FACE_SIZE
	var imgs: Array[Image] = []
	for f in 6:
		# 0/1 bytes: the shader tests for anything above zero
		imgs.append(Image.create_from_data(n, n, false, Image.FORMAT_R8, masks[f]))
	if _excl == null:
		_excl = Cubemap.new()
		_excl.create_from_images(imgs)
		_mat.set_shader_parameter("exclusion_map", _excl)
		_mat.set_shader_parameter("has_exclusion", true)
	else:
		for f in 6:
			_excl.update_layer(imgs[f], f)
