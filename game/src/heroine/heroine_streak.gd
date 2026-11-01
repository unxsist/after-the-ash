class_name HeroineStreak
extends Node3D
## The light that leaves the heroine's staff when she casts: it arcs over the land to the target in
## the spell's colour, a bright head with a long thinning tail, sparks shed along the way and a moving
## light that brushes the ground beneath it. Emits `arrived` when it lands, then fades and frees itself.
## World-space: add it under the scene (not under the heroine) so it doesn't move with her.

signal arrived(target: Vector3)

const STREAK := preload("res://shaders/heroine/heroine_streak.gdshader")
const HALO := preload("res://shaders/heroine/heroine_halo.gdshader")
const GLOW := preload("res://shaders/fx/fx_glow.gdshader")
const SEGMENTS := 72

var color := Color(1.0, 0.6, 0.25)
var travel := 0.8
var _from: Vector3
var _ctrl: Vector3
var _to: Vector3
var _t := 0.0
var _landed := false
var _fade_t := 0.0
var _mat: ShaderMaterial
var _halo_mat: ShaderMaterial
var _halo: MeshInstance3D
var _light: OmniLight3D
var _trail: GPUParticles3D
var _burst: GPUParticles3D


static func launch(parent: Node, from: Vector3, to: Vector3, col: Color) -> HeroineStreak:
	var s := HeroineStreak.new()
	s.name = "HeroineStreak"
	parent.add_child(s)
	s._start(from, to, col)
	return s


func _start(from: Vector3, to: Vector3, col: Color) -> void:
	global_transform = Transform3D.IDENTITY
	color = col
	_from = from
	_to = to
	var up := ((from + to) * 0.5).normalized()
	var dist := from.distance_to(to)
	_ctrl = (from + to) * 0.5 + up * clampf(dist * 0.32, 0.8, 34.0)
	travel = clampf(0.3 + dist / 42.0, 0.35, 1.5)
	_build_ribbon(dist)
	var bright := Color(minf(col.r * 1.5 + 0.3, 2.0), minf(col.g * 1.5 + 0.3, 2.0), minf(col.b * 1.5 + 0.3, 2.0))
	# The head: a soft hot glow that never shrinks below a few pixels.
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO
	_halo_mat.set_shader_parameter("tex", load("res://assets/fx/soft_glow.png"))
	_halo_mat.set_shader_parameter("color", bright)
	_halo_mat.set_shader_parameter("size", 0.4)
	_halo_mat.set_shader_parameter("min_pixels", 7.0)
	_halo_mat.set_shader_parameter("energy", 3.0)
	_halo = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.material = _halo_mat
	_halo.mesh = q
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halo.extra_cull_margin = 4.0
	add_child(_halo)
	_light = OmniLight3D.new()
	_light.light_color = col.lerp(Color.WHITE, 0.25)
	_light.light_energy = 2.5
	_light.omni_range = 7.0
	_light.omni_attenuation = 1.6
	add_child(_light)
	_trail = _sparks(56, 0.9, 0.18, 0.06, 0.11, bright)
	_trail.emitting = true
	_burst = _sparks(70, 1.1, 2.6, 0.07, 0.16, bright)
	_burst.one_shot = true
	_burst.explosiveness = 0.95
	_burst.emitting = false
	_update(0.0)


func _build_ribbon(dist: float) -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in SEGMENTS + 1:
		var t := float(i) / SEGMENTS
		var p := point(t)
		var tn := (point(minf(t + 0.01, 1.0)) - point(maxf(t - 0.01, 0.0))).normalized()
		for side in 2:
			verts.append(p)
			normals.append(tn)
			uvs.append(Vector2(t, side))
		if i < SEGMENTS:
			var a := i * 2
			idx.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mat = ShaderMaterial.new()
	_mat.shader = STREAK
	_mat.set_shader_parameter("color", color)
	_mat.set_shader_parameter("width", clampf(0.32 + dist * 0.008, 0.35, 1.4))
	_mat.set_shader_parameter("tail_length", clampf(6.0 / maxf(dist, 1.0), 0.18, 0.6))
	_mat.set_shader_parameter("energy", 6.0)
	mesh.surface_set_material(0, _mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 8.0
	add_child(mi)


## Point on the arc (quadratic Bezier), t in 0..1.
func point(t: float) -> Vector3:
	var u := 1.0 - t
	return _from * u * u + _ctrl * 2.0 * u * t + _to * t * t


func _sparks(amount: int, lifetime: float, speed: float, s_min: float, s_max: float, col: Color) -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = speed * 0.3
	pm.initial_velocity_max = speed
	pm.gravity = Vector3.ZERO
	pm.damping_min = 1.0
	pm.damping_max = 2.5
	pm.scale_min = s_min
	pm.scale_max = s_max
	pm.anim_offset_max = 1.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.25, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), col, Color(col.r, col.g, col.b, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.visibility_aabb = AABB(Vector3(-200, -200, -200), Vector3(400, 400, 400))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = GLOW
	m.set_shader_parameter("tex", load("res://assets/fx/sparkle.png"))
	m.set_shader_parameter("energy", 3.0)
	m.set_shader_parameter("min_pixels", 1.6)
	m.set_shader_parameter("soft_distance", 0.1)
	var quad := QuadMesh.new()
	quad.material = m
	p.draw_pass_1 = quad
	add_child(p)
	return p


func _process(delta: float) -> void:
	_t += delta
	_update(delta)


func _update(delta: float) -> void:
	var k := clampf(_t / travel, 0.0, 1.0)
	# Leaves the staff fast, eases into the target.
	var e := 1.0 - pow(1.0 - k, 1.7)
	var head := point(e)
	_mat.set_shader_parameter("head", e)
	if not _landed:
		_halo_mat.set_shader_parameter("energy", 3.0 * smoothstep(0.0, 0.12, _t))
	_halo.global_position = head
	_light.global_position = head
	_trail.global_position = head
	if k >= 1.0 and not _landed:
		_landed = true
		_burst.global_position = _to
		_burst.restart()
		_trail.emitting = false
		arrived.emit(_to)
	if _landed:
		_fade_t += delta
		var f := clampf(1.0 - _fade_t / 0.6, 0.0, 1.0)
		_mat.set_shader_parameter("fade", f)
		_halo_mat.set_shader_parameter("energy", 3.0 * (1.0 + 3.0 * exp(-_fade_t * 10.0)) * f)
		_light.light_energy = 2.5 * (1.0 + 4.0 * exp(-_fade_t * 8.0)) * f
		if _fade_t > 1.6:
			queue_free()
