extends Node3D
## Asset gallery: the vegetation, crystal and rock set standing on a patch of a 400 m planet, centred
## on (0, 400, 0) so "up" is +Y and the planet lighting include works.
## User args (after `--`): --gallery=trees|bloom|ash|rocks|all|lod   --time=day|dusk|night
##   lod: every tree with a far LOD, the near mesh in front and the far one behind it
##   --far   use the far LOD (catalog far_scene) wherever there is one
##   --fast   cheaper shadows and no SSAO, for quick iteration on the software-rendered dev VM
##   --focus=ID   frame one asset up close
## Works with the Shot autoload, e.g.
##   godot --rendering-driver vulkan res://scenes/gallery.tscn -- --gallery=all --shot=x.png

const R := 400.0
const CATALOG := "res://assets/models/catalog.json"

## Rows per group, back to front. Ids missing from the catalog are skipped.
const LAYOUT := {
	"trees": [
		["bloom_oak_giant"],
		["bloom_oak", "bloom_willow", "bloom_olive", "bloom_birch"],
		["bloom_beech", "bloom_cypress", "bloom_blossom", "bloom_thuja"],
	],
	"bloom": [
		["bloom_bush_round", "bloom_broom", "bloom_bush_wide"],
		["bloom_reeds", "bloom_tallgrass", "bloom_wildflowers", "bloom_ferns", "bloom_moss", "bloom_flowers",
				"bloom_grass"],
	],
	"ash": [
		["ash_snag_bleached", "ash_stilled_tall", "ash_stilled_gnarled", "ash_stilled_snag"],
		["ash_stump_charred", "ash_log_fallen", "ash_shrub_dead", "ash_crystal_spire"],
		["ash_crystal_toppled", "ash_crystal_geode", "ash_crystal_crown", "ash_crystal_cluster",
				"ash_crystal_small"],
	],
	"rocks": [
		["rock_sea_stack", "rock_ledge", "rock_outcrop"],
		["rock_boulder_round", "rock_boulder_moss", "rock_boulder_flat", "rock_sea_boulder"],
		["rock_scree", "rock_pebbles", "rock_medium_a", "rock_medium_b"],
	],
}
const GROUND_COVER := ["bloom_grass", "bloom_flowers", "bloom_ferns", "bloom_tallgrass", "bloom_wildflowers"]
## Ground cover laid as a meadow around the groups (the rest of GROUND_COVER only stands in its row).
const MEADOW := ["bloom_grass", "bloom_flowers", "bloom_ferns"]

## Sun elevation / azimuth (degrees) per time of day.
const TIMES := {
	"day": {"sun": Vector2(42, -105), "moon": Vector2(-30, 200)},
	"dusk": {"sun": Vector2(6, -152), "moon": Vector2(-10, 250)},
	"night": {"sun": Vector2(-35, 120), "moon": Vector2(42, 20)},
}

var catalog := {}
var group := "all"
var time_of_day := "day"
var _rng := RandomNumberGenerator.new()
var _focus := Vector3.ZERO
var _ash_from := 1e5
var _clearings: Array[Vector3] = []  # (x, z, radius) kept free of ground cover
var _placed := {}  # id -> Transform3D
var _far_ids: Array = []


func _ready() -> void:
	group = String(Shot.arg("gallery", "all"))
	time_of_day = String(Shot.arg("time", "day"))
	_rng.seed = 7
	_load_catalog()
	_sky_and_lights()
	var bounds := Rect2()
	var ash_from := 1e5 if group != "ash" else -1e5
	if group == "lod":
		var row: Array = []
		for id in catalog:
			if catalog[id].has("far_scene"):
				row.append(id)
		_far_ids = row.duplicate()
		bounds = _place_rows([row, row], Vector2.ZERO, 0.0, [false, true])
	elif group == "all":
		# The groups on an arc around the camera: trees and bloom left, rocks ahead, ash right, with
		# the ground turning from green to ash between rocks and ash.
		var arc := [["trees", -0.62], ["bloom", -0.2], ["rocks", 0.18], ["ash", 0.62]]
		for i in arc.size():
			var ang: float = arc[i][1]
			var r := _place_group(arc[i][0], Vector2(sin(ang), -cos(ang)) * 33.0, ang)
			bounds = r if i == 0 else bounds.merge(r)
			if arc[i][0] == "rocks":
				ash_from = r.end.x + 2.0
	else:
		bounds = _place_group(group, Vector2.ZERO, 0.0)
	_ash_from = ash_from
	_ground(ash_from)
	if group in ["bloom", "trees", "all"]:
		_ground_cover_field(bounds.expand(Vector2(bounds.position.x, 12.0)) if group == "all" else bounds)
	_camera(bounds)


func _load_catalog() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	for a in data:
		catalog[a.id] = a


## Point on the planet surface for tangent-plane coordinates around the gallery centre.
func surface(x: float, z: float) -> Vector3:
	return Vector3(x, R, z).normalized() * R


## Transform standing upright on the planet at `pos`, with a yaw and uniform scale.
func upright(pos: Vector3, yaw: float, s: float) -> Transform3D:
	var up := pos.normalized()
	var fwd := up.cross(Vector3.RIGHT).normalized()
	var b := Basis(up.cross(fwd), up, -fwd).orthonormalized()
	b = b.rotated(up, yaw).scaled(Vector3.ONE * s)
	return Transform3D(b, pos - up * 0.05)


## Places a group's rows (back to front) centred on `origin`, rotated by `angle` so the rows face a
## camera on the +z side. Returns the tangent-plane bounds.
func _place_group(g: String, origin: Vector2, angle: float) -> Rect2:
	var rows: Array = LAYOUT[g]
	var far := []
	for r in rows:
		far.append(Shot.args.has("far"))
	return _place_rows(rows, origin, angle, far)


## Places rows (back to front); far[i] picks the far LOD scenes for row i.
func _place_rows(rows: Array, origin: Vector2, angle: float, far: Array) -> Rect2:
	var z := 0.0
	var rect := Rect2(origin, Vector2.ZERO)
	var row_widths := []
	for row in rows:
		var w := 0.0
		for id in row:
			if catalog.has(id):
				w += float(catalog[id].radius_m) * 2.0 * 0.95
		row_widths.append(w)
	var width: float = row_widths.max()
	for ri in rows.size():
		var row: Array = rows[ri]
		var depth := 0.0
		for id in row:
			if catalog.has(id):
				depth = maxf(depth, float(catalog[id].radius_m))
		var x: float = -float(row_widths[ri]) * 0.5
		var zr := z + depth * (0.0 if ri == 0 else 0.6)
		for id in row:
			if not catalog.has(id):
				continue
			var a: Dictionary = catalog[id]
			var r := float(a.radius_m) * 0.95
			x += r
			var p := origin + Vector2(x, zr - 4.0 * (rows.size() - 1)).rotated(angle)
			var use_far: bool = far[ri] and a.has("far_scene")
			var inst: Node3D = load(a.far_scene if use_far else a.scene).instantiate()
			add_child(inst)
			if float(a.height_m) < 2.5 and not GROUND_COVER.has(id):
				_clearings.append(Vector3(p.x, p.y, r * 1.1))
			inst.global_transform = upright(surface(p.x, p.y), 0.6 if group == "lod" else _rng.randf() * TAU, 1.0)
			if not _placed.has(id):
				_placed[id] = inst.global_transform
			rect = rect.expand(p - Vector2(r, r)).expand(p + Vector2(r, r))
			x += r
		z = zr + depth + 1.5
	return rect


## Mesh of an asset scene with its active materials baked into the surfaces (what a MultiMesh needs).
static func mesh_with_materials(scene_path: String) -> Mesh:
	var node: Node = load(scene_path).instantiate()
	var mi := _first_mesh_instance(node)
	var mesh: ArrayMesh = mi.mesh.duplicate()
	for s in mesh.get_surface_count():
		mesh.surface_set_material(s, mi.get_active_material(s))
	node.free()
	return mesh


static func _first_mesh_instance(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var m := _first_mesh_instance(c)
		if m:
			return m
	return null


## A MultiMesh meadow of the ground cover around the group, with INSTANCE_CUSTOM set like the
## scatter will: x = random seed, y = ash dusting that rises toward the +x (blighted) side.
func _ground_cover_field(bounds: Rect2) -> void:
	var area := bounds.grow(6.0)
	for id in MEADOW:
		if not catalog.has(id):
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh_with_materials(catalog[id].scene)
		var count := int(area.get_area() * float(catalog[id].density_hint))
		mm.instance_count = count
		for i in count:
			var p := Vector2(_rng.randf_range(area.position.x, area.end.x),
					_rng.randf_range(area.position.y, area.end.y))
			var cleared := false
			for c in _clearings:
				if Vector2(c.x, c.y).distance_to(p) < c.z:
					cleared = true
			if cleared:
				continue
			var ash := 0.0
			if group == "all":
				ash = smoothstep(_ash_from - 14.0, _ash_from + 2.0, p.x + _rng.randf_range(-3.0, 3.0))
				if ash > 0.98:
					continue
			mm.set_instance_transform(i, upright(surface(p.x, p.y), _rng.randf() * TAU,
					_rng.randf_range(0.7, 1.3)))
			mm.set_instance_custom_data(i, Color(_rng.randf(), ash, 0.0, 0.0))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		add_child(mmi)


func _ground(ash_from_x: float) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = R
	mesh.height = R * 2.0
	mesh.radial_segments = 512
	mesh.rings = 256
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GROUND_SHADER
	var tex := "res://assets/textures/vegetation/"
	mat.set_shader_parameter("moss_tex", load(tex + "moss_surface.png"))
	mat.set_shader_parameter("ash_tex", load(tex + "ash_dust.png"))
	mat.set_shader_parameter("ash_from_x", ash_from_x)
	mi.material_override = mat
	add_child(mi)


func _sky_and_lights() -> void:
	var t: Dictionary = TIMES.get(time_of_day, TIMES.day)
	var sun_dir := _dir(t.sun)
	var moon_dir := _dir(t.moon)
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	RenderingServer.global_shader_parameter_set("wind", Vector3(1.0, 0.0, 0.3))
	var dusk := time_of_day == "dusk"
	var sun_col := Color(1.0, 0.62, 0.36) if dusk else Color(1.0, 0.96, 0.9)
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)

	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(-sun_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = sun_col
	sun.light_energy = 1.4 if dusk else 2.0
	sun.visible = sun_dir.y > -0.05
	sun.shadow_enabled = true
	sun.shadow_blur = 1.2
	sun.directional_shadow_max_distance = 140.0
	sun.directional_shadow_blend_splits = true
	add_child(sun)
	var moon := DirectionalLight3D.new()
	moon.basis = Basis.looking_at(-moon_dir, Vector3.UP)
	moon.light_color = Color(0.6, 0.72, 1.0)
	moon.light_energy = 0.22
	moon.visible = sun_dir.y < 0.0 and moon_dir.y > 0.0
	moon.shadow_enabled = true
	moon.directional_shadow_max_distance = 120.0
	add_child(moon)

	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	match time_of_day:
		"dusk":
			sm.sky_top_color = Color(0.07, 0.11, 0.28)
			sm.sky_horizon_color = Color(0.92, 0.5, 0.28)
			sm.sky_curve = 0.08
			sm.sun_curve = 0.06
		"night":
			sm.sky_top_color = Color(0.004, 0.007, 0.018)
			sm.sky_horizon_color = Color(0.02, 0.03, 0.06)
			sm.ground_horizon_color = Color(0.01, 0.015, 0.03)
		_:
			sm.sky_top_color = Color(0.22, 0.42, 0.75)
			sm.sky_horizon_color = Color(0.68, 0.78, 0.9)
			sm.ground_horizon_color = Color(0.5, 0.56, 0.62)
	sm.ground_horizon_color = sm.sky_horizon_color
	sm.ground_bottom_color = sm.sky_horizon_color.lerp(sm.sky_top_color, 0.3)
	sm.ground_curve = 0.2
	sm.sun_angle_max = 10.0
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.ambient_light_energy = 0.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	var fast := Shot.args.has("fast")
	if fast:
		RenderingServer.directional_shadow_atlas_set_size(4096, true)
	env.ssao_enabled = not fast
	env.ssao_radius = 1.5
	env.ssao_intensity = 1.6
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 0.85
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.0016 if time_of_day == "dusk" else 0.0025
	env.fog_aerial_perspective = 0.5 if time_of_day == "dusk" else 0.8
	env.fog_sky_affect = 0.0
	env.fog_light_color = sm.sky_horizon_color
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _dir(elev_azi: Vector2) -> Vector3:
	var e := deg_to_rad(elev_azi.x)
	var a := deg_to_rad(elev_azi.y)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


func _camera(bounds: Rect2) -> void:
	var cam := Camera3D.new()
	cam.fov = 45.0
	cam.near = 0.1
	cam.far = 3000.0
	var focus := String(Shot.arg("focus", ""))
	if _placed.has(focus):
		var a: Dictionary = catalog[focus]
		var h := float(a.height_m)
		var size := maxf(h, float(a.radius_m) * 2.0)
		var base: Vector3 = _placed[focus].origin
		var d := size * 1.25 + 1.0
		add_child(cam)
		cam.look_at_from_position(base + Vector3(d * 0.35, h * 0.55 + d * 0.22, d),
				base + Vector3(0, h * 0.45, 0), Vector3.UP)
		cam.current = true
		return
	if group == "all":
		cam.fov = 62.0
		add_child(cam)
		cam.look_at_from_position(surface(0.0, 13.0) + Vector3.UP * 8.5,
				surface(0.0, -26.0) + Vector3.UP * 3.0, Vector3.UP)
		cam.current = true
		return
	var c := bounds.get_center()
	var w := maxf(bounds.size.x, bounds.size.y * 1.4)
	var dist := w * 0.5 / tan(deg_to_rad(cam.fov * 0.5)) * 0.62 + 6.0
	var target := surface(c.x, c.y) + Vector3.UP * (2.5 + w * 0.06)
	var eye := surface(c.x, c.y + dist) + Vector3.UP * (3.0 + dist * 0.22)
	add_child(cam)
	cam.look_at_from_position(eye, target, Vector3.UP)
	cam.current = true


const GROUND_SHADER := """
shader_type spatial;
#include "res://shaders/include/planet_light.gdshaderinc"
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float ash_from_x = 18.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec2 p = wpos.xz;
	vec3 moss = texture(moss_tex, p * 0.45).rgb * 0.8;
	moss *= 0.75 + 0.5 * vnoise(p * 0.08);
	moss = mix(moss, moss * vec3(1.1, 0.95, 0.6), vnoise(p * 0.03 + 7.0) * 0.6);
	vec3 ash = texture(ash_tex, p * 0.12).rgb * vec3(0.92, 0.92, 0.94);
	float n = vnoise(p * 0.15) * 0.6 + vnoise(p * 0.6) * 0.25;
	float a = smoothstep(-4.0, 4.0, p.x - ash_from_x + (n - 0.4) * 14.0);
	ALBEDO = mix(moss, ash, a);
	ROUGHNESS = 0.95;
	vec3 wn = normalize(wpos);
	EMISSION += ALBEDO * sky_ambient(wpos, wn);
}
"""
