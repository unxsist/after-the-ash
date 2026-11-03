extends Node3D
## M7 ground: compiles the terrain, water and ocean shaders on a small patch (no planet, no world cache),
## so shader errors show up in seconds instead of in a 20-minute planet render. Read the log for
## "SHADER ERROR".
##
##   godot --rendering-driver vulkan res://scenes/dev/ground_shader_check.tscn -- --shot=build/ground/check.png --shot-size=320x180 --shot-frames=4
##   (--quality=0..3 picks the terrain/water quality tier)


func _ready() -> void:
	var q := int(Shot.arg("quality", "2"))
	# Watchdog: a harness must quit by itself (a hung one holds the heavy lock).
	get_tree().create_timer(240.0).timeout.connect(func() -> void: get_tree().quit(1))
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0, 430, 30)
	cam.look_at(Vector3(0, 400, 0))
	var sun := DirectionalLight3D.new()
	add_child(sun)
	sun.rotation_degrees = Vector3(-50, 30, 0)
	var grid := Terrain._grid_mesh(16)
	var tm := ShaderMaterial.new()
	tm.shader = load("res://shaders/terrain.gdshader")
	if ResourceLoader.exists("res://assets/textures/terrain/arrays/albedo_array.png"):
		tm.set_shader_parameter("albedo_array", load("res://assets/textures/terrain/arrays/albedo_array.png"))
		tm.set_shader_parameter("normal_array", load("res://assets/textures/terrain/arrays/normal_array.png"))
		tm.set_shader_parameter("use_textures", true)
	tm.set_shader_parameter("live", true)
	tm.set_shader_parameter("quality", q)
	tm.set_shader_parameter("has_cover", true)
	var wm := ShaderMaterial.new()
	wm.shader = load("res://shaders/water.gdshader")
	wm.set_shader_parameter("quality", q)
	wm.set_shader_parameter("has_flow", true)
	for m in [tm, wm]:
		var mi := MeshInstance3D.new()
		mi.mesh = grid
		mi.material_override = m
		mi.set_instance_shader_parameter("face_index", 2.0)
		mi.set_instance_shader_parameter("face_rect", Vector4(0.45, 0.45, 0.1, 1.0))
		mi.set_instance_shader_parameter("lod_info", Vector4(16, 0, 0, 0))
		mi.custom_aabb = AABB(Vector3(-100, 300, -100), Vector3(200, 200, 200))
		add_child(mi)
	var om := ShaderMaterial.new()
	om.shader = load("res://shaders/ocean.gdshader")
	om.set_shader_parameter("quality", q)
	var sphere := SphereMesh.new()
	sphere.radius = 400.0
	sphere.height = 800.0
	var oi := MeshInstance3D.new()
	oi.mesh = sphere
	oi.material_override = om
	add_child(oi)
	LoadingScreen.finish()
	print("[ground_shader_check] quality %d: materials made" % q)
