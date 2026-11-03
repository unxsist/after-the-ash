extends Node3D
## Asset gallery: the vegetation, crystal and rock set standing on a patch of a 400 m planet, centred
## on (0, 400, 0) so "up" is +Y and the planet lighting include works.
## User args (after `--`): --gallery=trees|bloom|ash|rocks|all|lod   --time=day|dusk|night
##   lod: every tree with a far LOD, the near mesh in front and the far one behind it
##   --far   use the far LOD (catalog far_scene) wherever there is one
##   --dist=M  camera M metres away with a narrow lens (LOD checks)   --season=S  (0.6 = autumn)
##   views: loads main.tscn once and saves several player-camera views (one scene build for all):
##        --views=low,mid,village-far,autumn,high,wild-village,wild-low --views-out=DIR --views-prefix=after
##        (wild-<view>: the second oasis, no village), plus main's own
##        args (--view=low --hour=10 --timescale=0) and a Shot that never fires on its own
##        (--shot=/tmp/x.png --shot-frames=1000000 --shot-size=1280x720). See art/tools/veg_shots.sh.
##   map: no 3D. Generates the world (--seed=S), runs Scatter over it, prints instances, triangles and
##        MultiMeshes per kind, and draws a top-down placement map around an oasis
##        (--map=PATH.png, --map-size=M metres, --oasis=N). E.g.
##        godot --rendering-driver vulkan res://scenes/gallery.tscn -- --gallery=map --map=/tmp/m.png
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
	if group == "map":
		_map_mode()
		return
	if group == "views":
		# Hand over to the game scene; the driver (on the root) survives the scene change.
		var d := ViewsDriver.new()
		d.name = "ViewsDriver"
		get_tree().root.add_child.call_deferred(d)
		get_tree().change_scene_to_file.call_deferred("res://scenes/main.tscn")
		return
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
		var w := 0.0
		for id in row:
			w += float(catalog[id].radius_m) * 1.9
		# near meshes on the left, far LODs on the right, in the same order
		bounds = _place_rows([row], Vector2(-w * 0.5 - 2.0, 0.0), 0.0, [false])
		bounds = bounds.merge(_place_rows([row], Vector2(w * 0.5 + 2.0, 0.0), 0.0, [true]))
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
	# M7 nature: the loading screen now covers from boot; the gallery has nothing to load behind it.
	var ls := get_node_or_null("/root/LoadingScreen")
	if ls:
		ls.call("finish")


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
	if Shot.args.has("season"):
		RenderingServer.global_shader_parameter_set("season", float(Shot.arg("season", "0.3")))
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
	env.fog_density = (0.0016 if time_of_day == "dusk" else 0.0025) * (0.3 if Shot.args.has("dist") else 1.0)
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
		if Shot.args.has("base"):
			# the foot of the asset: roots, flare, how it meets the ground
			h = float(Shot.arg("base", "3")) if Shot.arg("base", "") != "" else 3.0
			d = h * 2.2 + 2.0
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
	if Shot.args.has("dist"):
		# A far camera with a narrow lens: see the assets at the distance a player does.
		dist = float(Shot.arg("dist", "200"))
		cam.fov = rad_to_deg(2.0 * atan(w * 0.55 / dist))
		cam.far = dist * 3.0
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


# --- Scatter map (--gallery=map) ---------------------------------------------------------------------

## Kind colours on the map (others get a hash colour).
const MAP_COLORS := {
	"bloom_oak": Color(0.1, 0.45, 0.1), "bloom_oak_giant": Color(0.0, 0.25, 0.0), "bloom_beech": Color(0.3, 0.7, 0.2),
	"bloom_birch": Color(0.95, 0.95, 0.85), "bloom_willow": Color(0.6, 0.9, 0.2), "bloom_olive": Color(0.55, 0.62, 0.5),
	"bloom_cypress": Color(0.05, 0.3, 0.2), "bloom_thuja": Color(0.15, 0.4, 0.3), "bloom_blossom": Color(1.0, 0.75, 0.85),
	"bloom_reeds": Color(0.0, 0.8, 0.9), "bloom_broom": Color(1.0, 0.85, 0.0), "bloom_wildflowers": Color(1.0, 0.2, 0.2),
	"bloom_tallgrass": Color(0.8, 0.8, 0.4), "bloom_moss": Color(0.2, 0.55, 0.35),
	"rock_sea_stack": Color(1.0, 0.0, 1.0), "rock_ledge": Color(0.7, 0.3, 0.0), "rock_sea_boulder": Color(0.5, 0.2, 0.9),
	"rock_pebbles": Color(0.3, 0.5, 1.0), "rock_outcrop": Color(1.0, 0.5, 0.0), "rock_scree": Color(0.9, 0.9, 0.0),
	"rock_boulder_moss": Color(0.0, 0.5, 0.5),
	"ash_stump_charred": Color(0.05, 0.05, 0.05), "ash_shrub_dead": Color(0.45, 0.35, 0.3),
	"ash_snag_bleached": Color(1, 1, 1), "ash_log_fallen": Color(0.3, 0.15, 0.1),
	"ash_stilled_tall": Color(0.62, 0.62, 0.68), "ash_stilled_gnarled": Color(0.42, 0.42, 0.48),
}
## Kinds left off the map (too many, they hide the rest).
const MAP_SKIP := ["bloom_grass", "bloom_flowers", "bloom_ferns", "rock_medium_a", "rock_medium_b"]

var _map_data: PlanetData


func _map_mode() -> void:
	_map_data = PlanetData.new()
	_map_data.seed = float(Shot.arg("seed", "7"))
	_map_data.generated.connect(_map_generated)
	_map_data.generate()


func _map_generated() -> void:
	var sc := Scatter.new()
	add_child(sc)
	var t := Time.get_ticks_msec()
	sc.setup(_map_data)
	print("setup %d ms" % (Time.get_ticks_msec() - t))
	# Per-kind statistics.
	var rows := {}
	for key in sc._tiles:
		for slot in sc._tiles[key].slots:
			if slot == null:
				continue
			var k = slot.kind
			var r: Array = rows.get(k.id, [0, 0, 0, k, 0, 0, 0.0, 0])
			if not "far_mesh" in k:
				r[4] = -1
			r[4] += slot.texel.size()
			r[5] += slot.geo.count(1)
			for ch in slot.chunks:
				if ch and ch.cand.size() > 0:
					r[0] += ch.cand.size()
					r[1] += 1
					# M7 nature: the ash dusting (INSTANCE_CUSTOM.y) the instances carry
					for i in ch.cand.size():
						var dust: float = ch.buf[i * 16 + 13]
						r[6] += dust
						r[7] += 1 if dust > 0.2 else 0
			rows[k.id] = r
	var total_tris := 0
	print("%-22s %8s %6s %7s %7s %12s" % ["kind", "inst", "mmis", "tris", "far", "tris*inst"])
	for id in rows:
		var r: Array = rows[id]
		var tris := _mesh_tris(r[3].mesh)
		var far := _mesh_tris(r[3].far_mesh) if "far_mesh" in r[3] and r[3].far_mesh else 0
		total_tris += tris * r[0]
		print("%-22s %8d %6d %7d %7d %12d  cand %d, unsuited %d, dust mean %.2f, >0.2 %d" % [id, r[0], r[1], tris, far,
				tris * r[0], r[4], r[5], r[6] / maxf(r[0], 1.0), r[7]])
	print("total instances %d, triangles if all drawn near %d" % [sc.instance_count(), total_tris])
	_ground_stats()
	for alt in [55.0, 95.0, 170.0, 520.0]:
		_draw_cost(sc, alt)
	_draw_map(sc)
	OS.kill(OS.get_process_id())


## Moisture and height histograms of living land (life > 0.3), and of all land, for tuning ECO.
func _ground_stats() -> void:
	var hm := PackedInt32Array()
	hm.resize(10)
	var hh := PackedInt32Array()
	hh.resize(10)
	var lf := PackedInt32Array()
	lf.resize(10)
	var n := PlanetData.FACE_SIZE
	for f in 6:
		var srf: PackedByteArray = _map_data._surface[f]
		var hgt: PackedFloat32Array = _map_data._heights[f]
		for i in range(0, n * n, 3):
			if hgt[i] < 0.6:
				continue
			lf[mini(srf[i * 4 + 1] * 10 / 256, 9)] += 1
			if srf[i * 4 + 1] < 77:
				continue
			hm[mini(srf[i * 4 + 2] * 10 / 256, 9)] += 1
			hh[clampi(int(hgt[i] / 5.0), 0, 9)] += 1
	print("land life deciles: ", lf)
	print("living land (life>0.3) moisture deciles: ", hm)
	print("living land height (5 m bins): ", hh)


## What a camera `alt` metres above the first oasis would draw (no frustum culling, so an upper
## bound): instances, triangles and MultiMesh draws (one per surface; shadows not counted), near and
## far LODs, from the chunks' visibility ranges (measured to each chunk's centre).
func _draw_cost(sc: Scatter, alt: float) -> void:
	var c := Vector3(_map_data.oases[0].x, _map_data.oases[0].y, _map_data.oases[0].z).normalized()
	var cam := c * (_map_data.radius + maxf(_map_data.height_at(c), 0.0) + alt)
	var inst := 0
	var tris := 0
	var draws := 0
	var far_inst := 0
	var tri_cache := {}
	var per_kind := {}
	for key in sc._tiles:
		for slot in sc._tiles[key].slots:
			if slot == null:
				continue
			var k = slot.kind
			var has_far: bool = "far_mesh" in k and k.far_mesh != null
			if not tri_cache.has(k.id):
				tri_cache[k.id] = [_mesh_tris(k.mesh), _mesh_tris(k.far_mesh) if has_far else 0,
						k.mesh.get_surface_count(), k.far_mesh.get_surface_count() if has_far else 0]
			var tc: Array = tri_cache[k.id]
			for ch in slot.chunks:
				if ch == null or ch.cand.size() == 0:
					continue
				var n: int = ch.cand.size()
				var mid := Vector3.ZERO
				for i in n:
					mid += Vector3(ch.buf[i * 16 + 3], ch.buf[i * 16 + 7], ch.buf[i * 16 + 11])
				var d := cam.distance_to(mid / n)
				var near_end: float = k.far_begin if has_far else k.view_range
				if d < near_end:
					inst += n
					tris += n * int(tc[0])
					draws += int(tc[2])
					per_kind[k.id] = per_kind.get(k.id, 0) + int(tc[2])
				elif has_far and d < k.view_range:
					far_inst += n
					tris += n * int(tc[1])
					draws += int(tc[3])
					per_kind[k.id] = per_kind.get(k.id, 0) + int(tc[3])
	print("camera %4d m: %6d near + %5d far instances, %6.2f M triangles, %5d draws" % [
			int(alt), inst, far_inst, tris / 1e6, draws])
	if Shot.args.has("cost-kinds"):
		var top := per_kind.keys()
		top.sort_custom(func(a, b): return per_kind[a] > per_kind[b])
		print("    draws by kind: ", top.slice(0, 8).map(func(id): return "%s %d" % [id, per_kind[id]]))


static func _mesh_tris(m: Mesh) -> int:
	var n := 0
	for i in m.get_surface_count():
		var a := m.surface_get_arrays(i)
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		n += (idx.size() if idx.size() > 0 else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return n


func _draw_map(sc: Scatter) -> void:
	var path := String(Shot.arg("map", ""))
	if path == "":
		return
	var size_m := float(Shot.arg("map-size", "500"))
	var px := int(Shot.arg("map-px", "800"))
	var oi := int(Shot.arg("oasis", "0"))
	var only := String(Shot.arg("map-kinds", "")).split(",", false)
	var legend := {}
	var c := Vector3(_map_data.oases[oi].x, _map_data.oases[oi].y, _map_data.oases[oi].z).normalized()
	var tn := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var bn := c.cross(tn)
	var R := _map_data.radius
	var img := Image.create(px, px, false, Image.FORMAT_RGB8)
	var mpp := size_m / px
	for y in px:
		for x in px:
			var d := (c + (tn * (x - px * 0.5) + bn * (y - px * 0.5)) * mpp / R).normalized()
			var h := _map_data.height_at(d)
			var sf := _map_data.surface_at(d)
			var col: Color
			if h < 0.0:
				col = Color(0.1, 0.25, 0.5).lerp(Color(0.2, 0.5, 0.7), clampf(1.0 + h / 6.0, 0.0, 1.0))
			else:
				col = Color(0.62, 0.6, 0.58).lerp(Color(0.45, 0.6, 0.3), sf.g)
				col = col.lerp(Color(0.3, 0.45, 0.6), clampf((sf.b - 0.6) * 1.5, 0.0, 0.6))
				col *= 0.75 + 0.25 * clampf(h / 30.0, 0.0, 1.0)
				# hill shading
				var d2 := (d + tn * (1.5 / R)).normalized()
				var dh := _map_data.height_at(d2) - h
				col *= clampf(1.0 - dh * 0.25, 0.6, 1.3)
			img.set_pixel(x, y, col)
	for key in sc._tiles:
		for slot in sc._tiles[key].slots:
			if slot == null or slot.kind.id in MAP_SKIP:
				continue
			if only.size() > 0 and not slot.kind.id in only:
				continue
			var k = slot.kind
			var kc: Color = MAP_COLORS.get(k.id, Color.from_hsv(float(hash(k.id) % 1000) / 1000.0, 0.8, 0.9))
			if not legend.has(k.id):
				legend[k.id] = true
				print("legend %s %d %d %d" % [k.id, kc.r8, kc.g8, kc.b8])
			var rad := maxi(1, int(k.radius * 0.6 / mpp))
			for ch in slot.chunks:
				if ch == null:
					continue
				for i in ch.cand.size():
					var p := Vector3(ch.buf[i * 16 + 3], ch.buf[i * 16 + 7], ch.buf[i * 16 + 11])
					var d := p.normalized()
					if d.dot(c) < 0.5:
						continue
					var q := (d / d.dot(c) - c) * R
					var x := int(q.dot(tn) / mpp + px * 0.5)
					var y := int(q.dot(bn) / mpp + px * 0.5)
					if x < 0 or y < 0 or x >= px or y >= px:
						continue
					for oy in range(-rad, rad + 1):
						for ox in range(-rad, rad + 1):
							if ox * ox + oy * oy <= rad * rad:
								var xx := x + ox
								var yy := y + oy
								if xx >= 0 and yy >= 0 and xx < px and yy < px:
									img.set_pixel(xx, yy, kc)
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	img.save_png(path)
	print("map saved to ", path)


# --- Player-camera views in one run (--gallery=views) ------------------------------------------------

class ViewsDriver:
	extends Node
	## main.gd's camera presets: altitude (m), extra tilt (degrees).
	const PRESETS := {
		"orbit": [1900.0, 0.0], "high": [520.0, 0.0], "mid": [170.0, 0.0], "low": [55.0, 6.0],
		"village": [42.0, -22.0], "plaza": [16.0, -42.0], "village-far": [95.0, -14.0],
		"meadow": [7.0, 12.0],
	}
	var _views: PackedStringArray
	var _i := -1
	var _wait := 0
	var _settle := 0

	func _ready() -> void:
		_views = String(Shot.arg("views", "low,mid,village-far")).split(",", false)

	func _process(_delta: float) -> void:
		var main := get_tree().current_scene
		if main == null or not "camera" in main or main.camera == null or Shot._holds > 0:
			return
		if _settle < int(Shot.arg("views-settle", "12")):
			_settle += 1
			return
		if _i >= 0:
			_wait -= 1
			if _wait > 0:
				return
			_save(_views[_i])
		_i += 1
		if _i >= _views.size():
			print("views done")
			OS.kill(OS.get_process_id())
			return
		_aim(main, _views[_i])
		_wait = int(Shot.arg("views-frames", "24"))

	## Frames a view like main.gd does for --view (autumn = village-far in season 0.6; wild-<view> =
	## that view of the second oasis, which has no village: --wild-oasis=N).
	func _aim(main: Node, v: String) -> void:
		var view := v
		var season := float(Shot.arg("season", "0.3"))
		if v.ends_with("autumn"):
			view = "village-far" if v == "autumn" else v.trim_suffix("-autumn")
			season = 0.6
		var wild := view.begins_with("wild-")
		view = view.trim_prefix("wild-")
		var preset: Array = PRESETS[view]
		var focus: Vector3 = main.oasis_dir
		var village_view := view in ["village", "village-far", "plaza", "meadow"] and not wild
		if village_view and main.village:
			focus = (main.village.get("center") as Vector3).normalized()
		if wild:
			var o: Vector4 = main.data.oases[mini(int(Shot.arg("wild-oasis", "1")), main.data.oases.size() - 1)]
			focus = Vector3(o.x, o.y, o.z).normalized()
		if view == "meadow" and main.village:
			# M7 nature: a low look across a meadow (the grass field up close): the most living spot on
			# land 20-50 m outside the village's houses.
			var vc := (main.village.get("center") as Vector3).normalized()
			var side := vc.cross(Vector3.UP).normalized()
			var best := -1.0
			for r in [20.0, 28.0, 36.0, 44.0, 52.0]:
				for a in range(0, 360, 15):
					var d: Vector3 = (vc + side.rotated(vc, deg_to_rad(a)) * r / main.data.radius).normalized()
					var life: float = main.data.surface_at(d).g
					if main.data.height_at(d) > 1.5 and life > best:
						best = life
						focus = d
			print("meadow view: life %.2f" % best)
		var off := focus.cross(Vector3.UP).normalized() * (0.05 if preset[0] < 300.0 and not village_view and not wild else 0.0)
		var heading := deg_to_rad(float(Shot.arg("heading", "25")))
		main.camera.look_from((focus + off).normalized(), preset[0], heading, preset[1])
		main.camera.snap()
		main.sky.season = season
		main.sky.set_local_hour(focus, float(Shot.arg("hour", "10")))
		print("view %s (season %.2f)" % [v, season])

	func _save(v: String) -> void:
		var img := Shot._vp.get_texture().get_image()
		var out := String(Shot.arg("views-out", "/tmp")).path_join("%s_%s.png" % [Shot.arg("views-prefix", "view"), v])
		DirAccess.make_dir_recursive_absolute(out.get_base_dir())
		img.save_png(out)
		print("Saved view to ", out)
