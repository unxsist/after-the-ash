class_name AshWindFx
extends FxEffect
## The ash wind's look (Mission 2, AshWind): a drifting wall of grey dust across the front, a veil of fine ash
## skimming the ground ahead of it and a few towering billows that read from the village on the horizon. Built
## from SpellFx's puff shader and the GPT-image ash sheets (assets/fx/ash_puffs.png, dust.png), lit like every
## other plume. Particle counts scale with GameSettings.quality (SpellFx.quality_scale()). Runs until the wind
## stops; follow() moves it with the front and sets its strength every frame.

const ASH := Color(0.6, 0.58, 0.55)
const ASH_DARK := Color(0.42, 0.4, 0.38)

var _wall: GPUParticles3D
var _fine: GPUParticles3D
var _tower: GPUParticles3D
var _mats: Array[ShaderMaterial] = []
var _width := 34.0


func _init() -> void:
	duration = -1.0
	fade_in = 3.0
	fade_out = 4.0
	intensity = 0.0


func _ready() -> void:
	_build()
	super._ready()


func _build() -> void:
	var qs := SpellFx.quality_scale()
	var w := _width
	var box := AABB(Vector3(-w - 40.0, -12.0, -w - 20.0), Vector3(w * 2.0 + 80.0, 60.0, w * 2.0 + 40.0))
	var puffs := SpellFx._tex(SpellFx._ash_sheet())
	# The wall: big billows rolling forward across the whole front.
	var wp := SpellFx._pm(Vector3(1, 0.12, 0), 18.0, 2.0, 3.6)
	wp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	wp.emission_box_extents = Vector3(w * 0.25, 3.0, w * 0.95)
	wp.damping_min = 0.05
	wp.damping_max = 0.2
	wp.angular_velocity_min = -10.0
	wp.angular_velocity_max = 10.0
	wp.scale_min = 7.0
	wp.scale_max = 14.0
	wp.scale_curve = SpellFx._curve([[0.0, 0.5], [1.0, 1.0]])
	wp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 0.9)], [0.7, Color(1, 1, 1, 0.6)], [1.0, Color(1, 1, 1, 0)]])
	var wall_mat := _puff(puffs, ASH, ASH_DARK, 0.55, 0.9)
	_wall = SpellFx._particles(self, "Wall", int(110 * qs), 9.0, wp, wall_mat, box, true)
	_wall.position = Vector3(0, 3.5, 0)
	add_emitter(_wall)
	# Fine ash skimming the ground ahead of the wall, fast.
	var fp := SpellFx._pm(Vector3(1, 0.04, 0), 10.0, 4.0, 6.5)
	fp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fp.emission_box_extents = Vector3(w * 0.4, 1.0, w)
	fp.angular_velocity_min = -30.0
	fp.angular_velocity_max = 30.0
	fp.scale_min = 1.6
	fp.scale_max = 4.0
	fp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.8)], [0.75, Color(1, 1, 1, 0.5)], [1.0, Color(1, 1, 1, 0)]])
	var fine_mat := _puff(SpellFx._tex("dust.png"), ASH * 1.08, ASH, 0.35, 0.55)
	_fine = SpellFx._particles(self, "Fine", int(320 * qs), 4.5, fp, fine_mat, box)
	_fine.position = Vector3(2.0, 1.0, 0)
	add_emitter(_fine)
	# A few towering billows, so the front stands on the horizon from the village.
	var tp := SpellFx._pm(Vector3(0.6, 1, 0), 20.0, 0.8, 1.6)
	tp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	tp.emission_box_extents = Vector3(w * 0.2, 2.0, w * 0.8)
	tp.angular_velocity_min = -5.0
	tp.angular_velocity_max = 5.0
	tp.scale_min = 16.0
	tp.scale_max = 26.0
	tp.scale_curve = SpellFx._curve([[0.0, 0.4], [1.0, 1.0]])
	tp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.25, Color(1, 1, 1, 0.55)], [0.8, Color(1, 1, 1, 0.35)], [1.0, Color(1, 1, 1, 0)]])
	var tower_mat := _puff(puffs, ASH * 1.05, ASH_DARK, 0.4, 0.75)
	tower_mat.set_shader_parameter("base_height", 18.0)
	_tower = SpellFx._particles(self, "Towers", maxi(int(26 * qs), 10), 14.0, tp, tower_mat, box, true)
	_tower.position = Vector3(-4.0, 8.0, 0)
	add_emitter(_tower)


func _puff(tex: Texture2D, top: Color, base: Color, opacity: float, gamma: float) -> ShaderMaterial:
	var m := SpellFx._mat(SpellFx.PUFF, {
		puff_tex = tex, albedo = top, albedo_base = base, base_height = 6.0, origin = global_position,
		axis = Vector3.UP, erode = 0.55, density_gamma = gamma, forward_scatter = 0.2, sun_wrap = 0.55,
		opacity = opacity, soft_distance = 2.0, bump = 2.5,
	})
	_mats.append(m)
	add_fading(m)
	return m


## Stands on the front (its centre on the ground, x downwind) at the wind's strength.
func follow(wind: AshWind) -> void:
	if wind == null or wind.data == null:
		return
	var c := wind.centre()
	var up := c.normalized()
	var fwd := wind.heading_at(c)
	var side := fwd.cross(up).normalized()
	var ground := c * (wind.data.radius + maxf(wind.data.height_at(c), 0.0))
	var xf := Transform3D(Basis(fwd, up, side), ground)
	if is_inside_tree():
		global_transform = xf
	else:
		transform = xf
	for m in _mats:
		m.set_shader_parameter("origin", ground)
		m.set_shader_parameter("axis", up)
	var drift := fwd * 0.5 - up * 0.08
	for p in [_wall, _fine, _tower]:
		if p:
			((p as GPUParticles3D).process_material as ParticleProcessMaterial).gravity = drift + (up * 0.12 if p == _tower else Vector3.ZERO)
	match wind.state:
		&"gathering":
			intensity = 0.7
		&"storm":
			intensity = 0.45 + 0.55 * wind.strength
		&"fading":
			intensity = wind.strength
		_:
			intensity = 0.0
	if wind.state == &"done":
		stop()


## A thin campfire smoke column rising where people wait (the wanderers across the water): runs until stop().
static func campfire_smoke(parent: Node, pos: Vector3, up: Vector3) -> FxEffect:
	var fx := SpellFx._effect(parent, "CampfireSmoke", pos, up.normalized(), -1.0, 2.0, 4.0)
	var box := AABB(Vector3(-25.0, -2.0, -25.0), Vector3(50.0, 60.0, 50.0))
	var pm := SpellFx._pm(Vector3.UP, 6.0, 1.2, 1.8)
	SpellFx._disc(pm, 0.4, 0.2)
	pm.damping_min = 0.02
	pm.damping_max = 0.06
	pm.gravity = up.normalized() * 0.1 + SpellFx._wind(up) * 0.12
	pm.angular_velocity_min = -12.0
	pm.angular_velocity_max = 12.0
	pm.scale_min = 1.0
	pm.scale_max = 1.6
	pm.scale_curve = SpellFx._curve([[0.0, 0.5], [1.0, 3.2]])
	pm.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.12, Color(1, 1, 1, 0.75)], [0.7, Color(1, 1, 1, 0.35)], [1.0, Color(1, 1, 1, 0)]])
	var smoke := Color(0.58, 0.57, 0.56)
	var mat := SpellFx._mat(SpellFx.PUFF, {
		puff_tex = SpellFx._tex("smoke.png"), albedo = smoke, albedo_base = smoke * 0.8, base_height = 10.0, origin = pos,
		axis = up.normalized(), erode = 0.6, density_gamma = 1.1, forward_scatter = 0.3, sun_wrap = 0.5, opacity = 0.6,
		soft_distance = 1.0, bump = 2.0, column = 0.3,
	})
	fx.add_fading(mat)
	var p := SpellFx._particles(fx, "Smoke", maxi(int(40 * SpellFx.quality_scale()), 20), 12.0, pm, mat, box, true)
	SpellFx._lift(p, 0.6)
	fx.add_emitter(p)
	return fx
