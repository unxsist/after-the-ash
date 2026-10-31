class_name PlanetCamera
extends Camera3D
## One continuous camera from just above the ground to orbit. It looks at a point on the planet
## (`focus`, a direction from the center) from `altitude` meters above it. Close to the ground it
## tilts up toward the curving horizon; far away it looks straight down at the globe.
##
## Mouse: drag (left or right) to roll the globe, wheel to zoom, middle-drag to turn and tilt.
## Keys: WASD/arrows move, Q/E turn, R/F tilt.

const MIN_ALTITUDE := 6.0
const MAX_ALTITUDE := 2400.0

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
var locked := false
## Fixed pitch in degrees (e.g. -89.5 to look straight down); 0 = automatic from altitude.
var pitch_override := 0.0

var _focus_goal := focus
var _heading_goal := 0.0
var _altitude_goal := 140.0
var _tilt_goal := 0.0
var _dragging := false
var _turning := false


func _ready() -> void:
	fov = 50.0
	near = 0.25
	far = 12000.0
	snap()


## Jump to the goal state without easing.
func snap() -> void:
	focus = _focus_goal
	heading = _heading_goal
	altitude = _altitude_goal
	tilt = _tilt_goal
	_place()


func look_from(dir: Vector3, alt: float, head := 0.0, extra_tilt := 0.0) -> void:
	_focus_goal = dir.normalized()
	_altitude_goal = clampf(alt, MIN_ALTITUDE, MAX_ALTITUDE)
	_heading_goal = head
	_tilt_goal = extra_tilt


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
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_dragging = mb.pressed
			auto_orbit = false
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_turning = mb.pressed
			auto_orbit = false
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			# Roll the globe so the ground follows the cursor.
			var vh := get_viewport().get_visible_rect().size.y
			var meters_per_px := 2.0 * tan(deg_to_rad(fov) * 0.5) * _view_distance() / vh
			var ang := meters_per_px / data.radius
			var basis := _tangent_basis(_focus_goal, _heading_goal)
			_focus_goal = (_focus_goal - basis.x * mm.relative.x * ang - basis.z * mm.relative.y * ang).normalized()
		elif _turning:
			_heading_goal -= mm.relative.x * 0.005
			_tilt_goal = clampf(_tilt_goal - mm.relative.y * 0.15, -30.0, 30.0)
	elif event is InputEventPanGesture:
		_altitude_goal = clampf(_altitude_goal * (1.0 + (event as InputEventPanGesture).delta.y * 0.05), MIN_ALTITUDE, MAX_ALTITUDE)
	elif event is InputEventMagnifyGesture:
		_altitude_goal = clampf(_altitude_goal / (event as InputEventMagnifyGesture).factor, MIN_ALTITUDE, MAX_ALTITUDE)


func _process(delta: float) -> void:
	if data == null:
		return
	var move := Vector2(
		Input.get_axis(&"ui_left", &"ui_right") + float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		Input.get_axis(&"ui_up", &"ui_down") + float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var turn := float(Input.is_physical_key_pressed(KEY_E)) - float(Input.is_physical_key_pressed(KEY_Q))
	var pitch_in := float(Input.is_physical_key_pressed(KEY_R)) - float(Input.is_physical_key_pressed(KEY_F))
	if locked:
		move = Vector2.ZERO
		turn = 0.0
		pitch_in = 0.0
	if move != Vector2.ZERO or turn != 0.0 or pitch_in != 0.0:
		auto_orbit = false
	if auto_orbit:
		move = Vector2(0.18, 0.0)
	if move != Vector2.ZERO:
		var basis := _tangent_basis(_focus_goal, _heading_goal)
		var speed := (_altitude_goal * 0.9 + 12.0) / data.radius
		_focus_goal = (_focus_goal + (basis.x * move.x + basis.z * move.y) * speed * delta).normalized()
	_heading_goal += turn * 1.4 * delta
	_tilt_goal = clampf(_tilt_goal + pitch_in * 40.0 * delta, -30.0, 30.0)

	var k := 1.0 - exp(-delta * ease_rate)
	focus = focus.slerp(_focus_goal, k).normalized() if focus.angle_to(_focus_goal) > 1e-5 else _focus_goal
	heading = lerp_angle(heading, _heading_goal, k)
	altitude = exp(lerpf(log(altitude), log(_altitude_goal), k))
	tilt = lerpf(tilt, _tilt_goal, k)
	_place()


## Pitch below the horizon in degrees: shallow near the ground, straight down from orbit.
func _pitch_deg() -> float:
	if pitch_override != 0.0:
		return pitch_override
	var t := zoom_t()
	return clampf(lerpf(-16.0, -89.5, smoothstep(0.08, 0.95, t)) + tilt * (1.0 - t), -89.5, -4.0)


func _view_distance() -> float:
	return altitude / maxf(sin(deg_to_rad(-_pitch_deg())), 0.05)


func _place() -> void:
	if data == null or not data.is_ready():
		return
	var ground := maxf(data.height_at(focus), 0.0)
	var target := focus * (data.radius + ground)
	var basis := _tangent_basis(focus, heading)
	var up := basis.y
	var forward := -basis.z
	var p := deg_to_rad(_pitch_deg())
	var view_dir := (forward * cos(p) + up * sin(p)).normalized()
	var pos := target - view_dir * _view_distance()
	# Never dip below the ground (or the sea) under the camera.
	var cam_up := pos.normalized()
	var floor_r := data.radius + maxf(data.height_at(cam_up), 0.0) + 2.5
	if pos.length() < floor_r:
		pos = cam_up * floor_r
	var look_up := up if absf(view_dir.dot(up)) < 0.995 else forward
	var b := Basis.looking_at(target - pos, look_up)
	if absf(frame_yaw) > 0.01:
		b = b.rotated(b.y, deg_to_rad(frame_yaw))
	global_transform = Transform3D(b, pos)


## Tangent frame at a point: x = right, y = up (away from the center), z = backward.
static func _tangent_basis(dir: Vector3, head: float) -> Basis:
	var up := dir.normalized()
	var ref := Vector3.UP if absf(up.y) < 0.98 else Vector3.FORWARD
	var north := (ref - up * ref.dot(up)).normalized()
	north = north.rotated(up, head)
	var right := north.cross(up).normalized()
	return Basis(right, up, -north)
