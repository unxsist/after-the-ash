class_name FadeFx
extends Node3D
## Shared particle bursts for the crowd (Crowd owns one): petals and motes of light rising from a villager
## who passes away, and a small shimmer of motes for a birth or an arrival. All bursts share one draw
## material (shaders/villagers/fade_petals.gdshader with the GPT-image atlas assets/textures/fx/petals.png)
## and two process materials; idle emitters cost nothing, and a small pool is reused.

const ATLAS := "res://assets/textures/fx/petals.png"
const SHADER := preload("res://shaders/villagers/fade_petals.gdshader")
enum Kind { PASSING, SHIMMER }
const POOL := 4  # emitters per kind (more bursts at once reuse the oldest)

var _draw_mat: ShaderMaterial
var _process := {}
var _pool := {}
var _next := {}


func _ready() -> void:
	_draw_mat = ShaderMaterial.new()
	_draw_mat.shader = SHADER
	_draw_mat.set_shader_parameter("atlas", load(ATLAS))
	_process[Kind.PASSING] = _passing_material()
	_process[Kind.SHIMMER] = _shimmer_material()
	for k in [Kind.PASSING, Kind.SHIMMER]:
		_pool[k] = []
		_next[k] = 0


## Starts a burst. `at` is the villager's transform (Y = up); `offset` is the burst's centre in the
## villager's own frame (for a body lying on its side, along +X).
func burst(kind: Kind, at: Transform3D, offset := Vector3.ZERO) -> void:
	var list: Array = _pool[kind]
	var p: GPUParticles3D
	if list.size() < POOL:
		p = _make(kind)
		list.append(p)
	else:
		p = list[_next[kind] % POOL]
		_next[kind] += 1
	p.global_transform = Transform3D(at.basis.orthonormalized(), at * offset)
	p.restart()
	p.emitting = true


func _make(kind: Kind) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "Fade" if kind == Kind.PASSING else "Shimmer"
	p.one_shot = true
	p.emitting = false
	p.local_coords = false
	p.amount = 56 if kind == Kind.PASSING else 18
	p.lifetime = 3.4 if kind == Kind.PASSING else 2.0
	p.explosiveness = 0.35 if kind == Kind.PASSING else 0.55
	p.randomness = 0.4
	p.fixed_fps = 30
	p.interpolate = true
	p.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 8, 6))
	p.process_material = _process[kind]
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = _draw_mat
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p


func _passing_material() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(0.55, 0.12, 0.22)
	m.direction = Vector3(0, 1, 0)
	m.spread = 32.0
	m.initial_velocity_min = 0.25
	m.initial_velocity_max = 0.7
	m.gravity = Vector3.ZERO  # the planet is round: rise along the emitter's up (linear_accel) instead
	m.linear_accel_min = 0.08
	m.linear_accel_max = 0.22
	m.damping_min = 0.02
	m.damping_max = 0.08
	m.angle_min = -180.0
	m.angle_max = 180.0
	m.angular_velocity_min = -80.0
	m.angular_velocity_max = 80.0
	m.scale_min = 0.07
	m.scale_max = 0.15
	m.scale_curve = _curve([Vector2(0.0, 0.0), Vector2(0.12, 1.0), Vector2(0.75, 0.9), Vector2(1.0, 0.35)])
	m.anim_offset_min = 0.0
	m.anim_offset_max = 0.999  # every frame of the atlas: petals and motes
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 0.6
	m.turbulence_noise_scale = 2.2
	m.turbulence_noise_speed_random = 0.4
	m.turbulence_influence_min = 0.05
	m.turbulence_influence_max = 0.14
	m.color_ramp = _ramp([[0.0, Color(1.0, 0.9, 0.7, 0.0)], [0.1, Color(1.0, 0.9, 0.72, 1.0)],
		[0.65, Color(1.0, 0.82, 0.6, 0.85)], [1.0, Color(1.0, 0.75, 0.55, 0.0)]])
	return m


func _shimmer_material() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(0.22, 0.45, 0.22)
	m.direction = Vector3(0, 1, 0)
	m.spread = 60.0
	m.initial_velocity_min = 0.1
	m.initial_velocity_max = 0.35
	m.gravity = Vector3.ZERO
	m.linear_accel_min = 0.05
	m.linear_accel_max = 0.12
	m.scale_min = 0.05
	m.scale_max = 0.1
	m.scale_curve = _curve([Vector2(0.0, 0.0), Vector2(0.2, 1.0), Vector2(1.0, 0.2)])
	m.anim_offset_min = 0.5  # motes only (the atlas's bottom row)
	m.anim_offset_max = 0.999
	m.color_ramp = _ramp([[0.0, Color(1.0, 0.95, 0.8, 0.0)], [0.2, Color(1.0, 0.95, 0.8, 1.0)],
		[1.0, Color(1.0, 0.88, 0.7, 0.0)]])
	return m


static func _curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for pt in points:
		c.add_point(pt)
	var t := CurveTexture.new()
	t.curve = c
	return t


static func _ramp(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(stops.map(func(s): return s[0]))
	g.colors = PackedColorArray(stops.map(func(s): return s[1]))
	var t := GradientTexture1D.new()
	t.gradient = g
	return t
