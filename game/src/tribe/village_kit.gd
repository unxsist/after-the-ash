class_name VillageKit
extends RefCounted
## The Bloom village's building kit: meshes from assets/models/village/*.glb (built by
## art/blender/village/), their materials (one per material slot name, shared by every asset), and
## the anchors baked next to them in kit.json (doors, lanterns, chimneys, prayer spots...).
##
## Materials are shared: Village drives the glow of lanterns, interiors and embers on them.

const MODELS := "res://assets/models/village/"
const TEX := "res://assets/textures/village/"
const VEG := "res://assets/textures/vegetation/"
const BLOOM_MATS := "res://assets/models/bloom/materials/"
const VILLAGE_SHADER := preload("res://shaders/village/village.gdshader")
const CLOTH_SHADER := preload("res://shaders/village/village_cloth.gdshader")
const FOLIAGE_SHADER := preload("res://shaders/foliage.gdshader")

## Warm firelight colour shared by lanterns, interiors and the fire (a golden amber: the first pass's
## deep orange flooded everything at eye level).
const FIRE_COLOR := Color(1.0, 0.63, 0.33)

static var _shared: VillageKit

var materials := {}
var meta := {}
var _meshes := {}
var _veg := {}
var _warming := {}  # glb path -> true while loading on a worker thread


static func get_kit() -> VillageKit:
	if _shared == null:
		_shared = VillageKit.new()
	return _shared


func _init() -> void:
	_build_materials()
	var path := MODELS + "kit.json"
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if typeof(parsed) == TYPE_DICTIONARY:
			meta = parsed


## Anchors and sizes of an asset (Godot coordinates, metres; see the Blender scripts).
func info(id: String) -> Dictionary:
	return meta.get(id, {})


## Starts loading every kit model on worker threads (call before building; mesh() then waits only
## for the one it needs).
func warm() -> void:
	for id: String in meta:
		var path := MODELS + id + ".glb"
		if not _meshes.has(id) and not _warming.has(path) and ResourceLoader.exists(path):
			if ResourceLoader.load_threaded_request(path, "PackedScene", true) == OK:
				_warming[path] = true


## The asset's mesh with the kit materials on its surfaces (cached).
func mesh(id: String) -> ArrayMesh:
	if _meshes.has(id):
		return _meshes[id]
	var path := MODELS + id + ".glb"
	if not ResourceLoader.exists(path):
		push_warning("village kit: missing " + path)
		return null
	var t0 := Time.get_ticks_usec()
	var packed: PackedScene
	if _warming.has(path):
		_warming.erase(path)
		packed = ResourceLoader.load_threaded_get(path) as PackedScene
	if packed == null:
		packed = load(path) as PackedScene
	var scene: Node = packed.instantiate()
	var mi := _find_mesh(scene)
	var m: ArrayMesh = mi.mesh.duplicate() if mi else null
	scene.free()
	if m == null:
		return null
	var names: Array = info(id).get("surfaces", [])
	if names.size() != m.get_surface_count():
		push_warning("village kit: %s has %d surfaces, kit.json lists %d" % [id, m.get_surface_count(), names.size()])
	for s in mini(names.size(), m.get_surface_count()):
		var key: String = names[s]
		if materials.has(key):
			m.surface_set_material(s, materials[key])
		else:
			push_warning("village kit: no material for '%s' in %s" % [key, id])
	_meshes[id] = m
	print("village kit: %s loaded in %.1f ms" % [id, (Time.get_ticks_usec() - t0) / 1000.0])
	return m


## premium buildings: the near mesh ends and the far mesh begins here (camera to building, metres). A hard switch, on
## purpose: the engine's visibility fade draws a fading instance in the alpha pass, with no depth writes, and a whole
## house then shows its inside through its roof. At 20 px per metre the far mesh looks like the near one.
const FAR_AT := 80.0


static func m_aabb(m: Mesh) -> AABB:
	return m.get_aabb() if m else AABB()


## Gives a building's node its far mesh (`<id>_far` in kit.json), if it has one, as a child that takes over at FAR_AT.
func add_far(mi: MeshInstance3D, id: String) -> void:
	if not meta.has(id + "_far"):
		return
	var far_mesh := mesh(id + "_far")
	if far_mesh == null:
		return
	var view_end := mi.visibility_range_end  # premium props: a small prop's far mesh keeps the range it had
	# (the import's automatic LODs collapse the mound under the straw cards: this mesh doesn't live far enough to want them)
	mi.lod_bias = 32.0
	# (visibility ranges measure to the centre of the AABB: with one box for both, one takes over exactly where the other ends. Their own boxes left a gap where a house vanished)
	var box := m_aabb(mi.mesh).merge(m_aabb(far_mesh))
	mi.custom_aabb = box
	var at := float(Shot.arg("far-at", FAR_AT))  # (dev: --far-at=1 shows every far mesh, --far-at=9000 none)
	mi.visibility_range_end = at
	mi.visibility_range_end_margin = 0.0
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	var far := MeshInstance3D.new()
	far.name = "far"
	far.mesh = far_mesh
	far.set_instance_shader_parameter("variant", mi.get_instance_shader_parameter("variant"))
	far.lod_bias = 8.0
	far.custom_aabb = box
	far.visibility_range_begin = at
	far.visibility_range_begin_margin = 0.0
	far.visibility_range_end = view_end
	far.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	mi.add_child(far)


## A Bloom vegetation model (res://assets/models/bloom/<id>.tscn, as Scatter uses them) with its
## materials and node transform baked in, for the village's own planting: [mesh, local Transform3D].
func veg(id: String) -> Array:
	if _veg.has(id):
		return _veg[id]
	var path := "res://assets/models/bloom/%s.tscn" % id
	if not ResourceLoader.exists(path):
		push_warning("village kit: missing " + path)
		return []
	var root := (load(path) as PackedScene).instantiate()
	var mi := _find_mesh(root)
	var out: Array = []
	if mi:
		var baked: Mesh = mi.mesh.duplicate()
		for i in baked.get_surface_count():
			var mat := mi.get_active_material(i)
			if mat:
				baked.surface_set_material(i, mat)
		var local := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			local = (n as Node3D).transform * local
			n = n.get_parent()
		if root is Node3D and mi != root:
			local = (root as Node3D).transform * local
		out = [baked, local]
	root.free()
	_veg[id] = out
	return out


## Sets the village's light: lanterns and interiors glow with `glow` (0..1), embers with `embers`.
func set_glow(glow: float, embers: float) -> void:
	# (M8 world: lanterns from 3.2: at the night exposure of 2.1 they bleached to white bulbs under AgX.)
	(materials.gourd as ShaderMaterial).set_shader_parameter("emit_energy", 2.5 * glow)
	(materials.pa_carved as ShaderMaterial).set_shader_parameter("emit_energy", 2.5 * glow)  # premium props
	(materials.pa_totem as ShaderMaterial).set_shader_parameter("emit_energy", 2.5 * glow)
	(materials.pa_wood as ShaderMaterial).set_shader_parameter("emit_energy", 2.5 * glow)
	(materials.pa_gate as ShaderMaterial).set_shader_parameter("emit_energy", 2.5 * glow)
	(materials.interior as ShaderMaterial).set_shader_parameter("emit_energy", 2.6 * glow)
	(materials.ember as ShaderMaterial).set_shader_parameter("emit_energy", 1.5 * embers)


static func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var m := _find_mesh(c)
		if m:
			return m
	return null


func _tex(file: String) -> Texture2D:
	return load(file) if ResourceLoader.exists(file) else null


func _surface(albedo: String, params := {}, shader: Shader = VILLAGE_SHADER) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	if albedo != "":
		var a := _tex(albedo + ".png")
		m.set_shader_parameter("albedo_tex", a)
		var n := _tex(albedo + "_n.png")
		if n:
			m.set_shader_parameter("normal_tex", n)
			m.set_shader_parameter("has_normal", true)
	for k in params:
		m.set_shader_parameter(k, params[k])
	return m


func _foliage(texture: String, params := {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FOLIAGE_SHADER
	m.set_shader_parameter("albedo_tex", _tex(texture))
	for k in params:
		m.set_shader_parameter(k, params[k])
	return m


func _bloom(file: String) -> Material:
	var path := BLOOM_MATS + file + ".tres"
	return load(path) if ResourceLoader.exists(path) else null


## M8 world: the sacred tree's leaves (only it uses this slot): fresh light green among the blossom, and evergreen with
## its blossom through autumn and winter: the village's heart stays alive when the land sleeps.
func _sacred_leaves() -> Material:
	var src := _bloom("leaves_broad_a")
	if src == null:
		return null
	var m := src.duplicate() as ShaderMaterial
	m.set_shader_parameter("tint", Color(0.98, 1.02, 0.82))  # (from 1.18, 1.24, 0.92: lime patches over the blossom)
	m.set_shader_parameter("ambient_strength", 1.25)
	m.set_shader_parameter("deciduous", 0.0)
	return m


## M8 world: the blossom on the sacred tree stays through the year (the same material drops its petals on wild trees).
func _sacred_blossom() -> Material:
	var src := _bloom("leaves_blossom")
	if src == null:
		return null
	var m := src.duplicate() as ShaderMaterial
	m.set_shader_parameter("deciduous", 0.0)
	return m


func _build_materials() -> void:
	var fire := FIRE_COLOR
	materials = {
		# Daub: the GPT clay is orange; pull it toward the concept's warm tan and cream.
		"daub": _surface(TEX + "village_daub_wall", {uv_scale = 0.5, saturation = 0.95, brightness = 1.02,
			tint = Color(1.12, 1.0, 0.8), roughness_value = 0.95, normal_strength = 1.0, hue_variation = 0.14}),
		"wattle": _surface(TEX + "village_wattle", {uv_scale = 1.1, roughness_value = 0.9, normal_strength = 1.2,
			saturation = 0.85}),
		# M8 world: hand-hewn timber (GPT image), no longer tree bark on every post and beam.
		"wood": _surface(TEX + "village_timber", {uv_scale = 1.2, uv_scale2 = Vector2(1.0, 0.6),
			tint = Color(0.92, 0.86, 0.8), roughness_value = 0.82, saturation = 0.92, normal_strength = 1.1}),
		"carved": _surface(TEX + "village_wood_carved", {uv_scale = 2.4, roughness_value = 0.8,
			normal_strength = 1.3, tint = Color(1.05, 0.98, 0.9)}),
		# Living roofs: sunlit dry meadow and straw tones, far warmer than the wild trees' greens, so
		# the huts read as roofs from the god camera.
		"roof": _surface(TEX + "village_living_roof", {uv_scale = 0.62, roughness_value = 0.95,
			normal_strength = 1.0, saturation = 0.85, brightness = 1.12, tint = Color(1.18, 1.08, 0.74),
			hue_variation = 0.18, seasonal = 1.0}),
		"roof_grass": _foliage(VEG + "grass_clump.png", {tint = Color(0.98, 0.9, 0.55), wind_bend = 0.12,
			flutter = 0.02, alpha_cut = 0.4, translucency = 0.7, translucency_color = Color(0.85, 0.75, 0.3)}),
		"thatch": _surface(TEX + "village_thatch", {uv_scale = 1.0, uv_scale2 = Vector2(1.0, 1.0),
			roughness_value = 0.95, normal_strength = 1.2, saturation = 0.92, brightness = 1.08, tint = Color(1.0, 0.98, 0.92)}),
		"stone": _surface(VEG + "rock_surface", {triplanar = 1.4, roughness_value = 0.85,
			moss_tex = _tex(VEG + "moss_surface.png"), moss_amount = 0.45, tint = Color(1.0, 0.97, 0.92)}),
		# M8 world: lighter and warmer (the platforms read as near-black drums from the player's cameras), moss in the
		# upper courses. The moss_amount path needs the world-up normal, and faces lean back only a little: mostly tops.
		"stonewall": _surface(TEX + "village_stone_wall", {uv_scale = 0.5, roughness_value = 0.9, normal_strength = 1.2, brightness = 1.4,
			hue_variation = 0.1, moss_tex = _tex(VEG + "moss_surface.png"), moss_amount = 0.16}),  # (from 0.5: the steps read as green ramps)
		"carved_stone": _surface(TEX + "village_carved_stone", {uv_scale = 1.0, roughness_value = 0.85,
			normal_strength = 1.3, saturation = 0.85}),
		"cloth": _surface(TEX + "village_banners", {cells = 4.0, sway = 0.12, flutter = 0.03,
			roughness_value = 0.95, specular_value = 0.2, hue_variation = 0.04}, CLOTH_SHADER),
		"ribbon": _surface(TEX + "village_cloth", {uv_scale = 1.4, sway = 0.35, flutter = 0.05,
			roughness_value = 0.9, specular_value = 0.2, saturation = 0.6, brightness = 1.15}, CLOTH_SHADER),
		# (props wave 2: a dried, mottled gourd skin (art/inbox/props_r2_gourd_dried), not wood tinted orange: the door lanterns were clean orange by day; the texture is lifted (0.7x + 0.3) so its mottling drives the lit glow, and brightness takes it back down by day)
		"gourd": _surface(TEX + "village_gourd", {uv_scale2 = Vector2(2.0, 2.5), tint = Color(0.94, 0.86, 0.74),
			saturation = 0.85, brightness = 0.62, roughness_value = 0.75, specular_value = 0.3, emit_mode = 1, emit_color = fire,
			sway = 0.06}),
		"rope": _surface(TEX + "village_thatch", {uv_scale = 3.0, tint = Color(0.85, 0.75, 0.55)}),
		"interior": _surface(TEX + "village_daub", {uv_scale = 0.7, saturation = 0.4, brightness = 0.6,  # (M8 world: from 0.35: a black drum inside a house being built)
			emit_mode = 2, emit_color = fire, ambient_strength = 0.5}),
		"logend": _surface(TEX + "village_thatch", {uv_scale = 0.5, saturation = 0.45, brightness = 1.25,
			tint = Color(1.0, 0.86, 0.66), roughness_value = 0.9}),
		"ember": _surface(VEG + "bark_broadleaf", {uv_scale = 2.0, brightness = 0.22, saturation = 0.3,
			emit_mode = 3, emit_color = Color(1.0, 0.36, 0.08), roughness_value = 1.0}),
		"earth": _surface(TEX + "village_yard", {uv_scale = 0.4, roughness_value = 1.0, brightness = 0.82}),  # (M8 world)
		"clay": _surface(TEX + "village_daub", {uv_scale = 1.5, saturation = 0.7, tint = Color(0.8, 0.56, 0.44),  # (M8 world: from 0.86, 0.5, 0.34: the chimney pots read as red dots)
			roughness_value = 0.75, specular_value = 0.4}),
		"water": _surface("", {tint = Color(0.12, 0.2, 0.2), roughness_value = 0.05, specular_value = 0.9,
			ambient_strength = 0.6}),
		"totem": _surface(TEX + "village_totem", {roughness_value = 0.8, normal_strength = 1.3}),
		# Platform tops (Village terraces): turf round the huts, trodden earth, tilled fields.
		"terrace_turf": _surface(TEX + "village_meadow", {uv_scale = 0.36, roughness_value = 0.95,
			tint = Color(0.93, 1.0, 0.8), saturation = 0.98, normal_strength = 0.8, seasonal = 1.0}),
		# (M8 world: the old dirt was a strong red-brown: from the god camera an empty plot read as a terracotta plate.)
		"terrace_earth": _surface(TEX + "village_yard", {uv_scale = 0.33, roughness_value = 0.95,
			saturation = 1.0, brightness = 1.0, tint = Color(1.0, 0.98, 0.94)}),
		# The plaza: one round GPT-image floor (hearth ash, dance-worn earth, a flagstone ring) centred on
		# the fire; its circle spans the platform (Village.TERRACE.fire_ring, metres from the centre).
		"terrace_plaza": _surface(TEX + "village_plaza", {uv_scale = 0.96 / (2.0 * 6.3),
			uv_offset = Vector2(0.5, 0.5), roughness_value = 0.95, normal_strength = 1.0, hue_variation = 0.0,
			saturation = 0.62, brightness = 1.16, tint = Color(1.06, 1.02, 0.94)}),  # (M8 world: from 0.8, 1.12)
		"shrine_floor": _surface(TEX + "village_shrine_floor", {roughness_value = 0.8, normal_strength = 1.1,
			hue_variation = 0.0}),
		"terrace_tilled": _surface(TEX + "village_tilled", {uv_scale = 0.5, roughness_value = 1.0,
			normal_strength = 1.3}),
		"grass": _bloom("grass"),
		"flowers": _bloom("flowers"),
		"ivy": _bloom("leaves_bush"),
		"leaves": _sacred_leaves(),
		"blossom": _sacred_blossom(),
		"bark": _bloom("bark_broadleaf"),
		"herbs": _foliage(VEG + "fern_frond.png", {tint = Color(0.78, 0.82, 0.55), wind_bend = 0.05,
			flutter = 0.03, alpha_cut = 0.4, translucency = 0.6, dry_color = Color(0.85, 0.75, 0.45)}),
		"crop": _foliage(TEX + "village_crops.png", {wind_bend = 0.18, flutter = 0.04, alpha_cut = 0.42,
			translucency = 1.0, hue_variation = 0.1}),
		# Village v2: painted pots (a four-design wrap atlas), daub with the painted Bloom frieze, the
		# straw roll's cut ends, woven reed, a carved trim sheet (four bands), striped canopy linen.
		"pottery": _surface(TEX + "village_pottery", {roughness_value = 0.62, specular_value = 0.35,
			normal_strength = 0.7, hue_variation = 0.08, saturation = 0.95}),
		"daub_painted": _surface(TEX + "village_daub_painted", {saturation = 0.82, brightness = 1.06,
			tint = Color(1.04, 1.0, 0.92), roughness_value = 0.95, normal_strength = 1.0, hue_variation = 0.12}),
		"thatch_rim": _surface(TEX + "village_thatch_rim", {roughness_value = 0.95, normal_strength = 1.4,
			tint = Color(1.08, 0.98, 0.8)}),
		"reed": _surface(TEX + "village_reed_mat", {roughness_value = 0.9, normal_strength = 1.1,
			hue_variation = 0.1}),
		"trim": _surface(TEX + "village_carved_trim", {roughness_value = 0.8, normal_strength = 1.5,
			tint = Color(1.08, 1.0, 0.92)}),
		# (opaque, two back-to-back layers in the models: the two-sided cloth shader self-shadows on
		# cloth lying face-up to the sun)
		"canopy": _surface(TEX + "village_canopy", {uv_scale = 0.66, sway = 0.2, roughness_value = 0.95,
			specular_value = 0.2, hue_variation = 0.05, tint = Color(1.12, 1.02, 0.84)}),  # premium buildings w2: the worn awning linen read grey under the sky light
		# Drying bundles (lavender, sage, garlic, chili) and the meadow's clumps (tall grass, daisies,
		# buttercups, lupins): card atlases on the foliage shader.
		"herbs_dry": _foliage(TEX + "village_herbs.png", {wind_bend = 0.06, flutter = 0.02, alpha_cut = 0.4,
			translucency = 0.4, translucency_color = Color(0.7, 0.6, 0.4), hue_variation = 0.06,
			card_variation = 0.05}),
		"meadow": _foliage(TEX + "village_wildflowers.png", {wind_bend = 0.24, flutter = 0.05, alpha_cut = 0.36,
			translucency = 0.9, translucency_color = Color(0.7, 0.75, 0.3), hue_variation = 0.1,
			tint = Color(0.95, 1.04, 0.86)}),
		# premium buildings: one trim sheet for the hut's thatch, timber and stone bands (u along the strip), the turf of the living roofs.
		"hut_trim": _surface(TEX + "village_hut_trim", {roughness_value = 0.92, normal_strength = 1.3, hue_variation = 0.06, saturation = 0.86, brightness = 1.06, tint = Color(1.0, 1.0, 0.94)}),
		"turf": _surface(TEX + "village_turf", {uv_scale = 0.4, roughness_value = 0.96, normal_strength = 0.4, hue_variation = 0.08, seasonal = 1.0, saturation = 0.84, brightness = 1.7, tint = Color(1.03, 1.0, 0.8)}),
		"daub_panels": _surface(TEX + "village_daub_panels", {saturation = 0.9, brightness = 1.14, tint = Color(1.05, 1.0, 0.86), roughness_value = 0.95, normal_strength = 0.42, hue_variation = 0.06}),
		"fieldstone": _surface(VEG + "rock_surface", {triplanar = 1.1, roughness_value = 0.88, moss_tex = _tex(VEG + "moss_surface.png"), moss_amount = 0.5,
			tint = Color(1.32, 1.2, 1.02), hue_variation = 0.12}),
		"hut_cards": _foliage(TEX + "village_hut_cards.png", {wind_bend = 0.08, flutter = 0.02, alpha_cut = 0.38, translucency = 0.75,
			translucency_color = Color(0.8, 0.72, 0.3), hue_variation = 0.06, card_variation = 0.32, ambient_strength = 1.0, near_fade_end = 0.0, no_card_shadow = true,
			alpha_mip_scale = PackedFloat32Array([1.0, 0.963, 0.996, 1.014, 1.065, 1.068, 1.261, 1.158, 1.166, 1.427, 1.114, 1.114])}),
		# premium buildings: the combed straw swaths of the roof (hair cards on the foliage shader, almost no wind), the door's linen.
		"hut_straw": _foliage(TEX + "village_hut_straw.png", {wind_bend = 0.012, flutter = 0.004, alpha_cut = 0.34, translucency = 0.5,
			translucency_color = Color(0.9, 0.66, 0.26), hue_variation = 0.04, card_variation = 0.3, ambient_strength = 1.0, wrap = 0.45, no_card_shadow = true, near_fade_end = 0.0,
			alpha_mip_scale = PackedFloat32Array([1.0, 0.91, 0.914, 0.909, 0.902, 0.801, 0.759, 1.059, 1.007, 0.904, 0.904, 0.904]), dry_color = Color(0.86, 0.66, 0.34), tint = Color(1.05, 0.96, 0.8)}),
		"curtain": _surface(TEX + "village_curtain", {sway = 0.1, flutter = 0.02, roughness_value = 0.95, specular_value = 0.2, hue_variation = 0.03}, CLOTH_SHADER),
		# premium props: the pottery set and baskets on one baked atlas page; totems and lantern posts on another (ORM.b is the glow,
		# so a lantern is one draw). art/blender/village/pa_pottery.py, pa_carved.py.
		"pa_pottery": _surface(TEX + "pa_pottery", {orm_tex = _tex(TEX + "pa_pottery_orm.png"), has_orm = true, specular_value = 0.45,
			hue_variation = 0.05}),
		"pa_flowers": _foliage(TEX + "pa_flowers.png", {wind_bend = 0.05, flutter = 0.03, alpha_cut = 0.4, translucency = 0.6,
			translucency_color = Color(0.8, 0.7, 0.45), hue_variation = 0.06, card_variation = 0.06}),  # premium props: the heaps in baskets, on offering stones
		"pa_contact": _surface("", {}, preload("res://shaders/village/contact_shadow.gdshader")),  # premium props: the dark ring round a prop's foot
		"pa_carved": _surface(TEX + "pa_carved", {orm_tex = _tex(TEX + "pa_carved_orm.png"), has_orm = true, specular_value = 0.3,
			hue_variation = 0.04, emit_mode = 1, emit_color = fire, sway = 0.06}),
		"pa_wood": _surface(TEX + "pa_wood", {orm_tex = _tex(TEX + "pa_wood_orm.png"), has_orm = true, specular_value = 0.25,
			hue_variation = 0.04, emit_mode = 1, emit_color = fire, sway = 0.06}),  # premium props: posts, seats, the hearth, the string lanterns (pa_wood.py)
		"pa_gate": _surface(TEX + "pa_gate", {orm_tex = _tex(TEX + "pa_gate_orm.png"), has_orm = true, specular_value = 0.25, hue_variation = 0.02, emit_mode = 1, emit_color = fire, sway = 0.06}),  # premium props: the gate and build totems (pa_gate_totems.py)
		"pa_totem": _surface(TEX + "pa_totem", {orm_tex = _tex(TEX + "pa_totem_orm.png"), has_orm = true, specular_value = 0.25,
			hue_variation = 0.02, emit_mode = 1, emit_color = fire, sway = 0.06}),  # premium props: the prayer totem's own page (pa_totem.py)
	}
	# The water material needs a white albedo texture to tint (no texture -> white default).
	set_glow(0.0, 0.25)
