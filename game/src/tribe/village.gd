class_name Village
extends Node3D
## A Bloom village laid out around a point on the planet (see the plan of milestone 3, "Village").
##
## Layout (all in a local tangent plane around the heart, metres; see _layout()):
##   - the heart is the flattest dry spot near `center`: the stone fire ring on a trodden plaza with
##     log benches around it; the shrine (a carved stone dais around the sacred tree) beside it
##   - the long hall, then 8-14 round huts in two loose rings, doors facing the fire
##   - the spring basin and drying racks between the rings, the woodpile and chopping block out by
##     the trees, fields with crops and willow fences on gentle damp ground at the edge, two totems
##     flanking the main way in, lantern posts along the paths
##   - trodden earth paths from every door (and work place) to the plaza, bending around buildings
## Every site is checked for slope and water; buildings sit on the lowest ground under their footprint
## (sunk in), never floating. Vegetation is kept off footprints, paths and fields via
## Scatter.add_exclusion().
##
## `pois` lists the places people use (TribeDefs.Poi): {type, pos, up, facing, capacity} plus
## optional `sit` (bench seats) and `building` (an index into `buildings`). `paths` holds the path
## polylines (world positions) for routing.

signal built

const KIT_HUTS := ["hut_small", "hut_medium", "hut_large"]
const HUT_CAPACITY := {"hut_small": 2, "hut_medium": 3, "hut_large": 4, "hall": 8}
## Steepest ground a building accepts (height change over its footprint radius).
const MAX_SLOPE := 0.2

var data: PlanetData
var scatter: Scatter
var kit: VillageKit
var life: VillageLife
## Unit direction of the village heart (the fire).
var center := Vector3.UP
var radius_m := 60.0
var pois: Array[Dictionary] = []
## Placed buildings and props: {id, pos (world, on the ground), dir, basis, radius, node}.
var buildings: Array[Dictionary] = []
## Path polylines in world space (PackedVector3Array each), for walking routes.
var paths: Array = []
var is_built := false
var hour := 12.0

var _rng := RandomNumberGenerator.new()
var _t := Vector3.RIGHT  # local tangent frame at the heart: x
var _b := Vector3.FORWARD  # y
var _occupied: Array[Vector3] = []  # (x, y, radius) in the local plane
var _excl: Array = []  # [dir, radius]
var _path_jobs: Array = []  # [start Vector2, end Vector2, width]


## Lays the village out around `center_dir` (a unit direction) and builds it. Emits `built` (deferred,
## so callers may connect right after calling).
func build(planet: PlanetData, center_dir: Vector3, radius: float, scatter_node: Scatter = null) -> void:
	data = planet
	scatter = scatter_node
	radius_m = radius
	kit = VillageKit.get_kit()
	_rng.seed = hash(center_dir) & 0x7fffffff
	center = _find_heart(center_dir.normalized(), radius * 0.3)
	var up := center
	_t = up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	_b = up.cross(_t)
	life = VillageLife.new()
	life.name = "Life"
	life.kit = kit
	add_child(life)
	var t0 := Time.get_ticks_msec()
	_layout()
	_build_ground()
	_apply_exclusions()
	set_hour(hour)
	life.snap()
	is_built = true
	print("village: %d buildings, %d pois, %d paths in %d ms" % [buildings.size(), pois.size(), paths.size(),
		Time.get_ticks_msec() - t0])
	built.emit.call_deferred()


## All POIs of one TribeDefs.Poi type.
func pois_of(type: int) -> Array:
	return pois.filter(func(p: Dictionary) -> bool: return p.type == type)


## Local hour at the village (0..24): fire, smoke and lights follow it.
func set_hour(h: float) -> void:
	hour = fposmod(h, 24.0)
	if life:
		life.set_hour(hour)


# --- Local plane <-> planet --------------------------------------------------------------------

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


func height(p: Vector2) -> float:
	return data.height_at(dir_at(p))


## Height spread (max - min) over a disc, and its minimum.
func _ground_span(p: Vector2, r: float) -> Vector2:
	var lo := height(p)
	var hi := lo
	for k in 10:
		var a := TAU * k / 10.0
		for f in [0.55, 1.0]:
			var h := height(p + Vector2(cos(a), sin(a)) * r * f)
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return Vector2(hi - lo, lo)


## True where the ground is dry land (not sea, not a pond): heights over sea level with margin.
func _dry(p: Vector2) -> bool:
	return height(p) > 0.9 and data.surface2_at(dir_at(p)).g < 0.35


func _free(p: Vector2, r: float, gap := 1.0) -> bool:
	for o in _occupied:
		if p.distance_to(Vector2(o.x, o.y)) < r + o.z + gap:
			return false
	return true


## The flattest dry spot within `search` metres of `start`, preferring the middle.
func _find_heart(start: Vector3, search: float) -> Vector3:
	var saved := center
	center = start
	_t = start.cross(Vector3.UP if absf(start.y) < 0.95 else Vector3.RIGHT).normalized()
	_b = start.cross(_t)
	var best := Vector2.ZERO
	var best_score := INF
	for ring in 6:
		var r := search * ring / 5.0
		var n := 1 if ring == 0 else 6 + ring * 4
		for k in n:
			var p := Vector2(cos(TAU * k / n), sin(TAU * k / n)) * r
			if height(p) < 1.2:
				continue
			var span := _ground_span(p, 12.0)
			var score := span.x + r * 0.04
			if score < best_score:
				best_score = score
				best = p
	var d := dir_at(best)
	center = saved
	return d


# --- Layout ------------------------------------------------------------------------------------

func _layout() -> void:
	var r := radius_m
	# The heart: fire, plaza, benches.
	_place("fire_ring", Vector2.ZERO, Vector2(0, 1), 1.6)
	_occupied.append(Vector3(0, 0, 5.2))  # the plaza stays open
	for k in 5:
		var a := TAU * (k + 0.5) / 5.0 + 0.3
		var p := Vector2(cos(a), sin(a)) * 3.4
		_place("bench", p, -p, 0.0)
		var seat_dir := -p.normalized()
		for off in [-0.6, 0.0, 0.6]:
			_poi(TribeDefs.Poi.FIRE, p + seat_dir.orthogonal() * off - seat_dir * 0.35, -p, 1, {sit = true})
	for k in 10:
		var a := TAU * k / 10.0
		var p := Vector2(cos(a), sin(a)) * 2.3
		_poi(TribeDefs.Poi.FIRE, p, -p, 2)

	# The shrine beside the plaza, on the flattest side.
	var shrine_at := _best_site(11.5, 13.5, 4.0, 3.5, 12)
	if shrine_at == Vector2.INF:
		shrine_at = Vector2(12.0, 0.0)
	var shrine_face := -shrine_at.normalized()
	var shrine := _place("shrine", shrine_at, shrine_face, 4.6)
	_occupied.append(Vector3(shrine_at.x, shrine_at.y, 7.5))  # the sacred tree's crown
	_excl.append([dir_at(shrine_at), 7.0])
	var sb := shrine.basis as Basis
	for s in kit.info("shrine").get("pray", []):
		var lp: Vector3 = sb * _v3(s.pos)
		var lo: Vector3 = sb * _v3(s.out)
		var wp: Vector3 = shrine.pos + lp
		_poi_world(TribeDefs.Poi.SHRINE, dir_of(wp), -lo, 2)
	_path_job(shrine_at + shrine_face * 4.0, Vector2.ZERO, 2.2)

	# The long hall on the far side of the plaza from the shrine.
	var hall_ang := (-shrine_at).angle()
	var hall_at := _best_site(19.0, 23.0, 7.4, 6.0, 9, hall_ang, 0.9)
	if hall_at != Vector2.INF:
		var hall := _place("hall", hall_at, -hall_at, 7.4)
		_hut_pois(hall, "hall")

	# Huts in two loose rings, doors facing the fire.
	var count := clampi(int(r / 5.0), 8, 14)
	var placed := 0
	var ring_radii := [17.0, 27.0, 35.0]
	for ring in ring_radii.size():
		var rr: float = ring_radii[ring]
		var slots := int(TAU * rr / 10.5)
		var a0 := _rng.randf() * TAU
		for k in slots:
			if placed >= count:
				break
			var id: String = KIT_HUTS[_pick([0.38, 0.42, 0.2])]
			var hr: float = kit.info(id).get("radius", 3.5)
			var a := a0 + TAU * (k + _rng.randf_range(-0.25, 0.25)) / slots
			var p := Vector2(cos(a), sin(a)) * (rr + _rng.randf_range(-2.0, 2.5))
			if p.length() + hr > r * 0.92 or not _site_ok(p, hr, 1.8):
				continue
			var hut := _place(id, p, -p, hr)
			_hut_pois(hut, id)
			placed += 1

	# The spring basin between the rings, toward the shrine side.
	var well_at := _best_site(10.0, 15.0, 1.8, 1.6, 14, shrine_at.angle() + 1.2, 1.4)
	if well_at != Vector2.INF:
		var well := _place("well", well_at, -well_at, 1.8)
		var wb := well.basis as Basis
		var wp: Vector3 = well.pos + wb * _v3(kit.info("well").get("water", [0, 0, -1.5]))
		_poi_world(TribeDefs.Poi.WATER, dir_of(wp), (well.pos - wp), 2)
		_path_job(well_at + (-well_at.normalized()) * 1.8, Vector2.ZERO, 1.2)

	# Drying racks near the huts.
	for k in 2:
		var at := _best_site(9.0, 24.0, 1.8, 1.6, 16)
		if at != Vector2.INF:
			_place("drying_rack", at, at.orthogonal(), 1.8)

	# Fields on gentle damp ground at the edge.
	_fields()
	# The woodpile out by the trees, with the chopping block.
	_woodpile()
	# Two totems flanking the main way in (downhill, away from the shrine).
	_entrance()
	# Lantern posts along the paths, clutter by the doors, the grove's edge.
	_route_paths()
	_lantern_posts()
	_clutter()
	_grove()


## A random hut type from weights.
func _pick(weights: Array) -> int:
	var x := _rng.randf()
	for i in weights.size():
		x -= weights[i]
		if x <= 0.0:
			return i
	return weights.size() - 1


## Is a building of radius `r` fine at `p`: dry, gentle, free, inside the village?
func _site_ok(p: Vector2, r: float, gap := 1.5) -> bool:
	if not _free(p, r, gap):
		return false
	if not _dry(p):
		return false
	var span := _ground_span(p, r)
	if span.y < 0.7:
		return false
	return span.x <= MAX_SLOPE * r + 0.25


## The best free site on a ring (lowest slope); `around`/`spread` restrict the angle. INF if none.
func _best_site(r0: float, r1: float, r: float, gap: float, tries: int, around := INF, spread := PI) -> Vector2:
	var best := Vector2.INF
	var best_score := INF
	for k in tries * 3:
		var a := _rng.randf() * TAU if around == INF else around + _rng.randf_range(-spread, spread)
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(r0, r1)
		if not _site_ok(p, r, gap):
			continue
		var score := _ground_span(p, r).x + absf(angle_difference(a, around)) * 0.3 if around != INF else _ground_span(p, r).x
		if score < best_score:
			best_score = score
			best = p
	return best


## Places a kit asset at local `p`, facing local direction `face` (its door / front), sunk into the
## lowest ground under radius `r` (0 = just under its centre). Returns the building record.
func _place(id: String, p: Vector2, face: Vector2, r: float, occupy := true) -> Dictionary:
	var dir := dir_at(p)
	var up := dir
	var h := height(p)
	if r > 0.0:
		var span := _ground_span(p, r * 0.8)
		h = lerpf(span.y, h, 0.25)
	var sink := 0.06 if r > 2.0 else 0.03
	var pos := dir * (data.radius + h - sink)
	var fwd3 := _t * face.x + _b * face.y
	fwd3 = (fwd3 - up * up.dot(fwd3)).normalized()
	var basis := Basis.looking_at(fwd3, up)
	var mi := MeshInstance3D.new()
	mi.name = "%s_%d" % [id, buildings.size()]
	mi.mesh = kit.mesh(id)
	mi.set_instance_shader_parameter("variant", _rng.randf())
	add_child(mi)
	mi.global_transform = Transform3D(basis, pos)
	var info := kit.info(id)
	var rr: float = info.get("radius", r)
	if occupy and r > 0.0:
		_occupied.append(Vector3(p.x, p.y, maxf(r, rr)))
	var foot: float = info.get("footprint", rr)
	_excl.append([dir, maxf(foot, 0.6)])
	var rec := {id = id, pos = pos, dir = dir, basis = basis, radius = rr, node = mi, local = p}
	buildings.append(rec)
	# Lights and smoke that come with the asset.
	var b := basis
	if info.has("chimney"):
		life.add_chimney(pos + b * _v3(info.chimney), up)
	if id == "lantern_post":
		for l in info.get("lanterns", []):
			life.add_light(pos + b * _v3(l) + up * 0.05, 1.2, 7.0)
	if id == "fire_ring":
		life.add_fire(pos + up * 0.05, up, float(_v3(info.get("light", [0, 0.75, 0])).y))
	if id == "shrine":
		# The sacred tree's lanterns and the offering lamps, as one soft light under the crown.
		life.add_light(pos + up * 2.6, 2.2, 12.0)
	return rec


## Door POIs and the path from a hut's door to the plaza.
func _hut_pois(rec: Dictionary, id: String) -> void:
	var b: Basis = rec.basis
	var info := kit.info(id)
	var doors: Array = info.get("doors", [])
	for d in doors:
		var wp: Vector3 = rec.pos + b * _v3(d.pos)
		var out: Vector3 = b * _v3(d.out)
		var cap := ceili(float(HUT_CAPACITY.get(id, 3)) / maxi(doors.size(), 1))
		_poi_world(TribeDefs.Poi.HUT, dir_of(wp), out, cap, {building = buildings.size() - 1})
		# A warm light spilling out of the doorway at night.
		life.add_light(wp - out * 0.6 + rec.dir * 1.2, 1.4, 6.0)
		_path_job(local_of(wp) + _flat(out) * 0.4, Vector2.ZERO, 1.3)


func _fields() -> void:
	var made := 0
	var r := radius_m
	for attempt in 60:
		if made >= 3:
			break
		var a := _rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(r * 0.55, r * 0.8)
		var size := Vector2(_rng.randf_range(7.0, 9.5), _rng.randf_range(4.5, 6.0))
		var rad := size.length() * 0.5
		if not _free(p, rad, 1.5) or not _dry(p):
			continue
		var span := _ground_span(p, rad)
		if span.x > 0.9 or span.y < 0.8:
			continue
		# Damp ground is better: skip dry spots unless we are running out of tries.
		var moist := data.surface_at(dir_at(p)).b
		if moist < 0.25 and attempt < 40:
			continue
		_make_field(p, size, Vector2(-sin(a), cos(a)))
		made += 1


var _field_jobs: Array = []


func _make_field(p: Vector2, size: Vector2, along: Vector2) -> void:
	_occupied.append(Vector3(p.x, p.y, size.length() * 0.5))
	_field_jobs.append([p, size, along])
	var across := along.orthogonal()
	# Crops in rows along `along`.
	var crops := ["crop_grain", "crop_bean", "crop_squash", "crop_chard"]
	var kind: String = crops[_rng.randi() % crops.size()]
	var kind2: String = crops[_rng.randi() % crops.size()]
	var rows := int(size.y / 0.9)
	var per := int(size.x / 0.7)
	var xforms: Dictionary = {}
	for i in rows:
		var y := (float(i) + 0.5) / rows * size.y - size.y * 0.5
		var k: String = kind if i < rows / 2 else kind2
		for j in per:
			var x := (float(j) + 0.5) / per * size.x - size.x * 0.5 + _rng.randf_range(-0.12, 0.12)
			if _rng.randf() < 0.08:
				continue
			var lp := p + along * x + across * (y + _rng.randf_range(-0.08, 0.08))
			var d := dir_at(lp)
			var s := _rng.randf_range(0.75, 1.15)
			var basis := Basis.looking_at(_flat3(along.rotated(_rng.randf() * TAU)), d).scaled(Vector3.ONE * s)
			if not xforms.has(k):
				xforms[k] = []
			xforms[k].append(Transform3D(basis, d * (data.radius + data.height_at(d) - 0.03)))
	for k in xforms:
		_multimesh(k, xforms[k], 140.0)
	# Willow fence on three sides, a gate on the side facing the village.
	var hx := size.x * 0.5 + 0.6
	var hy := size.y * 0.5 + 0.6
	var toward := -p.normalized()
	var sides := [[Vector2(-hx, -hy), Vector2(hx, -hy)], [Vector2(hx, -hy), Vector2(hx, hy)],
		[Vector2(hx, hy), Vector2(-hx, hy)], [Vector2(-hx, hy), Vector2(-hx, -hy)]]
	var gate_side := 0
	var best := -INF
	for si in 4:
		var mid: Vector2 = (sides[si][0] + sides[si][1]) * 0.5
		var w := p + along * mid.x + across * mid.y
		var score := (w - p).normalized().dot(toward)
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
			_path_job(gate + (gate - p).normalized() * 1.0, Vector2.ZERO, 1.2)
	# Farm spots between the rows.
	for i in 6:
		var lp := p + along * _rng.randf_range(-size.x * 0.4, size.x * 0.4) + across * _rng.randf_range(-size.y * 0.4, size.y * 0.4)
		_poi(TribeDefs.Poi.FIELD, lp, along * (1.0 if i % 2 else -1.0), 1)


## Fence segments from `a` to `b` (local metres); with a gate in the middle when `gate`.
func _fence_run(a: Vector2, b: Vector2, gate: bool) -> void:
	var seg_len: float = kit.info("fence").get("length", 2.4)
	var L := a.distance_to(b)
	var n := maxi(1, int(round(L / seg_len)))
	var dirv := (b - a) / L
	var gate_i := n / 2 if gate else -1
	for i in n:
		var c := a + dirv * (L * (i + 0.5) / n)
		var id := "fence_gate" if i == gate_i else "fence"
		# Fences stretch a little to close the run; face outward-ish (x along the run).
		var rec := _place(id, c, dirv.orthogonal(), 0.0, false)
		var node: MeshInstance3D = rec.node
		var bs: Basis = rec.basis
		# Align the panel's x with the run (the asset runs along its local x).
		var x3 := _flat3(dirv)
		var up: Vector3 = rec.dir
		var nb := Basis(x3, up, x3.cross(up)).orthonormalized()
		node.global_transform = Transform3D(nb.scaled(Vector3(L / n / seg_len, 1.0, 1.0)), rec.pos)
		rec.basis = nb


func _woodpile() -> void:
	# Out by the trees: high life near the village edge.
	var best := Vector2.INF
	var best_score := -INF
	for k in 48:
		var a := _rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(radius_m * 0.45, radius_m * 0.7)
		if not _site_ok(p, 2.2, 1.5):
			continue
		var life_v := data.surface_at(dir_at(p * 1.15)).g
		if life_v > best_score:
			best_score = life_v
			best = p
	if best == Vector2.INF:
		return
	var face := -best.normalized()
	var pile := _place("woodpile", best, face, 2.2)
	var block_at := best + face * 2.6 + face.orthogonal() * 1.2
	_place("chopping_block", block_at, face, 0.9)
	for w in kit.info("woodpile").get("work", []):
		var wp: Vector3 = pile.pos + (pile.basis as Basis) * _v3(w)
		_poi_world(TribeDefs.Poi.WOODPILE, dir_of(wp), pile.pos - wp, 2)
	var bp := dir_at(block_at + face * 1.0)
	_poi_world(TribeDefs.Poi.WOODPILE, bp, dir_at(block_at) - bp, 1)
	_path_job(block_at + face * 1.2, Vector2.ZERO, 1.1)


func _entrance() -> void:
	# The way in: the lowest direction at the village edge, away from the shrine.
	var best_a := 0.0
	var best := INF
	var shrine_a := 0.0
	for rec in buildings:
		if rec.id == "shrine":
			shrine_a = (rec.local as Vector2).angle()
	for k in 24:
		var a := TAU * k / 24.0
		var p := Vector2(cos(a), sin(a)) * radius_m * 0.62
		var score := height(p) + (2.5 if absf(angle_difference(a, shrine_a)) < 1.0 else 0.0)
		if not _free(p, 2.5, 0.5):
			score += 5.0
		if score < best:
			best = score
			best_a = a
	var dirv := Vector2(cos(best_a), sin(best_a))
	var at := dirv * radius_m * 0.6
	for sgn in [-1.0, 1.0]:
		var tp: Vector2 = at + dirv.orthogonal() * 2.3 * sgn
		if _free(tp, 0.7, 0.3):
			_place("totem_round" if sgn < 0 else "totem_plank", tp, -dirv, 0.7)
	_path_job(at + dirv * 6.0, Vector2.ZERO, 2.0)


func _lantern_posts() -> void:
	var n := 0
	for path in paths:
		var pts: PackedVector3Array = path
		if pts.size() < 6:
			continue
		var i := pts.size() / 2
		var p := local_of(pts[i].normalized())
		var tangent := local_of(pts[mini(i + 1, pts.size() - 1)].normalized()) - local_of(pts[maxi(i - 1, 0)].normalized())
		var side := tangent.normalized().orthogonal() * 1.3
		var at := p + side
		if not _free(at, 0.4, 0.2):
			at = p - side
		if not _free(at, 0.4, 0.2) or at.length() < 7.0:
			continue
		_place("lantern_post", at, -side, 0.4)
		n += 1
		if n >= 7:
			break


func _clutter() -> void:
	var items := ["jar", "jar_small", "basket", "basket_tall", "stool"]
	for rec in buildings.duplicate():
		if not (rec.id in KIT_HUTS or rec.id == "hall"):
			continue
		var info := kit.info(rec.id)
		var wall: Array = info.get("wall", [3.0, 3.0])
		for d in info.get("doors", []):
			var out := _flat(((rec.basis as Basis) * _v3(d.out)))
			var door := local_of((rec.pos as Vector3) + (rec.basis as Basis) * _v3(d.pos))
			for sgn in [-1.0, 1.0]:
				if _rng.randf() < 0.25:
					continue
				var n := _rng.randi_range(1, 3)
				for k in n:
					var along: Vector2 = out.orthogonal() * float(sgn) * (1.25 + 0.45 * k + _rng.randf_range(-0.1, 0.15))
					var at: Vector2 = door - out * 0.55 + along + out * _rng.randf_range(-0.15, 0.2)
					var id: String = items[_rng.randi() % items.size()]
					_place(id, at, out.rotated(_rng.randf_range(-1.0, 1.0)), 0.0, false)
	# Stools and baskets around the plaza.
	for k in 6:
		var a := _rng.randf() * TAU
		var at := Vector2(cos(a), sin(a)) * _rng.randf_range(4.6, 5.6)
		_place(["stool", "basket", "jar_small"][k % 3], at, -at, 0.0, false)


func _grove() -> void:
	var made := 0
	for k in 36:
		var a := TAU * k / 36.0 + _rng.randf_range(-0.05, 0.05)
		var p := Vector2(cos(a), sin(a)) * radius_m * _rng.randf_range(0.85, 1.0)
		if not _dry(p) or not _free(p, 1.0, 0.5):
			continue
		if data.surface_at(dir_at(p)).g < 0.5:
			continue
		_poi(TribeDefs.Poi.GROVE, p, p, 2)
		made += 1
		if made >= 8:
			break


# --- Paths -------------------------------------------------------------------------------------

func _path_job(from: Vector2, to: Vector2, width: float) -> void:
	_path_jobs.append([from, to, width])


## Turns path jobs into polylines that bend around buildings (an elastic band pushed out of every
## footprint), ending at the plaza's rim.
func _route_paths() -> void:
	for job in _path_jobs:
		var a: Vector2 = job[0]
		var b: Vector2 = job[1]
		var width: float = job[2]
		if b == Vector2.ZERO:
			b = a.normalized() * 4.6  # the plaza rim
		var L := a.distance_to(b)
		var n := maxi(3, int(L / 1.2))
		var pts: Array[Vector2] = []
		var bend := _rng.randf_range(-0.12, 0.12) * L
		for i in n + 1:
			var f := float(i) / n
			var q := a.lerp(b, f) + (b - a).normalized().orthogonal() * bend * sin(PI * f)
			pts.append(q)
		for it in 24:
			for i in range(1, n):
				var q := pts[i]
				for o in _occupied:
					var c := Vector2(o.x, o.y)
					var rr: float = o.z + width * 0.5 + 0.4
					if c.length() < 0.1 and o.z > 5.0:
						continue  # the plaza itself
					var dv := q - c
					var dl := dv.length()
					if dl < rr:
						q = c + (dv / maxf(dl, 0.01)) * rr
				pts[i] = q
			# Smooth.
			var sm: Array[Vector2] = pts.duplicate()
			for i in range(1, n):
				sm[i] = pts[i] * 0.5 + (pts[i - 1] + pts[i + 1]) * 0.25
			pts = sm
		var world := PackedVector3Array()
		for q in pts:
			var d := dir_at(q)
			world.append(d * (data.radius + data.height_at(d)))
		paths.append(world)
		# Path waypoints every few metres.
		var acc := 0.0
		for i in range(1, pts.size()):
			acc += pts[i].distance_to(pts[i - 1])
			if acc >= 4.0 or i == pts.size() - 1:
				acc = 0.0
				_poi(TribeDefs.Poi.PATH, pts[i], pts[i] - pts[i - 1], 99)
		_excl_path(pts, width)
	_path_widths = _path_jobs.map(func(j: Array) -> float: return j[2])


var _path_widths: Array = []


func _excl_path(pts: Array[Vector2], width: float) -> void:
	var acc := 999.0
	for i in pts.size():
		if i > 0:
			acc += pts[i].distance_to(pts[i - 1])
		if acc >= 1.5:
			acc = 0.0
			_excl.append([dir_at(pts[i]), width * 0.5 + 0.3])


# --- Ground meshes, exclusions, POIs ----------------------------------------------------------

func _build_ground() -> void:
	var origin := center * (data.radius + data.height_at(center))
	var g := VillageGround.new(data)
	g.add_disc(center, 5.6, origin, 0.75)
	for rec in buildings:
		if rec.id == "shrine":
			g.add_disc(rec.dir, 4.4, origin, 0.4)
		elif rec.id == "well":
			g.add_disc(rec.dir, 2.4, origin, 0.5)
		elif rec.id == "woodpile":
			g.add_disc(rec.dir, 3.0, origin, 0.6)
	for i in paths.size():
		var pts: PackedVector3Array = paths[i]
		var dirs: Array = []
		for p in pts:
			dirs.append(p.normalized())
		g.add_strip(dirs, _path_widths[i], origin, 0.5)
	var m := g.commit(VillageGround.path_material())
	if m:
		var mi := MeshInstance3D.new()
		mi.name = "Paths"
		mi.mesh = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		mi.global_position = origin
	var fg := VillageGround.new(data)
	fg.lift = 0.12
	for f in _field_jobs:
		var p: Vector2 = f[0]
		var size: Vector2 = f[1]
		var along: Vector2 = f[2]
		fg.add_rect(dir_at(p), _flat3(along), size + Vector2(0.6, 0.6), origin)
		_excl.append([dir_at(p), size.length() * 0.5 + 0.8])
	var fm := fg.commit(VillageGround.field_material())
	if fm:
		var mi := MeshInstance3D.new()
		mi.name = "Fields"
		mi.mesh = fm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		mi.global_position = origin
	_excl.append([center, 5.8])


func _apply_exclusions() -> void:
	if scatter == null or scatter.data == null:
		return
	for e in _excl:
		scatter.add_exclusion(e[0], e[1])
	# Scatter.add_exclusion only re-evaluates tiles whose data changed, so plants already growing in
	# the village would stay. Make the touched tiles look again (and drop what they clear at once).
	if "_tiles" in scatter:
		var regions := {}
		for e in _excl:
			regions[PlanetData.region_of(e[0])] = true
		for key in regions:
			var tile = scatter._tiles.get(key)
			if tile:
				tile.seen = false
		scatter.refresh_regions(regions.keys(), true)
		# Cleared plants wither over Scatter.WITHER_SECONDS (plus a staggered start); at build time skip
		# straight past that so the village stands in clear ground from the first frame.
		scatter.time += Scatter.WITHER_SECONDS + 4.0
		scatter.refresh_regions(regions.keys(), true)
		scatter.update(INF)


func _poi(type: int, p: Vector2, facing: Vector2, capacity: int, extra := {}) -> void:
	_poi_world(type, dir_at(p), _flat3(facing), capacity, extra)


func _poi_world(type: int, dir: Vector3, facing: Vector3, capacity: int, extra := {}) -> void:
	var up := dir.normalized()
	var f := facing - up * up.dot(facing)
	f = f.normalized() if f.length() > 1e-5 else up.cross(_t).normalized()
	var poi := {type = type, pos = up * (data.radius + data.height_at(up)), up = up, facing = f, capacity = capacity}
	poi.merge(extra)
	pois.append(poi)


func _multimesh(id: String, xforms: Array, view_range: float) -> void:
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
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = 20.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)
	mmi.global_position = origin


func dir_of(world: Vector3) -> Vector3:
	return world.normalized()


func _flat(v: Vector3) -> Vector2:
	return Vector2(v.dot(_t), v.dot(_b)).normalized()


func _flat3(v: Vector2) -> Vector3:
	return (_t * v.x + _b * v.y).normalized()


static func _v3(a) -> Vector3:
	if a is Vector3:
		return a
	return Vector3(float(a[0]), float(a[1]), float(a[2]))
