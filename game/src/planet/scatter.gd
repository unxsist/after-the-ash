class_name Scatter
extends Node3D
## Places vegetation, rocks and ash crystals over the planet with one MultiMesh per kind per region,
## driven by the surface state (life, ash, crystals, slope, height). Assets come from
## assets/models/catalog.json: each entry's scene holds a MeshInstance3D with final materials.
##
## Per-instance custom data (INSTANCE_CUSTOM): x = variation seed, y = ash dusting (0 = clean).

const CATALOG := "res://assets/models/catalog.json"
## Regions: the sphere is split along cube faces into REGIONS x REGIONS tiles per face, so distant
## tiles can be culled and faded with visibility ranges.
const REGIONS := PlanetData.REGIONS
## Catalog entries left out of the world (the stacked-slab cliff read as a pile of books).
const SKIP: Array[String] = ["rock_cliff"]

var data: PlanetData
## Multiplies every kind's density_hint (instances per square meter in catalog.json).
var density_scale := 1.0

var _kinds: Array[Dictionary] = []


func setup(planet_data: PlanetData) -> void:
	data = planet_data
	if not FileAccess.file_exists(CATALOG):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if typeof(parsed) != TYPE_ARRAY:
		push_warning("scatter: catalog.json is not an array")
		return
	for entry in parsed:
		if String(entry.get("id", "")) in SKIP:
			continue
		var kind := _load_kind(entry)
		if not kind.is_empty():
			_kinds.append(kind)
	var t := Time.get_ticks_msec()
	var total := 0
	for face in 6:
		for ry in REGIONS:
			for rx in REGIONS:
				total += _populate_region(face, rx, ry)
	print("scatter: %d instances of %d kinds in %d ms" % [total, _kinds.size(), Time.get_ticks_msec() - t])


func _load_kind(entry: Dictionary) -> Dictionary:
	var scene_path := String(entry.get("scene", ""))
	if not ResourceLoader.exists(scene_path):
		push_warning("scatter: missing scene " + scene_path)
		return {}
	var root := (load(scene_path) as PackedScene).instantiate()
	var mi := _find_mesh(root)
	if mi == null:
		root.free()
		return {}
	# MultiMeshInstance3D has no per-surface overrides: bake the active materials into a mesh copy.
	var baked: Mesh = mi.mesh.duplicate()
	for i in baked.get_surface_count():
		var mat := mi.get_active_material(i)
		if mat:
			baked.surface_set_material(i, mat)
	# Bake the node's local transform (scale, offset) so instances can use plain transforms.
	var local := Transform3D.IDENTITY
	var n: Node = mi
	while n != root and n is Node3D:
		local = (n as Node3D).transform * local
		n = n.get_parent()
	if root is Node3D and mi != root:
		local = (root as Node3D).transform * local
	var mesh: Mesh = baked
	var shadow := mi.cast_shadow
	root.free()
	var category := String(entry.get("category", "bloom"))
	var height := float(entry.get("height_m", 2.0))
	# Scale range from the notes ("Scale 0.75-1.0"), else a default.
	var scale_min := 0.8
	var scale_max := 1.15
	var re := RegEx.create_from_string("Scale ([0-9.]+)\\s*-\\s*([0-9.]+)")
	var m := re.search(String(entry.get("notes", "")))
	if m:
		scale_min = float(m.get_string(1))
		scale_max = float(m.get_string(2))
	if height < 1.0:
		shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return {
		id = String(entry.get("id", scene_path.get_file())),
		mesh = mesh, local = local, shadow = shadow,
		category = category,
		height = height,
		radius = float(entry.get("radius_m", 1.0)),
		density = float(entry.get("density_hint", 1.0)),
		slope_max = deg_to_rad(float(entry.get("slope_max_deg", 30.0))),
		# Small things fade out sooner than big ones.
		view_range = clampf(height * 45.0, 80.0, 650.0),
		scale_min = scale_min,
		scale_max = scale_max,
		# Trees and crystals stand upright; rocks, bushes and ground cover follow the slope.
		follow_slope = category == "rock" or height < 2.5,
	}


static func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		return n
	for c in n.get_children():
		var found := _find_mesh(c)
		if found:
			return found
	return null


func _populate_region(face: int, rx: int, ry: int) -> int:
	var size := 1.0 / REGIONS
	var s0 := rx * size
	var t0 := ry * size
	var center := PlanetData.cube_dir(face, s0 + size * 0.5, t0 + size * 0.5).normalized()
	# Approximate area of this tile on the sphere (m^2).
	var c00 := PlanetData.cube_dir(face, s0, t0).normalized()
	var c11 := PlanetData.cube_dir(face, s0 + size, t0 + size).normalized()
	var diag := c00.angle_to(c11) * data.radius
	var area := diag * diag * 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([face, rx, ry, int(data.seed)])
	# What grows here at all? Probe a grid so whole kinds can be skipped (most tiles have no life).
	var max_life := 0.0
	var max_crystal := 0.0
	var max_ash := 0.0
	var land := 0.0
	var probes := 12
	for j in probes:
		for i in probes:
			var d := PlanetData.cube_dir(face, s0 + size * (i + 0.5) / probes, t0 + size * (j + 0.5) / probes).normalized()
			var su := data.surface_at(d)
			max_life = maxf(max_life, su.g)
			max_crystal = maxf(max_crystal, su.a)
			max_ash = maxf(max_ash, su.r)
			if data.height_at(d) > 0.6:
				land += 1.0 / (probes * probes)
	if land <= 0.0:
		return 0
	var count := 0
	for kind in _kinds:
		var cat: String = kind.category
		var id: String = kind.id
		if cat == "bloom" and max_life < 0.3:
			continue
		if cat == "ash" and id.contains("crystal") and max_crystal < 0.2:
			continue
		if cat == "ash" and not id.contains("crystal") and max_ash < 0.75:
			continue
		var kd: float = kind.density
		var tries := int(area * land * kd * density_scale)
		var xforms: Array[Transform3D] = []
		var customs: Array[Color] = []
		for i in tries:
			var s := s0 + rng.randf() * size
			var t := t0 + rng.randf() * size
			var dir := PlanetData.cube_dir(face, s, t).normalized()
			var placed := _accept(kind, dir, rng)
			if placed.is_empty():
				continue
			xforms.append(placed.xform)
			customs.append(Color(rng.randf(), placed.dust, 0.0, 0.0))
		if xforms.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = kind.mesh
		mm.instance_count = xforms.size()
		for i in xforms.size():
			mm.set_instance_transform(i, xforms[i])
			mm.set_instance_custom_data(i, customs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%d_%d_%d" % [kind.id, face, rx, ry]
		mmi.multimesh = mm
		mmi.cast_shadow = kind.shadow
		mmi.visibility_range_end = kind.view_range
		mmi.visibility_range_end_margin = kind.view_range * 0.15
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi)
		count += xforms.size()
	return count


## Decides whether a kind grows at a spot; returns {xform, dust} or {}.
func _accept(kind: Dictionary, dir: Vector3, rng: RandomNumberGenerator) -> Dictionary:
	var h := data.height_at(dir)
	if h < 0.6:
		return {}
	var surf := data.surface_at(dir)
	var ash := surf.r
	var life := surf.g
	var crystal := surf.a
	var chance := 0.0
	var dust := 0.0
	match kind.category:
		"bloom":
			chance = smoothstep(0.3, 0.8, life)
			dust = clampf(ash * 1.3 - life * 0.4, 0.0, 1.0)
		"ash":
			if kind.id.contains("crystal"):
				chance = smoothstep(0.2, 0.7, crystal) * 0.9
			else:
				chance = smoothstep(0.75, 0.95, ash) * 0.35
		"rock":
			chance = 0.5
			dust = ash
	if rng.randf() >= chance:
		return {}
	# Slope from neighbouring heights.
	var e := 1.2 / data.radius
	var t := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := dir.cross(t)
	var dx := data.height_at((dir + t * e).normalized()) - data.height_at((dir - t * e).normalized())
	var dy := data.height_at((dir + b * e).normalized()) - data.height_at((dir - b * e).normalized())
	var slope := atan(Vector2(dx, dy).length() / 2.4)
	if slope > kind.slope_max:
		return {}
	if kind.category == "rock":
		# Big rocks belong on steep ground; on flats only the small ones lie about.
		var big: bool = kind.height > 2.5
		var steep := smoothstep(0.35, 0.7, slope)
		if rng.randf() > (steep * 0.8 if big else 0.25 + steep * 0.6):
			return {}
	var up := dir
	if kind.follow_slope:
		var n := (up - (t * dx + b * dy) / 2.4).normalized()
		up = up.slerp(n, 0.8)
	var fwd := up.cross(t.rotated(up, rng.randf() * TAU)).normalized()
	var basis := Basis(fwd.cross(up).normalized(), up, fwd)
	var sc := rng.randf_range(kind.scale_min, kind.scale_max)
	basis = basis.scaled(Vector3.ONE * sc)
	# Assets extend ~0.4 m below their origin, so the origin goes at ground height (a touch lower on slopes).
	var radius: float = kind.radius
	var local: Transform3D = kind.local
	var sink := 0.05 + radius * sin(slope) * (0.35 if kind.category == "rock" else 0.0 if kind.follow_slope else 0.25)
	var pos: Vector3 = dir * (data.radius + h - sink)
	return {xform = Transform3D(basis, pos) * local, dust = dust}
