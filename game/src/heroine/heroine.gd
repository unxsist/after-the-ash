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
##   walk_to(dir)  -> arrived     walks there along the ground, turning smoothly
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
## Ground speed at animation speed 1 (the walk clip's stride: two 0.40 m steps per 1.1 s).
const WALK_SPEED := 0.7273
const TURN_RATE := 2.6  # rad/s
const ARRIVE_DIST := 0.3
const CAST_RELEASE := 0.86
## M7 contract: the spirit glide (double-click). The caster spends GLIDE_COST and calls glide_to().
const GLIDE_COST := 6.0
const GLIDE_COOLDOWN := 4.0
const CAST_LENGTH := 1.6
## Visual layer of her meshes, so her own ground glow (a decal) doesn't paint her.
const LAYER := 1 << 19
const LOOPS: Array[StringName] = [&"idle", &"walk", &"channel"]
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
	_build_glow()
	_play(&"idle")
	_next_look = _rng.randf_range(7.0, 12.0)


# --- API -------------------------------------------------------------------------------------

func setup(planet: PlanetData) -> void:
	data = planet
	_height_ready = false


func place(at_dir: Vector3, face: Vector3) -> void:
	dir = at_dir.normalized()
	facing = _tangent(face)
	_height_ready = false
	busy = false
	_cast_time = -1.0
	if _anim:
		_anim.speed_scale = 1.0
	HeroineLooks.set_all(&"pulse", 0.0)
	_state = &"idle"
	_idle_time = 0.0
	_play(&"idle")
	_update_transform(0.0)


## M7 contract (the liora part fills it): she runs on long trips, or when `hurry` is set (casting).
func walk_to(to_dir: Vector3, _hurry := false) -> void:
	_target = to_dir.normalized()
	_notify = true
	if busy:
		return  # starts walking after the cast
	_start_walk()


## M7 contract (liora fills it): she becomes a streak of light and flies to `to_dir`. False if she can't.
func glide_to(_to_dir: Vector3) -> bool:
	return false


func can_glide() -> bool:
	return false


func is_moving() -> bool:
	return _state == &"walk"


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
		_start_walk()


## Loops the channelling pose (a spell held open); `false` returns to idle.
func set_channeling(on: bool) -> void:
	if on:
		_state = &"channel"
		_play(&"channel")
	elif _state == &"channel":
		_state = &"idle"
		_play(&"idle")


## World position of the staff's ember (where cast light starts).
func staff_tip() -> Vector3:
	if _tip_bone < 0:
		return global_position + global_basis.y * 1.9
	return (_skel.global_transform * _skel.get_bone_global_pose(_tip_bone)).origin


# --- Behaviour ---------------------------------------------------------------------------------

func _process(delta: float) -> void:
	match _state:
		&"walk":
			_walk(delta)
		&"cast":
			_cast(delta)
		&"idle":
			_idle(delta)
	_update_transform(delta)
	_update_glow(delta)
	_update_blink(delta)
	_update_gaze(delta)


func _start_walk() -> void:
	if _arc_to(_target) < ARRIVE_DIST:
		_finish_walk()
		return
	_state = &"walk"
	_play(&"walk", 0.35)


func _walk(delta: float) -> void:
	var t := _tangent(_target - dir)
	var dist := _arc_to(_target)
	# Turn toward the target first (in place when it's behind her), then walk.
	facing = _turn(facing, t, TURN_RATE * delta)
	var align := clampf(facing.dot(t), 0.0, 1.0)
	var speed := WALK_SPEED * align * align * minf(1.0, dist / 0.6 + 0.35)
	_anim.speed_scale = lerpf(0.55, 1.0, align)
	var step := minf(speed * delta, dist)
	dir = (dir + facing * step / _radius()).normalized()
	facing = _tangent(facing)
	if dist - step <= ARRIVE_DIST * 0.5 or dist < 0.05:
		_finish_walk()


func _finish_walk() -> void:
	_anim.speed_scale = 1.0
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
	if _notify:
		_start_walk()  # a walk_to() that came in during the cast (emits `arrived` if already there)
	else:
		_play(&"idle", 0.4)


func _idle(delta: float) -> void:
	_idle_time += delta
	if _idle_spot != Vector3.ZERO and _idle_time > 4.0 and _arc_to(_idle_spot) > 1.5:
		_target = _idle_spot
		_notify = false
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
	pm.scale_min = 0.025
	pm.scale_max = 0.05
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
	m.set_shader_parameter("energy", 2.2)
	m.set_shader_parameter("min_pixels", 1.3)
	m.set_shader_parameter("soft_distance", 0.05)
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
	var near_e := lerpf(1.0, 0.07, day)
	var far_e := lerpf(1.6, 1.1, day)
	_aura.emission_energy = lerpf(near_e, far_e, far)
	var size := lerpf(3.6, 11.0, far)
	_aura.size = Vector3(size, 3.0 + far * 3.0, size)
	HeroineLooks.set_all(&"ember_pos", Vector4(tip.x, tip.y, tip.z, lerpf(0.35, 0.06, day) * (1.0 + pulse * 2.0)))
