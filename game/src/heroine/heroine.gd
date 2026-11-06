class_name Heroine
extends Node3D
## The heroine: the shaman you play (the plan of milestone 3, "Heroine"). A skinned model
## (assets/models/heroine/heroine.glb, built by art/blender/heroine/build.py) that stands on the
## planet's surface, walks over it, idles, and casts: the staff rises and a streak of light in the
## spell's colour flies from its ember to the target.
##
## API (the M3 contract):
##   setup(data)                  the world she stands on (null: a smooth 400 m sphere, for tests)
##   place(dir, facing)           puts her at a direction from the planet centre, facing a tangent
##   walk_to(dir, hurry) -> arrived  walks there along the ground, turning smoothly; Milestone 7: a brisk
##                                walk (1.5 m/s), a run (4.2 m/s) on trips over RUN_DIST or when `hurry`
##                                (the caster's walk into reach), with phase-matched walk/run cross-fades;
##                                she stops at the shore rather than wade into deep water
##   glide_to(dir) -> bool        Milestone 7's spirit glide: she dissolves into a streak of light, flies low
##                                over the land (GLIDE_HEIGHT up, about 30 m/s, eased) and re-forms there in a
##                                burst of light and leaves; `arrived` at the end. False while casting,
##                                gliding or cooling down (can_glide()). The caster spends GLIDE_COST.
##   play_cast(target, color, opts)  the cast animation; the light leaves the staff and lands on target.
##                                opts (Milestone 6): windup (gather slowed by this factor, 1 = 0.86 s),
##                                power (glyph, flare and streak size), element (SpellDefs.Element: what
##                                the streak sheds), anticipation (false: no glyph and leaf swirl)
##   set_idle_spot(dir)           where she returns to when she has nothing to do
## Extras: signals cast_released(target) (the light leaves the staff, ~0.86 s into the cast) and
## cast_arrived(target) (it lands: start the spell's effect here); set_channeling(on) loops the
## channel pose; `busy` while casting. mote_absorbed(amount): worship motes reach the staff (a soft flare).

signal arrived
signal cast_released(target: Vector3)
signal cast_arrived(target: Vector3)

const MODEL := "res://assets/models/heroine/heroine.glb"
## Ground speeds at animation speed 1 (the clips' strides, art/blender/heroine/hero_rig.py): Milestone 7's
## brisk walk (two 0.70 m steps in 28 frames) and the run (two 1.25 m steps in 18 frames).
const WALK_SPEED := 1.5
const RUN_SPEED := 4.1667
## She runs on trips longer than this (m), or longer than HURRY_DIST when walk_to(..., hurry).
const RUN_DIST := 12.0
const HURRY_DIST := 3.0
const ACCEL := 5.0       # m/s², speeding up
const BRAKE := 3.2       # m/s², the stop she plans for (she can always stop at the target)
const TO_RUN := 2.4      # the clip switches to the run above this speed (m/s) ...
const TO_WALK := 2.0     # ... and back to the walk below this one
const GAIT_BLEND := 0.22
const TURN_RATE := 2.6  # rad/s
const ARRIVE_DIST := 0.3
## Deeper water than this (m below sea level) stops her walk at the shore.
const SEA_STOP := -0.45
const CAST_RELEASE := 0.86
## M7 contract: the spirit glide (double-click). The caster spends GLIDE_COST and calls glide_to().
const GLIDE_COST := 6.0
const GLIDE_COOLDOWN := 4.0
## The glide: cruise speed (m/s, faster on long trips so a flight never takes more than GLIDE_MAX_TIME),
## height over the land or the sea (m), the dissolve before and the re-forming after (s).
const GLIDE_SPEED := 30.0  # (nominal: the peak runs 28-35 m/s by distance, see _glide_route)
const GLIDE_HEIGHT := 3.0
const GLIDE_MAX_TIME := 6.0
const GLIDE_MIN_DIST := 1.5
const DISSOLVE_TIME := 0.5
## The light leaves her this far into the dissolve.
const GLIDE_LAUNCH := 0.6
const REFORM_TIME := 0.75
const GLIDE_COLOR := Color(1.0, 0.72, 0.34)
const CAST_LENGTH := 1.6
## Visual layer of her meshes, so her own ground glow (a decal) doesn't paint her.
const LAYER := 1 << 19
const LOOPS: Array[StringName] = [&"idle", &"walk", &"run", &"channel"]
const R_TEST := 400.0

var data: PlanetData
## Direction toward the sun (unit). Read from the scene's TimeOfDay when there is one; set it yourself
## otherwise (test scenes).
var sun_direction := Vector3(0.3, 0.8, 0.5).normalized()
## Unit direction from the planet centre to her feet, and the way she faces (a unit tangent).
var dir := Vector3.UP
var facing := Vector3.FORWARD
var busy := false

var _state := &"idle"
var _target := Vector3.ZERO
var _notify := false
## Milestone 7 walking: the ground speed now (m/s), whether this trip runs, and which clip plays.
var _speed := 0.0
var _hurry := false
var _run_trip := false
var _gait := &"walk"
var _has_run := false
## A walk_to() during a cast or a glide: she walks after it.
var _walk_after := false
## The spirit glide: phase (&"dissolve", &"fly", &"reform"), its clock, the path, the streak, the cooldown,
## and whether the camera was made to follow her for it.
var _glide_phase := &""
var _glide_t := 0.0
var _glide_path: PackedVector3Array
var _glide_len := 0.0
var _glide_time := 0.0
var _glide_streak: HeroineStreak
var _glide_cool := 0.0
var _glide_cam: Node
var _glide_cam_release := false
var _idle_spot := Vector3.ZERO
var _idle_time := 0.0
var _next_look := 10.0
var _height := 0.0
var _height_ready := false
var _cast_time := -1.0
var _cast_target := Vector3.ZERO
var _cast_color := Color.WHITE
var _released := false
## Milestone 6 anticipation: the gather is slowed by `_windup` (anim speed 1/_windup until the release).
var _windup := 1.0
var _power := 1.0
var _element := -1
var _anticipation: Node3D
var _absorb := 0.0
var _rng := RandomNumberGenerator.new()

var _model: Node3D
var _anim: AnimationPlayer
var _skel: Skeleton3D
var _tip_bone := -1
var _ember_light: OmniLight3D
var _halo: MeshInstance3D
var _halo_mat: ShaderMaterial
var _aura: Decal
var _motes: GPUParticles3D
var _embers: GPUParticles3D
var _embers_mat: ShaderMaterial
var _blink_in := 3.0
var _blink_t := -1.0
var _blink_double := false
var _head_bone := -1
var _eye_local := Vector3.ZERO
var _gaze := Vector2.ZERO
var _saccade := Vector2.ZERO
var _saccade_in := 1.0
var _sky: TimeOfDay
var _sky_search := 0.0


func _ready() -> void:
	_rng.randomize()
	_model = (load(MODEL) as PackedScene).instantiate()
	add_child(_model)
	HeroineLooks.apply(_model, LAYER)
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).extra_cull_margin = 0.6
	_anim = _model.find_children("*", "AnimationPlayer", true, false)[0]
	_skel = _model.find_children("*", "Skeleton3D", true, false)[0]
	_tip_bone = _skel.find_bone("StaffTip")
	_head_bone = _skel.find_bone("Head")
	# Between the eyes, in the head bone's rest frame (model space: Blender's (0, 0.07, 1.589)).
	_eye_local = _skel.get_bone_global_rest(_head_bone).affine_inverse() * Vector3(0.0, 1.589, -0.07)
	for lib_name in _anim.get_animation_library_list():
		var lib := _anim.get_animation_library(lib_name)
		for n in lib.get_animation_list():
			lib.get_animation(n).loop_mode = Animation.LOOP_LINEAR if LOOPS.has(n) else Animation.LOOP_NONE
	_anim.playback_default_blend_time = 0.3
	_anim.animation_finished.connect(_on_animation_finished)
	_has_run = _anim.has_animation(&"run")
	_build_glow()
	_play(&"idle")
	_next_look = _rng.randf_range(7.0, 12.0)


# --- API -------------------------------------------------------------------------------------

func setup(planet: PlanetData) -> void:
	data = planet
	_height_ready = false


func place(at_dir: Vector3, face: Vector3) -> void:
	_cancel_glide()
	dir = at_dir.normalized()
	facing = _tangent(face)
	_height_ready = false
	busy = false
	_speed = 0.0
	_walk_after = false
	_cast_time = -1.0
	if _anim:
		_anim.speed_scale = 1.0
	HeroineLooks.set_all(&"pulse", 0.0)
	_state = &"idle"
	_idle_time = 0.0
	_play(&"idle")
	_update_transform(0.0)


## Walks to `to_dir` (emits `arrived` there). M7: she runs on trips longer than RUN_DIST, or longer than
## HURRY_DIST when `hurry` is set (the caster walking her into reach). A target out in deep water becomes
## the shore on the way to it.
func walk_to(to_dir: Vector3, hurry := false) -> void:
	_target = _shore_stop(dir, to_dir.normalized())
	_notify = true
	_hurry = hurry
	if busy or _state == &"glide":
		_walk_after = true
		return  # starts walking after the cast or the glide
	_start_walk()


## M7: she dissolves into a streak of light, flies low over the land to `to_dir` and re-forms there,
## emitting `arrived`. False (and nothing happens) when she can't: casting, already gliding, cooling down,
## or already standing there. A target in deep water lands her on the nearest shore before it.
func glide_to(to_dir: Vector3) -> bool:
	if not can_glide():
		return false
	var to := _landing(to_dir.normalized())
	if _arc_to(to) < GLIDE_MIN_DIST:
		return false
	_start_glide(to)
	return true


## True when glide_to() would work: not casting, not gliding, not cooling down (GLIDE_COOLDOWN after the last).
func can_glide() -> bool:
	return not busy and _state != &"glide" and _state != &"cast" and _glide_cool <= 0.0


## Seconds until she can glide again (0 = ready), for the UI.
func glide_cooldown_left() -> float:
	return maxf(_glide_cool, 0.0)


func is_moving() -> bool:
	return _state == &"walk" or _state == &"glide"


## True while she runs (the run clip plays).
func is_running() -> bool:
	return _state == &"walk" and _gait == &"run"


func play_cast(target: Vector3, color: Color, opts := {}) -> void:
	busy = true
	_cast_target = target
	_cast_color = color
	_cast_time = 0.0
	_released = false
	_state = &"cast"
	_windup = clampf(float(opts.get("windup", 1.0)), 0.5, 3.0)
	_power = float(opts.get("power", 1.0))
	_element = int(opts.get("element", -1))
	_anim.play(&"cast", 0.2)
	_anim.speed_scale = 1.0 / _windup
	HeroineLooks.set_all(&"spell_color", color)
	# Anticipation: a glyph of light opens under her, leaves and light swirl up, motes gather in the staff.
	if bool(opts.get("anticipation", true)):
		var parent := get_parent() if get_parent() else self
		_anticipation = SpellFx.anticipation(parent, global_position, dir, color, CAST_RELEASE * _windup, self, _power)


## Worship motes reached the staff: the ember flares softly (WorshipMotes calls this).
func mote_absorbed(amount: float) -> void:
	_absorb = minf(_absorb + 0.25 + amount * 0.1, 1.5)


func set_idle_spot(spot_dir: Vector3) -> void:
	_idle_spot = spot_dir.normalized()
	if _state == &"idle" and _arc_to(_idle_spot) > 1.5:
		_target = _idle_spot
		_notify = false
		_hurry = false
		_start_walk()


## Loops the channelling pose (a spell held open); `false` returns to idle.
func set_channeling(on: bool) -> void:
	if on:
		_state = &"channel"
		_play(&"channel")
	elif _state == &"channel":
		_state = &"idle"
		_play(&"idle")


## M8 integration: poses her by someone else's clock (the opening's waking): `clip` held at `at` seconds, until
## release_clip(). False if the model has no such clip.
func hold_clip(clip: StringName, at: float) -> bool:
	if _anim == null or not _anim.has_animation(clip):
		return false
	if _state != &"held" or _anim.assigned_animation != clip:
		_state = &"held"
		_anim.play(clip, 0.0)
		_anim.pause()
	_anim.seek(at, true)
	return true


## Back to standing idle (with a soft blend) after hold_clip().
func release_clip(blend := 0.8) -> void:
	if _state != &"held":
		return
	_state = &"idle"
	_anim.play(&"idle", blend)


## World position of the staff's ember (where cast light starts).
func staff_tip() -> Vector3:
	if _tip_bone < 0:
		return global_position + global_basis.y * 1.9
	return (_skel.global_transform * _skel.get_bone_global_pose(_tip_bone)).origin


# --- Behaviour ---------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _glide_cool > 0.0:
		_glide_cool -= delta
	match _state:
		&"walk":
			_walk(delta)
		&"cast":
			_cast(delta)
		&"idle":
			_idle(delta)
		&"glide":
			_glide(delta)
	_update_transform(delta)
	_update_glow(delta)
	_update_blink(delta)
	_update_gaze(delta)


func _start_walk() -> void:
	_walk_after = false
	var dist := _arc_to(_target)
	if dist < ARRIVE_DIST:
		_finish_walk()
		return
	_run_trip = dist > RUN_DIST or (_hurry and dist > HURRY_DIST)
	if _state != &"walk":
		_speed = 0.0
		_gait = &"walk"
		_state = &"walk"
		_play(&"walk", 0.35)


func _walk(delta: float) -> void:
	var t := _tangent(_target - dir)
	var dist := _arc_to(_target)
	# Turn toward the target first (in place when it's behind her); running, she swings round wider.
	var run_k := clampf((_speed - WALK_SPEED) / (RUN_SPEED - WALK_SPEED), 0.0, 1.0)
	facing = _turn(facing, t, TURN_RATE * lerpf(1.0, 0.7, run_k) * delta)
	var align := clampf(facing.dot(t), 0.0, 1.0)
	# The speed she wants: her gait's, held back while she turns, and never more than lets her stop at
	# the target with BRAKE (so a run eases into a walk and a walk into a stop).
	var cruise := WALK_SPEED
	if _run_trip:
		cruise = RUN_SPEED if _has_run else WALK_SPEED * 1.4
	var stop_cap := sqrt(2.0 * BRAKE * maxf(dist - ARRIVE_DIST * 0.35, 0.0)) + 0.15
	var goal := minf(cruise * align * align, stop_cap)
	_speed = move_toward(_speed, goal, (ACCEL if goal > _speed else BRAKE * 1.6) * delta)
	# Walk <-> run: the clips cross-fade at the same point of the stride (both strike right at 0).
	if _gait == &"walk" and _has_run and _speed > TO_RUN:
		_switch_gait(&"run")
	elif _gait == &"run" and _speed < TO_WALK:
		_switch_gait(&"walk")
	if _gait == &"run":
		_anim.speed_scale = clampf(_speed / RUN_SPEED, 0.6, 1.25)
	else:
		_anim.speed_scale = clampf(_speed / WALK_SPEED, 0.55, 1.7)
	var step := minf(_speed * delta, dist)
	var next := (dir + facing * step / _radius()).normalized()
	# The shore: she doesn't wade from the land into deep water (a path that dips into a bay on the way).
	if data and data.is_ready():
		var ahead := data.height_at((dir + facing * 0.7 / _radius()).normalized())
		if ahead < SEA_STOP and ahead < data.height_at(dir) and dist > 1.0:
			_finish_walk()
			return
	dir = next
	facing = _tangent(facing)
	if dist - step <= ARRIVE_DIST * 0.5 or dist < 0.05:
		_finish_walk()


func _switch_gait(to: StringName) -> void:
	var length := _anim.current_animation_length
	var ph := _anim.current_animation_position / length if length > 0.0 else 0.0
	_gait = to
	_anim.play(to, GAIT_BLEND)
	_anim.seek(fposmod(ph, 1.0) * _anim.current_animation_length, true)


func _finish_walk() -> void:
	_anim.speed_scale = 1.0
	_speed = 0.0
	_gait = &"walk"
	_state = &"idle"
	_idle_time = 0.0
	_play(&"idle", 0.4)
	if _notify:
		_notify = false
		arrived.emit()


func _cast(delta: float) -> void:
	# The gather (up to the release) runs slowed by the wind-up; the rest at normal speed.
	_cast_time += delta / _windup if _cast_time < CAST_RELEASE else delta
	if _cast_time >= CAST_RELEASE and _anim.speed_scale != 1.0:
		_anim.speed_scale = 1.0
	# Turn to face the target during the gather.
	var t := _tangent(_cast_target - global_position)
	if _cast_time < 0.7:
		facing = _turn(facing, t, TURN_RATE * 1.6 * delta)
	# The ember swells as the staff rises, flares at the release, then settles.
	var pulse := smoothstep(0.2, CAST_RELEASE, _cast_time) * (2.0 + _power) * exp(-maxf(_cast_time - CAST_RELEASE, 0.0) * 3.0)
	HeroineLooks.set_all(&"pulse", pulse)
	if not _released and _cast_time >= CAST_RELEASE:
		_released = true
		var from := staff_tip()
		var parent := get_parent() if get_parent() else self
		var s := HeroineStreak.launch(parent, from, _cast_target, _cast_color, _power, _element)
		s.arrived.connect(func(at: Vector3) -> void: cast_arrived.emit(at))
		cast_released.emit(_cast_target)
	if _cast_time >= CAST_LENGTH + 0.1:
		_end_cast()


func _end_cast() -> void:
	busy = false
	_cast_time = -1.0
	_anim.speed_scale = 1.0
	HeroineLooks.set_all(&"pulse", 0.0)
	_state = &"idle"
	_idle_time = 0.0
	if _notify or _walk_after:
		_start_walk()  # a walk_to() that came in during the cast (emits `arrived` if already there)
	else:
		_play(&"idle", 0.4)


func _idle(delta: float) -> void:
	_idle_time += delta
	if _idle_spot != Vector3.ZERO and _idle_time > 4.0 and _arc_to(_idle_spot) > 1.5:
		_target = _idle_spot
		_notify = false
		_hurry = false
		_start_walk()
		return
	if _idle_time > _next_look and _anim.current_animation == &"idle":
		_anim.play(&"look", 0.6)
		_idle_time = 0.0
		_next_look = _rng.randf_range(9.0, 16.0)


func _on_animation_finished(anim_name: StringName) -> void:
	if anim_name == &"look" and _state == &"idle":
		_play(&"idle", 0.6)
	elif anim_name == &"cast" and _state == &"cast":
		_end_cast()


func _play(anim_name: StringName, blend := -1.0) -> void:
	if _anim and _anim.current_animation != anim_name:
		_anim.play(anim_name, blend)


# --- The spirit glide (Milestone 7) --------------------------------------------------------------

func _start_glide(to: Vector3) -> void:
	_state = &"glide"
	busy = true
	_glide_phase = &"dissolve"
	_glide_t = 0.0
	_glide_streak = null
	_target = to
	_notify = true
	_walk_after = false
	_speed = 0.0
	_anim.speed_scale = 1.0
	_play(&"channel", 0.25)
	_glide_path = _glide_route(dir, to)
	_follow_camera()
	var parent := get_parent() if get_parent() else self
	HeroineStreak.puff(parent, global_position, dir, GLIDE_COLOR, false)
	Sfx.play(&"liora_glide")


func _glide(delta: float) -> void:
	_glide_t += delta
	match _glide_phase:
		&"dissolve":
			# She lifts the staff, glows and comes apart from the feet up; the light leaves halfway.
			var k := clampf(_glide_t / DISSOLVE_TIME, 0.0, 1.0)
			facing = _turn(facing, _tangent(_target - dir), TURN_RATE * 2.0 * delta)
			HeroineLooks.set_all(&"dissolve", smoothstep(0.0, 1.0, k))
			HeroineLooks.set_all(&"pulse", 2.5 * k)
			if _glide_streak == null and _glide_t >= DISSOLVE_TIME * GLIDE_LAUNCH:
				var parent := get_parent() if get_parent() else self
				_glide_streak = HeroineStreak.glide(parent, _glide_path, GLIDE_COLOR, _glide_time)
				_glide_streak.arrived.connect(_on_glide_landed)
			if k >= 1.0:
				_glide_phase = &"fly"
				_show_body(false)
		&"fly":
			# Her place follows the light's head over the land (the camera and the locator follow her).
			if is_instance_valid(_glide_streak):
				var d := _glide_streak.head_position().normalized()
				var fwd := _tangent(d - dir)
				if dir.angle_to(d) > 1e-6:
					facing = fwd
				dir = d
				facing = _tangent(facing)
			else:
				_on_glide_landed(_target * _radius())
		&"reform":
			var k := clampf(_glide_t / REFORM_TIME, 0.0, 1.0)
			HeroineLooks.set_all(&"dissolve", 1.0 - smoothstep(0.0, 1.0, k))
			HeroineLooks.set_all(&"pulse", 2.5 * (1.0 - k))
			if _glide_t > REFORM_TIME * 0.5:
				_play(&"idle", 0.6)
			if k >= 1.0:
				_end_glide()


## The light reached the spot: she re-forms there, out of a soft burst of light and leaves.
func _on_glide_landed(_at: Vector3) -> void:
	if _state != &"glide" or _glide_phase == &"reform":
		return
	dir = _target
	facing = _tangent(facing)
	_glide_phase = &"reform"
	_glide_t = 0.0
	_show_body(true)
	HeroineLooks.set_all(&"dissolve", 1.0)
	_anim.play(&"channel", 0.0)
	_update_transform(0.0)
	var parent := get_parent() if get_parent() else self
	HeroineStreak.puff(parent, global_position, dir, GLIDE_COLOR, true)
	Sfx.play(&"liora_reform", global_position)


func _end_glide() -> void:
	HeroineLooks.set_all(&"dissolve", 0.0)
	HeroineLooks.set_all(&"pulse", 0.0)
	busy = false
	_glide_phase = &""
	_glide_streak = null
	_glide_cool = GLIDE_COOLDOWN
	_state = &"idle"
	_idle_time = 0.0
	_release_camera()
	if _walk_after:
		_start_walk()  # a walk_to() that came in during the glide (emits `arrived` at its end)
	else:
		_play(&"idle", 0.5)
		if _notify:
			_notify = false
			arrived.emit()


## A place() during a glide (a load, the mission) ends it at once.
func _cancel_glide() -> void:
	if _state != &"glide":
		return
	if is_instance_valid(_glide_streak):
		_glide_streak.queue_free()
	_glide_streak = null
	_glide_phase = &""
	HeroineLooks.set_all(&"dissolve", 0.0)
	_show_body(true)
	_release_camera()
	_notify = false


func _show_body(on: bool) -> void:
	_model.visible = on
	_halo.visible = on
	_aura.visible = on
	_motes.visible = on
	_embers.visible = on
	_ember_light.visible = on


## The flight line: along the great circle, GLIDE_HEIGHT over the land (or the sea's surface), smoothed into
## calm swells and never lower than 1.6 m over a bump; it leaves from her chest and comes down to the spot.
## Also sets the flight's length and time (eased: GLIDE_SPEED at cruise, at most GLIDE_MAX_TIME).
func _glide_route(from: Vector3, to: Vector3) -> PackedVector3Array:
	var r := data.radius if data else R_TEST
	var ang := from.angle_to(to)
	var dist := ang * r
	var axis := from.cross(to)
	if axis.length_squared() < 1e-14:
		axis = from.cross(Vector3.RIGHT if absf(from.x) < 0.9 else Vector3.FORWARD)
	axis = axis.normalized()
	var n := clampi(int(dist / 1.0), 12, 600)
	var step := dist / n
	var ground := PackedFloat32Array()
	var dirs: Array[Vector3] = []
	for i in n + 1:
		var d := from.rotated(axis, ang * i / n).normalized()
		dirs.append(d)
		ground.append(maxf(_ground_height(d), 0.0))
	# Smooth (a forward and a backward exponential pass over ~8 m), then keep clear of the bumps.
	var h := PackedFloat32Array()
	h.resize(n + 1)
	var a := exp(-step / 8.0)
	var acc := ground[0] + GLIDE_HEIGHT
	for i in n + 1:
		acc = lerpf(ground[i] + GLIDE_HEIGHT, acc, a)
		h[i] = acc
	acc = h[n]
	for i in range(n, -1, -1):
		acc = lerpf(h[i], acc, a)
		h[i] = maxf(acc, ground[i] + 1.6)
	# Leave from her chest, come down to the spot (over the first and last ~6 m).
	var ends := minf(6.0, dist * 0.3)
	var pts := PackedVector3Array()
	for i in n + 1:
		var s := i * step
		var k0 := smoothstep(0.0, ends, s)
		var k1 := smoothstep(0.0, ends, dist - s)
		var hh := lerpf(ground[i] + 1.1, h[i], k0)
		hh = lerpf(ground[i] + 0.8, hh, k1)
		pts.append(dirs[i] * (r + hh))
	_glide_len = 0.0
	for i in range(1, pts.size()):
		_glide_len += pts[i].distance_to(pts[i - 1])
	var cruise := clampf(_glide_len / 2.2, 28.0, 35.0)  # the peak speed; the eased flight averages 3/4 of it
	_glide_time = clampf(_glide_len / (cruise * 0.75), 0.55, GLIDE_MAX_TIME)
	return pts


## If the camera follows her (F) or looks at her from nearby, it follows the glide (and lets go after,
## if it wasn't following before).
func _follow_camera() -> void:
	_glide_cam = null
	_glide_cam_release = false
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null or not cam.has_method(&"follow") or not cam.has_method(&"is_following") or cam.get(&"hero") != self:
		return
	var following: bool = cam.call(&"is_following")
	var near := false
	var f: Variant = cam.get(&"focus")
	var alt: Variant = cam.get(&"altitude")
	if f is Vector3 and (alt is float or alt is int):
		near = float(alt) < 220.0 and (f as Vector3).angle_to(dir) * _radius() < maxf(35.0, float(alt) * 0.9)
	if following or near:
		_glide_cam = cam
		_glide_cam_release = not following
		if not following:
			cam.call(&"follow")


func _release_camera() -> void:
	if _glide_cam_release and is_instance_valid(_glide_cam) and _glide_cam.call(&"is_following"):
		_glide_cam.call(&"stop_follow")
	_glide_cam = null
	_glide_cam_release = false


## The last dry point before deep water on the way from `from` to `to` (or `to` itself). Starting out in the
## water, she may wade on until she reaches land.
func _shore_stop(from: Vector3, to: Vector3) -> Vector3:
	if data == null or not data.is_ready():
		return to
	var ang := from.angle_to(to)
	var dist := ang * data.radius
	var axis := from.cross(to)
	if dist < 0.5 or axis.length_squared() < 1e-14:
		return to
	axis = axis.normalized()
	var wet := data.height_at(from) < SEA_STOP
	var steps := int(ceil(dist / 0.8))
	var last := from
	for i in range(1, steps + 1):
		var d := from.rotated(axis, ang * float(i) / steps).normalized()
		var deep := data.height_at(d) < SEA_STOP
		if deep and not wet:
			return last
		wet = wet and deep
		last = d
	return to


## Where a glide to `to` comes down: `to`, or the nearest dry land before it when it lies in deep water.
func _landing(to: Vector3) -> Vector3:
	if data == null or not data.is_ready() or data.height_at(to) >= SEA_STOP:
		return to
	var ang := to.angle_to(dir)
	var axis := to.cross(dir)
	if axis.length_squared() < 1e-14:
		return dir
	axis = axis.normalized()
	var steps := int(ceil(ang * data.radius / 0.8))
	for i in range(1, steps + 1):
		var d := to.rotated(axis, ang * float(i) / steps).normalized()
		if data.height_at(d) >= SEA_STOP + 0.25:
			return d
	return dir


# --- Placement on the planet ---------------------------------------------------------------------

func _radius() -> float:
	return (data.radius if data else R_TEST) + _height


func _ground_height(d: Vector3) -> float:
	if data and data.is_ready():
		return maxf(data.height_at(d), -0.3)
	return 0.0


func _update_transform(delta: float) -> void:
	var h := _ground_height(dir)
	if not _height_ready:
		_height = h
		_height_ready = true
	else:
		# Smooth over the terrain's facets so she doesn't jitter, but never sink.
		_height = maxf(lerpf(_height, h, 1.0 - exp(-delta * 10.0)), h - 0.04)
	var up := dir
	var f := _tangent(facing)
	var pos := up * ((data.radius if data else R_TEST) + _height)
	global_transform = Transform3D(Basis.looking_at(f, up), pos)


func _tangent(v: Vector3) -> Vector3:
	var t := v - dir * v.dot(dir)
	if t.length_squared() < 1e-10:
		t = dir.cross(Vector3.RIGHT if absf(dir.x) < 0.9 else Vector3.FORWARD)
	return t.normalized()


func _turn(from: Vector3, to: Vector3, max_angle: float) -> Vector3:
	var a := from.signed_angle_to(to, dir)
	return from.rotated(dir, clampf(a, -max_angle, max_angle)).normalized()


func _arc_to(d: Vector3) -> float:
	return dir.angle_to(d.normalized()) * _radius()


# --- Glow: the ember's light, its halo and the soft light on the ground --------------------------

func _build_glow() -> void:
	_ember_light = OmniLight3D.new()
	_ember_light.light_color = Color(1.0, 0.62, 0.3)
	_ember_light.omni_range = 5.5
	_ember_light.omni_attenuation = 1.4
	_ember_light.shadow_enabled = false
	_ember_light.light_energy = 0.6
	add_child(_ember_light)
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = preload("res://shaders/heroine/heroine_halo.gdshader")
	_halo_mat.set_shader_parameter("tex", load("res://assets/fx/soft_glow.png"))
	_halo_mat.set_shader_parameter("color", Color(1.0, 0.58, 0.22))
	_halo_mat.set_shader_parameter("size", 0.32)
	_halo_mat.set_shader_parameter("min_pixels", 5.0)
	_halo_mat.set_shader_parameter("near_fade", 6.0)
	_halo = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.material = _halo_mat
	_halo.mesh = q
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halo.extra_cull_margin = 2.0
	add_child(_halo)
	_aura = Decal.new()
	_aura.texture_emission = load("res://assets/textures/heroine/aura.png")
	_aura.texture_albedo = _aura.texture_emission
	_aura.albedo_mix = 0.0
	_aura.size = Vector3(3.6, 3.0, 3.6)
	_aura.upper_fade = 0.3
	_aura.lower_fade = 0.3
	_aura.cull_mask = 0xFFFFF & ~LAYER
	_aura.modulate = Color(1.0, 0.9, 0.65)
	add_child(_aura)
	_motes = _make_motes()
	add_child(_motes)
	_embers = _make_embers()
	add_child(_embers)


func _make_motes() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = 0.7
	pm.emission_ring_inner_radius = 0.2
	pm.emission_ring_height = 0.3
	pm.direction = Vector3.UP
	pm.spread = 25.0
	pm.initial_velocity_min = 0.12
	pm.initial_velocity_max = 0.35
	pm.gravity = Vector3.ZERO
	pm.tangential_accel_min = 0.05
	pm.tangential_accel_max = 0.15
	pm.damping_min = 0.02
	pm.damping_max = 0.06
	pm.scale_min = 0.018  # M8: smaller and softer by day (they read as white stars around her)
	pm.scale_max = 0.038
	pm.anim_offset_max = 1.0
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.2, 0.7, 1.0])
	g.colors = PackedColorArray([Color(1, 0.9, 0.5, 0.0), Color(1.0, 0.85, 0.45, 1.0), Color(0.7, 0.95, 0.45, 0.7), Color(0.6, 0.9, 0.4, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var p := GPUParticles3D.new()
	p.amount = 22
	p.lifetime = 4.0
	p.preprocess = 4.0
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.visibility_aabb = AABB(Vector3(-4, -1, -4), Vector3(8, 6, 8))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/fx/fx_glow.gdshader")
	m.set_shader_parameter("tex", load("res://assets/fx/sparkle.png"))
	m.set_shader_parameter("energy", 1.3)
	m.set_shader_parameter("min_pixels", 1.3)
	m.set_shader_parameter("soft_distance", 0.05)
	m.set_shader_parameter("near_fade", 2.0)  # M8 integration: no big blobs in front of a close camera
	var quad := QuadMesh.new()
	quad.material = m
	p.draw_pass_1 = quad
	p.emitting = true
	return p


## A few tiny embers drifting up from the staff's crystal, like sparks from a banked fire.
func _make_embers() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.035
	pm.direction = Vector3.UP
	pm.spread = 35.0
	pm.initial_velocity_min = 0.04
	pm.initial_velocity_max = 0.16
	pm.gravity = Vector3(0.0, 0.05, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 1.6
	pm.turbulence_influence_min = 0.03
	pm.turbulence_influence_max = 0.08
	pm.damping_min = 0.02
	pm.damping_max = 0.05
	pm.scale_min = 0.006
	pm.scale_max = 0.014
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.12, 0.6, 1.0])
	g.colors = PackedColorArray([Color(1.0, 0.85, 0.5, 0.0), Color(1.0, 0.7, 0.3, 1.0), Color(1.0, 0.42, 0.12, 0.7), Color(0.8, 0.2, 0.05, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var p := GPUParticles3D.new()
	p.amount = 9
	p.lifetime = 2.6
	p.preprocess = 2.6
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.visibility_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 3, 2))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_embers_mat = ShaderMaterial.new()
	_embers_mat.shader = preload("res://shaders/fx/fx_glow.gdshader")
	_embers_mat.set_shader_parameter("tex", load("res://assets/fx/sparkle.png"))
	_embers_mat.set_shader_parameter("energy", 3.0)
	_embers_mat.set_shader_parameter("min_pixels", 1.0)
	_embers_mat.set_shader_parameter("soft_distance", 0.02)
	var quad := QuadMesh.new()
	quad.material = _embers_mat
	p.draw_pass_1 = quad
	p.emitting = true
	return p


## Her eyes find the camera when it is close and in front of her (portraits, the cinematic), with
## small saccades; otherwise they rest straight ahead. Drawn by the eye shader (`gaze`).
func _update_gaze(delta: float) -> void:
	var want := Vector2.ZERO
	var cam := get_viewport().get_camera_3d()
	if cam and _head_bone >= 0:
		var head := _skel.global_transform * _skel.get_bone_global_pose(_head_bone)
		var rest := _skel.get_bone_global_rest(_head_bone)
		# The head's frame in model terms: x = her right, y = up, -z = forward.
		var basis := (head.basis * rest.basis.inverse()).orthonormalized()
		var eye := head * _eye_local
		var to_cam := cam.global_position - eye
		var d := to_cam.length()
		var g := basis.inverse() * (to_cam / maxf(d, 1e-4))
		var yaw := atan2(g.x, -g.z)
		var pitch := atan2(g.y, Vector2(g.x, g.z).length())
		var on := (1.0 - smoothstep(4.0, 9.0, d)) * (1.0 - smoothstep(0.9, 1.3, absf(yaw)))
		want = Vector2(clampf(yaw, -0.22, 0.22), clampf(pitch, -0.12, 0.12)) * on
	_saccade_in -= delta
	if _saccade_in <= 0.0:
		_saccade_in = _rng.randf_range(0.6, 2.6)
		_saccade = Vector2(_rng.randf_range(-0.03, 0.03), _rng.randf_range(-0.02, 0.02))
	_gaze = _gaze.lerp(want + _saccade, 1.0 - exp(-delta * 14.0))
	var eye_mat := HeroineLooks.materials()["eye"] as ShaderMaterial
	eye_mat.set_shader_parameter(&"gaze", Vector2(sin(_gaze.x), -sin(_gaze.y)) * 0.572)


## Blinks every few seconds (now and then twice), drawn by the eye shader.
func _update_blink(delta: float) -> void:
	var eye := HeroineLooks.materials()["eye"] as ShaderMaterial
	if _blink_t < 0.0:
		_blink_in -= delta
		if _blink_in <= 0.0:
			_blink_t = 0.0
			_blink_double = _rng.randf() < 0.18
		return
	_blink_t += delta
	# Shut fast (0.07 s), open a little slower (0.12 s).
	var b := clampf(_blink_t / 0.07, 0.0, 1.0) if _blink_t < 0.07 else 1.0 - clampf((_blink_t - 0.07) / 0.12, 0.0, 1.0)
	eye.set_shader_parameter(&"blink", b * b * (3.0 - 2.0 * b))
	if _blink_t >= 0.19:
		eye.set_shader_parameter(&"blink", 0.0)
		_blink_t = -1.0
		_blink_in = 0.12 if _blink_double else _rng.randf_range(2.5, 6.0)
		_blink_double = false


func _sun() -> Vector3:
	if _sky == null and Time.get_ticks_msec() * 0.001 > _sky_search:
		_sky_search = Time.get_ticks_msec() * 0.001 + 2.0
		for n in get_tree().root.find_children("*", "Node3D", true, false):
			if n is TimeOfDay:
				_sky = n
				break
	return _sky.sun_dir if is_instance_valid(_sky) else sun_direction


func _update_glow(delta: float) -> void:
	var tip := staff_tip()
	var day := smoothstep(-0.12, 0.3, dir.dot(_sun()))
	var pulse := 0.0
	if _cast_time >= 0.0:
		pulse = smoothstep(0.2, CAST_RELEASE, _cast_time) * (1.0 + 0.5 * (_power - 1.0)) \
				* exp(-maxf(_cast_time - CAST_RELEASE, 0.0) * 3.0)
	_absorb = maxf(_absorb - delta * (_absorb * 3.0 + 0.1), 0.0)
	pulse += _absorb * 0.5
	# From the god's-eye view she must stay findable: further away, the ground glow widens and
	# brightens and the ember's halo grows, so she reads as a soft warm light on the land. Close
	# up both stay subtle.
	var cam := get_viewport().get_camera_3d()
	var cd := cam.global_position.distance_to(global_position) if cam else 10.0
	var far := smoothstep(14.0, 130.0, cd)
	_ember_light.global_position = tip
	_ember_light.light_energy = lerpf(1.5, 0.45, day) * (1.0 + pulse * 3.0)
	if _cast_time >= 0.0 and pulse > 0.0:
		_ember_light.light_color = Color(1.0, 0.62, 0.3).lerp(_cast_color, minf(pulse, 1.0) * 0.7)
	elif _absorb > 0.0:
		_ember_light.light_color = Color(1.0, 0.62, 0.3).lerp(Color(1.0, 0.85, 0.5), minf(_absorb, 1.0))
	else:
		_ember_light.light_color = Color(1.0, 0.62, 0.3)
	_halo.global_position = tip
	_embers.global_position = tip
	_embers_mat.set_shader_parameter("energy", lerpf(4.0, 1.6, day) * (1.0 + pulse * 2.0))
	_halo_mat.set_shader_parameter("energy", lerpf(2.2, 0.9, day) * (1.0 + pulse * 2.5) * (1.0 + far * 2.0))
	_halo_mat.set_shader_parameter("min_pixels", lerpf(5.0, 10.0, far))
	# (M8 integration: the warm aura is a full pool of light, not thin tendrils: much lower energies.)
	var near_e := lerpf(0.3, 0.03, day)
	var far_e := lerpf(0.7, 0.55, day)
	_aura.emission_energy = lerpf(near_e, far_e, far)
	var size := lerpf(3.6, 11.0, far)
	_aura.size = Vector3(size, 3.0 + far * 3.0, size)
	HeroineLooks.set_all(&"ember_pos", Vector4(tip.x, tip.y, tip.z, lerpf(0.2, 0.05, day) * (1.0 + pulse * 2.0)))  # M8: softer on her face at night
