extends Node3D
## Headless check of how Liora moves (Milestone 7, src/heroine/heroine.gd): the walk's and the run's speeds,
## the walk/run cross-fades and the stop, `hurry`, the spirit glide (its timing, can_glide(), the cooldown,
## `arrived`), a walk_to() during a glide, and the shore stop. A made-up world: land everywhere, a sea to
## the south (+z).
##
##   godot --headless --fixed-fps 30 res://scenes/dev/heroine_move_test.tscn
##
## Prints one line per check and quits with the number of failures.

const R := 400.0
const STEP := 1.0 / 30.0


class FakeWorld extends PlanetData:
	func is_ready() -> bool:
		return true

	func height_at(d: Vector3) -> float:
		return -4.0 if d.normalized().z > 0.1 else 1.5


var hero: Heroine
var world: FakeWorld
var _fails := 0
var _arrived := 0


func _ready() -> void:
	world = FakeWorld.new()
	world.radius = R
	hero = Heroine.new()
	add_child(hero)
	hero.setup(world)
	hero.arrived.connect(func() -> void: _arrived += 1)
	await _frames(2)
	print("heroine_move_test: run clip %s" % ("present" if hero._has_run else "MISSING (old model: the run uses the walk clip)"))
	await _walk_test("walk 8 m", 8.0, false, WALK_EXPECT)
	await _walk_test("run 30 m", 30.0, false, RUN_EXPECT)
	await _walk_test("hurry 6 m", 6.0, true, HURRY_EXPECT)
	await _glide_test()
	await _camera_test()
	await _shore_test()
	print("heroine_move_test: ", "PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	get_tree().quit(_fails)


const WALK_EXPECT := {"max": [1.4, 1.55], "run": false}
const RUN_EXPECT := {"max": [4.0, 4.25], "run": true}
const HURRY_EXPECT := {"max": [2.4, 4.25], "run": true}


func _walk_test(label: String, dist: float, hurry: bool, expect: Dictionary) -> void:
	hero.place(Vector3.UP, Vector3.FORWARD)
	await _frames(2)
	var to := _ahead(dist)
	_arrived = 0
	hero.walk_to(to, hurry)
	var t := 0.0
	var top := 0.0
	var ran := false
	var walked_end := false
	var anims := {}
	while _arrived == 0 and t < 40.0:
		await get_tree().process_frame
		t += STEP
		top = maxf(top, hero._speed)
		anims[String(hero._anim.current_animation)] = true
		if hero._gait == &"run":
			ran = true
		if ran and hero._gait == &"walk" and hero._state == &"walk":
			walked_end = true
	var err := hero.dir.angle_to(to) * R
	var lo: float = expect.max[0]
	var hi: float = expect.max[1]
	if not hero._has_run and expect.run:
		lo = 1.9
		hi = 2.2
	_check(_arrived == 1, "%s: arrived once (%d) after %.2f s, %.2f m from the spot" % [label, _arrived, t, err])
	_check(err < 0.4, "%s: stops on the spot (%.2f m)" % [label, err])
	_check(top >= lo and top <= hi, "%s: top speed %.2f m/s (want %.2f..%.2f)" % [label, top, lo, hi])
	if hero._has_run:
		_check(ran == expect.run, "%s: %s (clips %s)" % [label, "runs" if expect.run else "walks", anims.keys()])
		if expect.run:
			_check(walked_end, "%s: slows to a walk before she stops" % label)
	_check(hero._state == &"idle" and hero._anim.speed_scale == 1.0, "%s: idle after (%s)" % [label, hero._state])


func _glide_test() -> void:
	hero.place(Vector3.UP, Vector3.FORWARD)
	await _frames(2)
	# Not while casting.
	hero.play_cast(_ahead(10.0) * R, Color.WHITE)
	_check(not hero.can_glide() and not hero.glide_to(_ahead(40.0)), "glide: refused while casting")
	while hero.busy:
		await get_tree().process_frame
	await _frames(2)
	var to := _ahead(60.0)
	_arrived = 0
	var ok := hero.glide_to(to)
	_check(ok, "glide: glide_to() starts")
	_check(not hero.can_glide() and hero.is_moving() and hero.busy, "glide: busy, moving, can't glide again")
	_check(not hero.glide_to(_ahead(20.0)), "glide: a second glide_to() is refused")
	var t := 0.0
	var hidden := false
	var top := 0.0
	var prev := hero.dir
	while _arrived == 0 and t < 12.0:
		await get_tree().process_frame
		t += STEP
		hidden = hidden or not hero._model.visible
		top = maxf(top, prev.angle_to(hero.dir) * R / STEP)
		prev = hero.dir
	var expect: float = Heroine.DISSOLVE_TIME * Heroine.GLIDE_LAUNCH + hero._glide_time + Heroine.REFORM_TIME
	_check(_arrived == 1, "glide: arrived once after %.2f s (flight %.2f s for %.1f m of path)" % [t, hero._glide_time, hero._glide_len])
	_check(absf(t - expect) < 0.25, "glide: takes dissolve + flight + re-form (%.2f s, want %.2f)" % [t, expect])
	_check(top > 25.0 and top < 50.0, "glide: top speed %.1f m/s" % top)
	_check(hidden and hero._model.visible, "glide: her body hides in flight and comes back")
	_check(hero.dir.angle_to(to) * R < 0.2, "glide: lands on the spot (%.2f m)" % (hero.dir.angle_to(to) * R))
	_check(not hero.can_glide() and hero.glide_cooldown_left() > 3.5, "glide: cooling down (%.1f s)" % hero.glide_cooldown_left())
	var h_ok := true
	for p in hero._glide_path:
		var above := p.length() - R - 1.5
		if above < 0.5 or above > 4.5:
			h_ok = false
	_check(h_ok, "glide: flies between 0.5 and 4.5 m over the land")
	await _seconds(Heroine.GLIDE_COOLDOWN + 0.1)
	_check(hero.can_glide(), "glide: ready again after the cooldown")
	# A walk_to() during a glide: she walks there after re-forming; `arrived` once, at the end of the walk.
	_arrived = 0
	var start := hero.dir
	hero.glide_to(_ahead(30.0, start))
	await _seconds(0.3)
	var walk_to := _ahead(36.0, start)
	hero.walk_to(walk_to)
	t = 0.0
	while _arrived == 0 and t < 20.0:
		await get_tree().process_frame
		t += STEP
	_check(_arrived == 1 and hero.dir.angle_to(walk_to) * R < 0.4, "glide: a walk_to() during it is walked after (%.2f m off)" % (hero.dir.angle_to(walk_to) * R))
	# A place() during a glide ends it.
	await _seconds(Heroine.GLIDE_COOLDOWN + 0.1)
	hero.glide_to(_ahead(30.0))
	await _seconds(0.8)
	hero.place(Vector3.UP, Vector3.FORWARD)
	await _frames(2)
	_check(hero._state == &"idle" and hero._model.visible and not hero.busy and get_children().filter(func(n: Node) -> bool: return n is HeroineStreak).is_empty(),
		"glide: place() during a glide ends it cleanly")


## The game's camera, looking at her from nearby (not following): it follows the glide and lets go after;
## when it already follows her (F), it keeps following.
func _camera_test() -> void:
	var cam := PlanetCamera.new()
	cam.data = world
	add_child(cam)
	cam.current = true
	cam.hero = hero
	hero._glide_cool = 0.0
	hero.place(Vector3.UP, Vector3.FORWARD)
	cam.look_from(Vector3.UP, 40.0)
	cam.snap()
	await _frames(3)
	var to := _ahead(70.0)
	_arrived = 0
	hero.glide_to(to)
	var followed := false
	var lag := 0.0
	var t := 0.0
	while _arrived == 0 and t < 12.0:
		await get_tree().process_frame
		t += STEP
		followed = followed or cam.is_following()
		lag = maxf(lag, cam.focus.angle_to(hero.dir) * R)
	await _seconds(1.0)
	_check(followed and not cam.is_following(), "camera: follows the glide from nearby, lets go after (lagged at most %.1f m)" % lag)
	_check(cam.focus.angle_to(to) * R < 2.0, "camera: settles on her at the spot (%.1f m)" % (cam.focus.angle_to(to) * R))
	await _seconds(Heroine.GLIDE_COOLDOWN)
	cam.follow()
	hero.glide_to(_ahead(40.0, hero.dir))
	t = 0.0
	_arrived = 0
	while _arrived == 0 and t < 12.0:
		await get_tree().process_frame
		t += STEP
	_check(cam.is_following(), "camera: still follows her after a glide when it followed before (F)")
	# Far out, it doesn't come down for a glide.
	cam.stop_follow()
	await _seconds(Heroine.GLIDE_COOLDOWN)
	cam.look_from(hero.dir, 600.0)
	cam.snap()
	await _frames(2)
	hero.glide_to(_ahead(30.0, hero.dir))
	await _seconds(1.0)
	_check(not cam.is_following(), "camera: from orbit height it leaves the view alone")
	while hero._state == &"glide":
		await get_tree().process_frame
	cam.queue_free()
	await _frames(1)


func _shore_test() -> void:
	# The sea starts 40 m to her south (z > 0.1 of the radius); a walk 80 m that way stops at the shore.
	hero.place(Vector3.UP, Vector3.BACK)
	await _frames(2)
	_arrived = 0
	var to := Vector3(0.0, 1.0, 0.0).rotated(Vector3.RIGHT, 80.0 / R)
	hero.walk_to(to)
	var t := 0.0
	while _arrived == 0 and t < 40.0:
		await get_tree().process_frame
		t += STEP
	var h := world.height_at(hero.dir)
	var shore := asin(0.1) * R
	var at := hero.dir.angle_to(Vector3.UP) * R
	_check(_arrived == 1 and h > Heroine.SEA_STOP and absf(at - shore) < 1.5, "shore: the walk stops at the shore (%.1f m out, the shore at %.1f m, height %.1f)" % [at, shore, h])
	# A glide out to sea comes down on the shore before it.
	await _seconds(0.1)
	hero.place(Vector3.UP, Vector3.BACK)
	await _frames(2)
	_arrived = 0
	hero._glide_cool = 0.0
	hero.glide_to(to)
	t = 0.0
	while _arrived == 0 and t < 12.0:
		await get_tree().process_frame
		t += STEP
	at = hero.dir.angle_to(Vector3.UP) * R
	_check(_arrived == 1 and world.height_at(hero.dir) > Heroine.SEA_STOP and absf(at - shore) < 1.5, "shore: a glide out to sea lands on the shore (%.1f m out)" % at)


## A point `dist` metres ahead of `from` (north, -z).
func _ahead(dist: float, from := Vector3.UP) -> Vector3:
	return from.rotated(Vector3.RIGHT, -dist / R).normalized()


func _check(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _seconds(s: float) -> void:
	await _frames(int(ceil(s / STEP)))
