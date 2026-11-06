class_name TimeOfDay
extends Node3D
## Moves the sun and moon around the planet and keeps everything that depends on them in sync:
## the directional lights, the shader globals, the atmosphere pass, and the drifting clouds.
## The planet itself never rotates.

## Real seconds per full day at speed 1.
@export var day_length := 480.0
## Time as a fraction of a day; the sun's angle around the planet's axis.
var time := 0.0
var speed := 1.0
var paused := false
## Sun declination; follows the seasons (higher sun in summer).
var declination := deg_to_rad(14.0)
## Real seconds per year at speed 1 (a season lasts a quarter of it), and the year's phase:
## 0 = early spring, 0.25 summer, 0.5 autumn, 0.75 winter.
@export var year_length := 2400.0
var season := 0.3
## Where the camera looks; light color warms when the sun is low there.
var focus := Vector3.UP
var focus_altitude := 100.0

var atmosphere: AtmosphereEffect
## Main's Environment (M7 light: the valley mist's volumetric fog) and PlanetData.height_texture.
var environment: Environment
var height_map: Texture
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var sun_dir := Vector3.UP
var moon_dir := Vector3.DOWN

## World-space wind (direction and strength) shared with foliage, clouds and particles.
var wind := Vector3(0.6, 0.0, 0.25)
var _cloud_drift := Vector3.ZERO
## Cloud systems circle the planet slowly (radians).
var _weather_rotation := 0.0
## M7 light: the valley mist (shaders/valley_fog.gdshader) over the whole world.
var mist: FogVolume
var _mist_mat: ShaderMaterial


func _ready() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 400.0
	sun.directional_shadow_blend_splits = true
	sun.shadow_blur = 1.5
	sun.light_angular_distance = 0.6
	sun.light_energy = 1.3
	add_child(sun)
	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	# M7 light: a cool silver-blue moon that casts soft shadows of its own at night (High and Ultra).
	# The eyes adapt at night (Main raises the exposure about 2.7x), so the moon itself stays dim: the night
	# should read blue and quiet, not as a grey day.
	moon.light_color = Color(0.55, 0.67, 1.0)
	moon.light_energy = 0.16
	moon.light_specular = 0.35
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	moon.directional_shadow_blend_splits = true
	moon.shadow_blur = 2.5
	moon.light_angular_distance = 1.2
	moon.shadow_enabled = false
	add_child(moon)
	_build_mist()


## M7 light: a world-wide FogVolume whose shader pools mist in the low land at dawn (Godot's volumetric fog,
## lit through the sun's and moon's shadow maps). It costs nothing while the fog is off: by day, from high up,
## and on Low.
func _build_mist() -> void:
	mist = FogVolume.new()
	mist.name = "ValleyMist"
	mist.shape = RenderingServer.FOG_VOLUME_SHAPE_WORLD
	_mist_mat = ShaderMaterial.new()
	_mist_mat.shader = preload("res://shaders/valley_fog.gdshader")
	mist.material = _mist_mat
	add_child(mist)


## Sets the time so the sun stands at a given local hour (0..24) above a direction on the planet.
func set_local_hour(dir: Vector3, hour: float) -> void:
	var lon := atan2(dir.z, dir.x)
	time = fposmod((lon + (hour - 12.0) / 24.0 * TAU) / TAU, 1.0)
	_apply(0.0)


## Sets the time so the sun stands `degrees` above the horizon at `dir` (afternoon side; negative =
## below the horizon). Falls back to the closest reachable elevation.
func set_sun_elevation(dir: Vector3, degrees: float) -> void:
	var target := sin(deg_to_rad(degrees))
	var best := 0.0
	var best_err := INF
	for i in 720:
		var hour := 12.0 + i / 60.0  # noon to midnight: the evening side
		set_local_hour(dir, hour)
		var err := absf(dir.dot(sun_dir) - target)
		if err < best_err:
			best_err = err
			best = hour
	set_local_hour(dir, best)


## Local hour (0..24) at a direction.
func local_hour(dir: Vector3) -> float:
	var lon := atan2(dir.z, dir.x)
	return fposmod((time * TAU - lon) / TAU * 24.0 + 12.0, 24.0)


func _process(delta: float) -> void:
	if not paused:
		time = fposmod(time + delta * speed / day_length, 1.0)
		season = fposmod(season + delta * speed / year_length, 1.0)
	_apply(delta)


func _apply(delta: float) -> void:
	declination = deg_to_rad(4.0 + 16.0 * sin((season - 0.0625) * TAU))
	RenderingServer.global_shader_parameter_set("season", season)
	var a := time * TAU
	sun_dir = Vector3(cos(declination) * cos(a), sin(declination), cos(declination) * sin(a)).normalized()
	# The moon trails the sun by ~150 degrees on a slightly different plane.
	var m := a + deg_to_rad(150.0)
	moon_dir = Vector3(cos(m), -0.25, sin(m)).normalized()

	_point_light(sun, sun_dir)
	_point_light(moon, moon_dir)
	# Near the ground the light takes on the local sun's color: warm and dim at dawn and dusk.
	var e := focus.dot(sun_dir)
	var low := clampf(1.0 - focus_altitude / 900.0, 0.0, 1.0)
	var warm := (1.0 - smoothstep(0.02, 0.36, e)) * low
	# M8 world: a deeper gold low down (it used to stop at a pale peach, and the golden hour looked washed out).
	sun.light_color = Color(1.0, 0.965, 0.9).lerp(Color(1.0, 0.62, 0.35), warm)
	sun.light_energy = 1.3 * lerpf(1.0, smoothstep(-0.08, 0.12, e) * 0.75 + 0.25, low)
	# M8 world: a low sun is the drama of the day, long shadows and lit crests. Its light meets the ground at a shallow
	# angle, so against the sky light it would go flat (the land lost all its shape at the golden hours).
	sun.light_energy *= lerpf(1.0, 1.0 + 1.25 * smoothstep(0.58, 0.16, e) * smoothstep(-0.04, 0.08, e), low)
	var night := 1.0 - smoothstep(-0.05, 0.2, e)
	moon.light_energy = 0.22 * night
	# M8 world: under a storm the light goes flat and low, even with the clouds parted around the player's view.
	var storm := _storm_here() * low
	if atmosphere:
		atmosphere.overcast = storm
	sun.light_energy *= 1.0 - 0.62 * storm
	moon.light_energy *= 1.0 - 0.7 * storm
	_apply_grade(e, low, storm)
	_apply_light_quality(e)

	_cloud_drift += wind * delta * speed * 0.0025
	_weather_rotation += delta * speed * 0.0035
	RenderingServer.global_shader_parameter_set("cloud_rotation", _weather_rotation)
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("sun_color", sun.light_color)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	RenderingServer.global_shader_parameter_set("cloud_offset", _cloud_drift)
	RenderingServer.global_shader_parameter_set("wind", wind * 2.0)
	if atmosphere:
		RenderingServer.global_shader_parameter_set("cloud_params", Vector4(atmosphere.cloud_bottom,
			atmosphere.cloud_top, atmosphere.cloud_shape_scale, atmosphere.cloud_coverage))
		atmosphere.sun_direction = sun_dir
		atmosphere.moon_direction = moon_dir
		atmosphere.cloud_wind = _cloud_drift
		atmosphere.weather_rotation = _weather_rotation


## M8 world: the final look, one palette through the day. `e` = sine of the sun's height at the focus, `low` = how
## close to the ground the camera is. Key frames (shadow tint, light tint, saturation, contrast):
##   day     shadows a touch cool, lights a touch warm: clean and rich
##   golden  blue-violet shadows against amber lights: the complementary contrast of a low sun
##   dusk    rose-violet: the land sinks into the blue hour while the sky still burns
##   night   moonlit blue shadows; the lights stay neutral, so firelight keeps its own warmth
func _apply_grade(e: float, low: float, storm := 0.0) -> void:
	if atmosphere == null:
		return
	var golden := (1.0 - smoothstep(0.1, 0.55, e)) * smoothstep(-0.05, 0.1, e)
	var dusk := (1.0 - smoothstep(-0.05, 0.1, e)) * smoothstep(-0.32, -0.12, e)
	var dark := 1.0 - smoothstep(-0.32, -0.12, e)
	var day := clampf(1.0 - golden - dusk - dark, 0.0, 1.0)
	var shadow := Color(0.96, 0.985, 1.04) * day + Color(0.88, 0.92, 1.1) * golden + Color(0.95, 0.88, 1.08) * dusk + Color(0.93, 0.97, 1.07) * dark
	var light := Color(1.015, 1.0, 0.975) * day + Color(1.06, 0.99, 0.88) * golden + Color(1.04, 0.95, 0.92) * dusk + Color(1.03, 1.0, 0.97) * dark
	# A storm cools and mutes everything (and the wet ground gets to shine against it).
	shadow = shadow.lerp(Color(0.92, 0.97, 1.06), storm)
	light = light.lerp(Color(0.97, 0.99, 1.02), storm)
	# From orbit the planet is one small jewel in space: the grade fades to neutral.
	atmosphere.grade_shadow = Color(1, 1, 1).lerp(shadow, low)
	atmosphere.grade_light = Color(1, 1, 1).lerp(light, low)
	if environment:
		# (Night keeps its saturation: desaturating it greyed the firelight, the one thing that must glow.)
		var sat := 1.04 * day + 1.1 * golden + 1.04 * dusk + 1.08 * dark
		environment.adjustment_saturation = lerpf(1.08, lerpf(sat, 0.92, storm), low)
		environment.adjustment_contrast = lerpf(1.1, 1.1 * day + 1.16 * golden + 1.12 * dusk + 1.1 * dark, low)


## How strongly a storm hangs over the focus (0..1): spells' and natural showers'.
func _storm_here() -> float:
	if atmosphere == null:
		return 0.0
	var s := 0.0
	for st: Dictionary in atmosphere.storms + atmosphere.natural_storms + ([atmosphere.ash_storm] if not atmosphere.ash_storm.is_empty() else []):
		var d: Vector3 = st.dir
		var r: float = maxf(float(st.get("radius", 0.2)), 0.01)
		s = maxf(s, float(st.get("intensity", 0.0)) * (1.0 - smoothstep(r * 0.7, r * 1.5, focus.angle_to(d))))
	return clampf(s, 0.0, 1.0)


## M7 light: shadows, the mist and the atmosphere's cost follow the quality preset (GameSettings.preset()).
func _apply_light_quality(e: float) -> void:
	var p := GameSettings.preset()
	# Shadows: the sun's by day, the moon's at night (High and Ultra), never both (they would share the
	# atlas), and none from far up or in deep twilight. The sun below the horizon would only waste a pass.
	var near := focus_altitude < 700.0
	var moon_up := focus.dot(moon_dir) > 0.05
	sun.shadow_enabled = near and e > -0.2
	moon.shadow_enabled = near and e < -0.24 and moon_up and p.sun_size > 0.0
	var mode := DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if p.shadow_splits <= 2 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	if sun.directional_shadow_mode != mode:
		sun.directional_shadow_mode = mode
	# M8 world: SSIL bounces light over a few metres: from the far cameras it's below what the eye can see, and costs
	# about 0.25 ms. It fades out as the camera climbs (no pop), then stops. (Main's GameSettings sets it at startup.)
	if environment:
		var bounce := 1.0 - smoothstep(55.0, 90.0, focus_altitude)
		environment.ssil_intensity = 1.1 * bounce
		environment.ssil_enabled = p.ssil >= 0 and bounce > 0.0
	var dist: float = clampf(focus_altitude * 4.0, 150.0, 900.0) * float(p.shadow_distance)
	sun.directional_shadow_max_distance = dist
	moon.directional_shadow_max_distance = dist * 0.6
	# Cascades where the player looks: from the village camera the nearest ground is about an altitude
	# away and the focus about 1.5 altitudes, so the first cascades cover that instead of the empty air
	# under the camera. Near the ground, the usual spread.
	var k := smoothstep(15.0, 40.0, focus_altitude)
	var a := maxf(focus_altitude, 12.0)
	var s1 := clampf(a * 1.3 / dist, 0.08, 0.4)
	var s2 := clampf(a * 2.0 / dist, s1 + 0.05, 0.6)
	var s3 := clampf(a * 2.9 / dist, s2 + 0.05, 0.85)
	sun.directional_shadow_split_1 = lerpf(0.1, s1, k)
	sun.directional_shadow_split_2 = lerpf(0.2, s2, k)
	sun.directional_shadow_split_3 = lerpf(0.5, s3, k)
	moon.directional_shadow_split_1 = lerpf(0.2, s2, k)
	sun.light_angular_distance = float(p.sun_size)
	# Light shafts in the mist: only while the light is above the local horizon (Godot's fog doesn't know
	# the planet's shadow, and the far side's terrain never reaches the shadow map).
	sun.light_volumetric_fog_energy = 1.25 * smoothstep(-0.04, 0.06, e)
	moon.light_volumetric_fog_energy = 0.6 * (1.0 - smoothstep(-0.1, 0.0, e))
	_update_mist(e, p)
	if atmosphere:
		var cs := GameSettings.cloud_settings()
		atmosphere.cloud_light_steps = cs.light_steps
		atmosphere.cloud_div = cs.div
		atmosphere.cloud_octaves = cs.octaves
		atmosphere.atmosphere_steps = p.atmo_steps
		atmosphere.shaft_samples = p.shafts
		atmosphere.contact_steps = p.contact
		atmosphere.ao_strength = 0.9 if p.ssao >= 0 else 0.0
		var c := sun.light_color * sun.light_energy if sun.shadow_enabled else Color.BLACK
		atmosphere.sun_light = Vector3(c.r, c.g, c.b)


## The mist: Godot's volumetric fog runs only when the preset has it, the camera is low enough to see it
## and it is near dawn or night at the focus (otherwise it would cost a few milliseconds for nothing).
var _mist_on := false
## The loading screen's warm-up turns the mist on for a few frames whatever the hour, so its pipelines are
## compiled before play (PerfWarmup; the first dawn would otherwise hitch, on Metal above all).
var warm_mist := false


func _update_mist(e: float, p: Dictionary) -> void:
	if environment == null or mist == null:
		return
	if height_map and _mist_mat.get_shader_parameter("height_map") != height_map:
		_mist_mat.set_shader_parameter("height_map", height_map)
	var want: bool = p.fog and (warm_mist or focus_altitude < (300.0 if _mist_on else 280.0) and e < (0.5 if _mist_on else 0.46))
	if want != _mist_on:
		_mist_on = want
		environment.volumetric_fog_enabled = want
		mist.visible = want
		if want:
			environment.volumetric_fog_density = 0.0
			environment.volumetric_fog_albedo = Color(1, 1, 1)
			environment.volumetric_fog_emission = Color(0, 0, 0)
			environment.volumetric_fog_anisotropy = 0.55
			environment.volumetric_fog_sky_affect = 0.0
			environment.volumetric_fog_ambient_inject = 0.0
			environment.volumetric_fog_temporal_reprojection_enabled = true
			environment.volumetric_fog_temporal_reprojection_amount = 0.9
	if not _mist_on:
		return
	environment.volumetric_fog_length = clampf(focus_altitude * 4.5, 140.0, 480.0)
	environment.volumetric_fog_detail_spread = lerpf(2.0, 1.15, smoothstep(15.0, 60.0, focus_altitude))
	_mist_mat.set_shader_parameter("strength", 1.0 - smoothstep(170.0, 280.0, focus_altitude))


static func _point_light(light: DirectionalLight3D, toward: Vector3) -> void:
	var up := Vector3.UP if absf(toward.y) < 0.95 else Vector3.RIGHT
	light.global_transform = Transform3D(Basis.looking_at(-toward, up), Vector3.ZERO)
