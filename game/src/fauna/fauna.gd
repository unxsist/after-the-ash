class_name Fauna
extends Node3D
## Life in the air: flocks of birds wheeling over living land and coasts by day, and fireflies drifting
## over living ground at night. Spawned around where the camera looks, so they cost almost nothing.

const FLOCKS := 4
const BIRDS_PER_FLOCK := 14

var data: PlanetData
var camera: PlanetCamera
var sky: TimeOfDay

var _mm: MultiMesh
var _flocks: Array[Dictionary] = []
var _fireflies: GPUParticles3D
var fireflies_enabled := false


func _ready() -> void:
	var src := load("res://assets/models/fauna/bird.glb") as PackedScene
	var mesh: Mesh = null
	if src:
		var inst := src.instantiate()
		mesh = _find_mesh(inst)
		inst.free()
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mm.mesh = mesh
	_mm.instance_count = FLOCKS * BIRDS_PER_FLOCK
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _mm
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/fauna/bird.gdshader")
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.custom_aabb = AABB(Vector3(-2000, -2000, -2000), Vector3(4000, 4000, 4000))
	add_child(mmi)
	for i in FLOCKS:
		_flocks.append({center = Vector3.UP, active = 0.0, birds = []})
	_build_fireflies()


static func _find_mesh(n: Node) -> Mesh:
	if n is MeshInstance3D:
		return (n as MeshInstance3D).mesh
	for c in n.get_children():
		var m := _find_mesh(c)
		if m:
			return m
	return null


func _process(delta: float) -> void:
	if data == null or camera == null or not data.is_ready():
		return
	var focus := camera.focus
	var day := smoothstep(-0.05, 0.2, focus.dot(sky.sun_dir))
	var near := 1.0 - smoothstep(180.0, 320.0, camera.altitude)
	var i := 0
	for fi in FLOCKS:
		var fl: Dictionary = _flocks[fi]
		var target_on := day * near
		fl.active = move_toward(fl.active, target_on, delta * 0.3)
		if fl.birds.is_empty() or (fl.center as Vector3).angle_to(focus) * data.radius > 260.0:
			_respawn(fl, fi)
		_step_flock(fl, delta)
		for b in fl.birds:
			var vis: bool = fl.active > 0.02
			var xf: Transform3D = b.xform
			if not vis:
				xf = Transform3D(Basis.from_scale(Vector3.ONE * 0.001), Vector3.ZERO)
			_mm.set_instance_transform(i, xf)
			_mm.set_instance_custom_data(i, Color(b.phase, b.flap_speed, b.glide, 0.0))
			i += 1
	# Fireflies are off for now: on this renderer they read as big green discs, not tiny lights.
	if fireflies_enabled:
		_update_fireflies(focus, day, near)


## A new flock somewhere near the view, over living land or a coast.
func _respawn(fl: Dictionary, seed: int) -> void:
	var focus := camera.focus
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, Time.get_ticks_msec() / 1000])
	var best := focus
	var best_score := -INF
	var t := focus.cross(Vector3.UP if absf(focus.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := focus.cross(t)
	for k in 24:
		var a := rng.randf() * TAU
		var r := rng.randf_range(20.0, 160.0) / data.radius
		var d := (focus + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		var life := data.surface_at(d).g
		var coast := 1.0 - smoothstep(0.0, 6.0, absf(h))
		var score := life * 2.0 + coast + rng.randf() * 0.5
		if score > best_score:
			best_score = score
			best = d
	fl.center = best
	fl.radius = rng.randf_range(18.0, 40.0)
	fl.alt = rng.randf_range(16.0, 38.0)
	fl.speed = rng.randf_range(0.18, 0.32)
	fl.angle = rng.randf() * TAU
	fl.birds = []
	for n in BIRDS_PER_FLOCK:
		fl.birds.append({
			offset = Vector3(rng.randfn(0.0, 3.5), rng.randfn(0.0, 1.5), rng.randfn(0.0, 3.5)),
			phase = rng.randf(), flap_speed = rng.randf_range(1.6, 2.4), glide = 0.0,
			lag = rng.randf_range(-0.25, 0.25), xform = Transform3D(),
		})


## Birds circle the flock's centre in a loose, breathing formation, gliding on the turns.
func _step_flock(fl: Dictionary, delta: float) -> void:
	fl.angle = fmod(fl.angle + delta * fl.speed, TAU)
	var c: Vector3 = fl.center
	var up := c
	var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := up.cross(t)
	var ground := maxf(data.height_at(c), 0.0)
	var now := Time.get_ticks_msec() * 0.001
	for bird in fl.birds:
		var a: float = fl.angle + bird.lag
		var r: float = fl.radius * (1.0 + 0.2 * sin(now * 0.3 + bird.phase * 6.0))
		var off: Vector3 = bird.offset
		var local := (t * cos(a) + b * sin(a)) * r + t * off.x + b * off.z
		var alt: float = fl.alt
		var ph: float = bird.phase
		var pos: Vector3 = c * (data.radius + ground + alt + off.y + sin(now * 0.7 + ph * 9.0) * 1.5) + local
		var fwd := (-t * sin(a) + b * cos(a)).normalized()
		var bird_up: Vector3 = pos.normalized()
		# Bank into the turn.
		var bank := Basis(fwd, deg_to_rad(-22.0))
		var basis := Basis.looking_at(fwd, bird_up)
		basis = bank * basis
		bird.xform = Transform3D(basis.scaled(Vector3.ONE * 1.6), pos)
		bird.glide = clampf(0.5 + 0.5 * sin(now * 0.5 + bird.phase * 4.0), 0.0, 1.0) * 0.8


func _build_fireflies() -> void:
	_fireflies = GPUParticles3D.new()
	_fireflies.amount = 70
	_fireflies.lifetime = 7.0
	_fireflies.preprocess = 7.0
	_fireflies.local_coords = false
	_fireflies.visibility_aabb = AABB(Vector3(-60, -20, -60), Vector3(120, 40, 120))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(28, 1.2, 28)
	pm.gravity = Vector3.ZERO
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.25
	pm.spread = 180.0
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.5
	pm.turbulence_noise_scale = 3.0
	pm.scale_min = 0.035
	pm.scale_max = 0.06
	var blink := Gradient.new()
	blink.offsets = PackedFloat32Array([0.0, 0.15, 0.3, 0.45, 0.6, 0.75, 1.0])
	blink.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0.2), Color(1, 1, 1, 0.9),
		Color(1, 1, 1, 0.1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = blink
	pm.color_ramp = ramp
	_fireflies.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.85, 1.0, 0.45)
	mat.albedo_texture = load("res://assets/ui/fx/soft_glow.png")
	mat.emission_enabled = true
	mat.emission = Color(0.7, 1.0, 0.35)
	mat.emission_energy_multiplier = 0.9
	mat.proximity_fade_enabled = true
	mat.proximity_fade_distance = 0.6
	mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mat.distance_fade_min_distance = 2.0
	mat.distance_fade_max_distance = 6.0
	mat.disable_receive_shadows = true
	quad.material = mat
	_fireflies.draw_pass_1 = quad
	_fireflies.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fireflies.emitting = false
	add_child(_fireflies)


func _update_fireflies(focus: Vector3, day: float, near: float) -> void:
	var life := data.surface_at(focus).g
	var on := (1.0 - day) * near * smoothstep(0.55, 0.85, life) * (1.0 - smoothstep(14.0, 28.0, camera.altitude))
	_fireflies.amount_ratio = clampf(on, 0.0, 1.0)
	_fireflies.emitting = on > 0.02
	if _fireflies.emitting:
		var up := focus
		var ground := maxf(data.height_at(focus), 0.0)
		var fwd := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
		_fireflies.global_transform = Transform3D(Basis.looking_at(fwd, up), focus * (data.radius + ground + 1.5))
