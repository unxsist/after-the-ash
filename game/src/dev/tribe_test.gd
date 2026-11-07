extends Node3D
## Tribe harness (Milestone 3).
##
## Planet mode (default): the real planet through main.tscn, a FakeVillage (or the real Village when it
## exists) at the first oasis and a Tribe of --count villagers. The tribe is simulated --age seconds at
## --hour before the shot.
##   godot --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/tribe_test.tscn -- \
##       --shot=the working notes --shot-size=1280x720 [--count=150] [--hour=18.5]
##       [--age=90] [--view=close|mid|far] [--heading=DEG] [--dist=M] [--pitch=DEG] [--sun-elev=DEG] [--tribe-hour=H]
##       [--real-village] [--bench]
##   or several shots from one planet load: --shots=NAME:VIEW:HOUR[:SUN_ELEV[:TRIBE_HOUR[:HEADING]]],...
## Lineup mode: every variant playing every clip (or one clip) on a patch of a 400 m planet at
## (0, 400, 0), standalone and quick.
##   ... -- --lineup [--clip=dance] [--time=day|dusk|night] [--phase=0.3] [--copies=3] [--shot=...]
##       [--variants=woman,man] [--cam=x,height,z --look=x,height,z --fov=DEG] [--sun=ELEV,AZI] [--still]
##       [--debug-view=N] [--yaw=DEG (each turns, 0 = facing the camera)] [--base-look (the concept sheet's colours)]
##       [--spacing=M] [--load=N] [--shader=name:value,...]
##
##   --bench   time the tribe's update for --count agents over 600 steps and quit
## Flat mode (headless, no GPU): a stand-in planet and the fake village; prints what people do at
## several hours and the CPU cost per step. Fast check of the behaviour:
##   godot --headless res://scenes/dev/tribe_test.tscn -- --flat [--count=150] [--age=90]

const R := 400.0

var main: Node3D
var data: PlanetData
var village: Node3D
var tribe: Tribe
var crowd: Crowd


func _ready() -> void:
	if Shot.args.has("flat"):
		_flat_sim.call_deferred()
		return
	if Shot.args.has("lineup"):
		_lineup()
		return
	Shot.hold()
	for kv in [["view", "low"], ["clouds", "0"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	main.data.generated.connect(_on_generated, CONNECT_DEFERRED)


# --- Lineup ------------------------------------------------------------------------------------------

func _lineup() -> void:
	LoadingScreen.finish()  # M8 villagers: the autoload covers the offscreen shot otherwise
	var tod := String(Shot.arg("time", "day"))
	_sky_and_lights(tod)
	_ground()
	crowd = Crowd.new()
	add_child(crowd)
	crowd.setup(64)
	crowd.follow_camera = true
	crowd.idle_variety = not Shot.args.has("plain-idle")
	if Shot.args.has("debug-view"):
		for v in crowd._variants:
			v.mat.set_shader_parameter("debug_view", int(Shot.arg("debug-view")))
	if Shot.args.has("shader"):  # --shader=name:value,... (crowd shader parameters, floats)
		for kv in String(Shot.arg("shader")).split(","):
			var pv := kv.split(":")
			for v in crowd._variants:
				v.mat.set_shader_parameter(pv[0], float(pv[1]))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(Shot.arg("seed", "3"))
	var clips: Array = crowd.clip_names
	var one := String(Shot.arg("clip", ""))
	var phase := float(Shot.arg("phase", "-1"))
	var cam := Camera3D.new()
	cam.fov = 38.0
	cam.near = 0.05
	add_child(cam)
	if one != "":
		# one clip: each variant a few times, varied looks and phases
		var copies := int(Shot.arg("copies", "2"))
		var names := _lineup_variants()
		var n := names.size() * copies
		var gap := float(Shot.arg("spacing", "1.05"))
		for i in n:
			var v: StringName = names[i % names.size()]
			var h := crowd.spawn(v)
			var x := (i - (n - 1) * 0.5) * gap
			var z := -0.9 * float(i / names.size())
			crowd.set_xform(h, _upright(x + z * 0.4, z, deg_to_rad(float(Shot.arg("yaw", "0")))))
			var look := Crowd.random_look(v, rng)
			if Shot.args.has("base-look"):
				look = Color(0.0, 1.0, 0.0, look.a)
			crowd.set_look(h, look)
			crowd.set_load(h, int(Shot.arg("load", str(1 + i % 3))))
			crowd.play(h, StringName(one), 1.0, phase if phase >= 0.0 else rng.randf())
		var w := n * gap
		cam.look_at_from_position(_surface(0.0, w * 0.75) + Vector3.UP * (1.6 + w * 0.08), _surface(0.0, -0.5) + Vector3.UP * 0.8)
	else:
		# grid: rows = variants (front to back), columns = clips
		var names := _lineup_variants()
		for r in names.size():
			var v: StringName = names[r]
			for c in clips.size():
				var h := crowd.spawn(v)
				var x := (c - (clips.size() - 1) * 0.5) * 1.6
				var z := -r * 1.9
				crowd.set_xform(h, _upright(x, z, 0.0))
				crowd.set_look(h, Crowd.random_look(v, rng))
				crowd.set_load(h, 1 + (r + c) % 3)
				crowd.play(h, StringName(clips[c]), 1.0, phase if phase >= 0.0 else rng.randf())
		cam.fov = 42.0
		cam.look_at_from_position(_surface(0.0, 9.0) + Vector3.UP * 7.5, _surface(0.0, -4.5) + Vector3.UP * 0.3)
	if Shot.args.has("cam"):
		# --cam=x,height,z --look=x,height,z (meters on the patch: x right, z toward the camera)
		var c := String(Shot.arg("cam")).split_floats(",")
		var l := String(Shot.arg("look", "0,1,0")).split_floats(",")
		cam.fov = float(Shot.arg("fov", "38"))
		cam.look_at_from_position(_surface(c[0], c[2]) + Vector3.UP * c[1], _surface(l[0], l[2]) + Vector3.UP * l[1])
	cam.current = true
	crowd.time = float(Shot.arg("t", "0"))
	if Shot.args.has("still"):
		crowd.clock_running = false
		crowd.settle()


## Variants in the lineup: --variants=a,b,... or all the crowd has.
func _lineup_variants() -> Array[StringName]:
	var out: Array[StringName] = []
	if Shot.args.has("variants"):
		for v in String(Shot.arg("variants")).split(",", false):
			out.append(StringName(v))
		return out
	return crowd.variant_names.duplicate()


func _surface(x: float, z: float) -> Vector3:
	return Vector3(x, R, z).normalized() * R


func _upright(x: float, z: float, yaw: float) -> Transform3D:
	var pos := _surface(x, z)
	var up := pos.normalized()
	var fwd := (Vector3(0, 0, 1) - up * up.z).normalized()
	var b := Basis(up.cross(fwd), up, fwd).rotated(up, yaw)
	return Transform3D(b, pos)


func _ground() -> void:
	var mesh := SphereMesh.new()
	mesh.radius = R
	mesh.height = R * 2.0
	mesh.radial_segments = 256
	mesh.rings = 128
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GROUND_SHADER
	mat.set_shader_parameter("moss_tex", load("res://assets/textures/vegetation/moss_surface.png"))
	mi.material_override = mat
	add_child(mi)


func _sky_and_lights(tod: String) -> void:
	var times := {"day": [Vector2(40, -125), Vector2(-30, 200)], "dusk": [Vector2(5, -150), Vector2(-10, 250)],
		"night": [Vector2(-35, 120), Vector2(42, 20)]}
	var t: Array = times.get(tod, times.day)
	if Shot.args.has("sun"):  # --sun=elevation,azimuth (degrees)
		var se := String(Shot.arg("sun")).split_floats(",")
		t = [Vector2(se[0], se[1]), t[1]]
	var sun_dir := _dir(t[0])
	var moon_dir := _dir(t[1])
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	var dusk := tod == "dusk"
	var sun_col := Color(1.0, 0.62, 0.36) if dusk else Color(1.0, 0.96, 0.9)
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)
	RenderingServer.global_shader_parameter_set("cloud_params", Vector4(82, 124, 0.0077, 0.0))
	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(-sun_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = sun_col
	sun.light_energy = 1.3 if dusk else 1.6
	sun.visible = sun_dir.y > -0.05
	sun.shadow_enabled = true
	sun.shadow_blur = 1.0
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)
	var moon := DirectionalLight3D.new()
	moon.basis = Basis.looking_at(-moon_dir, Vector3.UP)
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.light_energy = 0.14
	moon.visible = sun_dir.y < 0.0
	add_child(moon)
	if tod != "day":
		# a fire to see the firelight on them
		var fire := OmniLight3D.new()
		fire.light_color = Color(1.0, 0.58, 0.25)
		fire.light_energy = 3.0
		fire.omni_range = 9.0
		fire.shadow_enabled = true
		fire.position = _surface(0.0, 2.5) + Vector3.UP * 0.6
		add_child(fire)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = {"day": Color(0.42, 0.56, 0.76), "dusk": Color(0.55, 0.36, 0.3), "night": Color(0.02, 0.03, 0.06)}[tod]
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.02, 0.025, 0.035)
	env.ambient_light_energy = 0.15
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 0.85
	env.tonemap_white = 6.0
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = 1.4
	env.glow_enabled = true
	env.glow_intensity = 0.4
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.1
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _dir(elev_azi: Vector2) -> Vector3:
	var e := deg_to_rad(elev_azi.x)
	var a := deg_to_rad(elev_azi.y)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


const GROUND_SHADER := """
shader_type spatial;
#include "res://shaders/include/planet_light.gdshaderinc"
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec2 p = wpos.xz;
	vec3 moss = texture(moss_tex, p * 0.45).rgb * 0.75;
	vec3 earth = vec3(0.42, 0.33, 0.24) * (0.8 + 0.4 * vnoise(p * 1.7));
	float n = vnoise(p * 0.35) * 0.7 + vnoise(p * 1.3) * 0.3;
	ALBEDO = mix(earth, moss, smoothstep(0.45, 0.7, n));
	ROUGHNESS = 0.95;
	vec3 wn = normalize(wpos);
	EMISSION += ALBEDO * sky_ambient(wpos, wn);
}
"""


# --- Planet mode -------------------------------------------------------------------------------------

func _on_generated() -> void:
	data = main.data
	var o := data.oases[0]
	var center := Vector3(o.x, o.y, o.z).normalized()
	if not Shot.args.has("oasis-center"):
		center = _pick_site(o)
	_center = center
	var scatter: Scatter = main.get_node_or_null("Scatter")
	if Shot.args.has("real-village") and ResourceLoader.exists("res://src/tribe/village.gd"):
		village = (load("res://src/tribe/village.gd") as GDScript).new()
	else:
		village = FakeVillage.new()
	village.name = "Village"
	main.add_child(village)
	village.build(data, center, 38.0, scatter)
	if scatter:
		_clear_vegetation(scatter, center, 52.0)
	main.sky.paused = true
	var specs := _shot_specs()
	for spec in specs:
		await _prepare(spec)
		if Shot.args.has("bench"):
			_bench()
			get_tree().quit()
			return
		if Shot.active():
			await _capture(spec.path)
	if Shot.active():
		# exit hard: the planet scene can hang while shutting down (RD errors in a loop at 5+ GB),
		# which would hold the machine's heavy-job lock
		OS.kill(OS.get_process_id())
	else:
		Shot.release()


var _center := Vector3.UP


## One shot per entry of --shots=NAME:VIEW:HOUR[:SUN_ELEV[:TRIBE_HOUR[:HEADING]]],... (one planet load
## for all of them; files are <--shot base>_NAME.<ext>), or a single shot from --view, --hour, ...
func _shot_specs() -> Array:
	var base := String(Shot.arg("shot", "art/work/villagers/tribe.png"))
	var out := []
	if Shot.args.has("shots"):
		for item in String(Shot.arg("shots")).split(",", false):
			var f := item.split(":")
			var spec := {"view": f[1] if f.size() > 1 else "mid", "hour": float(f[2]) if f.size() > 2 else 12.0,
				"path": "%s_%s.%s" % [base.get_basename(), f[0], base.get_extension()]}
			if f.size() > 3 and f[3] != "":
				spec.sun_elev = float(f[3])
			if f.size() > 4 and f[4] != "":
				spec.tribe_hour = float(f[4])
			spec.heading = float(f[5]) if f.size() > 5 else float(Shot.arg("heading", "200"))
			out.append(spec)
		return out
	var spec := {"view": String(Shot.arg("view", "mid")), "hour": float(Shot.arg("hour", "18.5")), "path": base,
		"heading": float(Shot.arg("heading", "200"))}
	if Shot.args.has("sun-elev"):
		spec.sun_elev = float(Shot.arg("sun-elev"))
	if Shot.args.has("tribe-hour"):
		spec.tribe_hour = float(Shot.arg("tribe-hour"))
	return [spec]


## Sets the light and the hour, starts a fresh tribe at that hour, simulates --age seconds of its day,
## and frames the view.
func _prepare(spec: Dictionary) -> void:
	var hour: float = spec.hour
	main.sky.set_local_hour(_center, hour)
	if spec.has("sun_elev"):
		# golden light: the sun this many degrees above the horizon, the evening hour that gives it
		main.sky.set_sun_elevation(_center, spec.sun_elev)
		hour = main.sky.local_hour(_center)
	if spec.has("tribe_hour"):
		hour = spec.tribe_hour  # the tribe's rhythm, independent of the light
	print("tribe_test: %s: %s view, hour %.2f" % [spec.path.get_file(), spec.view, hour])
	if village.has_method("set_hour"):
		village.set_hour(hour)
	if tribe:
		tribe.queue_free()
		await get_tree().process_frame
	tribe = Tribe.new()
	tribe.name = "Tribe"
	tribe.manual = true
	main.add_child(tribe)
	tribe.set_hour(hour)
	tribe.setup(data, village, int(Shot.arg("count", "150")))
	var age := float(Shot.arg("age", "90"))
	var us := Time.get_ticks_usec()
	for i in int(age / 0.1):
		tribe.step(0.1)
	print("tribe_test: simulated %.0f s in %.0f ms (%d agents): %s" % [age, (Time.get_ticks_usec() - us) / 1000.0,
		tribe.agent_count(), tribe.stats()])
	_frame_view(_center, spec.view, spec.heading)
	tribe.manual = false


## Keeps the village clear of vegetation. Scatter.add_exclusion re-queues the tiles, but tiles whose
## cell averages didn't change take the quick path and never see the exclusion, so they are forced
## through a full pass here; then the scatter clock runs past the withering so the shot shows the clearing.
func _clear_vegetation(scatter: Scatter, center: Vector3, radius_m: float) -> void:
	scatter.add_exclusion(center, radius_m)
	var regions := {}
	var t := center.cross(Vector3.UP if absf(center.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := center.cross(t)
	for j in range(-6, 7):
		for i in range(-6, 7):
			var d := (center + (t * i + b * j) * (radius_m / 6.0) / data.radius).normalized()
			regions[PlanetData.region_of(d)] = true
	for key in regions:
		var tile = scatter._tiles.get(key)
		if tile:
			tile.seen = false
	scatter.refresh_regions(regions.keys(), true)
	var until := scatter.time + Scatter.WITHER_SECONDS + 1.0
	while scatter.time < until:
		scatter.time += 0.5
		scatter.update(INF)
	# and whatever still stands in the disc is hidden outright (dev harness only)
	var hidden := 0
	for key in regions:
		var tile = scatter._tiles.get(key)
		if tile == null:
			continue
		for slot in tile.slots:
			if slot == null:
				continue
			for ci in slot.chunks.size():
				var ch = slot.chunks[ci]
				if ch == null:
					continue
				var buf: PackedFloat32Array = ch.buf
				var changed := false
				for i in buf.size() / 16:
					var o := i * 16
					if buf[o] == 0.0 and buf[o + 5] == 0.0:
						continue
					var p := Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
					if p.normalized().angle_to(center) * data.radius < radius_m:
						for k in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
							buf[o + k] = 0.0
						changed = true
						hidden += 1
				if changed:
					ch.buf = buf
					ch.dirty = true
					scatter._flush(tile, slot, ci)
	print("tribe_test: cleared the village (%d plants hidden)" % hidden)


## Saves a frame of the shot viewport (relative paths: repo root).
func _capture(path: String) -> void:
	for i in int(Shot.arg("shot-frames", "6")):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	if not path.is_absolute_path():
		path = ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if path.ends_with(".jpg"):
		img.save_jpg(path, 0.9)
	else:
		img.save_png(path)
	print("Saved screenshot to ", path)


## Open, gentle, dry ground at the edge of the oasis' green (its heart is forest): the flattest spot on
## a few rings around it, preferring some life (grass) and land above the shore.
func _pick_site(o: Vector4) -> Vector3:
	var c := Vector3(o.x, o.y, o.z).normalized()
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_score := INF
	for ring in [0.0, 0.35, 0.6, 0.85, 1.1]:
		for i in 24:
			var a := i * TAU / 24.0
			var d := c if ring == 0.0 else c.rotated((t * cos(a) + b * sin(a)).normalized(), o.w * ring)
			var h := data.height_at(d)
			if h < 1.5 or h > 11.0:
				continue
			var rough := 0.0
			for k in 12:
				var dk := t * cos(k * TAU / 12.0) + b * sin(k * TAU / 12.0)
				for r in [12.0, 26.0]:
					var hk := data.height_at((d + dk * r / data.radius).normalized())
					rough += absf(hk - h) + (20.0 if hk < 0.8 else 0.0)
			# meadow, not forest and not ash: moderate life, little ash
			var surf := data.surface_at(d)
			var score := rough + absf(surf.g - 0.5) * 60.0 + surf.r * 40.0
			if score < best_score:
				best_score = score
				best = d
	print("tribe_test: village site at height %.1f m, score %.1f" % [data.height_at(best), best_score])
	return best


## close: ~15 m from the people at the fire, mid: ~60 m, far: ~150 m (distance and pitch exact).
const VIEWS := {"close": [15.0, -20.0], "mid": [60.0, -30.0], "far": [150.0, -40.0]}


func _frame_view(center: Vector3, view: String, heading_deg: float) -> void:
	var cam: PlanetCamera = main.camera
	var heading := deg_to_rad(heading_deg)
	var fire: Vector3 = center
	var fires: Array = village.pois_of(TribeDefs.Poi.FIRE)
	if not fires.is_empty():
		fire = (fires[0].pos as Vector3).normalized()
	var v: Array = VIEWS.get(view, VIEWS.mid)
	var dist := float(Shot.arg("dist", str(v[0])))
	var pitch := float(Shot.arg("pitch", str(v[1])))
	cam.pitch_override = pitch
	cam.look_from(fire if view != "far" else center, dist * sin(deg_to_rad(-pitch)), heading, 0.0)
	cam.snap()


func _process(_delta: float) -> void:
	# no spell bar in tribe shots (unless --ui)
	if main and main.get("caster") and not Shot.args.has("ui"):
		main.caster.enabled = false


func _bench() -> void:
	var t0 := Time.get_ticks_usec()
	var worst := 0
	for i in 600:
		var a := Time.get_ticks_usec()
		tribe.step(1.0 / 60.0)
		tribe.crowd.flush()
		worst = maxi(worst, Time.get_ticks_usec() - a)
	var total := Time.get_ticks_usec() - t0
	print("bench: %d agents, %.3f ms per step (avg), worst %.3f ms" % [tribe.agent_count(), total / 600.0 / 1000.0, worst / 1000.0])
	print("bench: ", tribe.stats())


# --- Flat mode -----------------------------------------------------------------------------------------

class FlatData extends PlanetData:
	func height_at(dir: Vector3) -> float:
		return 3.0 + 2.0 * sin(dir.x * 40.0) * cos(dir.z * 30.0)


func _flat_sim() -> void:
	var flat := FlatData.new()
	var center := Vector3(0.3, 0.8, 0.5).normalized()
	var v := FakeVillage.new()
	add_child(v)
	v.build(flat, center, 38.0)
	var count := int(Shot.arg("count", "150"))
	var age := float(Shot.arg("age", "90"))
	print("flat: %d places, %d huts, %d path points" % [v.pois.size(), v.pois_of(TribeDefs.Poi.HUT).size(),
		v.pois_of(TribeDefs.Poi.PATH).size()])
	for h in [6.5, 9.0, 12.5, 15.0, 18.5, 22.0, 1.0]:
		var t := Tribe.new()
		t.manual = true
		add_child(t)
		t.set_hour(h)
		t.setup(flat, v, count)
		var steps := int(age / 0.1)
		for i in steps:
			t.step(0.1)
		# then 60 fps frames as the game runs them: step + buffer upload
		var cpu := _cpu_ns()
		var worst := 0
		for i in 300:
			var c0 := _cpu_ns()
			t.step(1.0 / 60.0)
			t.crowd.flush()
			worst = maxi(worst, _cpu_ns() - c0)
		print("flat: %05.2f h  %.3f ms cpu per frame (worst %.2f)  %s" % [h, (_cpu_ns() - cpu) / 1e6 / 300.0, worst / 1e6, t.stats()])
		t.queue_free()
		await get_tree().process_frame
	get_tree().quit()


## CPU time of this thread (ns, Linux): wall time is useless on a loaded machine.
static func _cpu_ns() -> int:
	var f := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ)
	return int(f.get_line().split(" ")[0]) if f else 0
