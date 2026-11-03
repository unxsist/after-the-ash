class_name Weather
extends Node
## Natural weather: now and then a rain shower forms (mostly out at sea), drifts with the wind for a
## minute or two under a dark cloud bank, and fades. Mostly for the eye: over land it only wets the
## ground a little (darker soil, a trickle of runoff). Showers feed the atmosphere's storm list and
## the rain effect, and rainbows appear in them when the sun is behind you.

const MAX_SHOWERS := 2

var data: PlanetData
var world: WorldSim
var atmosphere: AtmosphereEffect
var sky: TimeOfDay
var camera: PlanetCamera
var fx_parent: Node3D
## Average game seconds between new showers.
var interval := 75.0

var _showers: Array[Dictionary] = []
var _next := 20.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()


func _process(delta: float) -> void:
	if data == null or not data.is_ready() or camera == null:
		return
	var dt := delta * (sky.speed if sky else 1.0)
	_next -= dt
	if _next <= 0.0 and _showers.size() < MAX_SHOWERS:
		_spawn()
		_next = interval * _rng.randf_range(0.6, 1.5)
	var out: Array = []
	for s in _showers:
		s.age += dt
		var life := float(s.age) / float(s.duration)
		s.intensity = smoothstep(0.0, 0.15, life) * (1.0 - smoothstep(0.8, 1.0, life)) * float(s.strength)
		# Drift with the wind: rotate the centre around the axis across the wind.
		var up: Vector3 = s.dir
		var w := sky.wind if sky else Vector3(0.6, 0, 0.25)
		var wt := w - up * w.dot(up)
		if wt.length() > 0.001:
			var axis := up.cross(wt.normalized()).normalized()
			s.dir = up.rotated(axis, dt * float(s.speed) / data.radius).normalized()
		s.fx_timer -= dt
		if s.fx_timer <= 0.0 and s.intensity > 0.3:
			_rain_at(s)
			s.fx_timer = 7.0
		out.append({dir = s.dir, radius = float(s.radius) / data.radius, intensity = s.intensity})
	_showers = _showers.filter(func(s: Dictionary) -> bool: return s.age < s.duration)
	if atmosphere:
		atmosphere.natural_storms = out


## How strongly a shower rains at a direction (0..1).
func rain_at(dir: Vector3) -> float:
	var r := 0.0
	for s in _showers:
		var ang := dir.angle_to(s.dir)
		var rad := float(s.radius) / data.radius
		r = maxf(r, float(s.intensity) * (1.0 - smoothstep(rad * 0.5, rad * 1.3, ang)))
	return r


func _spawn() -> void:
	var focus := camera.focus
	var t := focus.cross(Vector3.UP if absf(focus.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := focus.cross(t)
	var best := focus
	var best_score := -INF
	for i in 20:
		var a := _rng.randf() * TAU
		var r := _rng.randf_range(120.0, 420.0) / data.radius
		var d := (focus + (t * cos(a) + b * sin(a)) * r).normalized()
		var sea := 1.0 if data.height_at(d) < 0.0 else 0.0
		var score := sea * 1.5 + _rng.randf()
		if score > best_score:
			best_score = score
			best = d
	_showers.append({
		dir = best, radius = _rng.randf_range(30.0, 55.0), duration = _rng.randf_range(70.0, 140.0),
		age = 0.0, intensity = 0.0, strength = _rng.randf_range(0.6, 1.0), speed = _rng.randf_range(3.0, 6.0),
		fx_timer = 0.0,
	})


## A short rain effect (and a light wetting) under the shower where it is now; the next one overlaps.
func _rain_at(s: Dictionary) -> void:
	var d: Vector3 = s.dir
	var ground := maxf(data.height_at(d), 0.0)
	var pos := d * (data.radius + ground)
	var r := float(s.radius) * 0.75
	if ResourceLoader.exists("res://src/fx/spell_fx.gd"):
		SpellFx.rain(fx_parent, pos, d, r, 11.0)
	if world and data.height_at(d) > 0.0:
		var soak := SpellPhysics.SHOWER  # M7 dynamics: showers soak in rather than flood
		world.add_effect(soak.brush, d, r, soak.amount * float(s.intensity), soak.duration)
