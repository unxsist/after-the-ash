class_name Terrain
extends Node3D
## Renders the planet surface as a chunked cube-sphere. Every chunk shares one of a few grid meshes
## (one per level of detail) and the vertex shader places it on its cube face and displaces it from the
## height cubemap, so simulation changes show up without rebuilding meshes. Chunk edges get skirts
## that hide cracks between neighbouring levels of detail.

const CHUNKS_PER_FACE := 8
const LOD_QUADS: Array[int] = [64, 32, 16, 8]
## A chunk switches to the next coarser level beyond this many chunk sizes of distance.
const LOD_DISTANCE := 2.2

var data: PlanetData
var material: ShaderMaterial
## Rivers and lakes (live simulation): a second instance per chunk with the water material.
var water_material: ShaderMaterial
## M7: the sea's material and the atmosphere (its rain cells drive ripples and wet ground), from link_world().
var ocean_material: ShaderMaterial
var atmosphere: Object

var _meshes: Array[ArrayMesh] = []
var _chunks: Array[Dictionary] = []
var _frame := 0
var _quality := -1
var _quality_override := -1
## Dev: >= 0 rains (for the shaders only) over the point the camera looks at; see --ground-rain.
var dev_rain := -1.0
var _rain_key := ""


func setup(planet_data: PlanetData, terrain_material: ShaderMaterial, water: ShaderMaterial = null) -> void:
	data = planet_data
	material = terrain_material
	water_material = water
	material.set_shader_parameter("height_map", data.height_texture)
	material.set_shader_parameter("surface_map", data.surface_texture)
	material.set_shader_parameter("texel_angle", PI * 0.5 / PlanetData.FACE_SIZE)
	# M8 world: the dead land's large-scale colour and shape (terrain.gdshader; art/tools/world_textures.py).
	if ResourceLoader.exists("res://assets/textures/terrain/ash_macro.png") and Shot.arg("textures", "1") != "0":
		material.set_shader_parameter("ash_macro", load("res://assets/textures/terrain/ash_macro.png"))
		material.set_shader_parameter("ash_macro_n", load("res://assets/textures/terrain/ash_macro_n.png"))
		material.set_shader_parameter("has_ash_macro", true)
	_apply_foam([material, water_material])
	for quads in LOD_QUADS:
		_meshes.append(_grid_mesh(quads))
	var size := 1.0 / CHUNKS_PER_FACE
	var chunk_m := PI * 0.5 * data.radius / CHUNKS_PER_FACE
	for face in 6:
		for cy in CHUNKS_PER_FACE:
			for cx in CHUNKS_PER_FACE:
				var s0 := cx * size
				var t0 := cy * size
				var mi := MeshInstance3D.new()
				mi.mesh = _meshes[0]
				mi.material_override = material
				mi.set_instance_shader_parameter("face_index", float(face))
				mi.set_instance_shader_parameter("face_rect", Vector4(s0, t0, size, 1.0))
				var info := _chunk_bounds(face, s0, t0, size)
				mi.custom_aabb = info.aabb
				add_child(mi)
				var wi: MeshInstance3D = null
				if water_material:
					wi = MeshInstance3D.new()
					wi.mesh = _meshes[0]
					wi.material_override = water_material
					wi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					wi.set_instance_shader_parameter("face_index", float(face))
					wi.custom_aabb = info.aabb
					add_child(wi)
				_chunks.append({
					node = mi, water = wi, dir = info.dir, angle = info.angle, hmax = info.hmax,
					size_m = chunk_m, lod = -1, s0 = s0, t0 = t0,
					reach = acos(clampf((data.radius - 40.0) / (data.radius + info.hmax), -1.0, 1.0)) + info.angle,
				})
	_update(true)
	_apply_quality()


## M7: gives the ground the live water (puddles, caustics, wet shores) and the rain, and the sea its quality
## tier. Main calls it once the simulation has started.
func link_world(world: Node, atmosphere_effect: Object, ocean: GeometryInstance3D = null) -> void:
	atmosphere = atmosphere_effect
	if world and world.get("water_texture"):
		material.set_shader_parameter("water_map", world.get("water_texture"))
		material.set_shader_parameter("has_water", true)
	# The discharge (dynamics): rapids and edge foam only on real streams, not on a creeping rain film.
	if world and world.get("flow_texture") and water_material:
		water_material.set_shader_parameter("flow_map", world.get("flow_texture"))
		water_material.set_shader_parameter("has_flow", true)
	if ocean and ocean.material_override is ShaderMaterial:
		ocean_material = ocean.material_override
		_apply_foam([ocean_material])
	_quality = -1
	_apply_quality()


## M8 world: the foam lace (terrain_common.gdshaderinc) on the ground's swash, the rivers and the sea.
func _apply_foam(mats: Array) -> void:
	const FOAM := "res://assets/textures/terrain/foam_lace.png"
	if not ResourceLoader.exists(FOAM):
		return
	var tex: Texture2D = load(FOAM)
	for m in mats:
		if m:
			(m as ShaderMaterial).set_shader_parameter("foam_lace_tex", tex)
			(m as ShaderMaterial).set_shader_parameter("has_foam_lace", true)


func _process(_delta: float) -> void:
	_frame += 1
	# A third of the chunks every frame (each chunk every third frame), so the cost is even.
	_update(false, _frame % 3)
	if _frame % 30 == 0:
		_apply_quality()
	_update_rain()


## The shaders' cost tier follows the quality preset (GameSettings.quality 0..3): layers blended per pixel,
## projections, detail normals, caustics, reflections. See terrain.gdshader for the sample budget.
func _apply_quality() -> void:
	var q := clampi(int(Shot.arg("quality", str(GameSettings.quality))), 0, 3)
	if _quality_override >= 0:
		q = _quality_override
	if q == _quality:
		return
	_quality = q
	for m in [material, water_material, ocean_material]:
		if m:
			(m as ShaderMaterial).set_shader_parameter("quality", q)


## Dev (terrain_test): forces a quality tier for the ground shaders (-1: follow the settings).
func set_quality_override(q: int) -> void:
	_quality_override = q
	_quality = -1
	_apply_quality()


## Copies the rain cells (spell storms and natural showers) into the `rain_cells` / `rain_radii` shader
## globals (project.godot), at most four, as the atmosphere draws them.
func _update_rain() -> void:
	var cells: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
	var radii := Vector4.ZERO
	if atmosphere:
		var all: Array = atmosphere.get("storms") + atmosphere.get("natural_storms")
		for i in mini(all.size(), 4):
			var st: Dictionary = all[i]
			var d: Vector3 = st.dir
			cells[i] = Vector4(d.x, d.y, d.z, float(st.get("intensity", 0.0)))
			radii[i] = float(st.get("radius", 0.0))
	# Dev: --ground-rain=I rains (for the shaders only) over the point the camera looks down on.
	if dev_rain < 0.0 and Shot.args.has("ground-rain"):
		dev_rain = float(Shot.arg("ground-rain", "1"))
	if dev_rain > 0.0:
		var cam := get_viewport().get_camera_3d()
		if cam:
			var f := cam.global_position.normalized()
			var hit := cam.project_ray_normal(get_viewport().get_visible_rect().size * 0.5)
			var o := cam.global_position
			var bq := o.dot(hit)
			var c := o.dot(o) - data.radius * data.radius
			if bq * bq - c > 0.0:
				f = (o + hit * (-bq - sqrt(bq * bq - c))).normalized()
			cells[3] = Vector4(f.x, f.y, f.z, dev_rain)
			radii[3] = 0.25
	var key := str(cells) + str(radii)
	if key == _rain_key:
		return
	_rain_key = key
	RenderingServer.global_shader_parameter_set("rain_cells", Projection(cells[0], cells[1], cells[2], cells[3]))
	RenderingServer.global_shader_parameter_set("rain_radii", radii)


## Shows, hides and switches the level of detail of the chunks (all of them, or those with index % 3 ==
## `third`).
func _update(force: bool, third := -1) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _chunks.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var switched := 0
	var cam_pos := cam.global_position
	var cam_dist := cam_pos.length()
	var cam_dir := cam_pos / cam_dist
	var r := data.radius
	# Angle from the camera's nadir to its horizon on a sphere of the lowest ground.
	var horizon := acos(clampf((r - 40.0) / maxf(cam_dist, r), -1.0, 1.0))
	for ci in range(maxi(third, 0), _chunks.size(), 1 if third < 0 else 3):
		var c: Dictionary = _chunks[ci]
		var node: MeshInstance3D = c.node
		# A peak of height hmax stays visible a little beyond the horizon (`reach`, see setup).
		var ang := cam_dir.angle_to(c.dir)
		var shown := ang < horizon + float(c.reach)
		var wnode: MeshInstance3D = c.water
		if node.visible != shown:
			node.visible = shown
			if wnode:
				wnode.visible = shown
		if not shown:
			continue
		var center: Vector3 = c.dir * r
		var dist := maxf(cam_pos.distance_to(center) - c.size_m * 0.7, 0.0)
		var lod := 0
		var limit: float = c.size_m * LOD_DISTANCE
		while lod < LOD_QUADS.size() - 1 and dist > limit:
			lod += 1
			limit *= 2.0
		if lod != c.lod or force:
			switched += 1
			c.lod = lod
			node.mesh = _meshes[lod]
			var skirt := 1.5 * pow(2.0, lod)
			node.set_instance_shader_parameter("face_rect", Vector4(c.s0, c.t0, 1.0 / CHUNKS_PER_FACE, skirt))
			# Morph toward the next level over the last part of this level's range.
			var size_m: float = c.size_m
			var switch_at := size_m * LOD_DISTANCE * pow(2.0, lod)
			var last := lod == LOD_QUADS.size() - 1
			var lod_info := Vector4(LOD_QUADS[lod], switch_at * 0.55, 0.0 if last else switch_at, 0.0)
			node.set_instance_shader_parameter("lod_info", lod_info)
			if wnode:
				wnode.mesh = _meshes[lod]
				wnode.set_instance_shader_parameter("face_rect", Vector4(c.s0, c.t0, 1.0 / CHUNKS_PER_FACE, skirt))
				wnode.set_instance_shader_parameter("lod_info", lod_info)
	Perf.since(&"terrain.lod", t0)
	if switched > 0:
		Perf.event("lod %d" % switched)


## Bounding box, center direction, angular radius and peak height of a chunk.
func _chunk_bounds(face: int, s0: float, t0: float, size: float) -> Dictionary:
	var hmin := INF
	var hmax := -INF
	var dirs: Array[Vector3] = []
	var steps := 8
	for j in steps + 1:
		for i in steps + 1:
			var d := PlanetData.cube_dir(face, s0 + size * i / steps, t0 + size * j / steps).normalized()
			var h := data.height_at(d)
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
			dirs.append(d)
	hmin -= 12.0  # skirts and sampling slack
	hmax += 40.0  # room for land raised at runtime (uplift, volcanoes, lava)
	var center := PlanetData.cube_dir(face, s0 + size * 0.5, t0 + size * 0.5).normalized()
	var angle := 0.0
	var aabb := AABB(center * (data.radius + hmin), Vector3.ZERO)
	for d in dirs:
		angle = maxf(angle, center.angle_to(d))
		aabb = aabb.expand(d * (data.radius + hmin)).expand(d * (data.radius + hmax))
	return {aabb = aabb, dir = center, angle = angle, hmax = hmax}


## A (quads+1)^2 grid over [0,1]^2 in UV, plus a skirt ring flagged by COLOR.r = 1.
static func _grid_mesh(quads: int) -> ArrayMesh:
	var n := quads + 1
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for j in n:
		for i in n:
			uvs.append(Vector2(float(i) / quads, float(j) / quads))
			colors.append(Color(0, 0, 0))
	# Skirt vertices: the border loop again, pushed down in the shader.
	var border: Array[int] = []
	for i in n: border.append(i)                        # top row, left to right
	for j in range(1, n): border.append(j * n + quads)  # right column, downward
	for i in range(quads - 1, -1, -1): border.append(quads * n + i)  # bottom row, right to left
	for j in range(quads - 1, 0, -1): border.append(j * n)          # left column, upward
	var skirt_start := uvs.size()
	for b in border:
		uvs.append(uvs[b])
		colors.append(Color(1, 0, 0))
	for j in quads:
		for i in quads:
			var a := j * n + i
			var b := a + 1
			var c := a + n
			var d := c + 1
			idx.append_array([a, b, c, b, d, c])
	var count := border.size()
	for k in count:
		var top0 := border[k]
		var top1 := border[(k + 1) % count]
		var bot0 := skirt_start + k
		var bot1 := skirt_start + (k + 1) % count
		# Both windings: skirts only fill cracks, whichever side they are seen from.
		idx.append_array([top0, bot0, top1, top1, bot0, bot1, top0, top1, bot0, top1, bot1, bot0])
	verts.resize(uvs.size())
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
