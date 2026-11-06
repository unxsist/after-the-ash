class_name Fauna
extends Node3D
## The life that follows the healed land (rebuilt in Milestone 8): birds on the wing by day, butterflies over meadows, fish
## and rings in the shallows, deer grazing on green land, fireflies at dusk. None of it on dead ash: it all waits for
## `surface.g` (life) on the land around the camera. Spawned around where the camera looks, so it costs almost nothing:
## instancing throughout, and the small things fly in their shaders (the CPU only finds them homes).
## Everything scales with GameSettings.quality; models from art/blender/fauna/, textures from GPT image.

const MODELS := "res://assets/models/fauna/"
const TEX := "res://assets/textures/fauna/"

const FLOCKS := 4
const BIRDS_PER_FLOCK := 14
## Life at a flock's centre below which the sky stays empty.
const BIRD_LIFE := 0.12
## Seconds between looks for homes for the small things (on dead land each look comes up empty: keep it cheap).
const SMALL_HOMES_EVERY := 0.1
## Bird species, the cell of birds_top.png: [wingspan (m), flaps per second, gliding (0..1), altitude (m) min and max,
## flock size min and max, circle radius (m) min and max, angular speed (rad/s), scatter of the formation (m)].
const SPECIES := [
	[1.0, 2.1, 0.45, 18.0, 38.0, 8, 14, 18.0, 42.0, 0.28, 4.0],   # tern, over coasts
	[0.7, 3.4, 0.25, 6.0, 14.0, 8, 14, 14.0, 26.0, 0.62, 3.0],    # swallow, low and quick over meadows
	[1.9, 1.05, 0.5, 10.0, 22.0, 4, 7, 24.0, 44.0, 0.2, 2.0],     # egret, slow, in a line, over water and marsh
	[1.2, 2.4, 0.85, 28.0, 56.0, 1, 2, 16.0, 30.0, 0.24, 1.0],    # falcon, high and alone
]

var data: PlanetData
var camera: PlanetCamera
var sky: TimeOfDay
## Dev: keeps every kind visible at any hour, on any land (fauna_test).
var dev_show_all := false

var _mm: MultiMesh
var _flocks: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var _plenty := 1.0

# The small things: arrays of homes placed around the camera focus. {mm, node, count, min_life, radius, kind}
var _small: Dictionary = {}
var _butterfly_mat: ShaderMaterial
var _firefly_mat: ShaderMaterial
var _deer_mm: MultiMesh
var _deer_node: MultiMeshInstance3D
var _deer: Array[Dictionary] = []
var _deer_timer := 0.0
## Where deer don't go: [unit direction, radius (m)], the village and the sacred site.
var _keep_out: Array = []
var _small_clock := 0.0


func _ready() -> void:
	_rng.randomize()
	var main := get_parent()
	var village: Node3D = main.get("village") if main else null
	if village:
		_keep_out.append([(village.get("center") as Vector3).normalized(), float(village.get("radius_m")) * 1.05])
	var site_dir: Variant = main.get("site_dir") if main else null
	if site_dir is Vector3 and site_dir != Vector3.ZERO:
		_keep_out.append([site_dir, SacredSite.EXCLUSION_M])
	_plenty = [0.5, 0.7, 1.0, 1.0][clampi(GameSettings.quality, 0, 3)]
	_build_birds()
	var q := clampi(GameSettings.quality, 0, 3)
	if q >= 1:
		_build_butterflies(int(90 * _plenty))
		_build_fireflies(int(110 * _plenty))
		_build_fish(int(46 * _plenty))
		_build_ripples(int(24 * _plenty))
	_build_deer(int(14 * _plenty))


static func _mesh_of(path: String) -> Mesh:
	var src := load(path) as PackedScene
	if src == null:
		return null
	var inst := src.instantiate()
	var mesh := _find_mesh(inst)
	inst.free()
	return mesh


static func _find_mesh(n: Node) -> Mesh:
	if n is MeshInstance3D:
		return (n as MeshInstance3D).mesh
	for c in n.get_children():
		var m := _find_mesh(c)
		if m:
			return m
	return null


func _instances(mesh: Mesh, count: int, mat: Material, shadow: bool) -> Array:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = count
	var hidden := Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3.ZERO)
	for i in count:
		mm.set_instance_transform(i, hidden)
		mm.set_instance_custom_data(i, Color(0, 0, 0, 0))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-2000, -2000, -2000), Vector3(4000, 4000, 4000))
	add_child(mmi)
	return [mm, mmi]


func _process(delta: float) -> void:
	if data == null or camera == null or not data.is_ready():
		return
	var focus := camera.focus
	var sun_up := focus.dot(sky.sun_dir)
	var day := smoothstep(-0.05, 0.2, sun_up)
	var near := 1.0 - smoothstep(180.0, 320.0, camera.altitude)
	_update_birds(delta, focus, day, near)
	var warm := _warm_season()
	# Butterflies by day, in the warm seasons, when the camera is low enough to see them.
	var low := 1.0 - smoothstep(70.0, 130.0, camera.altitude)
	_small_clock -= delta
	var look_for_homes := _small_clock <= 0.0
	if look_for_homes:
		_small_clock = SMALL_HOMES_EVERY
	_update_small("butterfly", focus, day * low * warm, look_for_homes)
	# Fireflies from dusk into the night.
	var dusk := (1.0 - smoothstep(-0.02, 0.13, sun_up)) * (1.0 - smoothstep(-0.55, -0.3, sun_up) * 0.4)
	_update_small("firefly", focus, dusk * low * warm, look_for_homes)
	# Fish and rings can be seen at any hour with light on the water.
	var water_on := smoothstep(-0.1, 0.05, sun_up) * (1.0 - smoothstep(80.0, 150.0, camera.altitude))
	_update_small("fish", focus, water_on, look_for_homes)
	_update_small("ripple", focus, water_on, look_for_homes)
	_update_deer(delta, focus)


## 0 in the depths of winter, 1 from spring through autumn.
func _warm_season() -> float:
	if dev_show_all:
		return 1.0
	var s: float = sky.season
	return 1.0 - smoothstep(0.72, 0.8, s) * (1.0 - smoothstep(0.95, 1.0, s))


# --- Birds ----------------------------------------------------------------------------------------

func _build_birds() -> void:
	var mesh := _mesh_of(MODELS + "bird.glb")
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/fauna/bird.gdshader")
	mat.set_shader_parameter("atlas", load(TEX + "birds_top.png"))
	var made := _instances(mesh, FLOCKS * BIRDS_PER_FLOCK, mat, GameSettings.quality >= 2)
	_mm = made[0]
	for i in FLOCKS:
		_flocks.append({center = Vector3.UP, active = 0.0, birds = [], retry = float(i) * 1.1})


func _update_birds(delta: float, focus: Vector3, day: float, near: float) -> void:
	var i := 0
	for fi in FLOCKS:
		var fl: Dictionary = _flocks[fi]
		fl.retry = maxf(fl.retry - delta, 0.0)
		var gone: bool = fl.birds.is_empty() or (fl.center as Vector3).angle_to(focus) * data.radius > 240.0
		var life_ok: bool = fl.get("life", 0.0) >= BIRD_LIFE or dev_show_all
		# (over dead land it looks again every few seconds: when the land is healed, the birds come)
		if (gone or (not life_ok and fl.active <= 0.02)) and fl.retry <= 0.0:
			_respawn(fl, fi)
			life_ok = fl.get("life", 0.0) >= BIRD_LIFE or dev_show_all
		var target_on := day * near * (1.0 if life_ok and not gone else 0.0)
		fl.active = move_toward(fl.active, target_on, delta * 0.3)
		if not fl.birds.is_empty() and fl.active > 0.001:
			_step_flock(fl, delta)
		var birds: Array = fl.birds
		for k in BIRDS_PER_FLOCK:
			if k < birds.size() and fl.active > 0.02:
				var b: Dictionary = birds[k]
				_mm.set_instance_transform(i, b.xform)
				_mm.set_instance_custom_data(i, Color(b.phase, b.flap, b.glide, float(fl.species)))
			else:
				_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3.ZERO))
			i += 1


## A new flock somewhere near the view, over living land, its kind fitting the place. No life nearby: no birds yet.
func _respawn(fl: Dictionary, index: int) -> void:
	fl.retry = 4.0
	var focus := camera.focus
	var t := focus.cross(Vector3.UP if absf(focus.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := focus.cross(t)
	var best := focus
	var best_score := -INF
	var best_life := 0.0
	var best_coast := 0.0
	var best_low := 0.0
	for k in 24:
		var a := _rng.randf() * TAU
		var r := _rng.randf_range(20.0, 150.0) / data.radius
		var d := (focus + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		# what lives within a stone's throw counts for the coast too: gulls follow living shores, not dead ones
		var life := data.surface_at(d).g
		for off: Vector3 in [t, b, -t, -b]:
			life = maxf(life, data.surface_at((d + off * 12.0 / data.radius).normalized()).g * 0.8)
		var coast := 1.0 - smoothstep(0.0, 6.0, absf(h))
		var score := life * 2.0 + coast * life + _rng.randf() * 0.4
		if score > best_score:
			best_score = score
			best = d
			best_life = life
			best_coast = coast
			best_low = 1.0 - smoothstep(1.0, 8.0, h)
	fl.center = best
	fl.life = best_life
	var species := 1  # meadows: swallows
	var pick := _rng.randf()
	if best_coast > 0.4:
		species = 0 if pick < 0.75 else 2
	elif best_low > 0.5 and pick < 0.35:
		species = 2
	elif pick < 0.18 or index == 3:
		species = 3
	fl.species = species
	var spec: Array = SPECIES[species]
	fl.radius = _rng.randf_range(spec[7], spec[8])
	fl.alt = _rng.randf_range(spec[3], spec[4])
	fl.speed = float(spec[9]) * _rng.randf_range(0.85, 1.15)
	fl.angle = _rng.randf() * TAU
	fl.wobble = _rng.randf() * TAU
	# land anywhere under the ring holds the flock up (no flying through a hill)
	var ground := maxf(data.height_at(best), 0.0)
	for k in 8:
		var a := k * TAU / 8.0
		var d := (best + (t * cos(a) + b * sin(a)) * float(fl.radius) * 1.2 / data.radius).normalized()
		ground = maxf(ground, data.height_at(d))
	fl.ground = ground
	fl.birds = []
	var count := roundi(_rng.randf_range(spec[5], spec[6]) * _plenty)
	var scatter: float = spec[10]
	for n in clampi(count, 1, BIRDS_PER_FLOCK):
		var off := Vector3(_rng.randfn(0.0, scatter), _rng.randfn(0.0, scatter * 0.3), _rng.randfn(0.0, scatter))
		if species == 2:
			# a slanted line, each bird behind and beside the last
			off = Vector3((1.0 if n % 2 == 0 else -1.0) * (n + 1) * 0.5 * 2.2, n * 0.12, (n + 1) * 0.5 * 1.8)
		fl.birds.append({
			offset = off, phase = _rng.randf(), flap = float(spec[1]) * _rng.randf_range(0.92, 1.08), glide = 0.0,
			base_glide = float(spec[2]), lag = 0.0 if species == 2 else _rng.randf_range(-0.2, 0.2),
			scale = float(spec[0]) * _rng.randf_range(0.92, 1.08), xform = Transform3D(),
		})


## Birds ride a wandering ring in a loose, breathing formation, banking into the turn and gliding on and off.
func _step_flock(fl: Dictionary, delta: float) -> void:
	fl.angle = fmod(fl.angle + delta * fl.speed, TAU)
	var c: Vector3 = fl.center
	var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := c.cross(t)
	var now := Time.get_ticks_msec() * 0.001
	var species: int = fl.species
	var cam := camera.global_position
	for bird: Dictionary in fl.birds:
		var a: float = fl.angle + bird.lag
		var off: Vector3 = bird.offset
		var pos := _ring_point(fl, a, off, c, t, b, now)
		var ahead := _ring_point(fl, a + 0.03, off, c, t, b, now)
		var fwd := (ahead - pos).normalized()
		var bird_up: Vector3 = pos.normalized()
		var bank := Basis(fwd, deg_to_rad(-16.0 - 12.0 * (1.0 if species == 1 else 0.3) * (0.5 + 0.5 * sin(a * 2.0 + float(fl.wobble)))))
		var basis := bank * Basis.looking_at(fwd, bird_up)
		# far away they stay big enough to read as birds
		var s: float = bird.scale * clampf((pos - cam).length() / 80.0, 1.0, 1.8) * minf(fl.active * 3.0, 1.0)
		bird.xform = Transform3D(basis.scaled(Vector3.ONE * s), pos)
		var base: float = bird.base_glide
		bird.glide = clampf(smoothstep(0.1, 0.5, sin(now * 0.45 + bird.phase * 6.0) + base - 0.4), 0.0, 1.0) * 0.95


func _ring_point(fl: Dictionary, a: float, off: Vector3, c: Vector3, t: Vector3, b: Vector3, now: float) -> Vector3:
	var w: float = fl.wobble
	var r: float = fl.radius * (1.0 + 0.22 * sin(a * 2.0 + w) + 0.1 * sin(a * 3.0 - w))
	var local := (t * cos(a) + b * sin(a)) * r + t * off.x + b * off.z
	var height: float = data.radius + fl.ground + fl.alt + off.y + sin(a * 1.3 + w) * 2.5 + sin(now * 0.7 + off.x) * 0.4
	return c * height + local


# --- The small things: homes around the camera ------------------------------------------------------

## A home for something small: {mm, node, kind, homes (Vector3 or null), min_life, radius, lift, cursor}.
func _add_small(kind: String, mesh: Mesh, count: int, mat: Material, min_life: float, radius: float, lift: Vector2) -> void:
	if count <= 0 or mesh == null:
		return
	var made := _instances(mesh, count, mat, false)
	var node: MultiMeshInstance3D = made[1]
	node.visible = false
	var homes: Array = []
	homes.resize(count)
	_small[kind] = {mm = made[0], node = node, homes = homes, min_life = min_life, radius = radius, lift = lift, cursor = 0}


func _update_small(kind: String, focus: Vector3, presence: float, look_for_homes := true) -> void:
	if not _small.has(kind):
		return
	var s: Dictionary = _small[kind]
	var on := presence > 0.01
	(s.node as Node3D).visible = on
	var mat: ShaderMaterial = (s.node as MultiMeshInstance3D).material_override
	if kind == "butterfly" or kind == "firefly":
		mat.set_shader_parameter("presence", clampf(presence * 1.4, 0.0, 1.0))
	if not on or not look_for_homes:
		return
	# Find or refresh a few homes at a time: anything out of reach, or whose land has died, moves.
	var homes: Array = s.homes
	var n := homes.size()
	var radius: float = s.radius
	var reach := radius * 1.25 / data.radius
	for i in 12:
		var c: int = s.cursor
		s.cursor = (c + 1) % n
		var h: Variant = homes[c]
		if h != null and (h as Vector3).angle_to(focus) < reach and _home_alive(kind, h, s.min_life):
			continue
		var spot: Variant = _find_home(kind, focus, radius, s.min_life)
		homes[c] = spot
		var mm: MultiMesh = s.mm
		if spot == null:
			mm.set_instance_transform(c, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3.ZERO))
		else:
			_place_small(kind, mm, c, spot, s.lift)


func _home_alive(kind: String, h: Vector3, min_life: float) -> bool:
	if dev_show_all:
		return true
	if kind == "fish" or kind == "ripple":
		return _shore_life(h) >= min_life
	return data.surface_at(h).g >= min_life


## How alive the nearest land is, for a point in the shallows.
func _shore_life(d: Vector3) -> float:
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := d.cross(t)
	var life := data.surface_at(d).g
	for k in 6:
		var a := k * TAU / 6.0
		var q := (d + (t * cos(a) + b * sin(a)) * 9.0 / data.radius).normalized()
		life = maxf(life, data.surface_at(q).g)
	return life


func _find_home(kind: String, focus: Vector3, radius: float, min_life: float) -> Variant:
	var t := focus.cross(Vector3.UP if absf(focus.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := focus.cross(t)
	var water := kind == "fish" or kind == "ripple"
	for k in 8:
		var a := _rng.randf() * TAU
		var r := sqrt(_rng.randf()) * radius / data.radius
		var d := (focus + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		if water:
			# the shallows: a little water over visible ground, by land that lives
			if h > -0.3 or h < -2.4:
				continue
			if dev_show_all or _shore_life(d) >= min_life:
				return d
		else:
			if h < 0.5:
				continue
			if dev_show_all or data.surface_at(d).g >= min_life:
				return d
	return null


func _place_small(kind: String, mm: MultiMesh, i: int, d: Vector3, lift: Vector2) -> void:
	var water := kind == "fish" or kind == "ripple"
	var h := 0.0 if water else data.height_at(d)
	var y := _rng.randf_range(lift.x, lift.y)
	var pos := d * (data.radius + h + y)
	var fwd := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var basis := Basis.looking_at(fwd, d)
	match kind:
		"butterfly":
			var s := _rng.randf_range(0.28, 0.42)
			mm.set_instance_transform(i, Transform3D(basis.scaled(Vector3.ONE), pos))
			mm.set_instance_custom_data(i, Color(_rng.randf(), float(_rng.randi() % 4), _rng.randf_range(0.5, 0.95), _rng.randf_range(1.2, 3.0)))
			mm.set_instance_transform(i, Transform3D(basis.scaled(Vector3.ONE * s), pos))
			# (the wander radius is in instance scale: butterflies are small, their wandering isn't)
			var c := mm.get_instance_custom_data(i)
			c.a /= s
			mm.set_instance_custom_data(i, c)
		"firefly":
			mm.set_instance_transform(i, Transform3D(basis, pos))
			mm.set_instance_custom_data(i, Color(_rng.randf(), _rng.randf_range(1.0, 2.2), _rng.randf_range(0.15, 0.4), 0.0))
		"fish":
			var length := _rng.randf_range(0.42, 0.7)
			pos = d * (data.radius + clampf(data.height_at(d) * 0.5, -0.7, -0.14))
			mm.set_instance_transform(i, Transform3D(basis.scaled(Vector3.ONE * length), pos))
			var ring := _rng.randf_range(0.9, 2.4)
			mm.set_instance_custom_data(i, Color(_rng.randf(), float(_rng.randi() % 4), _rng.randf_range(0.25, 0.6), ring / length))
		"ripple":
			var size := _rng.randf_range(1.4, 2.6)
			mm.set_instance_transform(i, Transform3D(basis.scaled(Vector3.ONE * size), d * (data.radius + 0.03)))
			mm.set_instance_custom_data(i, Color(_rng.randf(), _rng.randf_range(0.06, 0.13), 0.0, 0.0))


func _build_butterflies(count: int) -> void:
	_butterfly_mat = ShaderMaterial.new()
	_butterfly_mat.shader = preload("res://shaders/fauna/butterfly.gdshader")
	_butterfly_mat.set_shader_parameter("atlas", load(TEX + "butterflies.png"))
	_add_small("butterfly", _mesh_of(MODELS + "butterfly.glb"), count, _butterfly_mat, 0.5, 26.0, Vector2(0.45, 1.3))


func _build_fireflies(count: int) -> void:
	_firefly_mat = ShaderMaterial.new()
	_firefly_mat.shader = preload("res://shaders/fauna/firefly.gdshader")
	_firefly_mat.set_shader_parameter("glow_tex", load("res://assets/ui/fx/soft_glow.png"))
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_add_small("firefly", quad, count, _firefly_mat, 0.5, 30.0, Vector2(0.4, 1.8))


func _build_fish(count: int) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/fauna/fish.gdshader")
	mat.set_shader_parameter("atlas", load(TEX + "fish_top.png"))
	_add_small("fish", _mesh_of(MODELS + "fish.glb"), count, mat, 0.3, 40.0, Vector2.ZERO)


func _build_ripples(count: int) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/fauna/ripple.gdshader")
	mat.render_priority = 1
	var plane := QuadMesh.new()
	plane.orientation = PlaneMesh.FACE_Y
	plane.size = Vector2.ONE
	_add_small("ripple", plane, count, mat, 0.3, 40.0, Vector2.ZERO)


# --- Deer --------------------------------------------------------------------------------------------

func _build_deer(count: int) -> void:
	var mesh := _mesh_of(MODELS + "deer.glb")
	if mesh == null or count <= 0:
		return
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/fauna/deer.gdshader")
	mat.set_shader_parameter("fur", load(TEX + "deer_fur.png"))
	var made := _instances(mesh, count, mat, GameSettings.quality >= 2)
	_deer_mm = made[0]
	_deer_node = made[1]
	_deer_node.visible = false
	for i in count:
		_deer.append({dir = Vector3.ZERO, heading = Vector3.ZERO, state = &"graze", timer = 0.0, walk = 0.0, graze = 0.0,
			phase = 0.0, coat = _rng.randf(), scale = 1.0 if i % 5 != 4 else 0.62, alive = false, target = Vector3.ZERO})


## Deer live in small herds on green land. They graze, look up, wander a little, and they keep to the living ground.
func _update_deer(delta: float, focus: Vector3) -> void:
	if _deer_mm == null:
		return
	var seen := 1.0 - smoothstep(120.0, 190.0, camera.altitude)
	_deer_node.visible = seen > 0.01
	if seen <= 0.01:
		return
	_deer_timer -= delta
	var herd_anchor: Variant = null
	for i in _deer.size():
		var d: Dictionary = _deer[i]
		var far: bool = not d.alive or (d.dir as Vector3).angle_to(focus) * data.radius > 170.0
		if far:
			if _deer_timer > 0.0:
				if d.alive:
					d.alive = false
					_deer_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3.ZERO))
				continue
			_deer_timer = 0.4  # at most a couple of placements a second
			if herd_anchor == null or i % 5 == 0:
				herd_anchor = _find_pasture(focus)
			if herd_anchor == null:
				d.alive = false
				_deer_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3.ZERO))
				continue
			d.dir = herd_anchor
			for k in 6:
				var spot := _near(herd_anchor, 12.0)
				if _can_graze(spot):
					d.dir = spot
					break
			d.heading = _tangent(d.dir)
			d.state = &"graze"
			d.timer = _rng.randf_range(2.0, 14.0)
			d.graze = 1.0
			d.alive = true
		_step_deer(d, delta, focus)
		_pose_deer(i, d)


func _find_pasture(focus: Vector3) -> Variant:
	var t := focus.cross(Vector3.UP if absf(focus.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := focus.cross(t)
	for k in 10:
		var a := _rng.randf() * TAU
		var r := _rng.randf_range(20.0, 130.0) / data.radius
		var d := (focus + (t * cos(a) + b * sin(a)) * r).normalized()
		if _can_graze(d):
			return d
	return null


## Gentle, dry ground that lives, away from people. A deer's legs can't stand on a ledge, and it won't step onto dead ash.
func _can_graze(d: Vector3) -> bool:
	var h := data.height_at(d)
	if h < 1.0:
		return false
	for k: Array in _keep_out:
		if d.angle_to(k[0]) * data.radius < float(k[1]):
			return false
	if not dev_show_all and data.surface_at(d).g < 0.5:
		return false
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := d.cross(t)
	for off: Vector3 in [t, b, -t, -b]:
		if absf(data.height_at((d + off * 1.2 / data.radius).normalized()) - h) > 0.42:
			return false
	return true


## Dev: how much life is out right now, for a check that dead land stays empty.
func census() -> Dictionary:
	var out := {birds = 0, deer = 0}
	for fl: Dictionary in _flocks:
		if float(fl.active) > 0.02:
			out.birds += (fl.birds as Array).size()
	for d: Dictionary in _deer:
		if d.alive:
			out.deer += 1
	for kind in _small:
		var n := 0
		if (_small[kind].node as Node3D).visible:
			for h: Variant in _small[kind].homes:
				if h != null:
					n += 1
		out[kind] = n
	return out


func _near(d: Vector3, metres: float) -> Vector3:
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := d.cross(t)
	var a := _rng.randf() * TAU
	var r := _rng.randf() * metres / data.radius
	return (d + (t * cos(a) + b * sin(a)) * r).normalized()


func _tangent(d: Vector3) -> Vector3:
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var a := _rng.randf() * TAU
	return t.rotated(d, a)


func _step_deer(d: Dictionary, delta: float, _focus: Vector3) -> void:
	d.timer -= delta
	match d.state:
		&"graze":
			d.graze = move_toward(d.graze, 1.0, delta * 0.8)
			d.walk = move_toward(d.walk, 0.0, delta * 2.0)
			if d.timer <= 0.0:
				d.state = &"look" if _rng.randf() < 0.55 else &"walk"
				d.timer = _rng.randf_range(2.0, 5.0)
				if d.state == &"walk":
					d.target = _near(d.dir, 9.0)
		&"look":
			d.graze = move_toward(d.graze, 0.0, delta * 0.9)
			d.walk = move_toward(d.walk, 0.0, delta * 2.0)
			if d.timer <= 0.0:
				d.state = &"graze"
				d.timer = _rng.randf_range(6.0, 16.0)
		&"walk":
			d.graze = move_toward(d.graze, 0.0, delta * 1.2)
			d.walk = move_toward(d.walk, 1.0, delta * 1.5)
			var here: Vector3 = d.dir
			var target: Vector3 = d.target
			var to := (target - here * here.dot(target))
			if to.length() < 1.5 / data.radius or d.timer <= 0.0:
				d.state = &"graze"
				d.timer = _rng.randf_range(6.0, 18.0)
			else:
				var want := to.normalized()
				var head: Vector3 = d.heading
				head = (head - here * here.dot(head)).normalized()
				head = head.slerp(want, 1.0 - exp(-delta * 1.6)).normalized()
				d.heading = head
				var speed: float = 0.95 * d.walk
				var next := (here + head * speed * delta / data.radius).normalized()
				# never into the water, up a ledge or onto dead ash
				if _can_graze(next):
					d.dir = next
				else:
					d.state = &"look"
					d.timer = 2.0
				d.phase = fmod(float(d.phase) + delta * speed * 7.5, TAU)


func _pose_deer(i: int, d: Dictionary) -> void:
	var dir: Vector3 = d.dir
	var head: Vector3 = d.heading
	head = (head - dir * dir.dot(head)).normalized()
	# stand on the slope: the ground's height ahead and beside gives its normal
	var side := head.cross(dir).normalized()
	var r := data.radius
	var h0 := data.height_at(dir)
	var hf := data.height_at((dir + head * 0.8 / r).normalized())
	var hs := data.height_at((dir + side * 0.5 / r).normalized())
	# (limited: a deer leans into a slope, it doesn't lie along it)
	var up := (dir - head * clampf((hf - h0) / 0.8, -0.3, 0.3) - side * clampf((hs - h0) / 0.5, -0.3, 0.3)).normalized()
	var fwd := (head - up * up.dot(head)).normalized()
	var basis := Basis.looking_at(fwd, up)
	var s: float = d.scale * 1.08
	_deer_mm.set_instance_transform(i, Transform3D(basis.scaled(Vector3.ONE * s), dir * (r + h0 - 0.02)))
	_deer_mm.set_instance_custom_data(i, Color(float(d.phase), float(d.walk), float(d.graze), float(d.coat)))


## Behind the loading screen: draws what is hidden until its land lives, so its first sight doesn't compile on the spot.
func warm_draw(on: bool) -> void:
	for kind in _small:
		(_small[kind].node as Node3D).visible = on
	if _deer_node:
		_deer_node.visible = on


## Dev: every kind placed now, whatever the land (fauna_test).
func warm_up() -> void:
	dev_show_all = true
	for fl in _flocks:
		fl.retry = 0.0
		fl.birds = []
		fl.active = 1.0
	for kind in _small:
		for i in 400:
			_update_small(kind, camera.focus, 1.0)
	_deer_timer = 0.0
	for k in 40:
		_deer_timer = 0.0
		_update_deer(0.016, camera.focus)
