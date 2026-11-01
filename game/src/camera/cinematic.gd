class_name Cinematic
extends Node
## A slow cinematic tour (V): the camera glides between the places that matter (the heroine, her
## village, the sacred site, coasts and living land) and now and then pulls out to orbit. The UI hides;
## any key or click ends it.

signal ended

var main: Node
var camera: PlanetCamera
var data: PlanetData
var active := false

var _shots: Array[Dictionary] = []
var _i := 0
var _t := 0.0
var _heading := 0.0
var _saved_ease := 7.0


func start() -> void:
	if active:
		return
	active = true
	_saved_ease = camera.ease_rate
	camera.locked = true
	camera.ease_rate = 0.35
	_build_shots()
	_i = -1
	_next()
	_set_ui(false)


func stop() -> void:
	if not active:
		return
	active = false
	camera.ease_rate = _saved_ease
	camera.locked = false
	camera.pitch_override = 0.0
	_set_ui(true)
	ended.emit()


func _input(event: InputEvent) -> void:
	if not active:
		return
	var key := event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo
	var click := event is InputEventMouseButton and (event as InputEventMouseButton).pressed
	if key or click:
		stop()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not active:
		return
	_t += delta
	var s: Dictionary = _shots[_i]
	_heading += delta * float(s.spin)
	camera.pitch_override = float(s.get("pitch", 0.0))
	camera.look_from(_focus_of(s), float(s.alt), _heading, float(s.tilt))
	if _t > float(s.secs):
		_next()


func _next() -> void:
	_i = (_i + 1) % _shots.size()
	_t = 0.0
	var s: Dictionary = _shots[_i]
	_heading = float(s.heading)
	camera.ease_rate = float(s.get("ease", 0.35))


func _focus_of(s: Dictionary) -> Vector3:
	var node: Node3D = s.get("node")
	if node and is_instance_valid(node):
		return node.global_position.normalized()
	return s.dir


func _build_shots() -> void:
	_shots.clear()
	var hero: Node3D = main.get("heroine")
	var village: Node3D = main.get("village")
	var site: Node3D = main.get("site")
	var oasis: Vector3 = main.get("oasis_dir")
	# Explicit pitches: at low altitude the automatic pitch is so shallow the camera ends up far away.
	if hero:
		_shots.append({node = hero, alt = 4.0, tilt = 0.0, pitch = -14.0, secs = 14.0, spin = 0.05, heading = randf() * TAU})
	if village:
		var vc: Vector3 = village.get("center")
		_shots.append({dir = vc.normalized(), alt = 40.0, tilt = 0.0, pitch = -32.0, secs = 16.0, spin = 0.04, heading = randf() * TAU})
	if site:
		_shots.append({node = site, alt = 22.0, tilt = 0.0, pitch = -20.0, secs = 15.0, spin = -0.05, heading = randf() * TAU})
	# A stretch of coast, and the living land seen from a hawk's height.
	_shots.append({dir = _coast_near(oasis), alt = 16.0, tilt = 0.0, pitch = -16.0, secs = 13.0, spin = 0.03, heading = randf() * TAU})
	_shots.append({dir = oasis, alt = 1500.0, tilt = 0.0, secs = 16.0, spin = 0.015, heading = 0.0, ease = 0.25})
	if hero:
		_shots.append({node = hero, alt = 14.0, tilt = 0.0, pitch = -34.0, secs = 12.0, spin = -0.06, heading = randf() * TAU})


func _coast_near(center: Vector3) -> Vector3:
	var t := center.cross(Vector3.UP if absf(center.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := center.cross(t)
	for i in 120:
		var a := i * 2.399963
		var r := (60.0 + i * 2.0) / data.radius
		var d := (center + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		if h > 0.5 and h < 3.0:
			return d
	return center


func _set_ui(on: bool) -> void:
	var caster: Node = main.get("caster")
	if caster:
		caster.set("enabled", on)
	for n in get_tree().get_nodes_in_group(&"hud"):
		(n as CanvasItem).visible = on
