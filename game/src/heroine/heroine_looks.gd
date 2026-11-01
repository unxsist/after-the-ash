class_name HeroineLooks
extends RefCounted
## The heroine's materials: one ShaderMaterial per material slot of heroine.glb (matched by the
## glTF material names). Shared between instances; tweak values here.

const TEX := "res://assets/textures/heroine/"
const SH := "res://shaders/heroine/"

static var _cache := {}


static func materials() -> Dictionary:
	if not _cache.is_empty():
		return _cache
	var skin := _mat("heroine_skin", {
		face_tex = _t("face"), skin_tex = _t("skin"), skin_normal = _t("skin_n"), tile_scale = Vector2(1.0, 1.0),
		tint = Color(0.95, 0.9, 0.88), saturation = 0.8, sss = 0.28, sss_color = Color(0.9, 0.36, 0.22),
		wrap_rgb = Vector3(0.45, 0.24, 0.17), roughness = 0.6, specular = 0.28, blush = 0.4, ao_direct = 0.65,
		rim_strength = 0.2,
	})
	var eye := _mat("heroine_eye", {iris_tex = _t("iris"), iris_bright = 0.62, rim_strength = 0.0})
	var cloth := func(params: Dictionary) -> ShaderMaterial:
		return _mat("heroine_cloth", params)
	var hem := _t("hem_mask")
	_cache = {
		"skin": skin,
		"eye": eye,
		"robe": cloth.call({
			albedo_tex = _t("linen"), normal_tex = _t("linen_n"), uv_scale = Vector2(1.5, 1.5),
			tint = Color(0.9, 0.84, 0.74), normal_depth = 0.9, roughness = 0.88, sheen = 0.35,
			sheen_tint = Color(1.0, 0.96, 0.88), wrap = 0.35, lining = Color(0.8, 0.76, 0.7), ash = 1.0,
			ash_color = Color(0.5, 0.49, 0.47), flutter = 0.025, rim_strength = 0.3,
			hem_mask = hem, tear = 1.0, tear_zone = 0.04,
		}),
		"over": cloth.call({
			albedo_tex = _t("mantle_wool"), normal_tex = _t("mantle_wool_n"), uv_scale = Vector2(1.6, 1.6),
			tint = Color(0.95, 1.0, 0.8), normal_depth = 0.6, roughness = 0.92, sheen = 0.6,
			sheen_tint = Color(0.8, 0.95, 0.7), wrap = 0.3, lining = Color(0.55, 0.6, 0.5),
			trim_tex = _t("trim"), trim = 1.0, trim_tint = Color(1.25, 1.06, 0.78), ash = 0.75,
			ash_color = Color(0.42, 0.43, 0.4), flutter = 0.02, rim_strength = 0.35,
			hem_mask = hem, tear = 1.0, tear_zone = 0.03,
		}),
		"mantle": cloth.call({
			albedo_tex = _t("mantle_wool"), normal_tex = _t("mantle_wool_n"), uv_scale = Vector2(1.4, 1.4),
			tint = Color(0.92, 0.96, 0.88), normal_depth = 0.75, roughness = 0.96, sheen = 0.85,
			sheen_tint = Color(0.72, 0.88, 0.62), wrap = 0.3, lining = Color(0.5, 0.46, 0.4),
			trim_tex = _t("trim"), trim = 1.0, trim_tint = Color(1.1, 0.92, 0.66), ash = 0.95,
			ash_color = Color(0.3, 0.3, 0.29), flutter = 0.05, rim_strength = 0.4,
			hem_mask = hem, tear = 1.0, tear_zone = 0.045,
		}),
		"sash": cloth.call({
			albedo_tex = _t("sash"), normal_tex = _t("sash_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(1.0, 0.95, 0.88), normal_depth = 1.2, roughness = 0.85, sheen = 0.5,
			sheen_tint = Color(1.0, 0.85, 0.55), flutter = 0.04, rim_strength = 0.3,
		}),
		"leather": cloth.call({
			albedo_tex = _t("leather"), normal_tex = _t("leather_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(1.2, 1.05, 0.92), normal_depth = 1.2, roughness = 0.6, specular = 0.4, sheen = 0.2,
			flutter = 0.02, rim_strength = 0.3,
		}),
		"wrap": cloth.call({
			albedo_tex = _t("wrap"), normal_tex = _t("wrap_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.95, 0.86, 0.78), normal_depth = 1.2, roughness = 0.7, specular = 0.22, sheen = 0.15,
			flutter = 0.0, rim_strength = 0.3,
		}),
		"wood": cloth.call({
			albedo_tex = _t("wood"), normal_tex = _t("wood_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(1.02, 0.86, 0.62), normal_depth = 1.5, roughness = 0.55, specular = 0.35, sheen = 0.1,
			wrap = 0.15, flutter = 0.0, rim_strength = 0.3,
		}),
		"hair": _mat("heroine_hair", {
			hair_tex = _t("hair"), hair_normal = _t("hair_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.46, 0.41, 0.38), spec_strength = 0.13, spec1 = Color(0.8, 0.68, 0.55), gloss1 = 70.0,
			flutter = 0.02, rim_strength = 0.15,
		}),
		"hair_card": _mat("heroine_hair_card", {
			hair_tex = _t("hair_cards"), tint = Color(0.62, 0.56, 0.52), spec_strength = 0.26,
			spec1 = Color(0.85, 0.74, 0.62), flutter = 0.03,
			alpha_cut = 0.5, rim_strength = 0.2,
		}),
		"leaf": _mat("heroine_leaf", {kit_tex = _t("kit"), flutter = 0.015, rim_strength = 0.2}),
		"amber": _mat("heroine_amber", {flutter = 0.02, rim_strength = 0.15}),
		"thread": _mat("heroine_thread", {motif_tex = _t("motif"), flutter = 0.05, rim_strength = 0.3}),
		# Plain gold (the thread shader without a motif): the earrings' wire.
		"gold": _mat("heroine_thread", {thread_tint = Color(0.9, 0.66, 0.28), lift = 0.0, flutter = 0.02, rim_strength = 0.2}),
		"ember": _mat("heroine_ember", {energy = 7.0, rim_strength = 0.0}),
	}
	return _cache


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
