extends Node3D
## Dev (M7 nature): compiles the vegetation shaders by drawing a few tiny frames (no planet), so shader
## errors show in the log without a planet render:
##   godot --rendering-driver vulkan res://scenes/dev/nature_shader_check.tscn -- --shot=/tmp/x.png --shot-size=64x64 --shot-frames=3

func _ready() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0, 402, 6)
	add_child(cam)
	var i := 0
	for path in ["res://assets/models/bloom/bloom_oak.tscn", "res://assets/models/bloom/bloom_oak_far.tscn",
			"res://assets/models/bloom/bloom_cypress.tscn", "res://assets/models/rocks/rock_scree.tscn"]:
		var n: Node3D = (load(path) as PackedScene).instantiate()
		n.position = Vector3(i * 3.0 - 4.0, 398, -10)
		add_child(n)
		i += 1
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/grass_field.gdshader")
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var glb: Node = (load("res://assets/models/bloom/bloom_grass_blades.glb") as PackedScene).instantiate()
	mm.mesh = (glb.get_child(0) as MeshInstance3D).mesh
	glb.free()
	mm.instance_count = 16
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.custom_aabb = AABB(Vector3(-500, -500, -500), Vector3(1000, 1000, 1000))
	mmi.set_instance_shader_parameter("lattice", Vector4(-8, -8, 0.001, 0))
	mmi.set_instance_shader_parameter("rings", Vector4(-1, 0, 10, 20))
	mmi.set_instance_shader_parameter("clump", Vector4(1, 1, 0, 0))
	add_child(mmi)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	add_child(sun)
	print("nature_shader_check: ready")
