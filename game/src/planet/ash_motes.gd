class_name AshMotes
extends GPUParticles3D
## Pale ash flakes drifting around the camera when it is low over the dead land. They settle slowly
## toward the ground and ride the wind; they thin out over living ground and vanish higher up.

var camera: PlanetCamera
var data: PlanetData
var sky: TimeOfDay


func _ready() -> void:
	amount = 900
	lifetime = 14.0
	preprocess = 14.0
	local_coords = false
	fixed_fps = 30
	visibility_aabb = AABB(Vector3(-80, -80, -80), Vector3(160, 160, 160))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(45, 22, 45)
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 40.0
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.35
	pm.gravity = Vector3.ZERO
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 6.0
	pm.turbulence_noise_speed = Vector3(0.05, 0.02, 0.05)
	pm.scale_min = 0.05
	pm.scale_max = 0.16
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0))
	fade.set_color(1, Color(1, 1, 1, 0))
	fade.add_point(0.15, Color(1, 1, 1, 1))
	fade.add_point(0.85, Color(1, 1, 1, 1))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/ash_mote.gdshader")
	quad.material = mat
	draw_pass_1 = quad
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _process(_delta: float) -> void:
	if camera == null or data == null or not data.is_ready():
		return
	var up := camera.global_position.normalized()
	# Hover the emitter ahead of the camera, oriented to the local ground.
	var fwd := -camera.global_basis.z
	fwd = (fwd - up * fwd.dot(up)).normalized()
	var center := camera.global_position + fwd * 18.0 - up * 4.0
	global_transform = Transform3D(Basis.looking_at(fwd, up), center)
	var pm := process_material as ParticleProcessMaterial
	var wind: Vector3 = sky.wind * 2.0 if sky else Vector3.ZERO
	pm.gravity = -up * 0.06 + (wind - up * wind.dot(up)) * 0.12
	# Only near the ground, and mostly over ash.
	var ash := data.surface_at(camera.focus).r
	var low := 1.0 - smoothstep(60.0, 160.0, camera.altitude)
	amount_ratio = clampf(low * (0.25 + 0.75 * ash), 0.0, 1.0)
	emitting = amount_ratio > 0.01
