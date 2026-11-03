class_name HeroineStreak
extends Node3D
## The light that leaves Liora's staff when she casts: it arcs over the land to the target in the spell's
## colour, a white-hot head with a long thinning tail, two threads of light braided around it, sparks
## (and, per element, leaves, droplets, embers or dust) shed along the way, and a moving light that
## brushes the ground beneath it. Emits `arrived` when it lands, then fades and frees itself.
## World-space: add it under the scene (not under Liora) so it doesn't move with her.
## Milestone 6: brighter (shaders/fx/fx_streak.gdshader); `power` scales its width and light (1 = rain,
## 1.6 = volcano), `element` picks what it sheds (SpellDefs.Element, or -1 for sparks only).
## Milestone 7: glide() is Liora herself as light (the spirit glide): the same beam along a path that
## follows the land, eased in and out, with a longer trail of sparks and leaves and a soft burst where it
## comes down; puff() is the shimmer of light (and leaves) as she dissolves and re-forms.

signal arrived(target: Vector3)

const STREAK := preload("res://shaders/fx/fx_streak.gdshader")
const GLIDE_STREAK := preload("res://shaders/heroine/heroine_glide.gdshader")
const SPRITE := preload("res://shaders/fx/fx_sprite.gdshader")
const HALO := preload("res://shaders/heroine/heroine_halo.gdshader")
const GLOW := preload("res://shaders/fx/fx_glow.gdshader")
const SEGMENTS := 72

var color := Color(1.0, 0.6, 0.25)
var travel := 0.8
var power := 1.0
var element := -1
var _from: Vector3
var _ctrl: Vector3
var _to: Vector3
var _t := 0.0
var _landed := false
var _fade_t := 0.0
var _mat: ShaderMaterial
var _threads: Array[ShaderMaterial] = []
var _bits: GPUParticles3D
var _halo_mat: ShaderMaterial
var _halo: MeshInstance3D
var _light: OmniLight3D
var _trail: GPUParticles3D
var _burst: GPUParticles3D
## The glide's path (world points) and the distance along it at each point; empty for a cast's arc.
var _path := PackedVector3Array()
var _cum := PackedFloat32Array()
var _leaf_burst: GPUParticles3D
## The head's glow (a glide's is softer: it is seen close, leaving her body).
var _head_energy := 6.0


static func launch(parent: Node, from: Vector3, to: Vector3, col: Color, p_power := 1.0, p_element := -1) -> HeroineStreak:
	var s := HeroineStreak.new()
	s.name = "HeroineStreak"
	s.power = clampf(p_power, 0.5, 2.0)
	s.element = p_element
	parent.add_child(s)
	s._start(from, to, col)
	return s


## Milestone 7, the spirit glide: Liora as a streak of light along `path` (world points over the land),
## `time` seconds from end to end, easing in and out. `arrived` fires at the end of the path.
static func glide(parent: Node, path: PackedVector3Array, col: Color, time: float) -> HeroineStreak:
	var s := HeroineStreak.new()
	s.name = "HeroineGlide"
	s.power = 1.2
	s.element = SpellDefs.Element.BLOOM
	parent.add_child(s)
	s._start_glide(path, col, time)
	return s


## A shimmer of light rising from (and with `leaves`, a swirl of leaves around) a body standing at `pos`
## on the planet (`up` = the local up): the spirit glide's dissolve and re-forming. Frees itself.
static func puff(parent: Node, pos: Vector3, up: Vector3, col: Color, leaves := false) -> Node3D:
	var holder := Node3D.new()
	holder.name = "HeroinePuff"
	parent.add_child(holder)
	var u := up.normalized()
	var side := u.cross(Vector3.RIGHT if absf(u.x) < 0.9 else Vector3.FORWARD).normalized()
	holder.global_transform = Transform3D(Basis(side, u, side.cross(u)), pos)
	var bright := Color(minf(col.r * 1.4 + 0.3, 2.0), minf(col.g * 1.4 + 0.3, 2.0), minf(col.b * 1.4 + 0.3, 2.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.24, 0.8, 0.24)
	pm.direction = Vector3.UP
	pm.spread = 45.0 if not leaves else 80.0
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.7 if not leaves else 2.6
	pm.gravity = u * 0.3
	pm.damping_min = 0.8
	pm.damping_max = 1.8
	pm.scale_min = 0.03
	pm.scale_max = 0.07
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.15, 0.7, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), bright, Color(0.75, 0.95, 0.5, 0.7), Color(0.6, 0.9, 0.4, 0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var p := GPUParticles3D.new()
	p.amount = 90
	p.lifetime = 1.4
	p.one_shot = true
	p.explosiveness = 0.7
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.position = Vector3(0, 0.85, 0)
	p.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 8, 8))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = GLOW
	m.set_shader_parameter("tex", load("res://assets/fx/sparkle.png"))
	m.set_shader_parameter("energy", 3.5)
	m.set_shader_parameter("min_pixels", 1.4)
	m.set_shader_parameter("soft_distance", 0.05)
	var quad := QuadMesh.new()
	quad.material = m
	p.draw_pass_1 = quad
	holder.add_child(p)
	p.emitting = true
	if leaves:
		var lp := _leaf_particles(u, 26)
		lp.position = Vector3(0, 0.5, 0)
		holder.add_child(lp)
		lp.emitting = true
	var light := OmniLight3D.new()
	light.light_color = col.lerp(Color.WHITE, 0.3)
	light.omni_range = 6.0
	light.omni_attenuation = 1.4
	light.position = Vector3(0, 1.0, 0)
	light.light_energy = 0.0
	holder.add_child(light)
	var tw := holder.create_tween()
	tw.tween_property(light, "light_energy", 3.0, 0.12)
	tw.tween_property(light, "light_energy", 0.0, 0.9)
	tw.tween_interval(1.4)
	tw.tween_callback(holder.queue_free)
	return holder


## A burst of leaves thrown out and drifting down (gravity along -up).
static func _leaf_particles(up: Vector3, amount: int) -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = 0.5
	pm.emission_ring_inner_radius = 0.1
	pm.emission_ring_height = 0.6
	pm.direction = Vector3.UP
	pm.spread = 70.0
	pm.initial_velocity_min = 1.2
	pm.initial_velocity_max = 2.8
	pm.gravity = -up * 1.1
	pm.tangential_accel_min = 1.0
	pm.tangential_accel_max = 2.5
	pm.damping_min = 0.6
	pm.damping_max = 1.2
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.angular_velocity_min = -220.0
	pm.angular_velocity_max = 220.0
	pm.scale_min = 0.12
	pm.scale_max = 0.22
	pm.anim_offset_max = 1.0
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.1, 0.75, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = 2.0
	p.one_shot = true
	p.explosiveness = 0.85
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.visibility_aabb = AABB(Vector3(-6, -3, -6), Vector3(12, 9, 12))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = SPRITE
	m.set_shader_parameter("tex", load("res://assets/fx/leaves.png"))
	m.set_shader_parameter("min_pixels", 1.0)
	var quad := QuadMesh.new()
	quad.material = m
	p.draw_pass_1 = quad
	return p


func _start_glide(path: PackedVector3Array, col: Color, time: float) -> void:
	global_transform = Transform3D.IDENTITY
	color = col
	_path = path
	_cum.resize(path.size())
	_cum[0] = 0.0
	for i in range(1, path.size()):
		_cum[i] = _cum[i - 1] + path[i].distance_to(path[i - 1])
	var length := maxf(_cum[_cum.size() - 1], 0.01)
	_from = path[0]
	_to = path[path.size() - 1]
	travel = maxf(time, 0.2)
	var ts := PackedFloat32Array()
	for i in path.size():
		ts.append(_cum[i] / length)
	_build_ribbon(length, ts, GLIDE_STREAK)
	# A glide is Liora herself: a wider, softer beam with a long trail, its front end fading in.
	_mat.set_shader_parameter("head_soft", clampf(0.9 / length, 0.002, 0.2))
	_mat.set_shader_parameter("width", 0.65)
	_mat.set_shader_parameter("tail_length", clampf(22.0 / length, 0.08, 0.8))
	# Warmer than a cast's white-hot beam: the gold should show (energy over ~8 clips to white).
	_mat.set_shader_parameter("energy", 6.5)
	_mat.set_shader_parameter("min_pixels", 11.0)
	for tm in _threads:
		tm.set_shader_parameter("energy", 5.0)
		tm.set_shader_parameter("head_soft", clampf(0.9 / length, 0.002, 0.2))
		tm.set_shader_parameter("color", col.lerp(Color(0.85, 1.0, 0.6), 0.5))
		tm.set_shader_parameter("helix", 0.32)
		tm.set_shader_parameter("turns", clampf(length / 2.4, 2.0, 160.0))
		tm.set_shader_parameter("tail_length", clampf(12.0 / length, 0.05, 0.6))
	var bright := Color(minf(col.r * 1.5 + 0.3, 2.0), minf(col.g * 1.5 + 0.3, 2.0), minf(col.b * 1.5 + 0.3, 2.0))
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO
	_halo_mat.set_shader_parameter("tex", load("res://assets/fx/soft_glow.png"))
	_halo_mat.set_shader_parameter("color", bright)
	_head_energy = 3.5
	_halo_mat.set_shader_parameter("size", 0.6)
	_halo_mat.set_shader_parameter("min_pixels", 16.0)
	_halo_mat.set_shader_parameter("energy", _head_energy)
	_halo = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.material = _halo_mat
	_halo.mesh = q
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halo.extra_cull_margin = 4.0
	add_child(_halo)
	_light = OmniLight3D.new()
	_light.light_color = col.lerp(Color.WHITE, 0.25)
	_light.light_energy = 3.5
	_light.omni_range = 9.0
	_light.omni_attenuation = 1.5
	add_child(_light)
	_trail = _sparks(160, 1.4, 0.4, 0.05, 0.12, bright)
	_trail.emitting = true
	_bits = _element_bits(bright)
	_burst = _sparks(110, 1.2, 2.6, 0.06, 0.15, bright)
	_burst.one_shot = true
	_burst.explosiveness = 0.95
	_burst.emitting = false
	_update(0.0)


## Where the light's head is now (world space).
func head_position() -> Vector3:
	return point(_eased())


func _eased() -> float:
	var k := clampf(_t / travel, 0.0, 1.0)
	if _path.is_empty():
		return 1.0 - pow(1.0 - k, 1.7)  # a cast leaves the staff fast and eases into the target
	return _ease_in_out(k)


## The glide's progress for time k (both 0..1): speeding up over the first quarter, cruising, slowing over
## the last quarter.
static func _ease_in_out(k: float, a := 0.25, b := 0.25) -> float:
	var vp := 1.0 / (1.0 - 0.5 * a - 0.5 * b)
	if k < a:
		return 0.5 * vp * k * k / a
	if k > 1.0 - b:
		var u := 1.0 - k
		return 1.0 - 0.5 * vp * u * u / b
	return vp * (k - 0.5 * a)


func _start(from: Vector3, to: Vector3, col: Color) -> void:
	global_transform = Transform3D.IDENTITY
	color = col
	_from = from
	_to = to
	var up := ((from + to) * 0.5).normalized()
	var dist := from.distance_to(to)
	_ctrl = (from + to) * 0.5 + up * clampf(dist * 0.32, 0.8, 34.0)
	travel = clampf(0.3 + dist / 42.0, 0.35, 1.5)
	var ts := PackedFloat32Array()
	for i in SEGMENTS + 1:
		ts.append(float(i) / SEGMENTS)
	_build_ribbon(dist, ts)
	var bright := Color(minf(col.r * 1.5 + 0.3, 2.0), minf(col.g * 1.5 + 0.3, 2.0), minf(col.b * 1.5 + 0.3, 2.0))
	# The head: a soft hot glow that never shrinks below a few pixels.
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO
	_halo_mat.set_shader_parameter("tex", load("res://assets/fx/soft_glow.png"))
	_halo_mat.set_shader_parameter("color", bright)
	_halo_mat.set_shader_parameter("size", 0.75 * power)
	_halo_mat.set_shader_parameter("min_pixels", 14.0)
	_halo_mat.set_shader_parameter("energy", 6.0)
	_halo = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.material = _halo_mat
	_halo.mesh = q
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halo.extra_cull_margin = 4.0
	add_child(_halo)
	_light = OmniLight3D.new()
	_light.light_color = col.lerp(Color.WHITE, 0.25)
	_light.light_energy = 4.0 * power
	_light.omni_range = 10.0 * power
	_light.omni_attenuation = 1.5
	add_child(_light)
	_trail = _sparks(int(90 * power), 1.0, 0.25, 0.06, 0.13, bright)
	_trail.emitting = true
	_bits = _element_bits(bright)
	_burst = _sparks(int(90 * power), 1.1, 3.2, 0.07, 0.18, bright)
	_burst.one_shot = true
	_burst.explosiveness = 0.95
	_burst.emitting = false
	_update(0.0)


## The ribbon through point(t) at each of `ts` (0..1 along the path).
func _build_ribbon(dist: float, ts: PackedFloat32Array, shader: Shader = STREAK) -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var segments := ts.size() - 1
	for i in segments + 1:
		var t := ts[i]
		var p := point(t)
		var tn := (point(minf(t + 0.01, 1.0)) - point(maxf(t - 0.01, 0.0))).normalized()
		for side in 2:
			verts.append(p)
			normals.append(tn)
			uvs.append(Vector2(t, side))
		if i < segments:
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
	_mat.shader = shader
	var tail := clampf(7.0 / maxf(dist, 1.0), 0.2, 0.65)
	_mat.set_shader_parameter("color", color)
	_mat.set_shader_parameter("width", clampf(0.42 + dist * 0.01, 0.45, 1.8) * power)
	_mat.set_shader_parameter("tail_length", tail)
	_mat.set_shader_parameter("energy", 14.0)
	_mat.set_shader_parameter("min_pixels", 9.0)
	mesh.surface_set_material(0, _mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 8.0
	add_child(mi)
	# Two thin threads of paler light braided around the beam.
	for k in 2:
		var tm := ShaderMaterial.new()
		tm.shader = shader
		tm.set_shader_parameter("color", color.lerp(Color.WHITE, 0.45))
		tm.set_shader_parameter("width", 0.09 * power)
		tm.set_shader_parameter("tail_length", tail * 0.8)
		tm.set_shader_parameter("energy", 7.0)
		tm.set_shader_parameter("min_pixels", 2.0)
		tm.set_shader_parameter("helix", clampf(0.3 + dist * 0.008, 0.3, 1.0) * power)
		tm.set_shader_parameter("turns", clampf(dist / 3.0, 3.0, 18.0))
		tm.set_shader_parameter("phase", PI * k)
		var tmi := MeshInstance3D.new()
		tmi.mesh = mesh
		tmi.material_override = tm
		tmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tmi.extra_cull_margin = 8.0
		add_child(tmi)
		_threads.append(tm)


## Point on the arc (quadratic Bezier), t in 0..1; for a glide, at fraction t of the path's length.
func point(t: float) -> Vector3:
	if not _path.is_empty():
		var at := clampf(t, 0.0, 1.0) * _cum[_cum.size() - 1]
		var i := clampi(_cum.bsearch(at) - 1, 0, _path.size() - 2)
		var seg := _cum[i + 1] - _cum[i]
		return _path[i].lerp(_path[i + 1], clampf((at - _cum[i]) / seg, 0.0, 1.0) if seg > 1e-6 else 0.0)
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


## What the beam sheds along its way: leaves for Bloom, droplets for Tide, embers for Ember, dust motes
## for Stone (none without an element).
func _element_bits(bright: Color) -> GPUParticles3D:
	if element < 0:
		return null
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 0.8
	pm.damping_min = 0.5
	pm.damping_max = 1.0
	pm.anim_offset_max = 1.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.15, 0.75, 1.0])
	var m := ShaderMaterial.new()
	var down := -((_from + _to) * 0.5).normalized()
	var amount := 30
	match element:
		SpellDefs.Element.BLOOM:
			pm.gravity = down * 1.2
			pm.angular_velocity_min = -240.0
			pm.angular_velocity_max = 240.0
			pm.scale_min = 0.14
			pm.scale_max = 0.24
			g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
			m.shader = SPRITE
			m.set_shader_parameter("tex", load("res://assets/fx/leaves.png"))
			m.set_shader_parameter("min_pixels", 1.0)
		SpellDefs.Element.TIDE:
			pm.gravity = down * 6.0
			pm.scale_min = 0.05
			pm.scale_max = 0.1
			pm.angle_max = 0.0
			pm.angle_min = 0.0
			g.colors = PackedColorArray([Color(0.8, 0.95, 1.0, 0), Color(0.85, 0.95, 1.0, 1), Color(0.6, 0.85, 1.0, 0.8), Color(0.5, 0.8, 1.0, 0)])
			m.shader = GLOW
			m.set_shader_parameter("tex", load("res://assets/fx/sparkle.png"))
			m.set_shader_parameter("emissive", 0.4)
			m.set_shader_parameter("lit_sun", 3.0)
			m.set_shader_parameter("energy", 3.0)
			m.set_shader_parameter("min_pixels", 1.2)
			amount = 50
		SpellDefs.Element.EMBER:
			pm.gravity = -down * 0.8
			pm.scale_min = 0.05
			pm.scale_max = 0.12
			g.colors = PackedColorArray([Color(1.0, 0.85, 0.5, 0), Color(1.0, 0.75, 0.4, 1), Color(1.0, 0.4, 0.12, 0.8), Color(0.7, 0.15, 0.0, 0)])
			m.shader = GLOW
			m.set_shader_parameter("tex", load("res://assets/fx/sparks.png"))
			m.set_shader_parameter("cell_range", Vector2(2, 2))
			m.set_shader_parameter("tex_color", 1.0)
			m.set_shader_parameter("energy", 4.0)
			m.set_shader_parameter("min_pixels", 1.2)
			amount = 50
		_:
			pm.gravity = down * 0.4
			pm.scale_min = 0.05
			pm.scale_max = 0.1
			pm.angle_max = 0.0
			pm.angle_min = 0.0
			g.colors = PackedColorArray([Color(bright, 0), bright, Color(color, 0.7), Color(color, 0)])
			m.shader = GLOW
			m.set_shader_parameter("tex", load("res://assets/fx/sparkle.png"))
			m.set_shader_parameter("energy", 3.0)
			m.set_shader_parameter("min_pixels", 1.2)
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var p := GPUParticles3D.new()
	p.amount = int(amount * power)
	p.lifetime = 1.3
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.visibility_aabb = AABB(Vector3(-200, -200, -200), Vector3(400, 400, 400))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.material = m
	p.draw_pass_1 = quad
	p.emitting = true
	add_child(p)
	return p


func _process(delta: float) -> void:
	_t += delta
	_update(delta)


func _update(delta: float) -> void:
	var k := clampf(_t / travel, 0.0, 1.0)
	var e := _eased()
	var head := point(e)
	_mat.set_shader_parameter("head", e)
	for tm in _threads:
		tm.set_shader_parameter("head", e)
	if not _landed:
		_halo_mat.set_shader_parameter("energy", _head_energy * smoothstep(0.0, 0.1, _t) * (1.0 + 0.15 * sin(_t * 40.0)))
	_halo.global_position = head
	_light.global_position = head
	_trail.global_position = head
	if _bits:
		_bits.global_position = head
	if k >= 1.0 and not _landed:
		_landed = true
		_burst.global_position = _to
		_burst.restart()
		if not _path.is_empty():
			# The glide comes down in a soft swirl of leaves.
			_leaf_burst = _leaf_particles(_to.normalized(), 30)
			add_child(_leaf_burst)
			_leaf_burst.global_position = _to
			_leaf_burst.emitting = true
		_trail.emitting = false
		if _bits:
			_bits.emitting = false
		arrived.emit(_to)
	if _landed:
		_fade_t += delta
		var f := clampf(1.0 - _fade_t / 0.6, 0.0, 1.0)
		_mat.set_shader_parameter("fade", f)
		for tm in _threads:
			tm.set_shader_parameter("fade", f)
		_halo_mat.set_shader_parameter("energy", _head_energy * (1.0 + 4.0 * exp(-_fade_t * 10.0)) * f)
		_light.light_energy = 4.0 * power * (1.0 + 4.0 * exp(-_fade_t * 8.0)) * f
		if _fade_t > (2.4 if _leaf_burst else 1.6):
			queue_free()
