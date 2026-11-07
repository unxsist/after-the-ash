extends Node
## Wildlife harness. Starts the real game through main.tscn, finds the greenest ground and a living shallow near the oasis,
## and photographs the fauna from low cameras in one load.
##
##   godot_console --rendering-driver vulkan --fixed-fps 10 res://scenes/dev/fauna_test.tscn -- \
##       --shot=build/x/fauna.jpg --shot-size=2560x1440 --no-mission [--plan=meadow@7.5,shore@9,birds@10,dusk@19.2,...] [--show-all]
##       [--census]
## Saves <shot>_<view>_<hour>.jpg. Without --show-all it only shows what the living land allows.
## Views: meadow, low (the game's cameras), herd, deer (close), flutter (butterflies), shore (fish), birds, dusk (fireflies);
## premium fauna: game-plaza, game-village, game-low, game-far frame a deer with the player's own cameras (16, 42, 55, 95 m).
## --fauna-seed=N makes the herd the same each run (before and after shots), --heading=DEG, --deer-dist=M, --deer-rise=M.
## --deer-only hides the butterflies and fireflies; --herd-here gathers the herd on the meadow; a plan entry can play a clip: deer:walk:0.2:30@10.6 (view:clip:phase:face@hour);
## --deer-gait measures foot slide and stride through the instance, in the engine.
## --census prints what is out on the meadow and on dead ash, and quits: life must follow the healed land.
## Quits by itself: a watchdog kills the run after --fauna-timeout seconds (default 600).

var main: Node3D
var data: PlanetData
var cam: Camera3D
var fauna: Fauna
var _deer_face := INF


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
	if Shot.args.has("deer-clip"):
		fauna.dev_clip = StringName(Shot.arg("deer-clip", "idle"))
		fauna.dev_phase = float(Shot.arg("deer-phase", "-1"))
	fauna.dev_no_small = Shot.args.has("deer-only")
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
	if Shot.args.has("no-vis-fade"):  # (is a dotted ghost a visibility-range fade? this turns the dithering off everywhere)
		for g: Node in main.find_children("*", "GeometryInstance3D", true, false):
			(g as GeometryInstance3D).visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	if Shot.args.has("herd-here"):
		_gather_herd(meadow)
	if Shot.args.has("deer-map"):
		var v: Node3D = main.get("village")
		var c: Vector3 = (v.get("center") as Vector3).normalized()
		var tt := c.cross(Vector3.UP).normalized()
		var bb := c.cross(tt)
		for ring: float in [28.0, 34.0, 40.0, 46.0, 52.0, 58.0, 64.0, 70.0]:
			var counts := {ok = 0, low = 0, dead = 0, village = 0, slope = 0}
			for k in 72:
				var a := k * TAU / 72.0
				var d := (c + (tt * cos(a) + bb * sin(a)) * ring / data.radius).normalized()
				if data.height_at(d) < 1.0:
					counts.low += 1
				elif data.surface_at(d).g < 0.5:
					counts.dead += 1
				elif fauna._in_village(d):
					counts.village += 1
				elif not fauna._can_graze(d):
					counts.slope += 1
				else:
					counts.ok += 1
			print("fauna_test: map ring %.0f m: %s" % [ring, str(counts)])
		OS.kill(OS.get_process_id())
	if Shot.args.has("deer-gait"):
		await _gait_report(meadow)
		OS.kill(OS.get_process_id())
	if Shot.args.has("deer-fright"):
		await _fright_report(meadow, base)
		OS.kill(OS.get_process_id())
	for entry in String(Shot.arg("plan", "meadow@7.5,shore@9,sky@10,dusk@19.2")).split(",", false):
		var parts := entry.split("@")
		# premium fauna: view[:clip[:phase[:face]]]@hour plays a clip on every deer and turns the framed one (face: degrees from side-on)
		var bits := parts[0].split(":")
		var view := bits[0]
		var tag := parts[0].replace(":", "_")
		if bits.size() > 1:
			fauna.dev_clip = StringName(bits[1])
			fauna.dev_phase = float(bits[2]) if bits.size() > 2 else -1.0
		_deer_face = float(bits[3]) if bits.size() > 3 else INF
		var hour := float(parts[1]) if parts.size() > 1 else 9.0
		var spot := shore if view == "shore" else meadow
		main.sky.set_local_hour(spot, hour)
		_frame(view, spot)
		await _frames(2)
		if Shot.args.has("show-all"):
			fauna.warm_up()
		await _frames(int(Shot.arg("frames", "24")))
		if view in ["birds", "deer", "dusk", "flutter", "d20", "d50", "d100", "game-plaza", "game-village", "game-low", "game-far"]:
			_frame(view, spot)  # things have moved on since: frame again, right before the picture
			await _frames(2)
		await RenderingServer.frame_post_draw
		var img: Image = Shot._vp.get_texture().get_image()
		var path := "%s_%s_%04.1f.jpg" % [base, tag, hour]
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
	# premium fauna: nobody stands on dead land, around the village as well
	# and more come as life spreads
	var before_n := 0
	for h: Dictionary in fauna._herds:
		before_n += 1 if h.active else 0
	main.camera.look_from(meadow, 24.0, 0.0, 8.0)
	main.camera.snap()
	for i in 60:
		data.life_fraction = 0.2  # (held: the sim's refresh writes its own value every 2 s)
		await get_tree().process_frame
	var after_n := 0
	for h: Dictionary in fauna._herds:
		after_n += 1 if h.active else 0
	print("fauna_test: census: herds at the land's own life %d, with life fraction 0.2 at the meadow %d of %d" % [before_n, after_n, fauna._herds.size()])
	var on_dead := 0
	var total := 0
	for deer: Dictionary in fauna._deer:
		if deer.alive:
			total += 1
			if data.surface_at(deer.dir).g < 0.5:
				on_dead += 1
	print("fauna_test: census: %d deer alive, %d on dead land, life fraction %.3f" % [total, on_dead, data.life_fraction])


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
		"game-plaza":  # premium fauna: a deer through the player's own cameras (src/dev/perf_views.gd VIEWS)
			main.camera.look_from(_a_deer(spot), 16.0, heading, -42.0)
		"game-village":
			main.camera.look_from(_a_deer(spot), 42.0, heading, -22.0)
		"game-low":
			main.camera.look_from(_a_deer(spot), 55.0, heading, 6.0)
		"game-far":
			main.camera.look_from(_a_deer(spot), 95.0, heading, -14.0)
		"d20", "d50", "d100":  # premium fauna: the deer dead centre at the game's FOV from D metres, 40 degrees down
			var d3 := _a_deer(spot)
			var dist := float(view.substr(1))
			main.camera.look_from(d3, minf(dist, 40.0), heading, 0.0)
			main.camera.snap()
			_game_cam(d3 * (data.radius + data.height_at(d3) + 0.7), dist, deg_to_rad(float(Shot.arg("deer-pitch", "40"))))
			if _deer_face != INF:
				_turn_framed_deer(d3)
			return
		"deer":
			var d2 := _a_deer(spot)
			main.camera.look_from(d2, 6.0, heading, 0.0)
			main.camera.snap()
			_close_cam(d2 * (data.radius + data.height_at(d2) + float(Shot.arg("deer-look", "0.8"))), float(Shot.arg("deer-dist", "4.2")), float(Shot.arg("deer-rise", "1.0")))
			if _deer_face != INF:
				_turn_framed_deer(d2)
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


## premium fauna: the herd on this meadow, spread out, so before and after shots frame the same place.
func _gather_herd(spot: Vector3) -> void:
	var t := spot.cross(Vector3.UP).normalized()
	var b := spot.cross(t)
	var i := 0
	for deer: Dictionary in fauna._deer:
		deer.alive = true
		deer.herd = -1
		deer.appear = 1.0
		var a := i * 2.399
		var r := 0.0 if i == 0 else 2.2 + 2.1 * sqrt(float(i))
		deer.dir = (spot + (t * cos(a) + b * sin(a)) * r / data.radius).normalized()
		deer.heading = (t * cos(a * 1.7 + 1.0) + b * sin(a * 1.7 + 1.0)).normalized()
		i += 1


## premium fauna: the fright for real, no dev clip: Liora hurries at the herd, then a volcano is cast (through the caster's own signal). Prints who bolts, when, how far from her, how fast, whether anyone sticks; shots mid-flight.
func _fright_report(spot: Vector3, base: String) -> void:
	fauna.dev_clip = &""
	fauna.dev_show_all = false
	if not Shot.args.has("herd-here"):
		# the real herds, where the game put them
		await _frames(120)
		spot = _a_deer(spot)
		print("fauna_test: fright: real herds, framed deer on life %.2f" % data.surface_at(spot).g)
	var hero: Node3D = main.get("heroine")
	var t := spot.cross(Vector3.UP).normalized()
	var r: float = data.radius
	main.sky.set_local_hour(spot, 10.6)
	for deer: Dictionary in fauna._deer:
		deer.state = &"graze"
		deer.timer = 60.0
		fauna._deer_play(deer, &"graze", 0.0, randf())
	hero.call("place", (spot + t * 45.0 / r).normalized(), -t)
	await _frames(10)
	hero.call("walk_to", spot, true)
	print("fauna_test: fright: Liora runs at the herd from 45 m")
	var first := -1.0
	var shot_done := false
	for frame in 900:
		await get_tree().process_frame
		var hero_dir: Vector3 = hero.global_position.normalized()
		var nearest := INF
		var fleeing := 0
		for deer: Dictionary in fauna._deer:
			if deer.alive:
				nearest = minf(nearest, (deer.dir as Vector3).angle_to(hero_dir) * r)
				if deer.state == &"flee":
					fleeing += 1
		if fleeing > 0 and first < 0.0:
			first = float(frame) / 30.0
			print("fauna_test: fright: first bolt %.1f s after she set off, nearest deer %.1f m from her (running reach %.0f m)" % [first, nearest, Fauna.DEER_SHY_RUNNING])
		if first >= 0.0 and not shot_done and float(frame) / 30.0 > first + 1.0:
			await _fright_shot(base + "_run", hero_dir)
			shot_done = true
		if frame % 90 == 0:
			print("fauna_test: fright: t=%.0f s fleeing %d, states %s, nearest %.1f m" % [float(frame) / 30.0, fleeing, _deer_states(), nearest])
	print("fauna_test: fright: after 30 s: %s" % _deer_states())
	# The spell: everyone calm, Liora far away, then the caster's own signal
	hero.call("place", (spot + t * 90.0 / r).normalized(), -t)
	for deer: Dictionary in fauna._deer:
		if deer.alive:
			for k in 30:
				deer.dir = fauna._near(spot, 14.0)
				if fauna._can_graze(deer.dir):
					break
			deer.state = &"graze"
			deer.timer = 60.0
			deer.pace = 0.0
			fauna._deer_play(deer, &"graze", 0.0, randf())
	await _frames(30)
	var before := {}
	for i in fauna._deer.size():
		before[i] = fauna._deer[i].dir
	main.caster.cast.emit(&"volcano", spot * r)
	await _frames(45)
	print("fauna_test: fright: 1.5 s after a volcano at the herd's centre: %s" % _deer_states())
	await _fright_shot(base + "_volcano", spot)
	var moved: Array[float] = []
	for frame in 150:
		await get_tree().process_frame
	var stuck := 0
	for i in fauna._deer.size():
		var deer: Dictionary = fauna._deer[i]
		if not deer.alive:
			continue
		var m: float = (deer.dir as Vector3).angle_to(before[i]) * r
		moved.append(m)
		if m < 3.0:
			stuck += 1
	moved.sort()
	print("fauna_test: fright: moved ", moved)
	print("fauna_test: fright: 6.5 s later, %d deer moved %.1f to %.1f m (median %.1f); %d stayed within 3 m. %s" % [moved.size(), moved[0], moved[moved.size() - 1], moved[moved.size() / 2], stuck, _deer_states()])


func _deer_states() -> Dictionary:
	var out := {}
	for deer: Dictionary in fauna._deer:
		if deer.alive:
			out[deer.state] = int(out.get(deer.state, 0)) + 1
	return out


func _fright_shot(path_base: String, near: Vector3) -> void:
	var look := near
	for deer: Dictionary in fauna._deer:
		if deer.alive and deer.state == &"flee":
			look = deer.dir
			break
	_game_cam(look * (data.radius + data.height_at(look) + 0.7), 16.0, deg_to_rad(38.0))
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path_base + ".jpg").simplify_path()
	img.save_jpg(abs_path, 0.92)
	print("fauna_test: saved ", abs_path)
	if cam:
		cam.queue_free()
		cam = null


## premium fauna: in the engine, the real path: a deer walks and flees over the meadow; every frame the planted toes' world positions are read from the VAT (the rows the shader reads,
## through the instance's transform). How far does a planted toe move, and does the distance covered per clip cycle match the clip's stride?
func _gait_report(spot: Vector3) -> void:
	var vat: Image = (load("res://assets/models/fauna/deer_vat.exr") as Texture2D).get_image()
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/models/fauna/deer.json"))
	# in-engine rest toe positions (Godot axes) of the hoof bones
	var toes := {"FR": ["fhoof.R", Vector3(0.055, 0.0, -0.4385)], "FL": ["fhoof.L", Vector3(-0.055, 0.0, -0.4385)],
			"HR": ["hhoof.R", Vector3(0.112, 0.0, 0.4385)], "HL": ["hhoof.L", Vector3(-0.112, 0.0, 0.4385)]}
	main.camera.look_from(spot, 30.0, 0.0, 0.0)
	main.camera.snap()
	var deer: Dictionary = fauna._deer[0]
	deer.alive = true
	deer.scale = 1.0
	deer.dir = spot
	for clip: StringName in [&"walk", &"flee"]:
		var c: Dictionary = meta.clips[String(clip)]
		var pace := 0.9 if clip == &"walk" else 1.0
		deer.state = &"dev_gait"
		deer.pace = pace
		deer.heading = spot.cross(Vector3.UP).normalized()
		fauna._deer_play(deer, clip, 0.0, 0.0)
		deer.rate = pace
		var tracks := {}
		for k in toes:
			tracks[k] = []
		var start: Vector3 = deer.dir
		var dist := 0.0
		var cycles := 0.0
		var dt := 1.0 / 240.0
		var steps := int(float(c.duration) / pace * 2.0 / dt)
		for step in steps:
			var before: Vector3 = deer.dir
			var speed: float = float(c.speed) * float(deer.scale) * pace
			var here: Vector3 = deer.dir
			var h: Vector3 = (deer.heading as Vector3)
			h = (h - here * here.dot(h)).normalized()
			deer.heading = h
			deer.dir = (here + h * speed * dt / data.radius).normalized()
			dist += (deer.dir as Vector3).angle_to(before) * data.radius
			fauna._advance_clip(deer, dt)
			cycles += dt * pace / float(c.duration)
			# the toe through the instance: flat, on a sphere of the deer's own height, so it's the clip and the speed being measured and not the terrain
			var ph: float = deer.phase
			var fr: float = fposmod(ph, 1.0) * float(c.frames)
			var f0 := int(floor(fr))
			var f1 := (f0 + 1) % int(c.frames)
			var tt := fr - f0
			var r := data.radius
			var basis := Basis.looking_at(h, here)
			var origin: Vector3 = here * r
			for k in toes:
				var col: int = 2 * (meta.bone_names as Array).find(toes[k][0])
				var rest: Vector3 = toes[k][1]
				var ha: Color = vat.get_pixel(col, int(c.start) + f0)
				var hb: Color = vat.get_pixel(col, int(c.start) + f1)
				var qa: Color = vat.get_pixel(col + 1, int(c.start) + f0)
				var qb: Color = vat.get_pixel(col + 1, int(c.start) + f1)
				var q0 := Quaternion(qa.r, qa.g, qa.b, qa.a)
				var q1 := Quaternion(qb.r, qb.g, qb.b, qb.a)
				var q := q0.slerp(q1, tt)
				var local: Vector3 = q * rest + Vector3(lerpf(ha.r, hb.r, tt), lerpf(ha.g, hb.g, tt), lerpf(ha.b, hb.b, tt))
				(tracks[k] as Array).append([basis * local + origin, local.y])
		var worst := 0.0
		var worst_held := 0.0
		for k in toes:
			# A stance: consecutive samples with the toe within 2 mm of the ground. "worst" takes the whole run, including the instants the toe is touching down and lifting off between two clip frames;
			# "held" leaves out one clip frame's worth of samples at each end (what the eye sees as a planted foot).
			var run: Array = []
			var skip := int(float(c.duration) / pace / float(c.frames) / dt)
			for sample: Array in tracks[k]:
				if float(sample[1]) < 0.002:
					run.append(sample[0])
				else:
					if run.size() > 2:
						worst = maxf(worst, (run[0] as Vector3).distance_to(run[run.size() - 1]))
						if run.size() > 2 * skip + 1:
							worst_held = maxf(worst_held, (run[skip] as Vector3).distance_to(run[run.size() - 1 - skip]))
					run = []
		var stride: float = dist / maxf(cycles, 1e-4)
		print("fauna_test: gait %s: %.3f m/s, covered %.3f m in %.2f cycles = %.3f m a cycle (clip stride %.3f, ratio %.3f), planted toe slide in the world: held %.2f cm, whole contact %.2f cm (frames %d)" % [
				clip, float(c.speed) * pace, dist, cycles, stride, float(c.speed) * float(c.duration), stride / (float(c.speed) * float(c.duration)), worst_held * 100.0, worst * 100.0, int(c.frames)])


## --deer-kind=doe|stag|fawn: which deer the close views frame
func _framed_deer() -> Variant:
	var kind := StringName(Shot.arg("deer-kind", "doe"))
	for deer: Dictionary in fauna._deer:
		if deer.alive and fauna._deer_looks[int(deer.look)].name == kind:
			return deer
	return null


func _a_deer(fallback: Vector3) -> Vector3:
	var deer: Variant = _framed_deer()
	return (deer as Dictionary).dir if deer != null else fallback


func _a_home(kind: String, fallback: Vector3) -> Vector3:
	if fauna._small.has(kind):
		for h: Variant in fauna._small[kind].homes:
			if h != null:
				return h
	return fallback


## Turns the framed deer: face 0 = side on with its nose to the right of the picture, 90 = toward the camera.
func _turn_framed_deer(at: Vector3) -> void:
	var up := at.normalized()
	var right: Vector3 = cam.global_basis.x
	right = (right - up * up.dot(right)).normalized()
	var deer: Variant = _framed_deer()
	if deer != null:
		(deer as Dictionary).heading = right.rotated(up, deg_to_rad(_deer_face))


## premium fauna: the game's 50 degree lens, D metres from a point, pitched down: 1544 / D px per metre at 1440p.
func _game_cam(at: Vector3, distance: float, pitch: float) -> void:
	var up := at.normalized()
	var look: Vector3 = -(main.camera.global_basis.z as Vector3)
	look = (look - up * up.dot(look)).normalized()
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.near = 0.1
	cam.far = 12000.0
	main.add_child(cam)
	cam.global_position = at - look * distance * cos(pitch) + up * distance * sin(pitch)
	cam.look_at(at, up)
	cam.current = true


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
