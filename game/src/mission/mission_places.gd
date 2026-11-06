class_name MissionPlaces
extends RefCounted
## Places the missions pick from the generated world (M8, Mission 2): the fields, the Pale Reach the ash wind comes
## from, the slope to bind, the band for a marsh across the wind's path, and the water to cross to an island or a
## far shore. Pure functions of PlanetData (its CPU copy) and a few directions, so the headless tests check them
## on synthetic worlds and on cached generated ones (src/dev/mission_logic_test.gd).

## A crossing counts up to this much open water (m): one Rootbind bridge (WorldSim.BRIDGE_MAX_M is 42; she stands
## a little back from the shore). Wider water needs two casts (Liora walks out on the first bridge): allowed up to
## MAX_GAP_TWO when nothing narrower exists.
const MAX_GAP := 36.0
const MAX_GAP_TWO := 72.0
const MIN_GAP := 6.0
## Islands smaller than this (m^2) are rocks: no room for anyone to wait there.
const MIN_ISLAND := 60.0
## A component this large, or one that runs off the searched area, is a far shore rather than an island.
const MAX_ISLAND := 6000.0


static func dist(planet: PlanetData, a: Vector3, b: Vector3) -> float:
	return a.normalized().angle_to(b.normalized()) * planet.radius


static func mean(dirs: Array) -> Vector3:
	var s := Vector3.ZERO
	for v in dirs:
		s += v
	return s.normalized() if s.length_squared() > 1e-12 else Vector3.UP


static func ground(planet: PlanetData, dir: Vector3, lift := 0.0) -> Vector3:
	var d := dir.normalized()
	return d * (planet.radius + maxf(planet.height_at(d), 0.0) + lift)


## The unit tangent at `from` pointing along the surface toward `to`.
static func toward(from: Vector3, to: Vector3) -> Vector3:
	var f := from.normalized()
	var t := to.normalized() - f * f.dot(to.normalized())
	if t.length_squared() < 1e-12:
		t = f.cross(Vector3.UP if absf(f.y) < 0.95 else Vector3.RIGHT)
	return t.normalized()


## The point `metres` from `from` along the tangent `tangent`.
static func move(planet: PlanetData, from: Vector3, tangent: Vector3, metres: float) -> Vector3:
	var f := from.normalized()
	var axis := f.cross(tangent)
	if axis.length_squared() < 1e-12:
		return f
	return f.rotated(axis.normalized(), metres / planet.radius).normalized()


## A tangent at `at` turned by `deg` degrees around the local up.
static func turn(at: Vector3, tangent: Vector3, deg: float) -> Vector3:
	return tangent.rotated(at.normalized(), deg_to_rad(deg)).normalized()


static func is_land(planet: PlanetData, d: Vector3, above := 0.0) -> bool:
	return planet.height_at(d) > above and planet.surface2_at(d).g < 0.9


# --- The village's fields --------------------------------------------------------------------------

## The terraced fields: [{center (dir), spots (dirs)}] (the village's own field centres when it has them, else
## clusters of four or more FIELD spots: FIELD POIs also mark kitchen gardens and craft yards). As FirstRain.
static func fields_of(village: Node, planet: PlanetData) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if village == null:
		return out
	var spots: Array[Vector3] = []
	for p in village.call("pois_of", TribeDefs.Poi.FIELD):
		spots.append((p.pos as Vector3).normalized())
	var centres: Variant = village.get("_field_spots")
	if centres is Array and not (centres as Array).is_empty() and village.has_method("dir_at"):
		for c in centres:
			var cd: Vector3 = village.call("dir_at", c)
			var mine: Array = spots.filter(func(sp: Vector3) -> bool: return dist(planet, sp, cd) < 6.0)
			out.append({center = cd, spots = mine if not mine.is_empty() else [cd]})
		return out
	for at in spots:
		var joined := false
		for f in out:
			if dist(planet, f.center, at) < 7.0:
				f.spots.append(at)
				f.center = mean(f.spots)
				joined = true
				break
		if not joined:
			out.append({center = at, spots = [at]})
	return out.filter(func(f: Dictionary) -> bool: return (f.spots as Array).size() >= 4)


# --- The Pale Reach --------------------------------------------------------------------------------

## The deadest stretch of land around the fields (ash and no life), preferring the far side of the sacred hill:
## {centre (dir, the plain's middle about `reach_m` out), heading (unit tangent at the fields pointing toward it),
## score, dead (0..1)}. Sea doesn't count as dead land; where everything around is sea, the reach lies beyond
## the hill (or anywhere at all).
static func pale_reach(planet: PlanetData, fields_c: Vector3, site_dir: Vector3, reach_m := 105.0) -> Dictionary:
	var c := fields_c.normalized()
	var north := toward(c, Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT)
	var to_site := toward(c, site_dir) if site_dir != Vector3.ZERO and dist(planet, c, site_dir) > 5.0 else Vector3.ZERO
	var best := {}
	var best_score := -INF
	for k in 24:
		var t := turn(c, north, k * 15.0)
		var dead := 0.0
		var n := 0
		var land := 0
		for r in range(45, int(reach_m * 1.35) + 1, 12):
			for side in [-14.0, 0.0, 14.0]:
				var p := move(planet, move(planet, c, t, float(r)), turn(c, t, 90.0), side)
				n += 1
				if planet.height_at(p) < 0.5:
					continue
				land += 1
				var s := planet.surface_at(p)
				dead += s.r * (1.0 - clampf(s.g * 2.5, 0.0, 1.0))
		var dead_mean := dead / maxf(land, 1)
		var score := dead_mean * (float(land) / n) * 1.5
		if to_site != Vector3.ZERO:
			score += 0.3 * maxf(t.dot(to_site), 0.0)  # the far side of the hill (docs/story.md)
		if score > best_score:
			best_score = score
			best = {heading = t, score = score, dead = dead_mean, land = float(land) / n}
	best.centre = move(planet, c, best.heading, reach_m)
	return best


# --- The slope below the fields, and the green wall -------------------------------------------------

## Where to bind the soil: 14-24 m out from the fields on the windward side, on dry land below them, clear of
## the field beds. ZERO when there is no such ground (then the step uses the point 16 m upwind).
static func slope_spot(planet: PlanetData, fields: Array, fields_c: Vector3, upwind: Vector3) -> Vector3:
	var c := fields_c.normalized()
	var hc := planet.height_at(c)
	var best := Vector3.ZERO
	var best_score := -INF
	for a in range(-60, 61, 15):
		var t := turn(c, upwind, float(a))
		for r in [14.0, 17.0, 20.0, 24.0]:
			var p := move(planet, c, t, r)
			if not is_land(planet, p, 0.8):
				continue
			var clear := true
			for f: Dictionary in fields:
				for s: Vector3 in f.spots:
					if dist(planet, s, p) < 8.0:
						clear = false
			if not clear:
				continue
			var score := (hc - planet.height_at(p)) * 0.4 + cos(deg_to_rad(a)) * 2.0 - absf(r - 18.0) * 0.08
			if score > best_score:
				best_score = score
				best = p
	return best


## The band for a marsh across the wind's path: centred 26-44 m upwind of the fields where the ground is
## wettest (the brook from the spring spreads there), away from the slope spot. {centre, across (tangent),
## points (land points of the band, 7 m apart)}.
static func wall_band(planet: PlanetData, fields_c: Vector3, upwind: Vector3, avoid: Vector3, avoid_m := 14.0) -> Dictionary:
	var c := fields_c.normalized()
	var across := turn(c, upwind, 90.0)
	var best := Vector3.ZERO
	var best_score := -INF
	for r in range(26, 45, 3):
		for lat in range(-12, 13, 4):
			var p := move(planet, move(planet, c, upwind, float(r)), across, float(lat))
			if not is_land(planet, p, 0.5):
				continue
			if avoid != Vector3.ZERO and dist(planet, p, avoid) < avoid_m:
				continue
			var s := planet.surface_at(p)
			var score: float = s.b + 0.5 * planet.surface2_at(p).g + 0.3 * planet.cover_at(p).a - 0.02 * absf(lat) - 0.01 * absf(r - 34)
			if score > best_score:
				best_score = score
				best = p
	if best == Vector3.ZERO:
		best = move(planet, c, upwind, 34.0)
	var t := turn(best, toward(best, c), 90.0)
	var points: Array[Vector3] = []
	for k in [-14.0, -7.0, 0.0, 7.0, 14.0]:
		var q := move(planet, best, t, k)
		if planet.height_at(q) > 0.3:
			points.append(q)
	if points.is_empty():
		points.append(best)
	return {centre = best, across = t, points = points}


# --- Across the water --------------------------------------------------------------------------------

## A tangent-plane grid around a direction (gnomonic, `cell` m per cell, `n` cells a side).
class Grid:
	var planet: PlanetData
	var c: Vector3
	var e1: Vector3
	var e2: Vector3
	var cell: float
	var n: int

	func _init(p: PlanetData, centre: Vector3, half_m: float, cell_m: float) -> void:
		planet = p
		c = centre.normalized()
		e1 = c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
		e2 = c.cross(e1)
		cell = cell_m
		n = int(ceil(half_m * 2.0 / cell_m))

	func dir_of(i: int) -> Vector3:
		var x := (i % n - n * 0.5 + 0.5) * cell
		var y := (i / n - n * 0.5 + 0.5) * cell
		return (c + (e1 * x + e2 * y) / planet.radius).normalized()

	func xy_of(i: int) -> Vector2:
		return Vector2((i % n - n * 0.5 + 0.5) * cell, (i / n - n * 0.5 + 0.5) * cell)

	func index_of(d: Vector3) -> int:
		var dd := d.normalized()
		var k := dd.dot(c)
		if k < 0.2:
			return -1
		var q := (dd / k - c) * planet.radius
		var ix := int(floor(q.dot(e1) / cell + n * 0.5))
		var iy := int(floor(q.dot(e2) / cell + n * 0.5))
		if ix < 0 or iy < 0 or ix >= n or iy >= n:
			return -1
		return iy * n + ix

	func neighbours(i: int) -> PackedInt32Array:
		var out := PackedInt32Array()
		var x := i % n
		var y := i / n
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				if dx == 0 and dy == 0:
					continue
				var nx: int = x + dx
				var ny: int = y + dy
				if nx >= 0 and ny >= 0 and nx < n and ny < n:
					out.append(ny * n + nx)
		return out


## Land cells (1) and water (0) of a grid: land is above sea level and not under a river or lake.
static func _land_mask(g: Grid, above := 0.0) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(g.n * g.n)
	for i in g.n * g.n:
		m[i] = 1 if is_land(g.planet, g.dir_of(i), above) else 0
	return m


## Labels connected land (8-neighbours): 0 water, 1.. components. Returns [labels, sizes (cells per label)].
static func _components(g: Grid, land: PackedByteArray) -> Array:
	var lab := PackedInt32Array()
	lab.resize(g.n * g.n)
	var sizes := PackedInt32Array([0])
	var next := 1
	for i in g.n * g.n:
		if land[i] == 0 or lab[i] != 0:
			continue
		var q := PackedInt32Array([i])
		lab[i] = next
		var count := 0
		var h := 0
		while h < q.size():
			var u := q[h]
			h += 1
			count += 1
			for v in g.neighbours(u):
				if land[v] == 1 and lab[v] == 0:
					lab[v] = next
					q.append(v)
		sizes.append(count)
		next += 1
	return [lab, sizes]


## Where to cross the water from the land the village stands on (`home`) to other land: an island if one lies
## within one Rootbind bridge of a reachable shore, else the nearest far shore across a strait (or, with nothing
## narrower, water two bridges wide). {} when there is no other land within `search_m`.
## Returns {kind (&"island" | &"far_shore"), near (dir: the home shore), far (dir: the other shore), gap_m, area_m2,
## wait (dir: where people on the other side wait, a few metres inland), far_pts (dirs: the other land's cells near
## the crossing, for linked()), casts (1 or 2)}.
static func crossing(planet: PlanetData, home: Vector3, search_m := 170.0, cell_m := 2.0) -> Dictionary:
	var g := Grid.new(planet, home, search_m, cell_m)
	var land := _land_mask(g)
	var hi := g.index_of(home)
	if hi < 0:
		return {}
	if land[hi] == 0:
		# The village heart on a wet spot: the nearest land cell.
		var bd := INF
		for i in g.n * g.n:
			if land[i] == 1 and g.xy_of(i).length() < bd:
				bd = g.xy_of(i).length()
				hi = i
		if bd == INF:
			return {}
	var comp := _components(g, land)
	var lab: PackedInt32Array = comp[0]
	var sizes: PackedInt32Array = comp[1]
	var home_l := lab[hi]
	# Coast cells: land next to water. Bucket the home coast for the nearest-shore search.
	var bucket := {}
	var bsize := MAX_GAP_TWO
	var others := {}  # label -> coast cells
	var border := {}  # labels that touch the grid's edge (land running on beyond the search)
	for i in g.n * g.n:
		if lab[i] == 0:
			continue
		var x := i % g.n
		var y := i / g.n
		if x == 0 or y == 0 or x == g.n - 1 or y == g.n - 1:
			border[lab[i]] = true
		var coast := false
		for v in g.neighbours(i):
			if lab[v] == 0:
				coast = true
				break
		if not coast:
			continue
		if lab[i] == home_l:
			var p := g.xy_of(i)
			var key := Vector2i(floori(p.x / bsize), floori(p.y / bsize))
			if not bucket.has(key):
				bucket[key] = PackedInt32Array()
			bucket[key].append(i)
		else:
			if not others.has(lab[i]):
				others[lab[i]] = PackedInt32Array()
			others[lab[i]].append(i)
	var best := {}
	var best_score := INF
	for limit: float in [MAX_GAP, MAX_GAP_TWO]:
		for l: int in others:
			var area := sizes[l] * cell_m * cell_m
			if area < MIN_ISLAND:
				continue
			var island: bool = not border.has(l) and area <= MAX_ISLAND
			var pair := _narrowest(g, lab, others[l], bucket, bsize, limit)
			if pair.is_empty():
				continue
			var walk := g.xy_of(pair.near).length()
			var score: float = pair.gap + 0.25 * walk - (25.0 if island else 0.0)
			if score < best_score:
				best_score = score
				best = {kind = &"island" if island else &"far_shore", near = g.dir_of(pair.near), far = g.dir_of(pair.far),
					gap_m = pair.gap, area_m2 = area, label = l, far_cell = pair.far, casts = 1 if limit <= MAX_GAP else 2}
		if not best.is_empty():
			break
	if best.is_empty():
		return {}
	best.wait = _wait_spot(g, lab, best.label, best.far_cell)
	var pts: Array[Vector3] = []
	var far_xy := g.xy_of(best.far_cell)
	for i in g.n * g.n:
		if lab[i] == best.label and g.xy_of(i).distance_to(far_xy) < 30.0 and (i % 3 == 0):
			pts.append(g.dir_of(i))
	best.far_pts = pts
	best.erase("label")
	best.erase("far_cell")
	return best


## The narrowest stretch of open water between one land's coast and the home coast: {near, far, gap} or {}.
static func _narrowest(g: Grid, lab: PackedInt32Array, coast: PackedInt32Array, bucket: Dictionary, bsize: float, limit: float) -> Dictionary:
	var best := {}
	var best_gap := limit
	for c in coast:
		var p := g.xy_of(c)
		var key := Vector2i(floori(p.x / bsize), floori(p.y / bsize))
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var cells: Variant = bucket.get(key + Vector2i(dx, dy))
				if cells == null:
					continue
				for h: int in cells:
					var gap := g.xy_of(h).distance_to(p)
					if gap >= best_gap or gap < MIN_GAP:
						continue
					if _open_water(g, lab, h, c):
						best_gap = gap
						best = {near = h, far = c, gap = gap}
	return best


## True when the straight line between two coast cells crosses only water.
static func _open_water(g: Grid, lab: PackedInt32Array, a: int, b: int) -> bool:
	var pa := g.xy_of(a)
	var pb := g.xy_of(b)
	var steps := int(pa.distance_to(pb) / (g.cell * 0.5))
	for k in range(2, steps - 1):
		var p := pa.lerp(pb, float(k) / steps)
		var ix := int(floor(p.x / g.cell + g.n * 0.5))
		var iy := int(floor(p.y / g.cell + g.n * 0.5))
		if ix < 0 or iy < 0 or ix >= g.n or iy >= g.n:
			return false
		if lab[iy * g.n + ix] != 0:
			return false
	return true


## Where people wait on the other land: a cell at least two cells from the water, near the far shore (or the
## land's middle when it is too small for that).
static func _wait_spot(g: Grid, lab: PackedInt32Array, l: int, far_cell: int) -> Vector3:
	var far_xy := g.xy_of(far_cell)
	var best := -1
	var best_d := INF
	var acc := Vector2.ZERO
	var count := 0
	for i in g.n * g.n:
		if lab[i] != l:
			continue
		acc += g.xy_of(i)
		count += 1
		var d := g.xy_of(i).distance_to(far_xy)
		if d < 5.0 or d > 24.0 or d > best_d:
			continue
		var inland := true
		var x := i % g.n
		var y := i / g.n
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var nx := x + dx
				var ny := y + dy
				if nx < 0 or ny < 0 or nx >= g.n or ny >= g.n or lab[ny * g.n + nx] != l:
					inland = false
		if inland:
			best_d = d
			best = i
	if best >= 0:
		return g.dir_of(best)
	var m := acc / maxf(count, 1)
	return (g.c + (g.e1 * m.x + g.e2 * m.y) / g.planet.radius).normalized()


## Whether land now links the home shore (`near`) with the other land (any of `far_pts`): a flood fill over the
## current heights in a box around the crossing (a root bridge rises to half a metre above the water; anything above
## the sea counts, beaches too).
## Returns the path of directions from `from` (on the other land) to `near` when linked, else [].
static func linked(planet: PlanetData, near: Vector3, far: Vector3, far_pts: Array, from := Vector3.ZERO) -> Array[Vector3]:
	var span := dist(planet, near, far)
	var mid := near.normalized().slerp(far.normalized(), 0.5)
	var g := Grid.new(planet, mid, span * 0.5 + 34.0, 1.5)
	var land := PackedByteArray()
	land.resize(g.n * g.n)
	for i in g.n * g.n:
		land[i] = 1 if planet.height_at(g.dir_of(i)) > 0.05 else 0  # (beaches count: a bridge lands on them)
	# From where they wait (when given), else from the far land's cells near the crossing, to the home shore.
	var goal_xy := g.xy_of(maxi(g.index_of(near), 0))
	var sets: Array[PackedInt32Array] = []
	var origin := g.index_of(from) if from != Vector3.ZERO else -1
	if origin >= 0 and land[origin] == 1:
		sets.append(PackedInt32Array([origin]))
	var others := PackedInt32Array()
	for p: Vector3 in far_pts:
		var i := g.index_of(p)
		if i >= 0 and land[i] == 1:
			others.append(i)
	sets.append(others)
	var prev := PackedInt32Array()
	var hit := -1
	for start in sets:
		prev.resize(g.n * g.n)
		prev.fill(-2)
		var q := PackedInt32Array()
		for st in start:
			if prev[st] == -2:
				prev[st] = -1
				q.append(st)
		var h := 0
		while h < q.size():
			var u := q[h]
			h += 1
			if g.xy_of(u).distance_to(goal_xy) < 3.0:
				hit = u
				break
			for v in g.neighbours(u):
				if land[v] == 1 and prev[v] == -2:
					prev[v] = u
					q.append(v)
		if hit >= 0:
			break
	var out: Array[Vector3] = []
	if hit < 0:
		return out
	var cells: Array[int] = []
	var c := hit
	while c >= 0:
		cells.push_front(c)
		c = prev[c]
	for k in cells.size():
		if k % 3 == 0 or k == cells.size() - 1:
			out.append(g.dir_of(cells[k]))
	return out
