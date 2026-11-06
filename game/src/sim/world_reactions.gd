extends Node3D
## Milestone 7: what the world does by itself, made visible. The simulation reports where lava meets water
## (steam) and where dry growth burns (fire), per cell, between readbacks (WorldSim.reacted). This spawns a
## steam plume (with a hiss) or a wildfire's smoke and sparks there, a few per readback, and keeps one going
## per spot while the reaction lasts. WorldSim makes it as its child.

## The WorldSim this listens to.
var world: Node

const MAX_PER_READBACK := 2
const MAX_LIVE := 6
## White water: how many spray plumes at once, and how far from the camera they are worth it (meters).
const MAX_SPRAY := 3
const SPRAY_RANGE := 240.0
## One plume per spot this wide (m).
const SPACING := 11.0
## A plume lasts about this long (ms); a spot still reacting gets a fresh one after it.
const LIFETIME_MS := 3800

var _live: Array[Dictionary] = []   # {kind, dir, until}
var _smoke_tex: Texture2D
var _spark_tex: Texture2D


func _ready() -> void:
	if world and world.has_signal("reacted"):
		world.connect("reacted", _on_reacted)


func _on_reacted(events: Array) -> void:
	if Shot.args.has("sim-test") or not is_inside_tree() or (get_viewport().disable_3d and not Shot.active()):
		return
	var data: PlanetData = world.get("data")
	if data == null:
		return
	var now := Time.get_ticks_msec()
	_live = _live.filter(func(l: Dictionary) -> bool: return l.until > now)
	var strong := events.filter(func(e: Dictionary) -> bool: return e.intensity > 0.12)
	# Spray is a detail: only near the view, and after what the player caused directly.
	var cam := get_viewport().get_camera_3d()
	if Shot.active():
		cam = Shot.view_camera()
	var spray_live := 0
	for l in _live:
		spray_live += 1 if l.kind == &"spray" else 0
	strong.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.intensity > b.intensity)
	var spawned := 0
	for e: Dictionary in strong:
		if spawned >= MAX_PER_READBACK or _live.size() >= MAX_LIVE:
			break
		var d: Vector3 = e.dir
		var busy := false
		for l in _live:
			if l.kind == e.kind and (l.dir as Vector3).angle_to(d) * data.radius < SPACING:
				busy = true
				break
		if busy:
			continue
		var pos := d * (data.radius + maxf(data.height_at(d), 0.0) + 0.2)
		if e.kind == &"spray":
			if spray_live >= MAX_SPRAY or cam == null or cam.global_position.distance_to(pos) > SPRAY_RANGE:
				continue
			spray_live += 1
			SpellFx.spray(self, pos, d, float(e.intensity))
			_live.append({kind = e.kind, dir = d, until = now + LIFETIME_MS})
			spawned += 1
			continue
		if e.kind == &"steam":
			_steam(pos, d, float(e.intensity))
		else:
			_fire(pos, d, float(e.intensity))
		_live.append({kind = e.kind, dir = d, until = now + LIFETIME_MS})
		spawned += 1


func _steam(pos: Vector3, up: Vector3, intensity: float) -> void:
	if ResourceLoader.exists("res://src/fx/spell_fx.gd"):
		SpellFx.steam(self, pos, up, 0.18 + 0.55 * intensity)
	else:
		_puffs(pos, up, Color(0.95, 0.96, 0.98, 0.8), 24, 4.0, 3.5)
	Sfx.play(&"steam_hiss" if randf() < 0.7 else &"lava_hiss", pos, -6.0 + 4.0 * intensity)


## A wildfire spot: grey-brown smoke rolling up and a spray of sparks, for a few seconds.
func _fire(pos: Vector3, up: Vector3, intensity: float) -> void:
	_puffs(pos, up, Color(0.32, 0.29, 0.26, 0.75), int(14 + 16 * intensity), 3.0 + 2.0 * intensity, 4.0)
	if _spark_tex == null:
		_spark_tex = load("res://assets/fx/sparks.png") if ResourceLoader.exists("res://assets/fx/sparks.png") else null
	var p := _emitter(pos, up, int(20 + 30 * intensity), 1.4)
	var pm := p.process_material as ParticleProcessMaterial
	pm.emission_sphere_radius = 2.0
	pm.initial_velocity_min = 1.5
	pm.initial_velocity_max = 4.0
	pm.gravity = up * 1.2
	pm.scale_min = 0.08
	pm.scale_max = 0.18
	pm.color = Color(1.0, 0.55, 0.15)
	var mat := _billboard(_spark_tex, true)
	mat.albedo_color = Color(1.0, 0.6, 0.2)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.45, 0.1)
	mat.emission_energy_multiplier = 3.0
	(p.draw_pass_1 as QuadMesh).material = mat


func _puffs(pos: Vector3, up: Vector3, color: Color, amount: int, size: float, lifetime: float) -> void:
	if _smoke_tex == null:
		_smoke_tex = load("res://assets/fx/smoke.png") if ResourceLoader.exists("res://assets/fx/smoke.png") else null
	var p := _emitter(pos, up, amount, lifetime)
	var pm := p.process_material as ParticleProcessMaterial
	pm.emission_sphere_radius = 2.5
	pm.initial_velocity_min = 0.8
	pm.initial_velocity_max = 2.0
	pm.gravity = up * 0.5
	pm.damping_min = 0.2
	pm.damping_max = 0.4
	pm.scale_min = size * 0.6
	pm.scale_max = size
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.3))
	curve.add_point(Vector2(1.0, 1.0))
	var ct := CurveTexture.new()
	ct.curve = curve
	pm.scale_curve = ct
	var g := Gradient.new()
	g.set_color(0, Color(color, 0.0))
	g.set_color(1, Color(color, 0.0))
	g.add_point(0.12, color)
	g.add_point(0.6, Color(color, color.a * 0.6))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	var mat := _billboard(_smoke_tex, false)
	(p.draw_pass_1 as QuadMesh).material = mat


## A one-shot emitter standing on the ground at `pos` (its local up is the planet's up there); frees itself.
func _emitter(pos: Vector3, up: Vector3, amount: int, lifetime: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	var b := Basis.looking_at(up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD), up)
	p.transform = Transform3D(b, pos)
	p.amount = maxi(amount, 1)
	p.lifetime = lifetime
	p.one_shot = false
	p.explosiveness = 0.0
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-20, -4, -20), Vector3(40, 40, 40))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 25.0
	p.process_material = pm
	var q := QuadMesh.new()
	p.draw_pass_1 = q
	add_child(p)
	# Emit for a while, then let the last particles finish before going.
	get_tree().create_timer(2.5).timeout.connect(func() -> void:
		if is_instance_valid(p):
			p.emitting = false)
	get_tree().create_timer(2.5 + lifetime + 0.2).timeout.connect(func() -> void:
		if is_instance_valid(p):
			p.queue_free())
	return p


func _billboard(tex: Texture2D, additive: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = tex
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if additive else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	m.disable_receive_shadows = true
	m.proximity_fade_enabled = true
	m.proximity_fade_distance = 1.0
	return m
