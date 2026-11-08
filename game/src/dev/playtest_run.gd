extends Node
## Dev (`--playtest=SUITE[,SUITE...]`, the first playtest on a real GPU): scripted sessions on the real planet in
## main.tscn, with the world running at real speed. Pictures go to --pt-out (default build/pt/run, relative to
## the repo root) as <prefix>_<name>.jpg. Run with: --view=village --shot=x --no-mission --pt-out=DIR.
##
##   spells   every spell on the real planet: framed, a before shot, then shots while it plays out and after
##   day      the village, from high up and from orbit through a full day and night
##   seasons  the four seasons at the village and from high up
##   grow     --pt-days=N game days at --pt-speed=X with the world, the tribe and life running; a picture and a
##            status line per game day (population, buildings, life)
##   flight   ground to orbit and back, over the poles, frame by frame: hitches, and a contact sheet of stops
##   shimmer  the camera held still: per-pixel frame-to-frame difference (what flickers under the AA), as a
##            number and a heat map, per preset
##   rain     a natural shower: --weather, the shower over the camera, at several distances
##   aim      each spell's aim area on the real planet, in and out of reach (the marker placed by hand)
##   savecheck  with --save: a volcano, then a save; run again with --continue: is it all still there?
##   pops     a slow climb and flights across the cube-face seams, looking for frames that jump (LOD pops, seams)
##   propclimb  the village camera climbing 52-90 m over the plaza (props' far-mesh switch): pop spikes frame by frame,
##            then the same climb in real time (--pc-seconds, default 4) with every frame saved as pc_NNNN.jpg
##   save     saves the world (use --save too); a later run with --continue carries on from it
##
## --pt-only=name,name limits spells to those ids. It quits by itself; --pt-timeout seconds is the watchdog.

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

var main: Node
var _vp: SubViewport
var _out := ""
var _prefix := "pt"
var camera: PlanetCamera
var sky: TimeOfDay
var world: WorldSim
var caster: Caster
var data: PlanetData


func _ready() -> void:
	process_priority = 100000  # after TimeOfDay, which rewrites the contact steps every frame
	Shot.hold()
	get_tree().create_timer(float(Shot.arg("pt-timeout", "3000")), true, false, true).timeout.connect(func() -> void:
		push_error("playtest: timed out")
		OS.kill(OS.get_process_id()))
	_run()


func _run() -> void:
	while main.get("caster") == null or main.get("camera") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	while tribe != null and tribe.get("crowd") == null:
		await get_tree().process_frame
	await _frames(30)
	_vp = Shot.ui_parent() as SubViewport
	RenderingServer.viewport_set_measure_render_time(_vp.get_viewport_rid(), true)
	camera = main.camera
	sky = main.sky
	world = main.world
	caster = main.caster
	data = main.data
	_out = _abs(String(Shot.arg("pt-out", "build/pt/run")))
	DirAccess.make_dir_recursive_absolute(_out)
	for suite in String(Shot.arg("playtest", "day")).split(",", false):
		_prefix = suite
		print("playtest: --- ", suite)
		match suite:
			"spells":
				await _spells()
			"day":
				await _day()
			"seasons":
				await _seasons()
			"grow":
				await _grow()
			"flight":
				await _flight()
			"shimmer":
				await _shimmer()
			"rain":
				await _rain()
			"save":
				await _save()
			"pops":
				await _pops()
			"propclimb":
				await _prop_climb()
			"savecheck":
				await _savecheck()
			"aim":
				await _aim()
			"stonefar":
				await _stone_far()
	print("playtest: done")
	OS.kill(OS.get_process_id())


func _abs(p: String) -> String:
	if p.is_absolute_path():
		return p
	return ProjectSettings.globalize_path("res://").path_join("..").path_join(p).simplify_path()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _seconds(s: float) -> void:
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) / 1000.0 < s / Engine.time_scale:
		await get_tree().process_frame


func _shot(name_: String) -> void:
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	var path := _out.path_join("%s_%s.jpg" % [_prefix, name_])
	img.save_jpg(path, 0.9)
	print("playtest: saved %s (gpu %.1f ms)" % [path.get_file(), RenderingServer.viewport_get_measured_render_time_gpu(_vp.get_viewport_rid())])


func _focus_of(view: String) -> Vector3:
	var village: Node3D = main.get("village")
	if view in ["village", "village-far", "plaza"] and village:
		return (village.get("center") as Vector3).normalized()
	if view == "site" and main.get("site"):
		return main.get("site_dir")
	return main.get("oasis_dir")


func _look(view: String, hour := -1.0, heading := 25.0) -> void:
	var preset: Array = VIEWS.get(view, [42.0, -22.0])
	var focus := _focus_of(view)
	camera.look_from(focus, preset[0], deg_to_rad(heading), preset[1])
	camera.snap()
	if hour >= 0.0:
		sky.set_local_hour(focus, hour)


# --- Spells -----------------------------------------------------------------------------------------

## Each spell: where, the camera's altitude and tilt, and when to take pictures (game seconds after the cast).
const SPELLS := {
	&"rain": {at = &"rain", alt = 45.0, tilt = -14.0, shots = [1.5, 5.0, 12.0, 25.0, 60.0]},
	&"spring": {at = &"spring", alt = 45.0, tilt = -14.0, shots = [1.5, 6.0, 25.0, 60.0, 120.0]},
	&"wetland": {at = &"rain", alt = 40.0, tilt = -14.0, shots = [1.5, 6.0, 20.0, 60.0]},
	&"seed": {at = &"seed", alt = 30.0, tilt = -14.0, shots = [1.5, 6.0, 25.0, 60.0]},
	&"rootbind": {at = &"rain", alt = 35.0, tilt = -14.0, shots = [1.5, 6.0, 20.0]},
	&"rootbind_water": {at = &"shore", alt = 40.0, tilt = -18.0, shots = [1.5, 6.0, 20.0, 40.0]},
	&"uplift": {at = &"uplift", alt = 55.0, tilt = -10.0, shots = [1.5, 6.0, 20.0, 45.0]},
	&"volcano": {at = &"volcano", alt = 60.0, tilt = -10.0, shots = [1.5, 6.0, 20.0, 45.0, 90.0]},
	&"volcano_shore": {at = &"lava_shore", alt = 55.0, tilt = -12.0, shots = [6.0, 25.0, 60.0, 120.0]},
}


func _spells() -> void:
	var only := String(Shot.arg("pt-only", "")).split(",", false)
	sky.paused = true
	var hour := float(Shot.arg("hour", "10"))
	var heading := float(Shot.arg("heading", "25"))
	for key: StringName in SPELLS:
		if not only.is_empty() and not String(key) in only:
			continue
		var s: Dictionary = SPELLS[key]
		var spot := _spot_for(s.at)
		var id := StringName(String(key).split("_")[0])
		var dir := spot.normalized()
		camera.look_from(dir, s.alt, deg_to_rad(heading), s.tilt)
		camera.snap()
		sky.set_local_hour(dir, hour)
		_stand_near(dir)
		await _frames(30)
		await _shot("%s_0_before" % key)
		caster.mana = SpellDefs.MANA_MAX
		var ok := caster.try_cast(id, spot, true)
		print("playtest: cast %s at h=%.1f: %s" % [id, data.height_at(dir), ok])
		var t := 0.0
		var i := 1
		for at: float in s.shots:
			await _seconds(at - t)
			t = at
			await _shot("%s_%d_%ds" % [key, i, int(at)])
			i += 1
		# A clean slate is not possible without a reload; spots are apart, so spells barely meet.
		await _seconds(1.0)
	sky.paused = false


## Puts Liora on dry land near a target, so the cast happens at once (the walk into range is tested elsewhere).
func _stand_near(dir: Vector3) -> void:
	var hero: Node = main.get("heroine")
	if hero == null:
		return
	var t := dir.cross(Vector3.UP).normalized()
	var b := dir.cross(t)
	for r: float in [10.0, 14.0, 18.0, 24.0, 30.0, 38.0]:
		for k in 16:
			var a := k * TAU / 16.0
			var d := (dir + (t * cos(a) + b * sin(a)) * r / data.radius).normalized()
			if data.height_at(d) > 0.8:
				hero.call("place", d, Vector3.ZERO)
				hero.call("set_idle_spot", d)
				return


## Picks a place around the oasis for a kind of spot; each call moves on, so casts don't land on each other.
var _used: Array[Vector3] = []
var _t_prev := 0
var _contact_off := false

func _spot_for(kind: StringName) -> Vector3:
	var oasis: Vector3 = main.oasis_dir
	var t := oasis.cross(Vector3.UP).normalized()
	var b := oasis.cross(t)
	var best := oasis
	var best_score := -INF
	for i in 600:
		var a := i * 0.618 * TAU
		var r := 0.05 + 0.25 * fmod(i * 0.381, 1.0)
		var d := (oasis + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		var life := data.surface_at(d).g
		var score := -INF
		match kind:
			&"rain":
				score = -absf(h - 14.0) - life * 8.0 if h > 5.0 else -INF
			&"spring":
				score = -absf(h - 24.0) - life * 10.0 - absf(r - 0.2) * 40.0 if h > 8.0 else -INF
			&"seed":
				score = -absf(life - 0.25) * 20.0 - absf(r - 0.12) * 20.0 if h > 1.0 else -INF
			&"volcano":
				score = -absf(h - 6.0) - life * 30.0 - absf(r - 0.17) * 30.0 if h > 1.0 else -INF
			&"uplift":
				score = -absf(h + 3.0) - absf(r - 0.12) * 10.0
			&"shore":
				score = -absf(h + 1.5) * 3.0 - absf(r - 0.1) * 10.0 if h < 0.0 else -INF
			&"lava_shore":
				score = -absf(h - 3.0) * 2.0 - life * 20.0 - _sea_distance(d) * 0.25 if h > 1.0 else -INF
		for u in _used:
			if u.angle_to(d) * data.radius < 45.0:
				score -= 1000.0
		if score > best_score:
			best_score = score
			best = d
	_used.append(best)
	return best * (data.radius + maxf(data.height_at(best), 0.0))


func _sea_distance(d: Vector3) -> float:
	var t := d.cross(Vector3.UP).normalized()
	var b := d.cross(t)
	for r in [6.0, 12.0, 20.0, 30.0, 45.0]:
		for k in 8:
			var a := k * TAU / 8.0
			if data.height_at((d + (t * cos(a) + b * sin(a)) * r / data.radius).normalized()) < -0.5:
				return r
	return 60.0


# --- The day -----------------------------------------------------------------------------------------

func _day() -> void:
	sky.paused = true
	for view in String(Shot.arg("pt-views", "village,high,orbit")).split(",", false):
		for hour: float in [4.5, 5.4, 6.0, 6.5, 7.2, 8.4, 10.0, 12.0, 15.0, 17.0, 17.6, 18.0, 18.5, 19.0, 20.0, 22.5, 1.0]:
			_look(view, hour)
			await _frames(20)
			await _shot("%s_%05.2f" % [view, hour])
	sky.paused = false


func _seasons() -> void:
	sky.paused = true
	for season: float in [0.05, 0.3, 0.55, 0.8]:
		sky.season = season
		for view in ["village", "high"]:
			_look(view, 10.0)
			await _frames(30)
			await _shot("%s_season_%.2f" % [view, season])
	sky.paused = false


# --- Time passing ------------------------------------------------------------------------------------

func _grow() -> void:
	var days := int(Shot.arg("pt-days", "6"))
	var speed := float(Shot.arg("pt-speed", "8"))
	var tribe: Node = main.get("tribe")
	_look("village-far", 8.0)
	sky.speed = 1.0
	Engine.time_scale = speed
	var day_s := sky.day_length
	world.fixed_steps_per_frame = 0
	for day in days + 1:
		var hour := sky.local_hour(main.oasis_dir)
		var s: Dictionary = tribe.call("summary") if tribe and tribe.has_method("summary") else {}
		print("playtest: day %d hour %.1f life %.3f people %d %s" % [day, hour, data.life_fraction,
			(tribe.get("_agents") as Array).size() if tribe else 0, str(s)])
		Engine.time_scale = 1.0
		await _shot("day%02d_far" % day)
		_look("high")
		await _frames(10)
		await _shot("day%02d_high" % day)
		_look("village-far")
		await _frames(4)
		Engine.time_scale = speed
		if day < days:
			await _seconds(day_s)
	Engine.time_scale = 1.0


# --- The camera ---------------------------------------------------------------------------------------

func _flight() -> void:
	sky.paused = true
	var start := _focus_of("village")
	sky.set_local_hour(start, 10.0)
	var worst: Array = []
	var frame_ms: Array = []
	_t_prev = Time.get_ticks_usec()
	var track := func(label: String) -> void:
		var now := Time.get_ticks_usec()
		var ms := (now - _t_prev) / 1000.0
		_t_prev = now
		frame_ms.append(ms)
		worst.append([ms, label])
	# Ground to orbit, in one smooth climb, with stops for pictures.
	var heading := deg_to_rad(25.0)
	var n := 600
	var stops := {0: "alt_14", 120: "alt_30", 240: "alt_90", 360: "alt_250", 480: "alt_800", 599: "alt_2000"}
	for i in n:
		var k := float(i) / (n - 1)
		var alt := 14.0 * pow(2000.0 / 14.0, k)
		camera.look_from(start, alt, heading, lerpf(10.0, 0.0, smoothstep(0.0, 0.3, k)))
		camera.snap()
		await get_tree().process_frame
		track.call("climb %d m" % int(alt))
		if stops.has(i):
			await _shot("climb_" + String(stops[i]))
			_t_prev = Time.get_ticks_usec()
	# Over the north pole at three heights (the fix from the last session).
	for alt: float in [2000.0, 300.0, 40.0]:
		var dir := start
		var axis := start.cross(Vector3.UP).normalized()
		var steps := 500
		var delta := start.angle_to(Vector3.UP) + 0.4
		for i in steps:
			dir = start.rotated(axis, delta * float(i) / steps).normalized()
			camera.look_from(dir, alt, heading, 0.0)
			await get_tree().process_frame
			track.call("pole %d m" % int(alt))
			if i % 125 == 124:
				await _shot("pole_%d_%d" % [int(alt), i])
				_t_prev = Time.get_ticks_usec()
		camera.look_from(start, alt, heading, 0.0)
		camera.snap()
		await _frames(10)
		_t_prev = Time.get_ticks_usec()
	worst.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	frame_ms.sort()
	print("playtest: flight frames %d, p50 %.1f ms, p95 %.1f, p99 %.1f, max %.1f" % [frame_ms.size(), frame_ms[frame_ms.size() / 2],
		frame_ms[int(frame_ms.size() * 0.95)], frame_ms[int(frame_ms.size() * 0.99)], frame_ms[-1]])
	for w in worst.slice(0, 12):
		print("playtest:   slow frame %.1f ms during %s" % [w[0], w[1]])
	sky.paused = false


## The camera holds still: how much does each pixel change from frame to frame? Temporal AA and FSR 2 should
## settle; foliage that flutters or aliases keeps changing. Prints the mean and the share of pixels that
## flicker, and saves a heat map (white = flickering).
func _shimmer() -> void:
	sky.paused = true
	# --pt-freeze: shader TIME stands still (no wind), so what still changes is the anti-aliasing and the noise.
	if Shot.args.has("pt-freeze"):
		Engine.time_scale = 0.0001
	for spec in _shimmer_cells():
		var view: String = spec[0]
		_shimmer_variant(spec[1])
		_look(view, 10.0)
		await _frames(90)
		var prev: Image = null
		var acc := PackedFloat32Array()
		var w := 1280
		var h := 720
		acc.resize(w * h)
		var n := 16
		for f in n:
			await RenderingServer.frame_post_draw
			var img := _vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			img.resize(w, h, Image.INTERPOLATE_NEAREST)
			if prev:
				var a := img.get_data()
				var b := prev.get_data()
				for i in w * h:
					var j := i * 3
					acc[i] += absf(a[j] - b[j]) + absf(a[j + 1] - b[j + 1]) + absf(a[j + 2] - b[j + 2])
			prev = img
		var total := 0.0
		var flick := 0
		var heat := Image.create(w, h, false, Image.FORMAT_L8)
		for y in h:
			for x in w:
				var v := acc[y * w + x] / (3.0 * (n - 1))
				total += v
				if v > 6.0:
					flick += 1
				heat.set_pixel(x, y, Color(minf(v / 24.0, 1.0), 0, 0))
		var heat_rgb := Image.create(w, h, false, Image.FORMAT_RGB8)
		for y in h:
			for x in w:
				var l := heat.get_pixel(x, y).r
				heat_rgb.set_pixel(x, y, Color(l, l, l))
		heat_rgb.save_jpg(_out.path_join("%s_q%d_%s_%s_heat.jpg" % [_prefix, GameSettings.quality, view, String(spec[1]).replace(":", "_")]), 0.85)
		print("playtest: shimmer q%d %-12s %-10s mean %.2f /255, flickering %.2f%% of pixels" % [GameSettings.quality, view, spec[1], total / (w * h),
			100.0 * flick / (w * h)])
		await _shot("q%d_%s_%s" % [GameSettings.quality, view, String(spec[1]).replace(":", "_")])
	sky.paused = false


# --- Weather ------------------------------------------------------------------------------------------

func _rain() -> void:
	sky.paused = true
	var spot := _focus_of("village")
	sky.set_local_hour(spot, 11.0)
	var atmo: AtmosphereEffect = main.atmosphere
	atmo.natural_storms = [{dir = spot, radius = 0.22, intensity = 0.8, flash = 0.0}]
	for view in ["ground", "low", "village", "village-far", "high"]:
		_look(view)
		await _seconds(4.0)
		await _shot("storm_" + view)
	atmo.natural_storms = []
	sky.paused = false


# --- Saving -------------------------------------------------------------------------------------------

func _save() -> void:
	_look("village-far", 10.0)
	await _seconds(2.0)
	await _shot("before_save")
	var ok := SaveGame.autosave()
	print("playtest: autosave started: ", ok)
	if ok:
		await SaveGame.saved
	print("playtest: saved; info ", SaveGame.save_info())


func _shimmer_cells() -> Array:
	var cells: Array = []
	for view in String(Shot.arg("pt-views", "village,village-far,ground,low")).split(",", false):
		for v in String(Shot.arg("pt-variants", "base")).split(",", false):
			cells.append([view, v])
	return cells


## One thing off (or swapped) at a time, to find what flickers. Everything else back to the preset.
func _shimmer_variant(v: String) -> void:
	var env: Environment = main.environment
	var p := GameSettings.preset()
	GameSettings.apply()
	env.ssao_enabled = p.ssao >= 0 and v != "noao" and v != "nossao"
	env.ssil_enabled = p.ssil >= 0 and v != "nossil"
	_contact_off = v == "nocontact"
	var atmo: AtmosphereEffect = main.atmosphere
	atmo.enabled = v != "noatmo"
	atmo.clouds_enabled = v != "noclouds"
	if v == "taa":
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		_vp.use_taa = true
	elif v == "fsr2":
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		_vp.use_taa = false
	elif v == "fsr2soft":
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		_vp.use_taa = false
		_vp.fsr_sharpness = 2.0
	elif v.begins_with("fsr2:"):
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		_vp.use_taa = false
		_vp.fsr_sharpness = float(v.substr(5))
	elif v.begins_with("taa:"):
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		_vp.use_taa = true
		_vp.texture_mipmap_bias = float(v.substr(4))
	elif v == "noaa":
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		_vp.use_taa = false


func _process(_d: float) -> void:
	if _contact_off and main:
		(main.atmosphere as AtmosphereEffect).contact_steps = 0


# --- Stone far meshes: the hand-over in motion (stone send-back) -------------------------------------

## A smooth climb away from the Nth instance of --pt-kind (default rock_outcrop) nearest the village, every
## frame rendered; frames whose camera is --pt-near..--pt-far metres from the rock are saved (stonefar_NNN.jpg,
## with the distance in the log), so the near-to-far switch can be looked at as consecutive frames.
func _stone_far() -> void:
	sky.paused = true
	GameUI.set_hud_visible(false)
	var kind := String(Shot.arg("pt-kind", "rock_outcrop"))
	var nth := int(Shot.arg("pt-nth", "0"))
	var from := _focus_of("village")
	var pts: Array = []
	var sc: Node = main.get("_scatter")
	var tiles: Dictionary = sc.get("_tiles")
	for key in tiles:
		for slot in tiles[key].slots:
			if slot == null or slot.kind.id != kind:
				continue
			for ch in slot.chunks:
				if ch == null or ch.mmi == null:
					continue
				var mm: MultiMesh = ch.mmi.multimesh
				for i in mm.instance_count:
					pts.append((ch.mmi.global_transform * mm.get_instance_transform(i)).origin)
	if pts.is_empty():
		push_error("stonefar: no %s" % kind)
		return
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.normalized().dot(from) > b.normalized().dot(from))
	var rock: Vector3 = pts[mini(nth, pts.size() - 1)]
	var focus := rock.normalized()
	sky.set_local_hour(focus, float(Shot.arg("hour", "11")))
	var heading := deg_to_rad(float(Shot.arg("heading", "25")))
	var near_m := float(Shot.arg("pt-near", "85"))
	var far_m := float(Shot.arg("pt-far", "150"))
	var frames := int(Shot.arg("pt-frames", "360"))
	camera.look_from(focus, 20.0, heading, 0.0)
	camera.snap()
	await _frames(60)
	var saved := 0
	for f in frames:
		var k := float(f) / (frames - 1)
		camera.look_from(focus, lerpf(20.0, 140.0, k), heading, 0.0)
		camera.snap()
		await RenderingServer.frame_post_draw
		var d := camera.global_position.distance_to(rock)
		if d >= near_m and d <= far_m:
			var img := _vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			img.save_jpg(_out.path_join("stonefar_%03d.jpg" % f), 0.9)
			print("stonefar: frame %d at %.1f m" % [f, d])
			saved += 1
	print("stonefar: %d frames saved, rock at %s" % [saved, str(rock)])
	sky.paused = false


# --- Pops: frames that jump ---------------------------------------------------------------------------

## Moves slowly and compares each frame with the last: a pop shows as a spike against the frames around it.
func _pops() -> void:
	sky.paused = true
	GameUI.set_hud_visible(false)  # (its pulsing orb and portrait would count as pops)
	await _frames(60)
	var start := _focus_of("village")
	sky.set_local_hour(start, 10.0)
	var heading := deg_to_rad(25.0)
	await _pop_path("climb", 900, func(k: float) -> void:
		camera.look_from(start, 14.0 * pow(1500.0 / 14.0, k), heading, 0.0)
		camera.snap())
	for alt: float in [30.0, 90.0]:
		var axis := start.cross(Vector3.UP).normalized()
		await _pop_path("arc%d" % int(alt), 1000, func(k: float) -> void:
			camera.look_from(start.rotated(axis, PI * 0.5 * k).normalized(), alt, heading, 0.0)
			camera.snap())
	sky.paused = false


func _pop_path(label: String, frames: int, move: Callable) -> void:
	var w := 320
	var h := 180
	var prev := PackedByteArray()
	var prev_full: Image = null
	const CELLS_X := 16
	const CELLS_Y := 9
	var hist: Array = []  # per frame, the 16 x 9 cells' differences
	var saved := 0
	var spikes := 0
	move.call(0.0)
	await _frames(30)
	for f in frames:
		move.call(float(f) / (frames - 1))
		await RenderingServer.frame_post_draw
		var img := _vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		var small := img.duplicate() as Image
		small.resize(w, h, Image.INTERPOLATE_BILINEAR)
		var a := small.get_data()
		if not prev.is_empty():
			var cells := PackedFloat32Array()
			cells.resize(CELLS_X * CELLS_Y)
			for y in h:
				var row := y * w * 3
				var cy := y * CELLS_Y / h
				for x in w:
					var i := row + x * 3
					cells[cy * CELLS_X + x * CELLS_X / w] += absi(a[i + 1] - prev[i + 1])
			var area := float(w * h) / (CELLS_X * CELLS_Y)
			var worst := -1
			var worst_d := 0.0
			var worst_base := 0.0
			if hist.size() >= 8:
				for c in cells.size():
					var d := cells[c] / area
					var recent: Array[float] = []
					for k in range(hist.size() - 1, maxi(hist.size() - 13, -1), -1):
						recent.append((hist[k] as PackedFloat32Array)[c] / area)
					recent.sort()
					var base: float = recent[recent.size() / 2]
					if d > base * 2.6 + 2.5 and d - base > worst_d - worst_base:
						worst = c
						worst_d = d
						worst_base = base
			if worst >= 0:
				spikes += 1
				print("playtest: pop %s frame %d cell %d,%d: diff %.1f against %.1f" % [label, f, worst % CELLS_X, worst / CELLS_X, worst_d, worst_base])
				var want := String(Shot.arg("pop-frames", ""))
				if (want == "" or str(f) in want.split(",")) and saved < 8 and prev_full:
					prev_full.save_jpg(_out.path_join("pop_%s_%04d_a.jpg" % [label, f]), 0.85)
					img.save_jpg(_out.path_join("pop_%s_%04d_b.jpg" % [label, f]), 0.85)
					saved += 1
			hist.append(cells)
			if hist.size() > 16:
				hist.pop_front()
		prev = a
		prev_full = img
	print("playtest: pops %s: %d spikes in %d frames" % [label, spikes, frames])


# --- The props' far-mesh switch (props send-back, decision 7) ----------------------------------------------

## The village camera's tilt and heading, climbing from 52 to 90 m over the plaza: first frame-stepped with the
## pop detector, then in real time with every frame saved (contact sheets are made from those).
func _prop_climb() -> void:
	sky.paused = true
	GameUI.set_hud_visible(false)
	await _frames(60)
	var start := _focus_of("village")
	sky.set_local_hour(start, float(Shot.arg("pc-hour", "10")))
	var heading := deg_to_rad(25.0)
	var a0 := float(Shot.arg("pc-from", "52"))
	var a1 := float(Shot.arg("pc-to", "90"))
	await _pop_path("propclimb", int(Shot.arg("pc-frames", "300")), func(k: float) -> void:
		camera.look_from(start, lerpf(a0, a1, k), heading, -22.0)
		camera.snap())
	var secs := float(Shot.arg("pc-seconds", "4"))
	camera.look_from(start, a0, heading, -22.0)
	camera.snap()
	await _frames(30)
	var t0 := Time.get_ticks_msec()
	var n := 0
	while true:
		var k := (Time.get_ticks_msec() - t0) / 1000.0 / secs
		if k > 1.0:
			break
		camera.look_from(start, lerpf(a0, a1, k), heading, -22.0)
		camera.snap()
		await RenderingServer.frame_post_draw
		var img := _vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		# (the middle 40% at full resolution: the plaza's props are a few pixels each from up here)
		var cw := int(img.get_width() * 0.4)
		var ch := int(img.get_height() * 0.4)
		img = img.get_region(Rect2i((img.get_width() - cw) / 2, int(img.get_height() * 0.47) - ch / 2, cw, ch))
		img.save_jpg(_out.path_join("pc_%04d.jpg" % n), 0.85)
		print("playtest: pc frame %d alt %.1f" % [n, lerpf(a0, a1, k)])
		n += 1
	print("playtest: propclimb real time: %d frames in %.1f s" % [n, secs])
	sky.paused = false

# --- The aim ---------------------------------------------------------------------------------------

func _aim() -> void:
	sky.paused = true
	var hero: Node3D = main.get("heroine")
	var start: Vector3 = hero.global_position.normalized()
	var t := start.cross(Vector3.UP).normalized()
	var r := data.radius
	camera.look_from(start, 55.0, deg_to_rad(25.0), -22.0)
	camera.snap()
	sky.set_local_hour(start, 10.0)
	await _frames(30)
	var marker: TargetMarker = caster.get("_marker")
	for id: StringName in [&"rain", &"seed", &"volcano", &"rootbind"]:
		for far: bool in [false, true]:
			var d := (start + t * (70.0 if far else 16.0) / r).normalized()
			var target := d * (r + maxf(data.height_at(d), 0.0))
			caster.select(id)
			for i in 30:
				marker.visible = true
				marker.set_spell(id) if i == 0 else null
				marker.place(target, d)
				marker.set_valid(true)
				if far:
					marker.set_walk(hero.global_position, (start + t * 30.0 / r).normalized() * r)
				else:
					marker.clear_walk()
				await get_tree().process_frame
			await _shot("%s_%s" % [id, "far" if far else "near"])
	caster.select(&"")
	sky.paused = false


# --- Save and Continue -----------------------------------------------------------------------------------

func _savecheck() -> void:
	var note := _out.get_base_dir().path_join("savecheck.cfg")
	var cfg := ConfigFile.new()
	if Shot.args.has("continue"):
		cfg.load(note)
		var d: Vector3 = cfg.get_value("s", "dir")
		await _look_at_spot(d)
		await _seconds(3.0)
		_report_spot("continued", d)
		print("playtest: saved  h %.2f basalt %.2f life %.3f mana %.1f people %d hour %.2f" % [cfg.get_value("s", "h"), cfg.get_value("s", "basalt"),
			cfg.get_value("s", "life"), cfg.get_value("s", "mana"), cfg.get_value("s", "people"), cfg.get_value("s", "hour")])
		await _shot("continued")
		return
	var spot := _spot_for(&"volcano")
	var dir := spot.normalized()
	_stand_near(dir)
	await _look_at_spot(dir)
	caster.mana = SpellDefs.MANA_MAX
	caster.try_cast(&"volcano", spot, true)
	await _seconds(25.0)
	_report_spot("before save", dir)
	await _shot("before_save")
	var tribe: Node = main.get("tribe")
	cfg.set_value("s", "dir", dir)
	cfg.set_value("s", "h", data.height_at(dir))
	cfg.set_value("s", "basalt", data.surface2_at(dir).r)
	cfg.set_value("s", "life", data.life_fraction)
	cfg.set_value("s", "mana", caster.mana)
	cfg.set_value("s", "people", (tribe.get("_agents") as Array).size() if tribe else 0)
	cfg.set_value("s", "hour", sky.local_hour(main.oasis_dir))
	cfg.save(note)
	if SaveGame.autosave():
		await SaveGame.saved
	print("playtest: saved")


func _look_at_spot(dir: Vector3) -> void:
	camera.look_from(dir, 60.0, deg_to_rad(25.0), -10.0)
	camera.snap()
	await _frames(20)


func _report_spot(label: String, dir: Vector3) -> void:
	var tribe: Node = main.get("tribe")
	print("playtest: %s  h %.2f basalt %.2f life %.3f mana %.1f people %d hour %.2f" % [label, data.height_at(dir), data.surface2_at(dir).r,
		data.life_fraction, caster.mana, (tribe.get("_agents") as Array).size() if tribe else 0, sky.local_hour(main.oasis_dir)])
