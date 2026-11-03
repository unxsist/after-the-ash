extends Node3D
## Spell effect test bench: one SpellFx effect on a patch of a 400 m planet, centred on (0, 400, 0)
## so "up" is +Y and the planet lighting works, with a few trees and rocks for scale.
## User args (after `--`):
##   --fx=rain|volcano|steam|sprout|cast|uplift|spring|wetland|rootbind|all   (default volcano; M7: rain is the
##        gentle soaking, Caster.RAIN_DENSITY)
##   --time=day|dusk|night
##   --age=SECONDS   run the effect this long before the screenshot, then freeze it
##   --cam=X,Y,Z --look=X,Y,Z   camera and target in metres east, up, south of the site
##   --tilt=DEG      move the site that far around the planet (checks effects off the +Y axis)
## Works with the Shot autoload, e.g.
##   godot --rendering-driver vulkan res://scenes/dev/fx_test.tscn -- --fx=volcano --shot=x.png

const R := 400.0
const CATALOG := "res://assets/models/catalog.json"
const GROUND_SHADER := preload("res://src/dev/gallery.gd").GROUND_SHADER

## Per effect: site offset (east, south), camera, look target, default age.
const SETUPS := {
	"rain": {"at": Vector2(0, 0), "cam": Vector3(0, 32, 110), "look": Vector3(0, 30, 0), "age": 9.0},
	"volcano": {"at": Vector2(0, 0), "cam": Vector3(-15, 18, 88), "look": Vector3(0, 38, 0), "age": 10.0},
	"steam": {"at": Vector2(0, 0), "cam": Vector3(0, 6, 26), "look": Vector3(0, 6, 0), "age": 2.5},
	"sprout": {"at": Vector2(0, 0), "cam": Vector3(0, 3.5, 14), "look": Vector3(0, 1.5, 0), "age": 1.3},
	"cast": {"at": Vector2(0, 0), "cam": Vector3(0, 14, 34), "look": Vector3(0, 2, 0), "age": 0.4},
	"uplift": {"at": Vector2(0, 0), "cam": Vector3(0, 24, 78), "look": Vector3(0, 4, 0), "age": 5.0},
	"spring": {"at": Vector2(0, 0), "cam": Vector3(0, 4, 13), "look": Vector3(0, 1.0, 0), "age": 6.0},
	"wetland": {"at": Vector2(0, 0), "cam": Vector3(0, 13, 36), "look": Vector3(0, 0.5, 0), "age": 4.0},
	"rootbind": {"at": Vector2(0, 0), "cam": Vector3(0, 15, 32), "look": Vector3(0, 0.0, 0), "age": 1.8},
	"all": {"cam": Vector3(0, 70, 190), "look": Vector3(0, 20, 0), "age": 6.0},
}
## Where each effect stands in --fx=all.
const ALL_AT := {
	"volcano": Vector2(-10, -40), "rain": Vector2(70, -20), "uplift": Vector2(-75, 10),
	"steam": Vector2(20, 30), "sprout": Vector2(-20, 50), "cast": Vector2(40, 55), "spring": Vector2(0, 70),
}
const TIMES := {
	"day": {"sun": Vector2(36, -55), "moon": Vector2(-30, 200)},
	"dusk": {"sun": Vector2(5, -150), "moon": Vector2(-10, 250)},
	"night": {"sun": Vector2(-35, 120), "moon": Vector2(42, 20)},
}

var kind := "volcano"
var time_of_day := "day"
## The site's frame: up, east and south on the planet.
var frame := Basis.IDENTITY
var effects: Array[FxEffect] = []
## Latest camera-shake hint from the volcano (a real camera would use it).
var _shake := 0.0


func _ready() -> void:
	Shot.hold()
	# The boot splash covers everything until someone says the world is ready.
	LoadingScreen.finish()
	kind = String(Shot.arg("fx", "volcano"))
	SpellFx.ground_collision = Shot.arg("collide", "1") != "0"
	time_of_day = String(Shot.arg("time", "day"))
	frame = Basis(Vector3.RIGHT, deg_to_rad(float(Shot.arg("tilt", "0"))))
	_sky_and_lights()
	_ground()
	_props()
	var setup: Dictionary = SETUPS.get(kind, SETUPS.volcano)
	_camera(_vec(Shot.arg("cam", ""), setup.cam), _vec(Shot.arg("look", ""), setup.look))
	if kind == "volcano" or kind == "all":
		_cone(ALL_AT.volcano if kind == "all" else Vector2.ZERO)
	# Let the heightfields under the effects see the ground before anything falls.
	for i in 3:
		await get_tree().process_frame
	if kind == "all":
		for k in ALL_AT:
			_spawn(k, ALL_AT[k])
	else:
		_spawn(kind, setup.at)
	var age := float(Shot.arg("age", str(setup.age)))
	if Shot.args.has("live"):
		# Real time instead of fast-forwarding (slow on the dev VM, but exercises the normal path).
		while effects.any(func(f: Variant) -> bool: return is_instance_valid(f) and f.age < age):
			await get_tree().process_frame
		age = 0.0
	else:
		# Frozen from the start: a frame takes seconds here, and must not count as effect time.
		for fx in effects:
			fx.set_paused(true)
		for i in 2:
			await get_tree().process_frame
	if age > 0.0:
		for fx in effects:
			fx.fast_forward(age)
		while effects.any(func(f: Variant) -> bool: return is_instance_valid(f) and f.fast_forwarding()):
			await get_tree().process_frame
	for fx in effects:
		if is_instance_valid(fx):
			fx.set_paused(true)
			if Shot.args.has("debug-fx"):
				print("%s age=%.2f ended=%s" % [fx.name, fx.age, fx.has_ended()])
				for d in fx.find_children("*", "Decal", false, false):
					print("  decal size=%s mod=%s energy=%.2f" % [d.size, d.modulate, d.emission_energy])
				for p in fx._all:
					print("%s/%s emitting=%s ratio=%.2f amount=%d" % [fx.name, p.name, p.emitting, p.amount_ratio, p.amount])
	Shot.release()


func _spawn(k: String, at: Vector2) -> void:
	var pos := surface(at.x, at.y)
	if k == "volcano":
		pos += pos.normalized() * 9.0  # the vent on top of the cone
	var up := pos.normalized()
	var fx: FxEffect
	match k:
		"rain":
			fx = SpellFx.rain(self, pos, up, SpellDefs.SPELLS[&"rain"].radius_m, SpellDefs.SPELLS[&"rain"].duration_s,
					Caster.RAIN_DENSITY)
		"volcano":
			fx = SpellFx.volcano(self, pos, up, SpellDefs.SPELLS[&"volcano"].duration_s)
			fx.shake.connect(func(s: float) -> void: _shake = s)
		"steam":
			fx = SpellFx.steam(self, pos, up, 1.0)
		"sprout":
			fx = SpellFx.sprout(self, pos, up)
		"cast":
			fx = SpellFx.cast(self, pos, up, SpellDefs.color_of(&"rain"), 12.0)
		"uplift":
			fx = SpellFx.uplift(self, pos, up, SpellDefs.SPELLS[&"uplift"].radius_m, SpellDefs.SPELLS[&"uplift"].duration_s)
		"spring":
			fx = SpellFx.spring(self, pos, up)
		"wetland":
			fx = SpellFx.wetland(self, pos, up, SpellDefs.SPELLS[&"wetland"].radius_m, SpellDefs.SPELLS[&"wetland"].duration_s)
		"rootbind":
			fx = SpellFx.rootbind(self, pos, up, SpellDefs.SPELLS[&"rootbind"].radius_m, SpellDefs.SPELLS[&"rootbind"].duration_s)
	if fx:
		effects.append(fx)


## Point on the planet surface `east` and `south` metres from the site.
func surface(east: float, south: float) -> Vector3:
	return (frame * Vector3(east, R, south)).normalized() * R


## Transform standing upright on the planet at `pos`, with a yaw and uniform scale.
func upright(pos: Vector3, yaw: float, s: float) -> Transform3D:
	var up := pos.normalized()
	var fwd := up.cross(frame.x).normalized()
	var b := Basis(up.cross(fwd), up, -fwd).orthonormalized()
	return Transform3D(b.rotated(up, yaw).scaled(Vector3.ONE * s), pos - up * 0.05)


func _vec(s: Variant, fallback: Vector3) -> Vector3:
	var parts := String(s).split(",")
	if parts.size() != 3:
		return fallback
	return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))


## Trees and rocks around the site for scale.
func _props() -> void:
	var catalog := {}
	for a in JSON.parse_string(FileAccess.get_file_as_string(CATALOG)):
		catalog[a.id] = a
	var spots := [
		["bloom_oak", -34, -12], ["bloom_cypress", 30, -22], ["bloom_beech", 44, 8], ["bloom_thuja", -48, 14],
		["rock_boulder_round", 16, 14], ["bloom_bush_round", -12, 18], ["rock_medium_a", 7, 9],
		["ash_stilled_tall", -22, -46], ["bloom_cypress", 55, -40], ["rock_boulder_flat", -40, 40],
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for s in spots:
		if not catalog.has(s[0]):
			continue
		var inst: Node3D = load(catalog[s[0]].scene).instantiate()
		add_child(inst)
		inst.global_transform = upright(surface(s[1], s[2]), rng.randf() * TAU, 1.0)


## A low cinder cone for the volcano to stand on (the game raises the real one).
func _cone(at: Vector2) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 4.0
	mesh.bottom_radius = 30.0
	mesh.height = 10.0
	mesh.radial_segments = 48
	mesh.rings = 4
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = CONE_SHADER
	mat.set_shader_parameter("ash_tex", load("res://assets/textures/vegetation/ash_dust.png"))
	mi.material_override = mat
	add_child(mi)
	var p := surface(at.x, at.y)
	mi.global_transform = upright(p + p.normalized() * 4.0, 0.0, 1.0)


func _ground() -> void:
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
	# Ash to the east of the site, living ground to the west (in the ground shader's world x).
	mat.set_shader_parameter("ash_from_x", 6.0 if frame == Basis.IDENTITY else 1e5)
	mi.material_override = mat
	add_child(mi)


func _sky_and_lights() -> void:
	var t: Dictionary = TIMES.get(time_of_day, TIMES.day)
	var sun_dir := frame * _dir(t.sun)
	var moon_dir := frame * _dir(t.moon)
	var overcast := kind == "rain"
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	SpellFx.wind = frame * Vector3(1.2, 0.0, 0.5)
	RenderingServer.global_shader_parameter_set("wind", SpellFx.wind)
	# No cloud field here: a black weather map keeps cloud_shadow() at 1.
	var black := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	var cube := Cubemap.new()
	cube.create_from_images([black, black, black, black, black, black])
	RenderingServer.global_shader_parameter_set("weather_map", cube)
	var dusk := time_of_day == "dusk"
	var sun_col := Color(1.0, 0.62, 0.36) if dusk else Color(1.0, 0.96, 0.9)
	if overcast:
		sun_col = sun_col * 0.45
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)

	var up := frame.y
	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(-sun_dir, up if absf(sun_dir.dot(up)) < 0.99 else frame.z)
	sun.light_color = sun_col
	sun.light_energy = (1.1 if dusk else 1.6) * (0.6 if overcast else 1.0)
	sun.visible = sun_dir.dot(up) > -0.05
	sun.shadow_enabled = true
	sun.shadow_blur = 1.2
	sun.directional_shadow_max_distance = 200.0
	add_child(sun)
	var moon := DirectionalLight3D.new()
	moon.basis = Basis.looking_at(-moon_dir, up)
	moon.light_color = Color(0.6, 0.72, 1.0)
	moon.light_energy = 0.2
	moon.visible = sun_dir.dot(up) < 0.0 and moon_dir.dot(up) > 0.0
	add_child(moon)

	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	match time_of_day:
		"dusk":
			sm.sky_top_color = Color(0.07, 0.11, 0.28)
			sm.sky_horizon_color = Color(0.92, 0.5, 0.28)
			sm.sky_curve = 0.08
		"night":
			sm.sky_top_color = Color(0.004, 0.007, 0.018)
			sm.sky_horizon_color = Color(0.02, 0.03, 0.06)
		_:
			sm.sky_top_color = Color(0.22, 0.42, 0.75)
			sm.sky_horizon_color = Color(0.68, 0.78, 0.9)
	if overcast:
		sm.sky_top_color = sm.sky_top_color.lerp(Color(0.32, 0.35, 0.4), 0.8) * (0.8 if time_of_day == "day" else 0.4)
		sm.sky_horizon_color = sm.sky_horizon_color.lerp(Color(0.55, 0.58, 0.62), 0.7) * (0.85 if time_of_day == "day" else 0.4)
	sm.ground_horizon_color = sm.sky_horizon_color
	sm.ground_bottom_color = sm.sky_horizon_color.lerp(sm.sky_top_color, 0.3)
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.ambient_light_energy = 0.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 0.85
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.0016 if dusk else 0.002
	env.fog_aerial_perspective = 0.6
	env.fog_sky_affect = 0.0
	env.fog_light_color = sm.sky_horizon_color
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _dir(elev_azi: Vector2) -> Vector3:
	var e := deg_to_rad(elev_azi.x)
	var a := deg_to_rad(elev_azi.y)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


func _camera(eye: Vector3, look: Vector3) -> void:
	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.near = 0.1
	cam.far = 3000.0
	add_child(cam)
	var e := surface(eye.x, eye.z)
	var l := surface(look.x, look.z)
	cam.look_at_from_position(e + e.normalized() * eye.y, l + l.normalized() * look.y, frame.y)
	cam.current = true


const CONE_SHADER := """
shader_type spatial;
#include "res://shaders/include/planet_light.gdshaderinc"
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	ALBEDO = texture(ash_tex, wpos.xz * 0.15).rgb * vec3(0.24, 0.22, 0.21);
	ROUGHNESS = 0.9;
	EMISSION += ALBEDO * sky_ambient(wpos, normalize(wpos));
}
"""

