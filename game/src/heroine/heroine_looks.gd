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
		face_tex = _t("face2"), skin_tex = _t("skin"), skin_normal = _t("skin_n"), tile_scale = Vector2(1.0, 1.0),
		tint = Color(0.97, 0.95, 0.92), saturation = 0.72, sss = 0.2, sss_color = Color(0.85, 0.42, 0.28),
		wrap_rgb = Vector3(0.36, 0.22, 0.16), roughness = 0.6, specular = 0.28, blush = 0.35, ao_direct = 0.65,
		rim_strength = 0.2,
	})
	var eye := _mat("heroine_eye", {iris_tex = _t("iris2"), iris_bright = 0.72, rim_strength = 0.0})
	var cloth := func(params: Dictionary) -> ShaderMaterial:
		return _mat("heroine_cloth", params)
	var hem := _t("hem_mask")
	var stain := _t("ash_stain")
	_cache = {
		"skin": skin,
		"eye": eye,
		"robe": cloth.call({
			albedo_tex = _t("linen2"), normal_tex = _t("linen2_n"), uv_scale = Vector2(1.5, 1.5),
			tint = Color(0.96, 0.92, 0.85), normal_depth = 0.7, roughness = 0.9, sheen = 0.3,
			sheen_tint = Color(1.0, 0.96, 0.88), wrap = 0.38, lining = Color(0.8, 0.76, 0.7), ash = 1.0,
			ash_color = Color(0.5, 0.48, 0.44), flutter = 0.025, rim_strength = 0.3,
			hem_mask = hem, tear = 1.0, tear_zone = 0.04, stain_tex = stain, stain_scale = 1.7, macro = 0.5,
		}),
		"over": cloth.call({
			albedo_tex = _t("wool2"), normal_tex = _t("wool2_n"), uv_scale = Vector2(1.3, 1.3),
			tint = Color(1.0, 1.0, 0.88), normal_depth = 0.7, roughness = 0.92, sheen = 0.6,
			sheen_tint = Color(0.82, 0.92, 0.66), wrap = 0.3, lining = Color(0.55, 0.6, 0.5),
			trim_tex = _t("trim"), trim = 1.0, trim_tint = Color(1.2, 1.02, 0.74), ash = 0.75,
			ash_color = Color(0.4, 0.41, 0.38), flutter = 0.02, rim_strength = 0.35, far_lift = 0.8,
			hem_mask = hem, tear = 1.0, tear_zone = 0.03, stain_tex = stain, stain_scale = 1.7, macro = 0.8,
		}),
		"mantle": cloth.call({
			albedo_tex = _t("wool2"), normal_tex = _t("wool2_n"), uv_scale = Vector2(1.15, 1.15),
			tint = Color(0.74, 0.78, 0.68), normal_depth = 0.85, roughness = 0.96, sheen = 0.8,
			sheen_tint = Color(0.72, 0.84, 0.58), wrap = 0.3, lining = Color(0.5, 0.45, 0.38),
			trim_tex = _t("trim"), trim = 1.0, trim_tint = Color(1.08, 0.9, 0.62), ash = 0.95,
			ash_color = Color(0.3, 0.3, 0.29), flutter = 0.05, rim_strength = 0.4, far_lift = 0.9,
			hem_mask = hem, tear = 1.0, tear_zone = 0.045, stain_tex = stain, stain_scale = 1.7, macro = 1.0,
		}),
		"sash": cloth.call({
			albedo_tex = _t("sash2"), normal_tex = _t("sash2_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.86, 0.82, 0.68), normal_depth = 1.1, roughness = 0.85, sheen = 0.45,
			sheen_tint = Color(1.0, 0.85, 0.55), flutter = 0.04, rim_strength = 0.3,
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
		"clasp": cloth.call({
			albedo_tex = _t("clasp"), normal_tex = _t("clasp_n"), uv_scale = Vector2(1.0, 1.0), albedo_alpha = 1.0,
			tint = Color(1.15, 1.08, 0.96), normal_depth = 1.5, roughness = 0.42, specular = 0.5, sheen = 0.1,
			flutter = 0.0, rim_strength = 0.2,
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
		"hair": _mat("heroine_hair", {
			hair_tex = _t("hair_strands"), hair_normal = _t("hair_strands_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.72, 0.66, 0.66), spec_strength = 0.15, spec1 = Color(0.8, 0.7, 0.6), gloss1 = 90.0,
			flutter = 0.02, rim_strength = 0.15, far_lift = 1.0,
		}),
		"hair_card": _mat("heroine_hair_card", {
			hair_tex = _t("hair_locks"), tint = Color(0.62, 0.58, 0.6), spec_strength = 0.24,
			spec1 = Color(0.8, 0.7, 0.6), flutter = 0.03,
			alpha_cut = 0.42, rim_strength = 0.2, far_lift = 1.0, ambient_strength = 1.35,
		}),
		# M8: the lashes share the hair card shader, nearly black, no flutter.
		"lash": _mat("heroine_hair_card", {
			hair_tex = _t("lashes"), tint = Color(0.5, 0.42, 0.38), spec_strength = 0.05, flutter = 0.0, alpha_cut = 0.32,
			rim_strength = 0.0, root_dark = 0.0,
		}),
		"leaf": _mat("heroine_leaf", {kit_tex = _t("kit"), flutter = 0.015, rim_strength = 0.2}),
		"amber": _mat("heroine_amber", {amber = Color(0.8, 0.46, 0.12), deep = Color(0.4, 0.15, 0.04), flutter = 0.02, rim_strength = 0.15}),
		"thread": _mat("heroine_thread", {motif_tex = _t("motif"), flutter = 0.05, rim_strength = 0.3}),
		# Plain gold (the thread shader without a motif): the earrings' wire.
		"gold": _mat("heroine_thread", {thread_tint = Color(0.9, 0.66, 0.28), lift = 0.0, flutter = 0.02, rim_strength = 0.2}),
		"ember": _mat("heroine_ember", {energy = 6.0, rim_strength = 0.0}),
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
