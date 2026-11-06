class_name OpeningFx
extends Node3D
## The opening's close-up effects (src/intro/opening.gd): a leaf of the sacred tree drifts down into Liora's open
## palm, drains to grey and crumbles into ash; then a bud (assets/models/intro/bud.glb, art/blender/intro_bud.py)
## rises from her palm and opens its two leaves in a green-gold glow; as she looks up, its light lifts off and fades.
## Positions and looks are functions of the opening's clock (apply_at); only the ash and the sparkles are particles.
## Textures are the game's painted ones: the leaf sheet (assets/fx/leaves.png), ash flakes (assets/ui/fx) and
## sparkles (assets/fx).

const LEAF_FROM := 69.6
const LEAF_LAND := 74.2
const ASH_FROM := 74.6
const ASH_TO := 76.2
const CRUMBLE_TO := 77.0
const BUD_FROM := 77.6
const BUD_OPEN := 80.2
## As she looks up (Opening.LOOK_UP) the bud's light lifts off her palm and is gone by LIFT_GONE.
const LIFT_GONE := 85.5
const LEAF_SIZE := 0.17
## Where the leaf starts, from her palm: behind her (toward the tree), to her side, above (m).
const LEAF_START := Vector3(-0.6, 3.1, 0.8)
const BUD_SCALE := 1.35
## A soft warm key on her face for the close-up (she wakes on a shaded path, facing away from the morning sun).
const KEY_ENERGY := 2.2
const KEY_FROM := Vector3(2.4, 1.1, -1.3)  # from her face: along `away` (toward the camera), up, along `side`
const BUD_MODEL := "res://assets/models/intro/bud.glb"
## The leaves fold shut by this much about their hinges (art/blender/intro_bud.py).
const FOLD := 65.0

var opening: Opening

var _leaf: MeshInstance3D
var _leaf_mat: ShaderMaterial
var _ash: GPUParticles3D
var _bud: Node3D
var _bud_mat: ShaderMaterial
var _bud_parts := {}
var _light: OmniLight3D
var _key: SpotLight3D
var _sparkles: GPUParticles3D
var _lift_from := Vector3.INF
var _burst_done := false


func _ready() -> void:
	name = "OpeningFx"
	_leaf = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(LEAF_SIZE, LEAF_SIZE)
	_leaf.mesh = plane
	_leaf.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_leaf_mat = ShaderMaterial.new()
	_leaf_mat.shader = preload("res://shaders/fx/opening_leaf.gdshader")
	_leaf_mat.set_shader_parameter("atlas", MenuStyle.tex("res://assets/fx/leaves.png"))
	var noise := NoiseTexture2D.new()
	noise.width = 128
	noise.height = 128
	noise.seamless = true
	var fn := FastNoiseLite.new()
	fn.frequency = 0.035
	fn.fractal_octaves = 3
	noise.noise = fn
	_leaf_mat.set_shader_parameter("noise", noise)
	_leaf.material_override = _leaf_mat
	_leaf.visible = false
	add_child(_leaf)
	_ash = _particles("res://assets/ui/fx/ash_flakes.png", 56, 2.4, Color(0.7, 0.68, 0.66), false, true)
	var am := _ash.process_material as ParticleProcessMaterial
	am.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	am.emission_sphere_radius = 0.03
	am.direction = Vector3(0, 1, 0)
	am.spread = 70.0
	am.initial_velocity_min = 0.06
	am.initial_velocity_max = 0.28
	am.gravity = Vector3(0, 0.04, 0)
	am.damping_min = 0.1
	am.damping_max = 0.3
	am.scale_min = 0.006
	am.scale_max = 0.016
	am.turbulence_enabled = true
	am.turbulence_noise_strength = 0.4
	am.turbulence_noise_scale = 1.5
	_ash.one_shot = true
	_ash.explosiveness = 0.7
	_sparkles = _particles("res://assets/fx/sparkle.png", 28, 1.6, Color(0.82, 1.0, 0.62), true, false)
	var sm := _sparkles.process_material as ParticleProcessMaterial
	sm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	sm.emission_sphere_radius = 0.05
	sm.direction = Vector3(0, 1, 0)
	sm.spread = 40.0
	sm.initial_velocity_min = 0.03
	sm.initial_velocity_max = 0.12
	sm.gravity = Vector3(0, 0.05, 0)
	sm.scale_min = 0.01
	sm.scale_max = 0.025
	_sparkles.emitting = false
	if ResourceLoader.exists(BUD_MODEL):
		_bud = (load(BUD_MODEL) as PackedScene).instantiate()
		_bud_mat = ShaderMaterial.new()
		_bud_mat.shader = preload("res://shaders/fx/opening_bud.gdshader")
		for mi: MeshInstance3D in _bud.find_children("*", "MeshInstance3D", true, false):
			mi.material_override = _bud_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for part in ["LeafL", "LeafR", "Tip", "Stem"]:
			var n := _bud.find_child(part, true, false) as Node3D
			if n:
				_bud_parts[part] = n
		_bud.visible = false
		add_child(_bud)
	_light = OmniLight3D.new()
	_light.light_color = Color(0.78, 1.0, 0.6)
	_light.omni_range = 0.8
	_light.light_energy = 0.0
	_light.shadow_enabled = false
	_light.visible = false
	add_child(_light)
	_key = SpotLight3D.new()
	_key.light_color = Color(1.0, 0.91, 0.78)
	_key.spot_range = 6.0
	_key.spot_angle = 26.0
	_key.spot_attenuation = 0.5
	_key.spot_angle_attenuation = 1.6
	_key.light_energy = 0.0
	_key.light_specular = 0.4
	_key.visible = false
	add_child(_key)


## Particles in world space: a billboarded painted sheet (2x2 cells for the ash), tinted, alpha or additive.
func _particles(tex_path: String, amount: int, life: float, tint: Color, add: bool, sheet: bool) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(int(amount * SpellFx.quality_scale()), 8)
	p.lifetime = life
	p.local_coords = false
	p.emitting = false
	p.visibility_aabb = AABB(Vector3(-3, -3, -3), Vector3(6, 6, 6))
	var pm := ParticleProcessMaterial.new()
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0))
	fade.add_point(0.15, Color(1, 1, 1, 1))
	fade.set_color(fade.get_point_count() - 1, Color(1, 1, 1, 0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	if sheet:
		pm.anim_offset_max = 1.0
	p.process_material = pm
	var quad := QuadMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if add else BaseMaterial3D.BLEND_MODE_MIX
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true  # (else every particle is the full 1 m quad, whatever its scale)
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = MenuStyle.tex(tex_path)
	mat.albedo_color = tint
	if sheet:
		mat.particles_anim_h_frames = 2
		mat.particles_anim_v_frames = 2
	quad.material = mat
	p.draw_pass_1 = quad
	add_child(p)
	return p


## The middle of Liora's open left palm (the channel pose holds it out before her), or a guess without her skeleton.
func palm() -> Vector3:
	var o := opening
	var h := o.heroine
	if h is Heroine:
		var skel := h.get("_skel") as Skeleton3D
		if skel:
			var hand := skel.find_bone("LeftHand")
			var fingers := skel.find_bone("LeftFingers1")
			if hand >= 0 and fingers >= 0:
				var a := skel.global_transform * skel.get_bone_global_pose(hand).origin
				var b := skel.global_transform * skel.get_bone_global_pose(fingers).origin
				return a.lerp(b, 0.55) + o.up * 0.022
	return o.feet + o.up * 1.18 + o.away * 0.32


func apply_at(at: float) -> void:
	_apply_leaf(at)
	_apply_bud(at)
	var k := smoothstep(64.0, 67.5, at) * (1.0 - smoothstep(Opening.WAKE_END, 85.0, at))
	_key.visible = k > 0.0
	if k > 0.0:
		var o := opening
		var face := o.feet + o.up * 1.42
		var from := face + o.away * KEY_FROM.x + o.up * KEY_FROM.y + o.side * KEY_FROM.z
		_key.global_transform = Transform3D(Basis.looking_at(face - from, o.up), from)
		_key.light_energy = KEY_ENERGY * k


func _apply_leaf(at: float) -> void:
	_leaf.visible = at >= LEAF_FROM and at < CRUMBLE_TO
	if not _leaf.visible:
		if at >= CRUMBLE_TO:
			_burst_done = true
		return
	var o := opening
	var p := palm()
	var u := clampf((at - LEAF_FROM) / (LEAF_LAND - LEAF_FROM), 0.0, 1.0)
	var start := p + o.away * LEAF_START.x + o.up * LEAF_START.y + o.side * LEAF_START.z
	# Carried on the air toward her first, then down, settling: the flutter dies away as it lands.
	var across := smoothstep(0.0, 0.8, u)
	var down := 1.0 - pow(1.0 - u, 1.6)
	var swing := (1.0 - u) * (1.0 - u)
	var phase := (at - LEAF_FROM) * TAU * 0.7
	var flat_pos := start.lerp(p, across)
	var pos := flat_pos + o.up * ((start - p).dot(o.up) * (1.0 - down) - (flat_pos - p).dot(o.up)) \
		+ o.side * sin(phase) * 0.26 * swing + o.away * cos(phase * 0.5) * 0.08 * swing
	# It rocks with the swing (its face tilting toward the way it slides), turns slowly, and lies flat at the end.
	var roll := cos(phase) * 1.0 * swing
	var pitch := sin(phase * 0.5) * 0.5 * swing
	# (M8 integration: tipped toward the camera, as in a cupped palm. A flat card seen from a level camera is edge-on: it never showed.)
	var to_cam: Vector3 = (o.camera.global_position - pos).normalized() if o.camera else o.away
	var n := (o.up * 0.55 + to_cam * 0.85).normalized()
	var x := (o.side - n * o.side.dot(n)).normalized().rotated(n, 1.2 * (1.0 - u) + 0.4)
	var b := Basis(x, n, x.cross(n)).rotated(o.away, roll).rotated(o.side, pitch)
	_leaf.global_transform = Transform3D(b, pos + o.up * 0.03)
	_leaf_mat.set_shader_parameter("ash", smoothstep(ASH_FROM, ASH_TO, at))
	_leaf_mat.set_shader_parameter("burn", smoothstep(ASH_TO, CRUMBLE_TO, at))
	if at >= ASH_TO and not _burst_done:
		_burst_done = true
		_ash.global_position = pos
		_ash.restart()
		_ash.emitting = true


func _apply_bud(at: float) -> void:
	var on := at >= BUD_FROM and at < LIFT_GONE
	if _bud:
		_bud.visible = on
	_light.visible = on
	if not on:
		_sparkles.emitting = false
		return
	var o := opening
	var lift := smoothstep(Opening.LOOK_UP - 0.2, LIFT_GONE, at)
	# The bud stays in her palm (the hand lowers out of the shot with it); its light is what lifts away.
	var p := palm()
	if at >= Opening.LOOK_UP - 0.2:
		if _lift_from == Vector3.INF:
			_lift_from = p
	var grow := smoothstep(BUD_FROM, BUD_FROM + 1.4, at)
	var open := smoothstep(BUD_FROM + 0.9, BUD_OPEN, at)
	var glow := smoothstep(BUD_FROM + 0.4, BUD_OPEN, at) * (1.0 - 0.6 * smoothstep(BUD_OPEN, BUD_OPEN + 1.2, at))
	var fade := 1.0 - smoothstep(Opening.LOOK_UP + 0.4, Opening.WAKE_END + 0.6, at)
	var s := maxf(BUD_SCALE * grow * fade, 0.001)
	if _bud:
		# Upright on her palm, the leaves spreading across the camera's view.
		_bud.global_transform = Transform3D(Basis(o.side, o.up, o.side.cross(o.up)).scaled(Vector3.ONE * s), p)
		var fold := deg_to_rad(FOLD) * (1.0 - open)
		if _bud_parts.has("LeafR"):
			(_bud_parts.LeafR as Node3D).rotation.z = fold
		if _bud_parts.has("LeafL"):
			(_bud_parts.LeafL as Node3D).rotation.z = -fold
		if _bud_parts.has("Tip"):
			(_bud_parts.Tip as Node3D).scale = Vector3.ONE * lerpf(0.55, 1.0, open)
		_bud_mat.set_shader_parameter("glow", glow * fade)
	var lifted := (_lift_from if _lift_from != Vector3.INF else p) + o.up * 0.5 * lift + o.away * 0.08 * lift
	_light.global_position = lifted + o.up * 0.04
	_light.light_energy = (glow * fade + lift * (1.0 - lift) * 1.2) * 0.32
	_sparkles.global_position = lifted + o.up * 0.03
	_sparkles.emitting = (at > BUD_FROM + 0.6 and at < BUD_OPEN + 1.0) or (lift > 0.0 and lift < 0.9)


## Dev: a seek (the ash burst has passed or not).
func seek(at: float) -> void:
	_burst_done = at >= ASH_TO
	_lift_from = Vector3.INF


## The opening is over: everything goes (at once on a skip, else it has already faded).
func clear(_skipped: bool) -> void:
	queue_free()
