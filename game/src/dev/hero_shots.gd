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

	# Liora up close, in the low warm sun, the village behind her. She faces the sun.
	if only.is_empty() or "liora" in only:
		var dir: Vector3 = hero.global_position.normalized()
		sky.set_local_hour(dir, float(Shot.arg("hero-liora-hour", "14.8")))
		var sun: Vector3 = (sky.sun_dir - dir * sky.sun_dir.dot(dir)).normalized()
		hero.call("place", dir, sun)
		await _frames(20)
		var feet: Vector3 = hero.global_position
		var up := feet.normalized()
		var side := sun.cross(up).normalized()
		var pos := feet + sun * 1.75 - side * 0.5 + up * 1.5
		await _shot("liora_up_close", pos, feet + up * 1.43, 32.0, 90)

	# The plaza at dusk with the named villagers, firelight and lanterns, the tribe gathered behind them.
	if only.is_empty() or "plaza" in only:
		var fire := center
		var pois: Array = village.call("pois_of", TribeDefs.Poi.FIRE)
		if not pois.is_empty():
			fire = (pois[0].pos as Vector3).normalized()
		sky.set_local_hour(fire, 18.7)
		await _frames(400)  # the tribe gathers at the fire from 18:00
		var east := fire.cross(Vector3.UP).normalized()
		var north := fire.cross(east).normalized()
		var names := [&"ilu", &"oru", &"sela", &"mimi"]
		var heading: Vector3 = (east * 0.5 - north).normalized()  # from the fire toward the camera's side
		var stand := func(along: float, across: float) -> Vector3:
			return (fire + (heading * along + heading.cross(fire).normalized() * across) / r).normalized()
		var spots := [stand.call(6.4, -1.9), stand.call(6.6, -0.5), stand.call(6.5, 1.0), stand.call(6.9, 0.2)]
		for i in names.size():
			tribe.call("pose_for_shot", names[i], spots[i], stand.call(30.0, 0.0))
		await _frames(30)
		var at: Vector3 = stand.call(13.0, 0.7)
		var pos: Vector3 = at * (r + ground.call(at) + 2.3)
		var look: Vector3 = stand.call(5.0, 0.0)
		await _shot("plaza_named_villagers", pos, look * (r + ground.call(look) + 1.2), 38.0, 60)

	# The planet from high up at dawn.
	if only.is_empty() or "dawn" in only:
		sky.set_local_hour(center, 6.35)
		var off := center.cross(Vector3.UP).normalized()
		var at := (center + off * 0.25).normalized()
		await _shot("planet_dawn", at * (r + 620.0), center * r, 46.0, 120)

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
