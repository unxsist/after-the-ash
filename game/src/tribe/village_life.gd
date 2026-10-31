class_name VillageLife
extends Node3D
## The village's fire and light through the day: the central fire (flames, sparks, smoke and the one
## shadow-casting light), hearth smoke from the chimneys, warm lights at doors, lantern posts and the
## shrine. Everything follows `set_hour()` (eased, so the main loop may call it every frame):
##   day      a small cooking fire, thin smoke wisps from the chimneys, lights off
##   dusk     the fire roars, sparks rise, lanterns and doorways glow, smoke thickens
##   night    the fire is banked to low embers, lanterns stay lit at a lower glow
## Particles use the spell effect shaders (lit with the planet lighting) and GPT-image sheets.

const FX := "res://assets/fx/"
const PUFF := preload("res://shaders/fx/fx_puff.gdshader")
const GLOW := preload("res://shaders/fx/fx_glow.gdshader")
const FLAMES := "res://assets/textures/village/village_flames.png"

var kit: VillageKit
## Current (eased) levels, 0..1.
var flame := 0.0
var glow := 0.0
var smoke := 0.3

var _goal := {flame = 0.3, glow = 0.0, smoke = 0.3, embers = 0.3}
var _embers := 0.3
var _fire_light: OmniLight3D
var _fire_base := Vector3.ZERO
var _fire_up := Vector3.UP
var _flames: GPUParticles3D
var _sparks: GPUParticles3D
var _fire_smoke: GPUParticles3D
var _fire_smoke_mat: ShaderMaterial
var _flame_mat: ShaderMaterial
var _chimneys: Array[GPUParticles3D] = []
var _lights: Array[Dictionary] = []  # {light, energy, seed}
var _manual := false
var _t := 0.0
var _snap := true


func _ready() -> void:
	# Screenshots render slowly; drive the particles by hand with each frame's delta (like FxEffect).
	_manual = Shot.active()


## The central fire at `pos` (on the ground, world space) with `up`.
func add_fire(pos: Vector3, up: Vector3, light_height := 0.75) -> void:
	_fire_base = pos
	_fire_up = up
	var basis := _frame(up)
	var box := AABB(Vector3(-8, -1, -8), Vector3(16, 22, 16))

	# Flames: tongues of fire standing on the logs.
	var fp := _pm(18.0, 0.5, 1.1)
	_disc(fp, 0.38)
	fp.gravity = up * 0.8
	fp.angle_min = -12.0
	fp.angle_max = 12.0
	fp.scale_min = 0.55
	fp.scale_max = 1.05
	fp.scale_curve = _curve([[0.0, 0.35], [0.25, 1.0], [1.0, 0.25]])
	fp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [0.6, Color(1, 0.85, 0.7, 0.85)],
		[1.0, Color(1, 0.5, 0.3, 0)]])
	_flame_mat = _mat(GLOW, {tex = load(FLAMES), orient = 3, lift = 0.42, tex_color = 1.0, energy = 2.6,
		soft_distance = 0.15, min_pixels = 1.0})
	_flames = _particles("Flames", 30, 0.75, fp, _flame_mat, box, basis, pos + up * 0.05)

	# Sparks spiralling up out of the fire.
	var sp := _pm(22.0, 1.8, 3.8)
	_ball(sp, 0.3)
	sp.gravity = up * 0.4
	sp.damping_min = 0.4
	sp.damping_max = 0.9
	sp.turbulence_enabled = true
	sp.turbulence_noise_strength = 2.0
	sp.turbulence_noise_scale = 2.5
	sp.turbulence_influence_min = 0.1
	sp.turbulence_influence_max = 0.3
	sp.particle_flag_align_y = true
	sp.angle_max = 0.0
	sp.angle_min = 0.0
	sp.scale_min = 0.05
	sp.scale_max = 0.11
	sp.lifetime_randomness = 0.5
	sp.color_ramp = _ramp([[0.0, Color(1.0, 0.85, 0.55, 1)], [0.5, Color(1.0, 0.5, 0.15, 0.9)], [1.0, Color(0.7, 0.15, 0.0, 0)]])
	_sparks = _particles("Sparks", 70, 2.6, sp, _mat(GLOW, {tex = load(FX + "sparks.png"), cell_range = Vector2(0, 2),
		orient = 1, size_scale = Vector2(1.0, 3.5), tex_color = 1.0, energy = 5.0, min_pixels = 1.2}),
		box, basis, pos + up * 0.6)

	# Smoke: lit from below by the fire at night.
	var mp := _pm(12.0, 0.7, 1.2)
	_ball(mp, 0.25)
	mp.damping_min = 0.1
	mp.damping_max = 0.25
	mp.angular_velocity_min = -12.0
	mp.angular_velocity_max = 12.0
	mp.scale_min = 0.9
	mp.scale_max = 1.5
	mp.scale_curve = _curve([[0.0, 0.3], [0.4, 0.75], [1.0, 1.0]])
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.12, Color(1, 1, 1, 0.55)], [0.6, Color(1, 1, 1, 0.3)], [1.0, Color(1, 1, 1, 0)]])
	_fire_smoke_mat = _mat(PUFF, {puff_tex = load(FX + "smoke.png"), albedo = Color(0.62, 0.6, 0.58),
		albedo_base = Color(0.3, 0.28, 0.26), base_height = 3.0, origin = pos, axis = up, erode = 0.5,
		glow_color = VillageKit.FIRE_COLOR, glow_energy = 0.0, glow_height = 2.5, ambient = 1.0,
		soft_distance = 0.8, density_gamma = 1.2, opacity = 0.75})
	_fire_smoke = _particles("Smoke", 46, 8.0, mp, _fire_smoke_mat, box, basis, pos + up * 1.3, true)

	_fire_light = OmniLight3D.new()
	_fire_light.name = "FireLight"
	_fire_light.light_color = VillageKit.FIRE_COLOR
	_fire_light.omni_range = 18.0
	_fire_light.omni_attenuation = 1.4
	_fire_light.shadow_enabled = true
	_fire_light.shadow_blur = 1.5
	_fire_light.shadow_bias = 0.08
	_fire_light.light_size = 0.4
	add_child(_fire_light)
	_fire_light.global_position = pos + up * light_height


## Hearth smoke rising from a chimney at `pos`.
func add_chimney(pos: Vector3, up: Vector3) -> void:
	var mp := _pm(8.0, 0.35, 0.6)
	_ball(mp, 0.08)
	mp.damping_min = 0.05
	mp.damping_max = 0.15
	mp.angular_velocity_min = -10.0
	mp.angular_velocity_max = 10.0
	mp.scale_min = 0.45
	mp.scale_max = 0.7
	mp.scale_curve = _curve([[0.0, 0.3], [0.5, 0.75], [1.0, 1.0]])
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.42)], [1.0, Color(1, 1, 1, 0)]])
	var mat := _mat(PUFF, {puff_tex = load(FX + "smoke.png"), albedo = Color(0.7, 0.69, 0.67),
		albedo_base = Color(0.5, 0.48, 0.46), base_height = 2.0, origin = pos, axis = up, erode = 0.6,
		ambient = 1.05, soft_distance = 0.4, density_gamma = 1.3, opacity = 0.55})
	var p := _particles("Chimney", 14, 6.5, mp, mat, AABB(Vector3(-6, -1, -6), Vector3(12, 14, 12)), _frame(up), pos, true)
	_chimneys.append(p)


## A warm light (doorways, lanterns, the shrine). `energy` at full glow.
func add_light(pos: Vector3, energy: float, light_range: float) -> void:
	var l := OmniLight3D.new()
	l.light_color = VillageKit.FIRE_COLOR.lerp(Color(1.0, 0.75, 0.45), 0.3)
	l.omni_range = light_range
	l.omni_attenuation = 1.6
	l.shadow_enabled = false
	l.light_specular = 0.3
	l.visible = false
	add_child(l)
	l.global_position = pos
	_lights.append({light = l, energy = energy, seed = randf() * 100.0})


## Local hour (0..24) at the village: sets where the fire, smoke and lights are heading.
func set_hour(h: float) -> void:
	var dusk_on := smoothstep(16.8, 18.6, h)           # lanterns lit as the sun sets
	var dawn_off := 1.0 - smoothstep(5.2, 6.8, h)       # and put out at dawn
	var g := maxf(dusk_on, dawn_off)
	# The fire: small by day, roaring from dusk to late evening, banked to embers at night.
	var evening := smoothstep(17.2, 18.8, h) * (1.0 - smoothstep(22.0, 23.6, h))
	var morning := smoothstep(5.6, 6.6, h) * (1.0 - smoothstep(8.0, 9.0, h))
	var f := 0.22 + 0.78 * maxf(evening, morning * 0.6)
	if h >= 23.6 or h < 5.6:
		f = 0.08
	_goal.flame = f
	_goal.glow = g * (1.0 - 0.35 * (smoothstep(23.0, 24.0, h) + (1.0 - smoothstep(0.0, 4.5, h)) * float(h < 12.0)))
	_goal.smoke = clampf(0.25 + 0.5 * evening + 0.35 * morning, 0.0, 1.0) * (0.4 if f < 0.1 else 1.0)
	_goal.embers = clampf(0.3 + f * 0.7, 0.0, 1.0) if f > 0.1 else 0.55


## Jump to the goal levels without easing (screenshots, first frame).
func snap() -> void:
	_snap = true


func _process(delta: float) -> void:
	_t += delta
	var k := 1.0 if _snap else 1.0 - exp(-delta * 1.5)
	_snap = false
	flame = lerpf(flame, _goal.flame, k)
	glow = lerpf(glow, _goal.glow, k)
	smoke = lerpf(smoke, _goal.smoke, k)
	_embers = lerpf(_embers, _goal.embers, k)
	if kit:
		kit.set_glow(glow, _embers)
	var n := _t * 9.0
	var flicker := 1.0 + 0.12 * sin(n) * sin(n * 0.37 + 1.0) + 0.08 * sin(n * 2.9) + 0.05 * sin(n * 5.3)
	if _flames:
		_flames.amount_ratio = clampf(0.25 + flame * 0.75, 0.0, 1.0)
		_flame_mat.set_shader_parameter("energy", 1.2 + 1.8 * flame)
		_flames.scale = Vector3.ONE  # (size follows amount)
		_sparks.amount_ratio = clampf((flame - 0.35) * 1.6, 0.0, 1.0)
		_sparks.emitting = flame > 0.36
		_fire_smoke.amount_ratio = clampf(0.35 + smoke * 0.65, 0.0, 1.0)
		_fire_smoke_mat.set_shader_parameter("glow_energy", 1.4 * flame * (0.4 + 0.6 * glow))
		_fire_light.light_energy = (0.6 + 4.2 * flame) * flicker * (0.35 + 0.65 * glow)
		_fire_light.omni_range = 9.0 + 11.0 * flame
		_fire_light.visible = glow > 0.02 or flame > 0.5
	for c in _chimneys:
		c.amount_ratio = clampf(smoke, 0.05, 1.0)
	for d in _lights:
		var l: OmniLight3D = d.light
		l.visible = glow > 0.02
		if l.visible:
			var m: float = _t * 7.0 + d.seed
			l.light_energy = d.energy * glow * (0.88 + 0.08 * sin(m) + 0.05 * sin(m * 2.3 + 1.0))
	if _manual:
		for p in _all_particles():
			p.speed_scale = 0.0
			p.request_particles_process(delta)


func _all_particles() -> Array[GPUParticles3D]:
	var out: Array[GPUParticles3D] = []
	if _flames:
		out.append_array([_flames, _sparks, _fire_smoke])
	out.append_array(_chimneys)
	return out


# --- helpers (mirroring SpellFx's) ------------------------------------------------------------

static func _frame(up: Vector3) -> Basis:
	var u := up.normalized()
	var x := u.cross(Vector3.FORWARD if absf(u.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	return Basis(x, u, x.cross(u))


static func _mat(shader: Shader, params: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	for key in params:
		m.set_shader_parameter(key, params[key])
	return m


static func _pm(spread: float, v_min: float, v_max: float) -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3.UP
	pm.spread = spread
	pm.initial_velocity_min = v_min
	pm.initial_velocity_max = v_max
	pm.gravity = Vector3.ZERO
	pm.anim_offset_max = 1.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	return pm


static func _disc(pm: ParticleProcessMaterial, radius: float) -> void:
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = radius
	pm.emission_ring_inner_radius = 0.0
	pm.emission_ring_height = 0.05


static func _ball(pm: ParticleProcessMaterial, radius: float) -> void:
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius


static func _curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p in points:
		c.add_point(Vector2(p[0], p[1]))
	var t := CurveTexture.new()
	t.curve = c
	return t


static func _ramp(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(stops.map(func(s: Array) -> float: return s[0]))
	g.colors = PackedColorArray(stops.map(func(s: Array) -> Color: return s[1]))
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


func _particles(node_name: String, amount: int, lifetime: float, pm: ParticleProcessMaterial,
		mat: ShaderMaterial, box: AABB, basis: Basis, pos: Vector3, sort := false) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = amount
	p.lifetime = lifetime
	p.local_coords = false
	p.fixed_fps = 30
	p.preprocess = lifetime
	p.process_material = pm
	p.visibility_aabb = box
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH if sort else GPUParticles3D.DRAW_ORDER_INDEX
	var quad := QuadMesh.new()
	quad.material = mat
	p.draw_pass_1 = quad
	add_child(p)
	p.global_transform = Transform3D(basis, pos)
	# Wind drifts smoke and sparks downwind (world space, like gravity).
	var w := SpellFx.wind - basis.y * SpellFx.wind.dot(basis.y)
	pm.gravity += w * (0.35 if node_name != "Flames" else 0.05)
	return p
