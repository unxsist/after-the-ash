extends Node
## Dev (`--hero-shots=DIR` with --shot=ANY, --view=village, --no-mission): composed stills for the session reports, from
## one planet load: the camera placed by hand, the UI hidden, 95% JPGs named <DIR>/<name>.jpg. Runs in the game's own time
## (the clouds, the crowd and the particles move as they do for a player); the hour holds still.
##   --hero-only=name,name   only these shots
##   --hero-green            lets life flood the land around the site first (a healed world)
## Kills itself after --hero-timeout seconds (default 900).

var main: Node
var camera: PlanetCamera
var _xf := Transform3D()
var _fov := 40.0
var _hold := false
var _out := ""


func _ready() -> void:
	process_priority = 100000
	Shot.hold()
	get_tree().create_timer(float(Shot.arg("hero-timeout", "900")), true, false, true).timeout.connect(func() -> void:
		push_error("hero-shots: timed out")
		OS.kill(OS.get_process_id()))
	_run()


func _process(_d: float) -> void:
	if _hold and camera:
		camera.global_transform = _xf
		camera.fov = _fov


func _run() -> void:
	while main.get("caster") == null or main.get("camera") == null:
		await get_tree().process_frame
	while main.get("tribe") == null or main.get("tribe").get("crowd") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	await _frames(30)
	camera = main.get("camera")
	var sky: TimeOfDay = main.get("sky")
	var data: PlanetData = main.data
	sky.paused = true
	main.get("caster").set("enabled", false)
	for n in get_tree().get_nodes_in_group(&"hud"):
		(n as CanvasItem).visible = false
	GameUI.set_hud_visible(false)
	_out = String(Shot.arg("hero-shots"))
	if not _out.is_absolute_path():
		_out = ProjectSettings.globalize_path("res://").path_join("..").path_join(_out).simplify_path()
	DirAccess.make_dir_recursive_absolute(_out)
	var only := String(Shot.arg("hero-only", "")).split(",", false)
	var village: Node3D = main.get("village")
	var hero: Node3D = main.get("heroine")
	var r := data.radius
	var center: Vector3 = (village.get("center") as Vector3).normalized()
	var ground := func(d: Vector3) -> float: return maxf(data.height_at(d.normalized()), 0.0)

	# Liora up close, in warm afternoon light, the village behind her. She faces the sun.
	if only.is_empty() or "liora" in only:
		var dir: Vector3 = hero.global_position.normalized()
		sky.set_local_hour(dir, float(Shot.arg("hero-liora-hour", "15.6")))
		var sun: Vector3 = (sky.sun_dir - dir * sky.sun_dir.dot(dir)).normalized()
		hero.call("place", dir, sun)
		await _frames(20)
		var feet: Vector3 = hero.global_position
		var up := feet.normalized()
		var side := sun.cross(up).normalized()
		var pos := feet + sun * 1.28 - side * 0.34 + up * 1.56
		await _shot("liora_up_close", pos, feet + up * 1.47, 30.0, 90)

	# The plaza in the golden hour: the named villagers by the fire, the tribe going about the evening behind them.
	if only.is_empty() or "plaza" in only:
		var fire := center  # (the fire stands at the heart of the plaza; its POIs are the spots around it)
		sky.set_local_hour(fire, float(Shot.arg("hero-plaza-hour", "16.9")))
		await _frames(240)
		var east := fire.cross(Vector3.UP).normalized()
		var north := fire.cross(east).normalized()
		var sun: Vector3 = (sky.sun_dir - fire * sky.sun_dir.dot(fire)).normalized()
		# The camera looks across the fire with the sun at its shoulder.
		var heading: Vector3 = (sun + east * 0.3 + north * 0.1).normalized()
		var across: Vector3 = heading.cross(fire).normalized()
		var stand := func(along: float, cross_m: float) -> Vector3:
			return (fire + (heading * along + across * cross_m) / r).normalized()
		var names := [&"ilu", &"oru", &"sela", &"mimi"]
		var spots := [stand.call(2.3, -1.25), stand.call(2.5, -0.35), stand.call(2.4, 0.75), stand.call(3.0, 0.25)]
		for i in names.size():
			tribe.call("pose_for_shot", names[i], spots[i], stand.call(30.0, 0.0))
		await _frames(30)
		var at: Vector3 = stand.call(5.6, 0.25)
		var look: Vector3 = stand.call(1.0, 0.0)
		var h := func(d: Vector3) -> float: return float(tribe.call("_height", tribe.call("_to_plane", d)))
		await _shot("plaza_named_villagers", at * (r + h.call(at) + 1.3), look * (r + h.call(look) + 1.0), 44.0, 60)

	# Nahla and the children in their Tide colours, as they come into the village.
	if only.is_empty() or "nahla" in only:
		sky.set_local_hour(center, float(Shot.arg("hero-nahla-hour", "15.4")))
		var sun: Vector3 = (sky.sun_dir - center * sky.sun_dir.dot(center)).normalized()
		var across: Vector3 = sun.cross(center).normalized()
		var spot := (center + (sun * 3.2 + across * 0.4) / r).normalized()
		tribe.call("spawn_newcomers", spot, RootsWind.NEWCOMERS)
		await _frames(10)
		var h := func(d: Vector3) -> float: return float(tribe.call("_height", tribe.call("_to_plane", d)))
		var at := (spot + (sun * 4.0 - across * 0.4) / r).normalized()
		var off := {&"Nahla": Vector2(0.0, 0.0), &"Noa": Vector2(0.75, -0.75), &"Rii": Vector2(0.65, 0.8)}
		for who: StringName in off:
			var o: Vector2 = off[who]
			tribe.call("pose_for_shot", who, (spot + (sun * o.x + across * o.y) / r).normalized(), at)
		await _frames(30)
		await _shot("nahla_arrives", at * (r + h.call(spot) + 1.5), spot * (r + h.call(spot) + 0.88), 40.0, 40)

	# Wildlife on healed land: the deer on the greenest ground they have found, the sun behind the camera.
	if only.is_empty() or "wildlife" in only:
		# A stretch of land healed as a player would heal it, then time for the plants and the deer to come.
		var world: WorldSim = main.get("world")
		var t0 := center.cross(Vector3.UP).normalized()
		var meadow := center
		var flattest := INF
		for k in 24:
			var c := (center + t0.rotated(center, k * TAU / 24.0) * (55.0 + 25.0 * (k % 2)) / r).normalized()
			if c.angle_to(main.get("site_dir")) * r < 70.0:
				continue
			var bump := 0.0
			for j in 12:
				var q := (c + t0.rotated(c, j * TAU / 12.0) * 16.0 / r).normalized()
				var hq := data.height_at(q)
				bump += absf(hq - data.height_at(c)) + (40.0 if hq < 1.5 else 0.0)
			if bump < flattest:
				flattest = bump
				meadow = c
		world.add_effect(WorldSim.Brush.LIFE, meadow, 42.0, 0.85, 0.6)
		world.add_effect(SpellPhysics.RAIN.brush, meadow, 42.0, SpellPhysics.RAIN.amount, 8.0)
		camera.look_from(meadow, 40.0, camera.heading, 0.0)
		camera.snap()
		await _frames(int(Shot.arg("hero-grow-frames", "3500")))
		var fauna: Node = main.get_node_or_null("Fauna")
		var best := {}
		var wait := 0
		while fauna and wait < 3000:
			await get_tree().process_frame
			wait += 1
			if wait % 300 != 0:
				continue
			var score := -1.0
			for deer: Dictionary in fauna.get("_deer"):
				if deer.alive and float(deer.scale) > 0.9:
					var d: Vector3 = (deer.dir as Vector3).normalized()
					var life: float = data.surface_at(d).g
					for k in 6:
						var o: Vector3 = d.cross(Vector3.UP).normalized().rotated(d, k * TAU / 6.0) * 5.0 / r
						life = minf(life, data.surface_at((d + o).normalized()).g) - absf(data.height_at((d + o).normalized()) - data.height_at(d)) * 0.25
					if life > score:
						score = life
						best = deer
			if score > 0.45 and wait > 1200:
				break
		if not best.is_empty():
			var d: Vector3 = (best.dir as Vector3).normalized()
			sky.set_local_hour(d, float(Shot.arg("hero-deer-hour", "10.6")))
			var sun: Vector3 = (sky.sun_dir - d * sky.sun_dir.dot(d)).normalized()
			var side := sun.cross(d).normalized()
			var at := (d + (sun * 11.0 + side * 4.0) / r).normalized()
			var look: Vector3 = d * (r + ground.call(d) + 1.1)
			print("hero-shots: a deer on life %.2f" % data.surface_at(d).g)
			await _shot("wildlife", at * (r + ground.call(d) + 7.5), look, 38.0, 40)

	# The planet from high up at dawn.
	if only.is_empty() or "dawn" in only:
		sky.set_local_hour(center, float(Shot.arg("hero-dawn-hour", "7.8")))
		var sun: Vector3 = (sky.sun_dir - center * sky.sun_dir.dot(center)).normalized()
		var at := (center + sun * 0.22).normalized()
		await _shot("planet_dawn", at * (r + 640.0), center * r, 46.0, 120)

	OS.kill(OS.get_process_id())


func _shot(file: String, pos: Vector3, target: Vector3, fov: float, frames: int) -> void:
	var up := pos.normalized()
	_xf = Transform3D(Basis.looking_at(target - pos, up), pos)
	_fov = fov
	_hold = true
	camera.look_from(target.normalized(), maxf(pos.length() - main.data.radius, 1.0), camera.heading, 0.0)
	camera.snap()
	await _frames(frames)
	await RenderingServer.frame_post_draw
	var img := (Shot.ui_parent() as SubViewport).get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	var path := _out.path_join(file + ".jpg")
	img.save_jpg(path, 0.95)
	print("hero-shots: saved ", path)
	_hold = false


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
