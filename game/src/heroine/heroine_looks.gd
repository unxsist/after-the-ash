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
		tint = Color(0.95, 0.9, 0.88), saturation = 0.7, sss = 0.22, sss_color = Color(0.85, 0.35, 0.25), wrap = 0.28, roughness = 0.62,
		specular = 0.16, rim_strength = 0.18,
	})
	var eye := _mat("heroine_eye", {face_tex = _t("face"), rim_strength = 0.0})
	var cloth := func(params: Dictionary) -> ShaderMaterial:
		return _mat("heroine_cloth", params)
	_cache = {
		"skin": skin,
		"eye": eye,
		"robe": cloth.call({
			albedo_tex = _t("linen"), normal_tex = _t("linen_n"), uv_scale = Vector2(1.5, 1.5),
			tint = Color(1.0, 0.97, 0.9), normal_depth = 0.9, roughness = 0.88, sheen = 0.35,
			sheen_tint = Color(1.0, 0.96, 0.88), wrap = 0.35, lining = Color(0.8, 0.76, 0.7), ash = 1.0,
			ash_color = Color(0.58, 0.57, 0.56), flutter = 0.025, rim_strength = 0.3,
		}),
		"over": cloth.call({
			albedo_tex = _t("wool"), normal_tex = _t("wool_n"), uv_scale = Vector2(2.0, 2.0),
			tint = Color(1.0, 1.06, 0.92), normal_depth = 0.55, roughness = 0.92, sheen = 0.7,
			sheen_tint = Color(0.8, 0.95, 0.7), wrap = 0.3, lining = Color(0.55, 0.6, 0.5),
			trim_tex = _t("trim"), trim = 1.0, trim_tint = Color(1.25, 1.08, 0.8), ash = 0.6,
			ash_color = Color(0.55, 0.56, 0.52), flutter = 0.02, rim_strength = 0.35,
		}),
		"mantle": cloth.call({
			albedo_tex = _t("wool"), normal_tex = _t("wool_n"), uv_scale = Vector2(1.7, 1.7),
			tint = Color(0.6, 0.68, 0.56), normal_depth = 0.6, roughness = 0.95, sheen = 0.8,
			sheen_tint = Color(0.75, 0.9, 0.65), wrap = 0.3, lining = Color(0.62, 0.55, 0.48),
			trim_tex = _t("trim"), trim = 1.0, trim_tint = Color(1.0, 0.9, 0.7), ash = 0.7,
			ash_color = Color(0.5, 0.5, 0.48), flutter = 0.05, rim_strength = 0.4,
		}),
		"sash": cloth.call({
			albedo_tex = _t("sash"), normal_tex = _t("sash_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(1.0, 0.95, 0.88), normal_depth = 1.2, roughness = 0.85, sheen = 0.5,
			sheen_tint = Color(1.0, 0.85, 0.55), flutter = 0.04, rim_strength = 0.3,
		}),
		"leather": cloth.call({
			albedo_tex = _t("leather"), normal_tex = _t("leather_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.95, 0.88, 0.82), normal_depth = 1.2, roughness = 0.62, specular = 0.4, sheen = 0.15,
			flutter = 0.02, rim_strength = 0.25,
		}),
		"wood": cloth.call({
			albedo_tex = _t("wood"), normal_tex = _t("wood_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(1.15, 1.05, 0.92), normal_depth = 1.3, roughness = 0.55, specular = 0.4, sheen = 0.1,
			wrap = 0.15, flutter = 0.0, rim_strength = 0.3,
		}),
		"hair": _mat("heroine_hair", {
			hair_tex = _t("hair"), hair_normal = _t("hair_n"), uv_scale = Vector2(1.0, 1.0),
			tint = Color(0.55, 0.5, 0.47), spec_strength = 0.32, gloss1 = 60.0, flutter = 0.02, rim_strength = 0.25,
		}),
		"leaf": _mat("heroine_leaf", {kit_tex = _t("kit"), flutter = 0.015, rim_strength = 0.2}),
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
