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
		if not Shot.args.has(kv[0]) and not Shot.args.has("deer-arrival"):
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
	if Shot.args.has("deer-arrival"):
		await _arrival_report()
		OS.kill(OS.get_process_id())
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
	if Shot.args.has("deer-motion"):
		await _motion_report(meadow, base)
		OS.kill(OS.get_process_id())
	if Shot.args.has("bird-motion"):
		await _bird_motion(meadow, base)
		OS.kill(OS.get_process_id())
	if Shot.args.has("deer-pictures"):
		await _picture_report()
		OS.kill(OS.get_process_id())
	if Shot.args.has("bfly-motion"):
		await _bfly_motion(meadow, base)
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
		if Shot.args.has("plan-sheet"):
			# wave 2 (decision 7): 12 consecutive rendered frames of this view, the middle --sheet-crop of the picture (default 0.5)
			var cell := Vector2i(480, 270)
			var sheet := Image.create(cell.x * 4, cell.y * 3, false, Image.FORMAT_RGB8)
			var k := float(Shot.arg("sheet-crop", "0.5"))
			for n in 12:
				await RenderingServer.frame_post_draw
				var im: Image = Shot._vp.get_texture().get_image()
				im.convert(Image.FORMAT_RGB8)
				var sz := im.get_size()
				var crop := im.get_region(Rect2i(int(sz.x * (1.0 - k) * 0.5), int(sz.y * (1.0 - k) * 0.5), int(sz.x * k), int(sz.y * k)))
				crop.resize(cell.x, cell.y, Image.INTERPOLATE_BILINEAR)
				sheet.blit_rect(crop, Rect2i(Vector2i.ZERO, cell), Vector2i(n % 4 * cell.x, n / 4 * cell.y))
			var sp := ProjectSettings.globalize_path("res://").path_join("..").path_join("%s_%s_%04.1f_sheet.jpg" % [base, tag, hour]).simplify_path()
			DirAccess.make_dir_recursive_absolute(sp.get_base_dir())
			sheet.save_jpg(sp, 0.88)
			print("fauna_test: saved ", sp, " (%d fps)" % Engine.get_frames_per_second())
		await RenderingServer.frame_post_draw
		var img: Image = Shot._vp.get_texture().get_image()
		var path := "%s_%s_%04.1f.jpg" % [base, tag, hour]
		var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
		DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
		img.save_jpg(abs_path, 0.92)
		print("fauna_test: saved ", abs_path)
		var framed: Variant = _framed_deer()
		if framed != null:
			var sf: Color = data.surface_at(framed.dir)
			print("fauna_test: framed deer on ash %.2f life %.2f, %s, herd %d, %.0f m from its home" % [sf.r, sf.g, str(framed.state), framed.herd, (framed.dir as Vector3).angle_to(fauna._herds[framed.herd].home) * data.radius if framed.herd >= 0 else -1.0])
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
			var at2 := d2 * (data.radius + data.height_at(d2) + float(Shot.arg("deer-look", "0.8")))
			_close_cam(at2, float(Shot.arg("deer-dist", "4.2")), float(Shot.arg("deer-rise", "1.0")))
			if _deer_face != INF:
				_turn_framed_deer(d2)
				# wave 2: --deer-fwd=M aims at a point M metres ahead along the deer (0.85: the head), from the same distance
				var fd: Variant = _framed_deer()
				if Shot.args.has("deer-fwd") and fd != null:
					var up2 := at2.normalized()
					var tgt: Vector3 = at2 + ((fd as Dictionary).heading as Vector3) * float(Shot.arg("deer-fwd", "0.85"))
					cam.global_position += tgt - at2
					cam.look_at(tgt, up2)
			return
		"bfly", "fishc":  # wave 2: a close look at one butterfly's or fish's home (the shader flies it round there), from --small-dist metres
			var kind := "butterfly" if view == "bfly" else "fish"
			var s: Dictionary = fauna._small.get(kind, {})
			if s.is_empty():
				return
			var mm: MultiMesh = s.mm
			var home := Vector3.ZERO
			var best := -INF
			for i in mm.instance_count:
				var xf := mm.get_instance_transform(i)
				if xf.basis.get_scale().x > 0.01:
					# the most alive place (a meadow for a butterfly, a living shore for a fish), on level ground
					var hd := xf.origin.normalized()
					var sc: float = data.surface_at(hd).g if kind == "butterfly" else fauna._shore_life(hd)
					if kind == "butterfly":
						var tg := hd.cross(Vector3.UP if absf(hd.y) < 0.95 else Vector3.RIGHT).normalized()
						sc -= absf(data.height_at((hd + tg * 2.0 / data.radius).normalized()) - data.height_at(hd)) * 0.3
					if sc > best:
						best = sc
						home = xf.origin
			if home == Vector3.ZERO:
				return
			main.camera.look_from(home.normalized(), 6.0, heading, 0.0)
			main.camera.snap()
			var upc := home.normalized()
			var side := upc.cross(Vector3.UP if absf(upc.y) < 0.95 else Vector3.RIGHT).normalized()
			var dist := float(Shot.arg("small-dist", "3.5"))
			if cam == null:
				cam = Camera3D.new()
				cam.fov = 50.0
				cam.near = 0.05
				cam.far = 12000.0
				main.add_child(cam)
			var look_at := home + upc * (0.4 if kind == "butterfly" else 0.0)
			cam.global_position = look_at + side * dist * 0.8 + upc * dist * (0.6 if kind == "butterfly" else 1.2)
			cam.look_at(look_at, upc)
			cam.current = true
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


## premium fauna: motion judged in motion. Real time (no --fixed-fps): a real deer walks, lowers its head and grazes, rises, then bolts from a real startle, its own state machine driving the clips, with a game-lens camera following it at --motion-dist.
## Contact sheets of 12 consecutive frames: <base>_walk.jpg, _graze.jpg, _flee.jpg (--deer-kind picks the deer; --motion-angle the side the camera stands).
func _motion_report(spot: Vector3, base: String) -> void:
	fauna.dev_clip = &""
	var deer: Dictionary = _framed_deer()
	var dist := float(Shot.arg("motion-dist", "9"))
	var d0: Vector3 = deer.dir
	main.camera.look_from(d0, 30.0, deg_to_rad(float(Shot.arg("heading", "30"))), 0.0)
	main.camera.snap()
	var tt := d0.cross(Vector3.UP).normalized()
	# keep the others out of its way
	for other: Dictionary in fauna._deer:
		if other != deer:
			other.timer = 60.0
	var ahead := func() -> Vector3:
		var h: Vector3 = deer.heading
		return ((deer.dir as Vector3) + h.normalized() * 14.0 / data.radius).normalized()
	# calm first
	fauna._deer_to_idle(deer)
	deer.timer = 2.0
	await _follow(deer, dist, 1.0)
	fauna._deer_start_walk(deer, ahead.call())
	deer.timer = 30.0
	await _follow(deer, dist, 0.9)
	await _sheet(deer, dist, base + "_walk.jpg", 12, 0.107)
	print("fauna_test: motion: walk state %s clip %s pace %.2f" % [deer.state, deer.clip_name, deer.pace])
	# head down, graze: the state machine's own transition
	fauna._deer_play(deer, &"head_down", 0.3)
	deer.state = &"lower"
	deer.timer = float(fauna._deer_clips[&"head_down"].duration) * 0.97
	await _sheet(deer, dist, base + "_graze.jpg", 12, 0.3)
	print("fauna_test: motion: graze state %s clip %s" % [deer.state, deer.clip_name])
	deer.timer = 30.0
	await _follow(deer, dist, 0.5)
	fauna.startle(((deer.dir as Vector3) - (deer.heading as Vector3).normalized() * 6.0 / data.radius).normalized(), 30.0)
	var lead := float(Shot.arg("flee-lead", "0.6"))  # wave 2b: how long after the fright the sheet starts (minus 0.2 s)
	await _follow(deer, dist * 1.3, lead)
	print("fauna_test: motion: %.1f s after the fright: state %s clip %s" % [lead, deer.state, deer.clip_name])
	deer.erase("cam_side")  # (it has turned: the camera picks its side again, and holds it)
	await _follow(deer, dist * 1.3, 0.2)
	await _sheet(deer, dist * 1.3, base + "_flee.jpg", 12, 0.055)
	print("fauna_test: motion: flee state %s clip %s pace %.2f, %d frames per real second" % [deer.state, deer.clip_name, deer.pace, Engine.get_frames_per_second()])


## Wave 2 (decision 7): birds in motion. Per species (or --bird=N): 12 consecutive rendered frames from a chase camera beside the
## flock's first bird (--bird-dist, metres), then 12 from the player's village camera (--god-alt, 42 m) cropped round that bird (a quarter of the
## picture each way), and the full god-camera frame. Run with --max-fps 60 before --.
func _bird_motion(spot: Vector3, base: String) -> void:
	main.sky.set_local_hour(spot, float(Shot.arg("hour", "10")))
	fauna.dev_species_by_flock = true
	fauna.dev_show_all = true
	main.camera.look_from(spot, 42.0, deg_to_rad(float(Shot.arg("heading", "30"))), -22.0)
	main.camera.snap()
	for i in fauna._flocks.size():
		fauna._respawn(fauna._flocks[i], i)
	await _frames(240)
	var dist := float(Shot.arg("bird-dist", "6"))
	for fl: Dictionary in fauna._flocks:
		if fl.birds.is_empty() or (Shot.args.has("bird") and int(fl.species) != int(Shot.arg("bird"))):
			continue
		var b: Dictionary = fl.birds[0]
		var cell := Vector2i(480, 320)
		var sheet := Image.create(cell.x * 4, cell.y * 3, false, Image.FORMAT_RGB8)
		for n in 12:
			var xf: Transform3D = b.xform
			var up := xf.origin.normalized()
			if cam == null:
				cam = Camera3D.new()
				cam.fov = 40.0
				cam.near = 0.1
				cam.far = 12000.0
				main.add_child(cam)
			var fwd := -xf.basis.z.normalized()
			cam.global_position = xf.origin - fwd * dist * 0.6 + up * dist * 0.45 + xf.basis.x.normalized() * dist * 0.65
			cam.look_at(xf.origin, up)
			cam.current = true
			await RenderingServer.frame_post_draw
			var im: Image = Shot._vp.get_texture().get_image()
			im.convert(Image.FORMAT_RGB8)
			var sz := im.get_size()
			var crop := im.get_region(Rect2i(sz.x / 4, sz.y / 4, sz.x / 2, sz.y / 2))
			crop.resize(cell.x, cell.y, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(crop, Rect2i(Vector2i.ZERO, cell), Vector2i(n % 4 * cell.x, n / 4 * cell.y))
		var path := "%s_bird%d_chase.jpg" % [base, int(fl.species)]
		var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
		DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
		sheet.save_jpg(abs_path, 0.88)
		print("fauna_test: saved ", abs_path, " (species %d, %d birds, %.1f beats/s, %d fps)" % [int(fl.species), fl.birds.size(), float(b.flap), Engine.get_frames_per_second()])
		# one still at full size, for the single-frame look
		await RenderingServer.frame_post_draw
		var still: Image = Shot._vp.get_texture().get_image()
		still.save_jpg(ProjectSettings.globalize_path("res://").path_join("..").path_join("%s_bird%d_still.jpg" % [base, int(fl.species)]).simplify_path(), 0.9)
		# the god camera: the player's village camera (42 m, 22 degrees) over the flock, 12 consecutive frames round the bird's place on screen
		if cam:
			cam.queue_free()
			cam = null
		main.camera.current = true
		main.camera.look_from((fl.center as Vector3).normalized(), float(Shot.arg("god-alt", "42")), deg_to_rad(float(Shot.arg("heading", "30"))), -22.0)
		main.camera.snap()
		await _frames(3)
		var god := Image.create(cell.x * 4, cell.y * 3, false, Image.FORMAT_RGB8)
		for n in 12:
			await RenderingServer.frame_post_draw
			var im2: Image = Shot._vp.get_texture().get_image()
			im2.convert(Image.FORMAT_RGB8)
			var sz2 := im2.get_size()
			var at := (b.xform as Transform3D).origin
			var c2 := Vector2(sz2) * 0.5
			if not main.camera.is_position_behind(at):
				c2 = main.camera.unproject_position(at) * Vector2(sz2) / Vector2(Shot._vp.size)
			var w2 := sz2.x / 4
			var h2 := sz2.y / 4
			var r2 := Rect2i(clampi(int(c2.x) - w2 / 2, 0, sz2.x - w2), clampi(int(c2.y) - h2 / 2, 0, sz2.y - h2), w2, h2)
			var crop2 := im2.get_region(r2)
			crop2.resize(cell.x, cell.y, Image.INTERPOLATE_BILINEAR)
			god.blit_rect(crop2, Rect2i(Vector2i.ZERO, cell), Vector2i(n % 4 * cell.x, n / 4 * cell.y))
		god.save_jpg(ProjectSettings.globalize_path("res://").path_join("..").path_join("%s_bird%d_god.jpg" % [base, int(fl.species)]).simplify_path(), 0.88)
		await RenderingServer.frame_post_draw
		Shot._vp.get_texture().get_image().save_jpg(ProjectSettings.globalize_path("res://").path_join("..").path_join("%s_bird%d_godfull.jpg" % [base, int(fl.species)]).simplify_path(), 0.9)


## Wave 2b (decision 7): butterflies in motion. The harness flies them on its own clock (the shader's dev_clock) so it
## knows where one is (bfly_path mirrors butterfly.gdshader), and per species writes 12 consecutive frames from a camera
## standing --bfly-dist metres off (chase), and 12 from a low game camera (--bfly-alt m) at native pixels round it (game).
## --bfly-atlas=FILE flies another atlas (the wave 1 one, for before and after).
func _bfly_motion(spot: Vector3, base: String) -> void:
	main.sky.set_local_hour(spot, float(Shot.arg("hour", "10.5")))
	fauna.dev_show_all = true
	var s: Dictionary = fauna._small.get("butterfly", {})
	var mm: MultiMesh = s.mm
	var mat: ShaderMaterial = (s.node as MultiMeshInstance3D).material_override
	if Shot.args.has("bfly-atlas"):
		var im0 := Image.load_from_file(String(Shot.arg("bfly-atlas")))
		im0.generate_mipmaps()
		mat.set_shader_parameter("atlas", ImageTexture.create_from_image(im0))
	var heading := deg_to_rad(float(Shot.arg("heading", "30")))
	main.camera.look_from(spot, 8.0, heading, 0.0)
	main.camera.snap()
	await _frames(int(Shot.arg("bfly-warm", "200")))
	var clock := 0.0
	var dist := float(Shot.arg("bfly-dist", "1.3"))
	for cell_kind in 4:
		# the instance of this species nearest the meadow
		var pick := -1
		var best := INF
		for i in mm.instance_count:
			var xf := mm.get_instance_transform(i)
			if xf.basis.get_scale().x < 0.01 or int(mm.get_instance_custom_data(i).g + 0.5) != cell_kind:
				continue
			var dd := xf.origin.normalized().angle_to(spot)
			if dd < best:
				best = dd
				pick = i
		if pick < 0:
			continue
		var xf0 := mm.get_instance_transform(pick)
		var cd := mm.get_instance_custom_data(pick)
		var up := xf0.origin.normalized()
		var cell := Vector2i(480, 320)
		# chase: a still camera beside where it starts, turning to keep it in the middle
		if cam:
			cam.queue_free()
		cam = Camera3D.new()
		cam.fov = 40.0
		cam.near = 0.03
		cam.far = 12000.0
		main.add_child(cam)
		var p0 := _bfly_world(xf0, cd, clock)
		var side := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
		cam.global_position = p0 + side * dist + up * dist * 0.3
		cam.current = true
		var sheet := Image.create(cell.x * 4, cell.y * 3, false, Image.FORMAT_RGB8)
		var still: Image = null
		for n in 13:
			mat.set_shader_parameter("dev_clock", clock)
			cam.look_at(_bfly_world(xf0, cd, clock), up)
			await RenderingServer.frame_post_draw
			clock += get_process_delta_time()
			var im: Image = Shot._vp.get_texture().get_image()
			im.convert(Image.FORMAT_RGB8)
			if n == 0:
				continue  # (the first frame was drawn before the camera turned)
			if n == 1:
				still = im.duplicate()
			var sz := im.get_size()
			var crop := im.get_region(Rect2i(sz.x * 3 / 10, sz.y * 3 / 10, sz.x * 2 / 5, sz.y * 2 / 5))
			crop.resize(cell.x, cell.y, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(crop, Rect2i(Vector2i.ZERO, cell), Vector2i((n - 1) % 4 * cell.x, (n - 1) / 4 * cell.y))
		_save_jpg(sheet, "%s_bfly%d_chase.jpg" % [base, cell_kind])
		_save_jpg(still, "%s_bfly%d_still.jpg" % [base, cell_kind])
		# game: the player's camera low over the meadow, native pixels round the butterfly
		cam.queue_free()
		cam = null
		main.camera.current = true
		main.camera.look_from(up, float(Shot.arg("bfly-alt", "8")), heading, 0.0)
		main.camera.snap()
		for k in 3:
			mat.set_shader_parameter("dev_clock", clock)
			await RenderingServer.frame_post_draw
			clock += get_process_delta_time()
		var god := Image.create(cell.x * 4, cell.y * 3, false, Image.FORMAT_RGB8)
		for n in 12:
			mat.set_shader_parameter("dev_clock", clock)
			await RenderingServer.frame_post_draw
			var at := _bfly_world(xf0, cd, clock)
			clock += get_process_delta_time()
			var im2: Image = Shot._vp.get_texture().get_image()
			im2.convert(Image.FORMAT_RGB8)
			var sz2 := im2.get_size()
			var c2 := Vector2(sz2) * 0.5
			if not main.camera.is_position_behind(at):
				c2 = main.camera.unproject_position(at) * Vector2(sz2) / Vector2(Shot._vp.size)
			var r2 := Rect2i(clampi(int(c2.x) - cell.x / 2, 0, sz2.x - cell.x), clampi(int(c2.y) - cell.y / 2, 0, sz2.y - cell.y), cell.x, cell.y)
			god.blit_rect(im2.get_region(r2), Rect2i(Vector2i.ZERO, cell), Vector2i(n % 4 * cell.x, n / 4 * cell.y))
		_save_jpg(god, "%s_bfly%d_game.jpg" % [base, cell_kind])
		print("fauna_test: butterfly %d (instance %d, %.0f m from the meadow, %d fps)" % [cell_kind, pick, best * data.radius, Engine.get_frames_per_second()])


## Where butterfly.gdshader flies instance xf at the clock (keep the two in step).
func _bfly_world(xf: Transform3D, cd: Color, clock: float) -> Vector3:
	var t := clock * cd.b + cd.r * 100.0
	return xf * bfly_path(t, cd.a)


static func bfly_path(t: float, roam: float) -> Vector3:
	return Vector3(sin(t * 0.71) + 0.5 * sin(t * 1.93 + 1.3), 0.0, cos(t * 0.57 + 0.4) + 0.5 * cos(t * 1.61)) * roam \
		+ Vector3(0.0, 0.32 * sin(t * 1.37 + 2.1) + 0.11 * sin(t * 5.1), 0.0)


func _save_jpg(im: Image, path: String) -> void:
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	im.save_jpg(abs_path, 0.88)
	print("fauna_test: saved ", abs_path)


func _place_follow(deer: Dictionary, dist: float) -> void:
	var at: Vector3 = (deer.dir as Vector3)
	if cam:
		cam.queue_free()
		cam = null
	var up := at.normalized()
	var h: Vector3 = deer.heading
	h = (h - up * up.dot(h)).normalized()
	var pitch := deg_to_rad(float(Shot.arg("deer-pitch", "36")))
	var target := at * (data.radius + data.height_at(at) + 0.7)
	# the side the camera stands: the one with the land out of the way, kept for a sheet
	if not deer.has("cam_side"):
		var best_h := INF
		for angle: float in [90.0, -90.0, 180.0, 0.0]:
			var s2 := h.rotated(up, deg_to_rad(angle))
			var top := -INF
			for u: float in [0.25, 0.5, 0.75, 1.0]:
				var p := target + (s2 * cos(pitch) + up * sin(pitch)) * dist * u
				top = maxf(top, data.height_at(p.normalized()) + data.radius - p.length())
			if top < best_h:
				best_h = top
				deer.cam_side = s2
	var side: Vector3 = deer.cam_side
	if Shot.args.has("motion-side"):
		# wave 2b: always side-on to where it runs now (the held side caught a fleeing stag from behind), on the side the held one was nearer
		var s90 := h.cross(up).normalized()
		side = s90 if s90.dot(side) >= 0.0 else -s90
		deer.cam_side = side
	side = (side - up * up.dot(side)).normalized()
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.near = 0.1
	cam.far = 12000.0
	main.add_child(cam)
	var cp := target + side * dist * cos(pitch) + up * dist * sin(pitch)
	var rise := data.radius + data.height_at(cp.normalized()) + 1.6 - cp.length()
	if rise > 0.0:
		cp += cp.normalized() * rise
	cam.global_position = cp
	cam.look_at(target, up)
	cam.current = true


func _follow(deer: Dictionary, dist: float, seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		_place_follow(deer, dist)
		await get_tree().process_frame
		t += get_process_delta_time()


func _sheet(deer: Dictionary, dist: float, path: String, count: int, interval: float) -> void:
	var cell := Vector2i(640, 360)
	if Shot.args.has("motion-consecutive"):
		interval = 0.0  # every rendered frame, back to back (decision 7)
	var sheet: Image = null
	var last := -INF
	var clock := 0.0
	var n := 0
	while n < count:
		_place_follow(deer, dist)
		await RenderingServer.frame_post_draw
		clock += get_process_delta_time()
		if clock - last < interval:
			continue
		last = clock
		var im: Image = Shot._vp.get_texture().get_image()
		im.convert(Image.FORMAT_RGB8)
		if sheet == null:
			sheet = Image.create(cell.x * 4, cell.y * 3, false, Image.FORMAT_RGB8)
		var sz := im.get_size()
		var w := sz.x / 3
		var h := sz.y / 3
		var crop := im.get_region(Rect2i(sz.x / 3, sz.y / 3, w, h))
		crop.resize(cell.x, cell.y, Image.INTERPOLATE_BILINEAR)
		sheet.blit_rect(crop, Rect2i(Vector2i.ZERO, cell), Vector2i(n % 4 * cell.x, n / 4 * cell.y))
		n += 1
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	sheet.save_jpg(abs_path, 0.88)
	print("fauna_test: saved ", abs_path)


## premium fauna: the real way in: from the title screen, Begin (the plain descent, --no-intro), then the player's own first picture: which deer it holds, and a shot.
func _arrival_report() -> void:
	print("fauna_test: arrival: title mode %s" % str(main.get("title_mode")))
	main.begin_descent()
	var t := 0.0
	var shots := 0
	while t < 40.0:
		await get_tree().process_frame
		var was := t
		t += get_process_delta_time()
		if int(was / 5.0) != int(t / 5.0):
			var c := get_viewport().get_camera_3d()
			var sz := get_viewport().get_visible_rect().size
			var inside := 0
			for deer: Dictionary in fauna._deer:
				if deer.alive and c.is_position_in_frustum((deer.xform as Transform3D).origin):
					var uv := c.unproject_position((deer.xform as Transform3D).origin) / sz
					if uv.x > 0.05 and uv.x < 0.95 and uv.y > 0.05 and uv.y < 0.9:
						inside += 1
			print("fauna_test: arrival t=%.0f s: altitude %.0f, camera %.0f m from the village, %d deer in the picture, herds %s" % [t, main.camera.altitude, (main.camera.focus as Vector3).angle_to((main.get("village").get("center") as Vector3).normalized()) * data.radius, inside, str(fauna._herds.map(func(h: Dictionary) -> bool: return h.active))])
			if t > 12.0 and shots < 2:
				shots += 1
				await RenderingServer.frame_post_draw
				var img: Image = Shot._vp.get_texture().get_image()
				var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(String(Shot.arg("shot")).get_basename() + "_%d.jpg" % shots).simplify_path()
				DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
				img.save_jpg(abs_path, 0.9)
				print("fauna_test: saved ", abs_path)


## premium fauna: how many deer each of the player's pictures holds, over a minute of their little lives (--deer-pictures, no dev clip; the real herds where the game put them). In the picture: in the frustum, off the rim and the spell bar.
func _picture_report() -> void:
	fauna.dev_clip = &""
	var village: Node3D = main.get("village")
	var vc: Vector3 = (village.get("center") as Vector3).normalized()
	var views := [["village", vc, 42.0, -22.0], ["village-far", vc, 95.0, -14.0], ["plaza", vc, 16.0, -42.0], ["hero", (main.get("heroine") as Node3D).global_position.normalized(), 45.0, -20.0], ["low", main.oasis_dir, 55.0, 6.0], ["site", main.site_dir, 30.0, -14.0]]
	main.camera.look_from(vc, 42.0, deg_to_rad(25.0), -22.0)
	main.camera.snap()
	await _frames(120)
	if Shot.args.has("deer-map2"):
		# what the village picture's ground is, as a coarse map: . off the picture, O grazes, x built on or the village's heart, s too steep, d dead, ~ low
		var c0 := get_viewport().get_camera_3d()
		var size0 := get_viewport().get_visible_rect().size
		var grid := []
		for gy in 24:
			var row := []
			row.resize(48)
			row.fill(".")
			grid.append(row)
		var tt := vc.cross(Vector3.UP).normalized()
		var bb := vc.cross(tt)
		for ix in range(-130, 131, 2):
			for iy in range(-130, 131, 2):
				var d := (vc + (tt * ix + bb * iy) / data.radius).normalized()
				var wp := d * (data.radius + data.height_at(d))
				if not c0.is_position_in_frustum(wp):
					continue
				var uv := c0.unproject_position(wp) / size0
				var gx := int(uv.x * 48.0)
				var gy := int(uv.y * 24.0)
				if gx < 0 or gx >= 48 or gy < 0 or gy >= 24:
					continue
				var ch := "O"
				if data.height_at(d) < 1.0:
					ch = "~"
				elif data.surface_at(d).g < 0.5:
					ch = "d"
				elif fauna._in_village(d):
					ch = "x"
				elif not fauna._can_graze(d):
					ch = "s"
				grid[gy][gx] = ch
		for row: Array in grid:
			print("fauna_test: map |", "".join(row), "|")
	for hi in fauna._herds.size():
		print("fauna_test: herd %d active %s home %s" % [hi, str(fauna._herds[hi].active), str(fauna._herds[hi].home)])
	await _frames(300)
	for deer: Dictionary in fauna._deer:
		if deer.alive:
			var sf: Color = data.surface_at(deer.dir)
			print("fauna_test: deer %s herd %d: ash %.2f life %.2f moist %.2f, %.0f m from its home, state %s" % [fauna._deer_looks[int(deer.look)].name, deer.herd, sf.r, sf.g, sf.b, (deer.dir as Vector3).angle_to(fauna._herds[deer.herd].home) * data.radius, deer.state])
	for round_i in 4:
		for v: Array in views:
			var f: Vector3 = v[1]
			if v[0] == "low":
				f = (f + f.cross(Vector3.UP).normalized() * 0.05).normalized()
			main.camera.look_from(f, v[2], deg_to_rad(25.0), v[3])
			main.camera.snap()
			await _frames(3)
			var c := get_viewport().get_camera_3d()
			var sz := get_viewport().get_visible_rect().size
			if round_i == 0:
				for hi in fauna._herds.size():
					if fauna._herds[hi].active:
						var hw: Vector3 = (fauna._herds[hi].home as Vector3) * (data.radius + data.height_at(fauna._herds[hi].home))
						print("fauna_test: %s: home %d at %s of the picture, %.0f m from the camera" % [v[0], hi, str((c.unproject_position(hw) / sz).snapped(Vector2(0.01, 0.01))), c.global_position.distance_to(hw)])
			var inside := 0
			var framed := 0
			var kinds := {}
			for deer: Dictionary in fauna._deer:
				if not deer.alive:
					continue
				var w: Vector3 = (deer.xform as Transform3D).origin
				if c.is_position_in_frustum(w):
					framed += 1
					var uv := c.unproject_position(w) / sz
					if uv.x > 0.08 and uv.x < 0.92 and uv.y > 0.06 and uv.y < 0.86:
						inside += 1
						var nm: StringName = fauna._deer_looks[int(deer.look)].name
						kinds[nm] = int(kinds.get(nm, 0)) + 1
			print("fauna_test: picture t=%02d %s: %d in the frame, %d well inside %s" % [round_i * 20, v[0], framed, inside, str(kinds)])
		var states := []
		for deer: Dictionary in fauna._deer:
			if deer.alive and deer.herd == 0:
				states.append("%s %.0f m" % [deer.state, (deer.dir as Vector3).angle_to(fauna._herds[0].home) * data.radius])
		print("fauna_test: herd 0 at t=%02d: %s" % [round_i * 20, str(states)])
		print("fauna_test: clock: paused %s, time scale %.2f, seen %s, data ready %s, process %s, altitude %.0f, first deer timer %.2f, hero %.0f m from herd 0, hero moving %s" % [str(get_tree().paused), Engine.time_scale, str(fauna._deer_seen), str(data.is_ready()), str(fauna.is_processing()), main.camera.altitude, fauna._deer[0].timer, (main.get("heroine") as Node3D).global_position.normalized().angle_to(fauna._herds[0].home) * data.radius, str(main.get("heroine").call("is_moving"))])
		await _frames(600)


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
