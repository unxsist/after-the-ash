class_name PlanetCamera
extends Camera3D
## One continuous camera from just above the ground to orbit. It looks at a point on the planet
## (`focus`, a direction from the center) from `altitude` meters above it. Close to the ground it
## tilts up toward the curving horizon; far away it looks straight down at the globe.
##
## Mouse: left- or middle-drag moves across the world (the ground follows the cursor), right-drag turns
##   and tilts, the wheel (or a pinch) descends and rises. A drag released in motion glides on and
##   slows down. Clicks stay free for walking and casting: a drag only starts past DRAG_SLOP pixels.
##   Double-click Liora to follow her.
## Keys: WASD/arrows move, Q/E turn, Z/X (or Page Up/Down) tilt, F follows Liora (again: stop),
##   Home jumps to her. With GameSettings.edge_pan, the cursor at the window's edge moves the view.
## Shake: `shake(strength, duration)` (spells, quakes; strength about 0.3 for a tremor, 2 for a blast).

const MIN_ALTITUDE := 6.0
const MAX_ALTITUDE := 2400.0
## Pixels the cursor must travel with a button down before it counts as a drag (Caster's CLICK_SLOP is 6).
const DRAG_SLOP := 5.0
## A released drag glides on, slowing with this time constant (seconds).
const GLIDE_TIME := 0.32
## Keyboard and edge panning ease in and out over about this long (seconds).
const KEY_SMOOTH := 0.12
const EDGE_PX := 6.0

var data: PlanetData
var focus := Vector3(0, 0, 1)
var heading := 0.0
var altitude := 140.0
## Extra tilt the player adds on top of the automatic one (degrees, + = toward the horizon).
var tilt := 0.0
## Slow automatic drift around the globe; stops on the first input.
var auto_orbit := false
## Turns the finished view sideways (degrees) so the planet sits off-center (title composition).
var frame_yaw := 0.0
## How fast the camera eases toward its goal (1/s). Lower for slow cinematic moves.
var ease_rate := 7.0
## Ignore player input (title screen, cinematic moves).
var locked := false:
	set(v):
		locked = v
		if v:
			_end_drags()
			_glide = Vector3.ZERO
			_spin = Vector2.ZERO
			stop_follow()
## Fixed pitch in degrees (e.g. -89.5 to look straight down); 0 = automatic from altitude.
var pitch_override := 0.0
## Liora (Main sets it): F and a double-click follow her, Home jumps to her.
var hero: Node3D

var _focus_goal := focus
var _heading_goal := 0.0
## The view's frame (its "north", a tangent vector at the *_at point) is carried along as the focus moves
## (parallel transport) instead of being rebuilt from the world's north every frame. That spun the view near
## the poles and flipped it where the reference switched axis, which from orbit (one drag crosses half the
## globe) happened a lot. look_from() headings still count from geographic north (_tangent_basis);
## `heading` counts from the carried frame.
var _ref := Vector3.ZERO
var _ref_at := Vector3.ZERO
var _ref_goal := Vector3.ZERO
var _ref_goal_at := Vector3.ZERO
var _altitude_goal := 140.0
var _tilt_goal := 0.0
## Mouse drags: which button is down, where it went down, and whether it moved past DRAG_SLOP.
var _pan_button := 0
var _turn_button := 0
var _press_pos := Vector2.ZERO
var _panning := false
var _turning := false
## Glide after a released drag: angular velocity of the focus (axis * rad/s) and of heading/tilt.
var _glide := Vector3.ZERO
var _spin := Vector2.ZERO
var _drag_vel := Vector3.ZERO
var _spin_vel := Vector2.ZERO
var _last_drag_usec := 0
## Smoothed keyboard / edge movement (x right, y back) and turn.
var _key_move := Vector2.ZERO
var _key_turn := 0.0
var _following := false
## Smoothed ground height under the focus (meters) and the extra lift that keeps the camera above
## hills between it and the focus. Both ease, so the camera glides instead of bumping over terrain.
var _ground := 0.0
var _lift := 0.0
var _snap_next := true
## Shake envelope: peak strength, length and time left (seconds).
var _shake := 0.0
var _shake_len := 1.0
var _shake_left := 0.0


var _attrs := CameraAttributesPractical.new()


func _ready() -> void:
	attributes = _attrs
	_attrs.dof_blur_far_enabled = true
	_attrs.dof_blur_amount = 0.0
	fov = 50.0
	near = 0.25
	far = 12000.0
	snap()


## Rumbles the view: `strength` about 0.3 for a tremor, 1 for a quake, 2-3 for a blast nearby; it fades
## out over `duration` seconds. A stronger shake takes over a weaker one in progress.
func shake(strength: float, duration := 1.0) -> void:
	var now := _shake_amount()
	if strength >= now:
		_shake = strength
		_shake_len = maxf(duration, 0.05)
		_shake_left = _shake_len


## Jump to the goal state without easing.
func snap() -> void:
	focus = _focus_goal
	heading = _heading_goal
	_ref = _goal_ref()
	_ref_at = focus
	altitude = _altitude_goal
	tilt = _tilt_goal
	_snap_next = true
	_place()


func look_from(dir: Vector3, alt: float, head := 0.0, extra_tilt := 0.0) -> void:
	_focus_goal = dir.normalized()
	_altitude_goal = clampf(alt, MIN_ALTITUDE, MAX_ALTITUDE)
	_heading_goal = head
	_ref_goal = _geo_north(_focus_goal)
	_ref_goal_at = _focus_goal
	_tilt_goal = extra_tilt


## Keeps Liora in view as she walks (until the player moves the view or calls stop_follow()).
func follow() -> void:
	if hero == null or not is_instance_valid(hero):
		return
	_following = true
	_glide = Vector3.ZERO
	auto_orbit = false
	# Come down to her if the view is far out.
	if _altitude_goal > 220.0:
		_altitude_goal = 70.0


func stop_follow() -> void:
	_following = false


func is_following() -> bool:
	return _following


## Swings the view to Liora at once (an eased move), without following her.
func jump_to_hero() -> void:
	if hero == null or not is_instance_valid(hero):
		return
	_focus_goal = hero.global_position.normalized()
	_glide = Vector3.ZERO
	if _altitude_goal > 160.0:
		_altitude_goal = 60.0
	auto_orbit = false


## 0 at the ground, 1 in orbit (log scale).
func zoom_t() -> float:
	return clampf(inverse_lerp(log(10.0), log(1400.0), log(altitude)), 0.0, 1.0)


func _unhandled_input(event: InputEvent) -> void:
	if locked:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_altitude_goal = maxf(_altitude_goal * 0.87, MIN_ALTITUDE)
			auto_orbit = false
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_altitude_goal = minf(_altitude_goal * 1.15, MAX_ALTITUDE)
			auto_orbit = false
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
			if mb.pressed:
				if mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT and _hero_under(mb.position):
					follow()
				_pan_button = mb.button_index
				_press_pos = mb.position
				_panning = false
				_stop_glide()
			elif mb.button_index == _pan_button:
				_release_pan()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_turn_button = MOUSE_BUTTON_RIGHT
				_press_pos = mb.position
				_turning = false
				_spin = Vector2.ZERO
				_spin_vel = Vector2.ZERO
			else:
				_release_turn()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _pan_button != 0:
			if not _panning and mm.position.distance_to(_press_pos) > DRAG_SLOP:
				_panning = true
				_drag_vel = Vector3.ZERO
				stop_follow()
				auto_orbit = false
			if _panning:
				_pan_by(mm.relative)
		elif _turn_button != 0:
			if not _turning and mm.position.distance_to(_press_pos) > DRAG_SLOP:
				_turning = true
				auto_orbit = false
			if _turning:
				var d := Vector2(-mm.relative.x * 0.005, -mm.relative.y * 0.15)
				_heading_goal += d.x
				_tilt_goal = clampf(_tilt_goal + d.y, -30.0, 30.0)
				_track_spin(d)
	elif event is InputEventPanGesture:
		_altitude_goal = clampf(_altitude_goal * (1.0 + (event as InputEventPanGesture).delta.y * 0.05), MIN_ALTITUDE, MAX_ALTITUDE)
	elif event is InputEventMagnifyGesture:
		_altitude_goal = clampf(_altitude_goal / (event as InputEventMagnifyGesture).factor, MIN_ALTITUDE, MAX_ALTITUDE)


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if locked or not k.pressed or k.echo:
		return
	match k.physical_keycode:
		KEY_F:
			if _following:
				stop_follow()
			else:
				follow()
		KEY_HOME:
			jump_to_hero()


## Rolls the globe so the ground under the cursor follows it.
func _pan_by(rel: Vector2) -> void:
	var vh := get_viewport().get_visible_rect().size.y
	var meters_per_px := 2.0 * tan(deg_to_rad(fov) * 0.5) * _view_distance() / vh
	var ang := meters_per_px / data.radius
	var basis := _frame(_focus_goal, _goal_ref(), _heading_goal)
	var before := _focus_goal
	_focus_goal = (_focus_goal - basis.x * rel.x * ang - basis.z * rel.y * ang).normalized()
	# Velocity of the drag (rotation axis * rad/s), smoothed over the last few events.
	var now := Time.get_ticks_usec()
	var dt := clampf((now - _last_drag_usec) / 1e6, 0.004, 0.1)
	_last_drag_usec = now
	var axis := before.cross(_focus_goal)
	var v := axis.normalized() * before.angle_to(_focus_goal) / dt if axis.length() > 1e-9 else Vector3.ZERO
	_drag_vel = _drag_vel.lerp(v, 0.5)


func _track_spin(d: Vector2) -> void:
	var now := Time.get_ticks_usec()
	var dt := clampf((now - _last_drag_usec) / 1e6, 0.004, 0.1)
	_last_drag_usec = now
	_spin_vel = _spin_vel.lerp(d / dt, 0.5)


func _release_pan() -> void:
	# Glide on only if the cursor was still moving when the button came up.
	if _panning and (Time.get_ticks_usec() - _last_drag_usec) < 70000:
		_glide = _drag_vel
	_pan_button = 0
	_panning = false


func _release_turn() -> void:
	if _turning and (Time.get_ticks_usec() - _last_drag_usec) < 70000:
		_spin = _spin_vel
	_turn_button = 0
	_turning = false


func _end_drags() -> void:
	_pan_button = 0
	_turn_button = 0
	_panning = false
	_turning = false


func _stop_glide() -> void:
	_glide = Vector3.ZERO
	_drag_vel = Vector3.ZERO
	_last_drag_usec = Time.get_ticks_usec()


func _process(delta: float) -> void:
	if data == null:
		return
	var move := Vector2(
		Input.get_axis(&"ui_left", &"ui_right") + float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		Input.get_axis(&"ui_up", &"ui_down") + float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var turn := float(Input.is_physical_key_pressed(KEY_E)) - float(Input.is_physical_key_pressed(KEY_Q))
	var pitch_in := float(Input.is_physical_key_pressed(KEY_Z) or Input.is_physical_key_pressed(KEY_PAGEUP)) \
		- float(Input.is_physical_key_pressed(KEY_X) or Input.is_physical_key_pressed(KEY_PAGEDOWN))
	if locked:
		move = Vector2.ZERO
		turn = 0.0
		pitch_in = 0.0
	elif move == Vector2.ZERO and _pan_button == 0 and _turn_button == 0:
		move = _edge_move()
	move = move.limit_length(1.0)
	if move != Vector2.ZERO or turn != 0.0 or pitch_in != 0.0:
		auto_orbit = false
	if move != Vector2.ZERO:
		stop_follow()
		_glide = Vector3.ZERO
	if auto_orbit:
		move = Vector2(0.18, 0.0)
	# Keys ease in and out instead of starting and stopping dead.
	var ks := 1.0 - exp(-delta / KEY_SMOOTH)
	_key_move = _key_move.lerp(move, ks)
	_key_turn = lerpf(_key_turn, turn, ks)
	if _key_move.length() > 0.002:
		var basis := _frame(_focus_goal, _goal_ref(), _heading_goal)
		var speed := (_altitude_goal * 0.9 + 12.0) / data.radius
		_focus_goal = (_focus_goal + (basis.x * _key_move.x + basis.z * _key_move.y) * speed * delta).normalized()
	_heading_goal += _key_turn * 1.4 * delta
	_tilt_goal = clampf(_tilt_goal + pitch_in * 40.0 * delta, -30.0, 30.0)
	# A released drag glides on and slows down.
	if _glide.length_squared() > 1e-10:
		var ang := _glide.length() * delta
		_focus_goal = _focus_goal.rotated(_glide.normalized(), ang).normalized()
		_glide *= exp(-delta / GLIDE_TIME)
		if _glide.length() * data.radius < 0.05:
			_glide = Vector3.ZERO
	if _spin.length_squared() > 1e-8:
		_heading_goal += _spin.x * delta
		_tilt_goal = clampf(_tilt_goal + _spin.y * delta, -30.0, 30.0)
		_spin *= exp(-delta / GLIDE_TIME)
		if absf(_spin.x) < 0.01 and absf(_spin.y) < 0.3:
			_spin = Vector2.ZERO
	if _following:
		if hero == null or not is_instance_valid(hero):
			_following = false
		else:
			_focus_goal = hero.global_position.normalized()

	var k := 1.0 - exp(-delta * ease_rate)
	focus = focus.slerp(_focus_goal, k).normalized() if focus.angle_to(_focus_goal) > 1e-5 else _focus_goal
	# The view's frame rides along with the focus; then it is re-expressed against the goal's frame (carried
	# back to the focus), so heading and _heading_goal count from the same north. The view doesn't turn.
	if _ref == Vector3.ZERO:
		_ref = _geo_north(focus)
		_ref_at = focus
	var carried := _transport(_ref, _ref_at, focus)
	var target := _transport(_goal_ref(), _focus_goal, focus)
	heading = wrapf(heading - atan2(focus.dot(carried.cross(target)), carried.dot(target)), -PI, PI)
	_ref = target
	_ref_at = focus
	heading = lerp_angle(heading, _heading_goal, k)
	altitude = exp(lerpf(log(altitude), log(_altitude_goal), k))
	tilt = lerpf(tilt, _tilt_goal, k)
	_place(delta)
	_update_dof()


## Edge panning (GameSettings.edge_pan): the cursor within EDGE_PX of the focused window's edge moves the
## view that way.
func _edge_move() -> Vector2:
	if not GameSettings.edge_pan or not DisplayServer.window_is_focused() or Shot.active():
		return Vector2.ZERO
	var m := DisplayServer.mouse_get_position()
	var win := Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
	if not win.has_point(m):
		return Vector2.ZERO
	var e := EDGE_PX * DisplayServer.screen_get_scale()
	var out := Vector2.ZERO
	if m.x < win.position.x + e:
		out.x = -1.0
	elif m.x > win.end.x - 1 - e:
		out.x = 1.0
	if m.y < win.position.y + e:
		out.y = -1.0
	elif m.y > win.end.y - 1 - e:
		out.y = 1.0
	return out


## Whether Liora stands under a screen point (within her size on screen, at least a finger's width).
func _hero_under(screen: Vector2) -> bool:
	if hero == null or not is_instance_valid(hero) or not hero.is_visible_in_tree():
		return false
	var mid := hero.global_position + hero.global_position.normalized() * 0.9
	if is_position_behind(mid):
		return false
	var dist := global_position.distance_to(mid)
	var px_per_m := get_viewport().get_visible_rect().size.y / (2.0 * tan(deg_to_rad(fov) * 0.5) * maxf(dist, 0.1))
	return unproject_position(mid).distance_to(screen) < maxf(26.0, px_per_m * 1.3)


## Miniature look: close to the ground the far distance softens a little (like a tilt-shift photo of a
## diorama). Off from high up, where everything is far away.
func _update_dof() -> void:
	var d := _view_distance()
	_attrs.dof_blur_far_distance = d * 1.7
	_attrs.dof_blur_far_transition = d * 2.5
	_attrs.dof_blur_amount = 0.06 * (1.0 - smoothstep(0.25, 0.6, zoom_t()))
	_attrs.dof_blur_far_enabled = _attrs.dof_blur_amount > 0.002


## Pitch below the horizon in degrees: shallow near the ground, straight down from orbit.
func _pitch_deg() -> float:
	if pitch_override != 0.0:
		return pitch_override
	var t := zoom_t()
	return clampf(lerpf(-16.0, -89.5, smoothstep(0.08, 0.95, t)) + tilt * (1.0 - t), -89.5, -4.0)


func _view_distance() -> float:
	return altitude / maxf(sin(deg_to_rad(-_pitch_deg())), 0.05)


## Shake strength now: eases out over the shake's length.
func _shake_amount() -> float:
	if _shake_left <= 0.0:
		return 0.0
	var k := _shake_left / _shake_len
	return _shake * k * k


func _place(delta := 0.0) -> void:
	if data == null or not data.is_ready():
		return
	var snap_now := _snap_next or delta <= 0.0
	_snap_next = false
	# Follow the lay of the land around the focus, not every bump under it.
	# Higher up, average over more land and follow it more lazily.
	var ground_goal := _area_height(focus, clampf(altitude * 0.5, 6.0, 140.0))
	var follow_rate := lerpf(3.0, 1.0, zoom_t())
	_ground = ground_goal if snap_now else lerpf(_ground, ground_goal, 1.0 - exp(-delta * follow_rate))
	var target := focus * (data.radius + _ground)
	var north := _transport(_ref, _ref_at, focus) if _ref != Vector3.ZERO else _geo_north(focus)
	var basis := _frame(focus, north, heading)
	var up := basis.y
	var forward := -basis.z
	var p := deg_to_rad(_pitch_deg())
	var view_dir := (forward * cos(p) + up * sin(p)).normalized()
	var pos := target - view_dir * _view_distance()
	# Keep clear of the ground (or sea) under the camera: lift smoothly, rising faster than falling.
	var cam_up := pos.normalized()
	var clearance := 4.0 + altitude * 0.04
	var floor_r := data.radius + _area_height(cam_up, 12.0, true) + clearance
	var need := maxf(floor_r - pos.length(), 0.0)
	if snap_now:
		_lift = need
	else:
		var rate := 6.0 if need > _lift else 1.2
		_lift = lerpf(_lift, need, 1.0 - exp(-delta * rate))
	pos += cam_up * _lift
	# Hard stop, only for the rare case the smoothing falls behind on a steep climb.
	var hard := data.radius + maxf(data.height_at(cam_up), 0.0) + 1.0
	if pos.length() < hard:
		pos = pos.normalized() * hard
	var look_up := up if absf(view_dir.dot(up)) < 0.995 else forward
	var b := Basis.looking_at(target - pos, look_up)
	if absf(frame_yaw) > 0.01:
		b = b.rotated(b.y, deg_to_rad(frame_yaw))
	var amount := _shake_amount()
	if amount > 0.001:
		# Smooth, layered sines (no per-frame randomness, so it rumbles rather than flickers): a little
		# sway of the position and a small turn of the view, scaled down with distance for the sway.
		var t := Time.get_ticks_msec() * 0.001
		var sx := sin(t * 31.0) * 0.6 + sin(t * 57.0 + 1.7) * 0.4
		var sy := sin(t * 27.0 + 0.9) * 0.6 + sin(t * 63.0 + 2.3) * 0.4
		var sway := amount * clampf(_view_distance() * 0.004, 0.15, 0.8)
		pos += (b.x * sx + b.y * sy) * sway
		b = b.rotated(b.x, deg_to_rad(sy * amount * 0.35)).rotated(b.y, deg_to_rad(sx * amount * 0.35))
	if _shake_left > 0.0:
		_shake_left = maxf(_shake_left - delta, 0.0)
	global_transform = Transform3D(b, pos)


## Ground height around a direction: the mean of two small rings of samples (or their maximum, for
## clearance checks), never below sea level.
func _area_height(dir: Vector3, radius_m: float, use_max := false) -> float:
	var t := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := dir.cross(t)
	var r := radius_m / data.radius
	var center := maxf(data.height_at(dir), 0.0)
	var acc := center * 2.0
	var hi := center
	for k in 6:
		var a := k * TAU / 6.0
		var h := maxf(data.height_at((dir + (t * cos(a) + b * sin(a)) * r).normalized()), 0.0)
		acc += h
		hi = maxf(hi, h)
	if use_max:
		return hi
	# An inner ring, turned half a step: peaks passing between the outer samples don't jolt the mean.
	for k in 6:
		var a := (k + 0.5) * TAU / 6.0
		acc += maxf(data.height_at((dir + (t * cos(a) + b * sin(a)) * r * 0.5).normalized()), 0.0)
	return acc / 14.0


## Tangent frame at a point, heading counted from geographic north: x = right, y = up (away from the
## center), z = backward. (The camera itself uses a carried frame, see _ref.)
static func _tangent_basis(dir: Vector3, head: float) -> Basis:
	return _frame(dir, _geo_north(dir.normalized()), head)


## Tangent frame at `dir` whose forward is `north` turned by `head` around up.
static func _frame(dir: Vector3, north: Vector3, head: float) -> Basis:
	var up := dir.normalized()
	var n := north.rotated(up, head)
	var right := n.cross(up).normalized()
	return Basis(right, up, -n)


## North at a point: the world's +Y projected onto the tangent plane (+Z near the poles).
static func _geo_north(up: Vector3) -> Vector3:
	var ref := Vector3.UP if absf(up.y) < 0.98 else Vector3.FORWARD
	return (ref - up * ref.dot(up)).normalized()


## Carries a tangent vector from one point of the sphere to another along the shortest arc.
static func _transport(v: Vector3, from: Vector3, to: Vector3) -> Vector3:
	var axis := from.cross(to)
	var s := axis.length()
	if s > 1e-9:
		v = v.rotated(axis / s, atan2(s, from.dot(to)))
	var t := v - to * v.dot(to)
	return t.normalized() if t.length_squared() > 1e-12 else _geo_north(to)


## The goal's frame, carried to wherever the goal has moved since (pans, glides, following, keys).
func _goal_ref() -> Vector3:
	if _ref_goal == Vector3.ZERO:
		_ref_goal = _geo_north(_focus_goal)
		_ref_goal_at = _focus_goal
	elif _ref_goal_at != _focus_goal:
		_ref_goal = _transport(_ref_goal, _ref_goal_at, _focus_goal)
		_ref_goal_at = _focus_goal
	return _ref_goal
