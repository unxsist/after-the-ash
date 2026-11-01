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

signal built

const KIT_HUTS := ["hut_small", "hut_medium", "hut_large"]
const HUT_CAPACITY := {"hut_small": 2, "hut_medium": 3, "hut_large": 4, "hall": 8}
## Platform radius per asset (metres; the hall's is an ellipse from its wall size).
const TERRACE := {"hut_small": 3.35, "hut_medium": 3.95, "hut_large": 4.6, "shrine": 3.75, "fire_ring": 6.3,
	"well": 2.0, "woodpile": 2.1, "drying_rack": 1.9}
## Platform top surface per asset: turf, earth or tilled.
const TERRACE_TOP := {"fire_ring": "plaza", "woodpile": "earth", "drying_rack": "turf", "well": "turf"}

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
var _excl: Array = []  # [dir, radius]
var _path_jobs: Array = []  # [start Vector2, end Vector2, width]
var _path_widths: Array = []
var _path_local: Array = []  # Array[Vector2] per path
## Platforms: {center: Vector2, outline: Array[Vector2] (absolute local, CCW), top: float, kind: String,
## rect: bool, uv: [Vector2, Vector2]}
var _terraces: Array[Dictionary] = []


## Lays the village out around `center_dir` (a unit direction) and builds it. Emits `built` (deferred,
## so callers may connect right after calling).
func build(planet: PlanetData, center_dir: Vector3, radius: float, scatter_node: Scatter = null) -> void:
	data = planet
	scatter = scatter_node
	radius_m = radius
	kit = VillageKit.get_kit()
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
	is_built = true
	print("village: %d buildings, %d terraces, %d pois, %d paths" % [buildings.size(), _terraces.size(),
		pois.size(), paths.size()])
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
	for t in _terraces:
		if p.distance_to(t.center) < t.reach and _inside(t.outline, p):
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


## Dry land: well above the sea and not under running water.
func _dry(p: Vector2, r := 0.0) -> bool:
	for q: Vector2 in [p, p + Vector2(r, 0), p - Vector2(r, 0), p + Vector2(0, r), p - Vector2(0, r)]:
		if height(q) < 0.9 or data.surface2_at(dir_at(q)).g > 0.35:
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
	var r := radius_m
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
	_path_job(shrine_at + shrine_face * 4.4, Vector2.ZERO, 2.0)

	_lap("shrine")
	# The long hall on the far side of the plaza from the shrine.
	var hall_at := _best_site(21.0, 25.0, 7.6, 1.5, 12, (-shrine_at).angle(), 1.1)
	if hall_at != Vector2.INF:
		var hall := _place("hall", hall_at, -hall_at, 7.6)
		_hut_pois(hall, "hall")

	_lap("hall")
	# Huts in loose rings, doors facing the fire: the inner rings now, the outer ones after the
	# fields have found their ground.
	var count := clampi(int(r / 5.0), 8, 14)
	var placed := _huts([17.5, 27.0, 36.0], count)

	_lap("huts")
	# The spring basin near the plaza.
	var well_at := _best_site(9.5, 16.0, 2.0, 1.2, 16, shrine_at.angle() + 1.3, 1.6)
	if well_at != Vector2.INF:
		var well := _place("well", well_at, -well_at, 2.0)
		var wp: Vector3 = well.pos + (well.basis as Basis) * _v3(kit.info("well").get("water", [0, 0, -1.5]))
		_poi_world(TribeDefs.Poi.WATER, wp.normalized(), well.pos - wp, 2)
		_path_job(well_at - well_at.normalized() * 2.2, Vector2.ZERO, 1.2)

	# Drying racks between the huts.
	for k in 2:
		var at := _best_site(9.0, 26.0, 1.9, 1.0, 16)
		if at != Vector2.INF:
			_place("drying_rack", at, at.orthogonal(), 1.9)
			_path_job(at - at.normalized() * 2.0, Vector2.ZERO, 1.0)

	_lap("well, racks")
	_fields()
	_lap("fields")
	placed += _huts([44.0, 51.0, 36.0], count - placed)
	print("village: %d of %d huts placed" % [placed, count])
	_woodpile()
	_entrance()
	_lap("woodpile, entrance")
	_route_paths()
	_lap("paths")
	_lantern_posts()
	_clutter()
	_grove()
	_lap("posts, clutter, grove")
	_garden()
	_bunting()
	_lap("garden, bunting")


## Round huts on rings of radius `rings` (metres), up to `count`; returns how many were placed.
func _huts(rings: Array, count: int) -> int:
	var placed := 0
	for rr: float in rings:
		var slots := int(TAU * rr / 10.0)
		var a0 := _rng.randf() * TAU
		for k in slots:
			if placed >= count:
				break
			var id: String = KIT_HUTS[_pick([0.38, 0.42, 0.2])]
			var tr: float = TERRACE[id]
			for attempt in 16:
				var a := a0 + TAU * (k + _rng.randf_range(-0.4, 0.4)) / slots
				var p := Vector2(cos(a), sin(a)) * (rr + _rng.randf_range(-3.5, 3.5))
				if p.length() + tr > radius_m * 0.95 or not _site_ok(p, tr, 1.2):
					continue
				var hut := _place(id, p, -p, tr)
				_hut_pois(hut, id)
				placed += 1
				break
	return placed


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
## walking surface, sunk a little. `r` reserves space (0 = none). Returns the building record.
func _place(id: String, p: Vector2, face: Vector2, r: float, occupy := true) -> Dictionary:
	var dir := dir_at(p)
	var up := dir
	var fwd3 := _t * face.x + _b * face.y
	fwd3 = (fwd3 - up * up.dot(fwd3)).normalized()
	var basis := Basis.looking_at(fwd3, up)
	var info := kit.info(id)
	var base_h: float
	if TERRACE.has(id) or id == "hall":
		var outline := _outline(id, p, face)
		var top := -INF
		for q in outline:
			top = maxf(top, height(q))
		for f: float in [0.0, 0.5]:
			for q in outline:
				top = maxf(top, height(p.lerp(q, f)))
		var kind: String = TERRACE_TOP.get(id, "turf")
		_add_terrace(p, outline, top, kind)
		base_h = top
	else:
		base_h = ground_h(p) - (0.04 if r < 1.0 else 0.08)
	var pos := dir * (data.radius + base_h)
	var mi := MeshInstance3D.new()
	mi.name = "%s_%d" % [id, buildings.size()]
	mi.mesh = kit.mesh(id)
	mi.set_instance_shader_parameter("variant", _rng.randf())
	if r < 1.0:
		mi.visibility_range_end = 220.0
		mi.visibility_range_end_margin = 30.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mi)
	mi.global_transform = Transform3D(basis, pos)
	var rr: float = info.get("radius", r)
	if occupy and r > 0.0:
		_occupied.append(Vector3(p.x, p.y, maxf(r, rr)))
	# Keep trees well clear of roofs (their crowns are wide); small props only need their footprint.
	var foot: float = info.get("footprint", rr)
	_excl.append([dir, (rr + 5.0) if r > 2.0 else maxf(foot, 0.6)])
	var rec := {id = id, pos = pos, dir = dir, basis = basis, radius = rr, node = mi, local = p}
	buildings.append(rec)
	# Lights and smoke that come with the asset.
	if info.has("chimney"):
		life.add_chimney(pos + basis * _v3(info.chimney), up)
	if id in KIT_HUTS or id == "hall":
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
			life.add_halo(wp + wo * 0.05, 0.8, rec.owner, 0.5)
			life.add_pool(pos + wo.normalized() * (_v3(w.pos).length() + 1.1), up, wo, "window", 2.6, 0.4, rec.owner, 3.0)
	if id == "lantern_post":
		rec.owner = life.add_owner([mi], _rng.randf_range(23.8, 25.2))
		for l in info.get("lanterns", []):
			_lantern(pos + basis * _v3(l), up, rec.owner, 1.1)
	if id == "fire_ring":
		life.add_fire(pos + up * 0.05, up, float(_v3(info.get("light", [0, 0.75, 0])).y))
		# The bonfire's glow seen from afar (through its own smoke).
		life.add_halo(pos + up * 1.0, 2.4, -1, 0.4)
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


## Platform outline (absolute local points, counter-clockwise) for an asset at `p` facing `face`.
func _outline(id: String, p: Vector2, face: Vector2) -> Array:
	var out: Array = []
	var n := 40
	var a := 0.0
	var b := 0.0
	if id == "hall":
		var wall: Array = kit.info("hall").get("wall", [6.4, 3.6])
		a = float(wall[0]) + 1.1
		b = float(wall[1]) + 1.1
		n = 56
	else:
		a = TERRACE[id]
		b = a
	# The asset's local x (right) and forward in the plane.
	var fw := face.normalized()
	var right := -fw.orthogonal()
	var seed := _rng.randf() * TAU
	for k in n:
		var ang := TAU * k / n
		var wob := 1.0 + 0.035 * sin(ang * 3.0 + seed) + 0.02 * sin(ang * 7.0 + seed * 2.0)
		var q := right * cos(ang) * a * wob + fw * sin(ang) * b * wob
		out.append(p + q)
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


func _add_terrace(p: Vector2, outline: Array, top: float, kind: String, uv := [Vector2(1, 0), Vector2(0, 1)]) -> void:
	var reach := 0.0
	for q in outline:
		reach = maxf(reach, p.distance_to(q))
	_terraces.append({center = p, outline = outline, top = top, kind = kind, reach = reach + 0.1, uv = uv})


## Door POIs, a light at each door and the path from the door to the plaza.
func _hut_pois(rec: Dictionary, id: String) -> void:
	var b: Basis = rec.basis
	var info := kit.info(id)
	var doors: Array = info.get("doors", [])
	for d in doors:
		var wp: Vector3 = rec.pos + b * _v3(d.pos)
		var out: Vector3 = b * _v3(d.out)
		var cap := ceili(float(HUT_CAPACITY.get(id, 3)) / maxi(doors.size(), 1))
		_poi_world(TribeDefs.Poi.HUT, wp.normalized(), out, cap, {building = buildings.size() - 1})
		# Hearth light spilling out of the doorway onto the ground, and the doorway's glow from afar.
		var up: Vector3 = rec.dir
		var doorway := wp - out * 0.9
		life.add_pool(doorway + out * 1.75, up, out, "door", 5.2, 0.85, rec.owner, 3.2)
		life.add_halo(doorway + up * 0.95 + out * 0.15, 1.5, rec.owner, 0.55)
		_path_job(local_of(wp) + _flat(out) * 0.3, Vector2.ZERO, 1.3)


## A hanging lantern at `at` (world): a halo, and a small pool of light on the ground under it.
func _lantern(at: Vector3, up: Vector3, owner: int, pool := 1.0) -> void:
	life.add_halo(at, 0.8, owner)
	var g := at.normalized() * (data.radius + ground_h(local_of(at)))
	life.add_pool(g, up, _t, "lantern", 3.2 * pool, 0.6 * pool, owner, 3.0)


func _fields() -> void:
	var made := 0
	var r := radius_m
	for attempt in 120:
		if made >= 3:
			break
		var a := _rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(r * 0.6, r * 0.85)
		var size := Vector2(_rng.randf_range(6.5, 9.0), _rng.randf_range(4.0, 5.5))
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
		made += 1


func _make_field(p: Vector2, size: Vector2, along: Vector2) -> void:
	_occupied.append(Vector3(p.x, p.y, size.length() * 0.5 + 0.7))
	var across := along.orthogonal()
	# Terraced: the plot steps down the slope in beds, each levelled on its own dry-stone platform.
	# Split it across whichever axis falls more.
	var fall_along := absf(height(p + along * size.x * 0.5) - height(p - along * size.x * 0.5))
	var fall_across := absf(height(p + across * size.y * 0.5) - height(p - across * size.y * 0.5))
	var split_across := fall_across >= fall_along
	var fall := maxf(fall_along, fall_across)
	var beds := clampi(int(round(fall / 0.45)) + 1, 2, 4)
	var crops := ["crop_grain", "crop_bean", "crop_squash", "crop_chard"]
	var first := _rng.randi() % crops.size()
	var xforms: Dictionary = {}
	var gap := 0.3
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
		var bc := p + along * boff.x + across * boff.y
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
		var top := height(bc)
		for q in dense:
			top = maxf(top, height(q))
			top = maxf(top, height(bc.lerp(q, 0.5)))
		_add_terrace(bc, dense, top, "tilled", [across, along])
		# Crop rows along the bed's long side; neighbouring beds grow different things.
		var long_x := bsize.x >= bsize.y
		var row_dir := along if long_x else across
		var row_side := across if long_x else along
		var length := bsize.x if long_x else bsize.y
		var width := bsize.y if long_x else bsize.x
		var rows := maxi(1, int(width / 0.8))
		var per := maxi(2, int(length / 0.55))
		var kind_a: String = crops[(first + bi) % crops.size()]
		var kind_b: String = crops[(first + bi + 2) % crops.size()] if _rng.randf() < 0.35 else kind_a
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
	_excl.append([dir_at(p), size.length() * 0.5 + 1.5])
	for k in xforms:
		_multimesh(k, xforms[k], 200.0)
	# Willow fence round the whole plot with a gate toward the village.
	var fx := size.x * 0.5 + 0.75
	var fy := size.y * 0.5 + 0.75
	var toward := -p.normalized()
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
			_path_job(gate + (gate - p).normalized() * 0.2, Vector2.ZERO, 1.2)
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
		var rec := _place(id, c, dirv.orthogonal(), 0.0, false)
		# The panel runs along its local x: align it with the run and stretch it to close the gaps.
		var x3 := _flat3(dirv)
		var up: Vector3 = rec.dir
		x3 = (x3 - up * up.dot(x3)).normalized()
		var nb := Basis(x3, up, x3.cross(up)).orthonormalized()
		(rec.node as MeshInstance3D).global_transform = Transform3D(nb.scaled(Vector3(L / n / seg_len, 1.0, 1.0)), rec.pos)
		rec.basis = nb


func _woodpile() -> void:
	# Out by the trees: high life just beyond the spot.
	var best := Vector2.INF
	var best_score := -INF
	for k in 64:
		var a := _rng.randf() * TAU
		var p := Vector2(cos(a), sin(a)) * _rng.randf_range(radius_m * 0.45, radius_m * 0.75)
		if not _site_ok(p, 2.1, 1.0):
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
	_path_job(at + dirv * 8.0, Vector2.ZERO, 2.0)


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
	var items := ["jar", "jar_small", "basket", "basket_tall", "stool", "planter", "planter", "jar_small"]
	for rec in buildings.duplicate():
		if not (rec.id in KIT_HUTS or rec.id == "hall"):
			continue
		var info := kit.info(rec.id)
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
					_place(id, at, out.rotated(_rng.randf_range(-1.0, 1.0)), 0.0, false)
		# Firewood stacked against the wall round the side.
		if rec.id in KIT_HUTS and _rng.randf() < 0.7:
			var b: Basis = rec.basis
			var side := _flat(b * Vector3(1.0 if _rng.randf() < 0.5 else -1.0, 0.0, 0.0))
			var wall: float = float(info.get("wall", [3.0])[0])
			var at: Vector2 = (rec.local as Vector2) + side * (wall + 0.32)
			_place("firewood", at, side, 0.0, false)
	# Stools, baskets and planters round the plaza.
	for k in 8:
		var a := TAU * (k + _rng.randf_range(0.2, 0.8)) / 8.0
		var at := Vector2(cos(a), sin(a)) * _rng.randf_range(4.8, 5.6)
		_place(["stool", "planter", "basket", "jar_small"][k % 4], at, -at, 0.0, false)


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
				# Ferns where the meadow frays into the wood.
				if lawn > 0.12 and lawn < 0.4 and _rng.randf() < 0.3:
					ferns.append(_veg_xf(p, 0.7, 1.2))
				continue
			var drift := noise.get_noise_2d(p.x, p.y)
			var edge := _cell_near(i, j, Cell.PATH) or _cell_near(i, j, Cell.BUILT) or _cell_near(i, j, Cell.FIELD)
			if c == Cell.RIM:
				# The turf ring round a hut, outside its wall: flowers against the daub.
				if _rng.randf() < 0.55:
					flowers.append(_veg_xf(p, 0.55, 0.95))
				continue
			# Flowers in drifts, thicker along the path edges and the platforms.
			var f_chance := smoothstep(0.05, 0.45, drift) * 0.9 + (0.35 if edge else 0.0)
			if _rng.randf() < f_chance:
				flowers.append(_veg_xf(p, 0.6, 1.15))
			elif _rng.randf() < 0.75:
				grass.append(_veg_xf(p, 0.7, 1.25))
	_plant("bloom_grass", grass, 120.0, false)
	_plant("bloom_flowers", flowers, 200.0, false)
	_plant("bloom_ferns", ferns, 130.0, false)

	# Shrubs at the foot of the platforms, on the side away from the door.
	var shrubs := {"bloom_bush_wide": [], "bloom_bush_round": []}
	for rec in buildings:
		if not (rec.id in KIT_HUTS or rec.id == "hall" or rec.id == "shrine"):
			continue
		var c: Vector2 = rec.local
		var tr: float = TERRACE.get(rec.id, 7.6)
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
		_plant(id, trees[id], 900.0, true)
	print("village: garden %d grass, %d flowers, %d ferns, %d shrubs, %d trees" % [grass.size(), flowers.size(),
		ferns.size(), shrubs.bloom_bush_wide.size() + shrubs.bloom_bush_round.size(),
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
					# Not over running water (very wet ground), nor up steep rock.
					a *= 1.0 - smoothstep(0.5, 0.8, data.surface2_at(dir_at(p)).g)
					var gx := height(p + Vector2(2.0, 0)) - height(p - Vector2(2.0, 0))
					var gy := height(p + Vector2(0, 2.0)) - height(p - Vector2(0, 2.0))
					var grad := Vector2(gx, gy).length() / 4.0
					a *= 1.0 - smoothstep(0.6, 1.0, grad + noise.get_noise_2d(p.y, p.x) * 0.15)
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
		if rec.id in KIT_HUTS or rec.id == "hall" or rec.id == "shrine" or rec.id == "fire_ring":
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
func _plant(id: String, xforms: Array, view_range: float, shadows: bool) -> void:
	if xforms.is_empty():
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
		xf.origin -= origin
		mm.set_instance_transform(i, xf * local)
		# Fully grown, alive, no ash (see foliage.gdshader): only the variation seed.
		mm.set_instance_custom_data(i, Color(_rng.randf() * 0.999, 0.0, 0.0, 0.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Garden_" + id
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = view_range * 0.15
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)
	mmi.global_position = origin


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

func _path_job(from: Vector2, to: Vector2, width: float) -> void:
	_path_jobs.append([from, to, width])


## Turns path jobs into polylines that bend around buildings (an elastic band pushed out of every
## footprint), ending at the plaza's rim.
func _route_paths() -> void:
	# Nearest first, so the paths from further out can join them: a branching network of lanes
	# rather than a spoke from every door to the fire.
	_path_jobs.sort_custom(func(x: Array, y: Array) -> bool: return (x[0] as Vector2).length() < (y[0] as Vector2).length())
	for job in _path_jobs:
		var a: Vector2 = job[0]
		var b: Vector2 = job[1]
		var width: float = job[2]
		if b == Vector2.ZERO:
			b = a.normalized() * 4.8  # on the plaza
			# ...or onto a path already laid, when one passes much closer than the plaza.
			var best := a.distance_to(b) - 3.0
			for pts: Array in _path_local:
				for i in range(2, pts.size() - 1):
					var q: Vector2 = pts[i]
					var d := a.distance_to(q)
					# (heading inward, not doubling back past the start)
					if d < best and q.length() < a.length() - 1.5:
						best = d
						b = q
		var L := a.distance_to(b)
		var n := maxi(3, int(L / 1.1))
		var pts: Array[Vector2] = []
		var bend := _rng.randf_range(-0.1, 0.1) * L
		for i in n + 1:
			var f := float(i) / n
			pts.append(a.lerp(b, f) + (b - a).normalized().orthogonal() * bend * sin(PI * f))
		for it in 30:
			for i in range(1, n):
				var q := pts[i]
				for o in _occupied:
					var c := Vector2(o.x, o.y)
					if c.length() < 0.1:
						continue  # the plaza itself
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
	for pts in _path_local:
		var world := PackedVector3Array()
		for q in pts:
			world.append(ground_point(q))
		paths.append(world)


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
		var dirs: Array = []
		var uvs := PackedVector2Array()
		var wear := PackedFloat32Array()
		for j in n:
			for i in n:
				var p := _cell_center(i, j)
				dirs.append(dir_at(p))
				uvs.append(p)
				var c := _cells[j * n + i]
				wear.append(0.35 if (c == Cell.PATH or _cell_near(i, j, Cell.PATH)) else 0.0)
		lg.lift = 0.06
		lg.add_grid(dirs, uvs, _lawn, wear, n, origin)
		var lm := lg.commit(VillageGround.lawn_material())
		if lm:
			_ground_node("Lawn", lm, origin, false)
	# Trodden paths and worn patches (soft-edged, over the terrain and below the platforms).
	var g := VillageGround.new(data)
	for rec in buildings:
		if rec.id in ["fire_ring", "well", "woodpile"]:
			g.add_disc(rec.dir, float(TERRACE.get(rec.id, 2.0)) + 1.4, origin, 0.4)
	for i in _path_local.size():
		var dirs: Array = []
		for q in _path_local[i]:
			dirs.append(dir_at(q))
		g.add_strip(dirs, _path_widths[i], origin, 0.5)
	var m := g.commit(VillageGround.path_material())
	if m:
		_ground_node("Paths", m, origin, false)


func _ground_node(node_name: String, mesh: ArrayMesh, origin: Vector3, shadows: bool) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = origin


func _apply_exclusions() -> void:
	if scatter == null or scatter.data == null:
		return
	# The clearing: the wild scatter keeps out of the whole village (it plants its own garden, see
	# _garden()); buildings near the rim also keep the crowns of the wood beyond off their roofs.
	_exclude(center, radius_m * 0.92)
	for e in _excl:
		_exclude(e[0], e[1])
	print("village: %d exclusions, scatter has _tiles: %s" % [_excl.size(), "_tiles" in scatter])
	# Scatter.add_exclusion only re-evaluates tiles whose data changed, so plants already growing in
	# the village would stay. Make the touched tiles look again.
	if "_tiles" in scatter:
		# Finish the passes Scatter has under way first: a pass resumed mid-tile would skip the cells
		# before its cursor, and the plants there would never see the clearing.
		scatter.process_queue(INF)
		var regions := {}
		for e in _excl:
			regions[PlanetData.region_of(e[0])] = true
		# Every region the clearing touches.
		for j in range(-6, 7):
			for i in range(-6, 7):
				var p := Vector2(i, j) * radius_m / 6.0
				if p.length() <= radius_m:
					regions[PlanetData.region_of(dir_at(p))] = true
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


func _flat(v: Vector3) -> Vector2:
	return Vector2(v.dot(_t), v.dot(_b)).normalized()


func _flat3(v: Vector2) -> Vector3:
	return (_t * v.x + _b * v.y).normalized()


static func _v3(a) -> Vector3:
	if a is Vector3:
		return a
	return Vector3(float(a[0]), float(a[1]), float(a[2]))
