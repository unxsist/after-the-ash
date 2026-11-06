class_name SpellFx
extends RefCounted
## Visual effects for the Milestone 2 spells (the plan of milestone 2, "Effects").
##
## Every constructor adds an FxEffect under `parent`, standing on the ground point `pos` with local up
## `up` (pos.normalized() on the planet), and returns it. Effects fade in, run, fade out and free
## themselves, except spring(), which runs until you call stop() on it. Particles fall toward the
## planet's centre, drift with the global `wind`, and are lit by the planet lighting (sunlit by day,
## warm at dusk, dim at night); lava, embers and magic glow on their own. Rain, lava spatter and
## pebbles collide with the ground through a heightfield rendered under the effect.
##
## All textures are GPT-image sheets in res://assets/fx/ (installed by art/tools/fx_assets.py).

const FX := "res://assets/fx/"
const PUFF := preload("res://shaders/fx/fx_puff.gdshader")
const GLOW := preload("res://shaders/fx/fx_glow.gdshader")
const SPRITE := preload("res://shaders/fx/fx_sprite.gdshader")
const VEIL := preload("res://shaders/fx/fx_veil.gdshader")

const SEA_LEVEL := 400.0
## Rain falls from the storm cloud's base, this high above sea level.
const CLOUD_BASE := 85.0
const GRAVITY := 9.8

const LAVA := Color(1.0, 0.42, 0.1)

## World-space wind the effects drift with. Main keeps it in step with the sky
## (`SpellFx.wind = time_of_day.wind * 2.0`, the same as the `wind` shader global).
static var wind := Vector3(1.2, 0.0, 0.5)
## Falling particles land on the ground through a heightfield under each effect (one small depth
## render). Off: they fall through it and fade.
static var ground_collision := true


# --- Spells ---------------------------------------------------------------------------------------

## A falling-rain volume from the cloud base (about 85 m above sea level) down to the ground over
## `radius`: streaks that splash where they land, soft grey veils, scud under the cloud and a low
## mist. Fades in over 3 s and out over the last 4 s of `duration`. M7: `density` (0..1) makes it a
## gentle soaking below 1: fewer, fainter, slower streaks, small splashes, thin veils and a pale cloud.
## Particle counts scale with GameSettings.quality.
static func rain(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float, density := 1.0) -> FxEffect:
	var fx := _effect(parent, "Rain", pos, up, duration, 3.0, 4.0)
	var dn := clampf(density, 0.1, 1.0)
	var soft := 1.0 - dn  # 0 for M6's downpour
	var drift := _wind(up)
	var top := clampf(SEA_LEVEL + CLOUD_BASE - pos.length(), 25.0, 140.0)
	var box := AABB(Vector3(-radius - 20.0, -30.0, -radius - 20.0), Vector3(radius * 2.0 + 40.0, top + 40.0, radius * 2.0 + 40.0))
	_ground(fx, radius + 6.0, top + 6.0, 30.0)

	# Streaks, from the cloud base down to wherever they hit the ground.
	var fall := lerpf(17.0, 12.5, soft)
	var pm := _pm(Vector3.DOWN, 2.0, fall * 0.9, fall * 1.1)
	_disc(pm, radius, 3.0)
	pm.gravity = -up * 4.0 + drift * lerpf(1.2, 1.6, soft)
	pm.particle_flag_align_y = true
	pm.angle_max = 0.0
	pm.angle_min = 0.0
	pm.scale_min = 0.07 * lerpf(1.0, 0.75, soft)
	pm.scale_max = 0.11 * lerpf(1.0, 0.75, soft)
	pm.color = Color(0.8, 0.86, 0.95, lerpf(0.7, 0.42, soft))
	pm.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	var count := int(clampf(radius * radius * 4.0 * dn, 300.0, 6000.0) * quality_scale())
	var streaks := _particles(fx, "Streaks", count, top / fall + 1.5, pm, _mat(GLOW, {
		tex = _tex("rain_streaks.png"), frames = Vector2(4, 1), orient = 1, size_scale = Vector2(1.0, lerpf(24.0, 17.0, soft)),
		emissive = 0.0, lit_sun = 0.6, lit_sky = 1.4, energy = lerpf(2.2, 1.6, soft), min_pixels = 1.2, soft_distance = 0.2,
		near_fade = 5.0,
	}), box)
	_lift(streaks, top)
	streaks.collision_base_size = 0.05
	fx.add_emitter(streaks)

	# Splashes: shot down onto the ground heightfield so they land on the real terrain within a
	# frame or two (hidden until then), then a crown or spray stands up with a ripple around it.
	var sp := _pm(Vector3.DOWN, 0.0, 350.0, 400.0)
	_disc(sp, radius * 0.95, 0.0)
	sp.angle_max = 0.0
	sp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	sp.collision_bounce = 0.0
	sp.collision_friction = 1.0
	sp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 0)], [0.25, Color(1, 1, 1, 0.9)], [0.6, Color(1, 1, 1, 0.45)], [1.0, Color(1, 1, 1, 0)]])
	var splashes := _particles(fx, "Splashes", count / 3, 0.55, sp, _mat(GLOW, {
		tex = _tex("splash.png"), frames = Vector2(2, 2), cell_range = Vector2(0, 2), orient = 3, lift = 0.42,
		base_size = lerpf(0.45, 0.3, soft), emissive = 0.0, lit_sun = 0.9, lit_sky = 1.4, energy = lerpf(1.4, 1.0, soft), min_pixels = 1.0,
		soft_distance = 0.05,
	}), box)
	var ripple := QuadMesh.new()
	ripple.material = _mat(GLOW, {
		tex = _tex("ripple.png"), frames = Vector2(1, 1), orient = 2, base_size = 0.9,
		emissive = 0.0, lit_sun = 0.5, lit_sky = 1.0, energy = 0.3, min_pixels = 0.0, soft_distance = 0.0,
	})
	splashes.draw_passes = 2
	splashes.draw_pass_2 = ripple
	splashes.collision_base_size = 0.02
	_lift(splashes, 20.0)
	fx.add_emitter(splashes)

	# Veils: tall soft curtains of falling rain that read from afar, standing on the ground.
	var vp := _pm(Vector3.UP, 0.0, 0.0, 0.0)
	_disc(vp, radius * 0.7, 2.0)
	vp.gravity = drift * 0.25
	vp.angle_max = 0.0
	vp.scale_min = radius * 0.35
	vp.scale_max = radius * 0.6
	vp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.3, Color(1, 1, 1, 1)], [0.7, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var veil_mat := _mat(VEIL, {
		mask_tex = _tex("smoke.png"), streak_tex = _tex("rain_streaks.png"), height = top + 6.0,
		streak_tiles = Vector2(3.0, 3.5), fall_speed = lerpf(1.2, 0.9, soft), opacity = 0.2 * lerpf(1.0, 0.45, soft),
		albedo = Color(0.6, 0.64, 0.7).lerp(Color(0.72, 0.76, 0.8), soft), soft_distance = 6.0,
	})
	var veils := _particles(fx, "Veils", int(lerpf(16.0, 8.0, soft)), 8.0, vp, veil_mat, box, true)
	_lift(veils, -3.0)
	fx.add_emitter(veils)
	fx.add_fading(veil_mat)

	# Scud under the cloud base, joining the rain to the storm cloud above.
	var cp := _pm(Vector3.UP, 0.0, 0.0, 0.3)
	_disc(cp, radius * 1.0, 6.0)
	cp.gravity = drift * 0.2
	cp.angular_velocity_min = -3.0
	cp.angular_velocity_max = 3.0
	cp.scale_min = 22.0
	cp.scale_max = 36.0
	cp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.25, Color(1, 1, 1, 1)], [0.75, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var cloud := Color(0.42, 0.45, 0.5).lerp(Color(0.6, 0.63, 0.67), soft)
	var scud := _particles(fx, "Scud", int(lerpf(44.0, 26.0, soft)), 10.0, cp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = cloud, albedo_base = cloud,
		opacity = lerpf(0.75, 0.55, soft), erode = 0.5, forward_scatter = 0.1, ambient = 1.0, sun_strength = 0.8, soft_distance = 8.0,
	}), box, true)
	_lift(scud, top - 1.0)
	fx.add_emitter(scud)

	# Low haze over the wet ground.
	var mp := _pm(Vector3.UP, 20.0, 0.1, 0.4)
	_disc(mp, radius * 0.9, 1.0)
	mp.gravity = drift * 0.15
	mp.angular_velocity_min = -4.0
	mp.angular_velocity_max = 4.0
	mp.scale_min = 12.0
	mp.scale_max = 20.0
	mp.color_ramp = cp.color_ramp
	var mist := _particles(fx, "Mist", 30, 9.0, mp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = Color(0.8, 0.83, 0.87), albedo_base = Color(0.8, 0.83, 0.87),
		opacity = 0.18, erode = 0.3, forward_scatter = 0.5, sun_wrap = 0.8, ambient = 1.2, soft_distance = 2.0,
		density_gamma = 0.7, bump = 1.0,
	}), box, true)
	_lift(mist, 3.0)
	fx.add_emitter(mist)
	return fx


## A towering, sunlit smoke and ash column (dark and glowing at the base), a lava fountain with
## spatter and fire streaks that land and cool, rising embers and a flickering orange light. It
## rumbles for about a second, erupts with a burst, pulses every few seconds and wanes over the last
## 6 s of `duration`; the smoke then drifts off. Connect `shake` for camera shake (0..1, every frame).
static func volcano(parent: Node, pos: Vector3, up: Vector3, duration: float) -> FxEffect:
	var fx := _effect(parent, "Volcano", pos, up, duration, 1.0, 6.0)
	var drift := _wind(up)
	var box := AABB(Vector3(-90.0, -20.0, -90.0), Vector3(180.0, 200.0, 180.0))
	_ground(fx, 45.0, 60.0, 30.0, 1.0)

	# The column.
	var cp := _pm(Vector3.UP, 13.0, 9.0, 13.0)
	_ball(cp, 2.5)
	cp.damping_min = 0.5
	cp.damping_max = 0.65
	cp.gravity = drift * 0.25
	cp.angular_velocity_min = -7.0
	cp.angular_velocity_max = 7.0
	cp.scale_min = 16.0
	cp.scale_max = 28.0
	cp.scale_curve = _curve([[0.0, 0.25], [0.25, 0.55], [1.0, 1.0]])
	cp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.04, Color(1, 1, 1, 1)], [0.65, Color(1, 1, 1, 0.95)], [1.0, Color(1, 1, 1, 0)]])
	var column_mat := _mat(PUFF, {
		puff_tex = _tex(_ash_sheet()), albedo = Color(0.58, 0.55, 0.52), albedo_base = Color(0.2, 0.185, 0.17),
		base_height = 45.0, origin = pos, axis = (up + drift * 0.25).normalized(), column = 0.75,
		glow_color = LAVA, glow_energy = 1.2, glow_height = 12.0, erode = 0.6, bump = 5.0, sun_wrap = 0.25,
		sun_strength = 1.7, forward_scatter = 0.3, density_gamma = 1.35, ambient = 1.05, soft_distance = 4.0,
	})
	var column := _particles(fx, "Column", 230, 16.0, cp, column_mat, box, true)
	_lift(column, 2.0)
	fx.add_emitter(column)

	# Dark ash rolling out low around the vent and down the flanks.
	var bp := _pm(Vector3.UP, 70.0, 0.5, 2.0)
	_disc(bp, 3.0, 1.0)
	bp.radial_velocity_min = 2.0
	bp.radial_velocity_max = 4.5
	bp.damping_min = 0.3
	bp.damping_max = 0.5
	bp.gravity = -up * 1.2 + drift * 0.2
	# Heavy ash: it slides down the flanks (the puff centres ride 3 m over the ground).
	bp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	bp.collision_bounce = 0.0
	bp.collision_friction = 0.15
	bp.angular_velocity_min = -10.0
	bp.angular_velocity_max = 10.0
	bp.scale_min = 8.0
	bp.scale_max = 14.0
	bp.scale_curve = _curve([[0.0, 0.35], [1.0, 1.0]])
	bp.color_ramp = cp.color_ramp
	var base_mat := _mat(PUFF, {
		puff_tex = _tex(_ash_sheet()), albedo = Color(0.3, 0.28, 0.26), albedo_base = Color(0.17, 0.16, 0.15),
		base_height = 12.0, origin = pos, axis = up, glow_color = LAVA, glow_energy = 1.2, glow_height = 5.0,
		erode = 0.7, bump = 5.0, sun_wrap = 0.3, forward_scatter = 0.1, ambient = 1.0, density_gamma = 1.25,
		soft_distance = 1.5,
	})
	var billows := _particles(fx, "Billows", 44, 8.0, bp, base_mat, box, true)
	_lift(billows, 3.5)
	billows.collision_base_size = 3.0
	fx.add_emitter(billows)

	# The fountain's glowing heart: bright bursts standing on the vent.
	var gp := _pm(Vector3.UP, 10.0, 1.0, 3.0)
	_ball(gp, 1.0)
	gp.angle_max = 0.0
	gp.lifetime_randomness = 0.4
	gp.scale_min = 8.0
	gp.scale_max = 13.0
	gp.scale_curve = _curve([[0.0, 0.5], [1.0, 1.0]])
	gp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [1.0, Color(1, 0.6, 0.4, 0)]])
	var fountain_mat := _mat(GLOW, {
		tex = _tex("lava_glow.png"), orient = 3, lift = 0.4, tex_color = 1.0, energy = 2.5, soft_distance = 1.0,
	})
	var fountain := _particles(fx, "Fountain", 24, 0.8, gp, fountain_mat, box)
	_lift(fountain, 0.5)
	fx.add_emitter(fountain)

	# Spatter: molten blobs thrown up, landing and cooling dark.
	var sp := _pm(Vector3.UP, 18.0, 8.0, 20.0)
	_ball(sp, 1.5)
	sp.gravity = -up * GRAVITY + drift * 0.2
	sp.angular_velocity_min = -220.0
	sp.angular_velocity_max = 220.0
	sp.scale_min = 0.9
	sp.scale_max = 2.0
	sp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 1)], [0.85, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	sp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	sp.collision_bounce = 0.1
	sp.collision_friction = 1.0
	var spatter := _particles(fx, "Spatter", 220, 4.5, sp, _mat(SPRITE, {
		tex = _tex("lava_spatter.png"), hot_color = Color(1.0, 0.62, 0.28), hot_energy = 8.0, cooling = 0.6,
		char_amount = 0.9, soft_distance = 0.2,
	}), box)
	# Thrown from just above the vent: anything born touching the ground would stick there.
	_lift(spatter, 2.5)
	spatter.collision_base_size = 0.25
	fx.add_emitter(spatter)

	# Fire streaks: fast glowing trails along the spatter's arcs.
	var tp := _pm(Vector3.UP, 20.0, 16.0, 28.0)
	_ball(tp, 1.0)
	tp.gravity = -up * GRAVITY
	tp.particle_flag_align_y = true
	tp.angle_max = 0.0
	tp.scale_min = 0.5
	tp.scale_max = 0.9
	tp.color_ramp = _ramp([[0.0, Color(1.0, 0.85, 0.55, 1)], [0.5, Color(1.0, 0.45, 0.12, 1)], [1.0, Color(0.6, 0.1, 0.0, 0)]])
	tp.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	var trails := _particles(fx, "Trails", 140, 2.6, tp, _mat(GLOW, {
		tex = _tex("sparks.png"), cell_range = Vector2(0, 2), orient = 1, size_scale = Vector2(1.0, 4.0),
		tex_color = 1.0, energy = 4.0, min_pixels = 1.5,
	}), box)
	_lift(trails, 2.5)
	fx.add_emitter(trails)

	# Embers rising into the column.
	var ep := _pm(Vector3.UP, 40.0, 2.0, 6.0)
	_ball(ep, 4.0)
	ep.gravity = up * 0.6 + drift * 0.4
	ep.damping_min = 0.2
	ep.damping_max = 0.4
	ep.turbulence_enabled = true
	ep.turbulence_noise_strength = 1.5
	ep.turbulence_noise_scale = 8.0
	ep.turbulence_influence_min = 0.08
	ep.turbulence_influence_max = 0.2
	ep.scale_min = 0.35
	ep.scale_max = 0.8
	ep.color_ramp = _ramp([[0.0, Color(1.0, 0.8, 0.5, 1)], [0.6, Color(1.0, 0.45, 0.15, 0.8)], [1.0, Color(0.7, 0.15, 0.0, 0)]])
	var embers := _particles(fx, "Embers", 160, 7.0, ep, _mat(GLOW, {
		tex = _tex("sparks.png"), cell_range = Vector2(2, 2), tex_color = 1.0, energy = 4.0, min_pixels = 1.5,
	}), box)
	_lift(embers, 3.0)
	fx.add_emitter(embers)

	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.5, 0.22)
	light.omni_range = 70.0
	light.omni_attenuation = 1.2
	light.light_energy = 0.0
	light.position = Vector3(0.0, 7.0, 0.0)
	fx.add_child(light)

	# Timeline: rumble, eruption at 1.2 s, bursts every 2-5 s.
	var s := {next = 1.2, burst = 0.0, seed = randf() * 100.0}
	fx.on_tick(func(t: float, env: float, dt: float) -> void:
		if t >= s.next and env > 0.3:
			s.burst = 1.0
			s.next = t + randf_range(2.0, 5.0)
		s.burst *= exp(-dt * 2.2)
		var erupt := smoothstep(1.0, 1.4, t)
		var b: float = s.burst
		fx.set_rate(spatter, erupt * (0.45 + 0.55 * b))
		fx.set_rate(trails, erupt * (0.4 + 0.6 * b))
		fx.set_rate(fountain, erupt * (0.55 + 0.45 * b))
		fx.set_rate(column, 0.35 + 0.65 * smoothstep(0.8, 2.5, t))
		var n: float = t * 13.0 + s.seed
		var flicker := 0.12 * sin(n) * sin(n * 0.37 + 1.0) + 0.08 * sin(n * 2.9)
		light.light_energy = 7.0 * env * (0.65 + 0.35 * erupt + 0.45 * b + flicker)
		column_mat.set_shader_parameter("glow_energy", 1.2 * env * (0.75 + 0.5 * b + flicker))
		base_mat.set_shader_parameter("glow_energy", 1.2 * env * (0.75 + 0.5 * b + flicker))
		fountain_mat.set_shader_parameter("energy", 2.5 * (0.85 + 0.3 * b + flicker))
		if not fx.has_ended():
			var rumble := smoothstep(0.0, 1.0, t) * (1.0 - erupt) * 0.4
			fx.emit_shake(clampf(env * (rumble + erupt * (0.18 + 0.7 * b)), 0.0, 1.0))
	)
	return fx


## Billowing white steam where lava meets water. `amount` 0..1 (up to 3) scales the size, count and
## how long it keeps puffing (3 to 6 s). Cheap: call it again every few seconds while it hisses.
static func steam(parent: Node, pos: Vector3, up: Vector3, amount: float) -> FxEffect:
	var a := clampf(amount, 0.05, 3.0)
	var fx := _effect(parent, "Steam", pos, up, 3.0 + 2.0 * minf(a, 1.5), 0.3, 1.5)
	var drift := _wind(up)
	var box := AABB(Vector3(-40.0, -5.0, -40.0), Vector3(80.0, 60.0, 80.0))
	var size := 0.7 + 0.4 * sqrt(a)

	# Thick white billows, rising and spreading as they cool.
	var bp := _pm(Vector3.UP, 20.0, 2.5, 4.5)
	_disc(bp, 2.0 + 2.0 * sqrt(a), 1.0)
	bp.damping_min = 0.3
	bp.damping_max = 0.5
	bp.gravity = up * 0.6 + drift * 0.5
	bp.angular_velocity_min = -15.0
	bp.angular_velocity_max = 15.0
	bp.scale_min = 7.0 * size
	bp.scale_max = 12.0 * size
	bp.scale_curve = _curve([[0.0, 0.25], [1.0, 1.0]])
	bp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.08, Color(1, 1, 1, 0.95)], [0.5, Color(1, 1, 1, 0.7)], [1.0, Color(1, 1, 1, 0)]])
	var billows := _particles(fx, "Billows", int(30 + 40 * a), 6.0, bp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = Color(0.95, 0.96, 0.98), albedo_base = Color(0.95, 0.96, 0.98),
		erode = 0.5, density_gamma = 0.8, forward_scatter = 0.8, sun_wrap = 0.6, ambient = 1.25, opacity = 0.9,
		soft_distance = 1.0,
	}), box, true)
	_lift(billows, 2.0)
	fx.add_emitter(billows)

	# Thin wisps curling up through them.
	var wp := _pm(Vector3.UP, 15.0, 3.0, 6.0)
	_disc(wp, 1.5 + 1.5 * sqrt(a), 1.0)
	wp.damping_min = 0.4
	wp.damping_max = 0.7
	wp.gravity = up * 0.5 + drift * 0.6
	wp.angle_min = -20.0
	wp.angle_max = 20.0
	wp.scale_min = 6.0 * size
	wp.scale_max = 9.0 * size
	wp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
	wp.color_ramp = bp.color_ramp
	var wisps := _particles(fx, "Wisps", int(10 + 12 * a), 4.5, wp, _mat(PUFF, {
		puff_tex = _tex("steam.png"), albedo = Color(1, 1, 1), albedo_base = Color(1, 1, 1), erode = 0.4,
		density_gamma = 0.7, forward_scatter = 1.0, sun_wrap = 0.8, ambient = 1.3, opacity = 0.9, soft_distance = 1.0,
		bump = 1.5,
	}), box, true)
	_lift(wisps, 2.0)
	fx.add_emitter(wisps)
	return fx


## Spray where a stream falls: a thin, quick drift of pale vapour low over the water (WorldReactions).
static func spray(parent: Node, pos: Vector3, up: Vector3, amount: float) -> FxEffect:
	var a := clampf(amount, 0.1, 1.0)
	var fx := _effect(parent, "Spray", pos, up, 3.2, 0.4, 1.5)
	var drift := _wind(up)
	var box := AABB(Vector3(-14.0, -3.0, -14.0), Vector3(28.0, 20.0, 28.0))
	var sp := _pm(Vector3.UP, 35.0, 0.8, 2.0)
	_disc(sp, 1.0 + a, 1.0)
	sp.damping_min = 0.4
	sp.damping_max = 0.8
	sp.gravity = up * 0.15 + drift * 0.5
	sp.angular_velocity_min = -20.0
	sp.angular_velocity_max = 20.0
	sp.scale_min = 1.8
	sp.scale_max = 3.2 + 1.8 * a
	sp.scale_curve = _curve([[0.0, 0.35], [1.0, 1.0]])
	sp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.8)], [0.55, Color(1, 1, 1, 0.45)], [1.0, Color(1, 1, 1, 0)]])
	var veil := _particles(fx, "Veil", int(10 + 12 * a), 2.6, sp, _mat(PUFF, {
		puff_tex = _tex("steam.png"), albedo = Color(0.96, 0.98, 1.0), albedo_base = Color(0.96, 0.98, 1.0), erode = 0.5,
		density_gamma = 1.1, forward_scatter = 1.0, sun_wrap = 0.8, ambient = 1.3, opacity = 0.32 + 0.22 * a,
		soft_distance = 0.8, bump = 1.5,
	}), box, true)
	_lift(veil, 0.5)
	fx.add_emitter(veil)
	return fx


## A gentle rising sparkle of green and gold motes with a few drifting leaves and petals, and a soft
## green glow on the ground, where life takes root. `radius` is the patch it rises from.
static func sprout(parent: Node, pos: Vector3, up: Vector3, radius := 6.0) -> FxEffect:
	var fx := _effect(parent, "Sprout", pos, up, 1.6, 0.2, 0.8)
	var drift := _wind(up)
	var box := AABB(Vector3(-radius - 10.0, -3.0, -radius - 10.0), Vector3(radius * 2.0 + 20.0, 20.0, radius * 2.0 + 20.0))

	var mp := _pm(Vector3.UP, 25.0, 0.8, 2.2)
	_disc(mp, radius, 0.6)
	mp.gravity = up * 0.15 + drift * 0.15
	mp.turbulence_enabled = true
	mp.turbulence_noise_strength = 0.6
	mp.turbulence_noise_scale = 3.0
	mp.turbulence_influence_min = 0.05
	mp.turbulence_influence_max = 0.15
	mp.scale_min = 0.4
	mp.scale_max = 0.9
	mp.scale_curve = _curve([[0.0, 0.0], [0.15, 1.0], [1.0, 0.5]])
	mp.color_initial_ramp = _ramp([[0.0, Color(0.38, 0.95, 0.22)], [0.6, Color(0.62, 0.95, 0.25)], [1.0, Color(1.0, 0.72, 0.2)]])
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [0.7, Color(1, 1, 1, 0.8)], [1.0, Color(1, 1, 1, 0)]])
	var motes := _particles(fx, "Motes", int(50 + radius * 12.0), 3.5, mp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 5.0, min_pixels = 2.0, soft_distance = 0.3,
	}), box)
	_lift(motes, 0.5)
	fx.add_emitter(motes)

	var lp := _pm(Vector3.UP, 35.0, 1.0, 2.5)
	_disc(lp, radius * 0.8, 0.3)
	lp.gravity = -up * 0.35 + drift * 0.3
	lp.damping_min = 0.3
	lp.damping_max = 0.6
	lp.angular_velocity_min = -90.0
	lp.angular_velocity_max = 90.0
	lp.scale_min = 0.35
	lp.scale_max = 0.6
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.1, Color(1, 1, 1, 1)], [0.75, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _particles(fx, "Leaves", int(8 + radius * 2.0), 4.0, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.2, lit_sky = 1.0,
	}), box)
	_lift(leaves, 0.6)
	fx.add_emitter(leaves)

	var glow := _decal(fx, "soft_glow.png", radius * 2.6, Color(0.55, 0.9, 0.35))
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		var k := smoothstep(0.0, 0.4, t) * (1.0 - smoothstep(0.8, 3.0, t))
		glow.emission_energy = 0.9 * k
		glow.modulate.a = k
	)
	return fx


## A short luminous flash, a ring rippling out over the ground to about `radius`, a soft pillar of
## light and motes rising in the spell's `color`, all over in about 2.5 s.
static func cast(parent: Node, pos: Vector3, up: Vector3, color: Color, radius := 10.0) -> FxEffect:
	var fx := _effect(parent, "Cast", pos, up, 0.35, 0.0, 0.25)
	var box := AABB(Vector3(-radius - 10.0, -5.0, -radius - 10.0), Vector3(radius * 2.0 + 20.0, 40.0, radius * 2.0 + 20.0))
	var bright := Color(color.r * 2.0, color.g * 2.0, color.b * 2.0)

	# Flash: a hot core and a wide halo, plus a soft pillar of light.
	var fp := _pm(Vector3.UP, 0.0, 0.0, 0.0)
	fp.angle_max = 0.0
	fp.scale_min = 7.0
	fp.scale_max = 7.0
	fp.scale_curve = _curve([[0.0, 0.25], [0.15, 0.9], [1.0, 1.0]])
	fp.color_ramp = _ramp([[0.0, bright], [0.2, color], [1.0, Color(color.r, color.g, color.b, 0.0)]])
	var flash := _burst(fx, "Flash", 1, 0.7, fp, _mat(GLOW, {tex = _tex("soft_glow.png"), frames = Vector2(1, 1), energy = 2.5}), box)
	_lift(flash, 1.5)
	var cp := fp.duplicate() as ParticleProcessMaterial
	cp.scale_min = 2.2
	cp.scale_max = 2.2
	cp.color_ramp = _ramp([[0.0, Color(1, 1, 1)], [0.3, bright], [1.0, Color(color.r, color.g, color.b, 0.0)]])
	var core := _burst(fx, "Core", 1, 0.45, cp, _mat(GLOW, {tex = _tex("soft_glow.png"), frames = Vector2(1, 1), energy = 4.0}), box)
	_lift(core, 1.2)
	var pp := fp.duplicate() as ParticleProcessMaterial
	pp.scale_min = 3.4
	pp.scale_max = 3.4
	pp.scale_curve = _curve([[0.0, 0.6], [1.0, 1.0]])
	pp.color_ramp = _ramp([[0.0, Color(color.r, color.g, color.b, 0.0)], [0.12, color], [1.0, Color(color.r, color.g, color.b, 0.0)]])
	_burst(fx, "Pillar", 1, 1.1, pp, _mat(GLOW, {
		tex = _tex("soft_glow.png"), frames = Vector2(1, 1), orient = 3, size_scale = Vector2(1.0, 6.0), lift = 0.42,
		energy = 1.4, soft_distance = 1.0,
	}), box)

	# Motes rising from the ring.
	var mp := _pm(Vector3.UP, 15.0, 1.5, 4.5)
	_disc(mp, radius * 0.7, 0.5)
	mp.gravity = up * 0.5
	mp.damping_min = 0.4
	mp.damping_max = 0.8
	mp.scale_min = 0.3
	mp.scale_max = 0.6
	mp.lifetime_randomness = 0.35
	mp.scale_curve = _curve([[0.0, 0.0], [0.1, 1.0], [1.0, 0.4]])
	mp.color_ramp = _ramp([[0.0, bright], [0.5, color], [1.0, Color(color.r, color.g, color.b, 0.0)]])
	var motes := _burst(fx, "Motes", int(30 + radius * 2.0), 2.2, mp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 3.5, min_pixels = 2.0, soft_distance = 0.3,
	}), box)
	motes.explosiveness = 0.75

	var light := OmniLight3D.new()
	light.light_color = color
	light.omni_range = radius * 2.0 + 8.0
	light.light_energy = 0.0
	light.position = Vector3(0.0, 2.5, 0.0)
	fx.add_child(light)

	var ring := _decal(fx, "shockwave.png", radius * 0.4, color)
	var ripple := _decal(fx, "ripple.png", radius * 0.4, color)
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		light.light_energy = 6.0 * exp(-t * 4.0) * smoothstep(0.0, 0.04, t)
		var k := clampf(t / 1.4, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - k, 3.0)
		ring.size = Vector3(radius * lerpf(0.3, 2.3, e), ring.size.y, radius * lerpf(0.3, 2.3, e))
		ring.modulate.a = (1.0 - k) * smoothstep(0.0, 0.05, t)
		ring.emission_energy = 3.0 * (1.0 - k * 0.6) * ring.modulate.a
		var k2 := clampf((t - 0.15) / 1.8, 0.0, 1.0)
		var e2 := 1.0 - pow(1.0 - k2, 2.5)
		ripple.size = Vector3(radius * lerpf(0.3, 2.7, e2), ripple.size.y, radius * lerpf(0.3, 2.7, e2))
		ripple.modulate.a = (1.0 - k2) * smoothstep(0.15, 0.25, t) * 0.6
		ripple.emission_energy = 2.0 * ripple.modulate.a
	)
	fx.linger = maxf(fx.linger, 2.4)
	return fx


## Dust rising around the rim of a slowly rising dome, pebbles tumbling down its flanks and a low
## rumble (`shake`, 0..1). Fades in over 1 s and out over the last 2.5 s of `duration`.
static func uplift(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float) -> FxEffect:
	var fx := _effect(parent, "Uplift", pos, up, duration, 1.0, 2.5)
	var drift := _wind(up)
	var box := AABB(Vector3(-radius - 25.0, -20.0, -radius - 25.0), Vector3(radius * 2.0 + 50.0, 60.0, radius * 2.0 + 50.0))
	_ground(fx, radius + 12.0, 30.0, 30.0, -1.0)
	var at_sea := pos.length() <= SEA_LEVEL + 0.25
	var dusty := Color(0.82, 0.87, 0.9) if at_sea else Color(0.66, 0.6, 0.53)

	var dp := _pm(Vector3.UP, 50.0, 0.8, 2.5)
	_ring(dp, radius * (0.42 if at_sea else 1.02), radius * (0.22 if at_sea else 0.75), 2.0)
	dp.radial_velocity_min = 0.5
	dp.radial_velocity_max = 2.5
	dp.damping_min = 0.2
	dp.damping_max = 0.4
	dp.gravity = -up * 0.05 + drift * 0.3
	dp.angular_velocity_min = -8.0
	dp.angular_velocity_max = 8.0
	dp.scale_min = 6.0 if at_sea else 13.0
	dp.scale_max = 11.0 if at_sea else 22.0
	dp.scale_curve = _curve([[0.0, 0.45], [1.0, 1.0]])
	dp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [0.6, Color(1, 1, 1, 0.7)], [1.0, Color(1, 1, 1, 0)]])
	var dust_mat := _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = dusty, albedo_base = dusty * 0.75, base_height = 8.0, origin = pos,
		axis = up, erode = 0.6, density_gamma = 1.3 if at_sea else 0.9, forward_scatter = 0.25, sun_wrap = 0.5,
		opacity = 0.42 if at_sea else 0.9, soft_distance = 1.5, bump = 3.0,
	})
	var fine_mat := dust_mat.duplicate() as ShaderMaterial
	fine_mat.set_shader_parameter("puff_tex", _tex("dust.png"))
	fine_mat.set_shader_parameter("density_gamma", 0.55)
	fine_mat.set_shader_parameter("opacity",  0.3 if at_sea else 1.0)
	var rim := _particles(fx, "RimDust", int(clampf(radius * (1.2 if at_sea else 3.0), 16.0, 120.0)), 7.0, dp, dust_mat, box, true)
	_lift(rim, 2.5)
	fx.add_emitter(rim)

	var ip := dp.duplicate() as ParticleProcessMaterial
	_disc(ip, radius * (0.35 if at_sea else 0.7), 1.0)
	ip.radial_velocity_min = 0.0
	ip.radial_velocity_max = 0.5
	ip.scale_min = 3.0
	ip.scale_max = 6.0
	var inner := _particles(fx, "Dust", int(clampf(radius * 0.8, 8.0, 36.0)), 5.0, ip, fine_mat, box, true)
	_lift(inner, 2.0)
	fx.add_emitter(inner)

	var pp := _pm(Vector3.UP, 60.0, 2.0, 5.0)
	_ring(pp, radius * 0.95, radius * 0.45, 2.0)
	pp.radial_velocity_min = 2.0
	pp.radial_velocity_max = 4.0
	pp.gravity = -up * GRAVITY
	pp.angular_velocity_min = -300.0
	pp.angular_velocity_max = 300.0
	pp.scale_min = 0.3
	pp.scale_max = 0.7
	pp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	pp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	pp.collision_bounce = 0.35
	pp.collision_friction = 0.4
	pp.collision_use_scale = true
	var pebbles := _particles(fx, "Pebbles", int(clampf(radius * 2.5, 40.0, 120.0)), 3.5, pp, _mat(SPRITE, {
		tex = _tex("pebbles.png"), frames = Vector2(3, 3), lit_sun = 1.3, lit_sky = 1.0, min_pixels = 1.0,
	}), box)
	_lift(pebbles, 3.0)
	pebbles.collision_base_size = 0.2
	fx.add_emitter(pebbles)

	fx.on_tick(func(t: float, env: float, _dt: float) -> void:
		if not fx.has_ended():
			fx.emit_shake(env * 0.3 * (0.75 + 0.25 * sin(t * 9.0) * sin(t * 3.1)))
	)
	return fx


## A spring: soft mist rising from it, glints and small ripples bubbling on the water. Runs until
## stop() is called on the returned effect (then it fades out and frees itself).
static func spring(parent: Node, pos: Vector3, up: Vector3) -> FxEffect:
	var fx := _effect(parent, "Spring", pos, up, -1.0, 2.0, 3.0)
	var drift := _wind(up)
	var box := AABB(Vector3(-20.0, -3.0, -20.0), Vector3(40.0, 25.0, 40.0))

	var mp := _pm(Vector3.UP, 20.0, 0.2, 0.5)
	_disc(mp, 2.5, 0.5)
	mp.gravity = drift * 0.15
	mp.angular_velocity_min = -8.0
	mp.angular_velocity_max = 8.0
	mp.scale_min = 4.0
	mp.scale_max = 7.0
	mp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 1)], [0.5, Color(1, 1, 1, 0.6)], [1.0, Color(1, 1, 1, 0)]])
	var mist := _particles(fx, "Mist", 18, 5.5, mp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = Color(0.94, 0.97, 1.0), albedo_base = Color(0.94, 0.97, 1.0),
		opacity = 0.45, erode = 0.6, density_gamma = 0.9, forward_scatter = 0.9, sun_wrap = 0.7, ambient = 1.25,
		soft_distance = 0.8, bump = 1.5,
	}), box, true)
	_lift(mist, 0.6)
	fx.add_emitter(mist)

	var gp := _pm(Vector3.UP, 30.0, 0.1, 0.4)
	_disc(gp, 2.0, 0.1)
	gp.angle_max = 0.0
	gp.lifetime_randomness = 0.5
	gp.scale_min = 0.15
	gp.scale_max = 0.3
	gp.scale_curve = _curve([[0.0, 0.0], [0.3, 1.0], [1.0, 0.0]])
	gp.color = Color(0.85, 0.95, 1.0)
	var glints := _particles(fx, "Glints", 30, 1.0, gp, _mat(GLOW, {
		tex = _tex("sparkle.png"), cell_range = Vector2(0, 2), emissive = 0.25, lit_sun = 3.0, lit_sky = 2.0,
		energy = 2.0, min_pixels = 1.5, soft_distance = 0.05,
	}), box)
	_lift(glints, 0.15)
	fx.add_emitter(glints)

	var rp := _pm(Vector3.UP, 0.0, 0.0, 0.0)
	_disc(rp, 1.8, 0.0)
	rp.scale_min = 0.8
	rp.scale_max = 1.6
	rp.scale_curve = _curve([[0.0, 0.15], [1.0, 1.0]])
	rp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.1, Color(1, 1, 1, 0.8)], [1.0, Color(1, 1, 1, 0)]])
	var ripples := _particles(fx, "Ripples", 8, 1.8, rp, _mat(GLOW, {
		tex = _tex("ripple.png"), frames = Vector2(1, 1), orient = 2, size_scale = Vector2(2.0, 2.0),
		emissive = 0.1, lit_sun = 0.8, lit_sky = 1.2, energy = 0.7, min_pixels = 0.0, soft_distance = 0.0,
	}), box)
	_lift(ripples, 0.06)
	fx.add_emitter(ripples)
	return fx


# --- Milestone 6: spell feel ------------------------------------------------------------------------
# Anticipation on Liora, the impact, each spell's signature, totems and the call to prayer
# (the plan of milestone 6, "Feel: spells"). Ground decals are GPT-image art in res://assets/fx/magic/
# (art/tools/magic6_assets.py).

## Visual layer of Liora's meshes (Heroine.LAYER): her own glyph mustn't paint her.
const HERO_LAYER := 1 << 19


## Liora gathers a spell: a glyph of light opens on the ground under her and turns, a gust of leaves and
## light swirls up around her, motes of the spell's colour stream into her staff (`follow`: anything with
## staff_tip(); the light gathers there) and a glow swells under her feet. It flares at `duration` (when the
## light leaves the staff) and fades. `power` scales it (0.7 seed, 1 rain, 1.6 volcano).
static func anticipation(parent: Node, pos: Vector3, up: Vector3, color: Color, duration: float,
		follow: Node3D = null, power := 1.0) -> FxEffect:
	var fx := _effect(parent, "Anticipation", pos, up, duration + 0.1, 0.1, 0.5)
	var p := clampf(power, 0.5, 2.0)
	var size := 3.4 * lerpf(0.85, 1.45, clampf(p - 0.7, 0.0, 1.0))
	var box := AABB(Vector3(-8.0, -2.0, -8.0), Vector3(16.0, 12.0, 16.0))
	var bright := _bright(color)

	var glyph := _decal(fx, _magic("glyph_cast.png", "shockwave.png"), size, color)
	glyph.cull_mask = 0xFFFFF & ~HERO_LAYER
	glyph.size.y = 6.0
	var wash := _decal(fx, "soft_glow.png", size * 1.5, color)
	wash.cull_mask = glyph.cull_mask
	wash.size.y = 6.0

	# A gust of leaves spiralling up around her (the swirl turns around the emitter's up: gravity).
	var lp := _pm(Vector3.UP, 20.0, 0.8, 1.8)
	_ring(lp, size * 0.5, size * 0.25, 0.2)
	lp.gravity = up * 0.8
	lp.tangential_accel_min = 6.0
	lp.tangential_accel_max = 10.0
	lp.radial_accel_min = -2.4
	lp.radial_accel_max = -1.2
	lp.damping_min = 0.4
	lp.damping_max = 0.9
	lp.angular_velocity_min = -220.0
	lp.angular_velocity_max = 220.0
	lp.scale_min = 0.16
	lp.scale_max = 0.3
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [0.75, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _particles(fx, "Leaves", int(24 * p), 1.5, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.2, lit_sky = 1.1, min_pixels = 1.0,
	}), box)
	_lift(leaves, 0.15)
	fx.add_emitter(leaves)

	# Light swirling up with them, in the spell's colour.
	var sp := lp.duplicate() as ParticleProcessMaterial
	sp.initial_velocity_min = 1.2
	sp.initial_velocity_max = 2.6
	sp.angle_max = 0.0
	sp.angle_min = 0.0
	sp.scale_min = 0.08
	sp.scale_max = 0.18
	sp.color_ramp = _ramp([[0.0, Color(bright, 0.0)], [0.15, bright], [0.6, color], [1.0, Color(color, 0.0)]])
	var swirl := _particles(fx, "Swirl", int(60 * p), 1.2, sp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 4.0, min_pixels = 1.6, soft_distance = 0.1,
	}), box)
	_lift(swirl, 0.1)
	fx.add_emitter(swirl)

	# Motes drawn into the staff's ember from all around.
	var cp := _pm(Vector3.UP, 180.0, 0.0, 0.3)
	_ball(cp, 1.6)
	cp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE_SURFACE
	cp.radial_accel_min = -16.0
	cp.radial_accel_max = -10.0
	cp.damping_min = 1.0
	cp.damping_max = 2.0
	cp.angle_max = 0.0
	cp.angle_min = 0.0
	cp.scale_min = 0.05
	cp.scale_max = 0.11
	cp.color_ramp = _ramp([[0.0, Color(color, 0.0)], [0.3, color], [0.85, bright], [1.0, Color(1, 1, 1, 0)]])
	var conv := _particles(fx, "Gather", int(40 * p), 0.45, cp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 5.0, min_pixels = 1.5, soft_distance = 0.05,
	}), box)
	conv.position = Vector3(0.0, 1.9, 0.0)
	fx.add_emitter(conv)

	var light := OmniLight3D.new()
	light.light_color = color
	light.omni_range = size * 1.6
	light.light_energy = 0.0
	light.position = Vector3(0.0, 0.6, 0.0)
	fx.add_child(light)

	var spin := randf() * TAU
	fx.on_tick(func(t: float, _env: float, dt: float) -> void:
		var k := clampf(t / maxf(duration, 0.05), 0.0, 1.0)
		var open := 1.0 - pow(1.0 - k, 2.5)
		# The flare at the release, then the glyph fades as it widens a little more.
		var after := maxf(t - duration, 0.0)
		var flare := exp(-after * 7.0) if t >= duration else 0.0
		var fade := 1.0 - smoothstep(0.0, 0.55, after)
		spin += dt * lerpf(0.6, 2.4, k)
		glyph.rotation.y = spin
		wash.rotation.y = -spin * 0.4
		var s := size * (lerpf(0.4, 1.0, open) + after * 0.6)
		glyph.size = Vector3(s, glyph.size.y, s)
		wash.size = Vector3(s * 1.5, wash.size.y, s * 1.5)
		glyph.modulate.a = smoothstep(0.0, 0.12, t) * fade
		wash.modulate.a = glyph.modulate.a * 0.5
		glyph.emission_energy = (0.8 + 2.2 * k + 5.0 * flare) * fade
		wash.emission_energy = (0.3 + 0.9 * k + 2.0 * flare) * fade
		light.light_energy = (0.5 + 3.0 * k * p + 6.0 * flare) * fade
		fx.set_rate(leaves, 0.4 + 0.6 * k)
		fx.set_rate(swirl, 0.3 + 0.7 * k)
		fx.set_rate(conv, smoothstep(0.1, 0.5, k))
		if follow and is_instance_valid(follow) and follow.has_method("staff_tip"):
			conv.global_position = follow.call("staff_tip")
	)
	fx.linger = maxf(fx.linger, 1.8)
	return fx


## A spell lands: a flash of light (a hot core, a wide halo and a pillar), a shockwave ring and a ripple
## racing over the ground, ash and dust kicked up in a low ring, sparks skimming outward, debris thrown up
## (power 0.9 and more), motes rising, and a glow that lingers on the ground. `power` scales it all (0.6 seed
## to 1.6 volcano). Over in about 5 s.
static func impact(parent: Node, pos: Vector3, up: Vector3, color: Color, radius := 10.0, power := 1.0) -> FxEffect:
	var fx := _effect(parent, "Impact", pos, up, 0.4, 0.0, 0.3)
	var p := clampf(power, 0.3, 2.0)
	var drift := _wind(up)
	var reach := radius * 2.4 + 16.0
	var box := AABB(Vector3(-reach, -6.0, -reach), Vector3(reach * 2.0, 50.0, reach * 2.0))
	var bright := _bright(color)

	# The flash: a white-hot core in a wide halo, and a soft pillar of light standing on the spot.
	var fp := _pm(Vector3.UP, 0.0, 0.0, 0.0)
	fp.angle_max = 0.0
	fp.angle_min = 0.0
	fp.scale_min = 7.5 * p
	fp.scale_max = 7.5 * p
	fp.scale_curve = _curve([[0.0, 0.2], [0.12, 0.9], [1.0, 1.0]])
	fp.color_ramp = _ramp([[0.0, bright], [0.2, color], [1.0, Color(color, 0.0)]])
	_lift(_burst(fx, "Flash", 1, 0.6, fp, _mat(GLOW, {tex = _tex("soft_glow.png"), frames = Vector2(1, 1), energy = 2.2}), box), 1.6)
	var cp := fp.duplicate() as ParticleProcessMaterial
	cp.scale_min = 2.6 * p
	cp.scale_max = 2.6 * p
	cp.color_ramp = _ramp([[0.0, Color(1, 1, 1)], [0.3, bright], [1.0, Color(color, 0.0)]])
	_lift(_burst(fx, "Core", 1, 0.5, cp, _mat(GLOW, {tex = _tex("soft_glow.png"), frames = Vector2(1, 1), energy = 5.0}), box), 1.4)
	var pp := fp.duplicate() as ParticleProcessMaterial
	pp.scale_min = 3.6 * p
	pp.scale_max = 3.6 * p
	pp.scale_curve = _curve([[0.0, 0.5], [1.0, 1.0]])
	pp.color_ramp = _ramp([[0.0, Color(color, 0.0)], [0.08, bright], [0.3, color], [1.0, Color(color, 0.0)]])
	_burst(fx, "Pillar", 1, 1.1, pp, _mat(GLOW, {
		tex = _tex("soft_glow.png"), frames = Vector2(1, 1), orient = 3, size_scale = Vector2(1.0, 7.0), lift = 0.42,
		energy = 1.3, soft_distance = 1.0,
	}), box)

	# Sparks skimming out over the ground.
	var kp := _pm(Vector3.UP, 0.0, 0.5, 2.5)
	_ring(kp, 0.6, 0.2, 0.3)
	kp.radial_velocity_min = 6.0 * p
	kp.radial_velocity_max = 15.0 * p
	kp.damping_min = 2.0
	kp.damping_max = 4.0
	kp.gravity = -up * 4.0
	kp.particle_flag_align_y = true
	kp.angle_max = 0.0
	kp.angle_min = 0.0
	kp.scale_min = 0.08
	kp.scale_max = 0.16
	kp.lifetime_randomness = 0.4
	kp.color_ramp = _ramp([[0.0, Color(1, 1, 1)], [0.3, bright], [1.0, Color(color, 0.0)]])
	var sparks := _burst(fx, "Sparks", int(50 * p), 1.1, kp, _mat(GLOW, {
		tex = _tex("sparks.png"), cell_range = Vector2(0, 2), orient = 1, size_scale = Vector2(1.0, 5.0),
		tex_color = 0.0, energy = 4.0, min_pixels = 1.5, soft_distance = 0.1,
	}), box)
	_lift(sparks, 0.4)

	# Ash and dust kicked up in a low ring rolling outward.
	var dp := _pm(Vector3.UP, 30.0, 0.6, 1.6)
	_ring(dp, 1.2 * p, 0.4, 0.4)
	dp.radial_velocity_min = 4.0 * p
	dp.radial_velocity_max = 9.0 * p
	dp.damping_min = 2.2
	dp.damping_max = 3.2
	dp.gravity = up * 0.15 + drift * 0.3
	dp.angular_velocity_min = -30.0
	dp.angular_velocity_max = 30.0
	dp.scale_min = 2.6 * p
	dp.scale_max = 4.6 * p
	dp.scale_curve = _curve([[0.0, 0.35], [1.0, 1.0]])
	dp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.06, Color(1, 1, 1, 0.9)], [0.5, Color(1, 1, 1, 0.5)], [1.0, Color(1, 1, 1, 0)]])
	var ash := Color(0.66, 0.63, 0.59)
	var dust := _burst(fx, "Dust", int(22 * p), 3.6, dp, _mat(PUFF, {
		puff_tex = _tex("dust.png"), albedo = ash, albedo_base = ash * 0.8, base_height = 3.0, origin = pos, axis = up,
		erode = 0.6, density_gamma = 0.6, opacity = 0.85, forward_scatter = 0.3, sun_wrap = 0.5, soft_distance = 1.0,
		bump = 2.0,
	}), box)
	dust.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	dust.explosiveness = 0.85
	_lift(dust, 0.8)

	if p >= 0.9:
		# Clods and ash flakes thrown up, falling back.
		var bp := _pm(Vector3.UP, 45.0, 3.0 * p, 7.0 * p)
		_ball(bp, 0.8)
		bp.gravity = -up * GRAVITY
		bp.angular_velocity_min = -300.0
		bp.angular_velocity_max = 300.0
		bp.scale_min = 0.12
		bp.scale_max = 0.3
		bp.color = Color(0.75, 0.72, 0.68)
		bp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
		_lift(_burst(fx, "Debris", int(26 * p), 1.6, bp, _mat(SPRITE, {
			tex = _tex("pebbles.png"), frames = Vector2(3, 3), lit_sun = 1.3, lit_sky = 1.0, min_pixels = 1.0,
		}), box), 0.6)

	# Motes rising slowly from the ground, lingering after the flash.
	var mp := _pm(Vector3.UP, 15.0, 0.6, 2.2)
	_disc(mp, radius * 0.75, 0.5)
	mp.gravity = up * 0.35 + drift * 0.1
	mp.damping_min = 0.3
	mp.damping_max = 0.7
	mp.scale_min = 0.25
	mp.scale_max = 0.55
	mp.lifetime_randomness = 0.4
	mp.scale_curve = _curve([[0.0, 0.0], [0.1, 1.0], [1.0, 0.3]])
	mp.color_ramp = _ramp([[0.0, bright], [0.5, color], [1.0, Color(color, 0.0)]])
	var motes := _burst(fx, "Motes", int((40 + radius * 2.0) * p), 3.6, mp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 3.5, min_pixels = 2.0, soft_distance = 0.3,
	}), box)
	motes.explosiveness = 0.6

	var light := OmniLight3D.new()
	light.light_color = color.lerp(Color.WHITE, 0.3)
	light.omni_range = radius * 2.2 + 12.0
	light.light_energy = 0.0
	light.position = Vector3(0.0, 3.0, 0.0)
	fx.add_child(light)

	var ring := _decal(fx, "shockwave.png", radius * 0.4, color)
	var ripple := _decal(fx, "ripple.png", radius * 0.4, color)
	var glow := _decal(fx, "soft_glow.png", radius * 1.2, color)
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		light.light_energy = 10.0 * p * exp(-t * 3.5) * smoothstep(0.0, 0.03, t) + 1.2 * p * exp(-t * 0.6)
		var k := clampf(t / 1.2, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - k, 3.0)
		var rs := radius * lerpf(0.3, 1.3 + 0.7 * p, e)
		ring.size = Vector3(rs, ring.size.y, rs)
		ring.modulate.a = (1.0 - k) * (1.0 - k) * smoothstep(0.0, 0.04, t)
		ring.emission_energy = 2.6 * p * (1.0 - k * 0.6) * ring.modulate.a
		var k2 := clampf((t - 0.12) / 1.6, 0.0, 1.0)
		var e2 := 1.0 - pow(1.0 - k2, 2.5)
		var r2 := radius * lerpf(0.3, 1.6 + 0.8 * p, e2)
		ripple.size = Vector3(r2, ripple.size.y, r2)
		ripple.modulate.a = (1.0 - k2) * (1.0 - k2) * smoothstep(0.12, 0.22, t) * 0.5
		ripple.emission_energy = 1.4 * p * ripple.modulate.a
		# The lingering glow: bright at once, fading over about 5 s.
		var g := smoothstep(0.0, 0.1, t) * exp(-t * 0.55)
		glow.modulate.a = g
		glow.emission_energy = 1.2 * p * g
	)
	fx.linger = maxf(fx.linger, 6.0)
	return fx


## Storm clouds gather before the rain: dark scud rolls in from all sides and thickens under the cloud base
## over the target, a gust stirs dust and leaves on the ground in a wide swirl. Runs `duration` seconds (the
## rain starts as it ends) and then fades into the rain. M7: `strength` below 1 gathers a paler, thinner
## cloud and only a breath of wind (the gentle rain).
static func gather(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float, strength := 1.0) -> FxEffect:
	var fx := _effect(parent, "Gather", pos, up, duration + 1.5, 0.8, 2.0)
	var soft := 1.0 - clampf(strength, 0.0, 1.0)
	var drift := _wind(up)
	var top := clampf(SEA_LEVEL + CLOUD_BASE - pos.length(), 25.0, 140.0)
	var reach := radius * 2.2 + 30.0
	var box := AABB(Vector3(-reach, -20.0, -reach), Vector3(reach * 2.0, top + 60.0, reach * 2.0))

	# Scud rolling in under the cloud base from a wide ring, darkening as it gathers.
	var sp := _pm(Vector3.UP, 0.0, 0.0, 0.2)
	_ring(sp, radius * 1.9, radius * 1.1, 8.0)
	sp.radial_velocity_min = -radius * 0.5
	sp.radial_velocity_max = -radius * 0.32
	sp.damping_min = 0.0
	sp.damping_max = 0.1
	sp.gravity = up * 0.01 + drift * 0.15
	sp.angular_velocity_min = -4.0
	sp.angular_velocity_max = 4.0
	sp.scale_min = 26.0
	sp.scale_max = 44.0
	sp.scale_curve = _curve([[0.0, 0.6], [1.0, 1.0]])
	sp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.25, Color(1, 1, 1, 0.9)], [0.8, Color(0.75, 0.75, 0.75, 1)], [1.0, Color(0.65, 0.65, 0.65, 0)]])
	var grey := Color(0.34, 0.37, 0.42).lerp(Color(0.56, 0.59, 0.63), soft)
	var scud := _particles(fx, "Scud", int(lerpf(96.0, 44.0, soft)), duration + 2.0, sp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = grey, albedo_base = grey,
		opacity = lerpf(0.85, 0.65, soft), erode = 0.35, forward_scatter = 0.15, ambient = 0.95, sun_strength = 0.75, soft_distance = 8.0,
	}), box, true)
	scud.preprocess = 0.0
	_lift(scud, top - 2.0)
	fx.add_emitter(scud)
	# The cloud's belly thickening over the target as it gathers.
	var bp := _pm(Vector3.UP, 0.0, 0.0, 0.3)
	_disc(bp, radius * 0.8, 6.0)
	bp.gravity = drift * 0.1
	bp.angular_velocity_min = -3.0
	bp.angular_velocity_max = 3.0
	bp.scale_min = 22.0
	bp.scale_max = 36.0
	bp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
	bp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.35, Color(1, 1, 1, 0.9)], [1.0, Color(1, 1, 1, 0.9)]])
	var belly_c := Color(0.28, 0.3, 0.35).lerp(Color(0.5, 0.53, 0.57), soft)
	var belly := _particles(fx, "Belly", int(lerpf(40.0, 22.0, soft)), duration + 3.0, bp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = belly_c, albedo_base = belly_c,
		opacity = lerpf(0.85, 0.65, soft), erode = 0.3, forward_scatter = 0.1, ambient = 0.9, sun_strength = 0.6, soft_distance = 8.0,
	}), box, true)
	_lift(belly, top - 6.0)
	fx.add_emitter(belly)

	# A gust over the ground: dust swirling inward.
	var gp := _pm(Vector3.UP, 30.0, 0.3, 1.2)
	_ring(gp, radius * 0.9, radius * 0.3, 0.5)
	gp.gravity = up * 0.4
	gp.tangential_accel_min = 2.0
	gp.tangential_accel_max = 4.0
	gp.radial_accel_min = -1.5
	gp.radial_accel_max = -0.5
	gp.damping_min = 0.3
	gp.damping_max = 0.6
	gp.angular_velocity_min = -20.0
	gp.angular_velocity_max = 20.0
	gp.scale_min = 3.0
	gp.scale_max = 6.5
	gp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
	gp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 0.7)], [0.7, Color(1, 1, 1, 0.4)], [1.0, Color(1, 1, 1, 0)]])
	var dusty := Color(0.7, 0.67, 0.62)
	var gust := _particles(fx, "Gust", int(clampf(radius * 1.2, 20.0, 60.0) * lerpf(1.0, 0.45, soft)), 3.0, gp, _mat(PUFF, {
		puff_tex = _tex("dust.png"), albedo = dusty, albedo_base = dusty * 0.85, base_height = 4.0, origin = pos,
		axis = up, erode = 0.6, density_gamma = 0.55, opacity = 0.6, forward_scatter = 0.3, soft_distance = 1.0, bump = 2.0,
	}), box, true)
	_lift(gust, 1.0)
	fx.add_emitter(gust)

	# Leaves torn up by the gust.
	var lp := gp.duplicate() as ParticleProcessMaterial
	lp.initial_velocity_min = 1.0
	lp.initial_velocity_max = 3.0
	lp.angular_velocity_min = -260.0
	lp.angular_velocity_max = 260.0
	lp.scale_min = 0.2
	lp.scale_max = 0.35
	lp.scale_curve = null
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.1, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _particles(fx, "Leaves", int(clampf(radius * 1.5, 20.0, 70.0) * lerpf(1.0, 0.4, soft)), 2.6, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.2, lit_sky = 1.0, min_pixels = 1.0,
	}), box)
	_lift(leaves, 0.5)
	fx.add_emitter(leaves)

	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		var k := clampf(t / maxf(duration, 0.1), 0.0, 1.0)
		fx.set_rate(scud, 0.5 + 0.5 * k)
		fx.set_rate(belly, smoothstep(0.15, 0.7, k))
		fx.set_rate(gust, smoothstep(0.1, 0.6, k))
		fx.set_rate(leaves, smoothstep(0.2, 0.7, k))
	)
	return fx


## A spring bursts from the ground: the rock cracks (a sand-coloured shockwave), a column of water shoots up
## several metres and falls back in glinting drops, spray and pebbles fly and a puff of mist rolls away.
## About 3 s; the steady spring() takes over.
static func spring_burst(parent: Node, pos: Vector3, up: Vector3) -> FxEffect:
	var fx := _effect(parent, "SpringBurst", pos, up, 1.4, 0.0, 0.8)
	var drift := _wind(up)
	var box := AABB(Vector3(-25.0, -6.0, -25.0), Vector3(50.0, 40.0, 50.0))
	_ground(fx, 16.0, 20.0, 10.0)

	# The jet: streaks of water along their flight, lit by the sun and sky.
	var jp := _pm(Vector3.UP, 7.0, 9.0, 15.0)
	_disc(jp, 0.5, 0.2)
	jp.gravity = -up * GRAVITY + drift * 0.3
	jp.particle_flag_align_y = true
	jp.angle_max = 0.0
	jp.angle_min = 0.0
	jp.scale_min = 0.1
	jp.scale_max = 0.18
	jp.color = Color(0.82, 0.9, 1.0, 0.85)
	jp.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	var jet := _particles(fx, "Jet", 260, 2.4, jp, _mat(GLOW, {
		tex = _tex("rain_streaks.png"), frames = Vector2(4, 1), orient = 1, size_scale = Vector2(1.6, 9.0),
		emissive = 0.15, lit_sun = 1.0, lit_sky = 1.6, energy = 2.6, min_pixels = 1.2, soft_distance = 0.2,
	}), box)
	_lift(jet, 0.3)
	jet.collision_base_size = 0.05
	fx.add_emitter(jet)

	# Drops scattering wider, glinting.
	var dp := _pm(Vector3.UP, 28.0, 4.0, 9.0)
	_disc(dp, 0.6, 0.2)
	dp.gravity = -up * GRAVITY + drift * 0.3
	dp.angle_max = 0.0
	dp.angle_min = 0.0
	dp.scale_min = 0.1
	dp.scale_max = 0.22
	dp.color = Color(0.85, 0.95, 1.0)
	dp.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	var drops := _particles(fx, "Drops", 160, 2.0, dp, _mat(GLOW, {
		tex = _tex("sparkle.png"), cell_range = Vector2(0, 2), emissive = 0.3, lit_sun = 3.0, lit_sky = 2.0,
		energy = 2.4, min_pixels = 1.4, soft_distance = 0.05,
	}), box)
	_lift(drops, 0.3)
	drops.collision_base_size = 0.05
	fx.add_emitter(drops)

	# Mist rolling out.
	var mp := _pm(Vector3.UP, 60.0, 0.5, 2.0)
	_disc(mp, 1.0, 0.5)
	mp.radial_velocity_min = 1.5
	mp.radial_velocity_max = 3.5
	mp.damping_min = 0.8
	mp.damping_max = 1.4
	mp.gravity = up * 0.3 + drift * 0.3
	mp.angular_velocity_min = -15.0
	mp.angular_velocity_max = 15.0
	mp.scale_min = 3.0
	mp.scale_max = 6.0
	mp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.1, Color(1, 1, 1, 0.8)], [0.6, Color(1, 1, 1, 0.4)], [1.0, Color(1, 1, 1, 0)]])
	var mist := _burst(fx, "Mist", 16, 3.5, mp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = Color(0.94, 0.97, 1.0), albedo_base = Color(0.94, 0.97, 1.0),
		opacity = 0.6, erode = 0.6, density_gamma = 0.85, forward_scatter = 0.9, sun_wrap = 0.7, ambient = 1.25,
		soft_distance = 0.8, bump = 1.5,
	}), box)
	mist.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	_lift(mist, 0.8)

	# Pebbles thrown out of the crack.
	var pp := _pm(Vector3.UP, 40.0, 3.0, 6.5)
	_disc(pp, 0.6, 0.2)
	pp.gravity = -up * GRAVITY
	pp.angular_velocity_min = -300.0
	pp.angular_velocity_max = 300.0
	pp.scale_min = 0.12
	pp.scale_max = 0.28
	pp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	pp.collision_bounce = 0.3
	pp.collision_friction = 0.5
	pp.collision_use_scale = true
	pp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 1)], [0.85, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var pebbles := _burst(fx, "Pebbles", 24, 2.2, pp, _mat(SPRITE, {
		tex = _tex("pebbles.png"), frames = Vector2(3, 3), lit_sun = 1.3, lit_sky = 1.0, min_pixels = 1.0,
	}), box)
	_lift(pebbles, 0.6)
	pebbles.collision_base_size = 0.15

	var sand := SpellDefs.ELEMENT_COLORS[SpellDefs.Element.STONE] as Color
	var ring := _decal(fx, "shockwave.png", 2.0, sand)
	var crack := _decal(fx, _magic("ground_cracks.png", "shockwave.png"), 4.0, sand.lerp(Color(0.6, 0.85, 1.0), 0.5))
	crack.rotation.y = randf() * TAU
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		fx.set_rate(jet, exp(-t * 1.4))
		fx.set_rate(drops, exp(-t * 1.8))
		var k := clampf(t / 0.9, 0.0, 1.0)
		var rs := lerpf(2.0, 14.0, 1.0 - pow(1.0 - k, 3.0))
		ring.size = Vector3(rs, ring.size.y, rs)
		ring.modulate.a = (1.0 - k) * smoothstep(0.0, 0.04, t)
		ring.emission_energy = 2.5 * (1.0 - k)
		var c := smoothstep(0.0, 0.2, t) * (1.0 - smoothstep(1.0, 3.0, t))
		var cs := lerpf(3.0, 7.0, smoothstep(0.0, 0.5, t))
		crack.size = Vector3(cs, crack.size.y, cs)
		crack.modulate.a = c
		crack.emission_energy = 1.4 * c
	)
	fx.linger = maxf(fx.linger, 3.5)
	return fx


## Seeds burst into green: leaves and petals burst outward and up, a shower of green and gold sparkles, and a
## wave of green light runs out over the ground to `radius`. About 2.5 s (sprout() keeps glowing under it).
static func seed_burst(parent: Node, pos: Vector3, up: Vector3, radius := 14.0) -> FxEffect:
	var fx := _effect(parent, "SeedBurst", pos, up, 0.5, 0.0, 0.4)
	var drift := _wind(up)
	var reach := radius * 1.5 + 10.0
	var box := AABB(Vector3(-reach, -3.0, -reach), Vector3(reach * 2.0, 20.0, reach * 2.0))
	var green := SpellDefs.ELEMENT_COLORS[SpellDefs.Element.BLOOM] as Color

	var lp := _pm(Vector3.UP, 75.0, 2.0, 5.5)
	_disc(lp, radius * 0.25, 0.3)
	lp.gravity = -up * 1.3 + drift * 0.3
	lp.damping_min = 1.0
	lp.damping_max = 2.0
	lp.angular_velocity_min = -240.0
	lp.angular_velocity_max = 240.0
	lp.scale_min = 0.22
	lp.scale_max = 0.42
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.05, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _burst(fx, "Leaves", int(40 + radius * 3.0), 2.8, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.3, lit_sky = 1.1, min_pixels = 1.0,
	}), box)
	leaves.explosiveness = 0.85
	_lift(leaves, 0.3)

	var sp := _pm(Vector3.UP, 80.0, 1.5, 5.0)
	_disc(sp, radius * 0.4, 0.3)
	sp.gravity = -up * 0.4 + drift * 0.2
	sp.damping_min = 1.2
	sp.damping_max = 2.4
	sp.angle_max = 0.0
	sp.angle_min = 0.0
	sp.scale_min = 0.2
	sp.scale_max = 0.5
	sp.lifetime_randomness = 0.4
	sp.scale_curve = _curve([[0.0, 0.0], [0.1, 1.0], [1.0, 0.2]])
	sp.color_initial_ramp = _ramp([[0.0, Color(0.42, 1.0, 0.3)], [0.6, Color(0.7, 1.0, 0.35)], [1.0, Color(1.0, 0.82, 0.3)]])
	sp.color_ramp = _ramp([[0.0, Color(1.6, 1.6, 1.6, 1)], [0.3, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var sparkles := _burst(fx, "Sparkles", int(80 + radius * 4.0), 2.0, sp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 5.0, min_pixels = 2.0, soft_distance = 0.2,
	}), box)
	sparkles.explosiveness = 0.8
	_lift(sparkles, 0.4)

	var wave := _decal(fx, "ripple.png", radius * 0.3, green)
	var wash := _decal(fx, "soft_glow.png", radius * 0.3, green.lerp(Color(1.0, 0.9, 0.4), 0.2))
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		var k := clampf(t / 1.3, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - k, 2.5)
		var rs := radius * lerpf(0.3, 1.5, e)
		wave.size = Vector3(rs, wave.size.y, rs)
		wave.modulate.a = (1.0 - k) * (1.0 - k) * smoothstep(0.0, 0.06, t) * 0.7
		wave.emission_energy = 1.5 * (1.0 - k * 0.5) * wave.modulate.a
		var ws := radius * lerpf(0.5, 1.6, e)
		wash.size = Vector3(ws, wash.size.y, ws)
		var g := smoothstep(0.0, 0.15, t) * (1.0 - smoothstep(0.6, 2.6, t))
		wash.modulate.a = g
		wash.emission_energy = 1.2 * g
	)
	fx.linger = maxf(fx.linger, 3.0)
	return fx


## Glowing fissures tear open in the ground (uplift's cracks): the crack decal grows out from the centre over
## the first 1.5 s, glows in `color` at `energy` and breathes, dust puffs rise from it, and it closes again
## over the last 1.5 s of `duration`.
static func cracks(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float, color: Color,
		energy := 1.5) -> FxEffect:
	var fx := _effect(parent, "Cracks", pos, up, duration, 0.3, 1.5)
	var drift := _wind(up)
	var reach := radius * 1.6 + 10.0
	var box := AABB(Vector3(-reach, -6.0, -reach), Vector3(reach * 2.0, 30.0, reach * 2.0))
	var crack := _decal(fx, _magic("ground_cracks.png", "shockwave.png"), radius, color)
	crack.size.y = clampf(radius, 14.0, 40.0)
	crack.rotation.y = randf() * TAU

	var dp := _pm(Vector3.UP, 25.0, 0.6, 1.8)
	_ring(dp, radius * 0.75, radius * 0.1, 1.0)
	dp.gravity = up * 0.1 + drift * 0.3
	dp.damping_min = 0.3
	dp.damping_max = 0.6
	dp.angular_velocity_min = -12.0
	dp.angular_velocity_max = 12.0
	dp.scale_min = 2.5
	dp.scale_max = 5.0
	dp.scale_curve = _curve([[0.0, 0.4], [1.0, 1.0]])
	dp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.8)], [0.6, Color(1, 1, 1, 0.5)], [1.0, Color(1, 1, 1, 0)]])
	var dusty := Color(0.66, 0.6, 0.53)
	var dust := _particles(fx, "CrackDust", int(clampf(radius * 1.2, 14.0, 50.0)), 4.0, dp, _mat(PUFF, {
		puff_tex = _tex("dust.png"), albedo = dusty, albedo_base = dusty * 0.8, base_height = 4.0, origin = pos,
		axis = up, erode = 0.6, density_gamma = 0.6, opacity = 0.8, soft_distance = 1.0, bump = 2.0,
	}), box, true)
	_lift(dust, 0.8)
	fx.add_emitter(dust)

	fx.on_tick(func(t: float, env: float, _dt: float) -> void:
		var grow := 1.0 - pow(1.0 - clampf(t / 1.5, 0.0, 1.0), 2.0)
		var s := radius * lerpf(0.45, 2.1, grow)
		crack.size = Vector3(s, crack.size.y, s)
		var close := 1.0 - smoothstep(duration - 1.5, duration, t)
		var a := smoothstep(0.0, 0.15, t) * close * fx.intensity
		crack.modulate.a = a
		crack.emission_energy = energy * a * (0.85 + 0.15 * sin(t * 6.0) * sin(t * 2.3 + 1.0))
		fx.set_rate(dust, 0.5 + 0.5 * grow if env > 0.0 else 0.0)
	)
	fx.linger = maxf(fx.linger, 4.5)
	return fx


## The ground wakes before a volcano erupts: molten cracks spread and brighten, a red glow swells in the
## ground, smoke seeps up, embers drift and the earth shakes harder and harder (`shake`, 0..1) until
## `duration`, when the eruption takes over.
static func smolder(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float) -> FxEffect:
	var fx := _effect(parent, "Smolder", pos, up, duration + 0.6, 0.4, 1.0)
	var drift := _wind(up)
	var reach := radius * 1.6 + 12.0
	var box := AABB(Vector3(-reach, -8.0, -reach), Vector3(reach * 2.0, 60.0, reach * 2.0))
	var crack := _decal(fx, _magic("ground_cracks.png", "shockwave.png"), radius * 0.4, LAVA)
	crack.size.y = clampf(radius * 1.2, 16.0, 40.0)
	crack.rotation.y = randf() * TAU
	var glow := _decal(fx, "soft_glow.png", radius * 0.8, Color(1.0, 0.32, 0.08))
	glow.size.y = crack.size.y

	var smoke_p := _pm(Vector3.UP, 12.0, 0.8, 2.2)
	_ring(smoke_p, radius * 0.45, 0.5, 0.5)
	smoke_p.gravity = up * 0.3 + drift * 0.35
	smoke_p.damping_min = 0.2
	smoke_p.damping_max = 0.4
	smoke_p.angular_velocity_min = -10.0
	smoke_p.angular_velocity_max = 10.0
	smoke_p.scale_min = 3.0
	smoke_p.scale_max = 7.0
	smoke_p.scale_curve = _curve([[0.0, 0.3], [1.0, 1.0]])
	smoke_p.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 0.7)], [0.7, Color(1, 1, 1, 0.45)], [1.0, Color(1, 1, 1, 0)]])
	var smoke_mat := _mat(PUFF, {
		puff_tex = _tex(_ash_sheet()), albedo = Color(0.36, 0.34, 0.32), albedo_base = Color(0.16, 0.15, 0.14),
		base_height = 10.0, origin = pos, axis = up, glow_color = LAVA, glow_energy = 0.0, glow_height = 6.0,
		erode = 0.55, bump = 4.0, sun_wrap = 0.3, forward_scatter = 0.2, ambient = 0.9, density_gamma = 0.8,
		soft_distance = 1.5,
	})
	var smoke := _particles(fx, "Seep", 50, 5.0, smoke_p, smoke_mat, box, true)
	_lift(smoke, 0.8)
	fx.add_emitter(smoke)

	var ep := _pm(Vector3.UP, 30.0, 1.0, 3.5)
	_ring(ep, radius * 0.4, 0.3, 0.3)
	ep.gravity = up * 0.5 + drift * 0.4
	ep.turbulence_enabled = true
	ep.turbulence_noise_strength = 1.2
	ep.turbulence_noise_scale = 6.0
	ep.turbulence_influence_min = 0.06
	ep.turbulence_influence_max = 0.16
	ep.scale_min = 0.2
	ep.scale_max = 0.5
	ep.color_ramp = _ramp([[0.0, Color(1.0, 0.8, 0.5, 1)], [0.6, Color(1.0, 0.45, 0.15, 0.8)], [1.0, Color(0.7, 0.15, 0.0, 0)]])
	var embers := _particles(fx, "Embers", 70, 3.5, ep, _mat(GLOW, {
		tex = _tex("sparks.png"), cell_range = Vector2(2, 2), tex_color = 1.0, energy = 4.0, min_pixels = 1.5,
	}), box)
	_lift(embers, 0.6)
	fx.add_emitter(embers)

	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.42, 0.15)
	light.omni_range = radius * 1.6 + 10.0
	light.omni_attenuation = 1.3
	light.light_energy = 0.0
	light.position = Vector3(0.0, 2.0, 0.0)
	fx.add_child(light)

	var phase0 := randf() * 100.0
	fx.on_tick(func(t: float, env: float, _dt: float) -> void:
		var k := clampf(t / maxf(duration, 0.1), 0.0, 1.0)
		var heat := k * k
		var n := t * 11.0 + phase0
		var flick := 0.15 * sin(n) * sin(n * 0.41 + 1.0) + 0.08 * sin(n * 3.1)
		var s := radius * lerpf(0.5, 2.2, 1.0 - pow(1.0 - k, 1.6))
		crack.size = Vector3(s, crack.size.y, s)
		var fade := 1.0 - smoothstep(duration, duration + 0.6, t)
		crack.modulate.a = smoothstep(0.0, 0.3, t) * fade
		crack.emission_energy = (1.0 + 8.0 * heat) * (1.0 + flick) * fade
		var gs := radius * lerpf(0.6, 1.8, k)
		glow.size = Vector3(gs, glow.size.y, gs)
		glow.modulate.a = crack.modulate.a * (0.3 + 0.7 * k)
		glow.emission_energy = (0.4 + 3.2 * heat) * (1.0 + flick) * fade
		light.light_energy = (0.5 + 6.0 * heat) * (1.0 + flick) * fade
		smoke_mat.set_shader_parameter("glow_energy", 1.5 * heat * fade)
		fx.set_rate(smoke, 0.3 + 0.7 * k)
		fx.set_rate(embers, smoothstep(0.2, 0.9, k))
		if env > 0.0 and t < duration:
			fx.emit_shake(clampf(0.06 + 0.42 * heat + 0.06 * flick, 0.0, 1.0))
		elif t >= duration and fx._shaking:
			fx.emit_shake(0.0)
	)
	fx.linger = maxf(fx.linger, 5.5)
	return fx


## A totem is raised: a column of warm light stands on the spot and fades, leaves and golden motes swirl up
## around it and a ring of light settles on the ground. About 3 s.
static func totem_rise(parent: Node, pos: Vector3, up: Vector3, color: Color) -> FxEffect:
	var fx := _effect(parent, "TotemRise", pos, up, 1.2, 0.0, 0.8)
	var box := AABB(Vector3(-12.0, -3.0, -12.0), Vector3(24.0, 26.0, 24.0))
	var bright := _bright(color)
	var pp := _pm(Vector3.UP, 0.0, 0.0, 0.0)
	pp.angle_max = 0.0
	pp.angle_min = 0.0
	pp.scale_min = 2.4
	pp.scale_max = 2.4
	pp.scale_curve = _curve([[0.0, 0.3], [0.2, 1.0], [1.0, 0.8]])
	pp.color_ramp = _ramp([[0.0, Color(color, 0.0)], [0.1, bright], [0.5, color], [1.0, Color(color, 0.0)]])
	_burst(fx, "Column", 1, 2.2, pp, _mat(GLOW, {
		tex = _tex("soft_glow.png"), frames = Vector2(1, 1), orient = 3, size_scale = Vector2(1.0, 7.0), lift = 0.45,
		energy = 2.2, soft_distance = 0.6,
	}), box)

	var lp := _pm(Vector3.UP, 15.0, 1.0, 2.5)
	_ring(lp, 1.4, 0.6, 0.3)
	lp.gravity = up * 0.6
	lp.tangential_accel_min = 4.0
	lp.tangential_accel_max = 7.0
	lp.damping_min = 0.4
	lp.damping_max = 0.8
	lp.angular_velocity_min = -200.0
	lp.angular_velocity_max = 200.0
	lp.scale_min = 0.18
	lp.scale_max = 0.32
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.1, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _particles(fx, "Leaves", 30, 2.2, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.2, lit_sky = 1.1, min_pixels = 1.0,
	}), box)
	_lift(leaves, 0.2)
	fx.add_emitter(leaves)

	var mp := lp.duplicate() as ParticleProcessMaterial
	mp.angle_max = 0.0
	mp.angle_min = 0.0
	mp.initial_velocity_min = 1.5
	mp.initial_velocity_max = 3.5
	mp.scale_min = 0.12
	mp.scale_max = 0.26
	mp.color_ramp = _ramp([[0.0, Color(bright, 0.0)], [0.15, bright], [0.6, color], [1.0, Color(color, 0.0)]])
	var motes := _particles(fx, "Motes", 70, 2.4, mp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 4.5, min_pixels = 1.8, soft_distance = 0.2,
	}), box)
	_lift(motes, 0.2)
	fx.add_emitter(motes)

	var light := OmniLight3D.new()
	light.light_color = color
	light.omni_range = 9.0
	light.light_energy = 0.0
	light.position = Vector3(0.0, 2.0, 0.0)
	fx.add_child(light)
	var ring := _decal(fx, "shockwave.png", 2.0, color)
	var glyph := _decal(fx, _magic("glyph_cast.png", "soft_glow.png"), 4.0, color)
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		light.light_energy = 5.0 * exp(-t * 1.6) * smoothstep(0.0, 0.05, t)
		var k := clampf(t / 1.2, 0.0, 1.0)
		var rs := lerpf(1.5, 9.0, 1.0 - pow(1.0 - k, 3.0))
		ring.size = Vector3(rs, ring.size.y, rs)
		ring.modulate.a = (1.0 - k) * smoothstep(0.0, 0.05, t)
		ring.emission_energy = 2.5 * (1.0 - k)
		var g := smoothstep(0.0, 0.2, t) * (1.0 - smoothstep(1.0, 3.0, t))
		glyph.rotation.y = t * 0.5
		glyph.modulate.a = g
		glyph.emission_energy = 1.8 * g
	)
	fx.linger = maxf(fx.linger, 3.0)
	return fx


## Liora calls the village to prayer: a slow ring of golden light spreads out from her over `radius` metres,
## a soft pillar of light rises from her and golden motes drift up all around. About 4 s.
static func call_ring(parent: Node, pos: Vector3, up: Vector3, color: Color, radius := 60.0) -> FxEffect:
	var fx := _effect(parent, "CallRing", pos, up, 2.5, 0.2, 1.2)
	var drift := _wind(up)
	var reach := radius * 1.3 + 10.0
	var box := AABB(Vector3(-reach, -10.0, -reach), Vector3(reach * 2.0, 40.0, reach * 2.0))
	var bright := _bright(color)
	var pp := _pm(Vector3.UP, 0.0, 0.0, 0.0)
	pp.angle_max = 0.0
	pp.angle_min = 0.0
	pp.scale_min = 3.0
	pp.scale_max = 3.0
	pp.scale_curve = _curve([[0.0, 0.4], [0.3, 1.0], [1.0, 1.0]])
	pp.color_ramp = _ramp([[0.0, Color(color, 0.0)], [0.15, bright], [1.0, Color(color, 0.0)]])
	_burst(fx, "Pillar", 1, 3.0, pp, _mat(GLOW, {
		tex = _tex("soft_glow.png"), frames = Vector2(1, 1), orient = 3, size_scale = Vector2(1.0, 9.0), lift = 0.45,
		energy = 1.8, soft_distance = 0.6,
	}), box)
	var mp := _pm(Vector3.UP, 15.0, 0.5, 1.6)
	_disc(mp, radius * 0.7, 1.0)
	mp.gravity = up * 0.3 + drift * 0.1
	mp.damping_min = 0.2
	mp.damping_max = 0.5
	mp.angle_max = 0.0
	mp.angle_min = 0.0
	mp.scale_min = 0.25
	mp.scale_max = 0.5
	mp.scale_curve = _curve([[0.0, 0.0], [0.15, 1.0], [1.0, 0.3]])
	mp.color_ramp = _ramp([[0.0, Color(bright, 0.0)], [0.2, bright], [0.6, color], [1.0, Color(color, 0.0)]])
	var motes := _particles(fx, "Motes", int(clampf(radius * 3.0, 60.0, 240.0)), 3.5, mp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 3.5, min_pixels = 2.0, soft_distance = 0.3,
	}), box)
	_lift(motes, 0.5)
	fx.add_emitter(motes)
	var ring := _decal(fx, "shockwave.png", 4.0, color)
	ring.size.y = 40.0
	var ring2 := _decal(fx, "ripple.png", 4.0, color)
	ring2.size.y = 40.0
	var light := OmniLight3D.new()
	light.light_color = color
	light.omni_range = 16.0
	light.light_energy = 0.0
	light.position = Vector3(0.0, 2.5, 0.0)
	fx.add_child(light)
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		light.light_energy = 4.0 * smoothstep(0.0, 0.3, t) * exp(-t * 0.7)
		var k := clampf(t / 3.2, 0.0, 1.0)
		var rs := lerpf(3.0, radius * 2.0, 1.0 - pow(1.0 - k, 2.2))
		ring.size = Vector3(rs, ring.size.y, rs)
		ring.modulate.a = (1.0 - k) * smoothstep(0.0, 0.1, t)
		ring.emission_energy = 3.0 * (1.0 - k * 0.5) * ring.modulate.a
		var k2 := clampf((t - 0.5) / 3.2, 0.0, 1.0)
		var r2 := lerpf(3.0, radius * 1.7, 1.0 - pow(1.0 - k2, 2.2))
		ring2.size = Vector3(r2, ring2.size.y, r2)
		ring2.modulate.a = (1.0 - k2) * smoothstep(0.5, 0.7, t) * 0.8
		ring2.emission_energy = 2.0 * ring2.modulate.a
	)
	fx.linger = maxf(fx.linger, 4.5)
	return fx


## M7 Wetland (Tide + Bloom): water wells up through the ground into still pools and a marsh rises. Rings
## spread on new water all over the area (landing on the real ground), glints wink on it, a low mist gathers
## and lies on it, reed-green motes and leaves rise, and a wave of teal light runs out over the ground. Runs
## `duration` seconds and fades over the last 3.
static func wetland(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float) -> FxEffect:
	var fx := _effect(parent, "Wetland", pos, up, duration, 0.6, 3.0)
	var drift := _wind(up)
	var reach := radius * 1.4 + 12.0
	var box := AABB(Vector3(-reach, -20.0, -reach), Vector3(reach * 2.0, 44.0, reach * 2.0))
	var q := quality_scale()
	var teal := SpellDefs.color_of(&"wetland")
	_ground(fx, radius + 4.0, 20.0, 20.0)

	# Rings on the new water: shot down onto the ground heightfield (hidden until they land), then they widen
	# and fade like drops on a pond.
	var rp := _pm(Vector3.DOWN, 0.0, 300.0, 350.0)
	_disc(rp, radius * 0.9, 0.0)
	rp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	rp.collision_bounce = 0.0
	rp.collision_friction = 1.0
	rp.scale_min = 1.8
	rp.scale_max = 3.8
	rp.scale_curve = _curve([[0.0, 0.2], [0.15, 0.25], [1.0, 1.0]])
	rp.color = Color(0.78, 0.93, 1.0)
	rp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.12, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 0.85)], [1.0, Color(1, 1, 1, 0)]])
	var ripples := _particles(fx, "Ripples", int(clampf(radius * 4.0, 30.0, 120.0) * q), 2.4, rp, _mat(GLOW, {
		tex = _tex("ripple.png"), frames = Vector2(1, 1), orient = 2, lift = 0.0, emissive = 0.5, lit_sun = 0.9,
		lit_sky = 1.4, energy = 1.8, min_pixels = 0.0, soft_distance = 0.0,
	}), box)
	ripples.collision_base_size = 0.02
	_lift(ripples, 18.0)
	fx.add_emitter(ripples)

	# Glints on the water: tiny sparkles winking where the light catches it.
	var gp := _pm(Vector3.DOWN, 0.0, 300.0, 350.0)
	_disc(gp, radius * 0.85, 0.0)
	gp.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	gp.collision_bounce = 0.0
	gp.collision_friction = 1.0
	gp.scale_min = 0.18
	gp.scale_max = 0.4
	gp.scale_curve = _curve([[0.0, 0.0], [0.25, 0.0], [0.45, 1.0], [1.0, 0.0]])
	gp.color = Color(0.85, 0.97, 1.0)
	var glints := _particles(fx, "Glints", int(clampf(radius * 3.0, 24.0, 90.0) * q), 1.2, gp, _mat(GLOW, {
		tex = _tex("sparkle.png"), lift = 0.5, energy = 3.5, min_pixels = 1.5, soft_distance = 0.1,
	}), box)
	glints.collision_base_size = 0.02
	_lift(glints, 18.0)
	fx.add_emitter(glints)

	# A low mist gathering on the marsh.
	var mp := _pm(Vector3.UP, 30.0, 0.05, 0.25)
	_disc(mp, radius * 0.8, 1.0)
	mp.gravity = drift * 0.15
	mp.angular_velocity_min = -5.0
	mp.angular_velocity_max = 5.0
	mp.scale_min = radius * 0.3
	mp.scale_max = radius * 0.5
	mp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.35, Color(1, 1, 1, 0.8)], [0.7, Color(1, 1, 1, 0.7)], [1.0, Color(1, 1, 1, 0)]])
	var mist_c := Color(0.8, 0.88, 0.87)
	var mist := _particles(fx, "Mist", int(clampf(radius * 0.8, 8.0, 20.0) * q), 7.0, mp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = mist_c, albedo_base = mist_c, opacity = 0.1, erode = 0.45,
		forward_scatter = 0.5, sun_wrap = 0.8, ambient = 1.2, soft_distance = 2.0, density_gamma = 0.7, bump = 1.0,
	}), box, true)
	_lift(mist, 0.6)
	fx.add_emitter(mist)

	# Reed-green motes and leaves rising slowly out of the marsh.
	var lp := _pm(Vector3.UP, 20.0, 0.6, 1.8)
	_disc(lp, radius * 0.8, 0.4)
	lp.gravity = up * 0.1 + drift * 0.25
	lp.damping_min = 0.3
	lp.damping_max = 0.7
	lp.scale_min = 0.25
	lp.scale_max = 0.6
	lp.scale_curve = _curve([[0.0, 0.0], [0.15, 1.0], [1.0, 0.4]])
	lp.color_initial_ramp = _ramp([[0.0, Color(0.4, 0.95, 0.5)], [0.5, Color(0.5, 0.95, 0.85)], [1.0, Color(0.9, 1.0, 0.6)]])
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 0.7)], [1.0, Color(1, 1, 1, 0)]])
	var motes := _particles(fx, "Motes", int(clampf(radius * 3.0, 24.0, 80.0) * q), 3.5, lp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 4.0, min_pixels = 1.8, soft_distance = 0.3,
	}), box)
	_lift(motes, 0.4)
	fx.add_emitter(motes)
	var leaf := lp.duplicate() as ParticleProcessMaterial
	leaf.color_initial_ramp = null
	leaf.gravity = -up * 0.3 + drift * 0.3
	leaf.angular_velocity_min = -120.0
	leaf.angular_velocity_max = 120.0
	leaf.scale_min = 0.3
	leaf.scale_max = 0.55
	leaf.scale_curve = null
	var leaves := _particles(fx, "Leaves", int(clampf(radius * 1.2, 10.0, 36.0) * q), 3.5, leaf, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.2, lit_sky = 1.0, min_pixels = 1.0,
	}), box)
	_lift(leaves, 0.5)
	fx.add_emitter(leaves)

	# A wave of teal light runs out over the ground, and a soft glow stays while the marsh fills.
	var wave := _decal(fx, "ripple.png", radius * 0.3, teal)
	var glow := _decal(fx, "soft_glow.png", radius * 2.4, teal.lerp(Color(0.6, 1.0, 0.8), 0.3))
	fx.on_tick(func(t: float, env: float, _dt: float) -> void:
		var k := clampf(t / 1.8, 0.0, 1.0)
		var rs := radius * lerpf(0.3, 2.3, 1.0 - pow(1.0 - k, 2.5))
		wave.size = Vector3(rs, wave.size.y, rs)
		wave.modulate.a = (1.0 - k) * (1.0 - k) * smoothstep(0.0, 0.08, t) * 0.75
		wave.emission_energy = 1.4 * wave.modulate.a
		var g := smoothstep(0.0, 1.0, t) * env * 0.5
		glow.modulate.a = g
		glow.emission_energy = 0.6 * g
		fx.set_rate(ripples, lerpf(1.0, 0.5, clampf(t / maxf(duration, 0.1), 0.0, 1.0)))
	)
	fx.linger = maxf(fx.linger, 7.0)
	return fx


## M7 Rootbind on land (Stone + Bloom): living roots spread through the soil under the area as golden-green
## veins of light, a ring of light draws inward as the ground is pulled tight, leaves and sparkles rise along
## the roots and loose soil settles. Runs `duration` seconds; the veins fade over the last 3.
static func rootbind(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float) -> FxEffect:
	var fx := _effect(parent, "Rootbind", pos, up, duration, 0.2, 3.0)
	var drift := _wind(up)
	var reach := radius * 1.6 + 10.0
	var box := AABB(Vector3(-reach, -6.0, -reach), Vector3(reach * 2.0, 26.0, reach * 2.0))
	var q := quality_scale()
	var gold := Color(0.78, 0.95, 0.42)
	var roots_file := "magic/ground_roots.png" if ResourceLoader.exists(FX + "magic/ground_roots.png") \
			else _magic("ground_cracks.png", "shockwave.png")
	var veins := _decal(fx, roots_file, radius, gold)
	veins.size.y = clampf(radius, 14.0, 40.0)
	veins.rotation.y = randf() * TAU
	var veins2 := _decal(fx, roots_file, radius, gold.lerp(Color(1.0, 0.85, 0.5), 0.4))
	veins2.size.y = veins.size.y
	veins2.rotation.y = veins.rotation.y + 1.9
	var bind := _decal(fx, "ripple.png", radius * 2.2, gold.lerp(Color.WHITE, 0.2))

	var sp := _pm(Vector3.UP, 30.0, 0.8, 2.6)
	_ring(sp, radius * 0.85, radius * 0.1, 0.4)
	sp.gravity = up * 0.05 + drift * 0.2
	sp.damping_min = 0.6
	sp.damping_max = 1.2
	sp.angle_max = 0.0
	sp.angle_min = 0.0
	sp.scale_min = 0.18
	sp.scale_max = 0.42
	sp.scale_curve = _curve([[0.0, 0.0], [0.1, 1.0], [1.0, 0.2]])
	sp.color_initial_ramp = _ramp([[0.0, Color(0.6, 1.0, 0.35)], [0.6, Color(0.9, 0.95, 0.4)], [1.0, Color(1.0, 0.8, 0.35)]])
	sp.color_ramp = _ramp([[0.0, Color(1.5, 1.5, 1.5, 1)], [0.3, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var sparks := _particles(fx, "Sparkles", int(clampf(radius * 5.0, 40.0, 120.0) * q), 2.2, sp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 4.5, min_pixels = 1.8, soft_distance = 0.2,
	}), box)
	_lift(sparks, 0.3)
	fx.add_emitter(sparks)

	var lp := _pm(Vector3.UP, 60.0, 1.5, 4.0)
	_ring(lp, radius * 0.7, radius * 0.1, 0.3)
	lp.gravity = -up * 1.2 + drift * 0.3
	lp.damping_min = 0.8
	lp.damping_max = 1.6
	lp.angular_velocity_min = -220.0
	lp.angular_velocity_max = 220.0
	lp.scale_min = 0.22
	lp.scale_max = 0.42
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.05, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _burst(fx, "Leaves", int(clampf(radius * 3.0, 24.0, 70.0) * q), 2.8, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.3, lit_sky = 1.1, min_pixels = 1.0,
	}), box)
	leaves.explosiveness = 0.7
	_lift(leaves, 0.3)

	# Loose soil settling: low dust puffs drawn in toward the centre.
	var dp := _pm(Vector3.UP, 20.0, 0.2, 0.8)
	_ring(dp, radius * 0.95, radius * 0.6, 0.6)
	dp.radial_accel_min = -1.6
	dp.radial_accel_max = -0.8
	dp.gravity = -up * 0.15 + drift * 0.2
	dp.damping_min = 0.4
	dp.damping_max = 0.8
	dp.angular_velocity_min = -10.0
	dp.angular_velocity_max = 10.0
	dp.scale_min = 2.0
	dp.scale_max = 4.0
	dp.scale_curve = _curve([[0.0, 0.5], [1.0, 1.0]])
	dp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.2, Color(1, 1, 1, 0.6)], [1.0, Color(1, 1, 1, 0)]])
	var dusty := Color(0.64, 0.58, 0.48)
	var dust := _burst(fx, "Soil", int(clampf(radius * 1.2, 12.0, 36.0) * q), 3.0, dp, _mat(PUFF, {
		puff_tex = _tex("dust.png"), albedo = dusty, albedo_base = dusty * 0.8, base_height = 3.0, origin = pos,
		axis = up, erode = 0.6, density_gamma = 0.6, opacity = 0.7, soft_distance = 1.0, bump = 2.0,
	}), box)
	dust.explosiveness = 0.6
	_lift(dust, 0.6)

	fx.on_tick(func(t: float, env: float, _dt: float) -> void:
		# The roots spread out from the centre over 2 s, breathe while they bind, and fade at the end.
		var grow := 1.0 - pow(1.0 - clampf(t / 2.0, 0.0, 1.0), 2.0)
		var rs := radius * lerpf(0.35, 2.15, grow)
		veins.size = Vector3(rs, veins.size.y, rs)
		veins2.size = Vector3(rs * 0.82, veins2.size.y, rs * 0.82)
		var close := 1.0 - smoothstep(duration - 3.0, duration, t)
		var a := smoothstep(0.0, 0.2, t) * close * fx.intensity
		var pulse := 0.8 + 0.2 * sin(t * 3.2)
		veins.modulate.a = a
		veins.emission_energy = 1.6 * a * pulse
		veins2.modulate.a = a * 0.7
		veins2.emission_energy = 1.1 * a * pulse
		# The binding ring draws inward over the first 1.6 s.
		var k := clampf(t / 1.6, 0.0, 1.0)
		var bs := radius * lerpf(2.3, 0.3, k * k)
		bind.size = Vector3(bs, bind.size.y, bs)
		bind.modulate.a = sin(k * PI) * 0.8
		bind.emission_energy = 1.6 * bind.modulate.a
		fx.set_rate(sparks, (1.0 - smoothstep(2.5, 6.0, t)) * (1.0 if env > 0.0 else 0.0))
	)
	fx.linger = maxf(fx.linger, 4.0)
	return fx


## M7 Rootbind across water: a root bridge grows from the shore point `from` to `to` over `duration`
## seconds (the world's bridge itself comes from WorldSim.add_bridge). A bright growth front of golden-green
## light runs across the water shedding leaves and spray, and leaves a line of glowing motes along the way.
static func root_bridge(parent: Node, from: Vector3, to: Vector3, width: float, duration: float) -> FxEffect:
	# (Prewarm builds it at the planet's centre: any up will do there.)
	var up := from.normalized() if from.length_squared() > 1.0 else Vector3.UP
	var fx := _effect(parent, "RootBridge", from, up, duration + 2.0, 0.3, 2.5)
	var drift := _wind(up)
	var q := quality_scale()
	var gold := Color(0.78, 0.95, 0.42)
	var local_to := fx.global_transform.affine_inverse() * to if fx.is_inside_tree() else to - from
	# The emitters travel along the bridge: their box must hold the whole of it from either end.
	var ext := local_to.abs() + Vector3(12.0, 14.0, 12.0)
	var box := AABB(-ext, ext * 2.0)
	var length := from.distance_to(to)

	# The growth front: sparkles, leaves and spray where the roots dip into the water.
	var sp := _pm(Vector3.UP, 70.0, 0.8, 2.5)
	_ball(sp, width * 0.4)
	sp.gravity = up * 0.1 + drift * 0.2
	sp.damping_min = 0.8
	sp.damping_max = 1.4
	sp.angle_max = 0.0
	sp.angle_min = 0.0
	sp.scale_min = 0.2
	sp.scale_max = 0.5
	sp.scale_curve = _curve([[0.0, 0.0], [0.1, 1.0], [1.0, 0.1]])
	sp.color_initial_ramp = _ramp([[0.0, Color(0.6, 1.0, 0.35)], [1.0, Color(1.0, 0.85, 0.4)]])
	sp.color_ramp = _ramp([[0.0, Color(1.6, 1.6, 1.6, 1)], [0.4, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var front := _particles(fx, "Front", int(90 * q), 1.4, sp, _mat(GLOW, {
		tex = _tex("sparkle.png"), energy = 5.0, min_pixels = 2.0, soft_distance = 0.2,
	}), box)
	fx.add_emitter(front)
	var lp := _pm(Vector3.UP, 55.0, 1.5, 3.5)
	_ball(lp, width * 0.35)
	lp.gravity = -up * 1.5 + drift * 0.3
	lp.damping_min = 0.6
	lp.damping_max = 1.2
	lp.angular_velocity_min = -220.0
	lp.angular_velocity_max = 220.0
	lp.scale_min = 0.25
	lp.scale_max = 0.45
	lp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.05, Color(1, 1, 1, 1)], [0.8, Color(1, 1, 1, 1)], [1.0, Color(1, 1, 1, 0)]])
	var leaves := _particles(fx, "Leaves", int(36 * q), 2.4, lp, _mat(SPRITE, {
		tex = _tex("leaves.png"), lit_sun = 1.3, lit_sky = 1.1, min_pixels = 1.0,
	}), box)
	fx.add_emitter(leaves)
	var wp := _pm(Vector3.UP, 30.0, 1.0, 2.6)
	_ball(wp, width * 0.5)
	wp.gravity = -up * 6.0
	wp.angle_max = 0.0
	wp.scale_min = 0.5
	wp.scale_max = 1.0
	wp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0.8)], [1.0, Color(1, 1, 1, 0)]])
	var spray := _particles(fx, "Spray", int(30 * q), 0.7, wp, _mat(GLOW, {
		tex = _tex("splash.png"), frames = Vector2(2, 2), cell_range = Vector2(0, 2), orient = 3, lift = 0.42,
		emissive = 0.0, lit_sun = 0.9, lit_sky = 1.4, energy = 1.3, min_pixels = 1.0, soft_distance = 0.05,
	}), box)
	fx.add_emitter(spray)
	# The glowing line it leaves: motes that hang over the new roots and fade slowly.
	var tp := _pm(Vector3.UP, 10.0, 0.0, 0.15)
	_ball(tp, width * 0.3)
	tp.gravity = up * 0.04
	tp.angle_max = 0.0
	tp.scale_min = 0.3
	tp.scale_max = 0.6
	tp.color = gold
	tp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.1, Color(1, 1, 1, 0.9)], [0.7, Color(1, 1, 1, 0.5)], [1.0, Color(1, 1, 1, 0)]])
	var trail := _particles(fx, "Trail", int(clampf(length * 4.0, 30.0, 300.0) * q), duration * 0.6 + 2.0, tp, _mat(GLOW, {
		tex = _tex("soft_glow.png"), frames = Vector2(1, 1), energy = 2.2, min_pixels = 1.5, soft_distance = 0.3,
	}), box)
	fx.add_emitter(trail)
	var emitters: Array[GPUParticles3D] = [front, leaves, spray, trail]
	var a := from.normalized()
	var b := to.normalized()
	var ra := from.length()
	var rb := to.length()
	var on_planet := ra > 1.0 and rb > 1.0
	fx.on_tick(func(t: float, _env: float, _dt: float) -> void:
		var k := clampf(t / maxf(duration, 0.1), 0.0, 1.0)
		var e := 1.0 - pow(1.0 - k, 1.6)
		var p := a.slerp(b, e) * (lerpf(ra, rb, e) + 0.4) if on_planet else from.lerp(to, e)
		for em in emitters:
			if is_instance_valid(em):
				em.global_position = p
		var on := 1.0 if t < duration else 0.0
		fx.set_rate(front, on)
		fx.set_rate(leaves, on)
		fx.set_rate(spray, on)
		fx.set_rate(trail, on)
	)
	fx.linger = maxf(fx.linger, duration * 0.6 + 3.0)
	return fx


## Particle budgets scale with the quality preset (GameSettings.quality 0..3: low, medium, high, ultra).
static func quality_scale() -> float:
	return [0.5, 0.75, 1.0, 1.3][clampi(GameSettings.quality, 0, 3)]


## Builds every spell effect once at `at` so their shaders, particle programs, pipelines and decal textures
## are compiled and loaded behind the loading screen instead of on the first cast. The default is the
## planet's centre: inside the view whenever the camera looks at the planet, but hidden behind the ground.
## The effects free themselves within a few seconds. Also loads every sound (Sfx.prewarm).
static func prewarm(parent: Node, at := Vector3.ZERO, up := Vector3.UP) -> void:
	var c := Color(0.6, 0.85, 1.0)
	var list: Array[FxEffect] = [
		rain(parent, at, up, 20.0, 1.0), volcano(parent, at, up, 1.0), steam(parent, at, up, 1.0),
		sprout(parent, at, up), cast(parent, at, up, c), impact(parent, at, up, c, 10.0, 1.2),
		uplift(parent, at, up, 20.0, 1.0), spring(parent, at, up), gather(parent, at, up, 20.0, 1.0),
		spring_burst(parent, at, up), seed_burst(parent, at, up), cracks(parent, at, up, 10.0, 1.0, c),
		smolder(parent, at, up, 10.0, 1.0), totem_rise(parent, at, up, c), call_ring(parent, at, up, c),
		anticipation(parent, at, up, c, 0.8),
		# M7 spells
		wetland(parent, at, up, 12.0, 1.0), rootbind(parent, at, up, 10.0, 1.0),
		root_bridge(parent, at, at + Vector3(6.0, 0.0, 0.0), 4.0, 1.0),
	]
	for fx in list:
		fx.duration = minf(fx.duration, 1.0) if fx.duration >= 0.0 else 1.0
		fx.fade_out = minf(fx.fade_out, 0.5)
		fx.linger = minf(fx.linger, 3.0)
	HeroineStreak.launch(parent, at, at + up * 6.0 + Vector3(3.0, 0.0, 0.0), c)
	var motes := WorshipMotes.new()
	motes.name = "PrewarmMotes"
	motes.chimes = false
	motes.fallback_target = at + up * 8.0
	parent.add_child(motes)
	motes.emit_mote(at, 0.0)
	parent.get_tree().create_timer(3.0).timeout.connect(motes.queue_free)
	Sfx.prewarm()


static func _bright(c: Color) -> Color:
	return Color(minf(c.r * 1.6 + 0.25, 2.2), minf(c.g * 1.6 + 0.25, 2.2), minf(c.b * 1.6 + 0.25, 2.2))


## A texture from res://assets/fx/magic/, or an older sheet while that isn't installed.
static func _magic(file: String, fallback: String) -> String:
	return "magic/" + file if ResourceLoader.exists(FX + "magic/" + file) else fallback


# --- Building blocks ------------------------------------------------------------------------------

static func _effect(parent: Node, effect_name: String, pos: Vector3, up: Vector3, duration: float,
		fade_in: float, fade_out: float) -> FxEffect:
	var fx := FxEffect.new()
	fx.name = effect_name
	fx.duration = duration
	fx.fade_in = fade_in
	fx.fade_out = fade_out
	parent.add_child(fx)
	var xf := Transform3D(_frame(up.normalized()), pos)
	if fx.is_inside_tree():
		fx.global_transform = xf
	else:
		fx.transform = xf
	return fx


## Y = up, X pointing downwind (any tangent if there's no wind).
static func _frame(up: Vector3) -> Basis:
	var t := _wind(up)
	if t.length() < 0.01:
		t = up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT)
	var x := t.normalized()
	var z := x.cross(up).normalized()
	return Basis(x, up, z)


## `wind`, flattened onto the ground plane.
static func _wind(up: Vector3) -> Vector3:
	var u := up.normalized()
	return wind - u * wind.dot(u)


static func _tex(file: String) -> Texture2D:
	return load(FX + file)


## Round volcanic ash puffs if installed, else the billow sheet.
static func _ash_sheet() -> String:
	return "ash_puffs.png" if ResourceLoader.exists(FX + "ash_puffs.png") else "smoke.png"


static func _mat(shader: Shader, params: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	for k in params:
		m.set_shader_parameter(k, params[k])
	return m


## A process material emitting along local `dir` with a random flipbook cell and rotation.
static func _pm(dir: Vector3, spread: float, v_min: float, v_max: float) -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.direction = dir
	pm.spread = spread
	pm.initial_velocity_min = v_min
	pm.initial_velocity_max = v_max
	pm.gravity = Vector3.ZERO
	pm.anim_offset_max = 1.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	return pm


static func _disc(pm: ParticleProcessMaterial, radius: float, height: float) -> void:
	_ring(pm, radius, 0.0, height)


static func _ring(pm: ParticleProcessMaterial, radius: float, inner: float, height: float) -> void:
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = radius
	pm.emission_ring_inner_radius = inner
	pm.emission_ring_height = height


static func _ball(pm: ParticleProcessMaterial, radius: float) -> void:
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius


## Curve from [[x, y], ...] points (y in 0..1).
static func _curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p in points:
		c.add_point(Vector2(p[0], p[1]))
	var t := CurveTexture.new()
	t.curve = c
	return t


## Gradient from [[offset, Color], ...] stops.
static func _ramp(stops: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(stops.map(func(s: Array) -> float: return s[0]))
	g.colors = PackedColorArray(stops.map(func(s: Array) -> Color: return s[1]))
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


static func _particles(fx: FxEffect, node_name: String, amount: int, lifetime: float,
		pm: ParticleProcessMaterial, mat: ShaderMaterial, box: AABB, sort := false) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = maxi(amount, 1)
	p.lifetime = lifetime
	p.local_coords = false
	p.fixed_fps = 30
	p.process_material = pm
	p.visibility_aabb = box
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH if sort else GPUParticles3D.DRAW_ORDER_INDEX
	var quad := QuadMesh.new()
	quad.material = mat
	p.draw_pass_1 = quad
	fx.add_child(p)
	return p


## Raises an emitter `y` metres along the effect's up, keeping its visibility box (given in the
## effect's space) where it was.
static func _lift(p: GPUParticles3D, y: float) -> void:
	p.position = Vector3(0.0, y, 0.0)
	var box := p.visibility_aabb
	box.position.y -= y
	p.visibility_aabb = box


## A one-shot burst that fires as soon as it's added.
static func _burst(fx: FxEffect, node_name: String, amount: int, lifetime: float,
		pm: ParticleProcessMaterial, mat: ShaderMaterial, box: AABB) -> GPUParticles3D:
	var p := _particles(fx, node_name, amount, lifetime, pm, mat, box)
	p.one_shot = true
	p.explosiveness = 1.0
	fx.add_emitter(p, 1.0, false)
	p.emitting = true
	return p


## An emissive decal projected down onto the ground (rings, glows), `size` metres across. Note: a decal's
## modulate alpha fades only its albedo, not its emission, so fades must scale emission_energy too.
static func _decal(fx: FxEffect, file: String, size: float, color: Color) -> Decal:
	var d := Decal.new()
	d.texture_emission = _tex(file)
	d.texture_albedo = _tex(file)
	d.albedo_mix = 0.0
	d.modulate = Color(color.r, color.g, color.b, 0.0)
	d.emission_energy = 0.0
	d.size = Vector3(size, 24.0, size)
	d.upper_fade = 0.15
	d.lower_fade = 0.15
	# Not on Liora: a spell's light lies on the ground, not over her.
	d.cull_mask = 0xFFFFF & ~HERO_LAYER
	fx.add_child(d)
	return d


## A heightfield of the ground under the effect, so falling particles land on the terrain.
## `refresh`: 0 renders it once, a number of seconds re-renders it that often (for ground that
## changes under the effect, like a growing cone), and a negative value every frame (uplift).
static func _ground(fx: FxEffect, radius: float, above: float, below: float, refresh := 0.0) -> void:
	if not ground_collision:
		return
	var hf := GPUParticlesCollisionHeightField3D.new()
	hf.name = "Ground"
	hf.size = Vector3(radius * 2.0, above + below, radius * 2.0)
	hf.position = Vector3(0.0, (above - below) * 0.5, 0.0)
	hf.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_256
	hf.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_ALWAYS if refresh < 0.0 \
			else GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
	fx.add_child(hf)
	if refresh > 0.0:
		var s := {left = refresh}
		fx.on_tick(func(_t: float, _env: float, dt: float) -> void:
			s.left -= dt
			var due: bool = s.left <= 0.0
			hf.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_ALWAYS if due \
					else GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
			if due:
				s.left = refresh
		)
