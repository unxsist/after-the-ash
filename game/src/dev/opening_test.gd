extends Node
## M8 opening: headless checks, no GPU (src/intro/opening.gd).
##   godot --headless res://scenes/dev/opening_test.tscn
## 1. The timeline: the shots run back to back from 0 to LENGTH (75-90 s); every line exists in the script with its
##    echo voice and ends before the next one starts; sounds and panels exist; the leaf, the ash, the bud and the eyes
##    come in order inside the close-up; the First Rain's arrival leaves out what the opening said.
## 2. The camera on a stand-in world (a real PlanetCamera, a hand-painted planet): it never jumps unless black or a
##    painted panel hides the view, and it ends exactly in the game view the camera itself places.
## 3. Watching and skipping (a held Esc early on, skip() late) end in the same state: the camera's view, its lock and
##    field of view, the hour and the day running, Liora placed, awake and standing, the effects gone, the HUD up,
##    the tribe's prayer ending PRAYER_AFTER seconds later; only `said` differs (what the echo had said by then).
## Prints PASS/FAIL per check and quits with the number of failures.

const R := 400.0

var _fails := 0
var _checks := 0


func _ready() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("  %s %s" % ["PASS" if ok else "FAIL", what])


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	get_tree().create_timer(240.0, true, false, true).timeout.connect(func() -> void:
		print("opening_test: FAIL (watchdog: stuck after 240 s)")
		get_tree().quit(99))
	_timeline()
	await _camera()
	await _endings()
	print("opening_test: %d checks, %d failed, %.1f s: %s" % [_checks, _fails, (Time.get_ticks_msec() - t0) / 1000.0,
		"PASS" if _fails == 0 else "FAIL"])
	get_tree().quit(_fails)


# --- 1. The timeline ------------------------------------------------------------------------------

func _timeline() -> void:
	print("== the timeline")
	var shots := Opening.SHOTS
	var gap_free := is_zero_approx(float(shots[0][1])) and is_equal_approx(float(shots[shots.size() - 1][2]), Opening.LENGTH)
	for i in shots.size():
		gap_free = gap_free and float(shots[i][2]) - float(shots[i][1]) >= 3.0
		if i > 0:
			gap_free = gap_free and is_equal_approx(float(shots[i][1]), float(shots[i - 1][2]))
	_check(gap_free, "%d shots back to back from 0 to %.0f s, each at least 3 s" % [shots.size(), Opening.LENGTH])
	_check(Opening.LENGTH >= 75.0 and Opening.LENGTH <= 90.0, "it runs %.0f s (75-90)" % Opening.LENGTH)
	# Lines: in the script, the echo's, voiced, not overlapping.
	var clips := {}
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/audio/voices/voices.json"))
	for c: Dictionary in (manifest as Dictionary).get("echo_voice", {}).get("clips", []):
		if c.has("key"):
			clips[c.key] = c
	var end_prev := 0.0
	var lines_ok := true
	var voiced := true
	var report := []
	for l in Opening.LINES:
		var key := String(l[1])
		var e: Dictionary = Dialogue.entry(key)
		if e.is_empty() or StringName(e.speaker) != &"echo":
			lines_ok = false
			report.append("%s missing" % key)
			continue
		var clip: Dictionary = clips.get(key, {})
		var file := "res://assets/audio/voices/" + String(clip.get("file", "?"))
		voiced = voiced and not clip.is_empty() and ResourceLoader.exists(file)
		var shown := String(e.text).substr(String(e.text).find("}") + 1) if String(e.text).begins_with("{") else String(e.text)
		var secs := Dialogue.line_time(shown, float(clip.get("duration", 0.0)))
		lines_ok = lines_ok and float(l[0]) >= end_prev and float(l[0]) + secs <= Opening.LENGTH
		report.append("%s %.1f-%.1f" % [key, l[0], float(l[0]) + secs])
		end_prev = float(l[0]) + secs
	_check(lines_ok, "the echo's lines are in the script and never overlap: %s" % ", ".join(report))
	_check(voiced, "each has its clip in the echo's Old Tongue voice")
	var sounds_ok := true
	for s in Opening.SOUNDS:
		sounds_ok = sounds_ok and ResourceLoader.exists("res://assets/audio/sfx/%s.ogg" % s[1]) and float(s[0]) < Opening.LENGTH
	_check(sounds_ok, "its %d sounds exist" % Opening.SOUNDS.size())
	var panels_ok := true
	var prev := 0.0
	for p: Dictionary in OpeningOverlay.PANELS:
		panels_ok = panels_ok and ResourceLoader.exists(OpeningOverlay.DIR + String(p.file)) and float(p.t_in) < float(p.full) \
			and float(p.t_in) >= prev and OpeningOverlay.TRACKS.has(p.track)
		prev = float(p.t_in)
	_check(panels_ok, "the %d painted panels exist, in order" % OpeningOverlay.PANELS.size())
	var memory := Opening._shot(&"memory")
	var first: Dictionary = OpeningOverlay.PANELS[0]
	var last: Dictionary = OpeningOverlay.PANELS[OpeningOverlay.PANELS.size() - 1]
	_check(float(first.full) <= memory.x + 1.5 and float(last.out[0]) >= memory.y - 0.5,
		"the panels cover the memory shot (%.1f-%.1f s)" % [memory.x, memory.y])
	var close := Opening._shot(&"liora")
	var beats := [Opening.EYES_OPEN, Opening.EYES_AWAKE, OpeningFx.LEAF_FROM, OpeningFx.LEAF_LAND, OpeningFx.ASH_FROM,
		OpeningFx.ASH_TO, OpeningFx.CRUMBLE_TO, OpeningFx.BUD_FROM, OpeningFx.BUD_OPEN, Opening.LOOK_UP, OpeningFx.LIFT_GONE]
	var ordered := true
	for i in range(1, beats.size()):
		ordered = ordered and beats[i] > beats[i - 1]
	_check(ordered and beats[0] >= close.x and Opening.LOOK_UP < close.y and OpeningFx.LIFT_GONE < Opening.LENGTH,
		"the close-up's beats come in order: eyes, leaf, ash, bud, she looks up")
	var echo_at := 0.0
	for l in Opening.LINES:
		if l[1] == "arrival.1":
			echo_at = l[0]
	_check(echo_at > OpeningFx.BUD_FROM and echo_at < Opening.LOOK_UP, "\"…you hear me, little flame?\" comes as the bud opens, before she looks up")
	_check(Opening.HUD_AT > Opening._shot(&"rise").x and Opening.HUD_AT < Opening.LENGTH, "the HUD fades in during the rise")
	_check(FirstRain.arrival_keys(null) == FirstRain.ARRIVAL, "no opening: the arrival is whole")
	_check(FirstRain.arrival_keys(PackedStringArray(["opening.1", "opening.2", "opening.3", "arrival.1"])) == ["arrival.3", "arrival.4", "arrival.5"],
		"after the opening, the arrival leaves out arrival.1 and arrival.2")
	_check(FirstRain.arrival_keys(PackedStringArray(["opening.1"])) == FirstRain.ARRIVAL, "skipped early: the arrival is whole")


# --- A stand-in world ------------------------------------------------------------------------------

class StubHero extends Node3D:
	var data: PlanetData
	var dir := Vector3.UP
	var facing := Vector3.FORWARD
	var channeling := false
	var idle_spot := Vector3.ZERO

	func place(d: Vector3, face: Vector3) -> void:
		dir = d.normalized()
		facing = (face - dir * face.dot(dir)).normalized()
		channeling = false
		position = dir * (data.radius + maxf(data.height_at(dir), 0.0))

	func set_channeling(on: bool) -> void:
		channeling = on

	func set_idle_spot(d: Vector3) -> void:
		idle_spot = d


class StubSky extends Node:
	var paused := false
	var speed := 1.0
	var time := 0.0
	var sun_dir := Vector3.UP
	var moon_dir := Vector3.DOWN
	var hour := 0.0

	func set_local_hour(d: Vector3, h: float) -> void:
		hour = h
		var lon := atan2(d.z, d.x)
		time = fposmod((lon + (h - 12.0) / 24.0 * TAU) / TAU, 1.0)
		var a := time * TAU
		sun_dir = Vector3(cos(a), 0.2, sin(a)).normalized()
		moon_dir = Vector3(cos(a + deg_to_rad(150.0)), -0.25, sin(a + deg_to_rad(150.0))).normalized()


class StubTribe extends Node:
	var clock := 0.0
	var prayer_until := 0.0
	var prayer_at := Vector3.ZERO

	func _process(delta: float) -> void:
		clock += delta

	func call_to_prayer(pos: Vector3, duration := 60.0) -> void:
		prayer_at = pos
		prayer_until = clock + duration


class StubVillage extends Node3D:
	var center := Vector3.UP
	var buildings: Array = []


class StubMain extends Node:
	var data: PlanetData
	var soundscape: Soundscape
	var camera: PlanetCamera
	var heroine: Node3D
	var village: Node3D
	var tribe: Node
	var sky: Node


func _main() -> StubMain:
	var m := StubMain.new()
	m.name = "StubMain"
	var p := PlanetData.new()
	var n := PlanetData.FACE_SIZE
	for f in 6:
		var h := PackedFloat32Array()
		h.resize(n * n)
		h.fill(4.0)
		p._heights.append(h)
	m.data = p
	add_child(m)
	m.camera = PlanetCamera.new()
	m.camera.data = p
	m.add_child(m.camera)
	m.camera.make_current()
	var home := Vector3(0.3, 0.5, 0.8).normalized()
	var hero := StubHero.new()
	hero.data = p
	m.add_child(hero)
	hero.place(home, Vector3.UP)
	m.heroine = hero
	var shrine := home.rotated(home.cross(Vector3.UP).normalized(), 24.0 / R)
	var v := StubVillage.new()
	v.center = home.rotated(home.cross(Vector3.UP).normalized(), 12.0 / R)
	v.buildings = [{id = "hut", dir = v.center}, {id = "shrine", dir = shrine, pos = shrine * (R + 4.0)}]
	m.add_child(v)
	m.village = v
	m.tribe = StubTribe.new()
	m.add_child(m.tribe)
	m.sky = StubSky.new()
	m.add_child(m.sky)
	m.soundscape = Soundscape.new()
	m.add_child(m.soundscape)
	return m


# --- 2. The camera --------------------------------------------------------------------------------

func _camera() -> void:
	print("== the camera (a stand-in world)")
	var m := _main()
	var o := Opening.new()
	m.add_child(o)
	o.start(m)
	o.frozen = true
	var present := OpeningOverlay.PANELS.map(func(p: Dictionary) -> bool: return ResourceLoader.exists(OpeningOverlay.DIR + String(p.file)))
	var dt := 0.02
	var prev: Dictionary = o.camera_at(0.0)
	var jumps := []
	var hidden_jumps := 0
	var min_clear := INF
	var at := dt
	while at <= Opening.LENGTH + 1e-4:
		var c: Dictionary = o.camera_at(at)
		var a: Transform3D = prev.xf
		var b: Transform3D = c.xf
		var moved := a.origin.distance_to(b.origin) / maxf(minf(float(prev.alt), float(c.alt)), 1.5)
		var turned := rad_to_deg((-a.basis.z).angle_to(-b.basis.z))
		var zoomed := absf(float(c.fov) - float(prev.fov))
		if moved > 0.06 or turned > 2.0 or zoomed > 1.0:
			if OpeningOverlay.cover_at(at, present) >= 0.999 and OpeningOverlay.cover_at(at - dt, present) >= 0.999:
				hidden_jumps += 1
			else:
				jumps.append("%.2f s (%s): moved %.2f alt, turned %.1f deg, fov %.1f" % [at, Opening.shot_at(at), moved, turned, zoomed])
		var ground := R + 4.0
		if at > Opening._shot(&"descent").x:
			min_clear = minf(min_clear, b.origin.length() - ground)
		prev = c
		at += dt
	_check(jumps.is_empty(), "no jump in view (%d under black or a panel)%s" % [hidden_jumps, "" if jumps.is_empty() else ": " + "; ".join(jumps.slice(0, 4))])
	_check(min_clear > 0.8, "it never goes under the ground (lowest %.2f m above it)" % min_clear)
	var end: Transform3D = o.camera_at(Opening.LENGTH).xf
	var game: Transform3D = o.get("_game_xf")
	_check(end.origin.distance_to(game.origin) < 0.01 and (-end.basis.z).angle_to(-game.basis.z) < 0.001,
		"it ends exactly in the game view the camera places (%.3f m off)" % end.origin.distance_to(game.origin))
	var space: Dictionary = o.camera_at(Opening._shot(&"space").x + 0.5)
	var moon: Vector3 = o.get("_moon")
	_check(rad_to_deg((-space.xf.basis.z).angle_to(moon)) < 1.0 and float(space.fov) < 10.0, "space opens on the moon, close")
	var planet: Dictionary = o.camera_at(25.5)
	_check(rad_to_deg((-planet.xf.basis.z).angle_to(-planet.xf.origin.normalized())) < 0.5, "and settles on the planet, centred, as the first panel comes")
	var close: Dictionary = o.camera_at(Opening.EYES_OPEN)
	var face: Vector3 = o.feet + o.up * Opening.FACE_HEIGHT
	_check(close.xf.origin.distance_to(face) < 2.2 and (-close.xf.basis.z).angle_to(face - close.xf.origin) < deg_to_rad(8.0),
		"close on her face as she wakes (%.2f m)" % close.xf.origin.distance_to(face))
	m.queue_free()
	await get_tree().process_frame


# --- 3. Watching and skipping ---------------------------------------------------------------------

func _endings() -> void:
	print("== watching and skipping")
	Engine.time_scale = 30.0
	var watched := await _play(-1.0, false)
	var early := await _play(9.0, true)
	var late := await _play(76.0, false)
	Engine.time_scale = 1.0
	for r: Dictionary in [early, late]:
		var same := []
		for k in watched.state:
			if typeof(watched.state[k]) == TYPE_FLOAT:
				# (The prayer's end is measured in frames, which are coarse at this time scale.)
				if absf(float(watched.state[k]) - float(r.state[k])) > (1.5 if k == "prayer_after" else 0.001):
					same.append("%s %s vs %s" % [k, watched.state[k], r.state[k]])
			elif typeof(watched.state[k]) == TYPE_VECTOR3:
				if (watched.state[k] as Vector3).distance_to(r.state[k]) > 1e-3:
					same.append("%s %s vs %s" % [k, watched.state[k], r.state[k]])
			elif watched.state[k] != r.state[k]:
				same.append("%s %s vs %s" % [k, watched.state[k], r.state[k]])
		_check(same.is_empty(), "skipped at %.0f s lands where watching ends%s" % [r.at, "" if same.is_empty() else ": " + "; ".join(same)])
	_check(watched.skipped == false and early.skipped and late.skipped, "a held Esc skips (%.1f s), and so does skip()" % early.at)
	_check(watched.said == PackedStringArray(["opening.1", "opening.2", "opening.3", "arrival.1"]), "watched, it said all its lines: %s" % [watched.said])
	_check(early.said == PackedStringArray(["opening.1"]) and FirstRain.arrival_keys(early.said) == FirstRain.ARRIVAL,
		"skipped early it said %s: the arrival plays whole" % [early.said])
	_check(late.said == PackedStringArray(["opening.1", "opening.2", "opening.3"]) and FirstRain.arrival_keys(late.said) == ["arrival.1", "arrival.3", "arrival.4", "arrival.5"],
		"skipped late it said %s: the arrival still asks \"you hear me?\"" % [late.said])
	_check(late.quiet, "a skip silences the echo mid-line")
	_check(early.music_off and late.music_off and watched.state.music == 1.0 and watched.state.ambience == 1.0
		and Opening.ambience_at(4.0) < 0.2 and Opening.ambience_at(35.0) < 0.5 and Opening.ambience_at(60.0) == 1.0,
		"no music during it (and near silence in the black); the soundscape is whole again after")


## Plays the opening on a fresh stand-in world; skips at `skip_at` (holding Esc when `hold`, else skip()), or watches
## it to the end. Returns {state, said, skipped, at, quiet}.
func _play(skip_at: float, hold: bool) -> Dictionary:
	var m := _main()
	var o := Opening.new()
	m.add_child(o)
	var out := {}
	o.finished.connect(func(was_skipped: bool) -> void: out.skipped = was_skipped)
	o.start(m)
	while o.active and (skip_at < 0.0 or o.t < skip_at):
		await get_tree().process_frame
	out.at = o.t
	out.music_off = m.soundscape.music_duck == 0.0
	if o.active and hold:
		var esc := InputEventKey.new()
		esc.physical_keycode = KEY_ESCAPE
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		Input.parse_input_event(esc)
		while o.active:
			await get_tree().process_frame
		esc.pressed = false
		Input.parse_input_event(esc)
	elif o.active:
		o.skip()
		while o.active:
			await get_tree().process_frame
	out.quiet = Dialogue.current.is_empty()
	# A breath for the dip and the frees.
	for i in 3:
		await get_tree().process_frame
	var cam := m.camera
	var hero := m.heroine as StubHero
	var sky := m.sky as StubSky
	var tribe := m.tribe as StubTribe
	out.said = o.said
	out.state = {
		focus = cam._focus_goal, altitude = cam._altitude_goal, heading = cam._heading_goal, tilt = cam._tilt_goal,
		fov = cam.fov, frame_yaw = cam.frame_yaw, pitch = cam.pitch_override, locked = cam.locked, cam_at = cam.global_position,
		hour = sky.hour, paused = sky.paused, speed = sky.speed,
		hero_dir = hero.dir, hero_facing = hero.facing, channeling = hero.channeling, idle = hero.idle_spot,
		fx_gone = not is_instance_valid(o.fx) or o.fx.is_queued_for_deletion(),
		hud = GameUI.is_hud_visible(), prayer_after = tribe.prayer_until - tribe.clock,
		active = o.active, music = m.soundscape.music_duck, ambience = m.soundscape.ambience_duck,
	}
	m.queue_free()
	await get_tree().process_frame
	return out
