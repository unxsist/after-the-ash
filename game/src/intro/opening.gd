class_name Opening
extends Node
## The opening (M8, docs/story.md "The opening"): about 89 s after Begin on a new journey, in place of the plain
## descent, flowing straight into the First Rain. Black, one warm chime and the echo's first words; the grey world from
## space, past the moon; the fall as a memory in painted gold panels; down through the clouds to the Bloom village,
## the tribe gathered at the shrine of the sacred tree; Liora waking on the path below it, a leaf of the tree turning
## to ash in her hand and a bud opening in her palm; the echo's "…you hear me, little flame?"; the camera rises to
## the game view, the HUD fades in and the mission begins.
##
## Everything on screen is a function of the opening's clock (apply_at(t)): the camera (Main's PlanetCamera, placed by
## hand each frame after it has placed itself, with its focus and altitude kept in step so the clouds, the light and
## the soundscape follow it), the overlay (black, letterbox, the painted panels: OpeningOverlay), the leaf and the bud
## (OpeningFx), Liora's pose and eyes, and the hour. Lines and sounds fire when the clock passes their times. So a dev
## shot can seek (`--intro-shot=T`), and finish() sets the same end state whether the opening was watched or skipped.
##
## Skipping: hold Esc, Space, Enter, a mouse button or a pad button for HOLD_SKIP seconds (a ring in the corner fills).
## The lines it said are in `said` (Main keeps them as `opening_said`); the First Rain's arrival leaves those out.
## Dev: --intro plays it at once (no title) and quits at the end (--intro=continue goes on into the First Rain);
## --intro-shot=T (with --shot=PATH) grabs the frame at T seconds (with --ui, the line spoken then; --intro-ring=P the
## skip ring P full); --no-intro skips it.

signal finished(skipped: bool)

const LENGTH := 89.0
## The shots: [id, start, end], contiguous from 0 to LENGTH (opening_test checks it).
const SHOTS := [
	[&"black", 0.0, 8.5],
	[&"space", 8.5, 24.0],
	[&"memory", 24.0, 46.0],
	[&"descent", 46.0, 59.0],
	[&"village", 59.0, 63.5],
	[&"crane", 63.5, 67.5],
	[&"liora", 67.5, 83.0],
	[&"rise", 83.0, LENGTH],
]
## The echo's lines: [time, key] (assets/narrative/lines.json; voiced in assets/audio/voices/echo_voice/).
const LINES := [[3.0, "opening.1"], [25.0, "opening.2"], [32.5, "opening.3"], [80.0, "arrival.1"]]
## A line counts as said (and the First Rain leaves it out) once it has played this long before a skip.
const SAID_AFTER := 1.0
## Sounds (assets/audio/sfx/<id>.ogg): [time, id, dB]. No music yet: chimes, wind and a swell at the fall.
## Balanced on measured levels (src/dev/audio_levels.gd; the echo's lines: RMS -23.6 dB, loudest 0.4 s -18.7): nothing
## is louder than the voice, and under a line everything ducks by VOICE_DUCK dB.
const SOUNDS := [[2.0, "intro_chime", 0.0], [21.5, "intro_memory", 0.0], [29.6, "intro_swell", -3.5],
	[35.5, "intro_ash_snow", 1.0], [45.5, "intro_descent", -3.5], [74.6, "intro_leaf_ash", 0.0], [77.6, "intro_bud", -1.0]]
const VOICE_DUCK := 8.0
## The HUD fades in this long before the end.
const HUD_AT := 86.5

## Liora: eyes shut until EYES_OPEN (a sleepy flutter to EYES_AWAKE); she lowers her hand and looks up at LOOK_UP.
const EYES_OPEN := 68.5
const EYES_AWAKE := 69.5
const LOOK_UP := 81.6
## The hour: it runs from END_HOUR - LENGTH * HOUR_RATE to END_HOUR (the plain descent's golden morning, 8.4).
const END_HOUR := 8.4
const HOUR_RATE := 0.004
## The game view it ends in (as the plain descent's): altitude and tilt, looking past Liora toward the shrine.
const GAME_ALT := 45.0
const GAME_TILT := -20.0
const GAME_FOV := 50.0
## The tribe prays at the shrine through the opening and this long after it.
const PRAYER_AFTER := 60.0
const HOLD_SKIP := 1.1

## The space shot: the camera's distance from the centre (m), the field of view (from the moon to the world), and the
## angle between the moon and the planet as the camera first sees them.
const SPACE_DIST := [3600.0, 1750.0]
const SPACE_FOV := [7.5, 46.0]
const MOON_GAP := 25.0
## The descent: from this high above the village (m), turning this much around the shrine as it comes down.
const DESCENT_ALT := 1300.0
const DESCENT_TURN := 70.0
## Its height over time: fast from orbit, slow through the cloud layer (82-124 m), down to the village shot's height.
const DESCENT_KEYS := [[46.0, 1300.0], [51.0, 185.0], [55.5, 68.0], [59.0, 9.0]]
## The cloud layer it flies through: the clouds thicken and may press against the lens between these times.
const CLOUDS_IN := [47.5, 50.5]
const CLOUDS_OUT := [55.2, 57.0]
const CLOUD_BOOST := 0.32
## ... and a bank of cloud over the village, so there is always one to fly through: angular radius (rad), coverage.
const CLOUD_BANK := Vector2(0.3, 0.86)
## Liora's waking (the `wake` clip, art/blender/heroine/hero_rig.py pose_wake): its first frame is this clock, she holds
## it from the start, and it ends here (idle takes over).
const WAKE_FROM := 66.0
const WAKE_END := 83.0
## How far the sacred tree has declined in the opening and the First Rain's arrival; the First Rain heals it step by step.
const TREE_DECLINE := 0.88
## The village shot: the camera stands this far in front of Liora (m), this far to her side, at these heights.
const VILLAGE_BACK := 14.0
const VILLAGE_SIDE := 3.0
const VILLAGE_ALT := [9.0, 6.5]
const VILLAGE_FOV := 44.0
## The close-up: the camera's distance in front of her (m, pushing in), side offset, height, field of view.
const CLOSE_DIST := [1.75, 1.35]
const CLOSE_SIDE := 0.35
const CLOSE_HEIGHT := 1.45
const CLOSE_FOV := 30.0
const FACE_HEIGHT := 1.52
## While her hand is in the shot: the camera steps back and down, widens, and aims this far from her face to her palm.
const HAND_BACK := 0.3
const HAND_DROP := 0.12
const HAND_FOV := 5.0
const HAND_AIM := 0.42

## The echo's words stand alone, without the 2D face (DialogueBox): over the panels and the close-up (the opening's own
## pictures hold the eye); its first words, over the black, keep the face.
static var words_alone := false

var main: Node
var data: PlanetData
var camera: PlanetCamera
var heroine: Node3D
var sky: Node
## The opening's clock (seconds) and whether it runs.
var t := 0.0
var active := false
var skipped := false
## Script keys of the lines it said.
var said: PackedStringArray = []
## Dev: hold the clock (a seek for a screenshot).
var frozen := false

var overlay: OpeningOverlay
var fx: OpeningFx

## The places, fixed at start(): Liora's feet and frame (`away` points from the shrine to her; she faces that way, so
## the camera in front of her looks back toward the shrine and the tree), the shrine, the game view's heading.
var feet := Vector3.ZERO
var up := Vector3.UP
var away := Vector3.FORWARD
var side := Vector3.RIGHT
var _hero_dir := Vector3.UP
var _shrine_dir := Vector3.UP
var _shrine_point := Vector3.ZERO
var _game_heading := 0.0
var _game_xf := Transform3D()
var _space_dir := Vector3.FORWARD
var _space_axis := Vector3.UP
var _moon := Vector3.FORWARD
var _village_dir := Vector3.UP
var _fired := {}  # event key -> true
var _lines_at := {}  # key -> clock when it started
var _clip := &""
var _eyes_held := false
var _hold := 0.0
var _hold_seen := 0.0
var _players: Array[AudioStreamPlayer] = []
var _base_fov := GAME_FOV
var _ending := false
var _skip_t := -1.0
var _held_buttons: Array[int] = []  # mouse buttons pressed during the opening (their releases are swallowed)
var _streams := {}  # sound id -> AudioStream
## The title's picture, held while it fades to black: {xf, fov, focus, alt, heading, hour}; empty = nothing to hold.
var _title_view := {}
var _duck := 0.0


## Whether Begin plays the opening (a new journey into the First Rain, with Liora and her village built).
static func should_play(m: Node) -> bool:
	if Shot.args.has("no-intro"):
		return false
	if Shot.args.has("intro") or Shot.args.has("intro-shot"):
		return m.get("heroine") != null
	if SaveGame.continuing or Shot.active() or Shot.args.has("no-mission") or Shot.args.has("mission-from"):
		return false
	var mission := String(Shot.arg("mission", "1"))
	if mission != "1" and mission != "first_rain":
		return false
	return m.get("heroine") != null and m.get("village") != null


func start(m: Node) -> void:
	main = m
	data = main.data
	camera = main.camera
	heroine = main.heroine
	sky = main.sky
	name = "Opening"
	_base_fov = camera.fov
	camera.locked = true
	camera.auto_orbit = false
	camera.frame_yaw = 0.0
	camera.pitch_override = 0.0
	if sky:
		sky.paused = true
	if main.get("_title") != null and heroine:
		_title_view = {xf = camera.global_transform, fov = camera.fov, focus = camera.focus, alt = camera.altitude,
			heading = camera.heading, hour = sky.local_hour(heroine.global_position.normalized()) if sky else 0.0}
	_places()
	overlay = OpeningOverlay.new()
	overlay.opening = self
	add_child(overlay)
	fx = OpeningFx.new()
	fx.opening = self
	main.add_child(fx)
	heroine.call("place", _hero_dir, away)
	if not (heroine.has_method("hold_clip") and heroine.call("hold_clip", &"wake", 0.0)):
		heroine.call("set_channeling", true)
		_clip = &"channel"
	else:
		_clip = &"wake"
	var village: Node = main.get("village")
	if village and village.has_method("set_tree_decline"):
		village.call("set_tree_decline", TREE_DECLINE)
	var tribe: Node = main.get("tribe")
	if tribe and tribe.has_method("call_to_prayer"):
		tribe.call("call_to_prayer", _shrine_point, LENGTH + PRAYER_AFTER)
	for s in SOUNDS:
		var path := "res://assets/audio/sfx/%s.ogg" % s[1]
		if ResourceLoader.exists(path):
			_streams[s[1]] = load(path)
	for i in 4:
		var p := AudioStreamPlayer.new()
		p.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
		add_child(p)
		_players.append(p)
	active = true
	t = 0.0
	if Shot.args.has("intro-shot"):
		_seek_for_shot(float(Shot.arg("intro-shot", "0")))
	if Shot.args.has("intro-rec"):  # dev: watch it in real time, as frames
		var rec: Node = (load("res://src/dev/opening_rec.gd") as Script).new()
		rec.set("opening", self)
		main.add_child(rec)
	if Shot.args.has("intro-from"):
		t = float(Shot.arg("intro-from", "0"))
		if fx:
			fx.seek(t)
	apply_at(t)


## Every place the opening needs, from Liora's spot (Main placed her at the First Rain's arrival spot) and the shrine.
func _places() -> void:
	var r := data.radius
	_hero_dir = (heroine.get("dir") as Vector3).normalized() if heroine.get("dir") is Vector3 else heroine.global_position.normalized()
	feet = heroine.global_position if heroine.global_position.length() > r * 0.5 else _hero_dir * (r + _ground(_hero_dir))
	up = feet.normalized()
	_shrine_dir = _find_shrine()
	var to_her := _hero_dir - _shrine_dir
	to_her -= up * to_her.dot(up)
	away = to_her.normalized() if to_her.length() > 1e-6 else PlanetCamera._geo_north(up)
	side = away.cross(up).normalized()
	_shrine_point = _shrine_dir * (r + _ground(_shrine_dir) + 3.5)
	_game_heading = PlanetCamera._geo_north(_hero_dir).signed_angle_to(-away, _hero_dir)
	# The game view as the camera itself would place it there (when the world is ready; tests have none).
	camera.look_from(_hero_dir, GAME_ALT, _game_heading, GAME_TILT)
	camera.snap()
	_game_xf = camera.global_transform
	if not data.is_ready():
		_game_xf = _look(feet - away * 40.0 + up * GAME_ALT, feet, up)
	_village_dir = _offset(_hero_dir, VILLAGE_BACK, VILLAGE_SIDE)
	# Space: the camera sits about opposite the moon, MOON_GAP degrees off it, on the side away from the sun, so the
	# grey world shows a terminator and the moon hangs beside it.
	_set_hour(hour_at(_shot(&"space").x))
	_moon = (sky.get("moon_dir") as Vector3).normalized() if sky else Vector3(-1, -0.25, 0).normalized()
	var sun: Vector3 = (sky.get("sun_dir") as Vector3).normalized() if sky else Vector3(1, 0.2, 0).normalized()
	_space_axis = _moon.cross(sun).normalized() if _moon.cross(sun).length() > 1e-4 else Vector3.UP
	var a := (-_moon).rotated(_space_axis, deg_to_rad(MOON_GAP))
	var b := (-_moon).rotated(_space_axis, deg_to_rad(-MOON_GAP))
	_space_dir = a if absf(rad_to_deg(a.angle_to(sun)) - 55.0) < absf(rad_to_deg(b.angle_to(sun)) - 55.0) else b


func _find_shrine() -> Vector3:
	var village: Node = main.get("village")
	if village:
		var recs: Variant = village.get("buildings")
		if recs is Array:
			for rec: Dictionary in recs:
				if rec.get("id", "") == "shrine":
					return (rec.dir as Vector3).normalized()
		if village.has_method("pois_of"):
			var s := Vector3.ZERO
			for p: Dictionary in village.call("pois_of", TribeDefs.Poi.SHRINE):
				s += (p.pos as Vector3).normalized()
			if s.length() > 1e-6:
				return s.normalized()
		var c: Variant = village.get("center")
		if c is Vector3 and (c as Vector3).angle_to(_hero_dir) * data.radius > 2.0:
			return (c as Vector3).normalized()
	return _offset(_hero_dir, -24.0, 0.0, PlanetCamera._geo_north(_hero_dir))


# --- The clock -----------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not active:
		return
	_skip_input(delta)
	if not active:
		return
	var before := t
	if not frozen:
		t = minf(t + delta, LENGTH)
	_events(before, t)
	apply_at(t)
	_duck = move_toward(_duck, VOICE_DUCK if Dialogue.busy else 0.0, delta * VOICE_DUCK / 0.6)
	if not _ending:
		for p in _players:
			if p.playing:
				p.volume_db = float(p.get_meta(&"db", 0.0)) - _duck
	if t >= LENGTH and not frozen and not _ending:
		finish(false)


## The state of everything on screen at time `at` (no lines or sounds: those are events).
func apply_at(at: float) -> void:
	if at < OpeningOverlay.TO_BLACK and not _title_view.is_empty():
		# The title's picture stays while it fades to black (no pop to the telephoto view under the logo).
		_set_hour(_title_view.hour)
		camera.look_from(_title_view.focus, _title_view.alt, _title_view.heading, 0.0)
		camera.snap()
		camera.global_transform = _title_view.xf
		camera.fov = _title_view.fov
	else:
		_set_hour(hour_at(at))
		var pose := camera_at(at)
		camera.look_from(pose.focus, pose.alt, _game_heading, 0.0)
		camera.snap()
		camera.global_transform = pose.xf
		camera.fov = pose.fov
		RenderingServer.global_shader_parameter_set(&"sky_zoom", maxf(SPACE_FOV[1] / pose.fov, 1.0) if at < 34.0 else 1.0)
	if overlay:
		overlay.apply_at(at)
	if fx:
		fx.apply_at(at)
	_liora_at(at)
	# Music-free (the soundscape's themes wait for the game); near silence in the black, a hush under the panels.
	var ss: Node = main.get("soundscape")
	if ss and "music_duck" in ss:
		ss.set("music_duck", 0.0)
		ss.set("ambience_duck", ambience_at(at))
	# Down through the clouds: more of them, no parting over the shrine, and they may press against the lens.
	var atmo: Variant = main.get("atmosphere")
	if atmo:
		var k := clouds_at(at)
		atmo.cloud_press = k
		atmo.focus_clear *= 1.0 - k
		atmo.cloud_coverage += CLOUD_BOOST * k
		atmo.cloud_bank = Vector2(CLOUD_BANK.x, CLOUD_BANK.y * k)


func _events(from: float, to: float) -> void:
	for l in LINES:
		if l[0] > from and l[0] <= to and not _fired.has(l[1]):
			_fired[l[1]] = true
			_say(String(l[1]))
	for s in SOUNDS:
		if s[0] > from and s[0] <= to and not _fired.has(s[1]):
			_fired[s[1]] = true
			_sound(String(s[1]), float(s[2]))
	if HUD_AT > from and HUD_AT <= to:
		GameUI.set_hud_visible(true)


func _say(key: String) -> void:
	_lines_at[key] = t
	Opening.words_alone = t >= _shot(&"space").x
	var e: Dictionary = Dialogue.entry(key)
	if e.is_empty():
		return
	Dialogue.say(StringName(e.get("speaker", &"echo")), String(e.text))


func _sound(id: String, db: float) -> void:
	if Sfx.is_muted() or not _streams.has(id):
		return
	for p in _players:
		if not p.playing:
			p.stream = _streams[id]
			p.set_meta(&"db", db)
			p.volume_db = db - _duck
			p.play()
			return


## How strongly the descent flies through clouds at `at` (0..1).
static func clouds_at(at: float) -> float:
	return smoothstep(CLOUDS_IN[0], CLOUDS_IN[1], at) * (1.0 - smoothstep(CLOUDS_OUT[0], CLOUDS_OUT[1], at))


## The descent's height at `at`: a smooth curve through DESCENT_KEYS in log height, level at its end.
static func descent_alt(at: float) -> float:
	var n := DESCENT_KEYS.size()
	var x: PackedFloat32Array = []
	var y: PackedFloat32Array = []
	for k in DESCENT_KEYS:
		x.append(k[0])
		y.append(log(float(k[1])))
	var i := 0
	while i < n - 2 and at > x[i + 1]:
		i += 1
	var h := x[i + 1] - x[i]
	var m0 := (y[i + 1] - y[maxi(i - 1, 0)]) / (x[i + 1] - x[maxi(i - 1, 0)])
	var m1 := 0.0 if i + 2 >= n else (y[i + 2] - y[i]) / (x[i + 2] - x[i])
	var u := clampf((at - x[i]) / h, 0.0, 1.0)
	var u2 := u * u
	var u3 := u2 * u
	return exp((2.0 * u3 - 3.0 * u2 + 1.0) * y[i] + (u3 - 2.0 * u2 + u) * h * m0 + (-2.0 * u3 + 3.0 * u2) * y[i + 1] + (u3 - u2) * h * m1)


## How much of the soundscape's ambience plays at `at`: almost none in the black, a hush under the memory.
static func ambience_at(at: float) -> float:
	var a := lerpf(0.1, 1.0, smoothstep(8.5, 11.5, at))
	return a * lerpf(1.0, 0.3, smoothstep(22.5, 25.0, at) * (1.0 - smoothstep(45.5, 48.0, at)))


static func hour_at(at: float) -> float:
	return END_HOUR - (LENGTH - at) * HOUR_RATE


func _set_hour(h: float) -> void:
	if sky and sky.has_method("set_local_hour"):
		sky.call("set_local_hour", _hero_dir, h)


## A shot's start and end (x, y).
static func _shot(id: StringName) -> Vector2:
	for s in SHOTS:
		if s[0] == id:
			return Vector2(s[1], s[2])
	return Vector2.ZERO


## Which shot runs at `at`.
static func shot_at(at: float) -> StringName:
	for s in SHOTS:
		if at >= s[1] and at < s[2]:
			return s[0]
	return SHOTS[SHOTS.size() - 1][0]


# --- The camera ----------------------------------------------------------------------------------

## {xf: Transform3D, fov, focus: direction it looks toward, alt: its height above the ground} at time `at`.
func camera_at(at: float) -> Dictionary:
	var r := data.radius
	var space := _shot(&"space")
	var descent := _shot(&"descent")
	if at < 34.0:
		# Black, space, and the first panel's dissolve (the camera keeps drifting under it until 25.5).
		var u := clampf((at - space.x) / (25.5 - space.x), 0.0, 1.0)
		var dist := exp(lerpf(log(SPACE_DIST[0]), log(SPACE_DIST[1]), smoothstep(0.0, 1.0, u)))
		var c := _space_dir.rotated(_space_axis, deg_to_rad(lerpf(-7.0, 0.0, u))).normalized()
		var look := _moon.slerp(-c, smoothstep(0.18, 0.92, u)).normalized()
		var fov := exp(lerpf(log(SPACE_FOV[0]), log(SPACE_FOV[1]), smoothstep(0.22, 0.97, u)))
		return {xf = _look_dir(c * dist, look, Vector3.UP), fov = fov, focus = c, alt = dist - r}
	if at < descent.y:
		# Down through the clouds (from 34 s on it waits under the panels at its start, so the land is ready).
		var u := clampf((at - descent.x) / (descent.y - descent.x), 0.0, 1.0)
		var e := 1.0 - pow(1.0 - u, 2.2)
		var dir := _village_dir.rotated(_shrine_dir, deg_to_rad(lerpf(DESCENT_TURN, 0.0, smoothstep(0.0, 1.0, u))))
		var alt := descent_alt(maxf(at, descent.x))
		var pos := dir * (r + _ground(dir) + alt)
		return {xf = _look(pos, _shrine_point, dir), fov = lerpf(42.0, VILLAGE_FOV, e), focus = _shrine_dir, alt = alt}
	var village := _shot(&"village")
	if at < village.y:
		var u := smoothstep(village.x, village.y, at)
		var pos := _village_pos(u)
		return {xf = _look(pos, _shrine_point, pos.normalized()), fov = VILLAGE_FOV, focus = _shrine_dir,
			alt = lerpf(VILLAGE_ALT[0], VILLAGE_ALT[1], u)}
	var crane := _shot(&"crane")
	var close := _shot(&"liora")
	if at < crane.y:
		# The camera comes down to her: from over the village to her face, in a soft arc.
		var u := (at - crane.x) / (crane.y - crane.x)
		var s := smoothstep(0.0, 1.0, u)
		var c0 := _close_pose(close.x)
		var pos := _village_pos(1.0).lerp(c0.pos, s) + up * sin(PI * s) * 1.2
		var target := _shrine_point.lerp(c0.target, smoothstep(0.1, 0.9, u))
		return {xf = _look(pos, target, up), fov = lerpf(VILLAGE_FOV, CLOSE_FOV, s), focus = _hero_dir,
			alt = maxf(lerpf(VILLAGE_ALT[1], CLOSE_HEIGHT, s), 1.0)}
	var rise := _shot(&"rise")
	if at < rise.x:
		var c := _close_pose(at)
		return {xf = _look(c.pos, c.target, up), fov = c.fov, focus = _hero_dir, alt = CLOSE_HEIGHT}
	# The rise to the game view: up and back in a soft curve, turning to look down at her.
	var u := clampf((at - rise.x) / (rise.y - rise.x), 0.0, 1.0)
	var s := u * u * u * (u * (u * 6.0 - 15.0) + 10.0)
	var c1 := _close_pose(rise.x)
	var from := _look(c1.pos, c1.target, up)
	var mid: Vector3 = c1.pos + up * 9.0 + away * 3.0
	var pos: Vector3 = c1.pos.lerp(mid, s).lerp(mid.lerp(_game_xf.origin, s), s)
	var rot := Quaternion(from.basis.orthonormalized()).slerp(Quaternion(_game_xf.basis.orthonormalized()), smoothstep(0.0, 0.85, u))
	return {xf = Transform3D(Basis(rot), pos), fov = lerpf(c1.fov, GAME_FOV, s), focus = _hero_dir,
		alt = maxf(lerpf(CLOSE_HEIGHT, GAME_ALT, s), 1.0)}


## Over the village: in front of Liora, looking past her at the shrine; drifting a little round it and lower.
func _village_pos(u: float) -> Vector3:
	var dir := _village_dir.rotated(_shrine_dir, deg_to_rad(-6.0) * u)
	return dir * (data.radius + _ground(dir) + lerpf(VILLAGE_ALT[0], VILLAGE_ALT[1], u))


## The close-up at time `at`: {pos, target, fov}. On her face as she wakes; it eases back and down to hold her face and
## open hand while the leaf falls, turns to ash and the bud opens (HAND_*), then in on her face as she looks up.
func _close_pose(at: float) -> Dictionary:
	var close := _shot(&"liora")
	var u := clampf((at - close.x) / (close.y - close.x), 0.0, 1.0)
	var k := smoothstep(0.0, 1.0, u)
	var dist := lerpf(CLOSE_DIST[0], CLOSE_DIST[1], k)
	var hand := smoothstep(OpeningFx.LEAF_FROM + 1.0, OpeningFx.LEAF_LAND - 1.0, at) * (1.0 - smoothstep(OpeningFx.BUD_OPEN + 0.6, LOOK_UP - 0.2, at))
	var bud := smoothstep(OpeningFx.BUD_FROM - 0.6, OpeningFx.BUD_OPEN, at) * (1.0 - smoothstep(OpeningFx.BUD_OPEN + 0.6, LOOK_UP - 0.2, at))
	var face := feet + up * FACE_HEIGHT + away * 0.04
	var palm := fx.palm() if fx else feet + up * 1.18 + away * 0.32
	var target := face.lerp(face.lerp(palm, HAND_AIM), hand)
	dist += HAND_BACK * hand - 0.3 * bud
	var pos := feet + away * dist + side * CLOSE_SIDE * dist / CLOSE_DIST[0] + up * (CLOSE_HEIGHT - HAND_DROP * hand)
	return {pos = pos, target = target, fov = CLOSE_FOV + HAND_FOV * hand - 2.5 * bud + smoothstep(LOOK_UP, close.y, at)}


func _look(pos: Vector3, target: Vector3, up_hint: Vector3) -> Transform3D:
	return _look_dir(pos, target - pos, up_hint)


static func _look_dir(pos: Vector3, dir: Vector3, up_hint: Vector3) -> Transform3D:
	var u := up_hint if absf(dir.normalized().dot(up_hint.normalized())) < 0.99999 else up_hint.cross(Vector3.RIGHT).normalized()
	return Transform3D(Basis.looking_at(dir, u), pos)


## A direction moved `forward` m along Liora's `away` and `right` m to her side (or along `axis`).
func _offset(from: Vector3, forward: float, right: float, axis := Vector3.ZERO) -> Vector3:
	var fwd := axis if axis != Vector3.ZERO else away
	var across := fwd.cross(from).normalized()
	return (from + (fwd * forward + across * right) / data.radius).normalized()


func _ground(dir: Vector3) -> float:
	return maxf(data.height_at(dir), 0.0) if data.is_ready() else 0.0


# --- Liora ---------------------------------------------------------------------------------------

func _liora_at(at: float) -> void:
	if _clip == &"wake" or (_clip == &"idle" and heroine.has_method("hold_clip") and at < WAKE_END):
		if at < WAKE_END:
			_clip = &"wake"
			heroine.call("hold_clip", &"wake", clampf(at - WAKE_FROM, 0.0, WAKE_END - WAKE_FROM))
		else:
			_clip = &"idle"
			heroine.call("release_clip", 1.2)
	else:
		var want := &"channel" if at < LOOK_UP else &"idle"
		if want != _clip:
			_clip = want
			heroine.call("set_channeling", want == &"channel")
	var blink := _eyes(at)
	if blink >= 0.0:
		_set_blink(blink)
		_eyes_held = true
	elif _eyes_held:
		_set_blink(0.0)
		_eyes_held = false


## The eyelids (the eye shader's `blink`, 1 = shut) while the opening holds them, or -1 when Liora blinks by herself.
static func _eyes(at: float) -> float:
	if at < EYES_OPEN:
		return 1.0
	if at < EYES_OPEN + 0.4:
		return lerpf(1.0, 0.35, smoothstep(EYES_OPEN, EYES_OPEN + 0.4, at))
	if at < EYES_OPEN + 0.7:
		return lerpf(0.35, 0.85, smoothstep(EYES_OPEN + 0.4, EYES_OPEN + 0.7, at))
	if at < EYES_AWAKE:
		return lerpf(0.85, 0.0, smoothstep(EYES_OPEN + 0.7, EYES_AWAKE, at))
	return -1.0


func _set_blink(v: float) -> void:
	# The eye material is shared (HeroineLooks); its `blink` is what her own blinking drives.
	var mats: Dictionary = HeroineLooks.materials() if heroine is Heroine else {}
	var eye: ShaderMaterial = mats.get("eye")
	if eye:
		eye.set_shader_parameter(&"blink", v)


# --- Skipping ------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not active:
		# A mouse button held to skip: its release isn't a click in the game.
		var mb := event as InputEventMouseButton
		if mb and mb.button_index in _held_buttons:
			_held_buttons.erase(mb.button_index)
			if not mb.pressed:
				get_viewport().set_input_as_handled()
		return
	var mbp := event as InputEventMouseButton
	if mbp:
		if mbp.pressed and not mbp.button_index in _held_buttons:
			_held_buttons.append(mbp.button_index)
		elif not mbp.pressed:
			_held_buttons.erase(mbp.button_index)
	var key := event as InputEventKey
	if key and key.physical_keycode in [KEY_F11, KEY_F12, KEY_F9]:
		return  # fullscreen, screenshots and the perf overlay stay available
	if event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton:
		if event.is_pressed():
			_hold_seen = 2.5
			overlay.show_skip()
		get_viewport().set_input_as_handled()


func _skip_input(delta: float) -> void:
	if Shot.args.has("intro-ring"):  # dev: the ring as it looks while held
		if overlay:
			overlay.set_skip(float(Shot.arg("intro-ring", "0.6")), true)
		return
	var held := Input.is_physical_key_pressed(KEY_ESCAPE) or Input.is_physical_key_pressed(KEY_SPACE) \
		or Input.is_physical_key_pressed(KEY_ENTER) or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) \
		or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	for pad in Input.get_connected_joypads():
		for b in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_START]:
			held = held or Input.is_joy_button_pressed(pad, b)
	_hold = clampf(_hold + (delta if held else -delta * 2.0), 0.0, HOLD_SKIP)
	_hold_seen = maxf(_hold_seen - delta, 0.0)
	if overlay:
		overlay.set_skip(_hold / HOLD_SKIP, _hold_seen > 0.0 or _hold > 0.0)
	if _hold >= HOLD_SKIP:
		skip()


## Skips to the end: a short dip to black, the end state, and up from black into the game view.
func skip() -> void:
	if not active or _ending:
		return
	_ending = true
	skipped = true
	frozen = true
	_skip_t = t
	Dialogue.stop()
	for p in _players:
		if p.playing:
			create_tween().tween_property(p, "volume_db", -60.0, 0.35)
	if overlay:
		await overlay.dip(true, 0.35)
	finish(true)
	if overlay and is_instance_valid(overlay):
		overlay.dip(false, 0.9)


## The end state, the same whether watched or skipped: Liora where the opening found her, awake and standing, facing
## the camera's way; the golden morning hour and the day running again; the camera in the game view; the HUD up;
## the tribe praying PRAYER_AFTER more seconds. Then `finished`, and Main hands over to the mission.
func finish(was_skipped: bool) -> void:
	if not active:
		return
	_ending = true
	active = false
	skipped = was_skipped
	t = LENGTH
	for l in LINES:
		var key := String(l[1])
		if _lines_at.has(key) and (not was_skipped or t_skip() - float(_lines_at[key]) >= SAID_AFTER):
			said.append(key)
	if fx:
		fx.clear(was_skipped)
	if overlay:
		overlay.finish()
	heroine.call("place", _hero_dir, away)
	if heroine.has_method("release_clip"):
		heroine.call("release_clip", 0.4)
	heroine.call("set_channeling", false)
	heroine.call("set_idle_spot", _hero_dir)
	Opening.words_alone = false
	RenderingServer.global_shader_parameter_set(&"sky_zoom", 1.0)
	var atmo: Variant = main.get("atmosphere")
	if atmo:
		atmo.cloud_press = 0.0
		atmo.cloud_bank = Vector2.ZERO
	_clip = &"idle"
	_set_blink(0.0)
	_eyes_held = false
	if sky:
		sky.paused = false
		sky.speed = GameSettings.time_speed
	_set_hour(END_HOUR)
	camera.fov = _base_fov
	camera.frame_yaw = 0.0
	camera.pitch_override = 0.0
	camera.look_from(_hero_dir, GAME_ALT, _game_heading, GAME_TILT)
	camera.snap()
	var ss: Node = main.get("soundscape")
	if ss and "music_duck" in ss:
		ss.set("music_duck", 1.0)
		ss.set("ambience_duck", 1.0)
	var tribe: Node = main.get("tribe")
	if was_skipped and tribe and tribe.has_method("call_to_prayer"):
		tribe.call("call_to_prayer", _shrine_point, PRAYER_AFTER)
	GameUI.set_hud_visible(true)
	finished.emit(was_skipped)
	if Shot.args.has("intro") and String(Shot.arg("intro", "")) != "continue" and not Shot.active():
		get_tree().create_timer(1.5).timeout.connect(func() -> void: get_tree().quit())



## The clock when the skip came (the end for a watched opening).
func t_skip() -> float:
	return _skip_t if _skip_t >= 0.0 else t


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		Opening.words_alone = false
		if _eyes_held and is_instance_valid(heroine):
			_set_blink(0.0)


# --- Dev ----------------------------------------------------------------------------------------

## --intro-shot=T: jump to T, hold the screenshot until the land and the effects have settled there.
func _seek_for_shot(at: float) -> void:
	frozen = true
	t = clampf(at, 0.0, LENGTH - 0.01)
	if fx:
		fx.seek(t)
	Shot.hold()
	# The line being spoken at T shows (with --ui); --intro-ring=P shows the skip ring filled to P.
	for l in LINES:
		var e: Dictionary = Dialogue.entry(String(l[1]))
		if not e.is_empty() and t >= float(l[0]) and t < float(l[0]) + Dialogue.line_time(String(e.text)):
			_say(String(l[1]))
	for i in int(Shot.arg("intro-settle", "8")):
		await get_tree().process_frame
		apply_at(t)
	print("opening: shot at %.1f s (%s)" % [t, shot_at(t)])
	Shot.release()
