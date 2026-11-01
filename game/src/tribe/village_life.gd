class_name VillageLife
extends Node3D
## The village's fire and light through the day: the central fire (flames, sparks, smoke and the one
## shadow-casting light), hearth smoke from the chimneys, glowing doorways, gourd lanterns, lantern
## posts and the shrine. Everything follows `set_hour()` (eased, so the main loop may call it every frame):
##   day      a small cooking fire, thin smoke wisps from the chimneys, lights off
##   dusk     the fire roars, sparks rise, lanterns and doorways glow, smoke thickens
##   night    the fire is banked to low embers; household by household the lights go out, a few
##            stay lit all night, the shrine's lamps never go out
## Light is cheap on purpose: only the fire (with shadows) and the shrine have real lights. Doorways,
## lanterns and the plaza get pools of firelight on the ground (decals with GPT-image light cookies,
## emission only) and soft additive halos (one MultiMesh) that read from the god camera.
## Buildings are "owners" with a bedtime: their `lit` instance uniform (village shaders), their pools
## and their halos follow it.

const FX := "res://assets/fx/"
const PUFF := preload("res://shaders/fx/fx_puff.gdshader")
const GLOW := preload("res://shaders/fx/fx_glow.gdshader")
const FLAMES := "res://assets/textures/village/village_flames.png"
const COOKIE := "res://assets/textures/village/village_cookie_%s.png"  # fire, door, lantern, window, glow
const HALO := preload("res://shaders/village/village_halo.gdshader")
## Pools of light fade out beyond this distance (m); halos stay (they are the lights seen from afar).
const POOL_FADE := 260.0
## Firelight on the ground (the cookies are grey; this tints them).
const POOL_COLOR := Color(1.0, 0.52, 0.22)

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
var _lights: Array[Dictionary] = []  # {light, energy, seed, owner}
## Buildings whose lights go out at their own bedtime: {nodes, bedtime, wake, goal, lit, halos}.
var _owners: Array[Dictionary] = []
## Ground pools: {decal, energy, owner, seed, fire} (fire = follows the flame, not the glow).
var _pools: Array[Dictionary] = []
## Halos: one MultiMesh; per instance {pos, size, owner, seed}, written at build() time.
var _halo_list: Array[Dictionary] = []
var _halos: MultiMeshInstance3D
var _halo_mat: ShaderMaterial
var _fire_pools: Array[Decal] = []
var _fireflies: GPUParticles3D
var _firefly_mat: ShaderMaterial
var _hour := 12.0
var _rng := RandomNumberGenerator.new()
var _manual := false
var _t := 0.0
var _snap := true


func _init() -> void:
	_rng.seed = 7177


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
	_fire_smoke_mat = _mat(PUFF, {puff_tex = load(FX + "smoke.png"), albedo = Color(0.6, 0.6, 0.6),
		albedo_base = Color(0.34, 0.32, 0.3), base_height = 3.0, origin = pos, axis = up, erode = 0.6,
		glow_color = VillageKit.FIRE_COLOR, glow_energy = 0.0, glow_height = 1.8, ambient = 1.0,
		soft_distance = 0.8, density_gamma = 1.5, opacity = 0.42})
	_fire_smoke = _particles("Smoke", 60, 8.0, mp, _fire_smoke_mat, box, basis, pos + up * 1.4, true)

	# Firelight on the ground: the bright ring around the fire and a wide soft halo over the plaza
	# and the nearest walls.
	for spec in [["fire", 12.0, 0.85, 5.0], ["glow", 28.0, 0.2, 9.0]]:
		var d := add_pool(pos + up * 0.4, up, basis.z, spec[0], spec[1], spec[2], -1, spec[3])
		_pools[_pools.size() - 1].fire = true
		_fire_pools.append(d)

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
	mp.scale_min = 0.6
	mp.scale_max = 0.95
	mp.scale_curve = _curve([[0.0, 0.3], [0.5, 0.75], [1.0, 1.0]])
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.42)], [1.0, Color(1, 1, 1, 0)]])
	var mat := _mat(PUFF, {puff_tex = load(FX + "smoke.png"), albedo = Color(0.7, 0.69, 0.67),
		albedo_base = Color(0.5, 0.48, 0.46), base_height = 2.0, origin = pos, axis = up, erode = 0.6,
		ambient = 1.05, soft_distance = 0.4, density_gamma = 1.3, opacity = 0.55})
	var p := _particles("Chimney", 16, 8.0, mp, mat, AABB(Vector3(-7, -1, -7), Vector3(14, 16, 14)), _frame(up), pos, true)
	_chimneys.append(p)


## A building whose lights follow a bedtime (local hour, 18..30; past 24 = after midnight) and wake
## time (local hour 3..7, or 0 = sleeps until the lights are put out at dawn). `nodes` get the `lit`
## instance uniform. Returns the owner index for add_pool / add_halo / add_light.
func add_owner(nodes: Array, bedtime: float, wake := 0.0) -> int:
	_owners.append({nodes = nodes, bedtime = bedtime, wake = wake, goal = 1.0, lit = -1.0})
	return _owners.size() - 1


## A household's bedtime: most go to sleep in the late evening, some after midnight, a few keep a
## light burning all night.
func random_bedtime() -> float:
	var x := _rng.randf()
	if x < 0.45:
		return _rng.randf_range(21.6, 23.4)
	if x < 0.8:
		return _rng.randf_range(23.4, 25.5)
	return 31.0


## Fireflies drifting over the gardens from dusk to the small hours: one emitter, spawning at
## `points` (world positions a little above the plants), wandering on turbulence, blinking.
func add_fireflies(points: PackedVector3Array, center_pos: Vector3, up: Vector3) -> void:
	if points.is_empty():
		return
	var basis := _frame(up)
	var inv := Transform3D(basis, center_pos).affine_inverse()
	var img := Image.create(points.size(), 1, false, Image.FORMAT_RGBF)
	for i in points.size():
		var q := inv * points[i]
		img.set_pixel(i, 0, Color(q.x, q.y, q.z))
	var pm := _pm(180.0, 0.05, 0.25)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINTS
	pm.emission_point_texture = ImageTexture.create_from_image(img)
	pm.emission_point_count = points.size()
	pm.gravity = up * 0.03
	pm.damping_min = 0.2
	pm.damping_max = 0.5
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.2
	pm.turbulence_noise_scale = 4.0
	pm.turbulence_noise_speed_random = 0.4
	pm.turbulence_influence_min = 0.05
	pm.turbulence_influence_max = 0.15
	pm.scale_min = 0.035
	pm.scale_max = 0.055
	pm.lifetime_randomness = 0.4
	# Blink: two soft pulses over a life.
	pm.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [0.3, Color(1, 1, 1, 0.15)],
		[0.45, Color(1, 1, 1, 0.0)], [0.62, Color(1, 1, 1, 0.9)], [0.8, Color(1, 1, 1, 0.1)], [1.0, Color(1, 1, 1, 0)]])
	_firefly_mat = _mat(GLOW, {tex = load(FX + "sparkle.png"), orient = 0, tex_color = 0.0, energy = 2.6,
		min_pixels = 0.9, soft_distance = 0.05})
	_firefly_mat.set_shader_parameter("intensity", 1.0)
	var box := AABB(Vector3(-70, -12, -70), Vector3(140, 30, 140))
	_fireflies = _particles("Fireflies", mini(points.size(), 90), 5.0, pm, _firefly_mat, box, basis, center_pos)
	# (they hover; the wind _particles() adds would carry them out over the sea)
	pm.gravity = up * 0.02
	(_fireflies.draw_pass_1 as QuadMesh).material = _firefly_mat
	_fireflies.process_material = pm
	# (the quads tint from the colour ramp's alpha; their colour is the firefly's)
	pm.color = Color(0.78, 1.0, 0.42)
	_fireflies.amount_ratio = 0.0


## A pool of light on the ground (a decal light cookie, emission only): `kind` is a cookie (fire,
## door, lantern, window, glow), `pos` its centre on the ground, `forward` where the cookie's bottom
## edge points (the door spill fans out that way), `size` across in metres, `height` of the box.
func add_pool(pos: Vector3, up: Vector3, forward: Vector3, kind: String, size: float, energy: float,
		owner := -1, height := 4.0) -> Decal:
	var d := Decal.new()
	d.name = "Pool_" + kind
	d.texture_emission = load(COOKIE % kind)
	d.albedo_mix = 0.0
	d.modulate = Color(POOL_COLOR.r, POOL_COLOR.g, POOL_COLOR.b, 0.0)
	d.emission_energy = 0.0
	d.size = Vector3(size, height, size)
	d.upper_fade = 0.35
	d.lower_fade = 0.35
	d.normal_fade = 0.0
	d.distance_fade_enabled = true
	d.distance_fade_begin = POOL_FADE
	d.distance_fade_length = 60.0
	d.visible = false
	add_child(d)
	var y := up.normalized()
	var z := forward - y * y.dot(forward)
	z = z.normalized() if z.length() > 1e-4 else _frame(y).z
	d.global_transform = Transform3D(Basis(y.cross(z), y, z).orthonormalized(), pos)
	_pools.append({decal = d, energy = energy, owner = owner, seed = _rng.randf() * 100.0, fire = false})
	return d


## A soft glow around a light seen from afar (a lantern, a lamp, a lit doorway): `size` in metres,
## `strength` 0..1.
func add_halo(pos: Vector3, size: float, owner := -1, strength := 1.0) -> void:
	_halo_list.append({pos = pos, size = size, owner = owner, seed = _rng.randf(), strength = strength})


## A real light (only the shrine and a few hearths: everything else is pools and halos).
func add_light(pos: Vector3, energy: float, light_range: float, owner := -1) -> void:
	var l := OmniLight3D.new()
	l.light_color = VillageKit.FIRE_COLOR.lerp(Color(1.0, 0.75, 0.45), 0.3)
	l.omni_range = light_range
	l.omni_attenuation = 1.6
	l.shadow_enabled = false
	l.light_specular = 0.3
	l.visible = false
	l.distance_fade_enabled = true
	l.distance_fade_begin = 280.0
	l.distance_fade_length = 60.0
	add_child(l)
	l.global_position = pos
	_lights.append({light = l, energy = energy, seed = randf() * 100.0, owner = owner})


## Builds the halo MultiMesh (call once everything is added).
func finish() -> void:
	if _halo_list.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_halo_mat = ShaderMaterial.new()
	_halo_mat.shader = HALO
	_halo_mat.set_shader_parameter("tex", load(COOKIE % "glow"))
	_halo_mat.set_shader_parameter("color", POOL_COLOR)
	quad.material = _halo_mat
	mm.mesh = quad
	mm.instance_count = _halo_list.size()
	var origin: Vector3 = _halo_list[0].pos
	var aabb := AABB()
	for i in _halo_list.size():
		var h: Dictionary = _halo_list[i]
		var p: Vector3 = h.pos - origin
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
		mm.set_instance_custom_data(i, Color(1.0 if int(h.owner) < 0 else 0.0, h.size, h.seed, h.strength))
		aabb = AABB(p, Vector3.ZERO) if i == 0 else aabb.expand(p)
	_halos = MultiMeshInstance3D.new()
	_halos.name = "Halos"
	_halos.multimesh = mm
	_halos.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halos.custom_aabb = aabb.grow(4.0)
	add_child(_halos)
	_halos.global_position = origin
	for o in _owners:
		o.halos = []
	for i in _halo_list.size():
		var ow: int = _halo_list[i].owner
		if ow >= 0:
			_owners[ow].halos.append(i)


## Local hour (0..24) at the village: sets where the fire, smoke and lights are heading.
func set_hour(h: float) -> void:
	_hour = h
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
	_goal.glow = g
	_goal.smoke = clampf(0.25 + 0.5 * evening + 0.35 * morning, 0.0, 1.0) * (0.4 if f < 0.1 else 1.0)
	_goal.embers = clampf(0.3 + f * 0.7, 0.0, 1.0) if f > 0.1 else 0.55
	# Households: lit from dusk until their bedtime, early risers light up again before dawn.
	var hh := h if h >= 12.0 else h + 24.0
	for o in _owners:
		var awake := hh < float(o.bedtime)
		if float(o.wake) > 0.0 and h < 12.0 and h >= float(o.wake):
			awake = true
		o.goal = 1.0 if awake else 0.0


## Jump to the goal levels without easing (screenshots, first frame).
func snap() -> void:
	_snap = true


func _process(delta: float) -> void:
	_t += delta
	var k := 1.0 if _snap else 1.0 - exp(-delta * 1.5)
	var k_owner := 1.0 if _snap else 1.0 - exp(-delta * 0.8)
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
		# (banked at night: a few low tongues over the embers)
		_flames.amount_ratio = clampf(0.12 + flame * 0.88, 0.0, 1.0)
		_flame_mat.set_shader_parameter("energy", 0.7 + 2.3 * flame)
		_sparks.amount_ratio = clampf((flame - 0.35) * 1.6, 0.0, 1.0)
		_sparks.emitting = flame > 0.36
		_fire_smoke.amount_ratio = clampf(0.35 + smoke * 0.65, 0.0, 1.0)
		_fire_smoke_mat.set_shader_parameter("glow_energy", 0.55 * flame * (0.4 + 0.6 * glow))
		_fire_light.light_energy = (0.6 + 4.2 * flame) * flicker * (0.35 + 0.65 * glow)
		# (the range only steps, so the cached shadow isn't re-rendered every frame)
		var rng_goal := snappedf(9.0 + 11.0 * flame, 0.5)
		if absf(_fire_light.omni_range - rng_goal) > 0.25:
			_fire_light.omni_range = rng_goal
		_fire_light.visible = glow > 0.02 or flame > 0.5
	for c in _chimneys:
		# A thin wisp from every hearth all day (the sign of a home from above), thicker at dusk.
		c.amount_ratio = clampf(0.45 + 0.55 * smoke, 0.05, 1.0)
	if _fireflies:
		# Out from dusk until the small hours.
		var night := glow * (1.0 - smoothstep(26.0, 28.5, _hour if _hour >= 12.0 else _hour + 24.0))
		_fireflies.amount_ratio = clampf(night, 0.0, 1.0)
		_fireflies.emitting = night > 0.05
	# Households going to bed (and waking).
	for o in _owners:
		var lit := lerpf(maxf(float(o.lit), 0.0), float(o.goal), k_owner)
		if absf(lit - float(o.lit)) > 0.004 or (o.lit < 0.0):
			o.lit = lit
			for node: GeometryInstance3D in o.nodes:
				node.set_instance_shader_parameter("lit", lit)
			if _halos:
				var mm := _halos.multimesh
				for i: int in o.get("halos", []):
					var c := mm.get_instance_custom_data(i)
					c.r = lit
					mm.set_instance_custom_data(i, c)
	if _halos:
		_halo_mat.set_shader_parameter("energy", 3.0 * glow)
		_halos.visible = glow > 0.01
	for d in _lights:
		var l: OmniLight3D = d.light
		var on := glow * (_owner_lit(d.owner))
		l.visible = on > 0.02
		if l.visible:
			var m: float = _t * 7.0 + d.seed
			l.light_energy = d.energy * on * (0.88 + 0.08 * sin(m) + 0.05 * sin(m * 2.3 + 1.0))
	for p in _pools:
		var dc: Decal = p.decal
		var level: float
		if p.fire:
			level = (0.25 + 0.75 * flame) * glow * flicker
		else:
			var m: float = _t * 6.3 + p.seed
			level = glow * _owner_lit(p.owner) * (0.9 + 0.06 * sin(m) + 0.04 * sin(m * 2.7 + 1.0))
		dc.visible = level > 0.01
		if dc.visible:
			dc.emission_energy = p.energy * level
	if _manual:
		for p in _all_particles():
			p.speed_scale = 0.0
			p.request_particles_process(delta)


func _owner_lit(o: int) -> float:
	return 1.0 if o < 0 else maxf(float(_owners[o].lit), 0.0)


func _all_particles() -> Array[GPUParticles3D]:
	var out: Array[GPUParticles3D] = []
	if _flames:
		out.append_array([_flames, _sparks, _fire_smoke])
	out.append_array(_chimneys)
	if _fireflies:
		out.append(_fireflies)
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
