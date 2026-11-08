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
## Far LODs: kinds with a `far_scene` in the catalog (trees) keep a second MultiMesh per chunk with the
## far mesh (same materials and instance data). The near one fades out and the far one fades in around
## `far_begin` (visibility ranges), so forests read from mid, high and orbit at a fraction of the cost.
## The terrain shader paints a canopy beyond ~400-560 m, where the far trees fade out.
##
## Living world: refresh_regions() (connected to PlanetData.refreshed) re-evaluates tiles against the
## CPU copy, only in cells whose averaged surface or height changed (the averages come from natively
## box-filtered images, so an unchanged tile costs a fraction of a millisecond). Spots that start to qualify are born
## and grow in; spots that stop qualifying wither and are dropped once withered; plants that stay keep
## their transform and birth time, follow the ground when it moves and lose their ash dusting when the
## ash washes away. The work is queued and done in _process within `budget_ms` per frame.
##
## Order (M7 nature): the healed land is composed, not sprinkled. Static noise fields per face (see
## "Order") decide where groves stand and which species leads each one: a forest field puts trees in
## groves with clearings and meadows between them, bushes along the grove edges, ferns and moss under
## the trees and flowers in the meadows; a community field per habitat picks one or two species per
## grove (oak or beech in the lowland, cypress, thuja or olive on dry ground, flowers or tall grass per
## meadow drift). The simulation still decides whether anything grows (life, ash, moisture): order only
## decides what grows where. Trees and bushes sit on a jittered grid (even spacing, no clumps of
## trunks) and grow bigger toward the heart of a grove.
##
## Premium LOD (kinds with a `shadow_scene` in the catalog; art/blender/veg_lobed.py): cards cast no shadows. A third MultiMesh per chunk draws an
## opaque proxy in the shadow passes only. Near and far meshes hand over per instance, card by card, in the materials (lod_begin, lod_fade; see
## foliage_common.gdshaderinc), so a chunk's visibility ranges only cull: they overlap by LOD_CHUNK_SLACK, and nothing fades through the
## transparent pass.
##
## Quality (GameSettings.quality, 0..3) scales view ranges, the far-LOD distance and ground-cover
## density (density at setup; ranges live), and sizes the near grass field (GrassField).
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
## Where a kind stands, tested on the heights around a spot (see _site_ok).
enum Site { ANY, SHORE, SEA, CLIFF, FOOT, RIDGE, WATER, BANK }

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
var _site_failed := false  # set by _place: the spot failed only its Site rule
var _quality := 2  # GameSettings.quality when set up (density); ranges follow it live
var _grass: Node3D  # GrassField (M7 nature)
## Probe the cover state for marsh during setup too (a restored save, tests); live refreshes always do.
var _marsh_at_setup := false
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
	var f_moist := PackedFloat32Array()
	# Whether a cell whose average is this byte could hold a spot where the factor is above zero (the
	# factor's maximum within CELL_MARGIN): cells that can't are not generated yet.
	var may_ash := PackedByteArray()
	var may_life := PackedByteArray()
	var may_moist := PackedByteArray()
	# v2 ecology (see ECO).
	var moist_lo := -1.0  # moisture ramp; lo > hi = prefers dry ground; -1 = any
	var moist_hi := -1.0
	var ash_ramp := PackedFloat32Array()  # [lo, hi, scale] overrides the role's ash factor
	var life_end := PackedFloat32Array()  # [lo, hi]: dead flora fades out as life rises
	var basalt_end := PackedFloat32Array()  # [lo, hi]: basalt tolerance
	var h_min := LAND
	var h_max := 1e9
	var slope_min := 0.0
	var site := Site.ANY
	var patch := 0.0  # drift size (m): placement gathers in patches of about this size
	var spacing := 1  # candidates only in every spacing-th cell each way, at most one
	var downhill := false  # face the asset's front (+Z) down the slope
	var steep_rule := false  # generic rocks: big ones on steep ground, small ones anywhere
	var far_mesh: Mesh
	var far_begin := 0.0
	var far_shadow := 0
	# premium vegetation: an opaque mesh for the shadow passes, and the hand-over per instance (see the header).
	var shadow_mesh: Mesh
	var shadow_range := 0.0
	var lod_dither := false
	var lod_fade := 0.0
	# Order (M7): forest window [lo, hi] (lo > hi = prefers open ground), the factor's floor, and a
	# community band [community, lo, hi] on that community's species noise.
	var forest := PackedFloat32Array()
	var forest_floor := 0.0
	var community := -1
	var band_lo := 0.0
	var band_hi := 1.0
	var marsh := false  # also grows on marsh (PlanetData.cover_at().r), whatever the site rule says
	# Stone wave 2: a twin grows only where its parent kind grows (same candidates, same rolls), offset in the parent's frame (see ECO "twin").
	var twin: Kind
	var twin_id := ""
	var twin_at := Vector3.ZERO  # offset in the parent's local frame (m, scaled with the parent)
	var twin_flip := false  # mirror the offset's x at random (either end of the parent)
	var twin_scale := Vector2.ONE  # its scale, relative to the parent's
	var twin_follow := 0.8  # how much it follows the hill at its own spot
	var twin_odds := 1.0  # share of the parent's instances that get one
	var twin_site := false  # must pass the parent's site rule at its own spot
	var twin_wide := 0  # texels: clear of cleared ground (paths, plaza) within its offset
	var twin_jitter := Vector3.ZERO  # stone wave 2b: per instance, a turn of up to x degrees, a stretch up to y times along one axis (and 1/y across), z m of shift
	var base_range := 0.0
	var base_far := 0.0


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
	var order := PackedByteArray()  # the forest field at the candidate (0..255), see "Order"

	func count() -> int:
		var n := 0
		for ch in chunks:
			if ch:
				n += (ch as Chunk).cand.size()
		return n


## The instances of one kind in a square of cells, drawn by one MultiMesh.
class Chunk:
	var mmi: MultiMeshInstance3D
	var far_mmi: MultiMeshInstance3D
	var shadow_mmi: MultiMeshInstance3D  # premium vegetation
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
	var msig := PackedByteArray()  # per cell: averaged moisture / 8 when last acted on
	var hsig := PackedFloat32Array()  # per cell: averaged height when last acted on
	var hot := PackedInt64Array()  # per cell: kinds (bit 1 << index) with pending births or withering plants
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
	# Cell averages worked out ahead on a worker thread (see _precompute_blocks), for data version pre_version.
	var pre: Array = []
	var pre_version := -1
	var pre_usec := 0
	# The cells whose averages differ from what the tile last acted on (worked out with `pre`), and the
	# cells the current pass visits: those, plus cells with something due (all 256 without `pre`).
	var pre_cells := PackedInt32Array()
	var pre_mask := PackedByteArray()
	var visit := PackedInt32Array()
	var queued := false  # in Scatter._queue (a flag: the queue holds up to all 96 tiles)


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
	var span := n / REGIONS
	var cell_px := span / CELLS
	for j in range(-steps, steps + 1):
		for i in range(-steps, steps + 1):
			var d := (center + (t * i + b2 * j) * texel).normalized()
			if d.dot(center) < cos_ang:
				continue
			var f := PlanetData.face_st(d)
			var x := clampi(int(f.y * n), 0, n - 1)
			var y := clampi(int(f.z * n), 0, n - 1)
			_exclusion[int(f.x)][y * n + x] = 1
			# The cells to look at again: this one and its neighbours (wide crowns keep clear of the mask
			# within a few texels, see _eval_cell).
			for dy in [-cell_px, 0, cell_px]:
				for dx in [-cell_px, 0, cell_px]:
					var xx := clampi(x + dx, 0, n - 1)
					var yy := clampi(y + dy, 0, n - 1)
					var key := Vector3i(int(f.x), xx / span, yy / span)
					var cells: Dictionary = _pending_exclusion.get(key, {})
					cells[((yy % span) / cell_px) * CELLS + (xx % span) / cell_px] = true
					_pending_exclusion[key] = cells
	if not _exclusion_flush_queued:
		_exclusion_flush_queued = true
		flush_exclusions.call_deferred()


## Clears the plants inside the discs given to add_exclusion() since the last flush, at once: only the
## cells the discs touch are looked at again (not whole tiles, and not the rest of the queue).
func flush_exclusions() -> void:
	_exclusion_flush_queued = false
	if _pending_exclusion.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	_wait_blocks()
	var all := (1 << _kinds.size()) - 1
	var pending := _pending_exclusion
	_pending_exclusion = {}
	if _grass:
		_grass.call("exclusion_changed")
	for key in pending:
		var tile: Tile = _tiles.get(key)
		if tile == null:
			continue
		if tile.queued:
			_queue.erase(tile)
			tile.queued = false
		tile.again = false
		if tile.cursor > 0 or tile.flushing:
			_run_tile(tile, 0)  # finish the pass in progress first, so the next one starts at cell 0
		for cell in pending[key]:
			tile.hot[cell] = all
		_run_tile(tile, 0)
	Perf.since(&"~scatter.exclusions", t0)


var _pending_exclusion := {}
var _exclusion_flush_queued := false


func setup(planet_data: PlanetData) -> void:
	data = planet_data
	GameSettings.load_settings()  # (once; dev scenes that skip Main still get the player's preset)
	_quality = clampi(GameSettings.quality, 0, 3)
	ensure_time_global()
	RenderingServer.global_shader_parameter_set(&"veg_lod_scale", QUALITY_FAR[_quality])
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
	_link_twins()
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
	# M7 nature: dense grass blades near the camera (sized by quality; Low has none).
	var gf := load("res://src/planet/grass_field.gd")
	if gf:
		_grass = gf.new()
		_grass.name = "GrassField"
		add_child(_grass)
		_grass.call("setup", data, self)


## Stone wave 2: points each twin kind at its parent and gives it the parent's density and scale range, so its
## candidates and rolls are the parent's (a twin whose parent isn't loaded is dropped).
func _link_twins() -> void:
	var by_id := {}
	for k: Kind in _kinds:
		by_id[k.id] = k
	var kept: Array[Kind] = []
	for k: Kind in _kinds:
		if k.twin_id != "":
			var p: Kind = by_id.get(k.twin_id)
			if p == null or p.twin_id != "":
				continue
			k.twin = p
			k.density = p.density
			k.spacing = p.spacing
			k.scale_min = p.scale_min
			k.scale_max = p.scale_max
		k.index = kept.size()
		kept.append(k)
	_kinds = kept


## The quality preset's view ranges on every kind and live chunk (density stays as set up).
func apply_quality(q: int) -> void:
	_quality = clampi(q, 0, 3)
	RenderingServer.global_shader_parameter_set(&"veg_lod_scale", QUALITY_FAR[_quality])
	for k in _kinds:
		_scale_ranges(k)
	for key in _tiles:
		for slot in _tiles[key].slots:
			if slot == null:
				continue
			var k: Kind = slot.kind
			for ch in (slot as Slot).chunks:
				if ch == null or ch.mmi == null:
					continue
				if k.lod_dither:
					_lod_ranges(k, ch.mmi, ch.far_mmi)
				elif k.far_mesh:
					ch.mmi.visibility_range_end = k.far_begin
					if ch.far_mmi:
						ch.far_mmi.visibility_range_begin = k.far_begin
				else:
					ch.mmi.visibility_range_end = k.view_range
					ch.mmi.visibility_range_end_margin = k.view_range * 0.15
	if _grass:
		_grass.call("apply_quality", _quality)


func _scale_ranges(k: Kind) -> void:
	if k.far_mesh:
		k.far_begin = k.base_far * QUALITY_FAR[_quality]
	else:
		k.view_range = k.base_range * QUALITY_RANGE[_quality]


## premium vegetation: a chunk's visibility ranges for the hand-over per instance. They only cull: each covers the hand-over from anywhere in the
## chunk (the ranges measure to its centre).
func _lod_ranges(k: Kind, near: MultiMeshInstance3D, far: MultiMeshInstance3D) -> void:
	if near:
		near.visibility_range_end = k.far_begin + k.lod_fade * QUALITY_FAR[_quality] + LOD_CHUNK_SLACK
	if far:
		far.visibility_range_begin = maxf(k.far_begin - LOD_CHUNK_SLACK, 0.0)


## Highest ground (m) marsh kinds grow on when the marsh (not water close by) carries them.
const MARSH_H_MAX := 70.0


## Marsh (cover.r, 0..1) at a cell's centre: the cover bytes when PlanetData has them, else cover_at().
func _cell_marsh(tile: Tile, cell: int) -> float:
	if _instant and not _marsh_at_setup:
		return 0.0  # the world as generated has no marsh: don't probe every living cell at setup
	var n := PlanetData.FACE_SIZE
	var s := tile.s0 + ((cell % CELLS) + 0.5) * tile.cell_st
	var t := tile.t0 + ((cell / CELLS) + 0.5) * tile.cell_st
	var bytes := _cover_bytes(tile.face)
	if not bytes.is_empty():
		var lo := 0
		# the cell's strongest marsh on a coarse 3 x 3 probe (a small marsh shouldn't be missed)
		for dy in [-0.33, 0.0, 0.33]:
			for dx in [-0.33, 0.0, 0.33]:
				var x := clampi(int((s + dx * tile.cell_st) * n), 0, n - 1)
				var y := clampi(int((t + dy * tile.cell_st) * n), 0, n - 1)
				lo = maxi(lo, bytes[(y * n + x) * 4])
		return lo / 255.0
	if data.has_method(&"cover_at"):
		var m := 0.0
		for dy in [-0.33, 0.0, 0.33]:
			for dx in [-0.33, 0.0, 0.33]:
				var d := PlanetData.cube_dir(tile.face, s + dx * tile.cell_st, t + dy * tile.cell_st).normalized()
				m = maxf(m, (data.call(&"cover_at", d) as Color).r)
		return m
	return 0.0


## The cover state's raw bytes of a face (RGBA8: marsh, roots, fertile, spare) when PlanetData has them.
func _cover_bytes(face: int) -> PackedByteArray:
	if data.has_method(&"cover_bytes"):
		return data.call(&"cover_bytes", face)
	return PackedByteArray()


static func _texel_dir(face: int, ti: int) -> Vector3:
	var n := PlanetData.FACE_SIZE
	return PlanetData.cube_dir(face, (ti % n + 0.5) / n, (ti / n + 0.5) / n).normalized()


## Registers the `world_time` global shader uniform when project.godot doesn't declare it (it must exist
## before any vegetation material compiles).
static func ensure_time_global() -> void:
	if not _time_global_added and not ProjectSettings.has_setting("shader_globals/" + TIME_GLOBAL):
		RenderingServer.global_shader_parameter_add(TIME_GLOBAL, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
		_time_global_added = true


## Re-evaluates these tiles (Vector3i(face, rx, ry)) against PlanetData's current CPU copy. The work is
## queued and done over the next frames (budget_ms per frame); `immediate` does it all now.
func refresh_regions(regions: Array, immediate := false) -> void:
	_wait_blocks()
	_version += 1
	for r in regions:
		var tile: Tile = _tiles.get(r)
		if tile:
			_enqueue(tile)
	if immediate:
		process_queue(INF)
	else:
		_precompute_blocks()


# --- Cell averages on worker threads -----------------------------------------------------------------
# Every refresh changes the data, so each tile about to be visited (queued, or hot and due soon) needs
# its averages again (_tile_blocks: slices, an Image region and three shrinks, about a millisecond each).
# They are worked out on the WorkerThreadPool from a snapshot of the arrays (packed arrays are shared
# copy-on-write, so the snapshot is free and stays valid); the queue waits for them (a frame or two).

var _blocks_task := -1


func _precompute_blocks() -> void:
	var tiles: Array = []
	for tile in _queue:
		if tile.pre_version != _version and tile.cursor == 0:
			tiles.append(tile)
	for tile in _hot:
		if tile.pre_version != _version and not tile.queued:
			tiles.append(tile)
	if tiles.is_empty():
		return
	var job := {tiles = tiles, version = _version, heights = data._heights.duplicate(),
		surface = data._surface.duplicate(), surface2 = data._surface2.duplicate()}
	_blocks_task = WorkerThreadPool.add_group_task(_blocks_worker.bind(job), tiles.size(), -1, false, "scatter blocks")


func _blocks_worker(i: int, job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var tile: Tile = job.tiles[i]
	var s2: PackedByteArray = job.surface2[tile.face] if job.surface2.size() == 6 else PackedByteArray()
	tile.pre = _blocks_of(tile, job.heights[tile.face], job.surface[tile.face], s2)
	_changed_cells(tile, tile.pre)
	tile.pre_version = job.version
	tile.pre_usec = Time.get_ticks_usec() - t0


## Worker thread: which cells _run_tile would find changed with these averages (its exact test, against
## the signatures the tile last acted on; nothing touches them while the worker runs).
static func _changed_cells(tile: Tile, blocks: Array) -> void:
	var avg: PackedByteArray = blocks[0]
	var avg_h: PackedFloat32Array = (blocks[1] as PackedByteArray).to_float32_array()
	var avg_b: PackedByteArray = blocks[2]
	var cells := PackedInt32Array()
	var mask := PackedByteArray()
	mask.resize(CELL_COUNT)
	var seen := tile.seen
	for cell in CELL_COUNT:
		var o := cell * 4
		var basalt := avg_b[o] if not avg_b.is_empty() else 0
		var changed := not seen or absf(avg_h[cell] - tile.hsig[cell]) > HEIGHT_EPSILON or avg[o] != tile.sig[o] \
				or avg[o + 1] != tile.sig[o + 1] or avg[o + 3] != tile.sig[o + 2] or basalt != tile.sig[o + 3] \
				or (avg[o + 2] >> 3) != tile.msig[cell]
		if changed:
			cells.append(cell)
			mask[cell] = 1
	tile.pre_cells = cells
	tile.pre_mask = mask


static var _all_cells := PackedInt32Array(range(CELL_COUNT))


## The cells with something due (pending births, withering plants), optionally merged with `mask`.
static func _due_cells(tile: Tile, mask := PackedByteArray()) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in CELL_COUNT:
		if tile.hot[cell] != 0 or (not mask.is_empty() and mask[cell] != 0):
			out.append(cell)
	return out


## Whether the worker task is still running (the queue then waits).
func _blocks_busy() -> bool:
	if _blocks_task < 0:
		return false
	if not WorkerThreadPool.is_group_task_completed(_blocks_task):
		return true
	_wait_blocks()
	return false


func _wait_blocks() -> void:
	if _blocks_task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_blocks_task)
		_blocks_task = -1


## Works through queued tiles for up to `ms` milliseconds. Returns true when the queue is empty.
func process_queue(ms: float) -> bool:
	_wait_blocks()
	var deadline := Time.get_ticks_usec() + (int(ms * 1000.0) if ms < 1e9 else 1 << 60)
	while not _queue.is_empty():
		var tile: Tile = _queue[0]
		if not _run_tile(tile, deadline):
			return false
		_queue.pop_front()
		tile.queued = false
		if tile.again:
			tile.again = false
			_queue.append(tile)
			tile.queued = true
		if Time.get_ticks_usec() > deadline:
			break
	return _queue.is_empty()


## Warm-up (PerfWarmup): one instance of every kind, near and far mesh, opaque and mid-fade (the
## visibility-range cross-fade draws in the transparent pass), in a spiral around `origin`. The caller
## frees the returned nodes.
func warm_meshes(parent: Node, origin: Vector3, up: Vector3) -> Array:
	var out: Array = []
	var t := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := up.cross(t)
	var basis := Basis(t, up, t.cross(up))
	var i := 0
	for k in _kinds:
		for mesh: Mesh in [k.mesh, k.far_mesh, k.shadow_mesh]:
			if mesh == null:
				continue
			for fade: float in [0.0, 0.5]:
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.use_custom_data = true
				mm.mesh = mesh
				mm.instance_count = 1
				var a := i * 2.399963
				var pos := origin + (t * cos(a) + b * sin(a)) * (4.0 + i * 0.3)
				mm.set_instance_transform(0, Transform3D(basis, pos) * k.local)
				mm.set_instance_custom_data(0, Color(10.5, 0.0, 0.0, 0.0))  # fully grown, no ash, alive
				var mmi := MultiMeshInstance3D.new()
				mmi.multimesh = mm
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if mesh == k.shadow_mesh else k.shadow
				mmi.transparency = fade
				parent.add_child(mmi)
				out.append(mmi)
				i += 1
	return out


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
	if data and clampi(GameSettings.quality, 0, 3) != _quality:
		apply_quality(GameSettings.quality)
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
	if not _queue.is_empty() and not _blocks_busy():
		var t0 := Time.get_ticks_usec()
		process_queue(ms)
		Perf.since(&"scatter.queue", t0)


func _enqueue(tile: Tile) -> void:
	if tile.queued:
		# Already queued: if it is part-way through, go over it once more afterwards.
		tile.again = tile.again or (tile.cursor > 0 and _queue[0] == tile)
		return
	_queue.append(tile)
	tile.queued = true


# --- Ecology -------------------------------------------------------------------------------------
# Whether a kind may grow at a spot is the product of one factor per surface channel, each a function
# of that channel alone (so each becomes a 256-entry table per kind, see _build_tables). A spot grows
# while the product beats its fixed random gate, so as life rises more spots of a kind qualify, and
# always the same ones. Channels: PlanetData.surface (ash, life, moisture, crystals) and surface2.r
# (basalt, which reads 0 until PlanetData exposes it, see _surface2). The ground itself (height, slope,
# and the shape of the land around the spot: sea, cliffs, ridges) is tested once per spot in _place.
#
#   life     GROUND cover comes first, at low life (grass from 0.06, flowers from 0.2, ferns from 0.28).
#            BUSHes need 0.4 and up. TREEs need high life (0.55 to 0.9), sustained: a spot must keep
#            qualifying for `sustain` seconds (about 12) before a tree is born. STILLED (petrified)
#            trees and CRYSTALs die back where life returns (dead shrubs and charred stumps hold on
#            at the blight's edge, ECO "life_end"). ROCKs: half the spots, regardless (mossy boulders
#            follow life, site rocks take 90%).
#   ash      Bloom kinds give way on deep ash (none above 0.92). STILLED trees and CRYSTALs need it deep;
#            charred stumps and dead shrubs from about 0.45 (ECO "ash").
#   crystal  CRYSTALs follow the crystal channel.
#   basalt   Fresh lava rock: no TREEs or BUSHes until it has weathered below about 0.1; GROUND cover
#            only at its edges (below 0.5); moss cushions are the pioneers on it (up to ~0.8).
#   moisture Kinds in ECO with a "moist" ramp: willows and reeds by water, ferns and moss in damp
#            shade, olives, broom and cypress on dry ground.
#   land     Everything needs ground above LAND (or ECO "h") and slopes up to the kind's slope_max;
#            generic ROCKs keep big ones to steep ground; ECO "site" kinds need the land around them
#            to fit (see Site and _site_ok): sea stacks off steep coasts, sea boulders and pebbles on
#            shores and banks, ledges on cliffs, scree at the feet of cliffs, outcrops on ridges.
#   drifts   ECO "patch" kinds (tall grass, wildflowers) gather in drifts of about that size.

const CH_ASH := 0
const CH_LIFE := 1
const CH_CRYSTAL := 2
const CH_BASALT := 3
const CH_MOIST := 4

## Life ramps (first spots, all spots) for kinds that differ from their role's default.
const LIFE_RAMP := {
	"bloom_grass": [0.06, 0.35],
	"bloom_flowers": [0.2, 0.6],
	"bloom_ferns": [0.28, 0.7],
	"bloom_bush_wide": [0.38, 0.75],
}
const ROLE_LIFE_RAMP := {Role.GROUND: [0.1, 0.45], Role.BUSH: [0.42, 0.8], Role.TREE: [0.55, 0.9]}
const ROLE_SUSTAIN := {Role.BUSH: 4.0, Role.TREE: 12.0}

## Per-kind ecology beyond the role defaults. Keys (all optional):
##   role      Role override (the default comes from the category and height)
##   life      [first, all] life ramp (bloom kinds; rocks: mossy boulders follow life)
##   moist     [lo, hi] moisture ramp; lo > hi = the kind prefers dry ground
##   ash       [lo, hi, scale] ash ramp for dead flora (replaces the role's)
##   life_end  [lo, hi] dead flora gives way as life rises from lo to hi
##   basalt    [lo, hi] tolerates basalt up to lo, none above hi (replaces the role's)
##   h         [min, max] ground height (m); min may be below sea level (sea stacks)
##   slope_min minimum slope (degrees)
##   site      Site: what the land around the spot must look like
##   patch     drift size (m)
##   downhill  true: face down the slope (ledges jut out of the hillside)
##   far       distance (m) where the far LOD takes over (default FAR_BEGIN)
##   spacing   N: at most one candidate per N x N cells (landmarks keep ~10 N metres apart)
##   range     view range (m), for small things that tell the story from the player's camera
##   reach     view range (m) of a kind with a far LOD, when the default (FAR_REACH) is more than it needs
const ECO := {
	# Trees (M7 order): oak and beech groves on rich ground, each grove mostly one of them; the giant oak
	# in the heart of old groves; birches as pioneers along grove edges; blossom trees as accents where
	# groves open into meadows; willows by water; olives, cypress and thuja on dry, higher ground, again
	# one or two kinds per stand.
	"bloom_oak": {"forest": [0.46, 0.62], "grove": [Community.BROAD, 0.0, 0.54]},
	"bloom_beech": {"moist": [0.25, 0.5], "forest": [0.46, 0.62], "grove": [Community.BROAD, 0.46, 1.0]},
	"bloom_oak_giant": {"life": [0.5, 0.8], "far": 230.0, "spacing": 3, "forest": [0.6, 0.72]},
	"bloom_birch": {"life": [0.42, 0.8], "forest": [0.38, 0.5, 0.62, 0.74]},
	"bloom_blossom": {"forest": [0.3, 0.4, 0.5, 0.58]},
	# Living ground is damp (moisture 0.5 and up, mostly above 0.9 in the oases), so "dry" means
	# below about 0.8; willows and reeds also need water close by (Site.BANK) or marsh.
	"bloom_willow": {"moist": [0.8, 0.94], "h": [LAND, 14.0], "life": [0.5, 0.85], "site": Site.BANK,
			"marsh": true},
	"bloom_olive": {"moist": [0.92, 0.66], "h": [3.0, 45.0], "life": [0.45, 0.85], "forest": [0.36, 0.52],
			"grove": [Community.DRY, 0.6, 1.0]},
	"bloom_thuja": {"h": [2.5, 60.0], "moist": [0.98, 0.8], "forest": [0.4, 0.56],
			"grove": [Community.DRY, 0.3, 0.68]},
	"bloom_cypress": {"moist": [0.98, 0.78], "forest": [0.4, 0.56], "grove": [Community.DRY, 0.0, 0.38]},
	# Shrubs: the round bushes and the flowering ones line the grove edges (a few stand inside), broom
	# takes dry, open slopes.
	"bloom_bush_round": {"forest": [0.3, 0.42, 0.62, 0.74], "forest_floor": 0.12, "reach": 260.0},
	"bloom_bush_wide": {"forest": [0.26, 0.38, 0.5, 0.6], "reach": 260.0},
	"bloom_broom": {"moist": [0.92, 0.66], "life": [0.3, 0.7], "slope_min": 6.0, "forest": [0.5, 0.36], "far": 55.0, "reach": 117.0},  # (wave 2b: a far LOD from 55 m; reach kept at its old 117 m, so nothing new is drawn)
	# Ground cover: grass everywhere (thinner in deep shade); ferns and moss under the trees; the
	# meadows between groves carry drifts of either wildflowers, tall grass or small flowers.
	"bloom_grass": {"forest": [0.75, 0.6], "forest_floor": 0.45},
	"bloom_reeds": {"role": Role.GROUND, "moist": [0.78, 0.94], "h": [LAND, 10.0], "life": [0.1, 0.4],
			"site": Site.BANK, "marsh": true},
	"bloom_tallgrass": {"life": [0.18, 0.55], "forest": [0.48, 0.36], "grove": [Community.MEADOW, 0.34, 0.68]},
	"bloom_wildflowers": {"life": [0.28, 0.7], "forest": [0.46, 0.34], "grove": [Community.MEADOW, 0.0, 0.4]},
	"bloom_flowers": {"forest": [0.5, 0.38], "grove": [Community.MEADOW, 0.62, 1.0]},
	"bloom_ferns": {"moist": [0.38, 0.62], "forest": [0.5, 0.64]},
	# Moss cushions: damp shade, and the first green on weathering lava fields.
	"bloom_moss": {"role": Role.GROUND, "moist": [0.48, 0.75], "life": [0.25, 0.7], "basalt": [0.65, 0.95],
			"forest": [0.48, 0.62], "forest_floor": 0.3},
	# Dead flora: charred stumps and dead shrubs at the blight's edge, bleached snags on deep ash.
	"ash_stump_charred": {"role": Role.STILLED, "ash": [0.45, 0.8, 0.55], "life_end": [0.15, 0.42], "range": 150.0},
	"ash_shrub_dead": {"role": Role.STILLED, "ash": [0.5, 0.82, 0.7], "life_end": [0.12, 0.38], "range": 120.0},
	"ash_log_fallen": {"role": Role.STILLED, "ash": [0.55, 0.85, 0.45], "range": 150.0},
	"ash_snag_bleached": {"role": Role.STILLED, "ash": [0.8, 0.96, 0.5]},
	# Stone wave 2b (decision 8): the two crystals over 1k triangles get far meshes (the big blades only); reach = the old view range on High.
	"ash_crystal_cluster": {"far": 70.0, "reach": 115.0},
	"ash_crystal_geode": {"far": 50.0, "reach": 85.0},
	# Rocks.
	"rock_sea_stack": {"site": Site.SEA, "h": [-7.0, 0.4], "far": 120.0, "reach": 470.0},  # stone wave 2: far meshes; reach = the old view range
	"rock_ledge": {"site": Site.CLIFF, "slope_min": 30.0, "downhill": true, "far": 90.0, "reach": 190.0},
	"rock_sea_boulder": {"site": Site.SHORE, "h": [-0.8, 3.0], "range": 160.0, "far": 95.0, "reach": 170.0},
	"rock_pebbles": {"site": Site.WATER, "h": [-0.4, 8.0]},
	# (Far meshes switch per chunk, ~80 m across, measured to the chunk's centre: from the 95 m village-far camera nearly all of them are far meshes, from the 42 m village camera the nearest stay near.)
	"rock_boulder_round": {"far": 105.0, "reach": 240.0},
	"rock_boulder_flat": {"far": 95.0, "reach": 170.0},
	"rock_outcrop": {"site": Site.RIDGE, "h": [5.0, 80.0], "downhill": true, "lies": true, "far": 110.0, "reach": 300.0},  # premium stone: the dip slope faces down the hill and lies along it
	# Stone wave 2: twins of the outcrop (they take its ECO entry, candidates and rolls): the rubble skirt of fallen blocks downhill
	# of its foot, under the high end, and a second, smaller outcrop along the strike, so a hill reads as having bedrock.
	"rock_outcrop_rubble": {"twin": "rock_outcrop", "twin_at": Vector3(0.8, 0.0, 2.7), "twin_scale": Vector2(1.1, 1.3), "twin_follow": 0.8, "range": 95.0,
			"twin_jitter": Vector3(55.0, 1.3, 0.7)},  # stone wave 2b: turned up to 55 degrees, stretched up to 1.3 times one way, shifted 0.7 m
	"rock_outcrop_strike": {"twin": "rock_outcrop", "twin_at": Vector3(10.5, 0.0, 0.6), "twin_flip": true, "twin_scale": Vector2(0.55, 0.85),
			"twin_follow": 0.35, "twin_odds": 0.6, "twin_site": true},
	"rock_scree": {"site": Site.FOOT},
	# M7: scree and broken rock on the steep slopes themselves (same meshes as rock_scree / rock_medium_b).
	"rock_scree_slope": {"slope_min": 24.0, "range": 170.0},
	"rock_shards_slope": {"slope_min": 30.0, "range": 190.0},
	"rock_boulder_moss": {"life": [0.45, 0.85], "forest": [0.45, 0.6], "forest_floor": 0.25, "far": 95.0, "reach": 170.0},
}

# --- Order (M7 nature) ------------------------------------------------------------------------------
# Static, smooth noise fields per face (value noise, see _drift): the forest field (groves vs open
# ground, two octaves, ~75 m and ~30 m) and one species field per community. A kind's "forest" window
# multiplies its chance (dynamic: it is read per candidate from Slot.order, and rich, long-living ground
# widens the groves a little, so seeding and rain still grow trees where a meadow was); its community
# band is folded into the candidate's fixed gate (static), like the drifts.
enum Community { BROAD, DRY, MEADOW }
## Feature size (m) of each community's species field.
const COMMUNITY_SIZE := {Community.BROAD: 62.0, Community.DRY: 46.0, Community.MEADOW: 28.0}
## Soft edge of a community band (on the 0..1 field): where two species meet, they mix.
const BAND_SOFT := 0.07
## Per quality preset (Low, Medium, High, Ultra): view-range and far-LOD distance scale, and the
## ground-cover density scale.
const QUALITY_RANGE: Array[float] = [0.65, 0.85, 1.0, 1.25]
const QUALITY_FAR: Array[float] = [0.7, 0.85, 1.0, 1.3]
const QUALITY_COVER: Array[float] = [0.45, 0.7, 1.0, 1.25]

## Where trees switch to their far LOD (m), and the cross-fade around it.
## Stone: the share of a lying rock's height (the outcrop's) that goes under the ground (wave 2: 0.4 hid most of the dip face).
const OUTCROP_SINK := 0.3
const FAR_BEGIN := 170.0
const FAR_FADE := 30.0
## Far LODs are drawn out to here (m); see terrain.gdshader's distant canopy.
const FAR_REACH := 620.0
## premium vegetation: half a chunk's diagonal (m), plus a little: see _lod_ranges().
const LOD_CHUNK_SLACK := 62.0


static func _factor(k: Kind, channel: int, x: float) -> float:
	var bloom := k.role == Role.GROUND or k.role == Role.BUSH or k.role == Role.TREE
	match channel:
		CH_LIFE:
			if bloom:
				return smoothstep(k.life_lo, k.life_hi, x)
			if k.role == Role.STILLED or k.role == Role.CRYSTAL:
				if k.life_end.size() == 2:
					return 1.0 - smoothstep(k.life_end[0], k.life_end[1], x)
				return 1.0 - smoothstep(0.05, 0.3, x)
			# ROCK: half the spots, or (mossy boulders) following life
			if k.life_hi > k.life_lo:
				return smoothstep(k.life_lo, k.life_hi, x) * 0.9
			return 0.9 if k.site != Site.ANY else 0.5
		CH_MOIST:
			if k.moist_lo < 0.0:
				return 1.0
			if k.moist_lo > k.moist_hi:
				return 1.0 - smoothstep(k.moist_hi, k.moist_lo, x)
			return smoothstep(k.moist_lo, k.moist_hi, x)
		CH_ASH:
			if k.ash_ramp.size() == 3:
				return smoothstep(k.ash_ramp[0], k.ash_ramp[1], x) * k.ash_ramp[2]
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
			if k.basalt_end.size() == 2:
				return 1.0 - smoothstep(k.basalt_end[0], k.basalt_end[1], x)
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
	if h < -9.0:
		return 0
	var mask := 1 << Role.ROCK
	if h < -3.0:
		return mask  # only sea stacks stand in the water
	if life >= 1:
		mask |= (1 << Role.GROUND) | (1 << Role.BUSH) | (1 << Role.TREE)
	if ash >= 110 and life < 115:
		mask |= 1 << Role.STILLED
	if crystal >= 1 and ash >= 120:
		mask |= 1 << Role.CRYSTAL
	return mask


## Spots in a cell differ from its average by up to about this much (bytes), see Kind.may_*.
const CELL_MARGIN := 48


static func _build_tables(k: Kind) -> void:
	k.f_ash.resize(256)
	k.f_life.resize(256)
	k.f_crystal.resize(256)
	k.f_basalt.resize(256)
	k.f_moist.resize(256)
	for v in 256:
		var x := v / 255.0
		k.f_ash[v] = _factor(k, CH_ASH, x)
		k.f_life[v] = _factor(k, CH_LIFE, x)
		k.f_crystal[v] = _factor(k, CH_CRYSTAL, x)
		k.f_basalt[v] = _factor(k, CH_BASALT, x)
		k.f_moist[v] = _factor(k, CH_MOIST, x)
	k.may_ash = _may_table(k.f_ash)
	k.may_life = _may_table(k.f_life)
	k.may_moist = _may_table(k.f_moist)


static func _may_table(f: PackedFloat32Array) -> PackedByteArray:
	var may := PackedByteArray()
	may.resize(256)
	for v in 256:
		for u in range(maxi(v - CELL_MARGIN, 0), mini(v + CELL_MARGIN, 255) + 1):
			if f[u] > 0.0:
				may[v] = 1
				break
	return may

# --- Kinds ---------------------------------------------------------------------------------------

## [mesh with its active materials baked in, local transform, cast_shadow] of a catalog scene, or [].
static func _scene_mesh(scene_path: String) -> Array:
	if not ResourceLoader.exists(scene_path):
		push_warning("scatter: missing scene " + scene_path)
		return []
	var root := (load(scene_path) as PackedScene).instantiate()
	var mi := _find_mesh(root)
	if mi == null:
		root.free()
		return []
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
	var shadow := mi.cast_shadow
	root.free()
	return [baked, local, shadow]


func _load_kind(entry: Dictionary) -> Kind:
	var scene_path := String(entry.get("scene", ""))
	var loaded := _scene_mesh(scene_path)
	if loaded.is_empty():
		return null
	var k := Kind.new()
	k.mesh = loaded[0]
	k.local = loaded[1]
	k.has_local = not k.local.is_equal_approx(Transform3D.IDENTITY)
	k.shadow = loaded[2]
	k.id = String(entry.get("id", scene_path.get_file()))
	var category := String(entry.get("category", "bloom"))
	k.height = float(entry.get("height_m", 2.0))
	k.radius = float(entry.get("radius_m", 1.0))
	k.density = float(entry.get("density_hint", 1.0))
	k.slope_max = deg_to_rad(float(entry.get("slope_max_deg", 30.0)))
	# Small things fade out sooner than big ones.
	# (Big flat rocks, like ledges, by their width.)
	var size := maxf(k.height, k.radius) if category == "rock" and k.height > 1.5 else k.height
	k.view_range = clampf(size * 45.0, 80.0, 650.0)
	# A tile is about 157 m across: split short-range kinds so each MultiMesh is culled on its own.
	k.chunks = 4 if k.view_range < 100.0 else 2 if k.view_range < 250.0 else 1
	# Kinds with a far LOD switch per chunk (the visibility range measures to the chunk's centre),
	# so their chunks are smaller (~80 m) for the switch to follow the distance (40 m chunks switch
	# closer to the distance but cost four times the draws).
	if entry.has("far_scene"):
		k.chunks = 2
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
	var eco: Dictionary = ECO.get(k.id, {})
	if eco.has("twin"):
		# A twin takes its parent's ecology (setup() then gives it the parent's density and scale range).
		var own := eco
		eco = (ECO.get(String(own.twin), {}) as Dictionary).duplicate()
		eco.merge(own, true)
		k.twin_id = String(own.twin)
		k.twin_at = own.get("twin_at", Vector3.ZERO)
		k.twin_flip = own.get("twin_flip", false)
		k.twin_scale = own.get("twin_scale", Vector2.ONE)
		k.twin_follow = own.get("twin_follow", 0.8)
		k.twin_odds = own.get("twin_odds", 1.0)
		k.twin_site = own.get("twin_site", false)
		k.twin_jitter = own.get("twin_jitter", Vector3.ZERO)
		k.twin_wide = roundi(Vector2(k.twin_at.x, k.twin_at.z).length() / 1.5)
	k.role = eco.get("role", k.role)
	var ramp: Array = eco.get("life", LIFE_RAMP.get(k.id, ROLE_LIFE_RAMP.get(k.role, [0.0, 0.0])))
	k.life_lo = ramp[0]
	k.life_hi = ramp[1]
	if eco.has("moist"):
		k.moist_lo = eco.moist[0]
		k.moist_hi = eco.moist[1]
	if eco.has("ash"):
		k.ash_ramp = PackedFloat32Array(eco.ash)
	if eco.has("life_end"):
		k.life_end = PackedFloat32Array(eco.life_end)
	if eco.has("basalt"):
		k.basalt_end = PackedFloat32Array(eco.basalt)
	if eco.has("h"):
		k.h_min = eco.h[0]
		k.h_max = eco.h[1]
	k.slope_min = deg_to_rad(eco.get("slope_min", 0.0))
	k.site = eco.get("site", Site.ANY)
	k.patch = eco.get("patch", 0.0)
	k.spacing = eco.get("spacing", 1)
	k.downhill = eco.get("downhill", false)
	if eco.has("forest"):
		k.forest = PackedFloat32Array(eco.forest)
	k.forest_floor = eco.get("forest_floor", 0.0)
	if eco.has("grove"):
		k.community = eco.grove[0]
		k.band_lo = eco.grove[1]
		k.band_hi = eco.grove[2]
	k.marsh = eco.get("marsh", false)
	if eco.has("range"):
		k.view_range = eco.range
		if not entry.has("far_scene"):
			k.chunks = 4 if k.view_range < 100.0 else 2 if k.view_range < 250.0 else 1
	k.steep_rule = k.role == Role.ROCK and k.site == Site.ANY and k.life_hi <= k.life_lo
	if k.downhill and not eco.get("lies", false):
		k.follow_slope = false  # stands level, its back buried in the slope
	if k.role == Role.GROUND:
		k.shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Far LOD: same materials and instance data, drawn beyond far_begin.
	var far_path := String(entry.get("far_scene", ""))
	if far_path != "":
		var far := _scene_mesh(far_path)
		if not far.is_empty():
			k.far_mesh = far[0]
			k.far_begin = eco.get("far", FAR_BEGIN)
			# Shadows from the far trees still shape the land at mid altitude; small kinds don't cast.
			# (The big rocks too, stone rollout: the far mesh's shadow keeps them on the ground.)
			k.far_shadow = k.shadow if k.role == Role.TREE or (k.role == Role.ROCK and k.height > 2.0) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			# Cheap far meshes reach out to where the terrain's painted canopy (380-560 m) has taken
			# over, so no species fades out before it; dead trees reach across the ash plains.
			k.view_range = maxf(k.view_range, FAR_REACH if k.role == Role.TREE else FAR_REACH * 0.7)
			if eco.has("reach"):
				k.view_range = eco.reach
	# premium vegetation: the shadow proxy and the hand-over per instance (the materials say where it is).
	var shadow_path := String(entry.get("shadow_scene", ""))
	if shadow_path != "" and k.far_mesh:
		var sh := _scene_mesh(shadow_path)
		if not sh.is_empty():
			k.shadow_mesh = sh[0]
			k.shadow_range = k.view_range if k.role == Role.TREE else k.view_range * 0.5
			k.lod_dither = true
			var m0: Material = k.mesh.surface_get_material(k.mesh.get_surface_count() - 1)
			if m0 is ShaderMaterial:
				k.far_begin = float((m0 as ShaderMaterial).get_shader_parameter(&"lod_begin"))
				k.lod_fade = float((m0 as ShaderMaterial).get_shader_parameter(&"lod_fade"))
	k.base_range = k.view_range
	k.base_far = k.far_begin
	_scale_ranges(k)
	if k.role == Role.GROUND:
		k.density *= QUALITY_COVER[_quality]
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
	tile.msig.resize(CELL_COUNT)
	tile.hsig.resize(CELL_COUNT)
	tile.hot.resize(CELL_COUNT)
	return tile


func _new_slot(tile: Tile, k: Kind) -> Slot:
	var slot := Slot.new()
	slot.kind = k
	slot.base = hash([tile.face, tile.rx, tile.ry, k.twin.id if k.twin else k.id, int(data.seed)])  # a twin draws its parent's candidates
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
	return _blocks_of(tile, data._heights[tile.face], data._surface[tile.face], _surface2(tile.face))


## The same from given face arrays (thread-safe: touches nothing else).
static func _blocks_of(tile: Tile, hgt: PackedFloat32Array, surface: PackedByteArray, s2: PackedByteArray) -> Array:
	var n := PlanetData.FACE_SIZE
	var span := n / REGIONS
	var rect := Rect2i(tile.rx * span, 0, span, span)
	var r0 := tile.ry * span * n
	var r1 := r0 + span * n
	var surf := _average(surface.slice(r0 * 4, r1 * 4), rect, Image.FORMAT_RGBA8)
	var heights := _average(hgt.slice(r0, r1).to_byte_array(), rect, Image.FORMAT_RF)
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
	var visit := tile.visit
	while tile.cursor < visit.size():
		var cell := visit[tile.cursor]
		tile.cursor += 1
		var hot_kinds := tile.hot[cell]
		if tile.quick and hot_kinds == 0:
			continue
		var o := cell * 4
		var ash := avg[o]
		var life := avg[o + 1]
		var crystal := avg[o + 3]
		var moist := avg[o + 2] >> 3  # coarse: moisture creeps everywhere as the ground dries
		var basalt := avg_b[o] if not avg_b.is_empty() else 0
		var h := avg_h[cell]
		var moved := tile.seen and absf(h - tile.hsig[cell]) > HEIGHT_EPSILON
		var changed := not tile.seen or moved or ash != tile.sig[o] or life != tile.sig[o + 1] \
				or crystal != tile.sig[o + 2] or basalt != tile.sig[o + 3] or moist != tile.msig[cell]
		if not changed and hot_kinds == 0:
			continue
		tile.sig[o] = ash
		tile.sig[o + 1] = life
		tile.sig[o + 2] = crystal
		tile.sig[o + 3] = basalt
		tile.msig[cell] = moist
		if moved or not tile.seen:
			tile.hsig[cell] = h
		var hot := 0
		var may := _may_grow(ash, life, crystal, h)
		for k in _kinds:
			if not changed and hot_kinds & (1 << k.index) == 0:
				continue  # only the kinds with something due
			var slot: Slot = tile.slots[k.index]
			# Cells far outside the kind's height range (by their average) never qualify.
			var fits := may & (1 << k.role) != 0 and h > k.h_min - 4.0 and h < k.h_max + 4.0 \
					and k.may_ash[ash] != 0 and k.may_life[life] != 0 and k.may_moist[avg[o + 2]] != 0
			if not fits and k.marsh and may & (1 << k.role) != 0 and h > LAND and k.may_ash[ash] != 0:
				# Marsh kinds also take cells with marsh in them, however dry or high (Wetland).
				fits = _cell_marsh(tile, cell) > 0.15
			if slot == null:
				if not fits:
					continue
				slot = _new_slot(tile, k)
				tile.slots[k.index] = slot
			if slot.cell_start[cell] < 0:
				if not fits:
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
		tile.visit = _due_cells(tile)
		return
	var blocks: Array
	var from_pre := false
	if tile.version == _version:
		# Looked at since the data last changed (only some cells need a visit, e.g. exclusions).
		blocks = [tile.block, tile.hblock, tile.bblock]
	elif tile.pre_version == _version:
		blocks = tile.pre
		from_pre = true
		Perf.add(&"scatter.blocks(bg)", tile.pre_usec)
	else:
		var t0 := Time.get_ticks_usec()
		blocks = _tile_blocks(tile)
		Perf.since(&"scatter.blocks", t0)
	tile.pre = []
	var block: PackedByteArray = blocks[0]
	var hblock: PackedByteArray = blocks[1]
	var bblock: PackedByteArray = blocks[2]
	tile.quick = tile.seen and block == tile.block and hblock == tile.hblock and bblock == tile.bblock
	# Only the cells the loop in _run_tile would act on (it would skip the rest).
	if tile.quick:
		tile.visit = _due_cells(tile)
	elif from_pre:
		tile.visit = tile.pre_cells if tile.hot.count(0) == CELL_COUNT else _due_cells(tile, tile.pre_mask)
	else:
		tile.visit = _all_cells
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
	if k.spacing > 1:
		# A lattice of cells (the same density overall, at most one candidate each).
		var mid := k.spacing / 2
		var on := (cell % CELLS) % k.spacing == mid and (cell / CELLS) % k.spacing == mid
		expect = minf(expect * k.spacing * k.spacing, 1.0) if on else 0.0
	var count := int(expect)
	if (_cand_seed(slot, cell, 65535) & 65535) / 65536.0 < expect - count:
		count += 1
	slot.cell_start[cell] = slot.texel.size()
	slot.cell_count[cell] = count
	var s0 := tile.s0 + (cell % CELLS) * tile.cell_st
	var t0 := tile.t0 + (cell / CELLS) * tile.cell_st
	var texel := PackedInt32Array()
	var gate := PackedFloat32Array()
	var order := PackedByteArray()
	texel.resize(count)
	gate.resize(count)
	order.resize(count)
	for j in count:
		var hsh := _cand_seed(slot, cell, j)
		var at := _cand_at(slot, cell, j, count, hsh)
		var s := s0 + at.x * tile.cell_st
		var t := t0 + at.y * tile.cell_st
		texel[j] = mini(int(t * n), n - 1) * n + mini(int(s * n), n - 1)
		gate[j] = (hsh >> 20) / 4096.0
		if k.patch > 0.0:
			# Drifts: outside them the gate rises above 1, so the spot never grows.
			var drift := smoothstep(0.38, 0.62, _drift(tile.face, s, t, k.patch, slot.base))
			gate[j] = gate[j] / maxf(drift, 0.001)
		if k.community >= 0:
			# The species band of its community (static, like the drifts).
			var x := _community(tile.face, s, t, k.community)
			var band := smoothstep(k.band_lo - BAND_SOFT, k.band_lo + BAND_SOFT, x) \
					* (1.0 - smoothstep(k.band_hi - BAND_SOFT, k.band_hi + BAND_SOFT, x))
			if k.band_lo <= 0.0:
				band = 1.0 - smoothstep(k.band_hi - BAND_SOFT, k.band_hi + BAND_SOFT, x)
			elif k.band_hi >= 1.0:
				band = smoothstep(k.band_lo - BAND_SOFT, k.band_lo + BAND_SOFT, x)
			gate[j] = gate[j] / maxf(band, 0.001)
		order[j] = clampi(int(_forest(tile.face, s, t) * 255.0 + 0.5), 0, 255) if not k.forest.is_empty() else 255
	slot.texel.append_array(texel)
	slot.gate.append_array(gate)
	slot.order.append_array(order)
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


## Smooth value noise (0..1) over a face, with features about `size_m` across: where drifts are.
func _drift(face: int, s: float, t: float, size_m: float, salt: int) -> float:
	var scale := data.radius * 2.0 / size_m  # face (s, t) units to lattice cells
	var x := s * scale
	var y := t * scale
	var xi := floori(x)
	var yi := floori(y)
	var fx := x - xi
	var fy := y - yi
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	var a := _lattice(face, xi, yi, salt)
	var b := _lattice(face, xi + 1, yi, salt)
	var c := _lattice(face, xi, yi + 1, salt)
	var d := _lattice(face, xi + 1, yi + 1, salt)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)


static func _lattice(face: int, x: int, y: int, salt: int) -> float:
	return (hash(Vector4i(face, x, y, salt)) & 65535) / 65535.0


## Where candidate j of `count` in a cell stands, as a fraction of the cell (s, t). Trees and bushes
## take one sub-square each of a jittered grid (even spacing: no clumps of trunks, no gaps), the rest
## a plain random spot.
func _cand_at(slot: Slot, cell: int, j: int, count: int, hsh: int) -> Vector2:
	var fx := (hsh & 1023) / 1024.0
	var fy := ((hsh >> 10) & 1023) / 1024.0
	var role := slot.kind.role
	if count < 2 or not (role == Role.TREE or role == Role.BUSH):
		return Vector2(fx, fy)
	var g := ceili(sqrt(float(count)))
	# a per-cell rotation of the sub-squares, so the lattice doesn't line up between cells
	var q := (j + (_cand_seed(slot, cell, 65534) & 255)) % (g * g)
	return Vector2((q % g + 0.15 + 0.7 * fx) / g, (q / g + 0.15 + 0.7 * fy) / g)


## The forest field at face (s, t), 0..1: groves where it is high, meadows and clearings where low.
func _forest(face: int, s: float, t: float) -> float:
	var salt := int(data.seed) * 977 + 31
	var v := _drift(face, s, t, 78.0, salt) * 0.68 + _drift(face, s, t, 31.0, salt + 1) * 0.32
	# value noise bunches around 0.5: stretch it so groves and meadows both get real cores
	return clampf((v - 0.5) * 1.7 + 0.5, 0.0, 1.0)


## A community's species field at face (s, t), 0..1 (stretched like the forest field).
func _community(face: int, s: float, t: float, c: int) -> float:
	var v := _drift(face, s, t, COMMUNITY_SIZE[c], int(data.seed) * 131 + 700 + c)
	return clampf((v - 0.5) * 1.9 + 0.5, 0.0, 1.0)


## A kind's forest factor for a candidate's forest byte, on ground with this life (byte). Rich,
## long-living ground widens the groves (tree and shrub windows shift toward open ground).
static func _forest_factor(k: Kind, order: int, life: int) -> float:
	if k.forest.is_empty():
		return 1.0
	var f := order / 255.0
	if k.role == Role.TREE or k.role == Role.BUSH:
		f += 0.14 * smoothstep(0.78, 1.0, life / 255.0)
	var v: float
	if k.forest.size() == 4:
		v = smoothstep(k.forest[0], k.forest[1], f) * (1.0 - smoothstep(k.forest[2], k.forest[3], f))
	elif k.forest[0] > k.forest[1]:
		v = 1.0 - smoothstep(k.forest[1], k.forest[0], f)
	else:
		v = smoothstep(k.forest[0], k.forest[1], f)
	return k.forest_floor + (1.0 - k.forest_floor) * v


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
	# Wide crowns (the giant oak) also keep clear of cleared ground within half their radius, so they
	# don't spread over huts and paths.
	var wide := roundi(k.radius * 0.5 / 1.5) if k.radius > 8.0 else k.twin_wide
	# Read-only locals (packed arrays are shared until written, so these are not copies).
	var texel := slot.texel
	var gates := slot.gate
	var f_ash := k.f_ash
	var f_life := k.f_life
	var f_crystal := k.f_crystal
	var f_basalt := k.f_basalt
	var f_moist := k.f_moist
	var h_min := k.h_min
	var h_max := k.h_max
	var orders := slot.order
	var ordered := not k.forest.is_empty()
	var marsh_bytes := _cover_bytes(tile.face) if k.marsh else PackedByteArray()
	var marsh_probe := k.marsh and marsh_bytes.is_empty() and data.has_method(&"cover_at") \
			and (not _instant or _marsh_at_setup)
	for c in range(c0, c0 + slot.cell_count[cell]):
		var ti := texel[c]
		var b := ti * 4
		var ash := surf[b]
		var life := surf[b + 1]
		var chance := f_ash[ash] * f_life[life] * f_crystal[surf[b + 3]] * f_moist[surf[b + 2]]
		if has_s2:
			chance *= f_basalt[s2[b]]
		if ordered:
			chance *= _forest_factor(k, orders[c], life)
		var marsh := 0.0
		if k.marsh:
			# Marsh (Wetland, M7 cover state): reeds and willows grow there whatever the site rule
			# says, as long as the ground lives and isn't buried in ash.
			if not marsh_bytes.is_empty():
				marsh = marsh_bytes[b] / 255.0
			elif marsh_probe and f_ash[ash] > 0.0:
				marsh = (data.call(&"cover_at", _texel_dir(tile.face, ti)) as Color).r
			if marsh > 0.2:
				chance = maxf(chance, smoothstep(0.2, 0.55, marsh) * f_ash[ash] * maxf(f_life[life], 0.6))
		var ht := hgt[ti]
		if (ht < h_min or ht > h_max) and not (marsh > 0.2 and ht > LAND and ht < MARSH_H_MAX):
			chance = 0.0
		var g := gates[c]
		var i := slot.inst[c]
		if has_excl and (excl[ti] != 0 or (wide > 0 and _ring_hit(excl, ti, wide))):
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
			if slot.geo[c] != 0 and not (k.marsh and marsh > 0.2 and slot.geo[c] == 2):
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
			if not _birth(tile, slot, ch, cell, c, ash, life, hgt, marsh > 0.2):
				# 2 = only the site rule failed (marsh may still grow it), 1 = unsuitable ground
				slot.geo[c] = 2 if _site_failed else 1
		elif sustain and slot.pend[c] != 0.0:
			slot.pend[c] = 0.0
	return hot


func _birth(tile: Tile, slot: Slot, ch: Chunk, cell: int, c: int, ash: int, life: int,
		hgt: PackedFloat32Array, on_marsh := false) -> bool:
	var row := _place(tile, slot, cell, c - slot.cell_start[cell], hgt, on_marsh, slot.order[c] / 255.0)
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
func _place(tile: Tile, slot: Slot, cell: int, j: int, hgt: PackedFloat32Array, on_marsh := false,
		forest := 1.0) -> PackedFloat32Array:
	var tk := slot.kind
	var k := tk.twin if tk.twin else tk  # a twin is placed as its parent first, then moved (_twin_place)
	_site_failed = false
	var hsh := _cand_seed(slot, cell, j)
	var at := _cand_at(slot, cell, j, slot.cell_count[cell], hsh)
	var s := tile.s0 + ((cell % CELLS) + at.x) * tile.cell_st
	var t := tile.t0 + ((cell / CELLS) + at.y) * tile.cell_st
	_rng.seed = hsh
	var yaw := _rng.randf() * TAU
	var sc := lerpf(k.scale_min, k.scale_max, _rng.randf())
	if k.role == Role.TREE and not k.forest.is_empty():
		# Natural size: young, smaller trees at the grove's edge, the big ones in its heart.
		sc *= lerpf(0.82, 1.1, smoothstep(k.forest[0], minf(k.forest[k.forest.size() - 1] + 0.15, 1.0), forest))
	var vseed := _rng.randf()
	var roll := _rng.randf()
	var h := data._bilinear(hgt, s, t)
	if (h < k.h_min or h > k.h_max) and not (on_marsh and h > LAND and h < MARSH_H_MAX):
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
	if slope > k.slope_max or slope < k.slope_min:
		return PackedFloat32Array()
	if k.steep_rule:
		# Big rocks belong on steep ground; on flats only the small ones lie about.
		var steep := smoothstep(0.35, 0.7, slope)
		if roll > (steep * 0.8 if k.height > 2.5 else 0.25 + steep * 0.6):
			return PackedFloat32Array()
	if k.site != Site.ANY and not on_marsh and not _site_ok(k, hgt, i, h, slope):
		_site_failed = true
		return PackedFloat32Array()
	var up := dir
	if k.follow_slope:
		# (Stone rollout: what lies along the slope already dips 47 degrees: following the hill as well stood it up like a stack of planks.)
		up = up.slerp((dir - es * gs - et * gt).normalized(), 0.35 if k.downhill else 0.8)
	# A right-handed basis (MultiMesh instances get no mirrored-winding fix-up), turned by yaw.
	var x0 := (es - up * up.dot(es)).normalized()
	if k.downhill and gs * gs + gt * gt > 1e-6:
		# Front (+Z) down the slope, a little varied; x0 then lies across the slope.
		var down := -(es * gs + et * gt).normalized()
		yaw = (yaw - PI) * 0.12
		x0 = up.cross(down).normalized()
	var xa := x0 * cos(yaw) + up.cross(x0) * sin(yaw)
	var basis := Basis(xa, up, xa.cross(up)).scaled(Vector3.ONE * sc)
	# Assets extend ~0.4 m below their origin, so the origin goes at ground height (a touch lower on slopes).
	var sink := 0.05 + k.radius * sin(slope) * (0.16 if k.downhill and k.follow_slope else 0.35 if k.role == Role.ROCK else 0.0 if k.follow_slope else 0.25)  # premium stone: what lies along the slope needs little
	if k.downhill and k.follow_slope:
		# Stone send-back: bedrock breaks out of the hill, it isn't set on it. Its lower 40% goes under at every
		# placement, and more on steep ground, where the hill falls away under its low side (the mesh reaches 2.5 m down).
		sink = 0.05 + sc * (k.height * OUTCROP_SINK + k.radius * sin(slope) * 0.3)
	var x := Transform3D(basis, dir * (data.radius + h - sink))
	_placed_h = h
	if tk != k:
		x = _twin_place(tile, tk, k, basis, dir, h, sc, hsh, hgt)
		if x.origin == Vector3.ZERO:
			return PackedFloat32Array()
		k = tk
	if k.has_local:
		x = x * k.local
	var grow := floorf(lerpf(k.grow_min, k.grow_max + 0.999, vseed))
	var bx := x.basis
	return PackedFloat32Array([
		bx.x.x, bx.y.x, bx.z.x, x.origin.x,
		bx.x.y, bx.y.y, bx.z.y, x.origin.y,
		bx.x.z, bx.y.z, bx.z.z, x.origin.z,
		grow + vseed * 0.999, 0.0, 0.0, 0.0])


## Stone wave 2: where twin kind tk of parent p stands, given the parent's placement (basis scaled by sc, at
## dir and ground height h): its offset in the parent's frame, laid on the ground there, front along the parent's
## front (blended with the hill's own fall when it lies downhill). Sets _placed_h. Origin ZERO = not here.
func _twin_place(tile: Tile, tk: Kind, p: Kind, basis: Basis, dir: Vector3, h: float, sc: float, hsh: int,
		hgt: PackedFloat32Array) -> Transform3D:
	var none := Transform3D(Basis(), Vector3.ZERO)
	if ((hsh >> 4) & 255) / 256.0 >= tk.twin_odds:
		return none
	var off := tk.twin_at
	if tk.twin_flip and (hsh >> 12) & 1 == 1:
		off.x = -off.x
	# Stone wave 2b: the rubble skirt is one mesh under every outcrop; a turn, a stretch and a shift per instance hide it.
	var turn := 0.0
	var stretch := 1.0
	if tk.twin_jitter != Vector3.ZERO:
		var hh := hash(hsh ^ 0x5bd1e995)
		off.x += ((hh & 255) / 127.5 - 1.0) * tk.twin_jitter.z
		off.z += (((hh >> 8) & 255) / 127.5 - 1.0) * tk.twin_jitter.z * 0.5
		turn = (((hh >> 16) & 255) / 127.5 - 1.0) * deg_to_rad(tk.twin_jitter.x)
		stretch = pow(tk.twin_jitter.y, ((hh >> 24) & 255) / 127.5 - 1.0)
	var r := data.radius
	var dir2 := (dir * (r + h) + basis * off).normalized()
	var h2 := data.height_at(dir2)
	if h2 < maxf(p.h_min, LAND) or h2 > p.h_max:
		return none
	# the hill at its own spot, from four samples 1.5 m out
	var t1 := (basis.x - dir2 * dir2.dot(basis.x)).normalized()
	var t2 := dir2.cross(t1)
	var step := 1.5
	var g1 := (data.height_at((dir2 * r + t1 * step).normalized()) - data.height_at((dir2 * r - t1 * step).normalized())) / (2.0 * step)
	var g2 := (data.height_at((dir2 * r + t2 * step).normalized()) - data.height_at((dir2 * r - t2 * step).normalized())) / (2.0 * step)
	var slope2 := atan(sqrt(g1 * g1 + g2 * g2))
	if slope2 > tk.slope_max:
		return none
	var f := PlanetData.face_st(dir2)
	var n := PlanetData.FACE_SIZE
	if int(f.x) == tile.face:
		var i2 := clampi(int(f.z * n), 1, n - 2) * n + clampi(int(f.y * n), 1, n - 2)
		var ex: PackedByteArray = _exclusion[tile.face] if not _exclusion.is_empty() else PackedByteArray()
		if ex.size() > i2 and ex[i2] != 0:
			return none
		if tk.twin_site and p.site == Site.RIDGE:
			# The ridge rule without "stands above its surroundings" (only 9 of 421 passed that 10 m along the strike):
			# not in a hollow, not on a knife ridge or a cliff's edge.
			var x2 := i2 % n
			var y2 := i2 / n
			var r6 := _ring(hgt, x2, y2, 6)
			if h2 - r6.z < -0.5 or h2 - r6.x > 4.6 or h2 - _ring(hgt, x2, y2, 3).x > 2.0:
				return none
		elif tk.twin_site and p.site != Site.ANY and not _site_ok(p, hgt, i2, h2, slope2):
			return none
	elif tk.twin_site:
		return none
	var up2 := dir2.slerp((dir2 - t1 * g1 - t2 * g2).normalized(), tk.twin_follow)
	var front := basis.z.normalized()
	if p.downhill and g1 * g1 + g2 * g2 > 1e-6:
		front = (front + (-(t1 * g1 + t2 * g2)).normalized()).normalized()
	front = (front - up2 * up2.dot(front)).normalized()
	if turn != 0.0:
		front = front.rotated(up2, turn)
	var xa := up2.cross(front).normalized()
	var sc2 := sc * lerpf(tk.twin_scale.x, tk.twin_scale.y, ((hsh >> 16) & 255) / 255.0)
	var b2 := Basis(xa * stretch, up2, xa.cross(up2) / stretch).scaled(Vector3.ONE * sc2)
	var sink := 0.04 + tk.radius * sin(slope2) * 0.1
	if tk.twin_site:
		# another outcrop: buried as the parent's rule buries it
		sink = 0.05 + sc2 * (p.height * OUTCROP_SINK + p.radius * sin(slope2) * 0.3)
	_placed_h = h2
	return Transform3D(b2, dir2 * (r + h2 - sink))


## Whether the land around texel i (height h, slope in radians) suits a Site kind. Rings of 8 height
## samples, `r` texels (~1.5 m each) out: shores have sea close by, sea stacks stand off steep land,
## cliffs are steep, scree lies where a steep rise starts, ridges stand above their surroundings.
func _site_ok(k: Kind, hgt: PackedFloat32Array, i: int, h: float, slope: float) -> bool:
	var n := PlanetData.FACE_SIZE
	var x := i % n
	var y := i / n
	match k.site:
		Site.SHORE:
			return _ring(hgt, x, y, 5).x < 0.0
		Site.WATER:
			# Sea shores, and river banks and lake edges (damp ground in a hollow).
			var r := _ring(hgt, x, y, 4)
			return r.x < 0.0 or (r.z > h + 0.4 and h < 8.0)
		Site.SEA:
			var near := _ring(hgt, x, y, 5)
			var wide := _ring(hgt, x, y, 10)
			return near.y > 3.5 and wide.x > -14.0
		Site.BANK:
			# By the sea or a lake (water level close by), in a river channel or damp hollow.
			var r := _ring(hgt, x, y, 5)
			return r.x < 0.3 or r.z > h + 0.35 or h < 1.8
		Site.CLIFF:
			return _ring(hgt, x, y, 4).y - h > 3.0
		Site.FOOT:
			var r := _ring(hgt, x, y, 5)
			return slope < deg_to_rad(26.0) and r.y - h > 5.0 and h - r.x < 2.5
		Site.RIDGE:
			var r := _ring(hgt, x, y, 6)
			# premium stone: not on a cliff's edge or a knife ridge with half of it in the air. Stone send-back: nor where
			# the land falls more than 2 m within the rock's own half-length (~4.5 m): there its root showed, a pale wedge
			# hanging down the ridge's side, and the plates stood against the sky like planks.
			var r3 := _ring(hgt, x, y, 3)
			return h - r.z > 1.0 and h - r.x < 4.6 and h - r3.x < 2.0
	return true


## Whether any of 8 mask texels in a ring `r` texels around texel i is set.
static func _ring_hit(mask: PackedByteArray, i: int, r: int) -> bool:
	var n := PlanetData.FACE_SIZE
	var x := i % n
	var y := i / n
	for q in 8:
		var a := q * PI * 0.25
		if mask[clampi(y + roundi(sin(a) * r), 0, n - 1) * n + clampi(x + roundi(cos(a) * r), 0, n - 1)] != 0:
			return true
	return false


## Height samples in a ring `r` texels around (x, y) on a face: (min, max, mean).
static func _ring(hgt: PackedFloat32Array, x: int, y: int, r: int) -> Vector3:
	var n := PlanetData.FACE_SIZE
	var lo := INF
	var hi := -INF
	var sum := 0.0
	for q in 8:
		var a := q * PI * 0.25
		var xx := clampi(x + roundi(cos(a) * r), 0, n - 1)
		var yy := clampi(y + roundi(sin(a) * r), 0, n - 1)
		var v := hgt[yy * n + xx]
		lo = minf(lo, v)
		hi = maxf(hi, v)
		sum += v
	return Vector3(lo, hi, sum * 0.125)


func _flush(tile: Tile, slot: Slot, index: int) -> void:
	var t0 := Time.get_ticks_usec()
	_flush_chunk(tile, slot, index)
	Perf.since(&"scatter.flush", t0)


func _flush_chunk(tile: Tile, slot: Slot, index: int) -> void:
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
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if k.lod_dither:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mmi.set_instance_shader_parameter(&"lod_role", -1.0)
			_lod_ranges(k, mmi, null)
		elif k.far_mesh:
			mmi.visibility_range_end = k.far_begin
			mmi.visibility_range_end_margin = FAR_FADE
		else:
			mmi.visibility_range_end = k.view_range
			mmi.visibility_range_end_margin = k.view_range * 0.15
		add_child(mmi)
		ch.mmi = mmi
		if k.far_mesh:
			var fmm := MultiMesh.new()
			fmm.transform_format = MultiMesh.TRANSFORM_3D
			fmm.use_custom_data = true
			fmm.mesh = k.far_mesh
			var far := MultiMeshInstance3D.new()
			far.name = mmi.name + "_far"
			far.multimesh = fmm
			far.cast_shadow = k.far_shadow
			far.visibility_range_begin = k.far_begin
			far.visibility_range_begin_margin = FAR_FADE
			far.visibility_range_end = k.view_range
			far.visibility_range_end_margin = k.view_range * 0.15
			far.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			if k.lod_dither:
				far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				far.visibility_range_begin_margin = 0.0
				far.visibility_range_end_margin = 0.0
				far.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
				far.set_instance_shader_parameter(&"lod_role", 1.0)
				_lod_ranges(k, null, far)
			add_child(far)
			ch.far_mmi = far
		if k.shadow_mesh:
			var smm := MultiMesh.new()
			smm.transform_format = MultiMesh.TRANSFORM_3D
			smm.use_custom_data = true
			smm.mesh = k.shadow_mesh
			var sh := MultiMeshInstance3D.new()
			sh.name = mmi.name + "_shadow"
			sh.multimesh = smm
			sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			sh.visibility_range_end = k.shadow_range
			add_child(sh)
			ch.shadow_mmi = sh
	for mmi in [ch.mmi, ch.far_mmi, ch.shadow_mmi]:
		if mmi == null:
			continue
		var mm: MultiMesh = mmi.multimesh
		if mm.instance_count != count:
			mm.instance_count = count
		if count > 0:
			mm.buffer = ch.buf
		mmi.visible = count > 0

