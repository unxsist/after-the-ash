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
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var sun_dir := Vector3.UP
var moon_dir := Vector3.DOWN

## World-space wind (direction and strength) shared with foliage, clouds and particles.
var wind := Vector3(0.6, 0.0, 0.25)
var _cloud_drift := Vector3.ZERO
## Cloud systems circle the planet slowly (radians).
var _weather_rotation := 0.0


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
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.light_energy = 0.14
	moon.light_specular = 0.3
	add_child(moon)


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
	var warm := (1.0 - smoothstep(0.02, 0.45, e)) * low
	sun.light_color = Color(1.0, 0.97, 0.92).lerp(Color(1.0, 0.62, 0.36), warm)
	sun.light_energy = 1.3 * lerpf(1.0, smoothstep(-0.08, 0.12, e) * 0.75 + 0.25, low)
	sun.shadow_enabled = focus_altitude < 700.0
	sun.directional_shadow_max_distance = clampf(focus_altitude * 4.0, 150.0, 900.0)
	moon.light_energy = 0.14 * (1.0 - smoothstep(-0.05, 0.2, e))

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


static func _point_light(light: DirectionalLight3D, toward: Vector3) -> void:
	var up := Vector3.UP if absf(toward.y) < 0.95 else Vector3.RIGHT
	light.global_transform = Transform3D(Basis.looking_at(-toward, up), Vector3.ZERO)
