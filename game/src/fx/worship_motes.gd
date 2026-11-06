class_name WorshipMotes
extends Node3D
## Worship becomes mana (the plan of milestone 6, "Worship and mana"): motes of light rise from the people who
## pray at dawn, dance at dusk or stop at a prayer totem (Tribe.worshippers()), stream in soft arcs to
## Liora's staff and are absorbed with a small flare. Each mote carries a share of the mana; `absorbed`
## fires as it arrives (Caster adds it as &"worship").
##
## Drawn as one MultiMesh (shaders/fx/fx_mote.gdshader): a mote is written once when it is born and its arc
## is computed on the GPU toward the staff, so it costs nothing per frame on the CPU but a scan for arrivals.
##
##   var m := WorshipMotes.new()
##   m.tribe = tribe            # anything with worshippers() -> [{pos: Vector3, strength: float}]
##   m.hero = heroine           # the motes fly to hero.staff_tip(); without her they rise and fade
##   m.absorbed.connect(func(amount: float) -> void: caster.add_mana(amount, &"worship"))
##   add_child(m)

## Mana arrived at the staff (or, without Liora, where the motes fade).
signal absorbed(amount: float)

const SHADER := preload("res://shaders/fx/fx_mote.gdshader")
const HALO := preload("res://shaders/heroine/heroine_halo.gdshader")
## Motes in flight at most (a ring buffer; an overwritten mote still delivers its mana).
const MAX_MOTES := 512
## Motes per second for each unit of worship strength, and at most in all (beyond that each carries more).
const MOTES_PER_STRENGTH := 0.7
const MAX_RATE := 48.0
## Seconds between asking the tribe who is worshipping.
const POLL := 0.5
## Liora's presence strengthens worship near her (m6.md): this much within PRESENCE_RADIUS metres.
const PRESENCE_BONUS := 1.5
const PRESENCE_RADIUS := 22.0
## Shortest gap between two absorb chimes (s).
const CHIME_GAP := 0.35

var tribe: Node
var hero: Node3D
## Mana per second for each unit of worship strength (Caster sets it).
var mana_rate := 0.3
## Extra multiplier on all worship (a call to prayer's surge, tests).
var boost := 1.0
## Where motes go without Liora (above the village), and whether to play the absorb chime.
var fallback_target := Vector3.INF
var chimes := true
## The motes' clock (seconds); the shader's `now`.
var now := 0.0

var _mm: MultiMesh
var _mi: MultiMeshInstance3D
var _mat: ShaderMaterial
var _halo: MeshInstance3D
var _halo_mat: ShaderMaterial
var _arrive := PackedFloat64Array()
var _amount := PackedFloat32Array()
var _next := 0
var _live := 0
var _worshippers: Array = []
var _total := 0.0
var _poll_left := 0.0
var _acc := 0.0
var _scan_left := 0.0
var _flare := 0.0
var _chime_at := 0.0
var _rng := RandomNumberGenerator.new()
var _target := Vector3.ZERO


func _ready() -> void:
	_rng.randomize()
	top_level = true
	global_transform = Transform3D.IDENTITY
	_arrive.resize(MAX_MOTES)
	_amount.resize(MAX_MOTES)
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	var quad := QuadMesh.new()
	_mm.mesh = quad
	_mm.instance_count = MAX_MOTES
	for i in MAX_MOTES:
		_mm.set_instance_transform(i, Transform3D.IDENTITY)
		_mm.set_instance_custom_data(i, Color(-100.0, 0.0, 0.0, 0.0))
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mi = MultiMeshInstance3D.new()
	_mi.name = "Motes"
	_mi.multimesh = _mm
	_mi.material_override = _mat
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The arcs are computed in the shader: never cull the motes by their (meaningless) instance boxes.
	_mi.custom_aabb = AABB(Vector3(-900, -900, -900), Vector3(1800, 1800, 1800))
	add_child(_mi)
	# The absorb flare at the staff's ember.
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO
	_halo_mat.set_shader_parameter("tex", load("res://assets/fx/soft_glow.png"))
	_halo_mat.set_shader_parameter("color", Color(1.0, 0.85, 0.5))
	_halo_mat.set_shader_parameter("size", 0.35)
	_halo_mat.set_shader_parameter("min_pixels", 6.0)
	_halo_mat.set_shader_parameter("near_fade", 4.0)  # M8 integration: no flare in the lens of a close camera
	_halo_mat.set_shader_parameter("energy", 0.0)
	_halo = MeshInstance3D.new()
	_halo.name = "Flare"
	var hq := QuadMesh.new()
	hq.material = _halo_mat
	_halo.mesh = hq
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halo.extra_cull_margin = 4.0
	add_child(_halo)


## Motes in flight right now.
func in_flight() -> int:
	return _live


## The worship strength summed over everyone praying now (after Liora's presence), as of the last poll.
func strength() -> float:
	return _total


## Mana per second the current worship brings (before travel time).
func rate() -> float:
	return _total * mana_rate * boost


## Sends one mote from `from` (tests and one-off moments); it carries `amount` mana.
func emit_mote(from: Vector3, amount: float, mote_strength := 1.0) -> void:
	_spawn(from, amount, mote_strength)


func _process(delta: float) -> void:
	now += delta
	_target = _aim()
	_mat.set_shader_parameter("now", now)
	_mat.set_shader_parameter("target", _target)
	_poll_left -= delta
	if _poll_left <= 0.0:
		_poll_left = POLL
		_poll()
	if _total > 0.0:
		var motes_per_s := minf(_total * MOTES_PER_STRENGTH * boost, MAX_RATE)
		var each := rate() / maxf(motes_per_s, 1e-4)
		_acc += motes_per_s * delta
		var guard := 0
		while _acc >= 1.0 and guard < 16:
			_acc -= 1.0
			guard += 1
			var w: Dictionary = _pick()
			if not w.is_empty():
				_spawn(w.pos, each, float(w.strength))
	_scan_left -= delta
	if _live > 0 and _scan_left <= 0.0:
		_scan_left = 0.05
		_scan()
	_flare = maxf(_flare - delta * _flare * 5.0 - delta * 0.1, 0.0)
	_halo.global_position = _target
	_halo_mat.set_shader_parameter("energy", 2.2 * minf(_flare, 1.0))
	_halo.visible = _flare > 0.01


func _aim() -> Vector3:
	if hero and is_instance_valid(hero):
		if hero.has_method("staff_tip"):
			return hero.call("staff_tip")
		return hero.global_position + hero.global_basis.y * 1.9
	if fallback_target.is_finite():
		return fallback_target
	return Vector3(0.0, 1.0, 0.0)


func _poll() -> void:
	_worshippers.clear()
	_total = 0.0
	if tribe == null or not is_instance_valid(tribe) or not tribe.has_method("worshippers"):
		return
	var list: Array = tribe.call("worshippers")
	var near := hero.global_position if hero and is_instance_valid(hero) else Vector3.INF
	for w in list:
		if not (w is Dictionary) or not w.has("pos"):
			continue
		var p: Vector3 = w.pos
		var s := float(w.get("strength", 1.0))
		if s <= 0.0:
			continue
		if near.is_finite() and p.distance_to(near) < PRESENCE_RADIUS:
			s *= PRESENCE_BONUS
		_worshippers.append({pos = p, strength = s})
		_total += s


## A worshipper picked at random, weighted by strength.
func _pick() -> Dictionary:
	if _worshippers.is_empty():
		return {}
	var r := _rng.randf() * _total
	for w in _worshippers:
		r -= float(w.strength)
		if r <= 0.0:
			return w
	return _worshippers.back()


func _spawn(from: Vector3, amount: float, s: float) -> void:
	var i := _next
	_next = (_next + 1) % MAX_MOTES
	if _amount[i] > 0.0:
		# The buffer wrapped onto a mote still in flight: it delivers now.
		_deliver(_amount[i])
		_live -= 1
	var up := from.normalized()
	var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := up.cross(t)
	var ang := _rng.randf() * TAU
	# From the chest or the raised hands of the worshipper.
	var start := from + up * _rng.randf_range(1.1, 1.7) + (t * cos(ang) + b * sin(ang)) * _rng.randf_range(0.0, 0.35)
	var dist := start.distance_to(_target)
	# Unhurried: they drift up and glide in, rather than shoot.
	var dur := clampf(3.0 + dist / 14.0, 3.2, 12.0) * _rng.randf_range(0.85, 1.2)
	_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, start))
	_mm.set_instance_custom_data(i, Color(now, dur, _rng.randf(), s))
	_arrive[i] = now + dur
	_amount[i] = maxf(amount, 1e-6)
	_live += 1


func _scan() -> void:
	var got := 0.0
	for i in MAX_MOTES:
		if _amount[i] > 0.0 and now >= _arrive[i]:
			got += _amount[i]
			_amount[i] = 0.0
			_live -= 1
	if got > 0.0:
		_deliver(got)


func _deliver(amount: float) -> void:
	_flare = minf(_flare + 0.25 + amount * 0.15, 1.2)
	if hero and is_instance_valid(hero) and hero.has_method("mote_absorbed"):
		hero.call("mote_absorbed", amount)
	if chimes and now - _chime_at > CHIME_GAP:
		_chime_at = now
		Sfx.play(&"mote_absorb", _target, -10.0)
	absorbed.emit(amount)
