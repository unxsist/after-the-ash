class_name Village
extends Node3D
## A Bloom village laid out around a point on the planet (see the plan of milestone 3, "Village").
##
## Layout (all in a local tangent plane around the heart, metres; see _layout()):
##   - the heart is the flattest dry spot near `center`: the stone fire ring on a trodden plaza with
##     log benches around it; the shrine (a carved stone dais around the sacred tree) beside it
##   - the long hall on the far side of the plaza, then 8-14 round huts in loose rings, doors facing
##     the fire
##   - the spring basin and drying racks between the rings, the woodpile and chopping block out by
##     the trees, terraced fields with crops and willow fences at the edge (damp ground preferred),
##     two totems flanking the main way in, lantern posts along the paths, clutter by the doors
##   - trodden earth paths from every door and work place to the plaza, bending around buildings
## The oases are hilly, so the Bloom build terraces: every building, the plaza and each field stands
## on a levelled platform (turf, trodden earth or tilled soil) edged by a dry-stone retaining wall
## that grows where the ground falls away, with stone steps where a path climbs onto it. Sites are
## chosen for low relief and dry ground; nothing floats (walls and posts reach below the platform).
## Vegetation is kept off buildings, paths and fields via Scatter.add_exclusion().
##
## `pois` lists the places people use (TribeDefs.Poi): {type, pos, up, facing, capacity} plus
## optional `sit` (bench seats) and `building` (an index into `buildings`). `paths` holds the path
## polylines (world positions, on the walking surface) for routing.
##
## Milestone 6, the village grows (VillageGrowth, village_growth.gd): the build starts small (the
## shrine, the fire and plaza, START_HOMES homes, the well, the woodpile, the storehouse and a granary,
## two small fields) and grows where the land is healed: begin_site() picks a plot, builders work_site()
## it through visible stages, and the finished home or field joins the village (its terrace, yard, lights,
## POIs and lane) without rebuilding anything else. Totems, hamlets, field_yield() and save/load live
## there too. `pois`, `buildings`, `paths` and `_terraces` only ever grow (indices stay valid); a finished
## site's SITE POIs stay with capacity 0 and `done`.

signal built
## Milestone 6 (see the plan of milestone 6 and village_growth.gd):
signal home_built(poi_index: int)   ## the new home's first HUT POI
signal field_built(poi_index: int)  ## the new field's first FIELD POI
signal site_changed(site: Dictionary)   ## sites() entry: {id, kind, asset, pos, stage, stage_index, progress, pois}
signal totem_added(poi_index: int)  ## the totem's first TOTEM POI
signal pois_changed  ## POIs were added (or a site's were closed): re-read `pois` from the last count on

## Homes: round huts, two domes grown together, a hut with an annex, a hut with a porch.
const KIT_HUTS := ["hut_small", "hut_medium", "hut_large", "hut_double", "hut_annex", "hut_porch"]
const HUT_WEIGHTS := [0.2, 0.2, 0.1, 0.16, 0.14, 0.2]
const HUT_CAPACITY := {"hut_small": 2, "hut_medium": 3, "hut_large": 4, "hut_double": 5, "hut_annex": 4,
	"hut_porch": 3, "hall": 8}
## Platform radius per asset (metres; the hall's is an ellipse from its wall size; composite buildings,
## the porch hut and the storehouse bring their own ellipse in kit.json, `plat`).
const TERRACE := {"hut_small": 3.35, "hut_medium": 3.95, "hut_large": 4.6, "shrine": 3.75, "fire_ring": 6.3,
	"well": 2.2, "woodpile": 2.1, "drying_rack": 1.9, "drying_shelter": 2.5, "granary": 1.9, "potter_yard": 2.7,
	"weaver_shed": 2.4, "lookout_tower": 2.1}
## Homes' platforms reach this much further out in front of the door: the household's yard.
const YARD := 1.2
## Platform top surface per asset: turf, earth or tilled.
const TERRACE_TOP := {"fire_ring": "plaza", "woodpile": "earth", "drying_rack": "turf", "well": "turf",
	"drying_shelter": "earth", "granary": "earth", "potter_yard": "earth", "weaver_shed": "earth",
	"storehouse": "earth"}
## Work buildings (no household; a work spot or two).
const WORK := ["storehouse", "granary", "drying_shelter", "potter_yard", "weaver_shed", "lookout_tower", "well"]
## Small props drawn as one MultiMesh per kind (they carry no light of their own): id -> view range (m).
const BATCH := {"basket": 170.0, "basket_tall": 170.0, "jar": 170.0, "jar_small": 150.0, "stool": 150.0,
	"planter": 170.0, "firewood": 190.0, "bench": 220.0, "chopping_block": 190.0, "pots_a": 190.0,
	"pots_b": 190.0, "pots_c": 170.0, "pot_tall": 210.0, "ladder": 220.0, "screen": 220.0, "mats": 150.0,
	"tools": 170.0, "canopy": 260.0, "planter_log": 170.0, "trough": 190.0, "carved_post": 260.0,
	"path_edge": 130.0, "path_edge_b": 130.0, "fence": 260.0, "fence_gate": 260.0, "fence_low": 220.0,
	"fence_low_gate": 220.0}
## Batched kinds that cast no shadow (flat or tiny).
const NO_SHADOW := ["mats", "path_edge", "path_edge_b"]
## Homes in the starting village (Milestone 6: it grows from here).
const START_HOMES := 6
## Terraces are looked up through a grid of this cell size (metres), so ground_h() stays cheap as the
## village grows.
const TERR_CELL := 8.0
## Grown ground (terraces, yards, lanes) is meshed per cell of this size, rebuilt when it changes.
const GROW_CELL := 32.0
## Lane points are looked up through a grid of this cell size (metres).
const LANE_CELL := 6.0

var data: PlanetData
var scatter: Scatter
var kit: VillageKit
var life: VillageLife
## Unit direction of the village heart (the fire).
var center := Vector3.UP
var radius_m := 60.0
var pois: Array[Dictionary] = []
## Placed buildings and props: {id, pos (world, on the ground), dir, basis, radius, node, local}.
var buildings: Array[Dictionary] = []
## Path polylines in world space (PackedVector3Array each), for walking routes.
var paths: Array = []
var is_built := false
var hour := 12.0

var _rng := RandomNumberGenerator.new()
var _t := Vector3.RIGHT  # local tangent frame at the heart: x
var _b := Vector3.FORWARD  # y
var _occupied: Array[Vector3] = []  # (x, y, radius) in the local plane
var _dressing := false  # (props wave 2b: _prop's footing and lane tests are for yard props only)
var _yard_skip: Array[int] = []  # (props wave 2: the _occupied entries of the home _compound is dressing; _prop ignores them)
var _excl: Array = []  # [dir, radius]
var _path_jobs: Array = []  # [start Vector2, end Vector2, width]
var _path_widths: Array = []
var _path_local: Array = []  # Array[Vector2] per path
## Batched props: id -> Array[Transform3D] (world), made into MultiMeshes at the end of the layout.
var _batches := {}
## Household yards (worn earth before the door): {at: Vector2, out: Vector2, r: float, top: float}.
var _yards: Array[Dictionary] = []
## Why kitchen-garden spots were turned down (printed with the yards: a hint when there are none).
var _garden_misses := {}
## Homes the village should have (tried first in each slot until placed).
var _wishes: Array = ["hut_double", "hut_porch", "hut_annex", "hut_large", "hut_porch", "hut_double", "hut_medium"]
## Field plots' centres (granaries stand near them).
var _field_spots: Array[Vector2] = []
## Platforms: {center: Vector2, outline: Array[Vector2] (absolute local, CCW), top: float, kind: String,
## rect: bool, uv: [Vector2, Vector2]}
var _terraces: Array[Dictionary] = []

## Milestone 6: growth (sites, totems, hamlets, fields' yield, save and load).
var growth: VillageGrowth
## Every field (the start's and the grown ones): {center, size, along, beds: [[centre, size]], pois, kitchen}.
var _fields: Array[Dictionary] = []
var _terr_grid := {}  # Vector2i -> Array of terrace indices (TERR_CELL)
var _lane_grid := {}  # Vector2i -> Array of Vector3 (x, y, half width) lane points (LANE_CELL)
var _lane_ids := {}  # Vector2i -> Array of path indices through the cell
## The cluster batches and grown ground go to (0 = the village, k = hamlet k): each has its own MultiMeshes
## so their visibility ranges work from their own centre.
var _cluster := 0
var _batch_nodes := {}  # batch key -> MultiMeshInstance3D
var _dirty_batches := {}
## Planting round grown homes (Bloom vegetation models), batched like the props: key -> [[xf, custom]].
var _veg_batches := {}
var _veg_nodes := {}
var _veg_dirty := {}
var _excl_applied := 0  # _excl entries already given to Scatter
## Garden instances by 4 m cell, so a new building can clear the plants under it: [mmi, index, reach].
var _garden_grid := {}
## Grown ground per GROW_CELL cell: {terraces: [], discs: [[local, r, top, wear]], lanes: [path index], nodes: []}.
var _grow_cells := {}
var _dirty_cells := {}
var _lane_mesh := {}  # grown lane (path index) -> its strip's surface arrays (relative to its cell's origin)
## Sizes of everything when the starting village was finished (terraces below this are in the start meshes).
var _start := {}


## Lays the village out around `center_dir` (a unit direction) and builds it. Emits `built` (deferred,
## so callers may connect right after calling).
## M8 integration: see set_tree_decline().
var tree_decline := 0.0
var _decline_tween: Tween

func build(planet: PlanetData, center_dir: Vector3, radius: float, scatter_node: Scatter = null) -> void:
	data = planet
	scatter = scatter_node
	radius_m = radius
	kit = VillageKit.get_kit()
	kit.warm()
	_rng.seed = hash(center_dir) & 0x7fffffff
	center = _find_heart(center_dir.normalized(), radius * 0.3)
	_frame_at(center)
	life = VillageLife.new()
	life.name = "Life"
	life.kit = kit
	add_child(life)
	var t0 := Time.get_ticks_msec()
	_layout()
	var t1 := Time.get_ticks_msec()
	_build_ground()
	var t2 := Time.get_ticks_msec()
	_apply_exclusions()
	life.finish()
	print("village: layout %d ms, ground %d ms, exclusions %d ms" % [t1 - t0, t2 - t1, Time.get_ticks_msec() - t2])
	set_hour(hour)
	life.snap()
	_excl_applied = _excl.size()
	_start = {buildings = buildings.size(), terraces = _terraces.size(), pois = pois.size(), paths = _path_local.size()}
	growth = VillageGrowth.new(self)
	is_built = true
	print("village: %d buildings, %d terraces, %d pois, %d paths" % [buildings.size(), _terraces.size(),
		pois.size(), paths.size()])
	SaveGame.register("village", self)
	# (deferred: Main marks the sacred site's hill with keep_clear() right after building it)
	growth.dev_flags.call_deferred()
	built.emit.call_deferred()


## Milestone 6: room left in finished homes (people), and the total.
func homes_free(occupied: int) -> int:
	return capacity() - occupied


## People the finished homes hold (HUT_CAPACITY per kind; construction sites don't count).
func capacity() -> int:
	var n := 0
	for b in buildings:
		n += int(HUT_CAPACITY.get(b.id, 0))
	return n


## Milestone 6: the tribe asks for a new home or field (kind &"home" | &"field"), near a direction or
## (Vector3.ZERO) wherever the land is best. A home plot is healed, flat enough for a terrace, near water
## and near the village, a hamlet or a "build here" totem; a field is healed, moist ground near homes.
## Lays out the plot (a staked, levelled platform, a lane to it, SITE POIs) and returns its site id, or -1
## when no good plot exists.
func begin_site(kind: StringName, near := Vector3.ZERO) -> int:
	return growth.begin_site(kind, near) if growth else -1


## Milestone 6: construction sites in progress: [{id, kind, asset, pos, stage (StringName), stage_index,
## progress (0..1), work_left (builder-seconds), pois}]. The village starts work buildings (kind &"craft")
## itself as it grows; they also advance slowly without builders.
func sites() -> Array:
	return growth.sites() if growth else []


## Milestone 6: builders add work to a site (amount in builder-seconds: one builder working one game second
## at speed 1). A home takes VillageGrowth.WORK (about a game day for a small crew); it changes stage on its
## own and finishes (home_built / field_built).
func work_site(id: int, amount: float) -> void:
	if growth:
		growth.work_site(id, amount)


## Milestone 6: a totem placed by the player (kind &"prayer" | &"build") at a direction (moved to the
## nearest free spot). Returns its first TOTEM POI index, or -1.
func add_totem(kind: StringName, dir: Vector3) -> int:
	return growth.add_totem(kind, dir) if growth else -1


## Milestone 6: food the fields give right now, in portions per game day (one person eats one portion a
## day), from each field's area and its ground's life, moisture and wetness.
func field_yield() -> float:
	return growth.field_yield() if growth else 0.0


## M8 integration: how far the sacred tree has declined (0 alive .. 1 almost bare): its crown thins and fades. Its two
## materials are its own (VillageKit), so the change is one shader parameter. `secs` > 0 eases there.
func set_tree_decline(v: float, secs := 0.0) -> void:
	if _decline_tween:
		_decline_tween.kill()
		_decline_tween = null
	if secs <= 0.0 or not is_inside_tree():
		_apply_tree_decline(v)
		return
	_decline_tween = create_tween()
	_decline_tween.tween_method(_apply_tree_decline, tree_decline, v, secs).set_trans(Tween.TRANS_SINE)


func _apply_tree_decline(v: float) -> void:
	tree_decline = v
	if kit == null:
		return
	for key: String in ["leaves", "blossom"]:
		var m: ShaderMaterial = kit.materials.get(key) as ShaderMaterial
		if m:
			m.set_shader_parameter(&"decline", v)


func _exit_tree() -> void:
	var systems: Variant = SaveGame.get("_systems")
	if systems is Dictionary and (systems as Dictionary).get("village") == self:
		SaveGame.unregister("village")


## Milestone 6: the save (SaveGame.register("village", self)): the growth log replays on the starting
## village, which the build makes the same from the same world.
func save_state() -> Dictionary:
	return growth.save_state() if growth else {}


func load_state(d: Dictionary) -> void:
	if growth:
		growth.load_state(d)


## Milestone 6: the village never grows within `radius_m` metres of `dir` (the sacred site's hill: Main
## calls this after building the site, before any growth or a save's replay).
func keep_clear(dir: Vector3, radius: float) -> void:
	var p := local_of(dir)
	_occupied.append(Vector3(p.x, p.y, radius))


## Milestone 6 extras: [{id, kind, pos, poi}] for each totem; [{pos, area, quality, yield, kitchen}] for each
## field; [{id, pos}] for each hamlet's hearth.
func totems() -> Array:
	return growth.totems() if growth else []


func fields() -> Array:
	return growth.fields() if growth else []


func hamlets() -> Array:
	return growth.hamlets() if growth else []


func _process(delta: float) -> void:
	if growth:
		growth.tick(delta)


## All POIs of one TribeDefs.Poi type.
func pois_of(type: int) -> Array:
	return pois.filter(func(p: Dictionary) -> bool: return p.type == type)


## Local hour at the village (0..24): fire, smoke and lights follow it.
func set_hour(h: float) -> void:
	hour = fposmod(h, 24.0)
	if life:
		life.set_hour(hour)


# --- Local plane <-> planet --------------------------------------------------------------------

func _frame_at(c: Vector3) -> void:
	center = c
	_t = c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	_b = c.cross(_t)


## Direction for a point (metres) in the tangent plane at the heart.
func dir_at(p: Vector2) -> Vector3:
	var d := p.length()
	if d < 1e-4:
		return center
	var axis := center.cross(_t * p.x + _b * p.y).normalized()
	return center.rotated(axis, d / data.radius)


## Local plane coordinates (metres) of a direction.
func local_of(dir: Vector3) -> Vector2:
	var d := dir.normalized()
	var ang := center.angle_to(d)
	var flat := d - center * center.dot(d)
	if flat.length() < 1e-6:
		return Vector2.ZERO
	flat = flat.normalized() * ang * data.radius
	return Vector2(flat.dot(_t), flat.dot(_b))


## Terrain height (m above sea level) at a local point.
func height(p: Vector2) -> float:
	return data.height_at(dir_at(p))


## Walking surface height: the terrain, or the top of the platform the point stands on.
func ground_h(p: Vector2) -> float:
	var h := height(p)
	for i: int in _terr_grid.get(Vector2i(floori(p.x / TERR_CELL), floori(p.y / TERR_CELL)), []):
		var t: Dictionary = _terraces[i]
		var d := p.distance_to(t.center)
		if d < t.inner or (d < t.reach and _inside(t.outline, p)):
			h = maxf(h, t.top)
	return h


## World position on the walking surface at a local point.
func ground_point(p: Vector2) -> Vector3:
	var d := dir_at(p)
	return d * (data.radius + ground_h(p))


## Terrain relief over a disc: Vector3(max - min, min, max).
func _ground_span(p: Vector2, r: float) -> Vector3:
	var lo := height(p)
	var hi := lo
	for k in 12:
		var a := TAU * k / 12.0
		for f: float in [0.5, 1.0]:
			var h := height(p + Vector2(cos(a), sin(a)) * r * f)
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return Vector3(hi - lo, lo, hi)


## Dry land: well above the sea and not under running water. (`wet_max`: the wetness (surface2 .g) that
## counts as water; growth passes a higher one: the live sim leaves healed soil damp after every shower.)
func _dry(p: Vector2, r := 0.0, wet_max := 0.35) -> bool:
	for q: Vector2 in [p, p + Vector2(r, 0), p - Vector2(r, 0), p + Vector2(0, r), p - Vector2(0, r)]:
		if height(q) < 0.9 or data.surface2_at(dir_at(q)).g > wet_max:
			return false
	return true


func _free(p: Vector2, r: float, gap := 1.0) -> bool:
	for o in _occupied:
		if p.distance_to(Vector2(o.x, o.y)) < r + o.z + gap:
			return false
	return true


## The heart: the spot within `search` metres of `start` with the least relief over the plaza and
## its first ring, preferring the middle.
func _find_heart(start: Vector3, search: float) -> Vector3:
	_frame_at(start)
	var best := Vector2.ZERO
	var best_score := INF
	for ring in 7:
		var r := search * ring / 6.0
		var n := 1 if ring == 0 else 6 + ring * 4
		for k in n:
			var p := Vector2(cos(TAU * k / n), sin(TAU * k / n)) * r
			if height(p) < 1.5:
				continue
			var s1 := _ground_span(p, 6.5)
			var s2 := _ground_span(p, 16.0)
			var score := s1.x + s2.x * 0.35 + r * 0.03
			if score < best_score:
				best_score = score
				best = p
	return dir_at(best)


## Point in polygon (local metres).
static func _inside(poly: Array, p: Vector2) -> bool:
	var inside := false
	var n := poly.size()
	var j := n - 1
	for i in n:
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[j]
		if (a.y > p.y) != (b.y > p.y) and p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x:
			inside = not inside
		j = i
	return inside


# --- Layout ------------------------------------------------------------------------------------

var _clock := 0


func _lap(what: String) -> void:
	var now := Time.get_ticks_msec()
	if now - _clock > 200:
		print("village:   %s %d ms" % [what, now - _clock])
	_clock = now


func _layout() -> void:
	_clock = Time.get_ticks_msec()
	# The heart: fire and plaza, benches around.
	_place("fire_ring", Vector2.ZERO, Vector2(0, 1), 6.3)
	for k in 5:
		var a := TAU * (k + 0.5) / 5.0 + 0.3
		var p := Vector2(cos(a), sin(a)) * 3.4
		_place("bench", p, -p, 0.0, false)
		var seat_dir := -p.normalized()
		for off: float in [-0.6, 0.0, 0.6]:
			_poi(TribeDefs.Poi.FIRE, p + seat_dir.orthogonal() * float(off) - seat_dir * 0.35, -p, 1, {sit = true})
	for k in 10:
		var a := TAU * k / 10.0
		var p := Vector2(cos(a), sin(a)) * 2.3
		_poi(TribeDefs.Poi.FIRE, p, -p, 2)
	_plaza_posts()

	_lap("plaza")
	# The shrine beside the plaza, on the gentlest side.
	var shrine_at := _best_site(13.5, 16.0, 3.75, 1.5, 16)
	if shrine_at == Vector2.INF:
		shrine_at = Vector2(14.5, 0.0)
	var shrine_face := -shrine_at.normalized()
	var shrine := _place("shrine", shrine_at, shrine_face, 3.75)
	_occupied.append(Vector3(shrine_at.x, shrine_at.y, 6.5))  # the sacred tree's crown
	_excl.append([dir_at(shrine_at), 8.0])
	var sb := shrine.basis as Basis
	for s in kit.info("shrine").get("pray", []):
		var wp: Vector3 = shrine.pos + sb * _v3(s.pos)
		_poi_world(TribeDefs.Poi.SHRINE, wp.normalized(), -(sb * _v3(s.out)), 2)
	_path_job(shrine_at + shrine_face * 4.4, Vector2.ZERO, 2.2)

	_lap("shrine")
	# Milestone 6: the village starts small. The long hall, the drying racks, the weaver and the potter and
	# the lookout come later, as it grows (VillageGrowth.CIVIC).
	# The storehouse near the plaza, its wide door toward the fire: the harvest is kept here.
	var store_at := _best_site(16.0, 32.0, _reach("storehouse"), 1.0, 16)
	if store_at == Vector2.INF:
		store_at = _best_site(12.0, 55.0, _reach("storehouse"), 0.5, 60)
	if store_at != Vector2.INF:
		var store := _place("storehouse", store_at, -store_at, _reach("storehouse"))
		_door_paths(store, 1.5)
		_granary_poi(store)
	# A handful of homes round the plaza, doors facing the fire, spread round the ring.
	var placed := _huts([17.5, 27.0], START_HOMES)

	_lap("huts")
	# The spring basin under its little roof, near the plaza, a trough beside it.
	var well_at := _best_site(9.5, 16.0, 2.2, 1.2, 16, shrine_at.angle() + 1.3, 1.6)
	if well_at != Vector2.INF:
		var well := _place("well", well_at, -well_at, 2.2)
		var wp: Vector3 = well.pos + (well.basis as Basis) * _v3(kit.info("well").get("water", [0, 0, -1.5]))
		_poi_world(TribeDefs.Poi.WATER, wp.normalized(), well.pos - wp, 2)
		_path_job(well_at - well_at.normalized() * 2.4, Vector2.ZERO, 1.5)
		var side := well_at.normalized().orthogonal() * (1.0 if _rng.randf() < 0.5 else -1.0)
		var tr_at := well_at + side * 3.1 - well_at.normalized() * 0.6
		if _free(tr_at, 0.8, 0.2):
			_place("trough", tr_at, side.orthogonal(), 0.8)

	_lap("store, well")
	# Two small terraced fields, a granary on stilts beside the first.
	_lay_fields(2)
	_granaries(1)
	_lap("fields")
	if placed < START_HOMES:
		placed += _huts([36.0, 44.0], START_HOMES - placed)
	print("village: %d of %d huts placed" % [placed, START_HOMES])
	_woodpile()
	_entrance()
	_lap("woodpile, entrance")
	_route_paths()
	_lap("paths")
	_lantern_posts()
	_clutter()
	_compounds()
	_carved_posts()
	_lane_edges()
	_grove()
	_lap("posts, clutter, yards, grove")
	_garden()
	_bunting()
	_flush_batches()
	_lap("garden, bunting, batches")


## Homes on rings of radius `rings` (metres), up to `count`, doors facing the fire; returns how many were
## placed. Each slot tries the kinds in a weighted random order and takes the first that fits there (the
## long double huts need the room the small ones don't).
func _huts(rings: Array, count: int) -> int:
	var placed := 0
	for rr: float in rings:
		var slots := int(TAU * rr / 10.0)
		var a0 := _rng.randf() * TAU
		for k: int in _slot_order(slots, count - placed):
			if placed >= count:
				break
			var done := false
			# The distinctive homes first (a wish carries over to the next slot when it doesn't fit).
			var order := _hut_order()
			if not _wishes.is_empty():
				order.erase(_wishes[0])
				order.push_front(_wishes[0])
			for id: String in order:
				for attempt in 7:
					var a := a0 + TAU * (k + _rng.randf_range(-0.4, 0.4)) / slots
					var p := Vector2(cos(a), sin(a)) * (rr + _rng.randf_range(-3.5, 3.5))
					var pc := _plat_center(id, p, -p)
					var pr := _plat_radius(id)
					if pc.length() + pr > radius_m * 0.95 or not _site_ok(pc, pr, 0.6):
						continue
					var hut := _place(id, p, -p, pr, false)
					_occupied.append(Vector3(pc.x, pc.y, pr))
					hut.plat_c = pc
					hut.plat_r = pr
					_hut_pois(hut, id)
					placed += 1
					done = true
					_wishes.erase(id)
					break
				if done:
					break
	return placed


## Slots round a ring in the order to fill them: `want` of them spread evenly round it first (a handful of
## homes shouldn't bunch up on one side of the plaza), then the rest.
static func _slot_order(slots: int, want: int) -> Array:
	var out := []
	if want > 0 and want < slots:
		for i in want:
			var k := int(round(float(i) * slots / want)) % slots
			if not k in out:
				out.append(k)
	for k in slots:
		if not k in out:
			out.append(k)
	return out


## The home kinds in a weighted random order (HUT_WEIGHTS).
func _hut_order() -> Array:
	var ids := KIT_HUTS.duplicate()
	var w: Array = HUT_WEIGHTS.duplicate()
	var out := []
	while not ids.is_empty():
		var x := _rng.randf() * (w.reduce(func(a: float, b: float) -> float: return a + b, 0.0) as float)
		var i := 0
		while i < w.size() - 1 and x > float(w[i]):
			x -= float(w[i])
			i += 1
		out.append(ids[i])
		ids.remove_at(i)
		w.remove_at(i)
	return out


## Centre of an asset's platform in the local plane (at `p`, facing `face`) and the radius of a circle
## round it that holds the whole platform.
func _plat_center(id: String, p: Vector2, face: Vector2) -> Vector2:
	var pl := _plat(id)
	return _plane(p, face, float(pl.x), float(pl.z)) if not pl.is_empty() else p


func _plat_radius(id: String) -> float:
	var pl := _plat(id)
	return maxf(float(pl.a), float(pl.b)) if not pl.is_empty() else 0.0


## A random index from weights.
func _pick(weights: Array) -> int:
	var x := _rng.randf()
	for i in weights.size():
		x -= weights[i]
		if x <= 0.0:
			return i
	return weights.size() - 1


## Relief a platform of radius `r` may stand on (its retaining wall is at most this tall).
static func _max_span(r: float) -> float:
	return clampf(0.8 + 0.4 * r, 1.0, 2.8)


## Is a platform of radius `r` fine at `p`: dry, not too steep, free, inside the village?
func _site_ok(p: Vector2, r: float, gap := 1.2) -> bool:
	if not _free(p, r, gap) or not _dry(p, r):
		return false
	var span := _ground_span(p, r)
	return span.y > 0.7 and span.x <= _max_span(r)


## The best free site on a ring (least relief); `around`/`spread` restrict the angle. INF if none.
func _best_site(r0: float, r1: float, r: float, gap: float, tries: int, around := INF, spread := PI) -> Vector2:
	var best := Vector2.INF
	var best_score := INF
	for k in tries * 3:
		var a := _rng.randf() * TAU if around == INF else around + _rng.randf_range(-spread, spread)
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(r0, r1)
		if not _site_ok(p, r, gap):
			continue
		var score := _ground_span(p, r).x
		if around != INF:
			score += absf(angle_difference(a, around)) * 0.3
		if score < best_score:
			best_score = score
			best = p
	return best


## Places a kit asset at local `p`, its front (door) facing local direction `face`. Assets with a
## platform (TERRACE, the hall) get one levelled at the highest ground under it; others stand on the
## walking surface, sunk a little. `r` reserves space (0 = none). `terrace_idx` >= 0 stands it on a
## platform that already exists (a finished construction site's). Returns the building record.
func _place(id: String, p: Vector2, face: Vector2, r: float, occupy := true, terrace_idx := -2) -> Dictionary:
	var dir := dir_at(p)
	var up := dir
	var basis := _basis_at(dir, face)
	var info := kit.info(id)
	var base_h: float
	var terrace := -1
	if terrace_idx >= 0:
		terrace = terrace_idx
		base_h = float(_terraces[terrace_idx].top)
	elif not _plat(id).is_empty():
		var outline := _outline(id, p, face)
		var top := -INF
		for q in outline:
			top = maxf(top, height(q))
		# (M8 world: more rings than 0 and 0.5: a bump between them poked through the plaza's floor as a mound of grass.)
		for f: float in [0.0, 0.15, 0.3, 0.5, 0.65, 0.8]:
			for q in outline:
				top = maxf(top, height(p.lerp(q, f)))
		# (And a margin: `top` is the highest ground, so there the worn earth laid on the terrain, 10 cm up, came through
		# the floor: the sandy mound beside the plaza's fire.)
		top += 0.18
		var kind: String = TERRACE_TOP.get(id, "turf")
		_add_terrace(p, outline, top, kind)
		terrace = _terraces.size() - 1
		base_h = top
	else:
		base_h = ground_h(p) - (0.04 if r < 1.0 else 0.08)
	var pos := dir * (data.radius + base_h)
	var mi: MeshInstance3D = null
	if BATCH.has(id):
		_batch(id, Transform3D(basis, pos))
	else:
		mi = MeshInstance3D.new()
		mi.name = "%s_%d" % [id, buildings.size()]
		mi.mesh = kit.mesh(id)
		mi.set_instance_shader_parameter("variant", _rng.randf())
		if r < 1.0:
			mi.visibility_range_end = 220.0
			mi.visibility_range_end_margin = 30.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		kit.add_far(mi, id)  # premium buildings
		add_child(mi)
		mi.global_transform = Transform3D(basis, pos)
	var rr: float = info.get("radius", r)
	if occupy and r > 0.0:
		_occupied.append(Vector3(p.x, p.y, maxf(r, rr)))
	# Keep trees well clear of roofs (their crowns are wide); small props only need their footprint.
	var foot: float = info.get("footprint", rr)
	_excl.append([dir, (rr + 5.0) if r > 2.0 else maxf(foot, 0.6)])
	var rec := {id = id, pos = pos, dir = dir, basis = basis, radius = rr, node = mi, local = p, terrace = terrace}
	buildings.append(rec)
	# Lights and smoke that come with the asset.
	if info.has("chimneys"):
		for c in info.chimneys:
			life.add_chimney(pos + basis * _v3(c), up)
	elif info.has("chimney"):
		life.add_chimney(pos + basis * _v3(info.chimney), up)
	if id.begins_with("totem_") and mi:
		# A totem's gourd lantern and ember bowls burn all night.
		rec.owner = life.add_owner([mi], 31.0)
		for l in info.get("lanterns", []):
			_lantern(pos + basis * _v3(l), up, rec.owner, 0.7)
		for l in info.get("lamps", []):
			life.add_halo(pos + basis * _v3(l) + up * 0.08, 0.5, rec.owner, 0.8)
	elif id in KIT_HUTS or id == "hall":
		# A household: its doorways and lanterns go dark at its bedtime; some rise before dawn.
		var bed := 24.6 if id == "hall" else life.random_bedtime()
		var wake := _rng.randf_range(4.4, 5.6) if _rng.randf() < 0.3 else 0.0
		rec.owner = life.add_owner([mi], bed, wake)
		for l in info.get("lanterns", []):
			_lantern(pos + basis * _v3(l), up, rec.owner, 0.8)
		for w in info.get("windows", []):
			# Hearth light through the lattice, and a little of it on the ground outside.
			var wp: Vector3 = pos + basis * _v3(w.pos)
			var wo: Vector3 = basis * _v3(w.out)
			life.add_halo(wp + wo * 0.05, 0.9, rec.owner, 0.75)
			life.add_pool(pos + wo.normalized() * (_v3(w.pos).length() + 1.1), up, wo, "window", 2.6, 0.4, rec.owner, 3.0)
	elif mi and info.has("lanterns"):
		# Lantern posts, the well, the storehouse and the lookout (which keeps its light all night).
		var bed := 31.0 if id == "lookout_tower" else _rng.randf_range(23.8, 25.2)
		rec.owner = life.add_owner([mi], bed)
		for l in info.get("lanterns", []):
			_lantern(pos + basis * _v3(l), up, rec.owner, 1.1 if id == "lantern_post" else 0.8)
	if id == "fire_ring":
		life.add_fire(pos + up * 0.05, up, float(_v3(info.get("light", [0, 0.75, 0])).y))
		# The bonfire's glow seen from afar (through its own smoke).
		life.add_halo(pos + up * 1.0, 2.4, -1, 0.3)
	if id == "shrine":
		# The sacred tree's lanterns and the offering lamps never go out: one soft light under the
		# crown, a glow on the dais, halos on every lamp.
		life.add_light(pos + up * 2.6, 2.2, 12.0)
		life.add_pool(pos + up * 0.6, up, basis.z, "glow", 13.0, 0.35, -1, 5.0)
		for l in info.get("lanterns", []):
			life.add_halo(pos + basis * _v3(l), 0.8)
		for l in info.get("lamps", []):
			life.add_halo(pos + basis * _v3(l) + up * 0.12, 0.55)
			life.add_pool(pos + basis * _v3(l), up, basis.z, "lantern", 2.6, 0.7, -1, 2.5)
	return rec


## The platform an asset stands on, an ellipse in its own frame (Godot local metres, -z = its front):
## {x, z, a, b}, or empty for none. Homes reach further out in front of the door (their yard).
func _plat(id: String) -> Dictionary:
	var info := kit.info(id)
	if info.has("plat"):
		var pl: Dictionary = info.plat
		if info.has("parts"):
			# two domes grown together: their platform also reaches out over the yard
			return {x = pl.x, z = float(pl.z) - YARD * 0.5, a = pl.a, b = float(pl.b) + YARD * 0.5}
		return pl
	if id == "hall":
		var wall: Array = info.get("wall", [6.4, 3.6])
		return {x = 0.0, z = 0.0, a = float(wall[0]) + 1.1, b = float(wall[1]) + 1.1}
	if TERRACE.has(id):
		var r: float = TERRACE[id]
		if id in KIT_HUTS:
			return {x = 0.0, z = -YARD * 0.5, a = r, b = r + YARD * 0.5}
		return {x = 0.0, z = 0.0, a = r, b = r}
	return {}


## How far an asset's platform reaches from its origin (metres; 0 = none).
func _reach(id: String) -> float:
	var pl := _plat(id)
	if pl.is_empty():
		return 0.0
	return Vector2(float(pl.x), float(pl.z)).length() + maxf(float(pl.a), float(pl.b))


## A point in an asset's own frame (Godot local x, z) to the local plane, for an asset at `p` facing
## `face` (Basis.looking_at: its x is face.orthogonal(), its z is -face).
static func _plane(p: Vector2, face: Vector2, x: float, z: float) -> Vector2:
	var fw := face.normalized()
	return p + fw.orthogonal() * x - fw * z


## Platform outline (absolute local points, counter-clockwise) for an asset at `p` facing `face`.
func _outline(id: String, p: Vector2, face: Vector2) -> Array:
	var out: Array = []
	var pl := _plat(id)
	var a := float(pl.a)
	var b := float(pl.b)
	var n := clampi(int(PI * (a + b) / 0.7), 40, 64)
	var seed := _rng.randf() * TAU
	for k in n:
		var ang := TAU * k / n
		var wob := 1.0 + 0.035 * sin(ang * 3.0 + seed) + 0.02 * sin(ang * 7.0 + seed * 2.0)
		out.append(_plane(p, face, float(pl.x) + cos(ang) * a * wob, float(pl.z) + sin(ang) * b * wob))
	if not _ccw(out):
		out.reverse()
	return out


static func _ccw(poly: Array) -> bool:
	var s := 0.0
	for i in poly.size():
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % poly.size()]
		s += a.x * b.y - b.x * a.y
	return s > 0.0


func _add_terrace(p: Vector2, outline: Array, top: float, kind: String, uv := [Vector2(1, 0), Vector2(0, 1)]) -> int:
	var reach := 0.0
	var inner := INF
	for q in outline:
		reach = maxf(reach, p.distance_to(q))
		inner = minf(inner, p.distance_to(q))
	# (`inner`: surely inside within it, so ground_h() skips the polygon test there)
	_terraces.append({center = p, outline = outline, top = top, kind = kind, reach = reach + 0.1, uv = uv,
		inner = inner * 0.88})
	var idx := _terraces.size() - 1
	var r := reach + 0.1
	for j in range(floori((p.y - r) / TERR_CELL), floori((p.y + r) / TERR_CELL) + 1):
		for i in range(floori((p.x - r) / TERR_CELL), floori((p.x + r) / TERR_CELL) + 1):
			var key := Vector2i(i, j)
			if not _terr_grid.has(key):
				_terr_grid[key] = []
			_terr_grid[key].append(idx)
	return idx


## Basis of an asset standing at a direction, its front (Godot -Z) facing local direction `face`.
func _basis_at(dir: Vector3, face: Vector2) -> Basis:
	var fwd3 := _t * face.x + _b * face.y
	fwd3 = (fwd3 - dir * dir.dot(fwd3)).normalized()
	return Basis.looking_at(fwd3, dir)


## Door POIs, a light at each door and (`path`) the path from the door to the plaza. Returns the first
## HUT POI's index.
func _hut_pois(rec: Dictionary, id: String, path := true) -> int:
	var b: Basis = rec.basis
	var info := kit.info(id)
	var doors: Array = info.get("doors", [])
	var first := pois.size()
	var bi := buildings.size() - 1  # (called right after _place)
	for d in doors:
		var wp: Vector3 = rec.pos + b * _v3(d.pos)
		var out: Vector3 = b * _v3(d.out)
		var cap := ceili(float(HUT_CAPACITY.get(id, 3)) / maxi(doors.size(), 1))
		_poi_world(TribeDefs.Poi.HUT, wp.normalized(), out, cap, {building = bi})
		# Hearth light spilling out of the doorway onto the ground, and the doorway's glow from afar.
		var up: Vector3 = rec.dir
		var doorway := wp - out * 0.9
		life.add_pool(doorway + out * 1.75, up, out, "door", 5.2, 0.85, rec.owner, 3.2)
		life.add_halo(doorway + up * 0.95 + out * 0.15, 1.5, rec.owner, 0.55)
		if path:
			_path_job(local_of(wp) + _flat(out) * 0.3, Vector2.ZERO, 1.5)
	return first


## A hanging lantern at `at` (world): a halo, and a small pool of light on the ground under it.
func _lantern(at: Vector3, up: Vector3, owner: int, pool := 1.0) -> void:
	life.add_halo(at, 0.8, owner)
	var g := at.normalized() * (data.radius + ground_h(local_of(at)))
	life.add_pool(g, up, _t, "lantern", 3.2 * pool, 0.6 * pool, owner, 3.0)


func _lay_fields(count := 3) -> void:
	var made := 0
	var r := radius_m
	for attempt in 120:
		if made >= count:
			break
		var a := _rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(r * 0.6, r * 0.85)
		# (small plots to start with: the village lays out more as it grows)
		var size := Vector2(_rng.randf_range(6.0, 7.6), _rng.randf_range(3.8, 4.8))
		var rad := size.length() * 0.5 + 0.7
		if not _free(p, rad, 1.0) or not _dry(p, rad):
			continue
		var span := _ground_span(p, rad)
		if span.x > 3.2 or span.y < 0.9:
			continue
		# Damp ground is better: take dry spots only when running out of tries.
		var moist := data.surface_at(dir_at(p)).b
		if moist < 0.22 and attempt < 50:
			continue
		_make_field(p, size, Vector2(-sin(a), cos(a)))
		_field_spots.append(p)
		made += 1


func _make_field(p: Vector2, size: Vector2, along: Vector2) -> void:
	_occupied.append(Vector3(p.x, p.y, size.length() * 0.5 + 0.7))
	var plan := _field_beds(p, size, along)
	var xforms: Dictionary = {}
	for bed: Dictionary in plan:
		_crop_bed(bed.c, bed.size, along, along.orthogonal(), bed.a, bed.b, xforms)
	_excl.append([dir_at(p), size.length() * 0.5 + 1.5])
	for k in xforms:
		_multimesh(k, xforms[k], 200.0)
	var first_poi := pois.size()
	_field_fence(p, size, along)
	_fields.append({center = p, size = size, along = along, beds = plan, pois = range(first_poi, pois.size()),
		kitchen = false})


## A field's beds: terraced, the plot steps down the slope in beds, each levelled on its own dry-stone
## platform (split across whichever axis falls more); neighbouring beds grow different things.
## [{c: centre, size, a, b: crop kinds}]
func _field_beds(p: Vector2, size: Vector2, along: Vector2) -> Array:
	var across := along.orthogonal()
	var fall_along := absf(height(p + along * size.x * 0.5) - height(p - along * size.x * 0.5))
	var fall_across := absf(height(p + across * size.y * 0.5) - height(p - across * size.y * 0.5))
	var split_across := fall_across >= fall_along
	var fall := maxf(fall_along, fall_across)
	var beds := clampi(int(round(fall / 0.45)) + 1, 2, 4)
	var crops := ["crop_grain", "crop_bean", "crop_squash", "crop_chard"]
	var first := _rng.randi() % crops.size()
	var gap := 0.3
	var out := []
	for bi in beds:
		# The bed's centre and size in the plot frame (x along, y across).
		var bsize := size
		var boff := Vector2.ZERO
		if split_across:
			bsize.y = (size.y - gap * (beds - 1)) / beds
			boff.y = -size.y * 0.5 + bsize.y * 0.5 + bi * (bsize.y + gap)
		else:
			bsize.x = (size.x - gap * (beds - 1)) / beds
			boff.x = -size.x * 0.5 + bsize.x * 0.5 + bi * (bsize.x + gap)
		var kind_a: String = crops[(first + bi) % crops.size()]
		var kind_b: String = crops[(first + bi + 2) % crops.size()] if _rng.randf() < 0.35 else kind_a
		out.append({c = p + along * boff.x + across * boff.y, size = bsize, a = kind_a, b = kind_b})
	return out


## A field's willow fence with a gate toward the village (or `hub`), its lane, and six farm spots.
func _field_fence(p: Vector2, size: Vector2, along: Vector2, hub := Vector2.ZERO) -> void:
	var across := along.orthogonal()
	# Willow fence round the whole plot with a gate toward the village.
	var fx := size.x * 0.5 + 0.75
	var fy := size.y * 0.5 + 0.75
	var toward := (hub - p).normalized()
	var sides := [[Vector2(-fx, -fy), Vector2(fx, -fy)], [Vector2(fx, -fy), Vector2(fx, fy)],
		[Vector2(fx, fy), Vector2(-fx, fy)], [Vector2(-fx, fy), Vector2(-fx, -fy)]]
	var gate_side := 0
	var best := -INF
	for si in 4:
		var mid: Vector2 = (sides[si][0] + sides[si][1]) * 0.5
		var w := along * mid.x + across * mid.y
		var score := w.normalized().dot(toward)
		if score > best:
			best = score
			gate_side = si
	for si in 4:
		var a: Vector2 = sides[si][0]
		var b: Vector2 = sides[si][1]
		var wa := p + along * a.x + across * a.y
		var wb := p + along * b.x + across * b.y
		_fence_run(wa, wb, si == gate_side)
		if si == gate_side:
			var gate := (wa + wb) * 0.5
			_path_job(gate + (gate - p).normalized() * 0.2, hub, 1.2, hub)
	# Farm spots between the rows.
	for i in 6:
		var lp := p + along * _rng.randf_range(-size.x * 0.4, size.x * 0.4) + across * _rng.randf_range(-size.y * 0.4, size.y * 0.4)
		_poi(TribeDefs.Poi.FIELD, lp, along * (1.0 if i % 2 else -1.0), 1)


## Fence segments from `a` to `b` (local metres); with a gate in the middle when `gate`. `low`: the
## knee-high yard fence.
func _fence_run(a: Vector2, b: Vector2, gate: bool, low := false) -> void:
	var fid := "fence_low" if low else "fence"
	var seg_len: float = kit.info(fid).get("length", 2.4)
	var L := a.distance_to(b)
	if L < 0.3:
		return
	var n := maxi(1, int(round(L / seg_len)))
	var dirv := (b - a) / L
	var gate_i := n / 2 if gate else -1
	for i in n:
		var c := a + dirv * (L * (i + 0.5) / n)
		var d := dir_at(c)
		# The panel runs along its local x: align it with the run and stretch it to close the gaps.
		var x3 := _flat3(dirv)
		x3 = (x3 - d * d.dot(x3)).normalized()
		var nb := Basis(x3 * (L / n / seg_len), d, x3.cross(d))
		_batch(fid + "_gate" if i == gate_i else fid, Transform3D(nb, d * (data.radius + ground_h(c) - 0.04)))
		_excl.append([d, 0.6])


func _woodpile() -> void:
	# Out by the trees: high life just beyond the spot.
	var best := Vector2.INF
	var best_score := -INF
	for k in 160:
		var a := _rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(radius_m * 0.35, radius_m * 0.85)
		if not _site_ok(p, 2.1, 0.8):
			continue
		var life_v := data.surface_at(dir_at(p * 1.15)).g - _ground_span(p, 2.1).x * 0.1
		if life_v > best_score:
			best_score = life_v
			best = p
	if best == Vector2.INF:
		return
	var face := -best.normalized()
	var pile := _place("woodpile", best, face, 2.1)
	var block_at := best + face * 1.4 + face.orthogonal() * 1.1
	_place("chopping_block", block_at, face, 0.0, false)
	for w in kit.info("woodpile").get("work", []):
		var wp: Vector3 = pile.pos + (pile.basis as Basis) * _v3(w)
		_poi_world(TribeDefs.Poi.WOODPILE, wp.normalized(), pile.pos - wp, 2)
	var bp := dir_at(block_at + face * 0.9)
	_poi_world(TribeDefs.Poi.WOODPILE, bp, dir_at(block_at) - bp, 1)
	_path_job(best + face * 2.3, Vector2.ZERO, 1.1)


func _entrance() -> void:
	# The way in: low ground at the village edge, away from the shrine, clear of buildings.
	var best_a := 0.0
	var best := INF
	var shrine_a := 0.0
	for rec in buildings:
		if rec.id == "shrine":
			shrine_a = (rec.local as Vector2).angle()
	for k in 36:
		var a := TAU * k / 36.0
		var p := Vector2(cos(a), sin(a)) * radius_m * 0.62
		var score := _ground_span(p, 2.5).x + height(p) * 0.15
		score += 3.0 if absf(angle_difference(a, shrine_a)) < 1.0 else 0.0
		if not _free(p, 3.0, 0.5) or not _dry(p):
			score += 10.0
		if score < best:
			best = score
			best_a = a
	var dirv := Vector2(cos(best_a), sin(best_a))
	var at := dirv * radius_m * 0.6
	for sgn: float in [-1.0, 1.0]:
		var tp: Vector2 = at + dirv.orthogonal() * 2.4 * float(sgn)
		if _free(tp, 0.7, 0.2):
			_place("totem_round" if sgn < 0.0 else "totem_plank", tp, dirv, 0.7)
	_path_job(at + dirv * 8.0, Vector2.ZERO, 2.4)


func _lantern_posts() -> void:
	var n := 0
	for pts in _path_local:
		if pts.size() < 8:
			continue
		var i: int = pts.size() / 2
		var p: Vector2 = pts[i]
		var tangent: Vector2 = pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]
		var side := tangent.normalized().orthogonal() * 1.2
		var at := p + side
		if not _free(at, 0.4, 0.2):
			at = p - side
		if not _free(at, 0.4, 0.2) or at.length() < 8.0:
			continue
		_place("lantern_post", at, -side, 0.4)
		n += 1
		if n >= 8:
			break


func _clutter() -> void:
	for rec in buildings.duplicate():
		if rec.id in KIT_HUTS or rec.id == "hall":
			_clutter_home(rec)
	# Stools, baskets, pots and planters round the plaza.
	for k in 10:
		var a := TAU * (k + _rng.randf_range(0.2, 0.8)) / 10.0
		var at := Vector2(cos(a), sin(a)) * _rng.randf_range(4.8, 5.6)
		# (props send-back: these weren't checked against anything, and a prop-check found 7 of the 10 on a lane's mouth or in
		# a plaza post. Now they skip a spot that touches a lane, a post or another prop. No random draws are skipped.)
		var pid: String = ["stool", "planter", "pots_b", "basket", "pots_a"][k % 5]
		var foot := _prop_reach(pid)
		# (if the spot is taken, slide round the ring a little, either way)
		for j in 7:
			var t := at.rotated([0.0, 0.1, -0.1, 0.2, -0.2, 0.3, -0.3][j])
			if not _near_lane(t, foot) and _clear_of_things(t, foot):
				_place(pid, t, -t, 0.0, false)
				break


## How far a small prop reaches from its origin on the ground: its mesh's half extent (props send-back: the
## footprint * 0.6 and radius * 0.7 it used were smaller than the meshes, so a stool still stood against a jar).
func _prop_reach(id: String) -> float:
	var r := maxf(float(kit.info(id).get("footprint", 0.0)) * 0.6, float(kit.info(id).get("radius", 0.3)) * 0.7)
	var m := kit.mesh(id)
	if m != null:
		var bb := m.get_aabb()
		var c := Vector2(bb.get_center().x, bb.get_center().z).length()
		r = maxf(r, 0.5 * maxf(bb.size.x, bb.size.z) * 0.92 + c)
	return r


## No placed thing within reach of `p` (small things by their mesh, big ones by their radius).
func _clear_of_things(p: Vector2, reach: float) -> bool:
	for b in buildings:
		var d := p.distance_to(b.local)
		if d > reach + 6.0:
			continue
		var big := float(b.radius) >= 2.0
		if d < reach + (float(b.radius) * 0.8 if big else _prop_reach(b.id)) + 0.05:
			return false
	return true


## Clutter by a home's doors (jars, baskets, stools, planters) and firewood against its wall.
func _clutter_home(rec: Dictionary) -> void:
	var items := ["jar", "jar_small", "basket", "basket_tall", "stool", "planter", "planter", "pots_c", "planter_log",
		"basket"]
	var info := kit.info(rec.id)
	var here: Array[Vector3] = []  # premium props: what's already by these doors (a stool stood in a pot)
	for d in info.get("doors", []):
		var out := _flat((rec.basis as Basis) * _v3(d.out))
		var door := local_of((rec.pos as Vector3) + (rec.basis as Basis) * _v3(d.pos))
		for sgn: float in [-1.0, 1.0]:
			if _rng.randf() < 0.25:
				continue
			for k in _rng.randi_range(1, 3):
				var along: Vector2 = out.orthogonal() * float(sgn) * (1.3 + 0.45 * k + _rng.randf_range(-0.1, 0.15))
				var at: Vector2 = door - out * 0.6 + along + out * _rng.randf_range(-0.1, 0.15)
				var id: String = items[_rng.randi() % items.size()]
				var turn := _rng.randf_range(-1.0, 1.0)
				var r_c := _prop_reach(id)
				var clear := true
				for h: Vector3 in here:
					clear = clear and at.distance_to(Vector2(h.x, h.y)) > r_c + h.z
				if not clear or _in_parts(rec, at, r_c * 0.5) or at.distance_to(rec.local) - r_c * 1.15 < float(info.get("wall", [0.0])[0]) - 0.12 or not _clear_of_small(at, r_c) or not _clear_of_walls(at, r_c) or not _level_footing(_footprint(id, at, out.rotated(turn))):
					continue
				here.append(Vector3(at.x, at.y, r_c))
				_place(id, at, out.rotated(turn), 0.0, false)
				_occupied.append(Vector3(at.x, at.y, r_c))
	# Firewood stacked against the wall round the side.
	if rec.id in KIT_HUTS and _rng.randf() < 0.7:
		var b: Basis = rec.basis
		var side := _flat(b * Vector3(1.0 if _rng.randf() < 0.5 else -1.0, 0.0, 0.0))
		var wall: float = float(info.get("wall", [3.0])[0])
		# (props wave 2b: at wall + 0.32 the stack stood 0.22 m into the wall and half over the platform's rim. Now further out,
		# and it slides round the wall, either way, until it stands wholly on one level, off the lanes.)
		for turn: float in [0.0, 0.3, 0.6, -0.3, 0.9, -0.6, 1.2]:
			var dv := side.rotated(turn * signf(side.cross(_flat(b * Vector3(0, 0, 1)))))
			var at: Vector2 = (rec.local as Vector2) + dv * (wall + 0.44)
			var fp := _footprint("firewood", at, dv)
			if not _in_parts(rec, at, 0.5) and _level_footing(fp) and not _fp_on_lane(fp) and _clear_of_small(at, 0.55):
				_place("firewood", at, dv, 0.0, false)
				_occupied.append(Vector3(at.x, at.y, 0.55))
				break


func _grove() -> void:
	var made := 0
	for k in 48:
		var a := TAU * k / 48.0 + _rng.randf_range(-0.05, 0.05)
		var p := Vector2(cos(a), sin(a)) * radius_m * _rng.randf_range(0.85, 1.05)
		if not _dry(p) or not _free(p, 1.0, 0.5):
			continue
		if data.surface_at(dir_at(p)).g < 0.45:
			continue
		_poi(TribeDefs.Poi.GROVE, p, p, 2)
		made += 1
		if made >= 8:
			break


# --- The garden --------------------------------------------------------------------------------

## Ground classes on the garden raster (1 m cells over the village disc).
enum Cell { FREE, PATH, BUILT, FIELD, RIM, OUT }
const GARDEN_STEP := 1.0

var _cells := PackedByteArray()
var _cells_n := 0
var _lawn := PackedFloat32Array()


## The village's own planting. The clearing is kept free of the wild scatter (see _apply_exclusions),
## so the Bloom plant it themselves: grass and flower drifts along the paths and round the platforms,
## shrubs at the foot of the retaining walls, blossom trees between the huts, cypresses flanking the
## way in, young beeches where the clearing meets the wild wood.
func _garden() -> void:
	_raster()
	_lawn_cover()
	var noise := FastNoiseLite.new()
	noise.seed = _rng.randi()
	noise.frequency = 0.07
	noise.fractal_octaves = 3
	var grass: Array = []
	var flowers: Array = []
	var ferns: Array = []
	# The unmown meadow: tall grass in waves, wildflowers in drifts of one kind (daisies, buttercups,
	# lupins), short trodden grass along the lanes and round the yards.
	var meadow := {"meadow_grass": [], "meadow_daisy": [], "meadow_buttercup": [], "meadow_lupin": []}
	var kinds := FastNoiseLite.new()
	kinds.seed = _rng.randi()
	kinds.frequency = 0.045
	var tall := FastNoiseLite.new()
	tall.seed = _rng.randi()
	tall.frequency = 0.09
	tall.fractal_octaves = 2
	var R := radius_m
	var n := _cells_n
	for j in n:
		for i in n:
			var c := _cells[j * n + i]
			if c == Cell.OUT or c == Cell.PATH or c == Cell.BUILT or c == Cell.FIELD:
				continue
			var p := _cell_center(i, j) + Vector2(_rng.randf_range(-0.45, 0.45), _rng.randf_range(-0.45, 0.45))
			var d := p.length()
			var lawn := _lawn[j * n + i]
			if d > R * 1.02 or (c != Cell.RIM and lawn < 0.4):
				# Ferns and tall grass where the meadow frays into the wood.
				if lawn > 0.12 and lawn < 0.4 and _rng.randf() < 0.3:
					ferns.append(_veg_xf(p, 0.7, 1.2))
				elif lawn > 0.2 and _rng.randf() < 0.4:
					meadow.meadow_grass.append(_veg_xf(p, 0.7, 1.0))
				continue
			var drift := noise.get_noise_2d(p.x, p.y)
			var edge := _cell_near(i, j, Cell.PATH) or _cell_near(i, j, Cell.BUILT) or _cell_near(i, j, Cell.FIELD)
			var kind := kinds.get_noise_2d(p.x, p.y)
			var flower_id := "meadow_daisy" if kind < -0.12 else ("meadow_buttercup" if kind < 0.16 else "meadow_lupin")
			if c == Cell.RIM:
				# The turf ring round a hut, outside its wall: flowers against the daub.
				if _rng.randf() < 0.45:
					meadow[flower_id].append(_veg_xf(p, 0.55, 0.8))
				elif _rng.randf() < 0.5:
					flowers.append(_veg_xf(p, 0.55, 0.9))
				continue
			if edge:
				# Trodden edges: short grass and a few flowers.
				if _rng.randf() < 0.7:
					grass.append(_veg_xf(p, 0.6, 1.0))
				if _rng.randf() < 0.18:
					meadow[flower_id].append(_veg_xf(p + Vector2(0.3, 0.2), 0.5, 0.75))
				continue
			# Flower drifts.
			var f_chance := smoothstep(0.0, 0.4, drift) * 0.95
			if _rng.randf() < f_chance:
				meadow[flower_id].append(_veg_xf(p, 0.7, 1.1))
				if _rng.randf() < f_chance * 0.6:
					meadow[flower_id].append(_veg_xf(_cell_center(i, j) + Vector2(_rng.randf_range(-0.5, 0.5),
						_rng.randf_range(-0.5, 0.5)), 0.6, 1.0))
			# Tall grass in waves, short grass between.
			var t := smoothstep(-0.35, 0.25, tall.get_noise_2d(p.x, p.y))
			for k in (1 if t < 0.6 else 2):
				if _rng.randf() < 0.2 + 0.5 * t:
					meadow.meadow_grass.append(_veg_xf(_cell_center(i, j) + Vector2(_rng.randf_range(-0.5, 0.5),
						_rng.randf_range(-0.5, 0.5)), lerpf(0.55, 0.85, t), lerpf(0.8, 1.25, t)))
			if _rng.randf() < 0.3 + 0.4 * (1.0 - t):
				grass.append(_veg_xf(p, 0.7, 1.15))
	_plant("bloom_grass", grass, 110.0, false)
	_plant("bloom_flowers", flowers, 160.0, false)
	_plant("bloom_ferns", ferns, 130.0, false)
	for id: String in meadow:
		if id == "meadow_grass":
			# M7 nature: the tall-grass waves use the painted bloom_tallgrass (green blades, coverage-kept
			# alpha); the kit's straw plumes read as pale, fuzzy blobs from the village camera.
			_plant("bloom_tallgrass", meadow[id], 135.0, false)
			continue
		_plant_kit(id, meadow[id], 170.0)

	# Shrubs at the foot of the platforms, on the side away from the door.
	var shrubs := {"bloom_bush_wide": [], "bloom_bush_round": []}
	for rec in buildings:
		if not (rec.id in KIT_HUTS or rec.id == "hall" or rec.id == "shrine"):
			continue
		var c: Vector2 = rec.local
		var tr: float = _reach(rec.id) if rec.id != "shrine" else TERRACE.shrine
		var door := _flat((rec.basis as Basis) * Vector3(0, 0, -1))
		for k in _rng.randi_range(2, 4):
			var a := door.angle() + PI + _rng.randf_range(-1.6, 1.6)
			var q := c + Vector2(cos(a), sin(a)) * (tr + _rng.randf_range(0.7, 1.4))
			if _garden_free(q, 0.8):
				var id := "bloom_bush_wide" if _rng.randf() < 0.6 else "bloom_bush_round"
				shrubs[id].append(_veg_xf(q, 0.55, 0.85))
	# Blossom trees between the huts: well clear of the roofs and the paths.
	var trees := {"bloom_blossom": [], "bloom_cypress": [], "bloom_beech": []}
	var spots: Array[Vector2] = []
	for k in 260:
		if trees.bloom_blossom.size() >= 7:
			break
		var a := _rng.randf() * TAU
		var q := Vector2(cos(a), sin(a)) * _rng.randf_range(11.0, R * 0.8)
		if not _garden_free(q, 2.4) or not _tree_clear(q, 3.4, spots, 7.5):
			continue
		spots.append(q)
		trees.bloom_blossom.append(_veg_xf(q, 0.62, 0.8, 0.12))
	# Cypresses flanking the way in, beyond the totems, and a pair behind the shrine.
	var totems: Array = buildings.filter(func(b: Dictionary) -> bool: return b.id.begins_with("totem"))
	if totems.size() == 2:
		var axis: Vector2 = ((totems[0].local as Vector2) + (totems[1].local as Vector2)).normalized()
		for tb in totems:
			var t: Vector2 = tb.local
			var side := (t - axis * axis.dot(t)).normalized()
			for f: float in [3.5, 7.5]:
				var q := t + axis * f + side * 0.9
				if _garden_free(q, 0.9):
					trees.bloom_cypress.append(_veg_xf(q, 0.62, 0.8, 0.05))
	for rec in buildings:
		if rec.id == "shrine":
			var sh: Vector2 = rec.local
			var back := sh.normalized()
			for sgn: float in [-1.0, 1.0]:
				var q := sh + back * 6.0 + back.orthogonal() * 3.6 * sgn
				if _garden_free(q, 1.0):
					trees.bloom_cypress.append(_veg_xf(q, 0.7, 0.85, 0.05))
	# Young beeches where the clearing meets the wood.
	for k in 120:
		if trees.bloom_beech.size() >= 9:
			break
		var a := _rng.randf() * TAU
		var q := Vector2(cos(a), sin(a)) * _rng.randf_range(R * 0.78, R * 1.0)
		if not _garden_free(q, 1.8) or not _tree_clear(q, 3.0, spots, 6.0):
			continue
		spots.append(q)
		trees.bloom_beech.append(_veg_xf(q, 0.55, 0.8, 0.1))
	for id in shrubs:
		_plant(id, shrubs[id], 320.0, true)
	for id in trees:
		_plant_tree(id, trees[id])
	_composed_planting(spots, trees.bloom_blossom.size())
	print("village: garden %d grass, %d flowers, %d ferns, meadow %s, %d shrubs, %d trees" % [grass.size(), flowers.size(),
		ferns.size(), meadow.keys().map(func(k: String) -> String: return "%s %d" % [k.trim_prefix("meadow_"), meadow[k].size()]),
		shrubs.bloom_bush_wide.size() + shrubs.bloom_bush_round.size(),
		trees.bloom_blossom.size() + trees.bloom_cypress.size() + trees.bloom_beech.size()])


## Rasterises the layout onto 1 m cells: paths, platforms (the turf ring outside a hut's wall is RIM),
## fields, water and steep ground.
func _raster() -> void:
	var R := radius_m * 1.05
	_cells_n = int(ceil(R * 2.0 / GARDEN_STEP))
	var n := _cells_n
	_cells = PackedByteArray()
	_cells.resize(n * n)
	for j in n:
		for i in n:
			var p := _cell_center(i, j)
			if p.length() > R:
				_cells[j * n + i] = Cell.OUT
			elif height(p) < 0.9 or data.surface2_at(dir_at(p)).g > 0.35:
				_cells[j * n + i] = Cell.OUT
	for t in _terraces:
		var c: Vector2 = t.center
		var reach: float = t.reach
		var wall := 0.0
		for rec in buildings:
			if (rec.local as Vector2).distance_to(c) < 0.05 and (rec.id in KIT_HUTS):
				wall = float(kit.info(rec.id).get("wall", [0.0])[0]) + 0.45
		var code := Cell.FIELD if t.kind == "tilled" else Cell.BUILT
		var i0 := _cell_index(c - Vector2(reach, reach))
		var i1 := _cell_index(c + Vector2(reach, reach))
		for j in range(maxi(i0.y, 0), mini(i1.y + 1, n)):
			for i in range(maxi(i0.x, 0), mini(i1.x + 1, n)):
				var p := _cell_center(i, j)
				if not _inside(t.outline, p):
					continue
				var k := j * n + i
				_cells[k] = Cell.RIM if (wall > 0.0 and p.distance_to(c) > wall) else code
	for y in _yards:
		_stamp(y.at, float(y.r) * 0.85, Cell.BUILT)
	for pi in _path_local.size():
		var pts: Array = _path_local[pi]
		var hw: float = _path_widths[pi] * 0.5 + 0.35
		for q: Vector2 in pts:
			_stamp(q, hw, Cell.PATH)
	# Small props and the fire ring's plaza.
	for rec in buildings:
		var r: float = rec.radius
		if r < 1.0 and not rec.id.begins_with("fence"):
			_stamp(rec.local, r + 0.2, Cell.BUILT)


func _stamp(c: Vector2, r: float, code: int) -> void:
	var n := _cells_n
	var i0 := _cell_index(c - Vector2(r, r))
	var i1 := _cell_index(c + Vector2(r, r))
	for j in range(maxi(i0.y, 0), mini(i1.y + 1, n)):
		for i in range(maxi(i0.x, 0), mini(i1.x + 1, n)):
			if _cell_center(i, j).distance_to(c) <= r + GARDEN_STEP * 0.5:
				var k := j * n + i
				if _cells[k] != Cell.OUT:
					_cells[k] = code


func _cell_center(i: int, j: int) -> Vector2:
	var half := _cells_n * GARDEN_STEP * 0.5
	return Vector2((i + 0.5) * GARDEN_STEP - half, (j + 0.5) * GARDEN_STEP - half)


func _cell_index(p: Vector2) -> Vector2i:
	var half := _cells_n * GARDEN_STEP * 0.5
	return Vector2i(int(floor((p.x + half) / GARDEN_STEP)), int(floor((p.y + half) / GARDEN_STEP)))


func _cell_at(p: Vector2) -> int:
	var c := _cell_index(p)
	if c.x < 0 or c.y < 0 or c.x >= _cells_n or c.y >= _cells_n:
		return Cell.OUT
	return _cells[c.y * _cells_n + c.x]


func _cell_near(i: int, j: int, code: int) -> bool:
	for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var a := i + o.x
		var b := j + o.y
		if a >= 0 and b >= 0 and a < _cells_n and b < _cells_n and _cells[b * _cells_n + a] == code:
			return true
	return false


## Open meadow (no path, platform, field, water or bare rock) everywhere within `r` of `p`.
func _garden_free(p: Vector2, r: float) -> bool:
	for k in 9:
		var q := p if k == 0 else p + Vector2(cos(TAU * k / 8.0), sin(TAU * k / 8.0)) * r
		if _cell_at(q) != Cell.FREE:
			return false
	var c := _cell_index(p)
	return _lawn[c.y * _cells_n + c.x] > 0.3


## How much village meadow covers each garden cell (0..1): the clearing, fraying out toward the
## wild wood, kept off steep rock and water.
func _lawn_cover() -> void:
	var n := _cells_n
	_lawn = PackedFloat32Array()
	_lawn.resize(n * n)
	var noise := FastNoiseLite.new()
	noise.seed = _rng.randi()
	noise.frequency = 0.05
	noise.fractal_octaves = 3
	var R := radius_m
	for j in n:
		for i in n:
			var p := _cell_center(i, j)
			var k := j * n + i
			var d := p.length() + noise.get_noise_2d(p.x, p.y) * 10.0
			var a := 1.0 - smoothstep(R * 0.72, R * 1.0, d)
			if a > 0.0:
				if height(p) < 0.9:
					a = 0.0  # the sea
				else:
					# Not over running water (soaked ground), nor up steep rock.
					a *= 1.0 - smoothstep(0.82, 0.97, data.surface2_at(dir_at(p)).g)
					var gx := height(p + Vector2(2.0, 0)) - height(p - Vector2(2.0, 0))
					var gy := height(p + Vector2(0, 2.0)) - height(p - Vector2(0, 2.0))
					var grad := Vector2(gx, gy).length() / 4.0
					# (the meadow holds on moderate slopes: only real rock faces stay bare)
					a *= 1.0 - smoothstep(0.9, 1.45, grad + noise.get_noise_2d(p.y, p.x) * 0.15)
			_lawn[k] = a
	# Soften: no single-cell holes or islands.
	for _blur in 2:
		var src := _lawn.duplicate()
		for j in range(1, n - 1):
			for i in range(1, n - 1):
				var k := j * n + i
				var acc := 0.0
				for o: int in [-n - 1, -n, -n + 1, -1, 0, 1, n - 1, n, n + 1]:
					acc += src[k + o]
				_lawn[k] = minf(acc / 9.0 * 1.15, 1.0)


## A tree at `p` keeps its crown (radius `crown`) clear of every roof and the other trees.
func _tree_clear(p: Vector2, crown: float, others: Array[Vector2], spacing: float) -> bool:
	for rec in buildings:
		if rec.id in KIT_HUTS or rec.id == "hall" or rec.id == "shrine" or rec.id == "fire_ring" or rec.id in WORK:
			# (the plaza stays open to the sky: dancing, smoke and sparks)
			var r: float = 7.0 if rec.id == "shrine" else (TERRACE.fire_ring + 2.5 if rec.id == "fire_ring" else float(rec.radius))
			if p.distance_to(rec.local) < r + crown + 0.6:
				return false
	for q in others:
		if p.distance_to(q) < spacing:
			return false
	return true


## An upright plant at local `p` on the walking surface, random yaw and scale; `sink` metres into it.
func _veg_xf(p: Vector2, s0: float, s1: float, sink := 0.04) -> Transform3D:
	var d := dir_at(p)
	var fwd := _flat3(Vector2.RIGHT.rotated(_rng.randf() * TAU))
	var b := Basis.looking_at((fwd - d * d.dot(fwd)).normalized(), d).scaled(Vector3.ONE * _rng.randf_range(s0, s1))
	return Transform3D(b, d * (data.radius + ground_h(p) - sink))


## One MultiMesh of a Bloom vegetation model (materials and its node transform baked by VillageKit.veg).
## M8 world: `range_begin` > 0 makes it the far half of a pair (see _plant_tree).
func _plant(id: String, xforms: Array, view_range: float, shadows: bool, range_begin := 0.0, raw := false) -> void:
	if xforms.is_empty():
		return
	if not raw and _is_premium_veg(id):
		_plant_premium(id, xforms, view_range)
		return
	var v := kit.veg(id)
	if v.is_empty():
		return
	var local: Transform3D = v[1]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = v[0]
	mm.instance_count = xforms.size()
	var origin: Vector3 = (xforms[0] as Transform3D).origin
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		var at := xf.origin
		xf.origin -= origin
		mm.set_instance_transform(i, xf * local)
		# Fully grown, alive, no ash (see foliage.gdshader): only the variation seed, from the place (so a tree's near and
		# far meshes agree).
		_rng.randf()
		mm.set_instance_custom_data(i, Color(fposmod(at.x * 12.9898 + at.y * 4.1414 + at.z * 78.233, 1.0) * 0.999, 0.0, 0.0, 0.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Garden_" + id
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = view_range * 0.15
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	if range_begin > 0.0:
		mmi.visibility_range_begin = range_begin
		mmi.visibility_range_begin_margin = range_begin * 0.15
	add_child(mmi)
	mmi.global_position = origin
	var reach := 6.0 if id.begins_with("bloom_oak") else (3.4 if id in ["bloom_blossom", "bloom_beech", "bloom_cypress", "bloom_birch", "bloom_blossom_far", "bloom_beech_far", "bloom_cypress_far", "bloom_birch_far"] else (1.1 if id.begins_with("bloom_bush") else 0.3))
	_garden_reg(mmi, xforms, reach)


## premium vegetation: a plant with a shadow proxy (art/blender/veg_lobed.py).
func _is_premium_veg(id: String) -> bool:
	return ResourceLoader.exists("res://assets/models/bloom/%s_shadow.tscn" % id)


## premium vegetation: near and far meshes (the hand-over is per instance, in their materials: no chunk fades) and the proxy that casts the shadows.
## It takes as many randoms as one plain _plant() call, so nothing after it changes.
func _plant_premium(id: String, xforms: Array, view_range: float) -> void:
	_plant(id, xforms, view_range, false, 0.0, true)
	var near := get_child(get_child_count() - 1) as MultiMeshInstance3D
	var state := _rng.state
	_plant(id + "_far", xforms, view_range, false, 0.0, true)
	var far := get_child(get_child_count() - 1) as MultiMeshInstance3D
	_plant(id + "_shadow", xforms, view_range, false, 0.0, true)
	var proxy := get_child(get_child_count() - 1) as MultiMeshInstance3D
	_rng.state = state
	proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	near.visibility_range_end = 0.0
	near.set_instance_shader_parameter(&"lod_role", -1.0)
	far.set_instance_shader_parameter(&"lod_role", 1.0)
	for m: MultiMeshInstance3D in [near, far, proxy]:
		m.visibility_range_end_margin = 0.0
		m.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED


## M8 world: the planted trees had no far mesh (8-9 k triangles each, in the shadow map too, out to 900 m): the near mesh
## to 150 m, then the same far mesh the wild trees use (about 1 k). This pays for the composition below.
func _plant_tree(id: String, xforms: Array) -> void:
	if _is_premium_veg(id):
		_plant_premium(id, xforms, 900.0)  # premium vegetation
		return
	_plant(id, xforms, 150.0, true)
	var state := _rng.state
	if ResourceLoader.exists("res://assets/models/bloom/%s_far.tscn" % id):
		_plant(id + "_far", xforms, 900.0, true, 150.0)
	_rng.state = state


## M8 world: composition. Seven blossom trees stood alone at even spacing on a bare lawn. Now the clearing has a shape: a
## few great oaks frame it, the blossom trees gather into small orchards with shrubs and flowers under them, birch
## clumps stand at the rim, and banks of shrubs soften the edge where the lawn meets the wild. `spots`: the trees so
## far, the first `n_blossom` of them blossom trees. The random stream is restored, so nothing after the garden changes.
func _composed_planting(spots: Array[Vector2], n_blossom: int) -> void:
	var state := _rng.state
	var R := radius_m
	var blossom: Array = []
	var oaks: Array = []
	var birches: Array = []
	var flowers: Array = []
	var bushes := {"bloom_bush_round": [], "bloom_bush_wide": [], "bloom_broom": []}
	var under := func(q: Vector2, count: int, r0: float, r1: float) -> void:
		for k in count:
			var a := _rng.randf() * TAU
			var p := q + Vector2(cos(a), sin(a)) * _rng.randf_range(r0, r1)
			if _garden_free(p, 0.7):
				var id := "bloom_bush_wide" if _rng.randf() < 0.45 else ("bloom_bush_round" if _rng.randf() < 0.7 else "bloom_broom")
				bushes[id].append(_veg_xf(p, 0.5, 0.82))
		for k in count * 3:
			var a := _rng.randf() * TAU
			var p := q + Vector2(cos(a), sin(a)) * _rng.randf_range(r0 * 0.6, r1 + 1.5)
			if _garden_free(p, 0.4):
				flowers.append(_veg_xf(p, 0.6, 1.0))
	# Orchards: one or two younger blossom trees beside each old one, shrubs and flowers under them.
	var seeds: Array[Vector2] = spots.slice(0, n_blossom)
	for s in seeds:
		for k in _rng.randi_range(1, 2):
			for tries in 12:
				var a := _rng.randf() * TAU
				var q := s + Vector2(cos(a), sin(a)) * _rng.randf_range(3.8, 5.6)
				if _garden_free(q, 1.6) and _tree_clear(q, 2.6, spots, 3.4):
					spots.append(q)
					blossom.append(_veg_xf(q, 0.42, 0.58, 0.1))
					under.call(q, 1, 1.2, 2.6)
					break
		under.call(s, 3, 1.6, 3.4)
	# Great oaks: far apart, well out from the plaza, crowns clear of every roof.
	var oak_at: Array[Vector2] = []
	for k in 500:
		if oak_at.size() >= 4:
			break
		var a := _rng.randf() * TAU
		var q := Vector2(cos(a), sin(a)) * _rng.randf_range(R * 0.45, R * 0.98)
		if not _garden_free(q, 2.2) or not _tree_clear(q, 4.6, spots, 7.0):
			continue
		var far_enough := true
		for o in oak_at:
			far_enough = far_enough and o.distance_to(q) > 26.0
		if not far_enough:
			continue
		oak_at.append(q)
		spots.append(q)
		oaks.append(_veg_xf(q, 0.62, 0.86, 0.14))
		under.call(q, 3, 3.0, 5.2)
	# Birch clumps toward the rim.
	var birch_at: Array[Vector2] = []
	for k in 300:
		if birch_at.size() >= 4:
			break
		var a := _rng.randf() * TAU
		var q := Vector2(cos(a), sin(a)) * _rng.randf_range(R * 0.6, R * 1.0)
		if _garden_free(q, 1.4) and _tree_clear(q, 2.2, spots + birch_at, 12.0):
			birch_at.append(q)
			birches.append(_veg_xf(q, 0.55, 0.78, 0.1))
			under.call(q, 1, 1.4, 2.8)
	spots.append_array(birch_at)
	# Banks of shrubs where the lawn frays into the wild, in drifts.
	var drift := FastNoiseLite.new()
	drift.seed = 417
	drift.frequency = 0.06
	var banked := 0
	# (Foliage density is decided at setup, as for Scatter: fewer shrubs and no extra flowers on the low presets.)
	var bank_max: int = [10, 28, 46, 46][clampi(GameSettings.quality, 0, 3)]
	if GameSettings.quality <= 0:
		flowers.clear()
	for k in 1400:
		if banked >= bank_max:
			break
		var a := _rng.randf() * TAU
		var q := Vector2(cos(a), sin(a)) * _rng.randf_range(R * 0.68, R * 1.0)
		if drift.get_noise_2d(q.x, q.y) < 0.12 or not _garden_free(q, 0.9):
			continue
		var id := "bloom_bush_round" if _rng.randf() < 0.5 else ("bloom_bush_wide" if _rng.randf() < 0.75 else "bloom_broom")
		bushes[id].append(_veg_xf(q, 0.6, 1.05))
		banked += 1
	_plant_tree("bloom_blossom", blossom)
	_plant_tree("bloom_oak", oaks)
	_plant_tree("bloom_birch", birches)
	for id: String in bushes:
		_plant(id, bushes[id], 320.0, true)
	_plant("bloom_flowers", flowers, 160.0, false)
	print("village: composed %d blossom, %d oaks, %d birches, %d shrubs, %d flowers" % [blossom.size(), oaks.size(), birches.size(),
		bushes.bloom_bush_round.size() + bushes.bloom_bush_wide.size() + bushes.bloom_broom.size(), flowers.size()])
	_rng.state = state


## One MultiMesh of a kit model planted like vegetation (the meadow's clumps): no shadows.
func _plant_kit(id: String, xforms: Array, view_range: float) -> void:
	if xforms.is_empty():
		return
	_multimesh(id, xforms, view_range, false)
	var mmi := get_child(get_child_count() - 1) as MultiMeshInstance3D
	mmi.name = "Garden_" + id
	mmi.visibility_range_end_margin = view_range * 0.15
	_garden_reg(mmi, xforms, 0.3)


## Remembers where a garden MultiMesh's plants stand (`reach`: how far their crowns spread), for
## _clear_garden().
func _garden_reg(mmi: MultiMeshInstance3D, xforms: Array, reach: float) -> void:
	for i in xforms.size():
		var p := local_of((xforms[i] as Transform3D).origin)
		var key := Vector2i(floori(p.x / 4.0), floori(p.y / 4.0))
		if not _garden_grid.has(key):
			_garden_grid[key] = []
		_garden_grid[key].append([mmi, i, reach, p])


## Milestone 6: the village's own plants within `r` of `c` (crowns included) make way for a new building.
func _clear_garden(c: Vector2, r: float) -> int:
	var n := 0
	var m := r + 6.2  # (M8 world: from 3.4: oaks reach 6 m)
	for j in range(floori((c.y - m) / 4.0), floori((c.y + m) / 4.0) + 1):
		for i in range(floori((c.x - m) / 4.0), floori((c.x + m) / 4.0) + 1):
			var key := Vector2i(i, j)
			var cell: Array = _garden_grid.get(key, [])
			for k in range(cell.size() - 1, -1, -1):
				var e: Array = cell[k]
				if (e[3] as Vector2).distance_to(c) < r + float(e[2]):
					var mm := (e[0] as MultiMeshInstance3D).multimesh
					var xf := mm.get_instance_transform(e[1])
					mm.set_instance_transform(e[1], Transform3D(Basis.from_scale(Vector3.ONE * 1e-4), xf.origin))
					cell.remove_at(k)
					n += 1
	return n


## Strings of little cloth flags between neighbouring huts near the plaza, tied to the thatch lips.
func _bunting() -> void:
	var homes: Array = buildings.filter(func(b: Dictionary) -> bool: return b.id in KIT_HUTS or b.id == "hall")
	var pairs: Array = []
	for i in homes.size():
		for j in range(i + 1, homes.size()):
			var a: Dictionary = homes[i]
			var b: Dictionary = homes[j]
			var pa: Vector2 = a.local
			var pb: Vector2 = b.local
			var d := pa.distance_to(pb)
			var gap := d - float(kit.info(a.id).get("a", 3.0)) - float(kit.info(b.id).get("a", 3.0))
			if gap < 3.0 or gap > 11.0 or (pa + pb).length() * 0.5 > 34.0:
				continue
			# Nothing else under the string.
			var clear := true
			for o in buildings:
				if o == a or o == b or float(o.radius) < 1.0:
					continue
				var ol: Vector2 = o.local
				var t := clampf((ol - pa).dot(pb - pa) / (d * d), 0.0, 1.0)
				if ol.distance_to(pa.lerp(pb, t)) < float(o.radius) + 0.5:
					clear = false
					break
			if clear:
				pairs.append([(pa + pb).length() + gap, a, b])
	pairs.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var used := {}
	var rope := SurfaceTool.new()
	rope.begin(Mesh.PRIMITIVE_TRIANGLES)
	var flags := SurfaceTool.new()
	flags.begin(Mesh.PRIMITIVE_TRIANGLES)
	var origin := center * (data.radius + height(Vector2.ZERO))
	var tints: Array = TribeDefs.BLOOM_PALETTE.values()
	var made := 0
	for pr in pairs:
		var a: Dictionary = pr[1]
		var b: Dictionary = pr[2]
		if used.get(a.id + str(a.local), 0) >= 2 or used.get(b.id + str(b.local), 0) >= 2:
			continue
		used[a.id + str(a.local)] = used.get(a.id + str(a.local), 0) + 1
		used[b.id + str(b.local)] = used.get(b.id + str(b.local), 0) + 1
		var ends: Array[Vector3] = []
		for e: Array in [[a, b], [b, a]]:
			var h: Dictionary = e[0]
			var o: Dictionary = e[1]
			var info := kit.info(h.id)
			var toward := ((o.pos as Vector3) - (h.pos as Vector3))
			var up: Vector3 = h.dir
			toward = (toward - up * up.dot(toward)).normalized()
			# On the hall (an ellipse), the lip radius toward the other end.
			var lb: Basis = h.basis
			var lx := toward.dot(lb.x)
			var lz := toward.dot(lb.z)
			var ra := float(info.get("a", 3.0))
			var rb := float(info.get("b", ra))
			var r := 1.0 / sqrt((lx * lx) / (ra * ra) + (lz * lz) / (rb * rb))
			ends.append((h.pos as Vector3) + toward * (r - 0.25) + up * (float(info.get("eave", 2.0)) + 0.32))
		_string(ends[0], ends[1], origin, rope, flags, tints)
		made += 1
		if made >= 7:
			break
	if made == 0:
		return
	var m := ArrayMesh.new()
	rope.commit(m)
	m.surface_set_material(0, kit.materials.rope)
	flags.commit(m)
	m.surface_set_material(1, kit.materials.ribbon)
	var mi := MeshInstance3D.new()
	mi.name = "Bunting"
	mi.mesh = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 260.0
	add_child(mi)
	mi.global_position = origin
	print("village: %d strings of bunting" % made)


## Carved banner posts round the plaza's rim (between the benches), strung together with small gourd
## lanterns that light up at dusk.
func _plaza_posts() -> void:
	var posts: Array[Dictionary] = []
	var n := 6
	var a0 := TAU * 0.5 / 5.0 + 0.3  # (between two benches)
	for k in n:
		var a := a0 + TAU * k / n
		var p := Vector2(cos(a), sin(a)) * 5.75
		posts.append(_place("plaza_post", p, (-p).rotated(0.5), 0.45))
	var hook := _v3(kit.info("plaza_post").get("hook", [0, 2.9, 0]))
	var origin := center * (data.radius + height(Vector2.ZERO))
	var rope := SurfaceTool.new()
	rope.begin(Mesh.PRIMITIVE_TRIANGLES)
	var gourds: Array = []
	# The strings are put out a little after midnight, like the lantern posts (shells and halos).
	var lit_nodes: Array = []
	var owner := life.add_owner(lit_nodes, 24.4)
	for k in n:
		var a: Dictionary = posts[k]
		var b: Dictionary = posts[(k + 1) % n]
		var pa: Vector3 = (a.pos as Vector3) + (a.basis as Basis) * hook
		var pb: Vector3 = (b.pos as Vector3) + (b.basis as Basis) * hook
		var L := pa.distance_to(pb)
		var up := ((pa + pb) * 0.5).normalized()
		var side := (pb - pa).cross(up).normalized()
		var sag := 0.35 + 0.05 * L
		var m := maxi(4, int(L / 0.25))
		var prev := pa
		for i in range(1, m + 1):
			var f := float(i) / m
			var q := pa.lerp(pb, f) - up * sag * 4.0 * f * (1.0 - f)
			for w: Vector3 in [side * 0.012, up * 0.012]:
				# (one spot of the texture: repeating it along each short segment drew a barber pole from the plaza camera)
				var i0 := _vtx(rope, prev - w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(0.31, 0.37))
				_vtx(rope, prev + w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(0.31, 0.37))
				_vtx(rope, q + w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(0.31, 0.37))
				_vtx(rope, q - w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(0.31, 0.37))
				_quad(rope, i0)
			prev = q
		# small gourds every ~0.65 m along the cord
		var g_n := maxi(2, int(L / 0.65))
		for i in range(1, g_n):
			var f := float(i) / g_n
			var q := pa.lerp(pb, f) - up * sag * 4.0 * f * (1.0 - f)
			var yaw := (pb - pa).normalized().rotated(up, _rng.randf() * TAU)
			gourds.append(Transform3D(Basis.looking_at((yaw - up * up.dot(yaw)).normalized(), up), q))
			life.add_halo(q - up * 0.2, 0.45, owner, 0.5)
	var mesh := ArrayMesh.new()
	rope.commit(mesh)
	mesh.surface_set_material(0, kit.materials.rope)
	var mi := MeshInstance3D.new()
	mi.name = "LanternStrings"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 260.0
	add_child(mi)
	mi.global_position = origin
	_multimesh("gourd_small", gourds, 260.0, false)
	lit_nodes.append(get_child(get_child_count() - 1))


## One sagging string from `a` to `b` (world) with triangular flags every ~0.36 m.
func _string(a: Vector3, b: Vector3, origin: Vector3, rope: SurfaceTool, flags: SurfaceTool, tints: Array) -> void:
	var L := a.distance_to(b)
	var up := ((a + b) * 0.5).normalized()
	var sag := 0.25 + 0.05 * L
	var n := maxi(4, int(L / 0.36))
	var along := (b - a) / L
	var side := along.cross(up).normalized()
	var prev := a
	for k in range(1, n + 1):
		var f := float(k) / n
		var p := a.lerp(b, f) - up * sag * 4.0 * f * (1.0 - f)
		# The rope: a thin flat ribbon facing up and sideways (two crossed strips).
		for w: Vector3 in [side * 0.012, up * 0.012]:
			var i0 := _vtx(rope, prev - w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(0, 0))
			_vtx(rope, prev + w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(1, 0))
			_vtx(rope, p + w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(1, 1))
			_vtx(rope, p - w, origin, Color(0.7, 0.62, 0.5, 0.0), Vector2(0, 1))
			_quad(rope, i0)
		if k < n:
			# A flag hanging from the rope: a triangle (two rows so it can sway at the tip).
			var tint: Color = tints[_rng.randi() % tints.size()]
			tint = tint.lerp(Color(0.95, 0.9, 0.78), 0.25)
			var w := 0.19
			var h := _rng.randf_range(0.36, 0.46)
			var tw := along.rotated(up, _rng.randf_range(-0.12, 0.12))
			var u0 := _rng.randf()
			var fn := (side + up * 0.15).normalized()
			var i0 := _vtx(flags, p - tw * w, origin, Color(tint.r, tint.g, tint.b, 0.0), Vector2(u0, 0.0), fn)
			_vtx(flags, p + tw * w, origin, Color(tint.r, tint.g, tint.b, 0.0), Vector2(u0 + 0.12, 0.0), fn)
			_vtx(flags, p - up * h + side * _rng.randf_range(-0.04, 0.04), origin,
				Color(tint.r * 0.85, tint.g * 0.85, tint.b * 0.85, 1.0), Vector2(u0 + 0.06, 0.2), fn)
			flags.add_index(i0)
			flags.add_index(i0 + 1)
			flags.add_index(i0 + 2)
		prev = p


var _vcount := {}


func _vtx(st: SurfaceTool, p: Vector3, origin: Vector3, col: Color, uv: Vector2, nrm := Vector3.ZERO) -> int:
	var i: int = _vcount.get(st, 0)
	st.set_color(col)
	st.set_uv(uv)
	st.set_normal(nrm if nrm != Vector3.ZERO else p.normalized())
	st.add_vertex(p - origin)
	_vcount[st] = i + 1
	return i


func _quad(st: SurfaceTool, i0: int) -> void:
	st.add_index(i0)
	st.add_index(i0 + 1)
	st.add_index(i0 + 2)
	st.add_index(i0)
	st.add_index(i0 + 2)
	st.add_index(i0 + 3)


# --- Paths -------------------------------------------------------------------------------------

## A lane to lay from `from` to `to`; `to` == `hub` ends it at the hub's rim (the plaza, or a hamlet's
## hearth) or on a lane already laid that passes closer.
func _path_job(from: Vector2, to: Vector2, width: float, hub := Vector2.ZERO) -> void:
	_path_jobs.append([from, to, width, hub])


## Turns the queued path jobs into polylines that bend around buildings (an elastic band pushed out of
## every footprint), ending at the plaza's rim.
func _route_paths() -> void:
	# Nearest first, so the paths from further out can join them: a branching network of lanes
	# rather than a spoke from every door to the fire.
	_path_jobs.sort_custom(func(x: Array, y: Array) -> bool: return (x[0] as Vector2).length() < (y[0] as Vector2).length())
	_route_jobs(_path_jobs)
	_path_jobs.clear()


## Routes `jobs` ([from, to, width, hub]) onto the lane network; returns the new paths' indices.
func _route_jobs(jobs: Array) -> Array:
	var made := []
	for job in jobs:
		var a: Vector2 = job[0]
		var b: Vector2 = job[1]
		var width: float = job[2]
		var hub: Vector2 = job[3] if job.size() > 3 else Vector2.ZERO
		var hub_r := 4.8 if hub == Vector2.ZERO else 2.9
		if b == hub:
			b = hub + (a - hub).normalized() * hub_r  # on the plaza (or round the hearth)
			# ...or onto a path already laid, when one passes much closer than the plaza.
			var best := a.distance_to(b) - 3.0
			var ad := a.distance_to(hub)
			for pts: Array in _path_local:
				for i in range(2, pts.size() - 1):
					var q: Vector2 = pts[i]
					var d := a.distance_to(q)
					# (heading inward, not doubling back past the start)
					if d < best and q.distance_to(hub) < ad - 1.5:
						best = d
						b = q
		var L := a.distance_to(b)
		var n := maxi(3, int(L / 1.1))
		var pts: Array[Vector2] = []
		var bend := _rng.randf_range(-0.1, 0.1) * L
		for i in n + 1:
			var f := float(i) / n
			pts.append(a.lerp(b, f) + (b - a).normalized().orthogonal() * bend * sin(PI * f))
		# (only the footprints near this lane push it)
		var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y)) - Vector2(L * 0.3 + 8.0, L * 0.3 + 8.0)
		var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y)) + Vector2(L * 0.3 + 8.0, L * 0.3 + 8.0)
		var near: Array[Vector3] = []
		for o in _occupied:
			if o.x + o.z > lo.x and o.x - o.z < hi.x and o.y + o.z > lo.y and o.y - o.z < hi.y:
				var c := Vector2(o.x, o.y)
				if c.length() < 0.1 or (hub != Vector2.ZERO and c.distance_to(hub) < 0.1):
					continue  # the plaza (or the hearth) itself
				near.append(o)
		for it in 30:
			for i in range(1, n):
				var q := pts[i]
				for o in near:
					var c := Vector2(o.x, o.y)
					var rr: float = o.z + width * 0.5 + 0.3
					var dv := q - c
					var dl := dv.length()
					if dl < rr:
						q = c + (dv / maxf(dl, 0.01)) * rr
				pts[i] = q
			var sm: Array[Vector2] = pts.duplicate()
			for i in range(1, n):
				sm[i] = pts[i] * 0.5 + (pts[i - 1] + pts[i + 1]) * 0.25
			pts = sm
		_path_local.append(pts)
		_path_widths.append(width)
		made.append(_path_local.size() - 1)
		_lane_add(_path_local.size() - 1)
		var acc := 0.0
		for i in range(1, pts.size()):
			acc += pts[i].distance_to(pts[i - 1])
			if acc >= 4.0 or i == pts.size() - 1:
				acc = 0.0
				_poi(TribeDefs.Poi.PATH, pts[i], pts[i] - pts[i - 1], 99)
		var e := 999.0
		for i in pts.size():
			if i > 0:
				e += pts[i].distance_to(pts[i - 1])
			if e >= 1.5:
				e = 0.0
				_excl.append([dir_at(pts[i]), width * 0.5 + 0.4])
	# World polylines on the walking surface (after every platform exists).
	for pi: int in made:
		var world := PackedVector3Array()
		for q in _path_local[pi]:
			world.append(ground_point(q))
		paths.append(world)
	return made


# --- Ground meshes, exclusions, POIs ----------------------------------------------------------

func _build_ground() -> void:
	_build_ground_meshes(center * (data.radius + data.height_at(center)))


## Tangent frame (t, b) at a direction, continuous with the village frame.
func _tangents_at(dir: Vector3) -> Array:
	var up := dir.normalized()
	var t := (_t - up * up.dot(_t)).normalized()
	return [t, up.cross(t)]


func _build_ground_meshes(origin: Vector3) -> void:
	# Platforms.
	var tops := {}
	var top_counts := {}
	var wall_st := SurfaceTool.new()
	wall_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wall_counts := [0, 0]
	for t in _terraces:
		var kind: String = t.kind
		if not tops.has(kind):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tops[kind] = st
			top_counts[kind] = [0, 0]
		var rel: Array = []
		for q in t.outline:
			rel.append((q as Vector2) - (t.center as Vector2))
		var dir := dir_at(t.center)
		var tb := _tangents_at(dir)
		var cnt: Array = [top_counts[kind][0], wall_counts[1]]
		VillageGround.terrace(data, dir, tb[0], tb[1], rel, t.top, origin, tops[kind], wall_st, cnt, t.uv)
		top_counts[kind][0] = cnt[0]
		wall_counts[1] = cnt[1]
		# Steps where a path climbs onto the platform.
		for pts in _path_local:
			for i in range(1, pts.size()):
				var p0: Vector2 = pts[i - 1]
				var p1: Vector2 = pts[i]
				if p0.distance_to(t.center) > t.reach + 2.0 and p1.distance_to(t.center) > t.reach + 2.0:
					continue
				var in0 := _inside(t.outline, p0)
				var in1 := _inside(t.outline, p1)
				if in0 == in1:
					continue
				var inner := p0 if in0 else p1
				var outer := p1 if in0 else p0
				# Find the edge crossing.
				for it in 8:
					var m := inner.lerp(outer, 0.5)
					if _inside(t.outline, m):
						inner = m
					else:
						outer = m
				var out_dir := (outer - inner).normalized()
				if out_dir == Vector2.ZERO:
					out_dir = (outer - (t.center as Vector2)).normalized()
				if t.top - height(outer + out_dir * 0.5) < 0.22:
					continue
				var at := outer - (t.center as Vector2)
				VillageGround.steps(data, dir, tb[0], tb[1], at, out_dir, 1.25, t.top, origin, wall_st, cnt)
				wall_counts[1] = cnt[1]
	for kind in tops:
		var m: ArrayMesh = (tops[kind] as SurfaceTool).commit()
		m.surface_set_material(0, kit.materials.get("terrace_" + kind))
		_ground_node("Platforms_" + kind, m, origin, true)
	if wall_counts[1] > 0:
		var wm: ArrayMesh = wall_st.commit()
		wm.surface_set_material(0, kit.materials.stonewall)
		_ground_node("PlatformWalls", wm, origin, true)

	# The village lawn over the clearing (below the paths, hidden under the platforms).
	if not _lawn.is_empty():
		var lg := VillageGround.new(data)
		var n := _cells_n
		var wear := PackedFloat32Array()
		# M8 world: the lawn stays blended next to lanes: blended, it writes no depth and the lane draws over it whatever
		# the height. Opaque, its bumps hid the lane behind a sawtooth edge.
		var cover := _lawn.duplicate()
		for j in n:
			for i in n:
				var c := _cells[j * n + i]
				var by_lane := c == Cell.PATH or _cell_near(i, j, Cell.PATH)
				wear.append(0.35 if by_lane else 0.0)
				if by_lane:
					cover[j * n + i] = minf(cover[j * n + i], 0.97)
		lg.lift = 0.06
		var solid := VillageGround.new(data)
		solid.lift = lg.lift
		var t0 := Time.get_ticks_usec()
		lg.add_lawn(dir_at, _cell_center(0, 0), GARDEN_STEP, cover, wear, n, origin, _t, _b, solid)
		print("village: lawn %d + %d verts in %.0f ms" % [lg._count, solid._count, (Time.get_ticks_usec() - t0) / 1000.0])
		var lm := lg.commit(VillageGround.lawn_material())
		if lm:
			_ground_node("Lawn", lm, origin, false)
		var ls := solid.commit(VillageGround.lawn_solid_material())
		if ls:
			_ground_node("LawnSolid", ls, origin, false)
	# Worn earth (soft-edged): round the plaza, the well and the woodpile on the terrain, and each
	# household's yard on its platform.
	var g := VillageGround.new(data)
	g.hug = 1.5  # M8 world: above the lawn (see VillageGround.hollow)
	for rec in buildings:
		if rec.id in ["fire_ring", "well", "woodpile"]:
			g.add_disc(rec.dir, float(TERRACE.get(rec.id, 2.0)) + 1.4, origin, 0.4)
	g.lift = 0.03
	for y in _yards:
		var yd := dir_at(y.at)
		g.add_disc(yd, float(y.r), origin, 0.55, 6, 32, float(y.top), 1.35, _flat3(y.out))
	var m := g.commit(VillageGround.path_material())
	if m:
		_ground_node("Worn", m, origin, false)
	# Lanes: trodden earth between borders of fieldstones, over the terrain and below the platforms.
	var lanes := VillageGround.new(data)
	lanes.hug = 1.5  # M8 world: stays above the lawn where it rides up out of a hollow
	for i in _path_local.size():
		var dirs: Array = []
		for q in _path_local[i]:
			dirs.append(dir_at(q))
		lanes.add_strip(dirs, _path_widths[i], origin, 0.5, true)
	var lm2 := lanes.commit(VillageGround.lane_material())
	if lm2:
		_ground_node("Lanes", lm2, origin, false)


func _ground_node(node_name: String, mesh: ArrayMesh, origin: Vector3, shadows: bool) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = origin


# --- Grown ground (Milestone 6) ----------------------------------------------------------------
# What the village adds as it grows (platforms, their walls and steps, worn yards, lanes) is meshed per
# GROW_CELL cell, apart from the starting village's ground: a change rebuilds only its cell, at the end of
# the frame.

func _grow_cell(p: Vector2) -> Dictionary:
	var key := Vector2i(floori(p.x / GROW_CELL), floori(p.y / GROW_CELL))
	if not _grow_cells.has(key):
		_grow_cells[key] = {terraces = [], discs = [], lanes = [], nodes = []}
	return _grow_cells[key]


func _mark_cell(p: Vector2) -> void:
	var key := Vector2i(floori(p.x / GROW_CELL), floori(p.y / GROW_CELL))
	if _dirty_cells.is_empty():
		_flush_cells.call_deferred()
	_dirty_cells[key] = true


## A grown platform (an index into _terraces) joins the grown ground.
func _grow_terrace(ti: int) -> void:
	var c: Vector2 = _terraces[ti].center
	_grow_cell(c).terraces.append(ti)
	_mark_cell(c)


## A patch of worn earth (on a platform when `top` isn't INF; `out` stretches it into an oval).
func _grow_disc(at: Vector2, r: float, top := INF, wear := 0.5, out := Vector2.ZERO) -> void:
	_grow_cell(at).discs.append([at, r, top, wear, out])
	_mark_cell(at)


## A grown lane (an index into _path_local). Platforms it climbs onto get steps (in their own cells).
func _grow_lane(pi: int) -> void:
	var pts: Array = _path_local[pi]
	var a: Vector2 = pts[0]
	_grow_cell(a).lanes.append(pi)
	_mark_cell(a)
	for i in range(_start.get("terraces", 0), _terraces.size()):
		var t: Dictionary = _terraces[i]
		for q: Vector2 in pts:
			if q.distance_to(t.center) < float(t.reach) + 1.5:
				_mark_cell(t.center)
				break


## Rebuilds the grown ground of every cell that changed (deferred: once a frame at most).
func _flush_cells() -> void:
	var t0 := Time.get_ticks_usec()
	for key: Vector2i in _dirty_cells:
		_rebuild_cell(key)
	cells_ms_max = maxf(cells_ms_max, (Time.get_ticks_usec() - t0) / 1000.0)
	_dirty_cells.clear()


## The slowest grown-ground rebuild so far (ms; for the harness).
var cells_ms_max := 0.0


func _rebuild_cell(key: Vector2i) -> void:
	var cell: Dictionary = _grow_cells.get(key, {})
	if cell.is_empty():
		return
	for n: Node in cell.nodes:
		if is_instance_valid(n):
			n.queue_free()
	cell.nodes.clear()
	var mid := (Vector2(key) + Vector2(0.5, 0.5)) * GROW_CELL
	var md := dir_at(mid)
	var origin := md * (data.radius + data.height_at(md))
	var tag := "Grow_%d_%d_" % [key.x, key.y]
	# Platforms: tops by kind, walls, and steps where any lane climbs onto them.
	var tops := {}
	var wall_st := SurfaceTool.new()
	wall_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wall_n := [0, 0]
	for ti: int in cell.terraces:
		var t: Dictionary = _terraces[ti]
		var kind: String = t.kind
		if not tops.has(kind):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tops[kind] = [st, 0]
		var rel: Array = []
		for q in t.outline:
			rel.append((q as Vector2) - (t.center as Vector2))
		var dir := dir_at(t.center)
		var tb := _tangents_at(dir)
		var cnt: Array = [tops[kind][1], wall_n[1]]
		VillageGround.terrace(data, dir, tb[0], tb[1], rel, t.top, origin, tops[kind][0], wall_st, cnt, t.uv)
		tops[kind][1] = cnt[0]
		wall_n[1] = cnt[1]
		for pi: int in _lanes_near(t.center, float(t.reach) + 2.0):
			_steps_onto(t, _path_local[pi], dir, tb, origin, wall_st, wall_n)
	# Grown lanes climbing onto the starting village's platforms (the plaza) step up too.
	for pi: int in cell.lanes:
		for ti in _start.get("terraces", 0):
			var t: Dictionary = _terraces[ti]
			if not pi in _lanes_near(t.center, float(t.reach) + 2.0):
				continue
			var dir := dir_at(t.center)
			_steps_onto(t, _path_local[pi], dir, _tangents_at(dir), origin, wall_st, wall_n)
	for kind: String in tops:
		var m: ArrayMesh = (tops[kind][0] as SurfaceTool).commit()
		m.surface_set_material(0, kit.materials.get("terrace_" + kind))
		_ground_node(tag + "Platforms_" + kind, m, origin, true)
		cell.nodes.append(get_child(get_child_count() - 1))
	if wall_n[1] > 0:
		var wm: ArrayMesh = wall_st.commit()
		wm.surface_set_material(0, kit.materials.stonewall)
		_ground_node(tag + "PlatformWalls", wm, origin, true)
		cell.nodes.append(get_child(get_child_count() - 1))
	# Worn earth (yards, building sites, the prayer totems' kneeling ground, hamlet hearths) and lanes: each
	# is meshed once (relative to its cell's origin) and the cell's mesh joins them.
	var worn := []
	for d: Array in cell.discs:
		if d.size() < 6:
			var g := VillageGround.new(data)
			var dd := dir_at(d[0])
			if float(d[2]) != INF:
				g.lift = 0.03
				g.add_disc(dd, d[1], origin, d[3], 6, 32, d[2], 1.35, _flat3(d[4]) if d[4] != Vector2.ZERO else Vector3.ZERO)
			else:
				g.lift = 0.1
				g.hug = 1.5  # M8 world: above the lawn (see VillageGround.hollow)
				g.add_disc(dd, d[1], origin, d[3], 6, 28)
			var m := g.commit(null)
			d.append(m.surface_get_arrays(0) if m else [])
		if not (d[5] as Array).is_empty():
			worn.append(d[5])
	if not worn.is_empty():
		_ground_node(tag + "Worn", _joined(worn, VillageGround.path_material()), origin, false)
		cell.nodes.append(get_child(get_child_count() - 1))
	var strips := []
	for pi: int in cell.lanes:
		if not _lane_mesh.has(pi):
			var lanes := VillageGround.new(data)
			lanes.hug = 1.5  # M8 world: above the lawn (see VillageGround.hollow)
			var dirs: Array = []
			for q in _path_local[pi]:
				dirs.append(dir_at(q))
			lanes.add_strip(dirs, _path_widths[pi], origin, 0.5, true)
			var m := lanes.commit(null)
			_lane_mesh[pi] = m.surface_get_arrays(0) if m else []
		if not (_lane_mesh[pi] as Array).is_empty():
			strips.append(_lane_mesh[pi])
	if not strips.is_empty():
		_ground_node(tag + "Lanes", _joined(strips, VillageGround.lane_material()), origin, false)
		cell.nodes.append(get_child(get_child_count() - 1))


## One mesh from several meshes' surface arrays (vertex, normal, colour, UV, index).
static func _joined(parts: Array, material: Material) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for a: Array in parts:
		var base := verts.size()
		verts.append_array(a[Mesh.ARRAY_VERTEX])
		norms.append_array(a[Mesh.ARRAY_NORMAL])
		cols.append_array(a[Mesh.ARRAY_COLOR])
		uvs.append_array(a[Mesh.ARRAY_TEX_UV])
		var ii: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var n := idx.size()
		idx.resize(n + ii.size())
		for k in ii.size():
			idx[n + k] = ii[k] + base
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	m.surface_set_material(0, material)
	return m


## Stone steps where the lane `pts` climbs onto platform `t` (as _build_ground_meshes lays them).
func _steps_onto(t: Dictionary, pts: Array, dir: Vector3, tb: Array, origin: Vector3, wall_st: SurfaceTool,
		wall_n: Array) -> void:
	for i in range(1, pts.size()):
		var p0: Vector2 = pts[i - 1]
		var p1: Vector2 = pts[i]
		if p0.distance_to(t.center) > t.reach + 2.0 and p1.distance_to(t.center) > t.reach + 2.0:
			continue
		var in0 := _inside(t.outline, p0)
		var in1 := _inside(t.outline, p1)
		if in0 == in1:
			continue
		var inner := p0 if in0 else p1
		var outer := p1 if in0 else p0
		for it in 8:
			var m := inner.lerp(outer, 0.5)
			if _inside(t.outline, m):
				inner = m
			else:
				outer = m
		var out_dir := (outer - inner).normalized()
		if out_dir == Vector2.ZERO:
			out_dir = (outer - (t.center as Vector2)).normalized()
		if t.top - height(outer + out_dir * 0.5) < 0.22:
			continue
		var cnt: Array = [0, wall_n[1]]
		VillageGround.steps(data, dir, tb[0], tb[1], outer - (t.center as Vector2), out_dir, 1.25, t.top, origin,
			wall_st, cnt)
		wall_n[1] = cnt[1]


## Milestone 6: gives Scatter the exclusions added since the last call (new buildings, lanes, sites) and
## clears them now; the wild plants there wither away.
func _apply_new_exclusions() -> void:
	if scatter == null or scatter.data == null:
		_excl_applied = _excl.size()
		return
	for i in range(_excl_applied, _excl.size()):
		var e: Array = _excl[i]
		# (inside the clearing the wild scatter is gone already)
		if local_of(e[0]).length() + float(e[1]) > radius_m * 0.9:
			_exclude(e[0], e[1])
	_excl_applied = _excl.size()
	scatter.flush_exclusions()


func _apply_exclusions() -> void:
	if scatter == null or scatter.data == null:
		return
	# The clearing: the wild scatter keeps out of the whole village (it plants its own garden, see
	# _garden()); buildings near the rim also keep the crowns of the wood beyond off their roofs.
	_exclude(center, radius_m * 0.92)
	for e in _excl:
		_exclude(e[0], e[1])
	# Clear now rather than at the end of the frame, then skip past the withering so the village
	# stands in open ground from the first frame.
	scatter.flush_exclusions()
	var regions := {}
	for j in range(-6, 7):
		for i in range(-6, 7):
			var p := Vector2(i, j) * radius_m / 6.0
			if p.length() <= radius_m:
				regions[PlanetData.region_of(dir_at(p))] = true
	scatter.time += Scatter.WITHER_SECONDS + 4.0
	scatter.refresh_regions(regions.keys(), true)
	scatter.update(INF)
	print("village: %d exclusions" % _excl.size())


## Scatter.add_exclusion() four times, offset by half its sampling step: it steps through the disc
## PI / 2 / FACE_SIZE radians at a time, but cube texels near a face's edge are only ~1 / FACE_SIZE
## across, so a single call leaves every other row of texels unmarked there (and the plants in them).
func _exclude(dir: Vector3, r: float) -> void:
	var half := PI * 0.5 / PlanetData.FACE_SIZE * data.radius * 0.5
	var p := local_of(dir)
	for o: Vector2 in [Vector2.ZERO, Vector2(half, 0.0), Vector2(0.0, half), Vector2(half, half)]:
		scatter.add_exclusion(dir_at(p + o), r)


func _poi(type: int, p: Vector2, facing: Vector2, capacity: int, extra := {}) -> void:
	_poi_world(type, dir_at(p), _flat3(facing), capacity, extra)


func _poi_world(type: int, dir: Vector3, facing: Vector3, capacity: int, extra := {}) -> void:
	var up := dir.normalized()
	var f := facing - up * up.dot(facing)
	f = f.normalized() if f.length() > 1e-5 else up.cross(_t).normalized()
	var poi := {type = type, pos = up * (data.radius + ground_h(local_of(up))), up = up, facing = f, capacity = capacity}
	poi.merge(extra)
	pois.append(poi)


func _multimesh(id: String, xforms: Array, view_range: float, shadows := true) -> void:
	if xforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = kit.mesh(id)
	mm.instance_count = xforms.size()
	var origin: Vector3 = (xforms[0] as Transform3D).origin
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		xf.origin -= origin
		mm.set_instance_transform(i, xf)
		mm.set_instance_custom_data(i, Color(_rng.randf(), 0.0, 0.0, 0.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = id
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = 20.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)
	mmi.global_position = origin
	_multimesh_far(id, mmi, view_range, shadows)


## premium props: a batched prop with a `<id>_far` in the kit takes a second MultiMesh beyond VillageKit.FAR_AT, on the same transforms (decision 8).
## A hard switch, as add_far; the near one ends there. The far copy follows _fill_multimesh.
func _multimesh_far(id: String, mmi: MultiMeshInstance3D, view_range: float, shadows: bool) -> void:
	if not kit.meta.has(id + "_far"):
		return
	var far_mesh := kit.mesh(id + "_far")
	if far_mesh == null:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = far_mesh
	_copy_multimesh(mmi.multimesh, mm)
	var far := MultiMeshInstance3D.new()
	far.name = "far"
	far.multimesh = mm
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	far.visibility_range_begin = kit.FAR_AT
	far.visibility_range_end = view_range
	far.visibility_range_end_margin = 20.0
	far.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mmi.add_child(far)
	mmi.visibility_range_end = kit.FAR_AT
	mmi.visibility_range_end_margin = 0.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED


## premium props: instance by instance (a dummy renderer, as in headless runs, has no buffer to copy).
func _copy_multimesh(from: MultiMesh, to: MultiMesh) -> void:
	to.instance_count = from.instance_count
	for i in from.instance_count:
		to.set_instance_transform(i, from.get_instance_transform(i))
		to.set_instance_custom_data(i, from.get_instance_custom_data(i))


## Milestone 6: a plant of the village's own planting round a grown home (a Bloom vegetation model),
## growing in from `birth` (world_time; 0 = grown) over `grow` seconds.
func _veg_batch(id: String, xf: Transform3D, birth := 0.0, grow := 40.0) -> void:
	var key := id if _cluster == 0 else "%s@%d" % [id, _cluster]
	if not _veg_batches.has(key):
		_veg_batches[key] = []
	var s := _rng.randf() * 0.999
	_veg_batches[key].append([xf, Color((floorf(grow) + s) if birth > 0.0 else s, 0.0, birth, 0.0)])
	_veg_dirty[key] = true


func _flush_veg() -> void:
	for key: String in _veg_dirty:
		var id := key.get_slice("@", 0)
		var veg := kit.veg(id)
		if veg.is_empty():
			continue
		var local: Transform3D = veg[1]
		var list: Array = _veg_batches[key]
		var mmi: MultiMeshInstance3D = _veg_nodes.get(key)
		if mmi == null:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = veg[0]
			mmi = MultiMeshInstance3D.new()
			mmi.name = "Grown_" + key.replace("@", "_h")
			mmi.multimesh = mm
			var trees := id.begins_with("bloom_bush")
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if trees else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = 320.0 if trees else 160.0
			mmi.visibility_range_end_margin = mmi.visibility_range_end * 0.15
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			add_child(mmi)
			mmi.global_position = (list[0][0] as Transform3D).origin
			_veg_nodes[key] = mmi
		var origin := mmi.global_position
		var mm2 := mmi.multimesh
		mm2.instance_count = list.size()
		for i in list.size():
			var xf: Transform3D = list[i][0]
			xf.origin -= origin
			mm2.set_instance_transform(i, xf * local)
			mm2.set_instance_custom_data(i, list[i][1])
		# premium vegetation: grown plants of a kind with a shadow proxy get the same far mesh and proxy as the planted ones.
		if _is_premium_veg(id):
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = 0.0
			mmi.visibility_range_end_margin = 0.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			mmi.set_instance_shader_parameter(&"lod_role", -1.0)
			for suffix: String in ["_far", "_shadow"]:
				var veg2 := kit.veg(id + suffix)
				if veg2.is_empty():
					continue
				var m2: MultiMeshInstance3D = _veg_nodes.get(key + suffix)
				if m2 == null:
					var mm3 := MultiMesh.new()
					mm3.transform_format = MultiMesh.TRANSFORM_3D
					mm3.use_custom_data = true
					mm3.mesh = veg2[0]
					m2 = MultiMeshInstance3D.new()
					m2.name = mmi.name + suffix
					m2.multimesh = mm3
					m2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if suffix == "_shadow" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					m2.visibility_range_end = 320.0
					if suffix == "_far":
						m2.set_instance_shader_parameter(&"lod_role", 1.0)
					add_child(m2)
					m2.global_position = origin
					_veg_nodes[key + suffix] = m2
				m2.multimesh.instance_count = list.size()
				for i in list.size():
					var xf2: Transform3D = list[i][0]
					xf2.origin -= origin
					m2.multimesh.set_instance_transform(i, xf2 * (veg2[1] as Transform3D))
					m2.multimesh.set_instance_custom_data(i, list[i][1])
	_veg_dirty.clear()


## Refills a batch's MultiMesh with all its transforms (world), keeping its node where it is. The
## variation seeds come from the index, so a village rebuilt from a save looks the same.
func _fill_multimesh(mmi: MultiMeshInstance3D, xforms: Array) -> void:
	var mm := mmi.multimesh
	var origin := mmi.global_position
	var old := mm.instance_count
	var seeds := PackedFloat32Array()
	seeds.resize(old)
	for i in old:
		seeds[i] = mm.get_instance_custom_data(i).r
	mm.instance_count = xforms.size()
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		xf.origin -= origin
		mm.set_instance_transform(i, xf)
		mm.set_instance_custom_data(i, Color(seeds[i] if i < old else fposmod(i * 0.618034, 1.0), 0.0, 0.0, 0.0))
	var far := mmi.get_node_or_null(^"far") as MultiMeshInstance3D  # premium props
	if far:
		_copy_multimesh(mm, far.multimesh)


# --- Village v2: work places, households, lanes ----------------------------------------------

## The path from each door of a non-home building (the storehouse) to the plaza.
func _door_paths(rec: Dictionary, width: float) -> void:
	var b: Basis = rec.basis
	for d in kit.info(rec.id).get("doors", []):
		var wp: Vector3 = rec.pos + b * _v3(d.pos)
		_path_job(local_of(wp) + _flat(b * _v3(d.out)) * 0.3, Vector2.ZERO, width)


## Work spots of a craft building (its `work` anchors): the weaver at the loom, the potter at the
## wheel, herbs sorted under the drying shelter (FIELD: the villagers bend to their work there).
func _work_pois(rec: Dictionary) -> void:
	var b: Basis = rec.basis
	for w in kit.info(rec.id).get("work", []):
		var wp: Vector3 = rec.pos + b * _v3(w)
		_poi_world(TribeDefs.Poi.FIELD, wp.normalized(), rec.pos - wp, 1)


## Granaries on stilts beside the first fields (up to `count`), on the village side.
func _granaries(count := 2) -> void:
	var made := 0
	for f in _field_spots:
		if made >= count:
			break
		var best := Vector2.INF
		for k in 24:
			var a := (-f).angle() + _rng.randf_range(-1.3, 1.3)
			var p := f + Vector2(cos(a), sin(a)) * _rng.randf_range(6.5, 10.0)
			if p.length() < radius_m * 0.92 and _site_ok(p, TERRACE.granary, 0.8):
				best = p
				break
		if best != Vector2.INF:
			_granary_poi(_place("granary", best, f - best, TERRACE.granary))
			made += 1
	if made == 0:
		# no room by the fields: a granary on the village's outer ring
		var at := _best_site(30.0, radius_m * 0.9, TERRACE.granary, 0.6, 40)
		if at != Vector2.INF:
			_granary_poi(_place("granary", at, -at, TERRACE.granary))


## Milestone 6: where the harvest is brought and food fetched (a GRANARY POI before the store's door).
func _granary_poi(rec: Dictionary) -> int:
	var b: Basis = rec.basis
	var doors: Array = kit.info(rec.id).get("doors", [])
	var at: Vector3 = rec.pos + b * (_v3(doors[0].pos) if not doors.is_empty() else Vector3(0, 0, -2.2))
	# (called right after the store was placed)
	_poi_world(TribeDefs.Poi.GRANARY, at.normalized(), b * Vector3(0, 0, -1), 3, {building = buildings.size() - 1})
	return pois.size() - 1


## The lookout tower on the highest dry ground near the edge, its ladder toward the village.
func _lookout() -> void:
	var best := Vector2.INF
	var best_h := -INF
	for k in 72:
		var a := TAU * k / 72.0
		var p := Vector2(cos(a), sin(a)) * radius_m * _rng.randf_range(0.66, 0.84)
		if not _site_ok(p, TERRACE.lookout_tower, 1.0):
			continue
		var h := height(p) - _ground_span(p, 2.0).x * 0.5
		if h > best_h:
			best_h = h
			best = p
	if best != Vector2.INF:
		_place("lookout_tower", best, -best, TERRACE.lookout_tower)
		_path_job(best - best.normalized() * 2.4, Vector2.ZERO, 1.2)


## Household yards: worn earth before the door, a mat, painted pots, a screen or a canopy, tools and a
## ladder against the wall; about half the homes fence their yard with a low woven fence and a gate,
## a third keep a kitchen garden beside the house.
func _compounds() -> void:
	var fenced := 0
	var gardens := 0
	for rec in buildings.duplicate():
		if rec.id in KIT_HUTS:
			var made := _compound(rec)
			fenced += made & 1
			gardens += (made >> 1) & 1
	print("village: %d yards, %d fenced, %d kitchen gardens (spots turned down: %s)" % [_yards.size(), fenced, gardens,
		_garden_misses])


## One home's compound (see _compounds): returns 1 if its yard got a fence, + 2 for a kitchen garden.
func _compound(rec: Dictionary, kitchen := true) -> int:
	var made := 0
	var b: Basis = rec.basis
	var info := kit.info(rec.id)
	var doors: Array = info.get("doors", [])
	if doors.is_empty():
		return 0
	var c: Vector2 = rec.local
	# (props wave 2: the home's own room in _occupied (its terrace's circle, 4-6 m) covers its whole compound, so _prop turned
	# down every yard prop: no village had mats, door pots, tools, a ladder or a log planter. While the compound is dressed,
	# _prop ignores the entries that hold this home's centre; everything else still keeps them apart.)
	_yard_skip.clear()
	for k in _occupied.size():
		if c.distance_to(Vector2(_occupied[k].x, _occupied[k].y)) < _occupied[k].z:
			_yard_skip.append(k)
	_dressing = true
	var made_ := _compound_dress(rec, kitchen, c, b, info, doors)
	_dressing = false
	_yard_skip.clear()
	return made_ | made


func _compound_dress(rec: Dictionary, kitchen: bool, c: Vector2, b: Basis, info: Dictionary, doors: Array) -> int:
	var made := 0
	var door := local_of((rec.pos as Vector3) + b * _v3(doors[0].pos))
	var out := _flat(b * _v3(doors[0].out))
	var side := out.orthogonal()
	var wall := float(info.get("wall", [3.0])[0])
	var top := ground_h(door + out * 0.4)
	# The yard: worn earth from the door out to the platform's front rim (not over its wall).
	var room := 1.6
	if rec.terrace >= 0:
		var outline: Array = _terraces[rec.terrace].outline
		for k in 40:
			if not _inside(outline, door + out * (0.2 + k * 0.1)):
				room = maxf(0.2 + k * 0.1 - 0.35, 0.6)
				break
	var yr := clampf(room * 0.5 + 0.35, 0.9, 1.9)
	_yards.append({at = door + out * maxf(room - yr * 1.25, 0.2), out = out, r = yr, top = top})
	var sgn := 1.0 if _rng.randf() < 0.5 else -1.0
	if _rng.randf() < 0.55 and rec.id != "hut_porch":
		# (props wave 2b: at 1.6 m out it lay on the lane and half over the platform's rim. Now the yard's spot, the other side, nearer
		# the door, and last the doorstep (where a lane may end: people step over a mat; but it's under the eaves, unseen from above).)
		var mat_turn := out.rotated(_rng.randf_range(-0.3, 0.3))
		var _m := (_prop("mats", door + out * 1.6 + side * sgn * 0.9, mat_turn) or _prop("mats", door + out * 1.6 - side * sgn * 0.9, mat_turn)
			or _prop("mats", door + out * 1.2 + side * sgn * 0.5, mat_turn) or _prop("mats", door + out * 0.85 + side * sgn * 0.15, mat_turn, 0.0, true))
	if _rng.randf() < 0.75:
		_prop(["pots_a", "pots_b", "pots_c"][_rng.randi() % 3], door + side * -sgn * 1.55 + out * 0.25,
			out.rotated(_rng.randf_range(-1.0, 1.0)))
	if _rng.randf() < 0.35:
		_prop("pot_tall", door + side * sgn * 1.4 + out * 0.1, out)
	var canopy_at := door + out * 1.9 + side * sgn * 1.5
	if rec.id != "hut_porch" and _rng.randf() < 0.3 and _on_platform(rec, canopy_at, out, Vector2(1.5, 1.3)):
		_prop("canopy", canopy_at, out, 1.5)
	elif _rng.randf() < 0.4:
		_prop("screen", door + out * 1.3 + side * -sgn * 2.4, side * -sgn)
	# Against the wall, round the side (never into a second dome or the annex).
	for item in [["tools", 0.45, 1.15, 0.3], ["ladder", 0.4, 2.0, 0.14], ["planter_log", 0.3, 0.85, 0.7]]:
		if _rng.randf() > float(item[1]):
			continue
		var ang := out.angle() + sgn * float(item[2]) * _rng.randf_range(0.85, 1.15)
		var dv := Vector2(cos(ang), sin(ang))
		var at := c + dv * (wall + float(item[3]))
		if not _in_parts(rec, at, 0.6):
			_prop(item[0], at, dv)
		sgn = -sgn
	if rec.terrace >= 0 and (_yards.size() % 2 == 1 or rec.id == "hut_double"):
		_yard_fence(rec, c, out)
		made |= 1
	# (grown homes keep no kitchen garden: its ground checks would depend on the world at the time, and a
	# save replays the village's growth on the world as it is then)
	if kitchen and _rng.randf() < 0.5 and _kitchen_garden(rec, c, out):
		made |= 2
	if not _start.is_empty():
		# a grown home: its yard's worn earth goes into the grown ground
		var y: Dictionary = _yards[_yards.size() - 1]
		_grow_disc(y.at, float(y.r), float(y.top), 0.55, y.out)
	return made


## A batched prop at `p` facing `face`, if there is room (`r` keeps others away; 0 = only its footprint).
func _prop(id: String, p: Vector2, face: Vector2, r := 0.0, lanes_ok := false) -> bool:
	var foot: float = maxf(float(kit.info(id).get("footprint", kit.info(id).get("radius", 0.5))) * 0.6, r)
	for k in _occupied.size():
		if k in _yard_skip:
			continue
		if p.distance_to(Vector2(_occupied[k].x, _occupied[k].y)) < foot + _occupied[k].z + 0.05:
			return false
	# (props wave 2b: _occupied is circles; the yard props also stood on lanes and half over a platform's rim)
	# (only while a compound is dressed: the lane posts stand by their lanes on purpose)
	if _dressing:
		var fp := _footprint(id, p, face)
		if not _level_footing(fp) or (not lanes_ok and _fp_on_lane(fp)) or not _clear_of_small(p, _prop_reach(id)):
			return false
	_place(id, p, face, 0.0, false)
	_occupied.append(Vector3(p.x, p.y, foot))
	return true


## A small prop's footprint on the local plane: its mesh's bounds (x, z) turned as _place would turn it, 92% (as
## village_test's prop check measures it), plus its centre last.
func _footprint(id: String, p: Vector2, face: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var m := kit.mesh(id)
	if m == null:
		out.append(p)
		return out
	var dir := dir_at(p)
	var basis := _basis_at(dir, face)
	var pos := dir * (data.radius + ground_h(p))
	var bb := m.get_aabb()
	var c := bb.get_center()
	for s: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		out.append(local_of(pos + basis * Vector3(c.x + s.x * bb.size.x * 0.46, 0.0, c.z + s.y * bb.size.z * 0.46)))
	out.append(p)
	return out


## No small prop (radius under 2 m: clutter, pots, posts) within reach of `p`, each by its own mesh's reach. (props wave 2b: the yard
## props and the door clutter only kept apart by _occupied's circles, smaller than the meshes, so they stood in each other.)
func _clear_of_small(p: Vector2, reach: float) -> bool:
	for b in buildings:
		if float(b.radius) >= 2.0:
			continue
		var d := p.distance_to(b.local)
		if d < 3.0 and d < (reach + _prop_reach(b.id)) * 1.25:  # (reach is a circle; the meshes' corners reach further)
			return false
	return true


## Not more than 10 cm into any home's or hall's wall (props stand against walls by design; the walls lean in).
func _clear_of_walls(p: Vector2, reach: float) -> bool:
	for b in buildings:
		if float(b.radius) < 2.0:
			continue
		var wall := float((kit.info(b.id).get("wall", [float(b.radius) * 0.8]) as Array)[0])
		if p.distance_to(b.local) < wall + reach * 1.15 - 0.1:  # (reach is a circle; the corners reach further)
			return false
	return true


## Is a footprint wholly on one level: not half over a platform's rim (where it floats or sinks into the wall)?
func _level_footing(fp: PackedVector2Array) -> bool:
	var p := fp[fp.size() - 1]
	for t in _terraces:
		if p.distance_to(t.center) > float(t.reach) + 1.5:
			continue
		var ins := 0
		for q in fp:
			ins += 1 if _inside(t.outline, q) else 0
		if ins > 0 and ins < fp.size():
			return false
	return true


## Does a footprint touch a lane (its corners, its edges' middles and its centre, against the lane's width)?
func _fp_on_lane(fp: PackedVector2Array) -> bool:
	var n := fp.size() - 1
	for i in n:
		if _near_lane(fp[i], 0.15) or _near_lane((fp[i] + fp[(i + 1) % n]) * 0.5, 0.15):
			return true
	return _near_lane(fp[n], 0.15)


## Does a rectangle (half extents `half`: across, along `out`) centred at `p` lie on the home's platform?
func _on_platform(rec: Dictionary, p: Vector2, out: Vector2, half: Vector2) -> bool:
	if rec.terrace < 0:
		return false
	var outline: Array = _terraces[rec.terrace].outline
	for c: Vector2 in [Vector2.ZERO, Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		if not _inside(outline, p + out.orthogonal() * c.x * half.x + out * c.y * half.y):
			return false
	return true


## Is `p` within `margin` of another part of a composite building (a second dome, the annex)?
func _in_parts(rec: Dictionary, p: Vector2, margin: float) -> bool:
	var face := _flat((rec.basis as Basis) * Vector3(0, 0, -1))
	for part in kit.info(rec.id).get("parts", []).slice(1):
		var q := _plane(rec.local, face, float(part[0]), float(part[1]))
		if p.distance_to(q) < float(part[2]) + margin:
			return true
	return false


## A low woven fence round a home's front yard, along its platform's rim, a gate on the door's axis.
func _yard_fence(rec: Dictionary, c: Vector2, out: Vector2) -> void:
	var t: Dictionary = _terraces[rec.terrace]
	var outline: Array = t.outline
	# The platform rim at an angle seen from the hut's centre, inset a little.
	var rim := func(ang: float) -> Vector2:
		var best := 0.0
		var best_d := INF
		for q: Vector2 in outline:
			var v := q - c
			var d := absf(angle_difference(v.angle(), ang))
			if d < best_d:
				best_d = d
				best = v.length()
		return c + Vector2(cos(ang), sin(ang)) * (best - 0.35)
	var r0: float = ((rim.call(out.angle()) as Vector2) - c).length()
	var step := 1.9 / maxf(r0, 2.0)
	var span := 2 + _rng.randi_range(0, 1)
	var prev: Vector2 = rim.call(out.angle() - step * (span + 0.5))
	for k in range(-span, span + 1):
		var nxt: Vector2 = rim.call(out.angle() + step * (k + 0.5))
		var mid := (prev + nxt) * 0.5
		if not _in_parts(rec, mid, 0.4):
			_fence_run(prev, nxt, k == 0, true)
		prev = nxt


## A small kitchen garden beside a home: one tilled bed edged with stone, two rows of vegetables.
func _kitchen_garden(rec: Dictionary, c: Vector2, out: Vector2) -> bool:
	var pc: Vector2 = rec.get("plat_c", c)
	var pr: float = rec.get("plat_r", _reach(rec.id))
	for attempt in 30:
		var sgn := 1.0 if attempt % 2 == 0 else -1.0
		var ang := out.angle() + sgn * _rng.randf_range(0.7, 2.8)
		var dv := Vector2(cos(ang), sin(ang))
		var size := Vector2(_rng.randf_range(2.4, 3.4), _rng.randf_range(1.4, 1.9))
		var rad := size.length() * 0.5 + 0.3
		var p := pc + dv * (pr + rad + _rng.randf_range(0.3, 2.5))
		var along := dv.orthogonal()
		if p.length() + rad > radius_m * 0.95:
			_garden_misses["edge"] = _garden_misses.get("edge", 0) + 1
			continue
		if not _free(p, rad, 0.4):
			_garden_misses["occupied"] = _garden_misses.get("occupied", 0) + 1
			continue
		if not _dry(p, rad):
			_garden_misses["wet"] = _garden_misses.get("wet", 0) + 1
			continue
		if _ground_span(p, rad).x > _max_span(rad):
			_garden_misses["steep"] = _garden_misses.get("steep", 0) + 1
			continue
		if _near_lane(p, rad + 0.4):
			_garden_misses["lane"] = _garden_misses.get("lane", 0) + 1
			continue
		_occupied.append(Vector3(p.x, p.y, rad))
		var xforms := {}
		var crops := ["crop_bean", "crop_chard", "crop_squash", "crop_grain"]
		var first := _rng.randi() % crops.size()
		_crop_bed(p, size, along, along.orthogonal(), crops[first], crops[(first + 1) % crops.size()], xforms)
		for k in xforms:
			_multimesh(k, xforms[k], 180.0)
		_excl.append([dir_at(p), rad + 0.5])
		var first_poi := pois.size()
		for s2: float in [-1.0, 1.0]:
			_poi(TribeDefs.Poi.FIELD, p + along * size.x * 0.25 * s2, along.orthogonal() * s2, 1)
		_fields.append({center = p, size = size, along = along, beds = [{c = p, size = size}],
			pois = range(first_poi, pois.size()), kitchen = true})
		return true
	return false


## One levelled bed of crops at `bc` (`bsize` along x `along`, y `across`), two kinds in rows; adds the
## platform (tilled soil on a dry-stone edge) and the crops' transforms to `xforms`.
func _crop_bed(bc: Vector2, bsize: Vector2, along: Vector2, across: Vector2, kind_a: String, kind_b: String,
		xforms: Dictionary) -> void:
	var outline := _bed_outline(bc, bsize, along, across)
	var top := _bed_top(bc, outline)
	_add_terrace(bc, outline, top, "tilled", [across, along])
	_bed_crops(bc, bsize, along, across, kind_a, kind_b, top, xforms)


## A bed's platform outline (local points, counter-clockwise), a little larger than the bed.
func _bed_outline(bc: Vector2, bsize: Vector2, along: Vector2, across: Vector2) -> Array:
	var hx := bsize.x * 0.5 + 0.35
	var hy := bsize.y * 0.5 + 0.35
	var outline: Array = []
	for c: Vector2 in [Vector2(-hx, -hy), Vector2(hx, -hy), Vector2(hx, hy), Vector2(-hx, hy)]:
		outline.append(bc + along * c.x + across * c.y)
	var dense: Array = []
	for i in 4:
		var a: Vector2 = outline[i]
		var b: Vector2 = outline[(i + 1) % 4]
		var n := maxi(2, int(a.distance_to(b) / 0.7))
		for k in n:
			dense.append(a.lerp(b, float(k) / n))
	if not _ccw(dense):
		dense.reverse()
	return dense


## The level of a bed's platform: the highest ground under it.
func _bed_top(bc: Vector2, outline: Array) -> float:
	var top := height(bc)
	for q in outline:
		top = maxf(top, height(q))
		top = maxf(top, height(bc.lerp(q, 0.5)))
		top = maxf(top, height(bc.lerp(q, 0.25)))  # (M8 world: see _place)
		top = maxf(top, height(bc.lerp(q, 0.75)))
	return top


## A bed's crops in rows (two kinds) on its platform at `top`: transforms into `xforms` (kind -> Array).
func _bed_crops(bc: Vector2, bsize: Vector2, along: Vector2, across: Vector2, kind_a: String, kind_b: String,
		top: float, xforms: Dictionary) -> void:
	var long_x := bsize.x >= bsize.y
	var row_dir := along if long_x else across
	var row_side := across if long_x else along
	var length := bsize.x if long_x else bsize.y
	var width := bsize.y if long_x else bsize.x
	var rows := maxi(1, int(width / 0.8))
	var per := maxi(2, int(length / 0.55))
	for i in rows:
		var y := (float(i) + 0.5) / rows * width - width * 0.5
		var k: String = kind_a if i < (rows + 1) / 2 else kind_b
		for j in per:
			if _rng.randf() < 0.05:
				continue
			var x := (float(j) + 0.5) / per * length - length * 0.5 + _rng.randf_range(-0.08, 0.08)
			var lp := bc + row_dir * x + row_side * (y + _rng.randf_range(-0.06, 0.06))
			var d := dir_at(lp)
			var sc := _rng.randf_range(0.95, 1.35)
			var basis := Basis.looking_at(_flat3(along.rotated(_rng.randf() * TAU)), d).scaled(Vector3.ONE * sc)
			if not xforms.has(k):
				xforms[k] = []
			xforms[k].append(Transform3D(basis, d * (data.radius + top - 0.02)))


## Carved posts where lanes meet (with ribbons; the Bloom mark their ways).
func _carved_posts() -> void:
	var n := 0
	for pi in _path_local.size():
		var pts: Array = _path_local[pi]
		var end: Vector2 = pts[pts.size() - 1]
		if end.length() < 7.0:
			continue  # this lane ends at the plaza
		var tangent: Vector2 = (pts[pts.size() - 1] - pts[maxi(pts.size() - 3, 0)]).normalized()
		for sgn: float in [1.0, -1.0]:
			var at: Vector2 = end - tangent * 1.4 + tangent.orthogonal() * sgn * (float(_path_widths[pi]) * 0.5 + 0.55)
			if _free(at, 0.35, 0.15) and _ground_span(at, 0.4).x < 0.5:
				_prop("carved_post", at, -tangent)
				n += 1
				break
		if n >= 12:
			break
	print("village: %d carved posts" % n)


## Fieldstones along the edges of the wider lanes, on the painted border of the lane texture.
func _lane_edges() -> void:
	var n := 0
	for pi in _path_local.size():
		n = _lane_edges_of(pi, n)
	print("village: %d runs of lane-edge stones" % n)


## The edge stones of one lane (wide lanes only); `n` alternates the two stone runs. Returns the new n.
func _lane_edges_of(pi: int, n: int) -> int:
	if true:
		var w: float = _path_widths[pi]
		if w < 1.45:
			return n
		var pts: Array = _path_local[pi]
		var s := 0.0
		var next := 0.8
		for i in range(1, pts.size()):
			var a: Vector2 = pts[i - 1]
			var b: Vector2 = pts[i]
			var seg := a.distance_to(b)
			if seg < 1e-4:
				continue
			while next <= s + seg:
				var f := (next - s) / seg
				var q := a.lerp(b, f)
				var tangent := (b - a) / seg
				# (the lane breathes: VillageGround.add_strip's width at this distance)
				var ww := w * (1.0 + 0.18 * sin(next * 0.37 + w) + 0.1 * sin(next * 1.1))
				for sgn: float in [-1.0, 1.0]:
					var e := q + tangent.orthogonal() * sgn * ww * 0.34
					if e.length() < TERRACE.fire_ring + 1.0 or absf(ground_h(e) - height(e)) > 0.05:
						continue
					if _cell_or_free(e):
						var d := dir_at(e)
						var x3 := _flat3(tangent)
						x3 = (x3 - d * d.dot(x3)).normalized()
						_batch("path_edge" if (n % 2) == 0 else "path_edge_b",
							Transform3D(Basis(x3, d, x3.cross(d)), d * (data.radius + height(e) - 0.03)))
						n += 1
				next += 1.32
			s += seg
	return n


## Is any lane within `r` of `p` (its centre line plus half its width)?
func _near_lane(p: Vector2, r: float) -> bool:
	var m := r + 1.3  # (the widest lane's half width)
	for j in range(floori((p.y - m) / LANE_CELL), floori((p.y + m) / LANE_CELL) + 1):
		for i in range(floori((p.x - m) / LANE_CELL), floori((p.x + m) / LANE_CELL) + 1):
			for e: Vector3 in _lane_grid.get(Vector2i(i, j), []):
				if p.distance_to(Vector2(e.x, e.y)) < r + e.z:
					return true
	return false


## A lane's points into the grid _near_lane() looks through: (x, y, half width); and the lane's index into
## _lane_ids (which lanes pass through a cell).
func _lane_add(pi: int) -> void:
	var hw: float = float(_path_widths[pi]) * 0.5
	for q: Vector2 in _path_local[pi]:
		var key := Vector2i(floori(q.x / LANE_CELL), floori(q.y / LANE_CELL))
		if not _lane_grid.has(key):
			_lane_grid[key] = []
			_lane_ids[key] = []
		_lane_grid[key].append(Vector3(q.x, q.y, hw))
		if not pi in _lane_ids[key]:
			_lane_ids[key].append(pi)


## The lanes passing within `r` of `p` (path indices).
func _lanes_near(p: Vector2, r: float) -> Array:
	var out := []
	for j in range(floori((p.y - r) / LANE_CELL), floori((p.y + r) / LANE_CELL) + 1):
		for i in range(floori((p.x - r) / LANE_CELL), floori((p.x + r) / LANE_CELL) + 1):
			for pi: int in _lane_ids.get(Vector2i(i, j), []):
				if not pi in out:
					out.append(pi)
	return out


## Not on a platform, a field or another building (before the garden raster exists: the occupancy list).
func _cell_or_free(p: Vector2) -> bool:
	for t in _terraces:
		if p.distance_to(t.center) < t.reach + 0.3 and _inside(t.outline, p):
			return false
	return _free(p, 0.2, 0.0)


func _batch(id: String, xf: Transform3D) -> void:
	# (one set of MultiMeshes per cluster: the village, each hamlet)
	var key := id if _cluster == 0 else "%s@%d" % [id, _cluster]
	# premium props: a MultiMesh switches to its far mesh as one, by the distance to its middle. So kinds with a far mesh batch per 40 m cell:
	# a copy never shows its far mesh closer than about 52 m (FAR_AT less half a cell's diagonal), however wide the village is.
	if kit.meta.has(id + "_far"):
		var q := local_of(xf.origin.normalized())
		key += "@c%d_%d" % [int(floorf(q.x / 40.0)), int(floorf(q.y / 40.0))]
	if not _batches.has(key):
		_batches[key] = []
	_batches[key].append(xf)
	_dirty_batches[key] = true


## One MultiMesh per batched prop kind (and cluster); later calls refill only the kinds that changed.
func _flush_batches() -> void:
	var total := 0
	for key: String in _dirty_batches:
		var id := key.get_slice("@", 0)
		var xforms: Array = _batches[key]
		total += xforms.size()
		var mmi: MultiMeshInstance3D = _batch_nodes.get(key)
		if mmi == null:
			_multimesh(id, xforms, float(BATCH.get(id, 200.0)), not id in NO_SHADOW)
			mmi = get_child(get_child_count() - 1)
			mmi.name = key.replace("@", "_h")
			_batch_nodes[key] = mmi
		else:
			_fill_multimesh(mmi, xforms)
	if _start.is_empty():
		print("village: %d batched props in %d multimeshes" % [total, _batches.size()])
	_dirty_batches.clear()


func _flat(v: Vector3) -> Vector2:
	return Vector2(v.dot(_t), v.dot(_b)).normalized()


func _flat3(v: Vector2) -> Vector3:
	return (_t * v.x + _b * v.y).normalized()


static func _v3(a) -> Vector3:
	if a is Vector3:
		return a
	return Vector3(float(a[0]), float(a[1]), float(a[2]))
