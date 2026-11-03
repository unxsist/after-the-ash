extends Node3D
## Spell bar and target marker test: the bar over a rolling patch of ash and moss on a 400 m planet,
## centred on (0, 400, 0) so "up" is +Y and the planet lighting include works (like gallery.gd).
## The marker follows the mouse; keys 1-7 select (M7), Esc clears, D flashes "denied", M drains the mana.
## User args (after `--`):
##   --select=ID     start with a spell selected (rain, spring, wetland, seed, rootbind, uplift, volcano)
##   --mana=N        mana (of 100); spells above it dim
##   --tooltip=ID    show that slot's tooltip (or the orb's: --tooltip=mana)
##   --invalid       show the marker as an invalid target
##   --walk          (M7) the out-of-reach cue: a dotted path from a point behind the camera's left to the area
##   --pending       (M7) the marker as a pending order (dimmer, calmer)
##   --dist=M        camera distance to the marker (default 120)
##   --time=day|dusk|night
##   --selftest      check the bar's keys and signals, print PASS/FAIL and quit (headless is fine)
##   --planet        over the real planet instead: instances main.tscn (pass its flags too, e.g.
##                   --view=mid) and lays the marker on the terrain at --at=X,Y (screen fraction)
##   --cast=ID       (M7, with --planet) the game's caster casts ID there instead (free, no Liora), the
##                   simulation keeps real time at --fixed-fps 4, and --shot-frames count from the cast
## Screenshots: godot --rendering-driver vulkan res://scenes/dev/spell_bar_test.tscn -- --shot=x.png --ui

const R := 400.0
const PATCH := 360.0
const GRID := 180

var bar: SpellBar
var marker: TargetMarker
var _cam: Camera3D
var _mana := 100.0
var _ground: MeshInstance3D
var _noise := FastNoiseLite.new()
var _main: Node  # main.tscn in --planet mode
var _planet: PlanetData


func _ready() -> void:
	# The boot splash covers everything until someone says the world is ready.
	if not Shot.args.has("planet"):
		LoadingScreen.finish()
	marker = TargetMarker.new()
	add_child(marker)
	if Shot.args.has("planet"):
		_main = load("res://scenes/main.tscn").instantiate()
		add_child(_main)
		Shot.hold()
	else:
		_noise.seed = 3
		_noise.frequency = 0.012
		_noise.fractal_octaves = 4
		_lights(String(Shot.arg("time", "day")))
		_build_ground()
		_camera(float(Shot.arg("dist", "120")))
		_place_marker(Vector2(0, -8))

	var layer := CanvasLayer.new()
	layer.layer = 10
	Shot.ui_parent().add_child.call_deferred(layer)
	bar = SpellBar.new()
	layer.add_child(bar)
	bar.spell_selected.connect(_on_selected)
	bar.spell_cleared.connect(func() -> void: marker.set_spell(&""))

	_mana = float(Shot.arg("mana", "100"))
	_set_mana(_mana)
	var sel := StringName(Shot.arg("select", ""))
	if SpellDefs.SPELLS.has(sel):
		bar.set_selected(sel)
		_on_selected(sel)
	marker.set_valid(not Shot.args.has("invalid"))
	# M7: the out-of-reach cue and a pending order's look.
	if Shot.args.has("walk"):
		marker.set_walk(_surface(-48.0, 30.0), _surface(-14.0, 2.0))
	if Shot.args.has("pending"):
		marker.set_pending(true)
	var tip := StringName(Shot.arg("tooltip", ""))
	if SpellDefs.SPELLS.has(tip) or tip == &"mana":
		bar.show_tooltip.call_deferred(tip)
	if Shot.args.has("selftest"):
		_selftest.call_deferred()


func _on_selected(id: StringName) -> void:
	marker.set_spell(id)
	if float(SpellDefs.SPELLS[id]["cost"]) > _mana:
		bar.flash_denied(id)


func _set_mana(m: float) -> void:
	_mana = clampf(m, 0.0, SpellDefs.MANA_MAX)
	bar.set_mana(_mana, SpellDefs.MANA_MAX)
	for id in SpellDefs.ORDER:
		bar.set_affordable(id, float(SpellDefs.SPELLS[id]["cost"]) <= _mana)


func _process(delta: float) -> void:
	if _main and _planet == null:
		_wait_for_planet()
		return
	if Shot.active():
		return
	_set_mana(_mana + delta * 6.0)
	_aim(get_viewport().get_mouse_position())


## Lays the marker where the screen point `mp` meets the ground (marching along the view ray).
func _aim(mp: Vector2, cam: Camera3D = null) -> void:
	if cam == null:
		cam = get_viewport().get_camera_3d()
	var from := cam.project_ray_origin(mp)
	var dir := cam.project_ray_normal(mp)
	var t := 0.0
	var step := 1.0 if _planet == null else 2.0
	for i in 3000:
		var p := from + dir * t
		var g := _planet.surface_point(p.normalized(), true) if _planet else _surface(p.x, p.z)
		if p.length() <= g.length():
			marker.place(g, g.normalized())
			if _planet:
				marker.set_valid(_planet.height_at(g.normalized()) > 0.0 and not Shot.args.has("invalid"))
			else:
				marker.set_valid(_slope_ok(p.x, p.z) and not Shot.args.has("invalid"))
			return
		t += step


## --planet: once Main has generated the world and posed its camera, aim the marker for the shot.
func _wait_for_planet() -> void:
	var data: PlanetData = _main.get("data")
	if data == null or not data.is_ready() or _main.get("terrain") == null:
		return
	_planet = data
	await get_tree().process_frame
	await get_tree().process_frame
	var at := String(Shot.arg("at", "0.66,0.66")).split(",")
	var cam := Shot.view_camera()
	_aim(Vector2(float(at[0]), float(at[1])) * cam.get_viewport().get_visible_rect().size, cam)
	print("spell_bar_test: planet ready, marker at ", marker.global_position)
	var cast_id := StringName(Shot.arg("cast", ""))
	if cast_id != &"":
		while _main.get("caster") == null or _main.get("world") == null:
			await get_tree().process_frame
		marker.visible = false
		(_main.get("world") as WorldSim).fixed_steps_per_frame = 15
		var ok: bool = _main.get("caster").try_cast(cast_id, marker.global_position, true)
		print("spell_bar_test: cast ", cast_id, " ", ok)
	Shot.release()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).physical_keycode:
			KEY_D:
				for id in SpellDefs.ORDER:
					bar.flash_denied(id)
			KEY_M:
				_set_mana(_mana - 30.0)


func _selftest() -> void:
	await get_tree().process_frame
	var got: Array[String] = []
	bar.spell_selected.connect(func(id: StringName) -> void: got.append("sel:" + id))
	bar.spell_cleared.connect(func() -> void: got.append("clr"))
	for k in [KEY_1, KEY_1, KEY_7, KEY_4, KEY_ESCAPE, KEY_ESCAPE]:
		var ev := InputEventKey.new()
		ev.keycode = k
		ev.physical_keycode = k
		ev.pressed = true
		get_viewport().push_input(ev)
	var ok := got == ["sel:rain", "clr", "sel:volcano", "sel:seed", "clr"]
	print("keys: ", got, " ", ok)
	bar.set_selected(&"uplift")
	ok = ok and bar.selected() == &"uplift" and got.size() == 5
	bar.set_selected(&"")
	ok = ok and bar.selected() == &""
	var orb_script: GDScript = bar._orb.get_script()
	for v in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var h: float = orb_script.height_for_volume(v)
		var back := 3.0 * h * h - 2.0 * h * h * h
		print("volume %.2f -> height %.3f" % [v, h])
		ok = ok and absf(back - v) < 0.002
	print("SELFTEST ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)


# --- Scene -----------------------------------------------------------------------------------------

func _height(x: float, z: float) -> float:
	var n := _noise.get_noise_2d(x, z)
	var ridge := 1.0 - absf(_noise.get_noise_2d(x * 0.6 + 50.0, z * 0.6))
	return n * 9.0 + ridge * ridge * 6.0


## Ground point at tangent-plane coordinates (x, z) around the patch centre.
func _surface(x: float, z: float) -> Vector3:
	return Vector3(x, R, z).normalized() * (R + _height(x, z))


func _slope_ok(x: float, z: float) -> bool:
	var d := 2.0
	var gx := (_height(x + d, z) - _height(x - d, z)) / (2.0 * d)
	var gz := (_height(x, z + d) - _height(x, z - d)) / (2.0 * d)
	return Vector2(gx, gz).length() < 0.45


func _place_marker(xz: Vector2) -> void:
	var p := _surface(xz.x, xz.y)
	marker.place(p, p.normalized())


func _build_ground() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := PATCH / GRID
	for j in GRID + 1:
		for i in GRID + 1:
			var x := -PATCH * 0.5 + i * step
			var z := -PATCH * 0.5 + j * step
			st.set_uv(Vector2(x, z))
			st.add_vertex(_surface(x, z))
	for j in GRID:
		for i in GRID:
			var a := j * (GRID + 1) + i
			st.add_index(a)
			st.add_index(a + 1)
			st.add_index(a + GRID + 1)
			st.add_index(a + 1)
			st.add_index(a + GRID + 2)
			st.add_index(a + GRID + 1)
	st.generate_normals()
	st.generate_tangents()
	_ground = MeshInstance3D.new()
	_ground.mesh = st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GROUND_SHADER
	var tex := "res://assets/textures/vegetation/"
	mat.set_shader_parameter("ash_tex", load(tex + "ash_dust.png"))
	mat.set_shader_parameter("ash_nrm", load(tex + "ash_dust_n.png"))
	mat.set_shader_parameter("moss_tex", load(tex + "moss_surface.png"))
	mat.set_shader_parameter("moss_nrm", load(tex + "moss_surface_n.png"))
	_ground.material_override = mat
	add_child(_ground)

	# Sea around the patch, so the horizon reads like the planet.
	var sea := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = R - 2.0
	sphere.height = (R - 2.0) * 2.0
	sphere.radial_segments = 256
	sphere.rings = 128
	sea.mesh = sphere
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(0.05, 0.16, 0.24)
	sm.roughness = 0.15
	sea.material_override = sm
	add_child(sea)


func _lights(time_of_day: String) -> void:
	var sun_elev := {"day": 40.0, "dusk": 7.0, "night": -30.0}.get(time_of_day, 40.0) as float
	var sun_dir := _dir(sun_elev, -120.0)
	var moon_dir := _dir(40.0, 30.0)
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	var dusk := time_of_day == "dusk"
	var sun_col := Color(1.0, 0.62, 0.36) if dusk else Color(1.0, 0.96, 0.9)
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)

	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(-sun_dir, Vector3.UP)
	sun.light_color = sun_col
	sun.light_energy = 1.4 if dusk else 2.0
	sun.visible = sun_dir.y > -0.05
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 300.0
	add_child(sun)
	var moon := DirectionalLight3D.new()
	moon.basis = Basis.looking_at(-moon_dir, Vector3.UP)
	moon.light_color = Color(0.6, 0.72, 1.0)
	moon.light_energy = 0.22
	moon.visible = sun_dir.y < 0.0
	add_child(moon)

	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	match time_of_day:
		"dusk":
			sm.sky_top_color = Color(0.07, 0.11, 0.28)
			sm.sky_horizon_color = Color(0.92, 0.5, 0.28)
		"night":
			sm.sky_top_color = Color(0.004, 0.007, 0.018)
			sm.sky_horizon_color = Color(0.02, 0.03, 0.06)
		_:
			sm.sky_top_color = Color(0.22, 0.42, 0.75)
			sm.sky_horizon_color = Color(0.68, 0.78, 0.9)
	sm.ground_horizon_color = sm.sky_horizon_color
	sm.ground_bottom_color = sm.sky_horizon_color.lerp(sm.sky_top_color, 0.3)
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 0.9
	env.fog_enabled = true
	env.fog_density = 0.0015
	env.fog_aerial_perspective = 0.6
	env.fog_sky_affect = 0.0
	env.fog_light_color = sm.sky_horizon_color
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _dir(elev: float, azi: float) -> Vector3:
	var e := deg_to_rad(elev)
	var a := deg_to_rad(azi)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


func _camera(dist: float) -> void:
	_cam = Camera3D.new()
	_cam.fov = 55.0
	_cam.near = 0.5
	_cam.far = 4000.0
	add_child(_cam)
	# The marker sits a little above the middle of the screen, clear of the bar.
	var target := _surface(0.0, -8.0)
	var eye := target + Vector3(0.0, dist * 0.64, dist * 0.77)
	_cam.look_at_from_position(eye, target + Vector3(0, -dist * 0.05, dist * 0.06), Vector3.UP)
	_cam.current = true


const GROUND_SHADER := """
shader_type spatial;
#include "res://shaders/include/planet_light.gdshaderinc"
uniform sampler2D ash_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ash_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 wpos;
varying vec3 wnrm;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec2 p = wpos.xz;
	vec3 ash = texture(ash_tex, p / 8.0).rgb * vec3(0.5, 0.5, 0.52);
	ash *= 0.8 + 0.4 * vnoise(p * 0.05);
	vec3 moss = texture(moss_tex, p / 3.0).rgb * 0.8;
	float n = vnoise(p * 0.02) * 0.7 + vnoise(p * 0.09) * 0.3;
	float green = smoothstep(0.55, 0.7, n) * smoothstep(40.0, 10.0, length(p - vec2(60.0, -50.0)) * 0.4);
	ALBEDO = mix(ash, moss, green);
	NORMAL_MAP = mix(texture(ash_nrm, p / 8.0).rgb, texture(moss_nrm, p / 3.0).rgb, green);
	ROUGHNESS = 0.95;
	EMISSION += ALBEDO * sky_ambient(wpos, normalize(wpos));
}
"""
