class_name HeroineLooks
extends RefCounted
## The heroine's materials: one ShaderMaterial per material slot of heroine.glb (matched by the
## glTF material names): her Meshy body ("liora"), the cards over its hair ("liora_hair") and her staff's wood, carving, leather, leaf, amber and ember.
## Shared between instances; tweak values here.

const TEX := "res://assets/textures/heroine/"
const SH := "res://shaders/heroine/"

static var _cache := {}


static func materials() -> Dictionary:
	if not _cache.is_empty():
		return _cache
	var cloth := func(params: Dictionary) -> ShaderMaterial:
		return _mat("heroine_cloth", params)
	_cache = {
		# Since 2026-11-07 her body is the Meshy model (art/blender/heroine/meshy_liora.py): one material, its own maps.
		# lid_color is the skin above her eyes (meshy_face_liora.py prints it).
		"liora": _mat("heroine_meshy", {
			albedo_tex = _t("liora_albedo"), normal_tex = _t("liora_normal"), mask_tex = _t("liora_mask"),
			face_map = _t("liora_face"), braid_tex = _t("liora_braid"), strands_tex = _t("hair_strands"),
			lid_color = Color(0.66, 0.47, 0.35), saturation = 0.96,
			rim_strength = 0.3, far_lift = 0.7,
		}),
		# The 2026-11-07 polish: alpha-cut locks over her Meshy hair strips (meshy_hair_liora.py, liora_hair_cards.png).
		"liora_hair": _mat("heroine_meshy_hair", {
			hair_tex = _t("liora_hair_cards"), flutter = 0.012, rim_strength = 0.25, far_lift = 0.7,
		}),
		"leather": cloth.call({
			albedo_tex = _t("leather"), normal_tex = _t("leather_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.62, 0.51, 0.44), normal_depth = 1.2, roughness = 0.6, specular = 0.4, sheen = 0.2,
			flutter = 0.02, rim_strength = 0.3,
		}),
		"wrap": cloth.call({
			albedo_tex = _t("bracer"), normal_tex = _t("bracer_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.8, 0.74, 0.68), normal_depth = 1.3, roughness = 0.62, specular = 0.3, sheen = 0.15,
			flutter = 0.0, rim_strength = 0.3,
		}),
		"carving": cloth.call({
			albedo_tex = _t("wood_carving"), normal_tex = _t("wood_carving_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.63, 0.63, 0.57), normal_depth = 1.8, roughness = 0.46, specular = 0.35, sheen = 0.1,
			wrap = 0.15, flutter = 0.0, rim_strength = 0.3,
		}),
		"wood": cloth.call({
			albedo_tex = _t("wood2"), normal_tex = _t("wood2_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.63, 0.63, 0.57), normal_depth = 1.4, roughness = 0.5, specular = 0.35, sheen = 0.1,
			wrap = 0.15, flutter = 0.0, rim_strength = 0.3,
		}),
		"leaf": _mat("heroine_leaf", {kit_tex = _t("kit"), flutter = 0.015, rim_strength = 0.2}),
		"amber": _mat("heroine_amber", {amber = Color(0.8, 0.46, 0.12), deep = Color(0.4, 0.15, 0.04), flutter = 0.02, rim_strength = 0.15}),
		"ember": _mat("heroine_ember", {energy = 6.0, rim_strength = 0.0}),
	}
	return _cache


## Her body's material: `blink` (the heroine's blinking and the opening's waking eyes) lives here.
static func face() -> ShaderMaterial:
	return materials()["liora"]


## Applies the materials to every mesh under `root` (by the imported material names).
static func apply(root: Node, layer := 0) -> Array[MeshInstance3D]:
	var mats := materials()
	var meshes: Array[MeshInstance3D] = []
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		meshes.append(m)
		if layer > 0:
			m.layers = layer
		for s in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(s)
			var key := String(src.resource_name) if src else ""
			if mats.has(key):
				m.set_surface_override_material(s, mats[key])
			else:
				push_warning("Heroine: no material for surface '%s'" % key)
	return meshes


## Sets a shader parameter on every heroine material (ember light, pulse).
static func set_all(param: StringName, value: Variant) -> void:
	for m in materials().values():
		(m as ShaderMaterial).set_shader_parameter(param, value)


static func _t(name: String) -> Texture2D:
	return load(TEX + name + ".png")


static func _mat(shader: String, params: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SH + shader + ".gdshader")
	for k in params:
		m.set_shader_parameter(k, params[k])
	return m
