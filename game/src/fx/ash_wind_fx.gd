class_name AshWindFx
extends FxEffect
## The ash wind's look (Mission 2, AshWind): a drifting wall of grey dust a hundred paces wide. Tall billows stand along
## the front (the painted billow sheet, upright), rollers tumble along the ground before it, fine ash skims far ahead of
## it, and a few towers read from the village on the horizon. Above it hangs a low dark bank (AtmosphereEffect.ash_storm,
## set here), so the sky dims as it comes. All of it is SpellFx's lit puff shader and GPT-image ash sheets
## (assets/fx/ash_billow.png, ash_puffs.png, dust.png). Particle counts scale with GameSettings.quality
## (SpellFx.quality_scale()). Runs until the wind stops; follow() moves it with the front and sets its strength.

## Dark, against the pale ash land it crosses: lit grey on the sunward side, charcoal at the base.
const ASH := Color(0.6, 0.58, 0.55)
const ASH_DARK := Color(0.2, 0.19, 0.19)
## How much sky bank hangs over the front: its strength at full wind, its radius from the front's half-width.
const SKY := 0.62
const SKY_RADIUS := 1.45

var _wall: GPUParticles3D
var _roll: GPUParticles3D
var _fine: GPUParticles3D
var _tower: GPUParticles3D
var _mats: Array[ShaderMaterial] = []
var _width: float = AshWind.P.half_width_m
var _atmo: AtmosphereEffect


func _init() -> void:
	duration = -1.0
	fade_in = 3.0
	fade_out = 4.0
	intensity = 0.0


func _ready() -> void:
	_build()
	super._ready()
	var main := get_tree().current_scene
	if main and main.get("atmosphere") is AtmosphereEffect:
		_atmo = main.get("atmosphere")
	else:
		for n in get_tree().root.find_children("*", "", true, false):
			if n.get("atmosphere") is AtmosphereEffect:
				_atmo = n.get("atmosphere")
				break


func _exit_tree() -> void:
	if _atmo:
		_atmo.ash_storm = {}


func _build() -> void:
	var qs := SpellFx.quality_scale()
	var w := _width
	var box := AABB(Vector3(-w - 50.0, -14.0, -w - 30.0), Vector3(w * 2.0 + 100.0, 90.0, w * 2.0 + 60.0))
	var billows := SpellFx._tex("ash_billow.png")
	var puffs := SpellFx._tex(SpellFx._ash_sheet())
	# The wall: tall billows standing along the whole front, rolling slowly forward.
	var wp := SpellFx._pm(Vector3(1, 0.05, 0), 14.0, 1.0, 2.2)
	wp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	wp.emission_box_extents = Vector3(w * 0.28, 1.5, w * 1.02)
	wp.damping_min = 0.02
	wp.damping_max = 0.1
	wp.angle_min = -13.0
	wp.angle_max = 13.0
	wp.angular_velocity_min = -2.5
	wp.angular_velocity_max = 2.5
	wp.scale_min = 13.0
	wp.scale_max = 23.0
	wp.scale_curve = SpellFx._curve([[0.0, 0.62], [1.0, 1.08]])
	wp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.18, Color(1, 1, 1, 0.95)], [0.72, Color(1, 1, 1, 0.75)], [1.0, Color(1, 1, 1, 0)]])
	var wall_mat := _puff(billows, ASH, ASH_DARK, 1.0, 0.7)
	wall_mat.set_shader_parameter("base_height", 16.0)
	_wall = SpellFx._particles(self, "Wall", maxi(int(200 * qs), 70), 11.0, wp, wall_mat, box, true)
	_wall.position = Vector3(0, 8.0, 0)
	add_emitter(_wall)
	# Rollers: round grey clouds tumbling along the ground before the wall.
	var rp := SpellFx._pm(Vector3(1, 0.02, 0), 14.0, 2.2, 3.8)
	rp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	rp.emission_box_extents = Vector3(w * 0.22, 0.8, w)
	rp.angular_velocity_min = -14.0
	rp.angular_velocity_max = 14.0
	rp.scale_min = 6.0
	rp.scale_max = 12.0
	rp.scale_curve = SpellFx._curve([[0.0, 0.5], [1.0, 1.15]])
	rp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.9)], [0.7, Color(1, 1, 1, 0.65)], [1.0, Color(1, 1, 1, 0)]])
	var roll_mat := _puff(puffs, ASH * 0.92, ASH_DARK, 0.9, 0.75)
	_roll = SpellFx._particles(self, "Rollers", maxi(int(90 * qs), 30), 6.5, rp, roll_mat, box, true)
	_roll.position = Vector3(9.0, 3.0, 0)
	add_emitter(_roll)
	# Fine ash skimming the ground far ahead of the wall, fast: the first thing to reach you.
	var fp := SpellFx._pm(Vector3(1, 0.03, 0), 9.0, 5.0, 8.0)
	fp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fp.emission_box_extents = Vector3(w * 0.45, 0.8, w)
	fp.angular_velocity_min = -30.0
	fp.angular_velocity_max = 30.0
	fp.scale_min = 2.4
	fp.scale_max = 6.0
	fp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.85)], [0.75, Color(1, 1, 1, 0.55)], [1.0, Color(1, 1, 1, 0)]])
	var fine_mat := _puff(SpellFx._tex("dust.png"), ASH * 1.2, ASH, 0.55, 0.7)
	_fine = SpellFx._particles(self, "Fine", maxi(int(320 * qs), 110), 4.5, fp, fine_mat, box)
	_fine.position = Vector3(10.0, 1.2, 0)
	add_emitter(_fine)
	# Towers: a few great plumes behind the wall, so the front stands on the horizon from the village.
	var tp := SpellFx._pm(Vector3(0.5, 1, 0), 12.0, 0.6, 1.3)
	tp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	tp.emission_box_extents = Vector3(w * 0.2, 2.0, w * 0.9)
	tp.angle_min = -10.0
	tp.angle_max = 10.0
	tp.angular_velocity_min = -1.5
	tp.angular_velocity_max = 1.5
	tp.scale_min = 26.0
	tp.scale_max = 42.0
	tp.scale_curve = SpellFx._curve([[0.0, 0.5], [1.0, 1.0]])
	tp.color_ramp = SpellFx._ramp([[0.0, Color(1, 1, 1, 0)], [0.25, Color(1, 1, 1, 0.75)], [0.8, Color(1, 1, 1, 0.5)], [1.0, Color(1, 1, 1, 0)]])
	var tower_mat := _puff(billows, ASH, ASH_DARK, 0.85, 0.75)
	tower_mat.set_shader_parameter("base_height", 30.0)
	_tower = SpellFx._particles(self, "Towers", maxi(int(44 * qs), 18), 15.0, tp, tower_mat, box, true)
	_tower.position = Vector3(-7.0, 16.0, 0)
	add_emitter(_tower)


func _puff(tex: Texture2D, top: Color, base: Color, opacity: float, gamma: float) -> ShaderMaterial:
	var m := SpellFx._mat(SpellFx.PUFF, {
		puff_tex = tex, albedo = top, albedo_base = base, base_height = 6.0, origin = global_position,
		axis = Vector3.UP, erode = 0.45, density_gamma = gamma, forward_scatter = 0.15, sun_wrap = 0.5,
		opacity = opacity, soft_distance = 3.0, bump = 5.0,
	})
	_mats.append(m)
	add_fading(m)
	return m


## Stands on the front (its centre on the ground, x downwind) at the wind's strength. It stays a wall whatever the
## strength: a front broken on a marsh is thinner, not gone.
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
	var drift := fwd * 0.5 - up * 0.06
	for p in [_wall, _roll, _fine, _tower]:
		if p:
			((p as GPUParticles3D).process_material as ParticleProcessMaterial).gravity = drift + (up * 0.12 if p == _tower else Vector3.ZERO)
	var sky := 0.0
	match wind.state:
		&"gathering":
			intensity = 0.8
			sky = 0.7
		&"storm":
			intensity = 0.7 + 0.3 * wind.strength
			sky = 0.65 + 0.35 * wind.strength
		&"fading":
			intensity = wind.strength
			sky = wind.strength
		_:
			intensity = 0.0
	if _atmo:
		var r: float = wind.half_width_m * SKY_RADIUS / wind.data.radius
		_atmo.ash_storm = {dir = c, radius = r, intensity = SKY * sky * minf(age / maxf(fade_in, 0.01), 1.0), flash = -1.0} if sky > 0.0 else {}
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
