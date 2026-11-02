extends Node3D
## Dev (M7 light): the sky, the atmosphere pass, the valley mist and the presets over a plain 400 m sphere
## with a few boxes, without the planet (seconds instead of minutes on lavapipe, a few hundred MB).
##   godot --rendering-driver vulkan res://scenes/dev/sky_test.tscn -- --shot=build/shots/sky.png
##     --shot-size=640x360 --shot-frames=8 [--quality=0..3] [--hour=H] [--alt=M] [--pitch=DEG]

var atmosphere := AtmosphereEffect.new()
var environment: Environment
var sky: TimeOfDay


func _ready() -> void:
	Shot.hold()
	GameSettings.load_settings()
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky_res := Sky.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://shaders/space_sky.gdshader")
	sky_mat.set_shader_parameter("galaxy_tex", load("res://assets/textures/sky/galaxy_band.png"))
	sky_mat.set_shader_parameter("nebula_a", load("res://assets/textures/sky/nebula_violet.png"))
	sky_mat.set_shader_parameter("nebula_b", load("res://assets/textures/sky/nebula_teal.png"))
	sky_mat.set_shader_parameter("nebula_c", load("res://assets/textures/sky/nebula_ember.png"))
	sky_res.sky_material = sky_mat
	sky_res.radiance_size = Sky.RADIANCE_SIZE_32
	environment.sky = sky_res
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.02, 0.025, 0.035)
	environment.ambient_light_energy = 0.15
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure = 0.78
	environment.ssao_enabled = true
	environment.ssao_radius = 2.2
	environment.ssao_intensity = 2.2
	var we := WorldEnvironment.new()
	we.environment = environment
	var comp := Compositor.new()
	comp.compositor_effects = [atmosphere]
	we.compositor = comp
	add_child(we)
	GameSettings.register_environment(environment)
	RenderingServer.global_shader_parameter_set("weather_map", atmosphere.weather_texture)
	RenderingServer.global_shader_parameter_set("cloud_shape", atmosphere.shape_texture)

	var ground := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 400.0
	sphere.height = 800.0
	sphere.radial_segments = 512
	sphere.rings = 256
	ground.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.36, 0.22)
	mat.roughness = 0.9
	ground.material_override = mat
	add_child(ground)
	var focus := Vector3(0.3, 0.5, 0.8).normalized()
	var basis := PlanetCamera._tangent_basis(focus, 0.4)
	var box_mat := StandardMaterial3D.new()
	box_mat.albedo_color = Color(0.7, 0.62, 0.5)
	for i in 14:
		var b := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(4.0, 3.0 + (i % 3) * 2.0, 5.0) if i % 2 == 0 else Vector3(0.6, 0.6, 0.6)
		b.mesh = bm
		b.material_override = box_mat
		add_child(b)
		var off := basis.x * (i % 5 - 2) * 9.0 - basis.z * (i / 5) * 9.0
		var up := (focus * 400.0 + off).normalized()
		b.global_transform = Transform3D(PlanetCamera._tangent_basis(up, i * 0.7), up * (400.0 + bm.size.y * 0.5 - 0.2))

	sky = TimeOfDay.new()
	sky.atmosphere = atmosphere
	sky.environment = environment
	sky.speed = 0.0
	add_child(sky)
	var alt := float(Shot.arg("alt", "30"))
	var pitch := deg_to_rad(float(Shot.arg("pitch", "-30")))
	var target := focus * 400.0
	var view_dir := (-basis.z * cos(pitch) + basis.y * sin(pitch)).normalized()
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.near = 0.1
	add_child(cam)
	cam.global_transform = Transform3D(Basis.looking_at(view_dir, basis.y), target - view_dir * alt / maxf(sin(-pitch), 0.1))
	cam.make_current()
	sky.focus = focus
	sky.focus_altitude = alt
	sky.set_local_hour(focus, float(Shot.arg("hour", "8.5")))
	GameSettings.apply()
	atmosphere.clouds_enabled = Shot.arg("clouds", "1") != "0"
	atmosphere.debug_view = int(Shot.arg("atmo-debug", "0"))
	if Shot.arg("atmo", "1") == "0":
		atmosphere.enabled = false
	if Shot.arg("fog", "1") == "0":
		sky.mist.queue_free()
		sky.mist = null
	await get_tree().process_frame
	await get_tree().process_frame
	LoadingScreen.finish()
	Shot.release()


func _process(_delta: float) -> void:
	atmosphere.cloud_steps = GameSettings.cloud_steps()
	atmosphere.focus_point = sky.focus * 400.0
