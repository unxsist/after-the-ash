extends Node3D
## Entry point: builds the world (planet, sky, sun and moon, camera). Placeholder until the planet lands.


func _ready() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 1200)
	add_child(cam)
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 400
	s.height = 800
	m.mesh = s
	add_child(m)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, 40, 0)
	add_child(sun)
