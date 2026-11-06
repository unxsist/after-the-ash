extends Node3D
## Heroine harness (src/heroine/heroine.gd). Two modes, both capture their own frames (Shot viewport)
## and quit:
##
## (a) Turntable on a patch of a 400 m sphere at (0, 400, 0) (up = +Y, like the gallery):
##   godot --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/heroine_test.tscn -- \
##       --shot=the working notes --shot-size=1280x720 \
##       [--anim=idle|look|walk|run|glide|cast|channel] [--time=day|dusk|night]
##       [--cam=portrait|face|bust|staff|feet|close|side|mid|far|vfar|arc|glide|land, a comma list]
##       [--turn=0,120,240] [--at=1.2,1.8] [--fps=4] [--step=0.1]
##   --sets="day:idle:portrait,close:-25,160:0.6;dusk:cast:arc:-20:0.8,1.1" renders several groups in one
##   run (time:anim:cams:turns:ats per group).
##   --turn: camera angles around her (degrees, 0 = in front); --at: capture times (seconds after the
##   animation starts; the cast's light leaves the staff at 0.86 s). Files: <shot>_<anim>_<cam>_<turn>_<at>.jpg
##
## (b) --planet: the real planet, the heroine standing at the first oasis, seen from 20, 60 and 150 m:
##   godot --rendering-driver vulkan --fixed-fps 4 res://scenes/dev/heroine_test.tscn -- --planet \
##       --shot=the working notes --shot-size=1280x720 [--dists=20,60,150]
##       [--hours=16.5,18.6] [--cast] [--heading=DEG] [--cine]
##   --cine: frame like the cinematic's opening shot (--dists are then camera heights, e.g. 16).
##   M7: --glide (see below) and --run (a run back past the spot, captured at --run-at=1.6 seconds).
##   She faces out over the ash from the edge of the oasis; --cast adds a cast at the first distance.
##
## Pass --fixed-fps 4 (before --): every frame then advances the clock by --step seconds (slowed with
## Engine.time_scale), so animation times and particles are exact.
##
## Milestone 7 (liora): --anim=run sends her 80 m ahead (she speeds up into the run; the camera keeps its
## offset to her, as for walk); --anim=glide is the spirit glide to --target (default 0,-40; cam `glide`
## frames the whole flight from the side). In --planet mode, --glide adds a glide out over the ash after
## the shots (captured at --glide-at=0.4,1.2,2.4 seconds, with the camera following her). Live keys while
## the window is open (no --shot): G glides 40 m ahead, R runs 30 m ahead, W walks 8 m ahead.

const R := 400.0
const GALLERY := preload("res://src/dev/gallery.gd")
const TIMES := {
	"day": {"sun": Vector2(38, -120), "moon": Vector2(-30, 200)},
	"dusk": {"sun": Vector2(7, -150), "moon": Vector2(-10, 250)},
	"night": {"sun": Vector2(-35, 120), "moon": Vector2(40, 30)},
}

var hero: Heroine
var cam: Camera3D
var main: Node3D
var data: PlanetData
var _base := ""
var _clock := 0.0


func _ready() -> void:
	Shot.hold()
	_base = String(Shot.arg("shot", "the working notes")).get_basename()
	var fps := float(Shot.arg("fps", "4"))
	Engine.time_scale = float(Shot.arg("step", "0.1")) * fps
	if Shot.args.has("planet"):
		_planet()
	else:
		_turntable()


# --- (a) Turntable --------------------------------------------------------------------------------

func _turntable() -> void:
	var time_of_day := String(Shot.arg("time", "day"))
	var before := get_children()
	_lights(time_of_day)
	for n in get_children():
		if not before.has(n):
			_light_nodes.append(n)
	var ground := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = R
	mesh.height = R * 2.0
	mesh.radial_segments = 512
	mesh.rings = 256
	ground.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GALLERY.GROUND_SHADER
	mat.set_shader_parameter("moss_tex", load("res://assets/textures/vegetation/moss_surface.png"))
	mat.set_shader_parameter("ash_tex", load("res://assets/textures/vegetation/ash_dust.png"))
	mat.set_shader_parameter("ash_from_x", 2.5)
	ground.material_override = mat
	add_child(ground)
	hero = Heroine.new()
	add_child(hero)
	hero.setup(null)
	hero.sun_direction = _dir(TIMES.get(String(Shot.arg("time", "day")), TIMES.day).sun)
	hero.place(Vector3.UP, Vector3.FORWARD)
	cam = Camera3D.new()
	cam.fov = 38.0
	cam.near = 0.05
	cam.far = 4000.0
	add_child(cam)
	cam.current = true
	await _run_turntable()
	_quit()


func _run_turntable() -> void:
	await _frames(2)
	# --sets="time:anim:cams:turns:ats;..." renders several groups in one run (starting Godot and
	# compiling the shaders is the slow part). Files: <shot>_<time>_<anim>_<cam>_<turn>_<at>.jpg
	if Shot.args.has("sets"):
		for group in String(Shot.arg("sets", "")).split(";", false):
			var f := group.split(":")
			_set_lights(f[0])
			await _frames(2)
			await _run_group(f[1], f[2], _floats(f[3]), _floats(f[4]), f[0] + "_")
		return
	# --cam takes a list.
	await _run_group(String(Shot.arg("anim", "idle")), String(Shot.arg("cam", "close")),
		_floats(String(Shot.arg("turn", "20"))), _floats(String(Shot.arg("at", "1.0"))), "")


func _run_group(anim: String, cams: String, turns: Array[float], ats: Array[float], tag: String) -> void:
	for cam_name in cams.split(","):
		for turn in turns:
			for at in ats:
				await _start(anim)
				_place_camera(cam_name, turn)
				await _wait_until(at)
				if Shot.args.has("measure-gpu"):
					await _measure_gpu("%s%s %s %d" % [tag, anim, cam_name, int(turn)])
				await _capture("%s_%s%s_%s_%03d_%04.2f.jpg" % [_base, tag, anim, cam_name, int(turn), at])


## M8: --measure-gpu prints the GPU time of a framing before capturing it (the turntable is almost only her).
func _measure_gpu(label: String) -> void:
	var rid := (Shot.ui_parent() as SubViewport).get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	await _frames(20)
	var total := 0.0
	for i in 60:
		await get_tree().process_frame
		total += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	print("heroine_test: gpu %s %.2f ms" % [label, total / 60.0])


var _light_nodes: Array[Node] = []


## Swaps the lights and sky for another time of day (for --sets).
func _set_lights(time_of_day: String) -> void:
	for n in _light_nodes:
		n.queue_free()
	var before := get_children()
	_lights(time_of_day)
	_light_nodes.clear()
	for n in get_children():
		if not before.has(n):
			_light_nodes.append(n)
	hero.sun_direction = _dir(TIMES.get(time_of_day, TIMES.day).sun)


func _start(anim: String) -> void:
	_anim_name = anim
	_cam_anchor = Vector3(0, R, 0)
	for n in get_children():
		if n is HeroineStreak:
			n.queue_free()
	hero.place(Vector3.UP, Vector3.FORWARD)
	await _frames(1)
	_clock = 0.0
	match anim:
		"cast":
			var tg := _floats(String(Shot.arg("target", "-7,-13")))
			hero.play_cast(Vector3(tg[0], R, tg[1]).normalized() * R, Color(0.45, 0.78, 0.98))
		"walk":
			hero.walk_to(Vector3(0.0, R, -60.0).normalized())
		"run":
			hero.walk_to(Vector3(0.0, R, -80.0).normalized())
		"glide":
			hero._glide_cool = 0.0
			hero.glide_to(_glide_target().normalized())
		"channel":
			hero.set_channeling(true)
		"look":
			hero._anim.play(&"look", 0.0)
		_:
			hero._anim.play(&"idle", 0.0)
	hero._anim.advance(0.0)


func _place_camera(cam_name: String, turn: float) -> void:
	var presets := {
		"face": [0.95, 1.58, 1.6, 0.0],
		"portrait": [0.62, 1.575, 1.6, 0.0],
		"bust": [1.6, 1.38, 1.5, 0.0],
		"staff": [0.95, 1.84, 1.86, 0.0],
		"feet": [1.3, 0.22, 0.55, 0.0],
		"top": [1.7, 1.25, 3.3, 0.0],  # M8: from above, as the god's-eye cameras see her
		"close": [3.6, 1.0, 1.25, 0.0],
		"mid": [11.0, 0.9, 6.0, 0.0],
		"side": [7.5, 1.3, 2.4, 0.0],
		"far": [38.0, 0.9, 28.0, 0.0],
		"vfar": [90.0, 0.9, 100.0, 0.0],
	}
	if cam_name == "land":
		# Close on where the glide comes down (she re-forms there).
		var lt := _glide_target().normalized() * R  # on the sphere, where she lands
		var lup := lt.normalized()
		var la := deg_to_rad(turn)
		var lback := Vector3(0, R, 0) - lt
		lback = (lback - lup * lback.dot(lup)).normalized()
		var lside := lback.cross(lup).normalized()
		var ldir := (lback * cos(la) + lside * sin(la)).normalized()
		cam.look_at_from_position(lt + ldir * 4.6 + lup * 1.7, lt + lup * 0.95, lup)
		return
	if cam_name == "glide":
		# From the side of the whole flight, a little above it.
		var g3 := _glide_target() - Vector3(0, R, 0)
		var gmid := g3 * 0.5
		var gside := Vector3(-g3.z, 0.0, g3.x).normalized().rotated(Vector3.UP, deg_to_rad(turn))
		var gd := g3.length()
		cam.look_at_from_position(Vector3(0, R, 0) + gmid + gside * gd * 0.85 + Vector3.UP * gd * 0.16,
			Vector3(0, R + 1.6, 0) + gmid, Vector3.UP)
		return
	if cam_name == "arc":
		# Across the cast's arc: her and the target both in frame.
		var tg := _floats(String(Shot.arg("target", "-7,-13")))
		var t3 := Vector3(tg[0], 0.0, tg[1])
		var mid := t3 * 0.5
		var side := Vector3(-t3.z, 0.0, t3.x).normalized().rotated(Vector3.UP, deg_to_rad(turn))
		var d := t3.length()
		cam.look_at_from_position(Vector3(0, R, 0) + mid + side * d * 1.25 + Vector3.UP * d * 0.35,
			Vector3(0, R + 2.0, 0) + mid, Vector3.UP)
		return
	var p: Array = presets.get(cam_name, presets.close)
	var a := deg_to_rad(turn)
	var target := Vector3(0.0, R + p[1], 0.0)
	var eye := Vector3(sin(a) * p[0], R + p[2], -cos(a) * p[0])
	if cam_name == "staff":
		# Around the staff's crown (the crystal between its leaves).
		target = hero.staff_tip() + Vector3(0.0, -0.04, 0.0)
		eye = target + Vector3(sin(a) * p[0], 0.05, -cos(a) * p[0])
	cam.look_at_from_position(eye, target, Vector3.UP)


func _glide_target() -> Vector3:
	var tg := _floats(String(Shot.arg("target", "0,-40")))
	return Vector3(tg[0], R, tg[1])


func _unhandled_key_input(event: InputEvent) -> void:
	# Dev keys (the window open, no --shot): G glides, R runs, W walks.
	var k := event as InputEventKey
	if hero == null or not k.pressed or k.echo:
		return
	var up := hero.dir
	var ahead := func(m: float) -> Vector3: return (up + hero.facing * m / R).normalized()
	match k.physical_keycode:
		KEY_G:
			print("heroine_test: glide ", hero.glide_to(ahead.call(40.0)))
		KEY_R:
			hero.walk_to(ahead.call(30.0))
		KEY_W:
			hero.walk_to(ahead.call(8.0))


var _anim_name := ""


func _process(delta: float) -> void:
	_clock += delta
	# Keep the turntable camera on her as she walks or runs (it follows at the same offset).
	if hero and cam and _anim_name in ["walk", "run"] and not Shot.args.has("planet"):
		var off := cam.global_position - _cam_anchor
		_cam_anchor = hero.global_position
		cam.global_position = _cam_anchor + off


var _cam_anchor := Vector3(0, R, 0)
var _cine := false


func _lights(time_of_day: String) -> void:
	var t: Dictionary = TIMES.get(time_of_day, TIMES.day)
	var sun_dir := _dir(t.sun)
	var moon_dir := _dir(t.moon)
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	RenderingServer.global_shader_parameter_set("wind", Vector3(1.2, 0.0, 0.4))
	var dusk := time_of_day == "dusk"
	var sun_col := Color(1.0, 0.62, 0.36) if dusk else Color(1.0, 0.96, 0.9)
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)
	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(-sun_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = sun_col
	sun.light_energy = 1.4 if dusk else 2.0
	sun.visible = sun_dir.y > -0.05
	sun.shadow_enabled = true
	sun.shadow_blur = 1.0
	sun.directional_shadow_max_distance = 40.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	add_child(sun)
	var moon := DirectionalLight3D.new()
	moon.basis = Basis.looking_at(-moon_dir, Vector3.UP)
	moon.light_color = Color(0.6, 0.72, 1.0)
	moon.light_energy = 0.25
	moon.visible = sun_dir.y < 0.0 and moon_dir.y > 0.0
	moon.shadow_enabled = true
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
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = 1.2
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.002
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


# --- (b) The real planet ---------------------------------------------------------------------------

func _planet() -> void:
	for kv in [["view", "low"], ["clouds", "0"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	main.data.generated.connect(_on_generated, CONNECT_DEFERRED)


func _on_generated() -> void:
	data = main.data
	main.sky.paused = true
	var spot := _pick_spot()
	var o := data.oases[0]
	# She faces out over the ash, the oasis at her back; the camera stands in front of her.
	var out := (spot - Vector3(o.x, o.y, o.z).normalized()).normalized()
	out = (out - spot * out.dot(spot)).normalized()
	var turn := deg_to_rad(float(Shot.arg("heading", "0")))
	var face := out.rotated(spot, turn)
	hero = Heroine.new()
	main.add_child(hero)
	hero.setup(data)
	hero.place(spot, face)
	hero.set_idle_spot(spot)
	cam = Camera3D.new()
	cam.fov = 50.0 if Shot.args.has("cine") else 45.0
	cam.near = 0.1
	cam.far = 12000.0
	add_child(cam)
	cam.current = true
	await _frames(4)
	# A distance with a "c" suffix (e.g. 16c) is framed like the cinematic's opening shot.
	var dist_args := String(Shot.arg("dists", "20,60,150")).split(",", false)
	var dists := _floats(String(Shot.arg("dists", "20,60,150")).replace("c", ""))
	for hour in _floats(String(Shot.arg("hours", Shot.arg("hour", "16.5")))):
		main.sky.set_local_hour(spot, hour)
		for di in dists.size():
			var d := dists[di]
			_cine = Shot.args.has("cine") or dist_args[di].ends_with("c")
			cam.fov = 50.0 if _cine else 45.0
			_frame_planet(spot, face, d)
			if Shot.args.has("cast") and d == dists[0]:
				var target := data.surface_point((spot + face * 16.0 / data.radius + face.cross(spot) * 6.0 / data.radius).normalized())
				_clock = 0.0
				hero.play_cast(target, Color(0.5, 0.82, 0.32))
				await _wait_until(float(Shot.arg("cast-at", "1.15")))
				_hide_ui()
				await _capture("%s_%04.1fh_%03dm_cast.jpg" % [_base, hour, int(d)])
				await _wait_until(2.4)
			else:
				await _frames(int(Shot.arg("frames", "6")))
			_hide_ui()
			await _capture("%s_%04.1fh_%03dm%s.jpg" % [_base, hour, int(d), "_cine" if _cine else ""])
	if Shot.args.has("glide"):
		await _planet_glide(spot, face)
	if Shot.args.has("run"):
		await _planet_run(spot, face)
	_quit()


## M7 liora: a run back past the spot (she speeds up into the run), the god's-eye camera following,
## captured at --run-at seconds.
func _planet_run(spot: Vector3, face: Vector3) -> void:
	var cam_dist := float(Shot.arg("glide-cam", "30"))
	var back := -face
	hero.place((spot + face * 12.0 / data.radius).normalized(), back)
	await _frames(2)
	_clock = 0.0
	hero.walk_to((spot - face * 30.0 / data.radius).normalized())
	for t in _floats(String(Shot.arg("run-at", "1.6"))):
		var step := float(Shot.arg("step", "0.1"))
		while _clock + step * 2.0 < t - 0.001:
			_frame_follow(back, cam_dist * 0.6)
			await get_tree().process_frame
		_frame_follow(back, cam_dist * 0.6)
		_hide_ui()
		await _capture("%s_run_%04.2f.jpg" % [_base, t])


func _frame_follow(face: Vector3, cam_dist: float) -> void:
	var up := hero.global_position.normalized()
	var side := face.cross(up).normalized()
	var at := hero.global_position + up * 1.0
	var off := (face * 0.55 - side * 0.85).normalized()
	cam.look_at_from_position(at + off * cam_dist * 0.8 + up * cam_dist * 0.6, at, up)


## M7 liora: the spirit glide out over the ash (GLIDE_DIST m along her facing), the camera beside her
## following the light, captured at --glide-at seconds after it starts.
func _planet_glide(spot: Vector3, face: Vector3) -> void:
	var dist := float(Shot.arg("glide-dist", "45"))
	var to := (spot + face * dist / data.radius).normalized()
	var cam_dist := float(Shot.arg("glide-cam", "30"))
	hero.place(spot, face)
	await _frames(2)
	hero._glide_cool = 0.0
	_clock = 0.0
	print("heroine_test: glide ", hero.glide_to(to), " (%.0f m)" % dist)
	# A god's-eye view like the player's: behind her and to the side, looking down at about 40 degrees.
	var follow := func() -> void:
		var up := hero.global_position.normalized()
		var side := face.cross(up).normalized()
		var at := hero.global_position + up * 1.2
		var back := (-face * 0.75 - side * 0.65).normalized()
		cam.look_at_from_position(at + back * cam_dist * 0.77 + up * cam_dist * 0.64, at, up)
	for t in _floats(String(Shot.arg("glide-at", "0.4,1.2,2.4"))):
		var step := float(Shot.arg("step", "0.1"))
		while _clock + step * 2.0 < t - 0.001:
			follow.call()
			await get_tree().process_frame
		follow.call()
		_hide_ui()
		await _capture("%s_glide_%04.2f.jpg" % [_base, t])


## Quits; freeing the planet under lavapipe has hung for many minutes after the last capture (holding the
## heavy lock), so a watchdog thread ends the process 15 s later if it is still alive.
func _quit() -> void:
	var t := Thread.new()
	t.start(func() -> void:
		OS.delay_msec(15000)
		print("heroine_test: still quitting after 15 s, ending the process")
		OS.kill(OS.get_process_id()))
	get_tree().quit()


func _hide_ui() -> void:
	if Shot.args.has("ui") or Shot._vp == null:
		return
	for c in Shot._vp.get_children():
		if c is CanvasLayer:
			c.visible = false
		elif c is CanvasItem:
			(c as CanvasItem).visible = false


## Dry, gentle ground at the edge of the first oasis, so she stands where life meets ash.
func _pick_spot() -> Vector3:
	var o := data.oases[0]
	var c := Vector3(o.x, o.y, o.z).normalized()
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_score := INF
	for ring in [0.55, 0.75, 0.9]:
		for i in 24:
			var a := i * TAU / 24.0
			var d := c.rotated((t * cos(a) + b * sin(a)).normalized(), o.w * ring)
			var h := data.height_at(d)
			if h < 1.0:
				continue
			var rough := 0.0
			for k in 8:
				var off := (t * cos(k * TAU / 8.0) + b * sin(k * TAU / 8.0)) * 4.0 / data.radius
				rough += absf(data.height_at((d + off).normalized()) - h)
			var score := rough + absf(data.surface_at(d).g - 0.4) * 4.0
			if score < best_score:
				best_score = score
				best = d
	print("heroine_test: spot at height %.1f m, roughness %.2f" % [data.height_at(best), best_score])
	return best


func _tangent_frame(d: Vector3, heading: float) -> Basis:
	var up := d.normalized()
	var ref := Vector3.UP if absf(up.y) < 0.98 else Vector3.FORWARD
	var north := (ref - up * ref.dot(up)).normalized().rotated(up, heading)
	var right := north.cross(up).normalized()
	return Basis(right, up, -north)


## A god's-eye view: `dist` metres from her, in front of her and a little to the side, looking down
## at 30-55 degrees.
func _frame_planet(spot: Vector3, face: Vector3, dist: float) -> void:
	var up := spot.normalized()
	var base := hero.global_position
	var pitch := deg_to_rad(lerpf(28.0, 55.0, clampf((dist - 20.0) / 130.0, 0.0, 1.0)))
	if _cine:
		# The cinematic's opening shot (Cinematic: alt 16, tilt 12): PlanetCamera pitches 5.1 degrees
		# below the horizon at that altitude, so `dist` is the height and the camera stands far off.
		pitch = deg_to_rad(5.1)
		dist = dist / sin(pitch)
	var fwd := face.rotated(up, deg_to_rad(28.0))
	var eye := base + fwd * cos(pitch) * dist + up * sin(pitch) * dist
	cam.look_at_from_position(eye, base + up * 0.9, up)


# --- Capture -----------------------------------------------------------------------------------

func _wait_until(t: float) -> void:
	# The frame that renders after this returns advances the clock by two more steps.
	var step := float(Shot.arg("step", "0.1"))
	while _clock + step * 2.0 < t - 0.001:
		await get_tree().process_frame


func _capture(path: String) -> void:
	# M7 liora: the loading screen (M6) covers the Shot viewport until hidden; the turntable never hid it.
	_hide_ui()
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	img.save_jpg(abs_path, 0.92)
	print("heroine_test: saved ", abs_path)
	if hero and hero._anim:
		var sk := hero._skel
		var g := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Staff"))
		print("  clock %.2f anim %s at %.2f, staff dir %s" % [_clock, hero._anim.current_animation,
			hero._anim.current_animation_position, g.basis.y.normalized()])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


static func _floats(csv: String) -> Array[float]:
	var out: Array[float] = []
	for v in csv.split(",", false):
		out.append(float(v))
	return out
