extends Node3D
## Entry point: builds the world (planet, sea, sky, sun and moon, camera) for a living tiny planet.
##
## Dev flags (user args after `--`):
##   --view=orbit|high|mid|low|ground   camera preset (default: a slow drift from high above)
##   --hour=H          local hour at the camera's focus (default 8.5)
##   --focus=oasis|N   look at the first oasis (default) or oasis N
##   --heading=DEG     camera heading
##   --seed=S          world seed
##   --clouds=0        disable clouds; --coverage=0.4 cloud coverage
##   --timescale=X     day speed multiplier
##   --title           force the title composition (default when no --view is given)

const VIEWS := {
	"orbit": [1900.0, 0.0],
	"high": [520.0, 0.0],
	"mid": [170.0, 0.0],
	"low": [55.0, 6.0],
	"ground": [14.0, 10.0],
}

var data := PlanetData.new()
var terrain: Terrain
var ocean: MeshInstance3D
var camera: PlanetCamera
var sky: TimeOfDay
var atmosphere := AtmosphereEffect.new()
var environment: Environment
var soundscape := Soundscape.new()
## Title screen: the camera rides with the sun so the planet turns beneath a fixed, dramatic light.
var title_mode := false
var oasis_dir := Vector3.FORWARD
## Angle between the camera and the sun as seen from the planet (degrees): 90 = half lit.
const TITLE_PHASE := 94.0
const TITLE_ALTITUDE := 980.0
const TITLE_FRAME_YAW := 17.0
## Where the sun should appear around the planet on screen (degrees, 0 = left, 90 = up).
const TITLE_SUN_SCREEN := 38.0


func _ready() -> void:
	Shot.hold()
	data.seed = float(Shot.arg("seed", "7"))
	_build_environment()
	sky = TimeOfDay.new()
	sky.atmosphere = atmosphere
	sky.speed = float(Shot.arg("timescale", "1"))
	add_child(sky)
	camera = PlanetCamera.new()
	camera.data = data
	add_child(camera)
	camera.make_current()
	add_child(soundscape)
	data.generated.connect(_on_generated)
	data.generate()
	GameSettings.load_settings()
	GameSettings.apply.call_deferred()


func _build_environment() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky_res := Sky.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://shaders/space_sky.gdshader")
	sky_mat.set_shader_parameter("galaxy_tex", load("res://assets/textures/sky/galaxy_band.png"))
	sky_mat.set_shader_parameter("nebula_a", load("res://assets/textures/sky/nebula_violet.png"))
	sky_mat.set_shader_parameter("nebula_b", load("res://assets/textures/sky/nebula_teal.png"))
	sky_mat.set_shader_parameter("nebula_c", load("res://assets/textures/sky/nebula_ember.png"))
	sky_res.sky_material = sky_mat
	sky_res.radiance_size = Sky.RADIANCE_SIZE_64
	environment.sky = sky_res
	# Space is black: ambient light comes from the planet shaders (planet_light.gdshaderinc).
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.02, 0.025, 0.035)
	environment.ambient_light_energy = 0.15
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure = 0.78
	environment.tonemap_white = 6.0
	environment.glow_enabled = true
	environment.glow_intensity = 0.6
	environment.glow_bloom = 0.04
	environment.glow_hdr_threshold = 1.2
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	environment.set_glow_level(1, 0.0)
	environment.set_glow_level(3, 1.0)
	environment.set_glow_level(5, 1.0)
	environment.ssao_enabled = true
	environment.ssao_radius = 2.0
	environment.ssao_intensity = 1.6
	environment.adjustment_enabled = true
	environment.adjustment_saturation = 1.08
	environment.adjustment_contrast = 1.1
	var we := WorldEnvironment.new()
	we.environment = environment
	var comp := Compositor.new()
	comp.compositor_effects = [atmosphere]
	we.compositor = comp
	add_child(we)

	atmosphere.debug_view = int(Shot.arg("atmo-debug", "0"))
	if Shot.arg("atmo", "1") == "0":
		atmosphere.enabled = false
	if Shot.arg("clouds", "1") == "0":
		atmosphere.clouds_enabled = false
	atmosphere.cloud_coverage = float(Shot.arg("coverage", str(atmosphere.cloud_coverage)))
	atmosphere.planet_radius = data.radius


func _on_generated() -> void:
	RenderingServer.global_shader_parameter_set("weather_map", atmosphere.weather_texture)
	RenderingServer.global_shader_parameter_set("cloud_shape", atmosphere.shape_texture)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/terrain.gdshader")
	mat.set_shader_parameter("debug_view", int(Shot.arg("debug", "0")))
	if ResourceLoader.exists("res://assets/textures/terrain/arrays/albedo_array.png") and Shot.arg("textures", "1") != "0":
		mat.set_shader_parameter("albedo_array", load("res://assets/textures/terrain/arrays/albedo_array.png"))
		mat.set_shader_parameter("normal_array", load("res://assets/textures/terrain/arrays/normal_array.png"))
		mat.set_shader_parameter("use_textures", true)
	terrain = Terrain.new()
	add_child(terrain)
	terrain.setup(data, mat)
	_build_ocean()
	var motes := AshMotes.new()
	motes.camera = camera
	motes.data = data
	motes.sky = sky
	add_child(motes)
	var scatter := Scatter.new()
	scatter.name = "Scatter"
	add_child(scatter)
	scatter.setup(data)

	var focus := Vector3(0.3, 0.5, 0.8).normalized()
	var oasis_arg := String(Shot.arg("focus", "oasis"))
	var oi := 0 if oasis_arg == "oasis" else int(oasis_arg)
	if oi < data.oases.size():
		var o := data.oases[oi]
		focus = Vector3(o.x, o.y, o.z)
	oasis_dir = focus
	if Shot.args.has("camera-test"):
		_camera_test()
		return
	var view := String(Shot.arg("view", ""))
	if view == "" or Shot.args.has("title"):
		_start_title()
		Shot.release()
		return
	var preset: Array = VIEWS.get(view, [1050.0, 0.0])
	# Look at the oasis from a little to the side, so the view isn't dead center.
	var heading := deg_to_rad(float(Shot.arg("heading", "25")))
	var off := focus.cross(Vector3.UP).normalized() * (0.05 if preset[0] < 300.0 else 0.0)
	camera.look_from((focus + off).normalized(), preset[0], heading, preset[1])
	camera.snap()
	camera.auto_orbit = view == "" and not Shot.active()
	sky.set_local_hour(focus, float(Shot.arg("hour", "8.5")))
	if Shot.args.has("sun-elev"):
		sky.set_sun_elevation(focus, float(Shot.arg("sun-elev")))
	if Shot.args.has("face-sun"):
		# Turn the camera toward the sun (its direction projected onto the ground plane).
		var north := (Vector3.UP - focus * focus.y).normalized()
		var to_sun := (sky.sun_dir - focus * focus.dot(sky.sun_dir)).normalized()
		heading = north.signed_angle_to(to_sun, focus) + deg_to_rad(float(Shot.arg("face-sun", "0")))
		camera.look_from(camera._focus_goal, preset[0], heading, preset[1])
		camera.snap()
	Shot.release()


## Dev: fly the camera low across the mountains at 60 fps and report how smooth its height is.
func _camera_test() -> void:
	var alt := float(Shot.arg("camera-test", "55"))
	var start := Vector3(0.3, 0.5, 0.8).normalized()
	var axis := start.cross(Vector3.UP).normalized()
	camera.look_from(start, alt)
	camera.snap()
	var dt := 1.0 / 60.0
	var radii: Array[float] = []
	var clear_min := INF
	for i in 1200:
		# Hold W: the focus slides along a great circle at the speed WASD would give.
		camera._focus_goal = camera._focus_goal.rotated(axis, (alt * 0.9 + 12.0) / data.radius * dt)
		camera._process(dt)
		var pos := camera.global_position
		radii.append(pos.length())
		clear_min = minf(clear_min, pos.length() - data.radius - maxf(data.height_at(pos.normalized()), 0.0))
	var jerk_max := 0.0
	var jerk_sum := 0.0
	for i in range(1, radii.size() - 1):
		var a := absf(radii[i + 1] - 2.0 * radii[i] + radii[i - 1]) / (dt * dt)
		jerk_max = maxf(jerk_max, a)
		jerk_sum += a
	print("camera test alt=%d: vertical accel max %.1f m/s2, mean %.2f m/s2, min clearance %.1f m" % [
		alt, jerk_max, jerk_sum / (radii.size() - 2), clear_min])
	get_tree().quit()


func _start_title() -> void:
	title_mode = true
	if Shot.arg("ui", "1") != "0" and (not Shot.active() or Shot.args.has("ui")):
		var title := TitleScreen.new()
		title.sun_screen_deg = TITLE_SUN_SCREEN
		title.planet_radius = data.radius
		title.begin_requested.connect(begin_descent)
		add_child(title)
	camera.locked = true
	camera.auto_orbit = false
	camera.frame_yaw = TITLE_FRAME_YAW
	camera.pitch_override = -89.5
	# Morning at the oasis: it sits on the lit side, drifting toward the dusk line.
	sky.set_local_hour(oasis_dir, float(Shot.arg("hour", "7.2")))
	sky.speed = float(Shot.arg("timescale", "6"))
	_title_pose(true)


## Camera direction for the title: the sun's direction turned TITLE_PHASE degrees west around the
## planet's axis, raised a little above the sun's plane so the globe is seen slightly from above.
func _title_focus() -> Vector3:
	var s := sky.sun_dir
	var f := s.rotated(Vector3.UP, -deg_to_rad(TITLE_PHASE))
	var east := Vector3.UP.cross(f).normalized()
	return f.rotated(east, -deg_to_rad(18.0)).normalized()


## Camera heading that puts the sun's side of the planet toward TITLE_SUN_SCREEN on screen.
func _title_heading(f: Vector3) -> float:
	var s := sky.sun_dir
	var p := (s - f * f.dot(s)).normalized()
	var th := deg_to_rad(TITLE_SUN_SCREEN)
	var best := 0.0
	var best_d := INF
	for i in 360:
		var h := deg_to_rad(i)
		var b := PlanetCamera._tangent_basis(f, h)
		# Screen up is the camera's forward (-z); screen left is -x.
		var want := -b.z * sin(th) - b.x * cos(th)
		var d := want.distance_squared_to(p)
		if d < best_d:
			best_d = d
			best = h
	return best


func _title_pose(snap: bool) -> void:
	var f := _title_focus()
	camera.look_from(f, TITLE_ALTITUDE, _title_heading(f), 0.0)
	if snap:
		camera.snap()


## Leave the title: fly down to the oasis at a slow, eased pace and hand over control.
func begin_descent() -> void:
	if not title_mode:
		return
	title_mode = false
	sky.speed = 1.0
	# Arrive in the golden morning light.
	sky.set_local_hour(oasis_dir, 8.4)
	camera.ease_rate = 0.9
	camera.pitch_override = 0.0
	var t := create_tween()
	t.tween_property(camera, "frame_yaw", 0.0, 5.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	var off := oasis_dir.cross(Vector3.UP).normalized() * 0.05
	camera.look_from((oasis_dir + off).normalized(), 160.0, deg_to_rad(25.0), 0.0)
	await get_tree().create_timer(6.5).timeout
	camera.ease_rate = 7.0
	camera.locked = false


func _build_ocean() -> void:
	ocean = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = data.radius
	sphere.height = data.radius * 2.0
	sphere.radial_segments = 384
	sphere.rings = 192
	ocean.mesh = sphere
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/ocean.gdshader")
	mat.set_shader_parameter("height_map", data.height_texture)
	mat.set_shader_parameter("surface_map", data.surface_texture)
	mat.set_shader_parameter("wave_a", _noise_normal(512, 0.012, 7))
	mat.set_shader_parameter("wave_b", _noise_normal(512, 0.03, 11))
	var foam := NoiseTexture2D.new()
	foam.width = 256
	foam.height = 256
	foam.seamless = true
	var fn := FastNoiseLite.new()
	fn.frequency = 0.03
	fn.fractal_octaves = 4
	foam.noise = fn
	mat.set_shader_parameter("foam_noise", foam)
	ocean.material_override = mat
	ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ocean)


static func _noise_normal(size: int, freq: float, s: int) -> NoiseTexture2D:
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.as_normal_map = true
	t.bump_strength = 6.0
	var n := FastNoiseLite.new()
	n.seed = s
	n.frequency = freq
	n.fractal_octaves = 5
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	t.noise = n
	return t


## Keep the 3D render near 1440p on big (Retina) windows; the UI stays sharp at full resolution.
func _fit_render_scale() -> void:
	var vp := get_viewport()
	var w := float(vp.get_visible_rect().size.x) * float(vp.get_final_transform().get_scale().x)
	var target := 2560.0
	var scale := clampf(target / maxf(w, 1.0), 0.5, 1.0)
	if absf(vp.scaling_3d_scale - scale) > 0.02:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if scale < 1.0 else Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = scale


func _process(_delta: float) -> void:
	if Engine.get_process_frames() % 30 == 0 and not Shot.active():
		_fit_render_scale()
	if camera and data.is_ready() and Engine.get_process_frames() % 6 == 0:
		_feed_soundscape()
	if title_mode and camera:
		_title_pose(false)
	atmosphere.cloud_steps = GameSettings.cloud_steps()
	if camera:
		# Full cumulus seen from below; from orbit they thin to veils so the world shows through.
		atmosphere.cloud_density = lerpf(0.3, 0.05, smoothstep(0.45, 0.9, camera.zoom_t()))
		# Part the clouds over what the player is looking at (not in orbit, where they are veils).
		atmosphere.focus_point = camera.focus * (data.radius + maxf(data.height_at(camera.focus), 0.0)) if data.is_ready() else Vector3.ZERO
		atmosphere.focus_clear = 0.85 * (1.0 - smoothstep(0.55, 0.85, camera.zoom_t())) if not title_mode else 0.0
	if camera and sky:
		sky.focus = camera.focus
		sky.focus_altitude = camera.altitude
		# Eyes adapt: low over the night side the exposure rises (from orbit it stays at day level).
		var night := 1.0 - smoothstep(-0.2, 0.05, camera.focus.dot(sky.sun_dir))
		var low := 1.0 - camera.zoom_t()
		var goal := lerpf(0.78, 2.1, night * low)
		environment.tonemap_exposure = lerpf(environment.tonemap_exposure, goal, 0.05 if not Shot.active() else 1.0)


func _feed_soundscape() -> void:
	var f := camera.focus
	soundscape.set_altitude(camera.zoom_t())
	soundscape.set_night(1.0 - smoothstep(-0.15, 0.1, f.dot(sky.sun_dir)))
	# Sample a ring around the focus: how much sea and how much life is near.
	var t := f.cross(Vector3.UP if absf(f.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := f.cross(t)
	var sea := 0.0
	var life := data.surface_at(f).g
	var r := 45.0 / data.radius
	for k in 8:
		var a := k * TAU / 8.0
		var d := (f + (t * cos(a) + b * sin(a)) * r).normalized()
		if data.height_at(d) < 0.0:
			sea += 1.0 / 8.0
		life += data.surface_at(d).g / 8.0
	soundscape.set_coast(clampf(sea * 1.6, 0.0, 1.0))
	soundscape.set_life(clampf(life * 0.6, 0.0, 1.0))


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if not k.pressed:
		return
	match k.physical_keycode:
		KEY_BRACKETRIGHT:
			sky.speed = minf(sky.speed * 2.0, 256.0)
		KEY_BRACKETLEFT:
			sky.speed = maxf(sky.speed * 0.5, 0.125)
		KEY_P:
			sky.paused = not sky.paused
		KEY_C:
			atmosphere.clouds_enabled = not atmosphere.clouds_enabled
		KEY_F2:
			GameSettings.cloud_quality = (GameSettings.cloud_quality + 1) % 3
			print("cloud steps: ", GameSettings.cloud_steps())
		KEY_F12:
			var dir := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES).path_join("After the Ash")
			DirAccess.make_dir_recursive_absolute(dir)
			var path := dir.path_join("after-the-ash-%s.png" % Time.get_datetime_string_from_system().replace(":", "-"))
			get_viewport().get_texture().get_image().save_png(path)
			print("Saved ", path)
		KEY_F11:
			GameSettings.fullscreen = not GameSettings.fullscreen
			GameSettings.apply()
			GameSettings.save_settings()
