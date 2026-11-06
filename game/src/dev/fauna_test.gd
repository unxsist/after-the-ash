extends Node
## Wildlife harness. Starts the real game through main.tscn, finds the greenest ground and a living shallow near the oasis,
## and photographs the fauna from low cameras in one load.
##
##   godot_console --rendering-driver vulkan --fixed-fps 10 res://scenes/dev/fauna_test.tscn -- \
##       --shot=build/x/fauna.jpg --shot-size=2560x1440 --no-mission [--plan=meadow@7.5,shore@9,birds@10,dusk@19.2,...] [--show-all]
##       [--census]
## Saves <shot>_<view>_<hour>.jpg. Without --show-all it only shows what the living land allows.
## Views: meadow, low (the game's cameras), herd, deer (close), flutter (butterflies), shore (fish), birds, dusk (fireflies).
## --census prints what is out on the meadow and on dead ash, and quits: life must follow the healed land.
## Quits by itself: a watchdog kills the run after --fauna-timeout seconds (default 600).

var main: Node3D
var data: PlanetData
var cam: Camera3D
var fauna: Fauna


func _ready() -> void:
	Shot.hold()  # never released: this script captures its own frames and quits
	get_tree().create_timer(float(Shot.arg("fauna-timeout", "600")), true, false, true).timeout.connect(func() -> void:
		push_error("fauna_test: timed out")
		OS.kill(OS.get_process_id()))
	for kv in [["view", "low"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	_run()


func _run() -> void:
	while main.get("caster") == null or main.get("camera") == null or main.get_node_or_null("Fauna") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	while tribe != null and tribe.get("crowd") == null:
		await get_tree().process_frame
	await _frames(int(Shot.arg("settle", "150")))  # the deer take a moment to find their pastures
	data = main.data
	fauna = main.get_node("Fauna")
	main.sky.paused = true
	main.caster.enabled = false
	GameUI.set_hud_visible(false)
	var base := String(Shot.arg("shot")).get_basename()
	var meadow := _greenest()
	var shore := _shallows(meadow)
	if Shot.args.has("census"):
		await _census(meadow)
		OS.kill(OS.get_process_id())
	print("fauna_test: meadow at life %.2f, shore height %.2f" % [data.surface_at(meadow).g, data.height_at(shore)])
	for entry in String(Shot.arg("plan", "meadow@7.5,shore@9,sky@10,dusk@19.2")).split(",", false):
		var parts := entry.split("@")
		var view := parts[0]
		var hour := float(parts[1]) if parts.size() > 1 else 9.0
		var spot := shore if view == "shore" else meadow
		main.sky.set_local_hour(spot, hour)
		_frame(view, spot)
		await _frames(2)
		if Shot.args.has("show-all"):
			fauna.warm_up()
		await _frames(int(Shot.arg("frames", "24")))
		if view in ["birds", "deer", "dusk", "flutter"]:
			_frame(view, spot)  # things have moved on since: frame again, right before the picture
			await _frames(2)
		await RenderingServer.frame_post_draw
		var img: Image = Shot._vp.get_texture().get_image()
		var path := "%s_%s_%04.1f.jpg" % [base, view, hour]
		var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
		DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
		img.save_jpg(abs_path, 0.92)
		print("fauna_test: saved ", abs_path)
	OS.kill(OS.get_process_id())


## Life follows the healed land: a numeric check. Dead ash must stay empty, the meadow must not.
func _census(meadow: Vector3) -> void:
	var dead := meadow
	var worst := INF
	for i in 400:
		var d := Vector3(sin(i * 2.399) * sqrt(1.0 - pow(1.0 - 2.0 * (i + 0.5) / 400.0, 2.0)), 1.0 - 2.0 * (i + 0.5) / 400.0,
				cos(i * 2.399) * sqrt(1.0 - pow(1.0 - 2.0 * (i + 0.5) / 400.0, 2.0)))
		if data.height_at(d) < 2.0:
			continue
		# dead for at least 110 m around (the birds and the rest look that far)
		var life := 0.0
		var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
		var b := d.cross(t)
		for k in 48:
			var a := k * 2.399
			life = maxf(life, data.surface_at((d + (t * cos(a) + b * sin(a)) * (10.0 + k * 3.0) / data.radius).normalized()).g)
		if life < worst:
			worst = life
			dead = d
	for entry: Array in [["meadow", meadow], ["dead ash", dead]]:
		main.sky.set_local_hour(entry[1], 10.0)
		main.camera.look_from(entry[1], 24.0, 0.0, 8.0)
		main.camera.snap()
		for i in 240:
			await get_tree().process_frame
		print("fauna_test: census %s (life here %.2f, worst near %.2f): %s" % [entry[0], data.surface_at(entry[1]).g, worst, str(fauna.census())])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## The greenest gentle ground within 170 m of the oasis, off the village.
func _greenest() -> Vector3:
	var o := data.oases[0]
	var c := Vector3(o.x, o.y, o.z)
	var village: Node3D = main.get("village")
	var vc: Vector3 = (village.get("center") as Vector3).normalized() if village else c
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_score := -INF
	for dist in range(10, 171, 10):
		for i in 36:
			var a := i * TAU / 36.0
			var d := (c + (t * cos(a) + b * sin(a)) * dist / data.radius).normalized()
			var h := data.height_at(d)
			if h < 1.0:
				continue
			var rough := 0.0
			for k in 6:
				var ka := k * TAU / 6.0
				rough = maxf(rough, absf(data.height_at((d + (t * cos(ka) + b * sin(ka)) * 6.0 / data.radius).normalized()) - h))
			var ring := 0.0
			for k in 12:
				var ka := k * TAU / 12.0
				ring += data.surface_at((d + (t * cos(ka) + b * sin(ka)) * 14.0 / data.radius).normalized()).g / 12.0
			var score := ring + data.surface_at(d).g * 0.5 - rough * 0.12 - (2.0 if d.angle_to(vc) * data.radius < 66.0 else 0.0)
			if score > best_score:
				best_score = score
				best = d
	return best


## The shallows nearest a point.
func _shallows(from: Vector3) -> Vector3:
	var t := from.cross(Vector3.UP).normalized()
	var b := from.cross(t)
	var best := from
	var best_d := INF
	for dist in range(5, 200, 5):
		for i in 36:
			var a := i * TAU / 36.0
			var d := (from + (t * cos(a) + b * sin(a)) * dist / data.radius).normalized()
			var h := data.height_at(d)
			if h < -0.5 and h > -1.8 and dist < best_d:
				best_d = dist
				best = d
	return best


func _frame(view: String, spot: Vector3) -> void:
	if cam:
		cam.queue_free()
		cam = null
	var heading := deg_to_rad(float(Shot.arg("heading", "30")))
	main.camera.pitch_override = 0.0
	match view:
		"meadow":
			main.camera.look_from(spot, 11.0, heading, 8.0)
		"low":
			main.camera.look_from(spot, 30.0, heading, -8.0)
		"herd":
			main.camera.look_from(_a_deer(spot), float(Shot.arg("herd-alt", "6")), heading, 6.0)
		"deer":
			var d2 := _a_deer(spot)
			main.camera.look_from(d2, 6.0, heading, 0.0)
			main.camera.snap()
			_close_cam(d2 * (data.radius + data.height_at(d2) + 0.8), float(Shot.arg("deer-dist", "4.2")), 1.0)
			return
		"flutter":
			main.camera.look_from(spot, 3.0, heading, 0.0)
			main.camera.pitch_override = -9.0
		"shore":
			main.camera.look_from(spot, 9.0, heading, -38.0)
		"dusk":
			main.camera.look_from(spot, float(Shot.arg("dusk-alt", "5")), heading, 0.0)
			main.camera.pitch_override = -9.0
		"birds":
			main.camera.look_from(spot, 24.0, heading, 8.0)
			main.camera.snap()
			for fl: Dictionary in fauna._flocks:
				if fl.birds.is_empty() or (Shot.args.has("bird") and int(fl.species) != int(Shot.arg("bird"))):
					continue
				var b: Dictionary = fl.birds[0]
				var xf: Transform3D = b.xform
				var up := xf.origin.normalized()
				cam = Camera3D.new()
				cam.fov = 40.0
				cam.near = 0.1
				cam.far = 12000.0
				main.add_child(cam)
				var fwd := -xf.basis.z.normalized()
				cam.global_position = xf.origin - fwd * 7.0 + up * 3.0 + xf.basis.x.normalized() * 4.0
				cam.look_at(xf.origin, up)
				cam.current = true
				return
		_:
			main.camera.look_from(spot, 14.0, heading, 10.0)
	main.camera.snap()


func _a_deer(fallback: Vector3) -> Vector3:
	for deer: Dictionary in fauna._deer:
		if deer.alive and float(deer.scale) > 0.9:
			return deer.dir
	return fallback


func _a_home(kind: String, fallback: Vector3) -> Vector3:
	if fauna._small.has(kind):
		for h: Variant in fauna._small[kind].homes:
			if h != null:
				return h
	return fallback


## A camera a few metres from a point, looking the way the game camera looks (so the land stays drawn).
func _close_cam(at: Vector3, distance: float, rise: float) -> void:
	var up := at.normalized()
	var look: Vector3 = -(main.camera.global_basis.z as Vector3)
	look = (look - up * up.dot(look)).normalized()
	cam = Camera3D.new()
	cam.fov = 42.0
	cam.near = 0.05
	cam.far = 12000.0
	main.add_child(cam)
	cam.global_position = at - look * distance + up * rise
	cam.look_at(at, up)
	cam.current = true
