extends Node3D
## Camera over the poles (headless): the view used to flip from orbit. Drives PlanetCamera on a flat
## stand-in planet across the north pole, by keys (WASD) and by dragging, at orbit height and low, and checks
## that the view never jumps between frames and that a drag keeps going the same way past the pole.
##   godot --headless res://scenes/dev/camera_pole_test.tscn
## Prints PASS/FAIL and quits.

const DT := 1.0 / 60.0
## Most the view may turn in one frame beyond the focus's own travel (the view rides the globe round).
const SLACK_DEG := 0.5

var _fails := 0


func _ready() -> void:
	var data := PlanetData.new()
	var flat := PackedFloat32Array()
	flat.resize(PlanetData.FACE_SIZE * PlanetData.FACE_SIZE)
	for f in 6:
		data._heights.append(flat)
	var cam := PlanetCamera.new()
	cam.data = data
	add_child(cam)
	_old_way()
	for alt in [2000.0, 300.0, 40.0]:
		for head in [0.0, 1.3, -2.4]:
			_keys_over_pole(cam, alt, head)
			_drag_over_pole(cam, alt, head)
	print("camera_pole_test: %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit(1 if _fails else 0)


## Holds W from the equator, over the north pole, and down the other side.
func _keys_over_pole(cam: PlanetCamera, alt: float, head: float) -> void:
	var start := Vector3(0.0, 0.0, 1.0).rotated(Vector3.UP, head * 0.7)
	cam.look_from(start, alt, head)
	cam.snap()
	# Point the view north first (heading 0 from geographic north), as a player would before holding W.
	cam.look_from(start, alt, 0.0)
	cam.snap()
	var worst := 0.0
	var prev := cam.global_transform.basis
	var prev_focus := cam.focus
	var reached := false
	var frames := int(clampf(2.4 / ((alt * 0.9 + 12.0) / 400.0 * DT), 300.0, 6000.0))
	for i in frames:
		# W moves the goal along the view's forward: emulate it through the camera's own frame.
		var b := cam._frame(cam._focus_goal, cam._goal_ref(), cam._heading_goal)
		var speed := (alt * 0.9 + 12.0) / 400.0
		cam._focus_goal = (cam._focus_goal - b.z * speed * DT).normalized()
		cam._process(DT)
		var now := cam.global_transform.basis
		var turn := rad_to_deg(prev.get_rotation_quaternion().angle_to(now.get_rotation_quaternion()))
		worst = maxf(worst, turn - rad_to_deg(prev_focus.angle_to(cam.focus)))
		prev = now
		prev_focus = cam.focus
		if cam.focus.y > 0.999:
			reached = true
	# Past the pole: on the far side of it from where we started.
	var flat_start := Vector3(start.x, 0.0, start.z).normalized()
	var flat_end := Vector3(cam.focus.x, 0.0, cam.focus.z).normalized()
	_check(reached, "keys alt %d head %.1f: reached the pole" % [alt, head])
	_check(worst < SLACK_DEG, "keys alt %d head %.1f: turn beyond travel, worst %.2f deg/frame" % [alt, head, worst])
	_check(flat_start.dot(flat_end) < -0.9 and cam.focus.y < 0.99, "keys alt %d head %.1f: went on past the pole (y %.2f)" % [alt, head, cam.focus.y])


## Drags the globe downward (the view travels "up" the screen) from the equator across the pole.
func _drag_over_pole(cam: PlanetCamera, alt: float, head: float) -> void:
	var start := Vector3(0.0, 0.0, 1.0).rotated(Vector3.UP, -head * 0.5)
	cam.look_from(start, alt, 0.0)
	cam.snap()
	var worst := 0.0
	var reversals := 0
	var prev := cam.global_transform.basis
	var prev_focus := cam.focus
	var prev_step := Vector3.ZERO
	var max_y := -1.0
	var px := clampf(2000.0 / alt, 6.0, 40.0)
	for i in 1200:
		var before := cam._focus_goal
		cam._pan_by(Vector2(0.0, px))
		var step := cam._focus_goal - before
		if prev_step != Vector3.ZERO and step.length() > 1e-7 and prev_step.normalized().dot(step.normalized()) < 0.5:
			reversals += 1
		prev_step = step
		cam._process(DT)
		var now := cam.global_transform.basis
		var turn := rad_to_deg(prev.get_rotation_quaternion().angle_to(now.get_rotation_quaternion()))
		worst = maxf(worst, turn - rad_to_deg(prev_focus.angle_to(cam.focus)))
		prev = now
		prev_focus = cam.focus
		max_y = maxf(max_y, cam.focus.y)
		if max_y > 0.999 and cam.focus.y < 0.5:
			break
	_check(max_y > 0.99, "drag alt %d head %.1f: reached the pole (max y %.3f)" % [alt, head, max_y])
	_check(reversals == 0, "drag alt %d head %.1f: the drag never turned back (%d reversals)" % [alt, head, reversals])
	_check(worst < SLACK_DEG, "drag alt %d head %.1f: turn beyond travel, worst %.2f deg/frame" % [alt, head, worst])


## For the record: the M6 frame (heading from the world's north, rebuilt every frame). Holding W toward the
## pole, "forward" turns back on itself once past it, so the view bounces and spins there.
func _old_way() -> void:
	var goal := Vector3(0.0, 0.0, 1.0)
	var max_y := -1.0
	var bounces := 0
	var prev_step := Vector3.ZERO
	for i in 3000:
		var b := PlanetCamera._tangent_basis(goal, 0.0)
		var before := goal
		goal = (goal - b.z * 0.004).normalized()
		var step := goal - before
		if prev_step != Vector3.ZERO and prev_step.normalized().dot(step.normalized()) < 0.0:
			bounces += 1
		prev_step = step
		max_y = maxf(max_y, goal.y)
	print("  (M6 frame, for comparison: holding W reaches y %.3f, ends at y %.3f, turns back %d times)" % [max_y, goal.y, bounces])


func _check(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1
