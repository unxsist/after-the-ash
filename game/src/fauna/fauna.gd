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
## Wingspan in metres per butterfly cell (swallowtail, common blue, brimstone, painted lady): about 3x life size.
const BUTTERFLY_SPAN: Array[float] = [0.27, 0.15, 0.21, 0.22]
const BIRDS_PER_FLOCK := 14
## Wave 2b: this many flocks stay near the view (15-60 m from the focus, look again past NEAR_FLOCK_GONE m), over land, not the sea.
const NEAR_FLOCKS := 2
const NEAR_FLOCK_GONE := 110.0
## Life at a flock's centre below which the sky stays empty.
const BIRD_LIFE := 0.12
## Seconds between looks for homes for the small things (on dead land each look comes up empty: keep it cheap).
const SMALL_HOMES_EVERY := 0.1
## Bird species, the cell of birds_top.png: [wingspan (m), flaps per second, gliding (0..1), altitude (m) min and max,
## flock size min and max, circle radius (m) min and max, angular speed (rad/s), scatter of the formation (m)].
## premium fauna: deer draw bands. Within DEER_NEAR metres of the camera the full model, out to DEER_FAR the far one, beyond it the farthest (per quality, low to ultra).
const DEER_NEAR: Array[float] = [10.0, 16.0, 26.0, 40.0]
const DEER_FAR: Array[float] = [34.0, 45.0, 70.0, 100.0]
const DEER_BAND_SUFFIX: Array[String] = ["", "_far", "_far2"]
const DEER_STRIDE := 20  # floats per instance: 12 transform + 4 colour + 4 custom
## How near Liora may come before a deer bolts (meters), walking and running.
const DEER_SHY := 9.0
const DEER_SHY_RUNNING := 16.0
## Spells that scare wildlife: the reach of the fright (meters); any other cast nearby: DEER_FRIGHT_ANY.
const DEER_FRIGHT := {&"volcano": 60.0, &"uplift": 40.0, &"rain": 0.0}
const DEER_FRIGHT_ANY := 18.0
## premium fauna: herds. How many deer to a herd; how many herds as life spreads (1 + life fraction * this, at most DEER_HERDS_MAX).
const DEER_HERD_SIZE := 5
const DEER_HERDS_MAX := 3
const DEER_HERDS_PER_LIFE := 14.0
## How far a deer strays from its herd's home before it walks back (m).
const DEER_LEASH := 11.0
## How near a village's heart deer may graze, as a share of its radius, and how far they keep from anything built (m).
const DEER_VILLAGE_CORE := 0.42
const DEER_BUILDING_GAP := 2.5
## premium fauna: the pictures a player sees of the village (the first herds are placed so these hold them): [where, altitude, tilt, heading (degrees), weight]. The same as Main's village, village-far and low views, the
## descent's arrival, and the hill. The search is a fixed grid of candidates: the same world always gets the same homes, whatever the frame rate or the camera at that moment.
const DEER_PICTURES := [
	[&"village", 42.0, -22.0, 25.0, 3.0],
	[&"village", 95.0, -14.0, 25.0, 2.0],
	[&"hero", 45.0, -20.0, 25.0, 3.0],
	[&"oasis", 55.0, 6.0, 25.0, 1.0],
	[&"site", 30.0, -14.0, 25.0, 0.5],
]
const DEER_HOME_RINGS: Array[float] = [0.55, 0.65, 0.75, 0.85, 1.0, 1.15, 1.3, 1.5, 1.75, 2.05, 2.4]
const DEER_HOME_ANGLES := 48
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
## Dev: flock i is species i (fauna_test --bird-motion).
var dev_species_by_flock := false

var _mm: MultiMesh
var _flocks: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var _plenty := 1.0

# The small things: arrays of homes placed around the camera focus. {mm, node, count, min_life, radius, kind}
var _small: Dictionary = {}
var _butterfly_mat: ShaderMaterial
var _firefly_mat: ShaderMaterial
## premium fauna: the deer are skinned from bone columns (shaders/fauna/deer.gdshader, art/blender/fauna/): per variant one MultiMesh per distance band, and one shadows-only
## copy of the farthest mesh. {name, mat, bands: [{mm, mmi, buf}], shadow: {mm, mmi, buf}}.
var _deer_looks: Array[Dictionary] = []
## Clip name -> {index, start, frames, duration, speed, once} (deer.json).
var _deer_clips := {}
var _deer: Array[Dictionary] = []
var _deer_seen := false
## Dev: every deer plays this clip in place, at this phase if >= 0 (fauna_test --deer-clip=walk --deer-phase=0.2).
var dev_clip := &""
var dev_phase := -1.0
var dev_no_small := false
var _linked_caster := false
var _hero_clock := 0.0
## Where deer don't go: [unit direction, radius (m)], the sacred site.
var _keep_out: Array = []
## premium fauna: {home (unit direction), active, retry}. Each deer belongs to one (d.herd; -1: dev, gathered by hand).
var _herds: Array[Dictionary] = []
var _village: Node3D
var _small_clock := 0.0
## premium fauna: the seeded search for the homes of the first two herds: its own rng, so a world's herds don't depend on how many butterflies flew first. {hi: home}, and where the scan is.
var _herd_rng := RandomNumberGenerator.new()
var _village_homes := {}
var _home_scan := {}


func _ready() -> void:
	_rng.randomize()
	_herd_rng.seed = 7741
	if Shot.args.has("fauna-seed"):
		_rng.seed = int(Shot.arg("fauna-seed", "1"))  # dev: the same herd in before and after shots
		_herd_rng.seed = int(Shot.arg("fauna-seed", "1"))
	var main := get_parent()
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
	_link_fright(delta)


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
		var gone: bool = fl.birds.is_empty() or (fl.center as Vector3).angle_to(focus) * data.radius > (NEAR_FLOCK_GONE if fi < NEAR_FLOCKS else 240.0)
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
	# wave 2b: the first NEAR_FLOCKS flocks keep near where the player looks, over living land (the coast pulled every flock
	# out over the sea, where from the village camera a swallow was a 6-10 px speck)
	var near_flock := index < NEAR_FLOCKS
	for k in 24:
		var a := _rng.randf() * TAU
		var r := (_rng.randf_range(15.0, 60.0) if near_flock else _rng.randf_range(20.0, 150.0)) / data.radius
		var d := (focus + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		# what lives within a stone's throw counts for the coast too: gulls follow living shores, not dead ones
		var life := data.surface_at(d).g
		for off: Vector3 in [t, b, -t, -b]:
			life = maxf(life, data.surface_at((d + off * 12.0 / data.radius).normalized()).g * 0.8)
		var coast := 1.0 - smoothstep(0.0, 6.0, absf(h))
		var score := life * 2.0 + (0.0 if near_flock else coast * life) + _rng.randf() * 0.4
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
	if dev_species_by_flock:
		species = index  # dev (fauna_test --bird-motion): one flock of each kind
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
	var on := presence > 0.01 and not dev_no_small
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
			# wave 2b: the span by species (swallowtail, common blue, brimstone, painted lady), about three times life
			# size so they still show from the low cameras, but in their real order (was 0.28-0.42 m for all: a blue
			# as big as a swallowtail, and both as big as a thrush next to a deer)
			var cell := _rng.randi() % 4
			var s: float = BUTTERFLY_SPAN[cell] * _rng.randf_range(0.9, 1.1)
			mm.set_instance_custom_data(i, Color(_rng.randf(), float(cell), _rng.randf_range(0.5, 0.95), _rng.randf_range(1.2, 3.0)))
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
	if count <= 0 or not FileAccess.file_exists(MODELS + "deer.json"):
		return
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MODELS + "deer.json"))
	var clips := PackedVector4Array()
	var i := 0
	for cname: String in meta.clips:
		var c: Dictionary = meta.clips[cname]
		_deer_clips[StringName(cname)] = {index = i, start = int(c.start), frames = int(c.frames), duration = float(c.duration), speed = float(c.speed), once = bool(c.once)}
		clips.append(Vector4(float(c.start), float(c.frames), float(c.duration), 1.0 if c.once else 0.0))
		i += 1
	while clips.size() < 8:
		clips.append(Vector4(0, 1, 1, 0))
	# premium fauna: three looks on the same skeleton and clips: the doe, the stag, the fawn (own meshes and coats, art/blender/fauna/deer.py --variant)
	var q := clampi(GameSettings.quality, 0, 3)
	for vname: StringName in [&"doe", &"stag", &"fawn"]:
		var stem := "deer" if vname == &"doe" else "deer_" + String(vname)
		if not ResourceLoader.exists(MODELS + stem + ".glb"):
			continue
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://shaders/fauna/deer.gdshader")
		# (the fawn has its own bones, so its own bone columns and clip rows; durations and speeds are the same)
		var own := FileAccess.file_exists(MODELS + stem + ".json")
		var clips_own := clips
		if own:
			var m2: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MODELS + stem + ".json"))
			clips_own = PackedVector4Array()
			for cname: String in m2.clips:
				var c2: Dictionary = m2.clips[cname]
				clips_own.append(Vector4(float(c2.start), float(c2.frames), float(c2.duration), 1.0 if c2.once else 0.0))
			while clips_own.size() < 8:
				clips_own.append(Vector4(0, 1, 1, 0))
		mat.set_shader_parameter("vat", load(MODELS + (stem if own else "deer") + "_vat.exr"))
		mat.set_shader_parameter("albedo_tex", load(TEX + stem + "_albedo.jpg"))
		mat.set_shader_parameter("normal_tex", load(TEX + stem + "_normal.png"))
		mat.set_shader_parameter("orm_tex", load(TEX + stem + "_orm.png"))
		mat.set_shader_parameter("clips", clips_own)
		if vname == &"stag":
			mat.set_shader_parameter("look_tone", Vector3(0.84, 0.8, 0.76))
		var meshes: Array[Mesh] = []
		for k in DEER_BAND_SUFFIX.size():
			meshes.append(_mesh_of(MODELS + stem + DEER_BAND_SUFFIX[k] + ".glb"))
		var look := {name = vname, mat = mat, bands = [], shadow = {}}
		for k in meshes.size():
			look.bands.append(_deer_band(meshes[k], mat, count, false, stem.capitalize() + DEER_BAND_SUFFIX[k]))
		if q >= 2:
			var shadow_mat := mat.duplicate() as ShaderMaterial
			shadow_mat.set_shader_parameter("shadow_inset", 0.05)
			shadow_mat.set_shader_parameter("grass_lift", 0.0)
			look.shadow = _deer_band(meshes[meshes.size() - 1], shadow_mat, count, true, stem.capitalize() + "Shadow")
		_deer_looks.append(look)
	# dev: --deer-param=far_light=0,coat_gain=1:1:1 overrides the deer shader's uniforms (A/B from the player's cameras)
	for kv: String in String(Shot.arg("deer-param", "")).split(",", false):
		var p: PackedStringArray = kv.split("=")
		if p.size() != 2:
			continue
		var parts: PackedStringArray = p[1].split(":")
		var v: Variant = float(parts[0]) if parts.size() == 1 else Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
		for look: Dictionary in _deer_looks:
			(look.mat as ShaderMaterial).set_shader_parameter(p[0], v)
	var look_of := {}
	for li in _deer_looks.size():
		look_of[_deer_looks[li].name] = li
	for n in count:
		var scale := _rng.randf_range(0.94, 1.05)
		var li: int = look_of.get(&"doe", 0)
		var width := 1.0
		if n % 5 == 4 and look_of.has(&"fawn"):
			scale = _rng.randf_range(0.66, 0.72)  # (0.6 vanished in the grass)
			li = look_of[&"fawn"]
			width = 0.86  # (a calf is narrow: at full width it read as a capybara from above)
		elif n % 7 == 3 and look_of.has(&"stag"):
			scale = _rng.randf_range(1.08, 1.14)
			li = look_of[&"stag"]
		_deer.append({dir = Vector3.ZERO, heading = Vector3.ZERO, state = &"graze", timer = 0.0, target = Vector3.ZERO, pace = 0.0, delay = 0.0,
			clip = _deer_clips[&"graze"].index, clip_name = &"graze", phase = _rng.randf(), clip_b = _deer_clips[&"graze"].index, phase_b = 0.0, blend = 1.0, blend_time = 0.3,
			coat = _rng.randf(), seed = _rng.randf(), scale = scale, width = width, alive = false, band = 2, look = li, rate = 1.0, xform = Transform3D(),
			herd = n / DEER_HERD_SIZE, appear = 1.0})
	for h in ceili(float(count) / DEER_HERD_SIZE):
		_herds.append({home = Vector3.ZERO, active = false, retry = float(h) * 0.5})


func _deer_band(mesh: Mesh, mat: Material, count: int, shadow_only: bool, node_name: String) -> Dictionary:
	var m := mesh.duplicate() as Mesh
	if m is ArrayMesh:
		(m as ArrayMesh).custom_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 5, 6))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = m
	mm.instance_count = count
	mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if shadow_only else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-2000, -2000, -2000), Vector3(4000, 4000, 4000))
	mmi.visible = false
	add_child(mmi)
	var buf := PackedFloat32Array()
	buf.resize(count * DEER_STRIDE)
	return {mm = mm, mmi = mmi, buf = buf}


## Deer live in small herds on green land. They graze, look up, wander a little, keep to the living ground, and bolt from what frightens them.
func _update_deer(delta: float, focus: Vector3) -> void:
	if _deer_looks.is_empty():
		return
	var seen := 1.0 - smoothstep(120.0, 190.0, camera.altitude)
	_set_deer_visible(seen > 0.01)
	if seen <= 0.01:
		return
	_update_herds(delta, focus)
	for i in _deer.size():
		var d: Dictionary = _deer[i]
		var hi: int = d.herd
		if hi >= 0:
			var h: Dictionary = _herds[hi]
			if not h.active:
				d.alive = false
				continue
			if not d.alive:
				_deer_join_herd(d, h)
		elif not d.alive:
			continue
		d.appear = minf(float(d.appear) + delta * 0.8, 1.0)
		_step_deer(d, delta)
		_advance_clip(d, delta)
		_pose_deer(d)
	_upload_deer()


## premium fauna: herds on the living land the player sees. The first stands in the meadows around the village while the camera is near it; more come as life spreads, around where the camera looks.
## A herd whose home has died moves to living land nearby, or goes (out of sight, its deer walk off through `far`); a herd the camera left far behind comes back to it.
func _update_herds(delta: float, focus: Vector3) -> void:
	var wanted := clampi(2 + int(data.life_fraction * DEER_HERDS_PER_LIFE), 1, mini(DEER_HERDS_MAX, _herds.size()))
	if dev_show_all:
		wanted = _herds.size()
	for hi in _herds.size():
		var h: Dictionary = _herds[hi]
		h.retry = float(h.retry) - delta
		if h.active:
			var home: Vector3 = h.home
			var far: bool = home.angle_to(focus) * data.radius > 170.0
			var dead: bool = not dev_show_all and data.surface_at(home).g < 0.5
			var misplaced := false
			if hi <= 1 and _village_homes.get(hi) != null and home != _village_homes[hi] and h.retry <= 0.0:
				# (placed on the way down, before the camera was near the village: back home as soon as nobody's looking)
				h.retry = 1.0
				var vc: Node3D = _village_of()
				misplaced = vc != null and (vc.get("center") as Vector3).normalized().angle_to(focus) * data.radius < 150.0 and _can_graze(_village_homes[hi]) and not _herd_in_view(hi)
			if far or misplaced:
				h.active = false
				h.retry = 0.0
			elif dead and h.retry <= 0.0:
				h.retry = 3.0
				var moved: Variant = _find_herd_home(hi, home, 70.0)
				if moved != null:
					h.home = moved  # its deer walk there: the leash and _deer_to_idle
				elif not _herd_in_view(hi):
					h.active = false
		if not h.active and hi < wanted and h.retry <= 0.0:
			h.retry = 0.1
			var spot: Variant = _herd_spot(hi, focus)
			if spot != null:
				h.home = spot
				h.active = true
				if Shot.args.has("deer-log"):
					print("fauna: herd %d at %.0f m from the focus, life %.2f, life fraction %.3f, village %.0f m" % [hi, (spot as Vector3).angle_to(focus) * data.radius, data.surface_at(spot).g,
							data.life_fraction, (spot as Vector3).angle_to(_village_of().get("center")) * data.radius if _village_of() else -1.0])


func _herd_spot(hi: int, focus: Vector3) -> Variant:
	var village := _village_of()
	# the first herds: by the village, if the camera is anywhere near it, where the player's pictures of the village will hold them
	if hi <= 1 and village:
		var c: Vector3 = (village.get("center") as Vector3).normalized()
		if c.angle_to(focus) * data.radius < 150.0:
			if not _village_homes.has(hi):
				if hi == 1 and not _village_homes.has(0):
					_herds[hi].retry = 0.0
					return null  # (one scan at a time: the second herd's depends on the first's home)
				_scan_village_home(hi, c, float(village.get("radius_m")))
				if not _village_homes.has(hi):
					_herds[hi].retry = 0.0
					return null  # (still looking: some every frame, so nothing hitches)
			var home: Variant = _village_homes[hi]
			if home != null and _can_graze(home):
				return home
	return _find_herd_home(hi, focus, 110.0)


## One slice of the search over a fixed grid of rings and angles round the village. The best spot is on gentle living ground with room for a herd, in as many of the player's pictures as can be, away from the other herd.
func _scan_village_home(hi: int, c: Vector3, radius: float) -> void:
	if _home_scan.get("hi", -1) != hi:
		_home_scan = {hi = hi, i = 0, best = null, score = -INF, pictures = _deer_pictures(c)}
	var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := c.cross(t)
	var total := DEER_HOME_RINGS.size() * DEER_HOME_ANGLES
	var other: Variant = _village_homes.get(1 - hi)
	var budget := Time.get_ticks_usec() + 1200  # (a slice of a frame: _can_graze is dear. The result doesn't depend on the slicing.)
	while Time.get_ticks_usec() < budget:
		var i: int = _home_scan.i
		if i >= total:
			_village_homes[hi] = _home_scan.best
			if Shot.args.has("deer-log"):
				print("fauna: village home %d: %s, score %.2f" % [hi, str(_home_scan.best), _home_scan.score])
			_home_scan = {}
			return
		_home_scan.i = i + 1
		var ring := DEER_HOME_RINGS[i / DEER_HOME_ANGLES]
		var a := (i % DEER_HOME_ANGLES + 0.37 * (i / DEER_HOME_ANGLES)) * TAU / DEER_HOME_ANGLES
		var dist := ring * radius
		var d := (c + (t * cos(a) + b * sin(a)) * dist / data.radius).normalized()
		if other != null and d.angle_to(other) * data.radius < 26.0:
			continue
		var seen := 0.0
		for pic: Dictionary in _home_scan.pictures:
			var k_other := 1.0
			if other != null and _picture_score(pic, other) > 0.3:
				k_other = 0.35  # the other herd is already in this one: a herd in every picture beats two in one
			seen += float(pic.weight) * k_other * _picture_score(pic, d)
		if seen <= float(_home_scan.score) - 3.0:  # (the dear tests only for spots that can win)
			continue
		if not _can_graze(d):
			continue
		var room := 0
		for n in 8:
			var a2 := n * TAU / 8.0
			if _can_graze((d + (t * cos(a2) + b * sin(a2)) * 7.0 / data.radius).normalized()):
				room += 1
		if room < 3:
			continue
		# (the middle of a meadow beats its rim: the herd spreads ten metres. These lands are steep: few spots have room all round.)
		var score := seen + 0.3 * float(room) + data.surface_at(d).g * 0.4 - 0.5 * ring
		if score > float(_home_scan.score):
			_home_scan.score = score
			_home_scan.best = d


## The player's pictures as cameras: {pos, right, up, fwd, tan_y, weight}. (The camera's own _place in a few lines, at rest.)
func _deer_pictures(village_c: Vector3) -> Array:
	var out: Array = []
	var main := get_parent()
	for row: Array in DEER_PICTURES:
		var f: Vector3 = village_c
		match row[0]:
			&"hero":
				var hero: Variant = main.get("heroine") if main else null
				if hero != null and is_instance_valid(hero):
					f = (hero as Node3D).global_position.normalized()
			&"oasis":
				var o: Variant = main.get("oasis_dir") if main else null
				if o is Vector3 and o != Vector3.ZERO:
					f = (o as Vector3).normalized()
					f = (f + f.cross(Vector3.UP).normalized() * 0.05).normalized()
			&"site":
				var st: Variant = main.get("site_dir") if main else null
				if st is Vector3 and st != Vector3.ZERO:
					f = (st as Vector3).normalized()
				else:
					continue
		var alt: float = row[1]
		var zoom := clampf(inverse_lerp(log(10.0), log(1400.0), log(alt)), 0.0, 1.0)
		var pitch := deg_to_rad(clampf(lerpf(-16.0, -89.5, smoothstep(0.08, 0.95, zoom)) + float(row[2]) * (1.0 - zoom), -89.5, -4.0))
		var basis := PlanetCamera._frame(f, PlanetCamera._geo_north(f), deg_to_rad(float(row[3])))
		var view_dir := (-basis.z * cos(pitch) + basis.y * sin(pitch)).normalized()
		var target := f * (data.radius + data.height_at(f))
		var right := basis.x
		out.append({pos = target - view_dir * alt / maxf(sin(-pitch), 0.05), right = right, up = right.cross(view_dir).normalized(), fwd = view_dir, weight = row[4]})
	return out


## 0 outside a picture, 1 well inside it: not at its rim, not behind the spell bar along the bottom. (A 50 degree lens, 16:9.)
func _picture_score(pic: Dictionary, d: Vector3) -> float:
	var world := d * (data.radius + data.height_at(d))
	var rel := world - (pic.pos as Vector3)
	var z := rel.dot(pic.fwd)
	if z < 2.0:
		return 0.0
	var tan_y := tan(deg_to_rad(25.0))
	var x := rel.dot(pic.right) / (z * tan_y * 16.0 / 9.0)
	var y := rel.dot(pic.up) / (z * tan_y)
	# (the herd spreads ten metres round its home, and strays: its home well inside)
	var in_x := 1.0 - smoothstep(0.35, 0.92, absf(x))
	var in_y := smoothstep(-0.65, -0.05, y) * (1.0 - smoothstep(0.5, 0.85, y))
	# (a nearer herd is a bigger herd)
	return in_x * in_y * clampf(90.0 / z, 0.5, 1.0)


## The best home within `reach` metres of `around`: room for a herd on living, gentle ground, near `around`, not on top of another herd, in the camera's view if it can be.
func _find_herd_home(hi: int, around: Vector3, reach: float) -> Variant:
	var t := around.cross(Vector3.UP if absf(around.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := around.cross(t)
	var best: Variant = null
	var best_score := -INF
	var view := get_viewport().get_camera_3d()
	for k in 32:  # (few per try, and tries often until one lands: a failed search must not hitch a frame)
		var a := _rng.randf() * TAU
		var dist := sqrt(_rng.randf()) * reach
		var d := (around + (t * cos(a) + b * sin(a)) * dist / data.radius).normalized()
		if not _can_graze(d):
			continue
		var room := 0
		for n in 8:
			var a2 := n * TAU / 8.0
			if _can_graze((d + (t * cos(a2) + b * sin(a2)) * 7.0 / data.radius).normalized()):
				room += 1
		if room < 3:
			continue
		var score := float(room) + data.surface_at(d).g * 3.0 - dist / maxf(reach, 1.0) * 3.0
		for o in _herds.size():
			if o != hi and _herds[o].active and d.angle_to(_herds[o].home) * data.radius < 28.0:
				score -= 6.0
		var world := d * (data.radius + data.height_at(d))
		if view and view.is_position_in_frustum(world):
			# where the player's eye is: toward the middle of the picture, not its rim or the spell bar
			var sz := get_viewport().get_visible_rect().size
			var uv := view.unproject_position(world) / maxf(sz.y, 1.0) - Vector2(sz.x / maxf(sz.y, 1.0) * 0.5, 0.48)
			score += 3.0 - 3.0 * clampf(uv.length() / 0.7, 0.0, 1.0)
		if score > best_score:
			best_score = score
			best = d
	return best


func _herd_in_view(hi: int) -> bool:
	var view := get_viewport().get_camera_3d()
	if view == null:
		return false
	for d: Dictionary in _deer:
		if d.alive and d.herd == hi and view.is_position_in_frustum((d.xform as Transform3D).origin):
			return true
	return false


func _deer_join_herd(d: Dictionary, h: Dictionary) -> void:
	var home: Vector3 = h.home
	d.dir = home
	var ht := home.cross(Vector3.UP if absf(home.y) < 0.95 else Vector3.RIGHT).normalized()
	var hb := home.cross(ht)
	for k in 8:
		# (the herd's own rng: the same herd stands the same way each run)
		var a := _herd_rng.randf() * TAU
		var spot := (home + (ht * cos(a) + hb * sin(a)) * (1.5 + _herd_rng.randf() * 8.5) / data.radius).normalized()
		if _can_graze(spot):
			d.dir = spot
			break
	d.heading = (ht * cos(_herd_rng.randf() * TAU) + hb * sin(_herd_rng.randf() * TAU)).normalized()
	d.state = &"graze"
	d.timer = _herd_rng.randf_range(2.0, 14.0)
	d.pace = 0.0
	_deer_play(d, &"graze", 0.0, _herd_rng.randf())
	d.alive = true
	# out of sight it's simply there; in sight it grows in, rather than popping
	var view := get_viewport().get_camera_3d()
	d.appear = 0.0 if view and view.is_position_in_frustum(d.dir * (data.radius + data.height_at(d.dir))) and _deer_seen_a_while() else 1.0


func _deer_seen_a_while() -> bool:
	return not LoadingScreen.visible if LoadingScreen else true


func _village_of() -> Node3D:
	if _village == null or not is_instance_valid(_village):
		var main := get_parent()
		_village = main.get("village") if main else null
	return _village


## Inside the village's heart, or on or next to anything built there.
func _in_village(d: Vector3) -> bool:
	var village := _village_of()
	if village == null:
		return false
	var c: Vector3 = (village.get("center") as Vector3).normalized()
	var radius: float = village.get("radius_m")
	var dist := d.angle_to(c) * data.radius
	if dist > radius * 1.3:
		return false
	if dist < radius * DEER_VILLAGE_CORE:
		return true
	if not village.has_method("local_of") or not village.has_method("_free"):
		return dist < radius * 1.05
	return not bool(village.call("_free", village.call("local_of", d), DEER_BUILDING_GAP, 0.0))


## A place to walk to on a quiet day: nearby, or back toward the herd if it has strayed.
func _deer_wander_target(d: Dictionary) -> Vector3:
	var hi: int = d.herd
	if hi >= 0 and _herds[hi].active:
		var home: Vector3 = _herds[hi].home
		if (d.dir as Vector3).angle_to(home) * data.radius > DEER_LEASH:
			return _near(home, DEER_LEASH * 0.5)
	return _near(d.dir, 6.0)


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
func _can_graze(d: Vector3, running := false) -> bool:
	var h := data.height_at(d)
	if h < 1.0:
		return false
	for k: Array in _keep_out:
		if d.angle_to(k[0]) * data.radius < float(k[1]):
			return false
	# (a frightened deer runs over dead land too, and comes back)
	if not running and not dev_show_all:
		var srf := data.surface_at(d)
		if srf.g < 0.5 or srf.r > 0.3:  # (.r: ash. Plants can stand on ground that's still grey: a deer doesn't graze there)
			return false
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := d.cross(t)
	for off: Vector3 in [t, b, -t, -b]:
		if absf(data.height_at((d + off * 1.2 / data.radius).normalized()) - h) > (1.15 if running else 0.6):  # (0.6: 27 degrees. At 0.42 half the meadow round the village was "too steep" and the herds stood on its rim: --deer-map)
			return false
	return not _in_village(d)  # (last: it's the dear test)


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


## Starts a clip with a cross-fade. A clip already playing just keeps going.
func _deer_play(d: Dictionary, clip: StringName, blend := 0.3, phase := 0.0) -> void:
	if d.clip_name == clip:
		return
	d.clip_b = d.clip
	d.phase_b = d.phase
	d.clip = _deer_clips[clip].index
	d.clip_name = clip
	d.phase = phase
	d.blend = 0.0 if blend > 0.0 else 1.0
	d.blend_time = maxf(blend, 0.001)
	d.rate = 1.0


func _advance_clip(d: Dictionary, delta: float) -> void:
	var c: Dictionary = _deer_clips[d.clip_name]
	var ph: float = d.phase + delta * float(d.rate) / float(c.duration)
	d.phase = minf(ph, 1.0) if c.once else fposmod(ph, 1.0)
	d.blend = minf(float(d.blend) + delta / float(d.blend_time), 1.0)


## The deer's little life: graze (head down) -> rise -> look -> walk or lower -> graze; flee from anything frightening. Travelling clips run at the rate that matches the deer's
## speed, so the feet stay planted: speed = clip speed * scale * pace, rate = pace.
func _step_deer(d: Dictionary, delta: float) -> void:
	if dev_clip != &"":
		_deer_play(d, dev_clip, 0.0, maxf(dev_phase, 0.0) if dev_phase >= 0.0 else _rng.randf())
		d.rate = 0.0 if dev_phase >= 0.0 else 1.0
		if dev_phase >= 0.0:
			d.phase = dev_phase
		d.state = &"dev"
		d.blend = 1.0
		return
	d.timer -= delta
	match d.state:
		&"dev_gait":
			pass
		&"graze":
			if d.timer <= 0.0:
				_deer_play(d, &"head_up", 0.3)
				d.state = &"rise"
				d.timer = float(_deer_clips[&"head_up"].duration) * 0.97
		&"rise":
			if d.timer <= 0.0:
				_deer_to_idle(d)
		&"look":
			_deer_play(d, &"idle", 0.35, _rng.randf())
			if d.timer <= 0.0:
				# (strayed after a fright: it heads home at the next look, or the village's picture stays empty for minutes)
				var strayed: bool = d.herd >= 0 and _herds[d.herd].active and (d.dir as Vector3).angle_to(_herds[d.herd].home) * data.radius > DEER_LEASH
				if strayed or _rng.randf() < 0.42:
					_deer_start_walk(d, _deer_wander_target(d))  # (the leash: a straight _near walked the herd out of the picture within a minute)
				else:
					_deer_play(d, &"head_down", 0.3)
					d.state = &"lower"
					d.timer = float(_deer_clips[&"head_down"].duration) * 0.97
		&"lower":
			if d.timer <= 0.0:
				_deer_play(d, &"graze", 0.25, _rng.randf())
				d.state = &"graze"
				d.timer = _rng.randf_range(6.0, 18.0)
		&"walk":
			_deer_travel(d, delta, &"walk", 0.9, 1.5, false)
			if d.timer <= 0.0 or _arrived(d):
				_deer_to_idle(d)
		&"flee":
			if d.delay > 0.0:
				d.delay -= delta
				return
			_deer_travel(d, delta, &"flee", 1.0, 3.0, true)
			if d.timer <= 0.0 or _arrived(d):
				# it slows to a walk, then stops to look back
				_deer_start_walk(d, _deer_wander_target(d))
				d.timer = 3.0
				d.pace = minf(d.pace, 1.0)


func _deer_to_idle(d: Dictionary) -> void:
	d.state = &"look"
	d.timer = _rng.randf_range(2.0, 6.0)
	d.pace = 0.0
	# on dead land after a fright: straight back to the living
	if not dev_show_all and data.surface_at(d.dir).g < 0.5:
		var home: Variant = _herds[d.herd].home if d.herd >= 0 and _herds[d.herd].active and data.surface_at(_herds[d.herd].home).g >= 0.5 else _find_pasture(d.dir)
		if home != null:
			_deer_start_walk(d, home)
			d.timer = 30.0


func _deer_start_walk(d: Dictionary, target: Vector3) -> void:
	d.state = &"walk"
	d.target = target
	d.timer = _rng.randf_range(4.0, 9.0)
	_deer_play(d, &"walk", 0.35, _rng.randf())


func _arrived(d: Dictionary) -> bool:
	var here: Vector3 = d.dir
	var target: Vector3 = d.target
	return (target - here * here.dot(target)).length() < 1.5 / data.radius


## Moves along the heading toward the target at the clip's own speed. ramp: how fast the pace builds.
func _deer_travel(d: Dictionary, delta: float, clip: StringName, pace: float, ramp: float, running: bool) -> void:
	var here: Vector3 = d.dir
	var target: Vector3 = d.target
	var to := target - here * here.dot(target)
	if to.length() < 1e-5:
		return
	var head: Vector3 = d.heading
	head = (head - here * here.dot(head)).normalized()
	head = head.slerp(to.normalized(), 1.0 - exp(-delta * (3.2 if running else 1.6))).normalized()
	d.heading = head
	d.pace = move_toward(float(d.pace), pace, delta * ramp)
	d.rate = d.pace
	var speed: float = float(_deer_clips[clip].speed) * float(d.scale) * float(d.pace)
	var next := (here + head * speed * delta / data.radius).normalized()
	# (a frightened deer standing on a bad spot may still leave it, or it would gallop on the spot)
	var stranded: bool = not running and not _can_graze(here)
	if _can_graze(next, running) or (running and data.height_at(next) >= 1.0 and not _can_graze(here, true)) or (stranded and _can_graze(next, true)):
		# (stranded: a fright left it on ash or a slope it wouldn't graze. Walking home over that ground must be allowed: it was blocked, went to idle, was sent home again the same frame, and trod on the spot for good)
		d.dir = next
		d.stuck = 0.0
	elif running:
		# (blocked for a moment it slows and turns; blocked for longer it stops and looks. It must never gallop on the spot.)
		d.stuck = float(d.get("stuck", 0.0)) + delta
		if d.stuck > 0.45:
			d.stuck = 0.0
			_deer_to_idle(d)
			return
		# a ledge or the water ahead: the nearest way round, on its own side; no way out: it stops and looks
		var side := 1.0 if float(d.seed) > 0.5 else -1.0
		var way: Variant = null
		for deg: float in [35.0, -35.0, 70.0, -70.0, 105.0, -105.0, 140.0, -140.0]:
			var h2: Vector3 = head.rotated(here, deg_to_rad(deg * side))
			if _can_graze((here + h2 * 1.6 / data.radius).normalized(), true):
				way = h2
				break
		if way == null:
			_deer_to_idle(d)
			return
		d.heading = (way as Vector3)
		d.target = (here + (way as Vector3) * 30.0 / data.radius).normalized()
		d.pace = maxf(float(d.pace) - delta * 3.0, 0.35)
	elif stranded:
		# a ledge on the way home: it turns along it
		d.heading = head.rotated(here, 1.1 if float(d.seed) > 0.5 else -1.1)
		d.target = (here + (d.heading as Vector3) * 8.0 / data.radius).normalized()
	else:
		_deer_to_idle(d)


## The way out nearest to `want` with the longest clear run: a deer bolts along open ground, it doesn't run at a ledge or a house and tread there.
func _clear_way(here: Vector3, want: Vector3) -> Vector3:
	var best := want
	var best_score := -INF
	for k in 9:
		var deg := (k + 1) / 2 * 40.0 * (1.0 if k % 2 == 0 else -1.0)
		var h := want.rotated(here, deg_to_rad(deg))
		var run := 0.0
		var green := 0.0
		for m: float in [3.0, 7.0, 12.0, 18.0, 25.0]:
			var q := (here + h * m / data.radius).normalized()
			if not _can_graze(q, true):
				break
			run = m
			if _can_graze(q):
				green = m  # (it would rather run over the meadow than out onto the ash)
		var score := run + green * 1.2 - absf(deg) * 0.06
		if score > best_score:
			best_score = score
			best = h
	return best


## Frightens the deer around a place: they bolt away from it, each in its own moment (spells, Liora).
func startle(from: Vector3, radius_m: float) -> void:
	for d: Dictionary in _deer:
		if not d.alive or d.state == &"flee":
			continue
		var dist: float = (d.dir as Vector3).angle_to(from) * data.radius
		if dist > radius_m:
			continue
		var here: Vector3 = d.dir
		var away := here - from
		away = away - here * here.dot(away)
		if away.length() < 1e-4:
			away = _tangent(here)
		away = _clear_way(here, away.normalized().rotated(here, _rng.randf_range(-0.5, 0.5)))
		d.state = &"flee"
		d.heading = (d.heading as Vector3).slerp(away, 0.5).normalized()
		d.target = (here + away * _rng.randf_range(35.0, 55.0) / data.radius).normalized()
		d.timer = _rng.randf_range(4.0, 7.0)
		d.delay = _rng.randf_range(0.0, 0.3)
		d.pace = maxf(float(d.pace) * 0.2, 0.25)
		d.rate = d.pace
		_deer_play(d, &"flee", 0.22, _rng.randf())
		d.rate = d.pace


## What frightens deer: Liora close by, and the big spells.
func _link_fright(delta: float) -> void:
	var main := get_parent()
	if main == null or _deer.is_empty() or dev_clip != &"":
		return
	if not _linked_caster:
		var caster: Object = main.get("caster")
		if caster and caster.has_signal("cast"):
			caster.connect("cast", _on_cast)
			_linked_caster = true
	_hero_clock -= delta
	if _hero_clock > 0.0:
		return
	_hero_clock = 0.25
	var hero: Node3D = main.get("heroine")
	if hero:
		# (only when she truly runs: the walking reach was 16 m as well, and her stroll about the village kept the herd in flight)
		var running: bool = hero.has_method("is_running") and bool(hero.call("is_running"))
		startle(hero.global_position.normalized(), DEER_SHY_RUNNING if running else DEER_SHY)


func _on_cast(id: StringName, pos: Vector3) -> void:
	var r: float = DEER_FRIGHT.get(id, DEER_FRIGHT_ANY)
	if r > 0.0:
		startle(pos.normalized(), r)


func _pose_deer(d: Dictionary) -> void:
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
	var up := (dir - head * clampf((hf - h0) / 0.8, -0.42, 0.42) - side * clampf((hs - h0) / 0.5, -0.42, 0.42)).normalized()
	var fwd := (head - up * up.dot(head)).normalized()
	var basis := Basis.looking_at(fwd, up)
	var s := float(d.scale) * smoothstep(0.0, 1.0, float(d.appear))
	d.xform = Transform3D(Basis(basis.x * s * float(d.width), basis.y * s, basis.z * s), dir * (r + h0 - 0.02))


func _set_deer_visible(on: bool) -> void:
	if on == _deer_seen:
		return
	_deer_seen = on
	for look: Dictionary in _deer_looks:
		for band: Dictionary in look.bands:
			(band.mmi as Node3D).visible = on
		if not look.shadow.is_empty():
			(look.shadow.mmi as Node3D).visible = on


static func _write_deer(buf: PackedFloat32Array, o: int, d: Dictionary) -> void:
	var t: Transform3D = d.xform
	var b := t.basis
	var p := t.origin
	buf[o] = b.x.x
	buf[o + 1] = b.y.x
	buf[o + 2] = b.z.x
	buf[o + 3] = p.x
	buf[o + 4] = b.x.y
	buf[o + 5] = b.y.y
	buf[o + 6] = b.z.y
	buf[o + 7] = p.y
	buf[o + 8] = b.x.z
	buf[o + 9] = b.y.z
	buf[o + 10] = b.z.z
	buf[o + 11] = p.z
	buf[o + 12] = d.coat
	buf[o + 13] = d.seed
	buf[o + 14] = 0.0
	buf[o + 15] = 1.0
	buf[o + 16] = float(d.clip) + 32.0 * float(d.clip_b)
	buf[o + 17] = d.phase
	buf[o + 18] = d.phase_b
	buf[o + 19] = d.blend


## Every frame: which band each deer is in, and their buffers. A handful of deer, so this is cheap.
func _upload_deer() -> void:
	var cam_pos: Vector3 = camera.global_position
	var view := get_viewport().get_camera_3d()
	if view:
		cam_pos = view.global_position
	var q := clampi(GameSettings.quality, 0, 3)
	var near_d: float = DEER_NEAR[q]
	var far_d: float = DEER_FAR[q]
	for li in _deer_looks.size():
		var look: Dictionary = _deer_looks[li]
		var counts := [0, 0, 0]
		var shadows := 0
		var has_shadow: bool = not look.shadow.is_empty()
		for d: Dictionary in _deer:
			if not d.alive or d.look != li:
				continue
			var dist := (d.xform as Transform3D).origin.distance_to(cam_pos)
			# (a little hysteresis, so nobody flickers between two versions)
			var band := 0
			if dist > near_d + (1.5 if d.band == 0 else -1.5):
				band = 1
			if dist > far_d + (1.5 if d.band <= 1 else -1.5):
				band = 2
			d.band = band
			var buf: PackedFloat32Array = look.bands[band].buf
			_write_deer(buf, counts[band] * DEER_STRIDE, d)
			look.bands[band].buf = buf
			counts[band] += 1
			if has_shadow:
				var sb: PackedFloat32Array = look.shadow.buf
				_write_deer(sb, shadows * DEER_STRIDE, d)
				look.shadow.buf = sb
				shadows += 1
		for k in 3:
			var bd: Dictionary = look.bands[k]
			(bd.mm as MultiMesh).visible_instance_count = counts[k]
			if counts[k] > 0:
				RenderingServer.multimesh_set_buffer((bd.mm as MultiMesh).get_rid(), bd.buf)
		if has_shadow:
			(look.shadow.mm as MultiMesh).visible_instance_count = shadows
			if shadows > 0:
				RenderingServer.multimesh_set_buffer((look.shadow.mm as MultiMesh).get_rid(), look.shadow.buf)
		(look.mat as ShaderMaterial).set_shader_parameter("view_origin", cam_pos)
		if has_shadow:
			(look.shadow.mmi.material_override as ShaderMaterial).set_shader_parameter("view_origin", cam_pos)


## Behind the loading screen: draws what is hidden until its land lives, so its first sight doesn't compile on the spot.
func warm_draw(on: bool) -> void:
	for kind in _small:
		(_small[kind].node as Node3D).visible = on
	if not _deer_looks.is_empty():
		_set_deer_visible(on)
		for look: Dictionary in _deer_looks:
			# (one of each band with something to draw, so their pipelines compile now)
			for band: Dictionary in look.bands:
				(band.mm as MultiMesh).visible_instance_count = 1 if on else 0
			if not look.shadow.is_empty():
				(look.shadow.mm as MultiMesh).visible_instance_count = 1 if on else 0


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
	for h: Dictionary in _herds:
		h.retry = 0.0
	for k in 4:
		_update_deer(0.016, camera.focus)
