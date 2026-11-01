class_name Scatter
extends Node3D
## Places vegetation, rocks and ash crystals over the planet and keeps them in step with the living
## world. The sphere is split into PlanetData's REGIONS x REGIONS tiles per cube face. Each kind keeps
## one MultiMesh per tile, or per quarter or sixteenth of a tile for small kinds with short view ranges
## (so their visibility ranges cull finely and their updates stay small). Assets come from
## assets/models/catalog.json: each entry's scene holds a MeshInstance3D with final materials.
##
## Stable placement: a tile is CELLS x CELLS cells (8 x 8 texels, about 10 m). Every (tile, kind, cell)
## has a fixed list of candidate spots. Candidate j's randoms all come from its own stream: one hash of
## (tile, kind, cell, j) gives its position and gate, and seeds the draws for its yaw, scale and
## variation, so whether one spot grows never moves another. A spot
## grows while the ecology rules (see "Ecology") beat its fixed gate, so unchanged ground keeps the
## same instances. Candidates are generated lazily, for cells where the kind could grow at all.
##
## Living world: refresh_regions() (connected to PlanetData.refreshed) re-evaluates tiles against the
## CPU copy, only in cells whose averaged surface or height changed (the averages come from natively
## box-filtered images, so an unchanged tile costs a fraction of a millisecond). Spots that start to qualify are born
## and grow in; spots that stop qualifying wither and are dropped once withered; plants that stay keep
## their transform and birth time, follow the ground when it moves and lose their ash dusting when the
## ash washes away. The work is queued and done in _process within `budget_ms` per frame.
##
## Per-instance custom data (INSTANCE_CUSTOM), read by foliage, bark, crystal and rock.gdshader:
##   x = growth seconds (integer part) + variation seed (fraction)
##   y = ash dusting (0 = clean)
##   z = birth time in world_time seconds (0 = always grown)
##   w = time withering started, in world_time seconds (0 = alive)

const CATALOG := "res://assets/models/catalog.json"
const REGIONS := PlanetData.REGIONS
## Cells per tile side (FACE_SIZE / REGIONS / CELLS = 8 texels per cell).
const CELLS := 16
const CELL_COUNT := CELLS * CELLS
## Catalog entries left out of the world (the stacked-slab cliff read as a pile of books).
const SKIP: Array[String] = ["rock_cliff"]
## Ground below this height (m) is sea or beach: nothing grows there.
const LAND := 0.6
## Seconds a withering plant takes to vanish (WITHER_SECONDS in the shaders), plus a margin.
const WITHER_SECONDS := 8.0
## A spot is born when its chance beats its gate and lives on while the chance stays above
## gate - HYSTERESIS, so values hovering at a threshold don't make plants flicker.
const HYSTERESIS := 0.08
## Cells with pending births or withering plants are looked at again this often (seconds).
const HOT_INTERVAL := 1.5
## Cell averages that differ by less than this (bytes / meters) count as unchanged.
const HEIGHT_EPSILON := 0.05
## Kept plants follow the ground when it moved more than this (m).
const REFIT_EPSILON := 0.03
## The `world_time` global shader uniform (seconds), see `time`.
const TIME_GLOBAL := &"world_time"

enum Role { GROUND, BUSH, TREE, STILLED, CRYSTAL, ROCK }

## Growth seconds (min, max) per role, and the random delay before a newborn starts growing.
const GROW_SECONDS := {
	Role.GROUND: [3.0, 5.0], Role.BUSH: [9.0, 12.0], Role.TREE: [20.0, 25.0],
	Role.STILLED: [10.0, 14.0], Role.CRYSTAL: [5.0, 9.0], Role.ROCK: [2.0, 3.0],
}
const BIRTH_SPREAD := {
	Role.GROUND: 2.5, Role.BUSH: 3.0, Role.TREE: 2.0, Role.STILLED: 5.0, Role.CRYSTAL: 4.0, Role.ROCK: 1.5,
}

var data: PlanetData
## Multiplies every kind's density_hint (instances per square meter in catalog.json). Set before setup.
var density_scale := 1.0
## Time spent per frame on queued refresh work (ms).
var budget_ms := 2.0
## The world clock for growth and withering (seconds). It starts at 1 (birth time 0 means "always
## grown"), runs with the scene tree (stops while paused, follows Engine.time_scale) and is published
## every frame as the `world_time` global shader uniform. Shader TIME isn't used because it can't be set
## and wraps (rendering/limits/time/time_rollover_secs).
var time := 1.0
## Set false to drive `time` by hand (tests, screenshots).
var clock_running := true
## Counters for the last refresh pass (debugging and timings).
var stats := {}

var _kinds: Array[Kind] = []
var _tiles := {}  # Vector3i -> Tile
var _queue: Array[Tile] = []
var _hot := {}  # Tile -> time it is due again
var _version := 0  # bumped by every refresh: tiles last looked at before it re-read their averages
var _instant := false  # setup: everything appears fully grown, no sustain or wither
var _rng := RandomNumberGenerator.new()
var _placed_h := 0.0
static var _time_global_added := false


## Static description of one catalog kind, including its ecology tables.
class Kind:
	var index: int
	var id: String
	var mesh: Mesh
	var local: Transform3D
	var has_local: bool
	var shadow: int
	var role: Role
	var height: float
	var radius: float
	var density: float
	var slope_max: float
	var view_range: float
	var chunks: int  # MultiMeshes per tile side
	var scale_min: float
	var scale_max: float
	var follow_slope: bool
	var grow_min: float
	var grow_max: float
	var spread: float
	var sustain: float
	var life_lo: float
	var life_hi: float
	## Dusting = clamp(ash * dust_ash - life * dust_life, 0, 1).
	var dust_ash: float
	var dust_life: float
	## Chance factor per channel byte (0..255): see Scatter._factor.
	var f_ash := PackedFloat32Array()
	var f_life := PackedFloat32Array()
	var f_crystal := PackedFloat32Array()
	var f_basalt := PackedFloat32Array()


## One kind on one tile: its candidates (generated per cell) and its chunks of live instances.
class Slot:
	var kind: Kind
	var base: int  # random stream base for (tile, kind)
	var chunks: Array = []  # Chunk or null, kind.chunks^2
	var cell_start := PackedInt32Array()  # first candidate per cell, -1 = not generated yet
	var cell_count := PackedInt32Array()
	# Per candidate.
	var texel := PackedInt32Array()  # y * FACE_SIZE + x on the tile's face
	var gate := PackedFloat32Array()  # fixed random threshold 0..1
	var inst := PackedInt32Array()  # instance index in its cell's chunk, -1 = none
	var geo := PackedByteArray()  # 0 = unknown, 1 = ground was unsuitable (cleared when it moves)
	var pend := PackedFloat32Array()  # sustain kinds: time the spot may be born (0 = not pending)

	func count() -> int:
		var n := 0
		for ch in chunks:
			if ch:
				n += (ch as Chunk).cand.size()
		return n


## The instances of one kind in a square of cells, drawn by one MultiMesh.
class Chunk:
	var mmi: MultiMeshInstance3D
	# Per instance: 16 floats in MultiMesh buffer layout (3 transform rows, then custom data).
	var buf := PackedFloat32Array()
	var cand := PackedInt32Array()  # instance -> candidate
	var ground := PackedFloat32Array()  # ground height the instance stands on
	var dirty := false


class Tile:
	var key: Vector3i
	var face: int
	var rx: int
	var ry: int
	var s0: float
	var t0: float
	var cell_st: float  # cell size in face (s, t) units
	var cell_area: float  # m^2
	var axis_s: Vector3  # the face's s and t directions (unit, before projection onto the sphere)
	var axis_t: Vector3
	var slots: Array = []  # Slot or null, per kind index
	var sig := PackedByteArray()  # per cell: averaged ash, life, crystal, basalt (bytes)
	var hsig := PackedFloat32Array()  # per cell: averaged height when last acted on
	var hot := PackedInt32Array()  # per cell: kinds (bit 1 << index) with pending births or withering plants
	var seen := false
	var cursor := 0
	var again := false
	# The current pass: the tile's cell averages (surface RGBA8, heights as float bytes, surface2 RGBA8),
	# and whether they are identical to the last pass's (then only hot cells are visited).
	var version := -1
	var block := PackedByteArray()
	var hblock := PackedByteArray()
	var bblock := PackedByteArray()
	var quick := false
	var flushing := false


## Areas kept free of vegetation (villages, sacred sites): one byte per texel per face, 1 = keep clear.
var _exclusion: Array[PackedByteArray] = []


## Keeps a disc of ground clear of vegetation (and clears what grows there now). Cheap to call many
## times in a row: the mask is set at once, and the touched tiles are refreshed together once, at the end
## of the frame (or call flush_exclusions() to do it right away).
func add_exclusion(dir: Vector3, radius_m: float) -> void:
	var n := PlanetData.FACE_SIZE
	if _exclusion.is_empty():
		for f in 6:
			var b := PackedByteArray()
			b.resize(n * n)
			_exclusion.append(b)
	var center := dir.normalized()
	var ang := radius_m / data.radius
	# Half the texel spacing at a face's centre: texels near face edges are smaller, and a coarser
	# walk would leave holes in the mask there.
	var texel := PI * 0.25 / n
	var steps := int(ceil(ang / texel)) + 1
	var t := center.cross(Vector3.UP if absf(center.y) < 0.95 else Vector3.RIGHT).normalized()
	var b2 := center.cross(t)
	var cos_ang := cos(ang)
	for j in range(-steps, steps + 1):
		for i in range(-steps, steps + 1):
			var d := (center + (t * i + b2 * j) * texel).normalized()
			if d.dot(center) < cos_ang:
				continue
			var f := PlanetData.face_st(d)
			_exclusion[int(f.x)][clampi(int(f.z * n), 0, n - 1) * n + clampi(int(f.y * n), 0, n - 1)] = 1
	_pending_exclusion[PlanetData.region_of(center)] = true
	for k in 4:
		var edge := (center + (t * cos(k * PI * 0.5) + b2 * sin(k * PI * 0.5)) * ang).normalized()
		_pending_exclusion[PlanetData.region_of(edge)] = true
	if not _exclusion_flush_queued:
		_exclusion_flush_queued = true
		flush_exclusions.call_deferred()


## Refreshes the tiles touched by add_exclusion() since the last flush.
func flush_exclusions() -> void:
	_exclusion_flush_queued = false
	if _pending_exclusion.is_empty():
		return
	var regions := _pending_exclusion.keys()
	_pending_exclusion.clear()
	# A tile whose ground didn't change takes a quick path that never looks at the mask: make it look.
	for key in regions:
		var tile = _tiles.get(key)
		if tile:
			tile.seen = false
	refresh_regions(regions, true)


var _pending_exclusion := {}
var _exclusion_flush_queued := false


func setup(planet_data: PlanetData) -> void:
	data = planet_data
	ensure_time_global()
	if not FileAccess.file_exists(CATALOG):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if typeof(parsed) != TYPE_ARRAY:
		push_warning("scatter: catalog.json is not an array")
		return
	for entry in parsed:
		if String(entry.get("id", "")) in SKIP:
			continue
		var kind := _load_kind(entry)
		if kind:
			kind.index = _kinds.size()
			_kinds.append(kind)
	var t := Time.get_ticks_msec()
	for face in 6:
		for ry in REGIONS:
			for rx in REGIONS:
				var tile := _make_tile(Vector3i(face, rx, ry))
				_tiles[tile.key] = tile
	# The world as generated simply exists: everything fully grown.
	_instant = true
	for key in _tiles:
		_run_tile(_tiles[key], 0)
	_instant = false
	print("scatter: %d instances of %d kinds in %d ms" % [instance_count(), _kinds.size(), Time.get_ticks_msec() - t])
	data.refreshed.connect(refresh_regions)


## Registers the `world_time` global shader uniform when project.godot doesn't declare it (it must exist
## before any vegetation material compiles).
static func ensure_time_global() -> void:
	if not _time_global_added and not ProjectSettings.has_setting("shader_globals/" + TIME_GLOBAL):
		RenderingServer.global_shader_parameter_add(TIME_GLOBAL, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
		_time_global_added = true


## Re-evaluates these tiles (Vector3i(face, rx, ry)) against PlanetData's current CPU copy. The work is
## queued and done over the next frames (budget_ms per frame); `immediate` does it all now.
func refresh_regions(regions: Array, immediate := false) -> void:
	_version += 1
	for r in regions:
		var tile: Tile = _tiles.get(r)
		if tile:
			_enqueue(tile)
	if immediate:
		process_queue(INF)


## Works through queued tiles for up to `ms` milliseconds. Returns true when the queue is empty.
func process_queue(ms: float) -> bool:
	var deadline := Time.get_ticks_usec() + (int(ms * 1000.0) if ms < 1e9 else 1 << 60)
	while not _queue.is_empty():
		var tile: Tile = _queue[0]
		if not _run_tile(tile, deadline):
			return false
		_queue.pop_front()
		if tile.again:
			tile.again = false
			_queue.append(tile)
		if Time.get_ticks_usec() > deadline:
			break
	return _queue.is_empty()


func is_idle() -> bool:
	return _queue.is_empty()


func instance_count() -> int:
	var n := 0
	for key in _tiles:
		for slot in _tiles[key].slots:
			if slot:
				n += (slot as Slot).count()
	return n


func _ready() -> void:
	ensure_time_global()


func _process(delta: float) -> void:
	if clock_running:
		time += delta
	update(budget_ms)


## Publishes `time` to the shaders, re-queues tiles whose pending births or withering plants are due,
## and works the queue for up to `ms` milliseconds. Called every frame; tests that drive `time` by
## hand can call it directly.
func update(ms: float) -> void:
	RenderingServer.global_shader_parameter_set(TIME_GLOBAL, time)
	if data == null:
		return
	for tile in _hot.keys():
		if _hot[tile] <= time:
			_hot.erase(tile)
			_enqueue(tile)
	if not _queue.is_empty():
		process_queue(ms)


func _enqueue(tile: Tile) -> void:
	if tile in _queue:
		# Already queued: if it is part-way through, go over it once more afterwards.
		tile.again = tile.again or (tile.cursor > 0 and _queue[0] == tile)
		return
	_queue.append(tile)


# --- Ecology -------------------------------------------------------------------------------------
# Whether a kind may grow at a spot is the product of one factor per surface channel, each a function
# of that channel alone (so each becomes a 256-entry table per kind, see _build_tables). A spot grows
# while the product beats its fixed random gate, so as life rises more spots of a kind qualify, and
# always the same ones. Channels: PlanetData.surface (ash, life, crystals) and surface2.r (basalt,
# which reads 0 until PlanetData exposes it, see _surface2).
#
#   life     GROUND cover comes first, at low life (grass from 0.06, flowers from 0.2, ferns from 0.28).
#            BUSHes need 0.4 and up. TREEs need high life (0.55 to 0.9), sustained: a spot must keep
#            qualifying for `sustain` seconds (about 12) before a tree is born. STILLED (petrified)
#            trees and CRYSTALs die back where life returns. ROCKs: half the spots, regardless.
#   ash      Bloom kinds give way on deep ash (none above 0.92). STILLED trees and CRYSTALs need it deep.
#   crystal  CRYSTALs follow the crystal channel.
#   basalt   Fresh lava rock: no TREEs or BUSHes until it has weathered below about 0.1; GROUND cover
#            only at its edges (below 0.5).
#   land     Everything needs ground above LAND and slopes up to the kind's slope_max; big ROCKs keep
#            to steep ground (see _place).

const CH_ASH := 0
const CH_LIFE := 1
const CH_CRYSTAL := 2
const CH_BASALT := 3

## Life ramps (first spots, all spots) for kinds that differ from their role's default.
const LIFE_RAMP := {
	"bloom_grass": [0.06, 0.35],
	"bloom_flowers": [0.2, 0.6],
	"bloom_ferns": [0.28, 0.7],
	"bloom_bush_wide": [0.38, 0.75],
}
const ROLE_LIFE_RAMP := {Role.GROUND: [0.1, 0.45], Role.BUSH: [0.42, 0.8], Role.TREE: [0.55, 0.9]}
const ROLE_SUSTAIN := {Role.BUSH: 4.0, Role.TREE: 12.0}


static func _factor(k: Kind, channel: int, x: float) -> float:
	var bloom := k.role == Role.GROUND or k.role == Role.BUSH or k.role == Role.TREE
	match channel:
		CH_LIFE:
			if bloom:
				return smoothstep(k.life_lo, k.life_hi, x)
			if k.role == Role.STILLED or k.role == Role.CRYSTAL:
				return 1.0 - smoothstep(0.05, 0.3, x)
			return 0.5  # ROCK
		CH_ASH:
			if bloom:
				return 1.0 - smoothstep(0.6, 0.92, x)
			if k.role == Role.STILLED:
				return smoothstep(0.75, 0.95, x) * 0.35
			if k.role == Role.CRYSTAL:
				return smoothstep(0.55, 0.85, x)
		CH_CRYSTAL:
			if k.role == Role.CRYSTAL:
				return smoothstep(0.2, 0.7, x) * 0.9
		CH_BASALT:
			if k.role == Role.GROUND:
				return 1.0 - smoothstep(0.3, 0.5, x)
			if k.role == Role.BUSH or k.role == Role.TREE:
				return 1.0 - smoothstep(0.04, 0.1, x)
			if k.role == Role.STILLED or k.role == Role.CRYSTAL:
				return 1.0 - smoothstep(0.1, 0.3, x)
	return 1.0


## Which roles could grow anywhere in a cell with these averages (bit 1 << role)? This only decides
## whether to generate a cell's candidates; once generated they are always evaluated.
static func _may_grow(ash: int, life: int, crystal: int, h: float) -> int:
	if h < -4.0:
		return 0
	var mask := 1 << Role.ROCK
	if life >= 1:
		mask |= (1 << Role.GROUND) | (1 << Role.BUSH) | (1 << Role.TREE)
	if ash >= 150 and life < 80:
		mask |= 1 << Role.STILLED
	if crystal >= 1 and ash >= 120:
		mask |= 1 << Role.CRYSTAL
	return mask


static func _build_tables(k: Kind) -> void:
	k.f_ash.resize(256)
	k.f_life.resize(256)
	k.f_crystal.resize(256)
	k.f_basalt.resize(256)
	for v in 256:
		var x := v / 255.0
		k.f_ash[v] = _factor(k, CH_ASH, x)
		k.f_life[v] = _factor(k, CH_LIFE, x)
		k.f_crystal[v] = _factor(k, CH_CRYSTAL, x)
		k.f_basalt[v] = _factor(k, CH_BASALT, x)


# --- Kinds ---------------------------------------------------------------------------------------

func _load_kind(entry: Dictionary) -> Kind:
	var scene_path := String(entry.get("scene", ""))
	if not ResourceLoader.exists(scene_path):
		push_warning("scatter: missing scene " + scene_path)
		return null
	var root := (load(scene_path) as PackedScene).instantiate()
	var mi := _find_mesh(root)
	if mi == null:
		root.free()
		return null
	# MultiMeshInstance3D has no per-surface overrides: bake the active materials into a mesh copy.
	var baked: Mesh = mi.mesh.duplicate()
	for i in baked.get_surface_count():
		var mat := mi.get_active_material(i)
		if mat:
			baked.surface_set_material(i, mat)
	# Bake the node's local transform (scale, offset) so instances can use plain transforms.
	var local := Transform3D.IDENTITY
	var n: Node = mi
	while n != root and n is Node3D:
		local = (n as Node3D).transform * local
		n = n.get_parent()
	if root is Node3D and mi != root:
		local = (root as Node3D).transform * local
	var k := Kind.new()
	k.mesh = baked
	k.local = local
	k.has_local = not local.is_equal_approx(Transform3D.IDENTITY)
	k.shadow = mi.cast_shadow
	root.free()
	k.id = String(entry.get("id", scene_path.get_file()))
	var category := String(entry.get("category", "bloom"))
	k.height = float(entry.get("height_m", 2.0))
	k.radius = float(entry.get("radius_m", 1.0))
	k.density = float(entry.get("density_hint", 1.0))
	k.slope_max = deg_to_rad(float(entry.get("slope_max_deg", 30.0)))
	# Small things fade out sooner than big ones.
	k.view_range = clampf(k.height * 45.0, 80.0, 650.0)
	# A tile is about 157 m across: split short-range kinds so each MultiMesh is culled on its own.
	k.chunks = 4 if k.view_range < 100.0 else 2 if k.view_range < 250.0 else 1
	# Scale range from the notes ("Scale 0.75-1.0"), else a default.
	k.scale_min = 0.8
	k.scale_max = 1.15
	var re := RegEx.create_from_string("Scale ([0-9.]+)\\s*-\\s*([0-9.]+)")
	var m := re.search(String(entry.get("notes", "")))
	if m:
		k.scale_min = float(m.get_string(1))
		k.scale_max = float(m.get_string(2))
	if k.height < 1.0:
		k.shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Trees and crystals stand upright; rocks, bushes and ground cover follow the slope.
	k.follow_slope = category == "rock" or k.height < 2.5
	match category:
		"rock":
			k.role = Role.ROCK
		"ash":
			k.role = Role.CRYSTAL if k.id.contains("crystal") else Role.STILLED
		_:
			k.role = Role.TREE if k.height >= 5.0 else Role.BUSH if k.height >= 1.2 else Role.GROUND
	var ramp: Array = LIFE_RAMP.get(k.id, ROLE_LIFE_RAMP.get(k.role, [0.0, 1.0]))
	k.life_lo = ramp[0]
	k.life_hi = ramp[1]
	k.sustain = ROLE_SUSTAIN.get(k.role, 0.0)
	k.grow_min = GROW_SECONDS[k.role][0]
	k.grow_max = GROW_SECONDS[k.role][1]
	k.spread = BIRTH_SPREAD[k.role]
	match k.role:
		Role.ROCK:
			k.dust_ash = 1.0
		Role.GROUND, Role.BUSH, Role.TREE:
			k.dust_ash = 1.3
			k.dust_life = 0.4
	_build_tables(k)
	return k


static func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		return n
	for c in n.get_children():
		var found := _find_mesh(c)
		if found:
			return found
	return null


# --- Tiles ---------------------------------------------------------------------------------------

func _make_tile(key: Vector3i) -> Tile:
	var tile := Tile.new()
	tile.key = key
	tile.face = key.x
	tile.rx = key.y
	tile.ry = key.z
	var size := 1.0 / REGIONS
	tile.s0 = key.y * size
	tile.t0 = key.z * size
	tile.cell_st = size / CELLS
	tile.axis_s = PlanetData.cube_dir(key.x, 1.0, 0.5) - PlanetData.cube_dir(key.x, 0.5, 0.5)
	tile.axis_t = PlanetData.cube_dir(key.x, 0.5, 1.0) - PlanetData.cube_dir(key.x, 0.5, 0.5)
	# Approximate area of this tile on the sphere (m^2).
	var c00 := PlanetData.cube_dir(key.x, tile.s0, tile.t0).normalized()
	var c11 := PlanetData.cube_dir(key.x, tile.s0 + size, tile.t0 + size).normalized()
	var diag := c00.angle_to(c11) * data.radius
	tile.cell_area = diag * diag * 0.5 / CELL_COUNT
	tile.slots.resize(_kinds.size())
	tile.sig.resize(CELL_COUNT * 4)
	tile.hsig.resize(CELL_COUNT)
	tile.hot.resize(CELL_COUNT)
	return tile


func _new_slot(tile: Tile, k: Kind) -> Slot:
	var slot := Slot.new()
	slot.kind = k
	slot.base = hash([tile.face, tile.rx, tile.ry, k.id, int(data.seed)])
	slot.cell_start.resize(CELL_COUNT)
	slot.cell_start.fill(-1)
	slot.cell_count.resize(CELL_COUNT)
	slot.chunks.resize(k.chunks * k.chunks)
	return slot


## The chunk that holds a cell's instances (created on demand).
static func _chunk(slot: Slot, cell: int) -> Chunk:
	var g := slot.kind.chunks
	var span := CELLS / g
	var i := (cell / CELLS) / span * g + (cell % CELLS) / span
	var ch: Chunk = slot.chunks[i]
	if ch == null:
		ch = Chunk.new()
		slot.chunks[i] = ch
	return ch


## The tile's cell averages: [surface (RGBA8), heights (float32 bytes), surface2 (RGBA8) or empty],
## CELLS x CELLS each, box-filtered natively (one slice of the face rows, Image.get_region, shrink_x2).
func _tile_blocks(tile: Tile) -> Array:
	var n := PlanetData.FACE_SIZE
	var span := n / REGIONS
	var rect := Rect2i(tile.rx * span, 0, span, span)
	var r0 := tile.ry * span * n
	var r1 := r0 + span * n
	var hgt: PackedFloat32Array = data._heights[tile.face]
	var surf := _average(data._surface[tile.face].slice(r0 * 4, r1 * 4), rect, Image.FORMAT_RGBA8)
	var heights := _average(hgt.slice(r0, r1).to_byte_array(), rect, Image.FORMAT_RF)
	var s2 := _surface2(tile.face)
	var basalt := _average(s2.slice(r0 * 4, r1 * 4), rect, Image.FORMAT_RGBA8) if not s2.is_empty() else PackedByteArray()
	return [surf, heights, basalt]


## Averages `rect` of a FACE_SIZE-wide strip of rows down to CELLS x CELLS.
static func _average(rows: PackedByteArray, rect: Rect2i, format: Image.Format) -> PackedByteArray:
	var img := Image.create_from_data(PlanetData.FACE_SIZE, rect.size.y, false, format, rows).get_region(rect)
	while img.get_width() > CELLS:
		img.shrink_x2()
	return img.get_data()


## The surface2 cubemap face (RGBA8, R = basalt) once PlanetData exposes it as
## `surface2_bytes(face) -> PackedByteArray`; empty (basalt 0 everywhere) until then.
func _surface2(face: int) -> PackedByteArray:
	if data.has_method(&"surface2_bytes"):
		return data.call(&"surface2_bytes", face)
	return PackedByteArray()


## Goes over a tile's cells from its cursor until done (true) or past `deadline` (usec, 0 = none).
func _run_tile(tile: Tile, deadline: int) -> bool:
	var face := tile.face
	var t0 := Time.get_ticks_usec()
	if tile.flushing:
		var flushed := _end_pass(tile, deadline)
		stats.usec = stats.get("usec", 0) + Time.get_ticks_usec() - t0
		return flushed
	if tile.cursor == 0:
		_begin_pass(tile)
		if tile.quick and tile.hot.count(0) == CELL_COUNT:
			_end_pass(tile, 0)
			stats.usec = stats.get("usec", 0) + Time.get_ticks_usec() - t0
			return true
	var avg := tile.block
	var avg_h := tile.hblock.to_float32_array()
	var avg_b := tile.bblock
	var surf: PackedByteArray = data._surface[face]
	var hgt: PackedFloat32Array = data._heights[face]
	var s2 := _surface2(face)
	while tile.cursor < CELL_COUNT:
		var cell := tile.cursor
		tile.cursor += 1
		var hot_kinds := tile.hot[cell]
		if tile.quick and hot_kinds == 0:
			continue
		var o := cell * 4
		var ash := avg[o]
		var life := avg[o + 1]
		var crystal := avg[o + 3]
		var basalt := avg_b[o] if not avg_b.is_empty() else 0
		var h := avg_h[cell]
		var moved := tile.seen and absf(h - tile.hsig[cell]) > HEIGHT_EPSILON
		var changed := not tile.seen or moved or ash != tile.sig[o] or life != tile.sig[o + 1] \
				or crystal != tile.sig[o + 2] or basalt != tile.sig[o + 3]
		if not changed and hot_kinds == 0:
			continue
		tile.sig[o] = ash
		tile.sig[o + 1] = life
		tile.sig[o + 2] = crystal
		tile.sig[o + 3] = basalt
		if moved or not tile.seen:
			tile.hsig[cell] = h
		var hot := 0
		var may := _may_grow(ash, life, crystal, h)
		for k in _kinds:
			if not changed and hot_kinds & (1 << k.index) == 0:
				continue  # only the kinds with something due
			var slot: Slot = tile.slots[k.index]
			if slot == null:
				if may & (1 << k.role) == 0:
					continue
				slot = _new_slot(tile, k)
				tile.slots[k.index] = slot
			if slot.cell_start[cell] < 0:
				if may & (1 << k.role) == 0:
					continue
				_generate_cell(tile, slot, cell)
			elif moved:
				var c0 := slot.cell_start[cell]
				for c in range(c0, c0 + slot.cell_count[cell]):
					slot.geo[c] = 0
			if _eval_cell(tile, slot, cell, surf, hgt, s2, moved):
				hot |= 1 << k.index
		tile.hot[cell] = hot
		if deadline > 0 and Time.get_ticks_usec() > deadline:
			stats.usec = stats.get("usec", 0) + Time.get_ticks_usec() - t0
			return false
	var done := _end_pass(tile, deadline)
	stats.usec = stats.get("usec", 0) + Time.get_ticks_usec() - t0
	return done


## Takes the tile's block of cell averages; `quick` when nothing changed since the last pass.
func _begin_pass(tile: Tile) -> void:
	if tile.seen and tile.version == _version:
		tile.quick = true
		return
	var blocks := _tile_blocks(tile)
	var block: PackedByteArray = blocks[0]
	var hblock: PackedByteArray = blocks[1]
	var bblock: PackedByteArray = blocks[2]
	tile.quick = tile.seen and block == tile.block and hblock == tile.hblock and bblock == tile.bblock
	tile.block = block
	tile.hblock = hblock
	tile.bblock = bblock
	tile.version = _version


## Uploads the changed chunks (stopping past `deadline` to resume next time) and schedules the
## tile's hot cells. Returns true when the pass is complete.
func _end_pass(tile: Tile, deadline: int) -> bool:
	tile.flushing = true
	for slot in tile.slots:
		if slot == null:
			continue
		for i in (slot as Slot).chunks.size():
			var ch: Chunk = slot.chunks[i]
			if ch and ch.dirty:
				_flush(tile, slot, i)
				if deadline > 0 and Time.get_ticks_usec() > deadline:
					return false
	tile.flushing = false
	tile.cursor = 0
	tile.seen = true
	if tile.hot.count(0) < CELL_COUNT:
		_hot[tile] = time + HOT_INTERVAL
	else:
		_hot.erase(tile)
	return true


## The candidate's stream: bits 0-9 and 10-19 place it in its cell (s, t), bits 20-31 are its gate,
## and the whole hash seeds the draws in _place.
func _cand_seed(slot: Slot, cell: int, j: int) -> int:
	return hash(slot.base + cell * 65536 + j)


func _generate_cell(tile: Tile, slot: Slot, cell: int) -> void:
	var n := PlanetData.FACE_SIZE
	var k := slot.kind
	var expect := k.density * density_scale * tile.cell_area
	var count := int(expect)
	if (_cand_seed(slot, cell, 65535) & 65535) / 65536.0 < expect - count:
		count += 1
	slot.cell_start[cell] = slot.texel.size()
	slot.cell_count[cell] = count
	var s0 := tile.s0 + (cell % CELLS) * tile.cell_st
	var t0 := tile.t0 + (cell / CELLS) * tile.cell_st
	var cs := tile.cell_st / 1024.0
	var texel := PackedInt32Array()
	var gate := PackedFloat32Array()
	texel.resize(count)
	gate.resize(count)
	for j in count:
		var hsh := _cand_seed(slot, cell, j)
		var s := s0 + (hsh & 1023) * cs
		var t := t0 + ((hsh >> 10) & 1023) * cs
		texel[j] = mini(int(t * n), n - 1) * n + mini(int(s * n), n - 1)
		gate[j] = (hsh >> 20) / 4096.0
	slot.texel.append_array(texel)
	slot.gate.append_array(gate)
	var none := PackedInt32Array()
	none.resize(count)
	none.fill(-1)
	slot.inst.append_array(none)
	var zero := PackedByteArray()
	zero.resize(count)
	slot.geo.append_array(zero)
	if k.sustain > 0.0:
		var pend := PackedFloat32Array()
		pend.resize(count)
		slot.pend.append_array(pend)
	stats.generated = stats.get("generated", 0) + count


## Applies the ecology to one cell's candidates of one kind. Returns true when something there is
## still on its way (a pending birth or a withering plant), so the cell is looked at again soon.
func _eval_cell(tile: Tile, slot: Slot, cell: int, surf: PackedByteArray, hgt: PackedFloat32Array,
		s2: PackedByteArray, moved: bool) -> bool:
	var k := slot.kind
	var c0 := slot.cell_start[cell]
	var ch := _chunk(slot, cell)
	var hot := false
	var sustain := k.sustain > 0.0 and not _instant
	var has_s2 := not s2.is_empty()
	var has_excl := not _exclusion.is_empty()
	var excl: PackedByteArray = _exclusion[tile.face] if has_excl else PackedByteArray()
	# Read-only locals (packed arrays are shared until written, so these are not copies).
	var texel := slot.texel
	var gates := slot.gate
	var f_ash := k.f_ash
	var f_life := k.f_life
	var f_crystal := k.f_crystal
	var f_basalt := k.f_basalt
	for c in range(c0, c0 + slot.cell_count[cell]):
		var ti := texel[c]
		var b := ti * 4
		var ash := surf[b]
		var life := surf[b + 1]
		var chance := f_ash[ash] * f_life[life] * f_crystal[surf[b + 3]]
		if has_s2:
			chance *= f_basalt[s2[b]]
		if hgt[ti] < LAND:
			chance = 0.0
		var g := gates[c]
		var i := slot.inst[c]
		if has_excl and excl[ti] != 0:
			# Cleared for a building, path or field: gone at once, no withering.
			if i >= 0:
				_remove(slot, ch, i)
				ch.dirty = true
			continue
		if i >= 0 and ch.buf[i * 16 + 15] > 0.0:
			# Withering: drop it once it is gone (the spot may then be born again below).
			if time - ch.buf[i * 16 + 15] < WITHER_SECONDS + 0.25:
				hot = true
				continue
			_remove(slot, ch, i)
			i = -1
		if i >= 0:
			var o := i * 16
			if chance <= 0.0 or chance < g - HYSTERESIS:
				if ch.buf[o + 14] > time:
					_remove(slot, ch, i)  # not even sprouted yet
				else:
					# Staggered a little, like births.
					ch.buf[o + 15] = time + k.spread * 0.5 * fposmod(g * 5.3, 1.0)
					ch.dirty = true
					hot = true
				stats.withered = stats.get("withered", 0) + 1
				continue
			# Staying: follow the ground and the ash.
			if moved:
				_refit(ch, i)
			var dust := clampf(ash / 255.0 * k.dust_ash - life / 255.0 * k.dust_life, 0.0, 1.0)
			if absf(dust - ch.buf[o + 13]) > 0.06:
				ch.buf[o + 13] = dust
				ch.dirty = true
		elif chance > g:
			if slot.geo[c] != 0:
				continue
			if sustain:
				var due := slot.pend[c]
				if due == 0.0:
					# Sustained life: wait a while (varied per spot) before a tree takes root.
					slot.pend[c] = time + k.sustain * (0.6 + 0.8 * fposmod(g * 7.31, 1.0))
					hot = true
					continue
				if time < due:
					hot = true
					continue
				slot.pend[c] = 0.0
			if not _birth(tile, slot, ch, cell, c, ash, life, hgt):
				slot.geo[c] = 1
		elif sustain and slot.pend[c] != 0.0:
			slot.pend[c] = 0.0
	return hot


func _birth(tile: Tile, slot: Slot, ch: Chunk, cell: int, c: int, ash: int, life: int,
		hgt: PackedFloat32Array) -> bool:
	var row := _place(tile, slot, cell, c - slot.cell_start[cell], hgt)
	if row.is_empty():
		return false
	var k := slot.kind
	row[13] = clampf(ash / 255.0 * k.dust_ash - life / 255.0 * k.dust_life, 0.0, 1.0)
	if not _instant:
		# Births are staggered a little so a patch doesn't sprout in lockstep.
		row[14] = time + k.spread * fposmod(slot.gate[c] * 13.7, 1.0)
	slot.inst[c] = ch.cand.size()
	ch.cand.append(c)
	ch.ground.append(_placed_h)
	ch.buf.append_array(row)
	ch.dirty = true
	stats.born = stats.get("born", 0) + 1
	return true


## Swap-removes instance i of a chunk.
func _remove(slot: Slot, ch: Chunk, i: int) -> void:
	var last := ch.cand.size() - 1
	slot.inst[ch.cand[i]] = -1
	if i != last:
		var o := i * 16
		var lo := last * 16
		for q in 16:
			ch.buf[o + q] = ch.buf[lo + q]
		var lc := ch.cand[last]
		ch.cand[i] = lc
		slot.inst[lc] = i
		ch.ground[i] = ch.ground[last]
	ch.cand.resize(last)
	ch.ground.resize(last)
	ch.buf.resize(last * 16)
	ch.dirty = true
	stats.removed = stats.get("removed", 0) + 1


## Moves a kept instance along its up axis to where the ground is now.
func _refit(ch: Chunk, i: int) -> void:
	var o := i * 16
	var dir := Vector3(ch.buf[o + 3], ch.buf[o + 7], ch.buf[o + 11]).normalized()
	var h := data.height_at(dir)
	var dh := h - ch.ground[i]
	if absf(dh) < REFIT_EPSILON:
		return
	ch.buf[o + 3] += dir.x * dh
	ch.buf[o + 7] += dir.y * dh
	ch.buf[o + 11] += dir.z * dh
	ch.ground[i] = h
	ch.dirty = true


## The instance row (MultiMesh buffer layout) for candidate j of a cell, or empty when the ground there
## doesn't suit the kind (sea, too steep, or a rock that belongs elsewhere). Sets _placed_h.
func _place(tile: Tile, slot: Slot, cell: int, j: int, hgt: PackedFloat32Array) -> PackedFloat32Array:
	var k := slot.kind
	var hsh := _cand_seed(slot, cell, j)
	var s := tile.s0 + ((cell % CELLS) + (hsh & 1023) / 1024.0) * tile.cell_st
	var t := tile.t0 + ((cell / CELLS) + ((hsh >> 10) & 1023) / 1024.0) * tile.cell_st
	_rng.seed = hsh
	var yaw := _rng.randf() * TAU
	var sc := lerpf(k.scale_min, k.scale_max, _rng.randf())
	var vseed := _rng.randf()
	var roll := _rng.randf()
	var h := data._bilinear(hgt, s, t)
	if h < LAND:
		return PackedFloat32Array()
	var v := PlanetData.cube_dir(tile.face, s, t)
	var vlen := v.length()
	var dir := v / vlen
	# Slope from the neighbouring texels, along the face's s and t directions on the sphere.
	var n := PlanetData.FACE_SIZE
	var i := clampi(int(t * n), 1, n - 2) * n + clampi(int(s * n), 1, n - 2)
	var es := tile.axis_s - dir * dir.dot(tile.axis_s)
	var et := tile.axis_t - dir * dir.dot(tile.axis_t)
	var ls := es.length()
	var lt := et.length()
	es /= ls
	et /= lt
	var texel := data.radius * 2.0 / (n * vlen)  # meters per texel, times ls or lt
	var gs := (hgt[i + 1] - hgt[i - 1]) / (2.0 * texel * ls)
	var gt := (hgt[i + n] - hgt[i - n]) / (2.0 * texel * lt)
	var slope := atan(sqrt(gs * gs + gt * gt))
	if slope > k.slope_max:
		return PackedFloat32Array()
	if k.role == Role.ROCK:
		# Big rocks belong on steep ground; on flats only the small ones lie about.
		var steep := smoothstep(0.35, 0.7, slope)
		if roll > (steep * 0.8 if k.height > 2.5 else 0.25 + steep * 0.6):
			return PackedFloat32Array()
	var up := dir
	if k.follow_slope:
		up = up.slerp((dir - es * gs - et * gt).normalized(), 0.8)
	# A right-handed basis (MultiMesh instances get no mirrored-winding fix-up), turned by yaw.
	var x0 := (es - up * up.dot(es)).normalized()
	var xa := x0 * cos(yaw) + up.cross(x0) * sin(yaw)
	var basis := Basis(xa, up, xa.cross(up)).scaled(Vector3.ONE * sc)
	# Assets extend ~0.4 m below their origin, so the origin goes at ground height (a touch lower on slopes).
	var sink := 0.05 + k.radius * sin(slope) * (0.35 if k.role == Role.ROCK else 0.0 if k.follow_slope else 0.25)
	var x := Transform3D(basis, dir * (data.radius + h - sink))
	if k.has_local:
		x = x * k.local
	_placed_h = h
	var grow := floorf(lerpf(k.grow_min, k.grow_max + 0.999, vseed))
	var bx := x.basis
	return PackedFloat32Array([
		bx.x.x, bx.y.x, bx.z.x, x.origin.x,
		bx.x.y, bx.y.y, bx.z.y, x.origin.y,
		bx.x.z, bx.y.z, bx.z.z, x.origin.z,
		grow + vseed * 0.999, 0.0, 0.0, 0.0])


func _flush(tile: Tile, slot: Slot, index: int) -> void:
	var ch: Chunk = slot.chunks[index]
	ch.dirty = false
	var count := ch.cand.size()
	if ch.mmi == null:
		if count == 0:
			return
		var k := slot.kind
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = k.mesh
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%d_%d_%d_%d" % [k.id, tile.face, tile.rx, tile.ry, index]
		mmi.multimesh = mm
		mmi.cast_shadow = k.shadow
		mmi.visibility_range_end = k.view_range
		mmi.visibility_range_end_margin = k.view_range * 0.15
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi)
		ch.mmi = mmi
	var mm := ch.mmi.multimesh
	if mm.instance_count != count:
		mm.instance_count = count
	if count > 0:
		mm.buffer = ch.buf
	ch.mmi.visible = count > 0

