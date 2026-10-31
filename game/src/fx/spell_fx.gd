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
## mist. Fades in over 3 s and out over the last 4 s of `duration`.
static func rain(parent: Node, pos: Vector3, up: Vector3, radius: float, duration: float) -> FxEffect:
	var fx := _effect(parent, "Rain", pos, up, duration, 3.0, 4.0)
	var drift := _wind(up)
	var top := clampf(SEA_LEVEL + CLOUD_BASE - pos.length(), 25.0, 140.0)
	var box := AABB(Vector3(-radius - 20.0, -30.0, -radius - 20.0), Vector3(radius * 2.0 + 40.0, top + 40.0, radius * 2.0 + 40.0))
	_ground(fx, radius + 6.0, top + 6.0, 30.0)

	# Streaks, from the cloud base to wherever they hit the ground (then they splash).
	var fall := 17.0
	var pm := _pm(Vector3.DOWN, 2.0, fall * 0.9, fall * 1.1)
	_disc(pm, radius, 3.0)
	pm.gravity = -up * 4.0 + drift * 1.2
	pm.particle_flag_align_y = true
	pm.angle_max = 0.0
	pm.angle_min = 0.0
	pm.scale_min = 0.07
	pm.scale_max = 0.11
	pm.color = Color(0.8, 0.86, 0.95, 0.7)
	pm.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	var count := int(clampf(radius * radius * 4.0, 800.0, 6000.0))
	var streaks := _particles(fx, "Streaks", count, top / fall + 1.5, pm, _mat(GLOW, {
		tex = _tex("rain_streaks.png"), frames = Vector2(4, 1), orient = 1, size_scale = Vector2(1.0, 24.0),
		emissive = 0.0, lit_sun = 0.6, lit_sky = 1.4, energy = 2.2, min_pixels = 1.2, soft_distance = 0.2,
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
		base_size = 0.45, emissive = 0.0, lit_sun = 0.9, lit_sky = 1.4, energy = 1.4, min_pixels = 1.0,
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
		streak_tiles = Vector2(3.0, 3.5), fall_speed = 1.2, opacity = 0.2, albedo = Color(0.6, 0.64, 0.7),
		soft_distance = 6.0,
	})
	var veils := _particles(fx, "Veils", 16, 8.0, vp, veil_mat, box, true)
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
	var scud := _particles(fx, "Scud", 44, 10.0, cp, _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = Color(0.42, 0.45, 0.5), albedo_base = Color(0.42, 0.45, 0.5),
		opacity = 0.75, erode = 0.5, forward_scatter = 0.1, ambient = 1.0, sun_strength = 0.8, soft_distance = 8.0,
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
		puff_tex = _tex(_ash_sheet()), albedo = Color(0.56, 0.54, 0.52), albedo_base = Color(0.1, 0.095, 0.09),
		base_height = 50.0, origin = pos, axis = (up + drift * 0.25).normalized(), column = 0.75,
		glow_color = LAVA, glow_energy = 1.2, glow_height = 12.0, erode = 0.45, bump = 5.0, sun_wrap = 0.1,
		sun_strength = 1.9, forward_scatter = 0.3, density_gamma = 0.85, ambient = 0.7, soft_distance = 4.0,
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
		puff_tex = _tex(_ash_sheet()), albedo = Color(0.24, 0.22, 0.21), albedo_base = Color(0.1, 0.095, 0.09),
		base_height = 12.0, origin = pos, axis = up, glow_color = LAVA, glow_energy = 1.2, glow_height = 5.0,
		erode = 0.6, bump = 5.0, sun_wrap = 0.2, forward_scatter = 0.1, ambient = 0.9, density_gamma = 0.85,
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
		if not fx._ended:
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
	mp.scale_min = 0.15
	mp.scale_max = 0.35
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
		ring.emission_energy = 3.0 * (1.0 - k * 0.6)
		var k2 := clampf((t - 0.15) / 1.8, 0.0, 1.0)
		var e2 := 1.0 - pow(1.0 - k2, 2.5)
		ripple.size = Vector3(radius * lerpf(0.3, 2.7, e2), ripple.size.y, radius * lerpf(0.3, 2.7, e2))
		ripple.modulate.a = (1.0 - k2) * smoothstep(0.15, 0.25, t) * 0.6
		ripple.emission_energy = 2.0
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
	var dusty := Color(0.66, 0.6, 0.53)

	var dp := _pm(Vector3.UP, 50.0, 0.8, 2.5)
	_ring(dp, radius * 1.02, radius * 0.75, 2.0)
	dp.radial_velocity_min = 0.5
	dp.radial_velocity_max = 2.5
	dp.damping_min = 0.2
	dp.damping_max = 0.4
	dp.gravity = -up * 0.05 + drift * 0.3
	dp.angular_velocity_min = -8.0
	dp.angular_velocity_max = 8.0
	dp.scale_min = 13.0
	dp.scale_max = 22.0
	dp.scale_curve = _curve([[0.0, 0.45], [1.0, 1.0]])
	dp.color_ramp = _ramp([[0.0, Color(1, 1, 1, 0)], [0.15, Color(1, 1, 1, 1)], [0.6, Color(1, 1, 1, 0.7)], [1.0, Color(1, 1, 1, 0)]])
	var dust_mat := _mat(PUFF, {
		puff_tex = _tex("smoke.png"), albedo = dusty, albedo_base = dusty * 0.75, base_height = 8.0, origin = pos,
		axis = up, erode = 0.6, density_gamma = 0.9, forward_scatter = 0.25, sun_wrap = 0.5, opacity = 0.9,
		soft_distance = 1.5, bump = 3.0,
	})
	var fine_mat := dust_mat.duplicate() as ShaderMaterial
	fine_mat.set_shader_parameter("puff_tex", _tex("dust.png"))
	fine_mat.set_shader_parameter("density_gamma", 0.55)
	fine_mat.set_shader_parameter("opacity", 1.0)
	var rim := _particles(fx, "RimDust", int(clampf(radius * 3.0, 30.0, 120.0)), 7.0, dp, dust_mat, box, true)
	_lift(rim, 2.5)
	fx.add_emitter(rim)

	var ip := dp.duplicate() as ParticleProcessMaterial
	_disc(ip, radius * 0.7, 1.0)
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
		if not fx._ended:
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
	_lift(mist, 1.2)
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


## An emissive decal projected down onto the ground (rings, glows), `size` metres across.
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
