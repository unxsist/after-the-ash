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
	"village": [42.0, -22.0],
	"plaza": [16.0, -42.0],
	"site": [30.0, -14.0],
	"village-far": [95.0, -14.0],
}

var data := PlanetData.new()
var terrain: Terrain
var ocean: MeshInstance3D
var camera: PlanetCamera
var sky: TimeOfDay
var atmosphere := AtmosphereEffect.new()
var environment: Environment
var soundscape := Soundscape.new()
var world: WorldSim
var _base_coverage := 0.45
## The tribe's home (Milestone 3): built when their scripts are present.
var village: Node3D
var tribe: Node3D
var heroine: Node3D
var site: Node3D
var site_dir := Vector3.ZERO
var _scatter: Node3D
var weather: Weather
var _wander_timer := 12.0
var cinematic: Cinematic
var caster: Caster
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
	# M6 engine: frame timing (F9 overlay, user://perf.log) and the scripted --perf-run.
	Perf.install(self)
	if Shot.args.has("perf-run"):
		var run: Node = load("res://src/dev/perf_run.gd").new()
		run.set("main", self)
		add_child(run)
	if Shot.args.has("hero-shots"):  # M8 integration: composed stills for the reports (src/dev/hero_shots.gd)
		var hero_shots: Node = load("res://src/dev/hero_shots.gd").new()
		hero_shots.set("main", self)
		add_child(hero_shots)
	if Shot.args.has("perf-views"):  # M7 light: several screenshots from one run (src/dev/perf_views.gd)
		var views: Node = load("res://src/dev/perf_views.gd").new()
		views.set("main", self)
		add_child(views)
	if Shot.args.has("perf-matrix"):  # measured GPU cost per view, hour and feature (src/dev/perf_matrix.gd)
		var matrix: Node = load("res://src/dev/perf_matrix.gd").new()
		matrix.set("main", self)
		add_child(matrix)
	if Shot.args.has("quit-after"):  # dev: an ordinary quit after S seconds (to test what quitting does)
		get_tree().create_timer(float(Shot.arg("quit-after", "20"))).timeout.connect(func() -> void: get_tree().quit())
	if Shot.args.has("playtest"):  # scripted sessions on the real planet (src/dev/playtest_run.gd)
		var pt: Node = load("res://src/dev/playtest_run.gd").new()
		pt.set("main", self)
		add_child(pt)
	data.seed = float(Shot.arg("seed", "7"))
	# M6 engine: Continue starts from the save: its seed now, its world once generated, its systems once built.
	SaveGame.attach(self)
	if SaveGame.wants_load():
		var saved_seed := SaveGame.begin_load()
		if not is_nan(saved_seed):
			data.seed = saved_seed
	_build_environment()
	sky = TimeOfDay.new()
	sky.atmosphere = atmosphere
	sky.environment = environment  # M7 light: the valley mist (volumetric fog)
	sky.height_map = data.height_texture
	sky.speed = float(Shot.arg("timescale", "1"))
	sky.season = float(Shot.arg("season", "0.3"))
	add_child(sky)
	camera = PlanetCamera.new()
	camera.data = data
	add_child(camera)
	camera.make_current()
	soundscape.process_mode = Node.PROCESS_MODE_ALWAYS  # muffled ambience keeps playing under the pause menu
	add_child(soundscape)
	data.generated.connect(_on_generated)
	LoadingScreen.set_progress(0.05, "Shaping the world")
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
	sky_mat.set_shader_parameter("moon_tex", load("res://assets/textures/sky/moon_disc.png"))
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
	# M7 light: the planet's sky light is emission (planet_light.gdshaderinc), which Godot's SSAO can't
	# darken, so the atmosphere pass applies the SSAO buffer itself (AtmosphereEffect.ao_strength); Godot's
	# own use of it stays off. SSIL adds bounce light. Both follow the quality preset (GameSettings).
	environment.ssao_enabled = true
	environment.ssao_radius = 2.2
	environment.ssao_intensity = 2.2
	environment.ssao_power = 1.4
	environment.ssao_detail = 0.6
	environment.ssao_light_affect = 0.0
	environment.ssao_ao_channel_affect = 0.0
	environment.ssil_radius = 6.0
	environment.ssil_intensity = 1.1
	environment.ssil_sharpness = 0.98
	environment.ssil_normal_rejection = 1.0
	environment.adjustment_enabled = true
	environment.adjustment_saturation = 1.08
	environment.adjustment_contrast = 1.1
	var we := WorldEnvironment.new()
	we.environment = environment
	var comp := Compositor.new()
	comp.compositor_effects = [atmosphere]
	we.compositor = comp
	add_child(we)
	GameSettings.register_environment(environment)  # M7 light: SSAO, SSIL and fog follow the preset

	atmosphere.debug_view = int(Shot.arg("atmo-debug", "0"))
	if Shot.arg("atmo", "1") == "0":
		atmosphere.enabled = false
	if Shot.arg("clouds", "1") == "0":
		atmosphere.clouds_enabled = false
	atmosphere.cloud_coverage = float(Shot.arg("coverage", str(atmosphere.cloud_coverage)))
	_base_coverage = atmosphere.cloud_coverage
	atmosphere.planet_radius = data.radius
	# M6 engine: point the cloud globals at this atmosphere at once (they were set once the world was
	# generated, so after a reload for the title the first frames sampled the old, freed textures).
	RenderingServer.global_shader_parameter_set("weather_map", atmosphere.weather_texture)
	RenderingServer.global_shader_parameter_set("cloud_shape", atmosphere.shape_texture)


func _on_generated() -> void:
	LoadingScreen.set_progress(0.4, "Raising the land")
	if SaveGame.continuing:
		SaveGame.restore_world(data)  # M6 engine: the saved planet, before anything is built on it
	await get_tree().process_frame
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/terrain.gdshader")
	mat.set_shader_parameter("debug_view", int(Shot.arg("debug", "0")))
	if ResourceLoader.exists("res://assets/textures/terrain/arrays/albedo_array.png") and Shot.arg("textures", "1") != "0":
		mat.set_shader_parameter("albedo_array", load("res://assets/textures/terrain/arrays/albedo_array.png"))
		mat.set_shader_parameter("normal_array", load("res://assets/textures/terrain/arrays/normal_array.png"))
		mat.set_shader_parameter("use_textures", true)
	terrain = Terrain.new()
	add_child(terrain)
	var water_mat := ShaderMaterial.new()
	water_mat.shader = preload("res://shaders/water.gdshader")
	terrain.setup(data, mat, water_mat)
	_build_ocean()
	world = WorldSim.new()
	world.name = "WorldSim"
	add_child(world)
	world.started.connect(_on_world_started.bind(mat, water_mat))
	SaveGame.restore_sim(world)  # M6 engine: the saved water, lava and ecology (when continuing)
	world.setup(data)
	var motes := AshMotes.new()
	motes.camera = camera
	motes.data = data
	motes.sky = sky
	add_child(motes)
	var scatter := Scatter.new()
	scatter.name = "Scatter"
	add_child(scatter)
	scatter.setup(data)
	_scatter = scatter
	LoadingScreen.set_progress(0.65, "Waking the village")
	await get_tree().process_frame
	_build_settlement()
	_link_hero()
	LoadingScreen.set_progress(0.9, "Lighting the hearths")
	var fauna := Fauna.new()
	fauna.name = "Fauna"
	fauna.data = data
	fauna.camera = camera
	fauna.sky = sky
	add_child(fauna)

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
		SaveGame.load_into(self)  # M6 engine: a continued journey's people, village and Liora
		await _warm_up()
		if SaveGame.consume_new_journey() and _title:
			_title.begin_now.call_deferred()  # New Journey was chosen: straight into the descent
		elif Shot.args.has("intro") or Shot.args.has("intro-shot"):
			# M8 opening (dev): --intro plays it at once, --intro-shot=T grabs a frame of it.
			(_title.begin_now if _title else begin_descent).call_deferred()
		LoadingScreen.finish()
		Shot.release()
		return
	var preset: Array = VIEWS.get(view, [1050.0, 0.0])
	# Look at the oasis from a little to the side, so the view isn't dead center.
	var heading := deg_to_rad(float(Shot.arg("heading", "25")))
	var village_view := view in ["village", "village-far", "plaza", "site"]
	if village_view and village:
		focus = (village.get("center") as Vector3).normalized()
	if view == "site" and site:
		focus = site_dir
	var off := focus.cross(Vector3.UP).normalized() * (0.05 if preset[0] < 300.0 and not village_view else 0.0)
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
	_populate_tribe()
	SaveGame.load_into(self)  # M6 engine: with --continue, the saved journey
	await _warm_up()
	LoadingScreen.finish()
	PauseMenu.enabled = true
	Shot.release()


## M6 engine: behind the loading screen, draws once what would otherwise compile on first sight in play
## (PerfWarmup: sounds, spell effects, vegetation, the village and the site). Not in screenshots.
func _warm_up() -> void:
	if Shot.active() or Shot.args.has("no-warmup") or Shot.args.has("sim-test") or Shot.args.has("demo"):
		return
	LoadingScreen.set_progress(0.95, "Lighting the hearths")
	_warming = true
	await PerfWarmup.run(self)
	_warming = false
	if title_mode:
		_title_pose(true)


var _warming := false


## The village, its people, the heroine and the sacred site around the first oasis. Each part is
## optional (built by its own part) and loaded by path, so the game runs with any subset.
## Clicks walk Liora and casts go through her. The caster (made when the world starts) and Liora (made with
## the settlement) can come in either order, so both places link them.
func _link_hero() -> void:
	_still_the_hill()
	if caster and heroine and heroine.has_method("play_cast") and heroine.has_signal("cast_arrived"):
		caster.hero = heroine
	# Milestone 6 (mana and magic): worship motes from the tribe, totems into the village, call to prayer and
	# crowd reactions. Village first: the motes rise over it when Liora is away.
	if caster:
		caster.village = village
		caster.tribe = tribe
	if heroine:
		GameUI.track_hero(heroine)
	if Shot.args.has("hero-check"):
		print("hero-check: caster.hero linked = ", caster != null and caster.hero == heroine and heroine != null)


## M8 integration: on a new journey the fallen god's hill lies dead until she heals it (docs/story.md: "The ash is
## thick"). Without this its damp soil and the life the generator left there grow back by themselves in seconds, and the
## First Rain's climb had nothing left to do. Runs once both the world and the site exist.
func _still_the_hill() -> void:
	if _hill_stilled or world == null or site == null or SaveGame.continuing or site.get("state") != &"dormant":
		return
	if not String(Shot.arg("mission", "1")) in ["1", "first_rain"]:
		return
	_hill_stilled = true
	world.add_effect(WorldSim.Brush.STILLNESS, site_dir, HILL_STILL_M, 1.0, 0.25)


func _build_settlement() -> void:
	if Shot.args.has("no-settlement"):
		return
	var center := oasis_dir if oasis_dir != Vector3.FORWARD else Vector3(data.oases[0].x, data.oases[0].y, data.oases[0].z)
	var vs := _maybe("res://src/tribe/village.gd")
	if vs:
		village = vs.new()
		village.name = "Village"
		add_child(village)
		village.call("build", data, center, 60.0, _scatter)
		var ts := _maybe("res://src/tribe/tribe.gd")
		if ts:
			tribe = ts.new()
			tribe.name = "Tribe"
			add_child(tribe)
			# Populated once the starting hour is set (_populate_tribe), so the day starts in progress.
	var hs := _maybe("res://src/heroine/heroine.gd")
	if hs:
		heroine = hs.new()
		heroine.name = "Heroine"
		add_child(heroine)
		heroine.call("setup", data)
		var spot := center
		var facing := Vector3.ZERO
		if village and village.has_method("pois_of"):
			var shrines: Array = village.call("pois_of", TribeDefs.Poi.SHRINE)
			var fires: Array = village.call("pois_of", TribeDefs.Poi.FIRE)
			if not shrines.is_empty():
				spot = (shrines[0].pos as Vector3).normalized()
			if not fires.is_empty():
				facing = (fires[0].pos as Vector3) - spot * data.radius
		# The first mission begins with a short walk to the shrine: start Liora a little way off.
		var ms := _maybe("res://src/mission/mission_director.gd")
		if ms and village and not Shot.args.has("no-mission"):
			var arrival: Vector3 = ms.arrival_spot(village, data)
			if arrival != Vector3.ZERO:
				facing = spot * data.radius - arrival * data.radius  # face the shrine
				spot = arrival
		heroine.call("place", spot, facing)
		heroine.call("set_idle_spot", spot)
		camera.hero = heroine  # M6 engine: F / double-click follows her, Home jumps to her
	var ss := _maybe("res://src/sites/sacred_site.gd")
	if ss:
		site_dir = SaveGame.saved_site_dir()  # Continue: the hill it stood on, not one picked from the changed land
		if site_dir == Vector3.ZERO:
			site_dir = ss.pick_spot(data) if ss.has_method("pick_spot") else _find_site_spot(center)
		site = ss.new()
		site.name = "SacredSite"
		add_child(site)
		site.call("build", data, site_dir, _scatter)
		# M6 village growth: no homes or fields on the sacred hill (its stone ring and the slope round it).
		if village and village.has_method("keep_clear"):
			village.call("keep_clear", site_dir, 40.0)
		site.call("set_state", StringName(Shot.arg("site", "dormant")))
		if site.has_signal("shake"):
			site.connect("shake", func(v: float) -> void: camera.shake(v))
		if site.has_signal("awakened"):
			site.connect("awakened", _on_site_awakened)
		if site.has_signal("state_changed"):
			site.connect("state_changed", _on_site_state)
		if site.get("state") == &"awake":
			_on_site_state(&"awake")


## Dev: where the villagers are and what they do.
func _tribe_debug() -> void:
	if tribe == null:
		print("tribe-debug: no tribe")
		return
	var agents: Array = tribe.get("_agents")
	var states := {}
	var acts := {}
	for a in agents:
		states[a.state] = states.get(a.state, 0) + 1
		acts[a.activity] = acts.get(a.activity, 0) + 1
	var c: Vector3 = tribe.get("_center")
	print("tribe-debug: %d agents, states %s (0 walk, 1 act, 2 inside), activities %s, hour %.1f, centre %s vs village %s (%.1f m apart)" % [
		agents.size(), states, acts, float(tribe.get("hour")), c, village.get("center"),
		c.angle_to(village.get("center")) * data.radius])
	var crowd: Node = tribe.get("crowd")
	if crowd:
		for ch in crowd.get_children():
			if ch is MultiMeshInstance3D:
				var mm := (ch as MultiMeshInstance3D).multimesh
				print("tribe-debug:   %s visible_instances %d of %d, aabb %s, node visible %s" % [ch.name,
					mm.visible_instance_count, mm.instance_count, mm.get_aabb(), (ch as Node3D).is_visible_in_tree()])


## The site's sound: the awakening, then a soft choir hum around it for as long as it is awake.
func _on_site_state(state: StringName) -> void:
	var at := site_dir * (data.radius + maxf(data.height_at(site_dir), 0.0) + 6.0)
	if state == &"awakening":
		Sfx.play(&"site_awaken", at, 3.0)
	if state == &"awake" and site.get_node_or_null("Hum") == null and not Sfx.is_muted():
		var hum := AudioStreamPlayer3D.new()
		hum.name = "Hum"
		var stream := load("res://assets/audio/ambience/site_awake.ogg") as AudioStreamOggVorbis
		if stream:
			stream.loop = true
			hum.stream = stream
			hum.bus = &"Ambience"
			hum.unit_size = 35.0
			hum.max_distance = 320.0
			hum.volume_db = -2.0
			site.add_child(hum)
			hum.global_position = at
			hum.play()


func _populate_tribe() -> void:
	if tribe == null or tribe.get("crowd") != null:
		return
	var c: Vector3 = village.get("center") if village else oasis_dir
	tribe.call("set_hour", sky.local_hour(c))
	# Milestone 6 (people): World 1 starts with a handful (about 25) and grows toward 200 as land heals.
	tribe.call("setup", data, village, int(Shot.arg("people", "25")))


## The god's echo fades and life floods back over the hill: green spreads out from the site.
func _on_site_awakened() -> void:
	if world:
		var soak := SpellPhysics.SITE_AWAKENING  # M7 dynamics: a soaking rain, not a flood
		world.add_effect(soak.brush, site_dir, 55.0, soak.amount, soak.duration)
		world.add_effect(WorldSim.Brush.LIFE, site_dir, 50.0, 0.85, 0.6)


static func _maybe(path: String) -> Script:
	return load(path) if ResourceLoader.exists(path) else null


## A gentle hilltop 90-160 m from the village, with a view over it.
func _find_site_spot(center: Vector3) -> Vector3:
	var t := center.cross(Vector3.UP if absf(center.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := center.cross(t)
	var best := center
	var best_score := -INF
	for i in 160:
		var a := i * 2.399963
		var r := (90.0 + 70.0 * fmod(i * 0.618, 1.0)) / data.radius
		var d := (center + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		if h < 3.0:
			continue
		var rough := 0.0
		var lower := 0.0
		var tt := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
		var bb := d.cross(tt)
		for k in 8:
			var o := (tt * cos(k * TAU / 8.0) + bb * sin(k * TAU / 8.0))
			rough += absf(data.height_at((d + o * 12.0 / data.radius).normalized()) - h)
			lower += h - data.height_at((d + o * 35.0 / data.radius).normalized())
		var score := lower * 0.6 - rough * 1.5 - absf(h - 22.0) * 0.3
		if score > best_score:
			best_score = score
			best = d
	return best


## Left alone, the heroine moves through her village: prayer at the shrine at dawn, the groves and the
## water by day, the fire at dusk and night.
func _heroine_wander(delta: float) -> void:
	if heroine == null or village == null or not village.has_method("pois_of") or title_mode:
		return
	if is_instance_valid(mission) and mission.get("hold_heroine"):
		return  # the mission is walking her somewhere
	if is_instance_valid(opening) and opening.active:
		return  # M8 opening: she wakes where the opening found her
	_wander_timer -= delta
	if _wander_timer > 0.0:
		return
	_wander_timer = randf_range(18.0, 40.0)
	if caster and Time.get_ticks_msec() - caster.last_order_msec < 60000:
		return
	if heroine.get("_state") != &"idle":
		return
	var hour := sky.local_hour(oasis_dir)
	var kinds: Array = [TribeDefs.Poi.FIRE]
	if hour >= 5.5 and hour < 8.0:
		kinds = [TribeDefs.Poi.SHRINE]
	elif hour >= 8.0 and hour < 17.5:
		kinds = [TribeDefs.Poi.GROVE, TribeDefs.Poi.WATER, TribeDefs.Poi.SHRINE, TribeDefs.Poi.FIELD]
	var spots: Array = village.call("pois_of", kinds[randi() % kinds.size()])
	if spots.is_empty():
		return
	var p: Dictionary = spots[randi() % spots.size()]
	# Stand a few metres off the spot, not on it.
	var d := (p.pos as Vector3).normalized()
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var off := t.rotated(d, randf() * TAU) * randf_range(2.0, 5.0) / data.radius
	heroine.call("walk_to", (d + off).normalized())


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


func _on_world_started(terrain_mat: ShaderMaterial, water_mat: ShaderMaterial) -> void:
	terrain_mat.set_shader_parameter("lava_map", world.lava_texture)
	terrain_mat.set_shader_parameter("surface2_map", world.surface2_texture)
	terrain_mat.set_shader_parameter("live", true)
	terrain_mat.set_shader_parameter("cover_map", world.cover_texture)  # M7 cover (dynamics)
	terrain_mat.set_shader_parameter("has_cover", true)  # M7 cover (dynamics)
	water_mat.set_shader_parameter("height_map", data.height_texture)
	water_mat.set_shader_parameter("water_map", world.water_texture)
	water_mat.set_shader_parameter("velocity_map", world.velocity_texture)
	water_mat.set_shader_parameter("lava_map", world.lava_texture)
	water_mat.set_shader_parameter("texel_angle", PI * 0.5 / PlanetData.FACE_SIZE)
	water_mat.set_shader_parameter("ripple_a", _noise_normal(512, 0.05, 21))
	water_mat.set_shader_parameter("ripple_b", _noise_normal(512, 0.02, 23))
	var foam := NoiseTexture2D.new()
	foam.width = 256
	foam.height = 256
	foam.seamless = true
	var fn := FastNoiseLite.new()
	fn.frequency = 0.04
	fn.fractal_octaves = 4
	foam.noise = fn
	water_mat.set_shader_parameter("foam_noise", foam)
	water_mat.set_shader_parameter("debug_view", Shot.args.has("water-debug"))
	terrain.link_world(world, atmosphere, ocean)  # M7 ground: puddles, caustics, rain ripples, quality tiers
	caster = Caster.new()
	caster.data = data
	caster.world = world
	caster.camera = camera
	caster.atmosphere = atmosphere
	caster.fx_parent = self
	add_child(caster)
	caster.enabled = not title_mode
	weather = Weather.new()
	weather.name = "Weather"
	weather.data = data
	weather.world = world
	weather.atmosphere = atmosphere
	weather.sky = sky
	weather.camera = camera
	weather.fx_parent = self
	if not Shot.active() or Shot.args.has("weather"):
		add_child(weather)
	_link_hero()
	if Shot.args.has("select"):
		caster.select.call_deferred(StringName(Shot.arg("select")))
	if Shot.args.has("tribe-debug"):
		get_tree().create_timer(3.0).timeout.connect(_tribe_debug)
	if Shot.args.has("sim-test"):
		_sim_test.call_deferred()
	elif Shot.args.has("demo"):
		_demo.call_deferred()


## Dev: cast spells near the oasis and fast-forward the simulation (`--demo=rain,spring`,
## `--demo-steps=N` per frame, default 12). Combine with --view and --shot-frames.
func _demo() -> void:
	world.fixed_steps_per_frame = int(Shot.arg("demo-steps", "12"))
	for id in String(Shot.arg("demo")).split(","):
		var spot := _demo_spot(StringName(id))
		caster.try_cast(StringName(id), spot, true)
		# --demo-look=ID frames the camera on that spell's spot.
		if Shot.arg("demo-look", "") == id:
			var preset: Array = VIEWS.get(String(Shot.arg("view", "mid")), [170.0, 0.0])
			var f := spot.normalized()
			var head := deg_to_rad(float(Shot.arg("heading", "25")))
			if Shot.args.has("face-sun"):
				var north := (Vector3.UP - f * f.y).normalized()
				var to_sun := (sky.sun_dir - f * f.dot(sky.sun_dir)).normalized()
				head = north.signed_angle_to(to_sun, f) + deg_to_rad(float(Shot.arg("face-sun", "0")))
			# Step back from the spot so it sits in the middle of the view, not under the camera.
			camera.look_from(f, preset[0], head, preset[1])
			camera.snap()


## Dev: cast every spell (or --sim-test=rain,seed) without rendering 3D, run the simulation for
## --sim-seconds (simulated), and print what happened around each cast.
func _sim_test() -> void:
	get_viewport().disable_3d = true
	if terrain:
		terrain.process_mode = Node.PROCESS_MODE_DISABLED
	var ids := String(Shot.arg("sim-test", ""))
	if ids == "":
		ids = "rain,spring,seed,uplift,volcano"
	var spots := {}
	var h0 := {}
	for id in ids.split(","):
		spots[id] = _demo_spot(StringName(id))
		var d: Vector3 = spots[id].normalized()
		print("cast %-8s at h=%.1f life=%.2f ash=%.2f" % [id, data.height_at(d), data.surface_at(d).g, data.surface_at(d).r])
		h0[id] = data.height_at(d)
		caster.try_cast(StringName(id), spots[id], true)
	var sim_seconds := float(Shot.arg("sim-seconds", "60"))
	var steps := int(sim_seconds * world.steps_per_second)
	world.fixed_steps_per_frame = 20
	var t0 := Time.get_ticks_msec()
	var frames := steps / 20
	for i in frames:
		await get_tree().process_frame
	var ms := Time.get_ticks_msec() - t0
	print("sim: %d steps (%.0f game seconds) in %d ms = %.2f ms/step on this GPU" % [frames * 20, frames * 20 / world.steps_per_second, ms, float(ms) / (frames * 20)])
	world.fixed_steps_per_frame = 0
	world._readback_timer = 99.0
	await data.refreshed
	var wl: Array = await world.debug_read_water()
	var n := PlanetData.FACE_SIZE
	var lava_max := 0.0
	var lava_cells := 0
	for f in 6:
		var lf: PackedFloat32Array = wl[6][f]
		for i in range(0, lf.size(), 2):
			if lf[i] > 0.01:
				lava_cells += 1
				lava_max = maxf(lava_max, lf[i])
	print("lava on the planet: %d texels, max depth %.2f m" % [lava_cells, lava_max])
	for id in spots:
		var c: Vector3 = spots[id].normalized()
		var r_m: float = SpellDefs.SPELLS[StringName(id)].radius_m
		var stats := {water_max = 0.0, wet = 0, life = 0.0, ash = 0.0, basalt = 0, lava = 0, n = 0, dh = 0.0}
		var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := c.cross(t)
		for k in 200:
			var a := k * 2.399963
			var rr := (r_m * 2.5) * sqrt(float(k) / 200.0) / data.radius
			var d := (c + (t * cos(a) + b * sin(a)) * rr).normalized()
			var f := PlanetData.face_st(d)
			var idx := clampi(int(f.z * n), 0, n - 1) * n + clampi(int(f.y * n), 0, n - 1)
			var w: float = wl[int(f.x)][idx]
			var lava: float = wl[6][int(f.x)][idx * 2]
			stats.water_max = maxf(stats.water_max, w)
			stats.wet += 1 if w > 0.02 else 0
			stats.lava += 1 if lava > 0.01 else 0
			var su := data.surface_at(d)
			var s2 := data.surface2_at(d)
			stats.life += su.g
			stats.ash += su.r
			stats.basalt += 1 if s2.r > 0.3 else 0
			stats.n += 1
		var cf := PlanetData.face_st(c)
		var cidx := clampi(int(cf.z * n), 0, n - 1) * n + clampi(int(cf.y * n), 0, n - 1)
		var dh: float = wl[7][int(cf.x)][cidx] - h0[id]
		print("%-8s within %.0f m: water max %.2f m, wet %d%%, lava %d%%, basalt %d%%, life %.2f, ash %.2f, height change at centre %+.1f m" % [
			id, r_m * 2.5, stats.water_max, stats.wet * 100 / stats.n, stats.lava * 100 / stats.n,
			stats.basalt * 100 / stats.n, stats.life / stats.n, stats.ash / stats.n, dh])
	print("life fraction of land: %.3f" % data.life_fraction)
	get_tree().quit()


## A sensible place for each demo spell: hillsides above the oasis for water, its edge for seeds,
## open ash land for volcanoes, the shallows for uplift.
func _demo_spot(id: StringName) -> Vector3:
	var best := oasis_dir
	var best_score := -INF
	var t := oasis_dir.cross(Vector3.UP).normalized()
	var b := oasis_dir.cross(t)
	for i in 400:
		var a := i * 0.618 * TAU
		var r := 0.04 + 0.22 * fmod(i * 0.381, 1.0)
		var d := (oasis_dir + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		var life := data.surface_at(d).g
		var score := -INF
		match id:
			&"rain":
				score = -absf(h - 18.0) - life * 10.0 if h > 6.0 else -INF
			&"spring":
				score = -absf(h - 24.0) - life * 10.0 - absf(r - 0.2) * 40.0 if h > 8.0 else -INF
			&"seed":
				score = -absf(life - 0.25) * 20.0 - absf(r - 0.12) * 20.0 if h > 1.0 else -INF
			&"volcano":
				score = -absf(h - 6.0) - life * 30.0 - absf(r - 0.17) * 30.0 if h > 1.0 else -INF
			&"uplift":
				score = -absf(h + 3.0) - absf(r - 0.12) * 10.0
		if score > best_score:
			best_score = score
			best = d
	return best * (data.radius + maxf(data.height_at(best), 0.0))


## The first mission (the plan of milestone 5): started after the descent when its script exists.
var mission: Node


func _start_mission() -> void:
	if mission or Shot.args.has("no-mission"):
		return
	var ms := _maybe("res://src/mission/mission_director.gd")
	if ms:
		mission = ms.new()
		mission.name = "Mission"
		add_child(mission)
		SaveGame.restore_system("mission", mission)  # M6 engine: a continued journey resumes its mission
		mission.call("start", self)


var _title: TitleScreen


func _start_title() -> void:
	title_mode = true
	# WorldSim's deferred `started` may have enabled the caster during the await before this.
	if caster:
		caster.enabled = false
	GameUI.set_hud_visible(false)  # the title is clean: the HUD fades in with the descent
	if Shot.arg("ui", "1") != "0" and (not Shot.active() or Shot.args.has("ui")):
		var title := TitleScreen.new()
		title.sun_screen_deg = TITLE_SUN_SCREEN
		title.planet_radius = data.radius
		title.begin_requested.connect(begin_descent)
		add_child(title)
		_title = title
	camera.locked = true
	camera.auto_orbit = false
	camera.frame_yaw = TITLE_FRAME_YAW
	camera.pitch_override = -89.5
	# Morning at the oasis: it sits on the lit side, drifting toward the dusk line.
	sky.set_local_hour(oasis_dir, float(Shot.arg("hour", "7.2")))
	sky.speed = float(Shot.arg("timescale", "6"))
	_populate_tribe()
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


## Leave the title: fly down to the oasis at a slow, eased pace and hand over control. M8 opening: a new journey
## plays the opening cutscene instead (src/intro/opening.gd), which hands over at its end or when skipped.
func begin_descent() -> void:
	if not title_mode:
		return
	title_mode = false
	if Opening.should_play(self):
		_play_opening()
		return
	sky.speed = GameSettings.time_speed
	GameUI.set_hud_visible(true)
	# Arrive in the golden morning light.
	sky.set_local_hour(oasis_dir, 8.4)
	camera.ease_rate = 0.9
	camera.pitch_override = 0.0
	var t := create_tween()
	t.tween_property(camera, "frame_yaw", 0.0, 5.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	if SaveGame.continuing:
		SaveGame.apply_view(self)  # M6 engine: Continue returns to the hour and the view the journey was left at
	elif heroine:
		# Come down to her: the heroine at the heart of her village.
		camera.look_from(heroine.global_position.normalized(), 45.0, deg_to_rad(25.0), -20.0)
	else:
		var off := oasis_dir.cross(Vector3.UP).normalized() * 0.05
		camera.look_from((oasis_dir + off).normalized(), 160.0, deg_to_rad(25.0), 0.0)
	await get_tree().create_timer(6.5).timeout
	_hand_over()


## Control passes to the player: the camera is theirs, spells and the pause menu wake, the mission begins.
func _hand_over() -> void:
	_handed_over = true
	camera.ease_rate = 7.0
	camera.locked = false
	if caster:
		caster.enabled = true
	PauseMenu.enabled = true
	_start_mission()


## M8 opening (docs/story.md "The opening"): the cutscene, then the same hand-over as the descent. The lines it said
## stay in `opening_said` (the First Rain's arrival leaves them out).
var opening: Opening
var opening_said: PackedStringArray = []
## M8 integration: play has begun (see _hand_over; the site can wake by the land's life only from here on).
var _handed_over := false
var _hill_stilled := false
const HILL_STILL_M := 54.0


func _play_opening() -> void:
	if _title:
		_title.hint_after = -1.0  # the controls ribbon waits for the game view
	opening = Opening.new()
	add_child(opening)
	opening.finished.connect(func(skipped: bool) -> void:
		opening_said = opening.said
		print("opening: %s at %.1f s, said %s" % ["skipped" if skipped else "watched", opening.t_skip(), ", ".join(opening.said)])
		_hand_over()
		if _title:
			get_tree().create_timer(4.0).timeout.connect(_title.show_hint)
		var done := opening
		get_tree().create_timer(2.0).timeout.connect(func() -> void:
			if is_instance_valid(done):
				done.queue_free()))
	opening.start(self)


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


## The 3D render scale follows the player's setting (and stays near 1440p on big Retina windows).
func _fit_render_scale() -> void:
	GameSettings.fit_render_scale(get_viewport())


func _process(_delta: float) -> void:
	if Engine.get_process_frames() % 30 == 0 and not Shot.active():
		_fit_render_scale()
	if camera and data.is_ready() and Engine.get_process_frames() % 6 == 0:
		var ts := Time.get_ticks_usec()
		_feed_soundscape()
		Perf.since(&"main.soundscape", ts)
	if title_mode and camera and not _warming:
		_title_pose(false)
	atmosphere.cloud_steps = GameSettings.cloud_steps()
	if camera:
		# Full cumulus seen from below; from orbit they thin to veils so the world shows through.
		atmosphere.cloud_density = lerpf(0.3, 0.035, smoothstep(0.45, 0.9, camera.zoom_t()))
		# From far out, fewer cloud systems: the world itself should be the star.
		atmosphere.cloud_coverage = _base_coverage - 0.12 * smoothstep(0.6, 1.0, camera.zoom_t())
		# Part the clouds over what the player is looking at (not in orbit, where they are veils).
		atmosphere.focus_point = camera.focus * (data.radius + maxf(data.height_at(camera.focus), 0.0)) if data.is_ready() else Vector3.ZERO
		atmosphere.focus_clear = 0.85 * (1.0 - smoothstep(0.55, 0.85, camera.zoom_t())) if not title_mode else 0.0
	if sky:
		SpellFx.wind = sky.wind * 2.0
	var t0 := Time.get_ticks_usec()  # M6 engine: Perf scopes for the systems Main drives from here
	if sky and village and village.has_method("set_hour"):
		var hour := sky.local_hour(oasis_dir)
		village.call("set_hour", hour)
		t0 = Perf.since(&"main.village_hour", t0)
		if tribe and tribe.has_method("set_hour"):
			tribe.call("set_hour", hour)
			t0 = Perf.since(&"main.tribe_hour", t0)
	_heroine_wander(_delta)
	t0 = Perf.since(&"main.wander", t0)
	if Engine.get_process_frames() % 30 == 0 and not title_mode and sky and data.is_ready():
		t0 = Time.get_ticks_usec()
		var info := {
			hour = sky.local_hour(oasis_dir), season = sky.season,
			people = (tribe.get("_agents") as Array).size() if tribe else 0,
			life = data.life_fraction,
			mana = caster.mana if caster else 0.0, mana_max = SpellDefs.MANA_MAX,
		}
		# Milestone 6 (people): the tribe's needs at a glance (water, food, homes, mood, births, losses).
		if tribe and tribe.has_method("summary") and tribe.get("crowd") != null:
			info.merge(tribe.call("summary"), true)
		GameUI.set_world_info(info)
		Perf.since(&"main.world_info", t0)
	# The mission frames the camera first and wakes the site itself while it owns it. M8 integration: nothing wakes it
	# before play begins (on the title, the hill's own damp soil greened it and woke it within 16 s).
	if site and _handed_over and Engine.get_process_frames() % 60 == 0 and site.get("state") == &"dormant" \
			and not (is_instance_valid(mission) and mission.get("owns_site")):
		# The site wakes when the land around it lives again.
		var life := 0.0
		var t := site_dir.cross(Vector3.UP if absf(site_dir.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := site_dir.cross(t)
		for k in 12:
			var o := (t * cos(k * TAU / 12.0) + b * sin(k * TAU / 12.0)) * 30.0 / data.radius
			life += data.surface_at((site_dir + o).normalized()).g / 12.0
		if life > 0.45:
			print("site: the land around it lives (%.2f): it wakes" % life)
			site.call("awaken")
	if camera and sky:
		sky.focus = camera.focus
		sky.focus_altitude = camera.altitude
		# Eyes adapt: low over the night side the exposure rises (from orbit it stays at day level).
		var night := 1.0 - smoothstep(-0.13, 0.13, camera.focus.dot(sky.sun_dir))  # (rises before the land goes dark: no dark dip after sunset)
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
	# Living world (M2): rain overhead, running water and lava near the focus.
	if soundscape.has_method("set_rain") and caster:
		var wet := data.surface2_at(f).g
		var lava := data.surface2_at(f).a
		for k in 8:
			var a := k * TAU / 8.0
			var dn := (f + (t * cos(a) + b * sin(a)) * r * 0.6).normalized()
			var s2 := data.surface2_at(dn)
			wet = maxf(wet, s2.g * 0.8)
			lava = maxf(lava, s2.a * 0.8)
		var near := 1.0 - smoothstep(0.3, 0.75, camera.zoom_t())
		var rain := caster.rain_at(f)
		if weather and weather.is_inside_tree():
			rain = maxf(rain, weather.rain_at(f))
		soundscape.set_rain(rain * (1.0 - camera.zoom_t() * 0.7))
		soundscape.set_river(wet * near)
		soundscape.set_lava(lava * near)
	if soundscape.has_method("set_village") and village:
		var dist := f.angle_to(oasis_dir) * data.radius
		soundscape.set_village((1.0 - smoothstep(60.0, 220.0, dist)) * (1.0 - smoothstep(0.45, 0.8, camera.zoom_t())))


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
		KEY_F3:
			sky.season = fposmod(sky.season + 0.125, 1.0)
		KEY_F4:
			if site and site.has_method("awaken"):
				site.call("awaken")
		KEY_V:
			if not title_mode:
				if cinematic == null:
					cinematic = Cinematic.new()
					cinematic.main = self
					cinematic.camera = camera
					cinematic.data = data
					add_child(cinematic)
				if not cinematic.active:
					cinematic.start()
					get_viewport().set_input_as_handled()
		KEY_F2:
			GameSettings.cloud_quality = (GameSettings.cloud_quality + 1) % 4  # M7 light: four levels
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
