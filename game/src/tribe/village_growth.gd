class_name VillageGrowth
extends RefCounted
## Milestone 6: the village grows where the land is healed (the plan of milestone 6, "The village grows").
##
## The tribe asks for a home or a field with begin_site(); the plot is chosen here (healed, flat enough for
## a terrace, near water, near the village, a hamlet or a "build here" totem; fields on healed, moist
## ground near homes) and laid out at once: a levelled platform of bare earth, a lane to it, worn ground
## round it and SITE POIs for the builders. work_site() advances it through visible stages (Blender models
## from art/blender/village/: huts.py `<home>_s0..s3`, growth.py's pole stack, thatch pile, scaffold, site
## fire, stakes, tools and seedlings), and when it is done the finished home joins the village like the
## starting ones (its platform turns to turf, its yard, props, lights, chimney and HUT POIs; Village's
## _place, _hut_pois, _compound, _clutter_home) without rebuilding anything else: grown ground is meshed per
## cell (Village._rebuild_cell), props join the shared MultiMeshes, the halos are one MultiMesh.
## Past MAIN_MAX_HOMES, or with a build totem far from every hearth, a hamlet forms: its own small hearth
## (a FIRE POI ring and benches), a lane to the village, its own lawn and batches.
## As the village grows it raises its work buildings itself (CIVIC: the long hall, drying racks, the
## weaver, the potter, the lookout; a granary for every second new field) as &"craft" sites.
##
## Saving: every decision that shapes the village (a site's plot, a finished site, a totem, a hamlet) is a
## plain-data op in `_log`, applied with its own random seed. load_state() replays the log on the starting
## village (the build makes it the same from the same world), so the village comes back the same.

const HOME_STAGES: Array[StringName] = [&"staked", &"frame", &"walls", &"roof"]
const FIELD_STAGES: Array[StringName] = [&"staked", &"tilled", &"sown"]
const CRAFT_STAGES: Array[StringName] = [&"staked", &"frame"]
## Where each stage begins, as a fraction of the site's work.
const HOME_AT := [0.0, 0.14, 0.42, 0.72]
const FIELD_AT := [0.0, 0.3, 0.7]
const CRAFT_AT := [0.0, 0.35]
## Builder-seconds a site needs (one builder working one game second at speed 1): three builders working
## the daylight hours (about 60 % of a game day of 8 minutes) finish a home in about a game day.
const WORK := {"hut_small": 820.0, "hut_medium": 1000.0, "hut_porch": 1060.0, "hut_large": 1200.0,
	"hut_double": 1400.0, "hut_annex": 1300.0, "hall": 1900.0, "field": 380.0}
const CRAFT_WORK := 600.0
## Craft sites also advance by themselves at this rate (builder-seconds per second): the village's
## communal work, so a work building never stalls when nobody is told to build it.
const CRAFT_SELF := 1.2
## The homes a grown village builds, and how often.
const HOME_KINDS := ["hut_small", "hut_medium", "hut_porch", "hut_large", "hut_double", "hut_annex"]
const HOME_WEIGHTS := [0.24, 0.22, 0.2, 0.1, 0.13, 0.11]
## Life (PlanetData surface .g) a home plot needs, and a field.
const HEAL_MIN := 0.3
const FIELD_LIFE_MIN := 0.25
## About 200 people at about four a home.
const MAX_HOMES := 52
## Homes in the village before new ones go to hamlets, and the most a hamlet takes.
const MAIN_MAX_HOMES := 18
const HAMLET_MAX_HOMES := 9
## A build totem this far from every hearth founds a hamlet; a hamlet's homes stay within HAMLET_RADIUS.
const HAMLET_DIST := 46.0
const HAMLET_RADIUS := 24.0
## Rings the village's homes keep to (metres from the fire), loosely.
const RINGS := [17.5, 27.0, 36.0, 44.0, 51.0]
## Food a field gives per square metre of bed per game day at its best (one person eats 1 a day): the
## starting two fields feed about 25 people on healed, watered ground, far fewer on dry ash.
const YIELD_PER_M2 := 0.5
## Work buildings the village raises as it grows: [homes, asset].
const CIVIC := [[8, "drying_rack"], [11, "weaver_shed"], [14, "drying_shelter"], [17, "potter_yard"],
	[21, "lookout_tower"]]
## The long hall (a big household) comes as a home once the village has this many.
const HALL_AT := 12
const VERSION := 1
## Wetness (surface2 .g) that counts as water for growth: running water and soaked ground, not the damp
## soil a shower leaves (the village's lawn draws the same line).
const WET_MAX := 0.8

var v: Village
var _sites := {}  # id -> site (see _site_begin)
var _order: Array[int] = []  # site ids in the order they began
var _homes: Array[Dictionary] = []  # grown homes: {id, asset, building, cluster, poi}
var _totems: Array[Dictionary] = []  # {id, kind, at, dir, poi, building}
var _hamlets: Array[Dictionary] = []  # {id, at, building, cluster}
var _log: Array = []
var _next_id := 1
var _grown_fields := 0
var _civic := {}  # asset -> true once begun
var _rng := RandomNumberGenerator.new()
var _lights_dirty := false
var _ops_open := 0
var _loading := false  # replaying a save's log
var _wells: Array[Vector2] = []  # WATER POIs (local), refreshed when the POIs change
var _wells_at := -1


func _init(village: Village) -> void:
	v = village
	_rng.seed = hash(v.center) & 0x7fffffff ^ 0x5eed


# --- The public side (Village delegates here) --------------------------------------------------

func begin_site(kind: StringName, near := Vector3.ZERO) -> int:
	var plan := {}
	match kind:
		&"home":
			plan = _plan_home(near)
		&"field":
			plan = _plan_field(near)
		_:
			push_warning("village: begin_site: unknown kind %s" % kind)
	if plan.is_empty():
		return -1
	if plan.has("hamlet"):
		var h: Dictionary = plan.hamlet
		plan.erase("hamlet")
		h.id = _next_id
		_next_id += 1
		_apply(h)
		plan.cluster = _hamlets.size()
	plan.op = "site"
	plan.id = _next_id
	_next_id += 1
	_apply(plan)
	return int(plan.id)


func sites() -> Array:
	var out := []
	for id in _order:
		if _sites.has(id):
			out.append(_public(_sites[id]))
	return out


func work_site(id: int, amount: float) -> void:
	var site: Dictionary = _sites.get(id, {})
	if site.is_empty() or amount <= 0.0:
		return
	site.work = minf(float(site.work) + amount, float(site.need))
	_update_site(site)


func add_totem(kind: StringName, dir: Vector3) -> int:
	if kind != &"prayer" and kind != &"build":
		push_warning("village: add_totem: unknown kind %s" % kind)
		return -1
	var at := _totem_spot(v.local_of(dir))
	if at == Vector2.INF:
		return -1
	var hub := _hub(_nearest_cluster(at)[0])
	var face := (hub - at).normalized() if hub.distance_to(at) > 0.5 else Vector2(0, 1)
	face = _face_to_camera(at, face)  # premium props
	var op := {op = "totem", id = _next_id, kind = String(kind), at = _a2(at), face = _a2(face), seed = _rng.randi()}
	_next_id += 1
	_apply(op)
	return int(_totems[_totems.size() - 1].poi)


## premium props: a totem's face is the point of it, and a totem standing between the usual camera (PlanetCamera's default heading, 25 degrees,
## as Main uses) and the hub had its back to the player. It looks toward that camera, turned up to 40 degrees toward the hub so it still belongs to the village.
func _face_to_camera(at: Vector2, to_hub: Vector2) -> Vector2:
	var d := v.dir_at(at)
	var ahead := PlanetCamera._geo_north(d).rotated(d, -deg_to_rad(25.0))
	var to_cam := -Vector2(ahead.dot(v._t), ahead.dot(v._b)).normalized()
	var turn := to_cam.angle_to(to_hub)
	return to_cam.rotated(clampf(turn, -deg_to_rad(40.0), deg_to_rad(40.0)))


func field_yield() -> float:
	var total := 0.0
	for f in v._fields:
		total += _field_area(f) * YIELD_PER_M2 * field_quality(f)
	return total


## How well a field grows right now (0..1): the life in its ground, and water (moisture, or wet from rain
## and running water). Dead ash gives little; a healed, watered field its full yield.
func field_quality(f: Dictionary) -> float:
	var life := 0.0
	var water := 0.0
	var n := 0
	for bed: Dictionary in f.beds:
		var d := v.dir_at(bed.c)
		var s := v.data.surface_at(d)
		life += s.g
		water += maxf(s.b, v.data.surface2_at(d).g * 0.8)
		n += 1
	if n == 0:
		return 0.0
	life /= n
	water /= n
	return (0.2 + 0.8 * smoothstep(0.05, 0.6, life)) * (0.25 + 0.75 * smoothstep(0.08, 0.45, water))


## Every field (the start's, kitchen gardens and grown ones) with its yield: [{pos, area, quality, yield,
## kitchen}] (for the HUD and the people's food economy).
func fields() -> Array:
	var out := []
	for f in v._fields:
		var q := field_quality(f)
		out.append({"pos": v.ground_point(f.center), "area": _field_area(f), "quality": q,
			"yield": _field_area(f) * YIELD_PER_M2 * q, "kitchen": f.get("kitchen", false)})
	return out


## The totems placed: [{id, kind, pos, poi}].
func totems() -> Array:
	return _totems.map(func(t: Dictionary) -> Dictionary: return {id = t.id, kind = StringName(t.kind),
		pos = v.ground_point(_v2(t.at)), poi = t.poi})


## Hamlets: [{id, pos (the hearth)}].
func hamlets() -> Array:
	return _hamlets.map(func(h: Dictionary) -> Dictionary: return {id = h.id, pos = v.ground_point(_v2(h.at))})


## Homes finished (the start's and the grown ones).
func home_count() -> int:
	var n := 0
	for b in v.buildings:
		if b.id in Village.KIT_HUTS or b.id == "hall":
			n += 1
	return n


## Called every frame by the village: craft sites advance on their own.
func tick(delta: float) -> void:
	for id in _order.duplicate():
		var site: Dictionary = _sites.get(id, {})
		if not site.is_empty() and site.kind == &"craft":
			site.work = minf(float(site.work) + CRAFT_SELF * delta, float(site.need))
			_update_site(site)


# --- Save and load -----------------------------------------------------------------------------

func save_state() -> Dictionary:
	var work := {}
	for id in _sites:
		work[str(id)] = float(_sites[id].work)
	return {version = VERSION, start = _fingerprint(), log = _log.duplicate(true), work = work, next_id = _next_id,
		rng = _rng.state}


func load_state(d: Dictionary) -> void:
	if d.is_empty():
		return
	if int(d.get("version", 0)) != VERSION:
		push_warning("village: save version %s, expected %d: not loaded" % [d.get("version"), VERSION])
		return
	if not _log.is_empty():
		push_warning("village: load_state on a village that has grown already: not loaded")
		return
	if str(_plain(d.get("start", {}))) != str(_plain(_fingerprint())):
		push_warning("village: the starting village differs from the saved one (%s vs %s); replaying anyway" % [
			d.get("start"), _fingerprint()])
	var t0 := Time.get_ticks_msec()
	_loading = true
	for op in d.get("log", []):
		_apply((op as Dictionary).duplicate(true))
		_next_id = maxi(_next_id, int(op.id) + 1)
	var work: Dictionary = d.get("work", {})
	for key in work:
		var site: Dictionary = _sites.get(int(key), {})
		if not site.is_empty():
			site.work = minf(float(work[key]), float(site.need) - 0.001)
			_update_site(site, true)
	_loading = false
	_next_id = maxi(_next_id, int(d.get("next_id", _next_id)))
	if d.has("rng"):
		_rng.state = int(d.rng)
	print("village: loaded %d growth ops in %d ms (%d homes, %d sites, %d totems, %d hamlets)" % [_log.size(),
		Time.get_ticks_msec() - t0, home_count(), _sites.size(), _totems.size(), _hamlets.size()])


## A fingerprint as plain numbers and strings (a save may come back through JSON).
static func _plain(x: Variant) -> Variant:
	if x is Dictionary:
		var out := {}
		var keys: Array = (x as Dictionary).keys().map(func(k: Variant) -> String: return str(k))
		keys.sort()
		for k: String in keys:
			out[k] = _plain(x[k] if (x as Dictionary).has(k) else x[StringName(k)])
		return out
	if x is Array:
		return (x as Array).map(func(e: Variant) -> Variant: return _plain(e))
	if x is int or x is float:
		return snappedf(float(x), 0.0001)
	return str(x)


## What the starting village looks like (load_state checks the save was made on the same one).
func _fingerprint() -> Dictionary:
	var c := v.center
	return {center = [snappedf(c.x, 0.0001), snappedf(c.y, 0.0001), snappedf(c.z, 0.0001)],
		buildings = v._start.get("buildings", 0), terraces = v._start.get("terraces", 0), pois = v._start.get("pois", 0)}


# --- Applying ops ------------------------------------------------------------------------------

## Applies one op and logs it. Each op makes its decisions with its own random seed (Village's helpers use
## `v._rng`, swapped for the op's), in the cluster it belongs to.
func _apply(op: Dictionary) -> void:
	_log.append(op)
	var saved := v._rng
	var rng := RandomNumberGenerator.new()
	rng.seed = int(op.get("seed", 0))
	v._rng = rng
	v._cluster = int(op.get("cluster", 0))
	_ops_open += 1
	match String(op.op):
		"site":
			_site_begin(op)
		"done":
			_site_done(op)
		"totem":
			_totem(op)
		"hamlet":
			_hamlet(op)
	_ops_open -= 1
	v._rng = saved
	v._cluster = 0
	v._flush_batches()
	v._flush_veg()
	v._apply_new_exclusions()
	if _lights_dirty:
		v.life.finish()
		_lights_dirty = false
	v.pois_changed.emit()


# --- Homes and work buildings ------------------------------------------------------------------

## A home plot: the best of a few dozen candidates round every place that may take a home (the village's
## rings, hamlets with room, build totems, `near`), by life, flatness, water and closeness. {} if none.
func _plan_home(near: Vector3) -> Dictionary:
	if home_count() + _count_sites(&"home") >= MAX_HOMES:
		return {}
	var rng := RandomNumberGenerator.new()
	rng.seed = _rng.randi()
	var asset := _pick_kind(rng)
	# [centre, r0, r1, cluster (-1: a new hamlet round the centre), bonus]
	var anchors := []
	if near != Vector3.ZERO:
		var nl := v.local_of(near)
		anchors.append([nl, 2.0, 20.0, _cluster_for(nl), 2.5])
	for t in _totems:
		if t.kind != "build":
			continue
		var at := _v2(t.at)
		var c := _cluster_for(at)
		anchors.append([at, 3.0, 18.0, c, 1.8])
	if _homes_in(0) < MAIN_MAX_HOMES:
		anchors.append([Vector2.ZERO, 13.0, v.radius_m * 1.1, 0, 0.0])
	for i in _hamlets.size():
		if _homes_in(i + 1) < HAMLET_MAX_HOMES:
			anchors.append([_v2(_hamlets[i].at), 7.0, HAMLET_RADIUS, i + 1, 0.4])
	asset = String(Shot.arg("home-kind", asset))  # premium buildings: dev flag, to see one kind's stages on a real site
	var best := _best_home(asset, anchors, rng)
	# Where the chosen kind doesn't fit, a smaller home might (as the starting village's rings fill).
	var alts := ["hut_medium", "hut_porch", "hut_small"]
	if rng.randf() < 0.5:
		alts = ["hut_porch", "hut_small", "hut_medium"] if rng.randf() < 0.5 else ["hut_small", "hut_medium", "hut_porch"]
	for alt: String in alts:
		if not best.is_empty() or alt == asset:
			continue
		asset = alt
		best = _best_home(asset, anchors, rng)
	if best.is_empty() and home_count() >= Village.START_HOMES:
		# No room (or no healed ground) anywhere the village has: a hamlet on good land further out.
		for spot: Vector2 in _hamlet_sites(rng, 3):
			best = _best_home(asset, [[spot, 6.5, 16.0, -1, 0.0]], rng)
			if not best.is_empty():
				break
	if best.is_empty():
		return {}
	best.asset = asset
	best.kind = "home"
	best.seed = rng.randi()
	return best


func _best_home(asset: String, anchors: Array, rng: RandomNumberGenerator) -> Dictionary:
	var best := {}
	var best_score := -INF
	var hearths := {}  # anchor index -> a new hamlet's hearth spot
	for ai in anchors.size():
		var an: Array = anchors[ai]
		var center: Vector2 = an[0]
		var cluster: int = an[3]
		var hub := _hub(cluster) if cluster >= 0 else Vector2.INF
		if cluster < 0:
			hub = _hearth_spot(center, rng)
			if hub == Vector2.INF:
				continue
			hearths[ai] = hub
		var limit := (v.radius_m * 1.12) if cluster == 0 else HAMLET_RADIUS
		for k in (110 if cluster == 0 else 60):
			var a := rng.randf() * TAU
			var p := center + Vector2(cos(a), sin(a)) * rng.randf_range(an[1], an[2])
			var d := p.distance_to(hub)
			if d > limit or d < 6.0:
				continue
			var face := (hub - p).normalized()
			var e := _eval_home(asset, p, face, hub, cluster)
			if e == -INF:
				continue
			var score := e + float(an[4]) - p.distance_to(center) * 0.012
			if cluster == 0:
				# loose rings round the fire, filled from the inside out
				var ring := INF
				for rr: float in RINGS:
					ring = minf(ring, absf(d - rr))
				score -= ring * 0.05 + d * 0.012
			if score > best_score:
				best_score = score
				var outline := _outline_with(asset, p, face, rng.randi())
				best = {at = _a2(p), face = _a2(face), cluster = cluster, top = _top_of(outline[0], p),
					outline_seed = outline[1]}
				if cluster < 0:
					best.hamlet = {op = "hamlet", at = _a2(hub), face = _a2((-hub).normalized()), seed = rng.randi()}
	return best


## How good a home plot is (-INF: not at all). `hub` is its hearth (its door faces it).
func _eval_home(asset: String, p: Vector2, face: Vector2, hub: Vector2, cluster: int) -> float:
	var pc := v._plat_center(asset, p, face)
	var pr := v._plat_radius(asset)
	if pc.distance_to(hub) < pr + (8.0 if cluster == 0 else 4.6):
		return -INF  # not on the plaza or the hearth's ground
	# (cheapest checks first: this runs for a hundred candidates per new site)
	if not v._free(pc, pr, 0.6) or not v._dry(pc, pr, WET_MAX):
		return -INF
	var life := _life(pc, pr)
	if life < HEAL_MIN:
		return -INF
	var span := v._ground_span(pc, pr)
	if span.y <= 0.7 or span.x > Village._max_span(pr) + 1.0:
		return -INF
	# Lanes may cross the platform's rim (they get steps up onto it) but not the house.
	var foot := float(v.kit.info(asset).get("footprint", pr - 0.8))
	if v._near_lane(p, foot + 0.5):
		return -INF
	var water := _water_dist(pc)
	return life * 2.0 - span.x * 0.6 + (1.0 - clampf(water / 45.0, 0.0, 1.0)) * 1.2


## Village._site_ok with growth's notion of dry ground.
func _site_ok(p: Vector2, r: float, gap := 1.2) -> bool:
	if not v._free(p, r, gap) or not v._dry(p, r, WET_MAX):
		return false
	var span := v._ground_span(p, r)
	return span.y > 0.7 and span.x <= Village._max_span(r)


## Village._site_ok for grown plots: free, dry, and no steeper than a retaining wall a metre taller than
## the starting village's allows (the gentle ground near the plaza is taken by then).
func _plot_ok(p: Vector2, r: float, gap: float) -> bool:
	if not v._free(p, r, gap) or not v._dry(p, r, WET_MAX):
		return false
	var span := v._ground_span(p, r)
	return span.y > 0.7 and span.x <= Village._max_span(r) + 1.0


## The outline a site will get (with its own seed for the wobble): [outline, seed].
func _outline_with(asset: String, p: Vector2, face: Vector2, seed: int) -> Array:
	var saved := v._rng
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	v._rng = rng
	var outline := v._outline(asset, p, face)
	v._rng = saved
	return [outline, seed]


## A platform's level: the highest ground under its outline (as Village._place levels them).
func _top_of(outline: Array, p: Vector2) -> float:
	var top := v.height(p)
	for q in outline:
		top = maxf(top, v.height(q))
	for q in outline:
		top = maxf(top, v.height(p.lerp(q, 0.5)))
	return top


func _pick_kind(rng: RandomNumberGenerator) -> String:
	if home_count() >= HALL_AT and not _has_home("hall"):
		return "hall"
	var x := rng.randf() * (HOME_WEIGHTS.reduce(func(a: float, b: float) -> float: return a + b, 0.0) as float)
	for i in HOME_KINDS.size():
		x -= HOME_WEIGHTS[i]
		if x <= 0.0:
			return HOME_KINDS[i]
	return HOME_KINDS[0]


func _has_home(asset: String) -> bool:
	for b in v.buildings:
		if b.id == asset:
			return true
	for id in _sites:
		if _sites[id].asset == asset:
			return true
	return false


## A work building's plot (the village picks it itself): near the plaza on dry, gentle ground; the
## lookout on the highest ground near the edge; a granary beside the newest field.
func _plan_craft(asset: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = _rng.randi()
	var r := v._reach(asset)
	var best := Vector2.INF
	var best_score := -INF
	var newest: Vector2 = v._fields[v._fields.size() - 1].center if not v._fields.is_empty() else Vector2.ZERO
	for k in 90:
		var p: Vector2
		if asset == "granary":
			var a := rng.randf() * TAU
			p = newest + Vector2(cos(a), sin(a)) * rng.randf_range(6.5, 11.0)
		else:
			var a := rng.randf() * TAU
			p = Vector2(cos(a), sin(a)) * rng.randf_range(10.0, v.radius_m * 0.88)
		if p.length() + r > v.radius_m * 0.95 or p.length() < 9.0:
			continue
		if not _plot_ok(p, r, 0.8) or v._near_lane(p, r * 0.7):
			continue
		var score := -v._ground_span(p, r).x - p.length() * 0.02
		if asset == "lookout_tower":
			score = v.height(p) - v._ground_span(p, 2.0).x * 0.5
		elif asset == "granary":
			score = -v._ground_span(p, r).x - p.distance_to(newest) * 0.1
		if score > best_score:
			best_score = score
			best = p
	if best == Vector2.INF:
		return {}
	var face := (-best).normalized()
	if asset == "drying_rack":
		face = best.orthogonal().normalized()
	elif asset == "granary":
		face = (newest - best).normalized()
	var outline := _outline_with(asset, best, face, rng.randi())
	return {op = "site", kind = "craft", asset = asset, at = _a2(best), face = _a2(face), cluster = 0,
		top = _top_of(outline[0], best), outline_seed = outline[1], seed = rng.randi()}


## Starts the village's next work building when it has grown enough (and a granary per two new fields).
func _civic_check() -> void:
	var homes := home_count()
	for c: Array in CIVIC:
		if homes >= int(c[0]) and not _civic.has(c[1]):
			_civic[c[1]] = true
			_begin_craft(c[1])
			return


func _begin_craft(asset: String) -> void:
	var plan := _plan_craft(asset)
	if plan.is_empty():
		return
	plan.id = _next_id
	_next_id += 1
	_apply(plan)


# --- Fields ------------------------------------------------------------------------------------

## A field plot: healed, moist ground near homes (or `near`), its rows along the village's rings. {} if none.
func _plan_field(near: Vector3) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = _rng.randi()
	var centres := []
	if near != Vector3.ZERO:
		centres.append([v.local_of(near), 0.0, 14.0])
	for b in v.buildings:
		if b.id in Village.KIT_HUTS or b.id == "hall":
			centres.append([b.local, 7.0, 19.0])
	for t in _totems:
		if t.kind == "build":
			# ("build here" steers the fields too)
			for k in 4:
				centres.append([_v2(t.at), 5.0, 18.0])
	# ...and the open ground round the village's edge, and round each hamlet
	for k in maxi(2, centres.size() / 3):
		centres.append([Vector2.ZERO, 26.0, v.radius_m * 1.15])
	for h in _hamlets:
		centres.append([_v2(h.at), 8.0, HAMLET_RADIUS + 6.0])
	var best := {}
	var best_score := -INF
	for k in 260:
		var c: Array = centres[rng.randi() % centres.size()] if not centres.is_empty() else [Vector2.ZERO, 30.0, 55.0]
		var a := rng.randf() * TAU
		var p: Vector2 = c[0] + Vector2(cos(a), sin(a)) * rng.randf_range(c[1], c[2])
		var cluster := _cluster_for(p)
		if cluster < 0:
			continue
		var hub := _hub(cluster)
		var limit := v.radius_m * 1.2 if cluster == 0 else HAMLET_RADIUS + 8.0
		if p.distance_to(hub) > limit or p.distance_to(hub) < 12.0:
			continue
		var size := Vector2(rng.randf_range(5.6, 7.6), rng.randf_range(3.6, 4.8))
		var rad := size.length() * 0.5 + 0.7
		if not v._free(p, rad, 1.0) or not v._dry(p, rad, WET_MAX) or v._near_lane(p, rad - 0.6):
			continue
		var span := v._ground_span(p, rad)
		if span.x > 3.0 or span.y < 0.9:
			continue
		var life := _life(p, rad * 0.7)
		if life < FIELD_LIFE_MIN:
			continue
		var s := v.data.surface_at(v.dir_at(p))
		var wet := v.data.surface2_at(v.dir_at(p)).g
		var score := life * 1.2 + s.b * 2.0 + wet * 0.8 - span.x * 0.3 - p.distance_to(c[0]) * 0.03
		if score > best_score:
			best_score = score
			var along := (p - hub).orthogonal().normalized()
			best = {at = _a2(p), size = _a2(size), along = _a2(along), cluster = cluster}
	if best.is_empty():
		return {}
	# The beds (and their levels) are decided now: they depend on the ground.
	var saved := v._rng
	var brng := RandomNumberGenerator.new()
	brng.seed = rng.randi()
	v._rng = brng
	var p := _v2(best.at)
	var along := _v2(best.along)
	var beds := v._field_beds(p, _v2(best.size), along)
	v._rng = saved
	var plain := []
	for bed: Dictionary in beds:
		var outline := v._bed_outline(bed.c, bed.size, along, along.orthogonal())
		plain.append({c = _a2(bed.c), size = _a2(bed.size), a = bed.a, b = bed.b, top = v._bed_top(bed.c, outline)})
	best.beds = plain
	best.kind = "field"
	best.asset = "field"
	best.seed = rng.randi()
	return best


# --- Sites -------------------------------------------------------------------------------------

func _site_begin(op: Dictionary) -> void:
	var kind := StringName(op.kind)
	var cluster := int(op.get("cluster", 0))
	var hub := _hub(cluster)
	var site := {id = int(op.id), kind = kind, asset = String(op.asset), cluster = cluster, seed = int(op.seed),
		work = 0.0, stage = -1, nodes = [], life_nodes = [], pois = []}
	if kind == &"craft":
		_civic[String(op.asset)] = true
	var p := _v2(op.at)
	site.local = p
	if kind == &"field":
		_field_begin(site, op, hub)
	else:
		var asset: String = op.asset
		var face := _v2(op.face)
		site.face = face
		site.need = float(WORK.get(asset, CRAFT_WORK)) if kind == &"home" else CRAFT_WORK
		var outline := _outline_with(asset, p, face, int(op.outline_seed))[0] as Array
		site.terrace = v._add_terrace(p, outline, float(op.top), "earth")
		v._grow_terrace(site.terrace)
		var pc := v._plat_center(asset, p, face)
		var pr := v._plat_radius(asset) if kind == &"home" else v._reach(asset)
		site.plat_c = pc
		site.plat_r = pr
		# Room for the builders' piles round it (given back when it is done).
		site.occ = v._occupied.size()
		v._occupied.append(Vector3(pc.x, pc.y, pr + 2.0))
		v._excl.append([v.dir_at(pc), pr + 4.0])
		v._clear_garden(pc, pr + 1.2)
		v._grow_disc(pc, pr + 1.8, INF, 0.45)
		site.ring = v._grow_cell(pc).discs.back()
		site.ring_at = pc
		# Its lane: from the door to the plaza or the hearth (or onto a lane on the way).
		var dir := v.dir_at(p)
		var basis := v._basis_at(dir, face)
		var doors: Array = v.kit.info(asset).get("doors", [])
		var door := p + face * (pr + 0.2)
		var out := face
		if not doors.is_empty():
			var wp: Vector3 = dir * (v.data.radius + float(op.top)) + basis * Village._v3(doors[0].pos)
			door = v.local_of(wp)
			out = v._flat(basis * Village._v3(doors[0].out))
		v._path_job(door + out * 0.3, hub, 1.3, hub)
		for pi in v._route_jobs(v._path_jobs):
			v._grow_lane(pi)
		v._path_jobs.clear()
		site.pos = dir * (v.data.radius + float(op.top))
		site.basis = basis
		# Where builders work: round the wall (facing it) and by the pole stack.
		var info := v.kit.info(asset)
		var wall := float(info.get("wall", [pr - 1.0])[0]) if info.has("wall") else maxf(pr - 1.0, 1.0)
		for k in 4:
			var a := face.angle() + PI * 0.25 + k * PI * 0.5
			var q := p + Vector2(cos(a), sin(a)) * (wall + 0.65)
			site.pois.append(_site_poi(q, p - q, 1, site.id, &"build"))
		var stack := _prop_spot(site, face.angle() + 1.9, pr + 1.4, 0.8)
		if stack != Vector2.INF:
			site.pois.append(_site_poi(stack + (p - stack).normalized() * 1.1, stack - p, 2, site.id, &"carry"))
	_sites[site.id] = site
	_order.append(site.id)
	_update_site(site, true)


func _field_begin(site: Dictionary, op: Dictionary, hub: Vector2) -> void:
	var p := _v2(op.at)
	var size := _v2(op.size)
	var along := _v2(op.along)
	var across := along.orthogonal()
	site.size = size
	site.along = along
	site.need = float(WORK.field)
	site.beds = []
	site.terraces = []
	for bed: Dictionary in op.beds:
		var bc := _v2(bed.c)
		var bs := _v2(bed.size)
		var ti := v._add_terrace(bc, v._bed_outline(bc, bs, along, across), float(bed.top), "earth", [across, along])
		v._grow_terrace(ti)
		site.terraces.append(ti)
		site.beds.append({c = bc, size = bs, a = bed.a, b = bed.b, top = float(bed.top)})
	var rad := size.length() * 0.5 + 0.7
	site.occ = v._occupied.size()
	v._occupied.append(Vector3(p.x, p.y, rad + 1.2))
	v._excl.append([v.dir_at(p), rad + 0.8])
	v._clear_garden(p, rad + 0.6)
	v._grow_disc(p, rad + 0.6, INF, 0.35)
	site.ring = v._grow_cell(p).discs.back()
	site.ring_at = p
	var d := v.dir_at(p)
	site.pos = d * (v.data.radius + v.ground_h(p))
	site.basis = v._basis_at(d, along)
	for k in 4:
		var bed: Dictionary = site.beds[k % site.beds.size()]
		var q: Vector2 = bed.c + along * (bed.size.x * (0.3 if k < 2 else -0.3))
		site.pois.append(_site_poi(q, along if k % 2 else -along, 1, site.id, &"till"))


## The world clock new plants grow from (Scatter's `world_time`); 0 (grown at once) when loading a save or
## without Scatter.
func _now() -> float:
	return v.scatter.time if (v.scatter != null and not _loading) else 0.0


## A SITE POI (extra: site id, role &"build" | &"carry" | &"till").
func _site_poi(q: Vector2, facing: Vector2, cap: int, id: int, role: StringName) -> int:
	v._poi(TribeDefs.Poi.SITE, q, facing, cap, {site = id, role = role})
	return v.pois.size() - 1


## Moves a site to the stage its work has reached; finishes it when the work is done.
func _update_site(site: Dictionary, force := false) -> void:
	var f := clampf(float(site.work) / float(site.need), 0.0, 1.0)
	var at: Array = HOME_AT if site.kind == &"home" else (FIELD_AT if site.kind == &"field" else CRAFT_AT)
	var st := 0
	for i in at.size():
		if f >= float(at[i]):
			st = i
	if st != int(site.stage) or force:
		site.stage = st
		_show_stage(site)
		v.site_changed.emit(_public(site))
	if f >= 1.0 and _sites.has(site.id):
		_apply({op = "done", id = site.id, seed = int(site.seed) + 1, cluster = site.cluster})


func _public(site: Dictionary) -> Dictionary:
	var names: Array[StringName] = HOME_STAGES if site.kind == &"home" else (FIELD_STAGES if site.kind == &"field" else CRAFT_STAGES)
	var st := int(site.stage)
	return {id = site.id, kind = site.kind, asset = site.asset, pos = site.pos,
		stage = &"done" if st >= names.size() else names[maxi(st, 0)], stage_index = st,
		progress = clampf(float(site.work) / float(site.need), 0.0, 1.0), work_left = maxf(float(site.need) - float(site.work), 0.0),
		pois = (site.pois as Array).duplicate()}


func _site_done(op: Dictionary) -> void:
	var site: Dictionary = _sites.get(int(op.id), {})
	if site.is_empty():
		return
	_clear_stage(site)
	_sites.erase(site.id)
	for pi: int in site.pois:
		v.pois[pi].capacity = 0
		v.pois[pi].done = true
	site.stage = 99
	site.work = site.need
	# The builders' trodden ground grows back (the meadow under it shows again).
	if site.has("ring"):
		var cell := v._grow_cell(site.ring_at)
		cell.discs.erase(site.ring)
		v._mark_cell(site.ring_at)
	if site.kind == &"field":
		_field_done(site)
		v.site_changed.emit(_public(site))
		return
	var asset: String = site.asset
	var pc: Vector2 = site.plat_c
	var pr: float = site.plat_r
	v._occupied[site.occ] = Vector3(pc.x, pc.y, pr)
	v._terraces[site.terrace].kind = Village.TERRACE_TOP.get(asset, "turf")
	v._mark_cell(v._terraces[site.terrace].center)
	var rec := v._place(asset, site.local, site.face, pr, false, site.terrace)
	var bi := v.buildings.size() - 1
	rec.plat_c = pc
	rec.plat_r = pr
	rec.cluster = site.cluster
	rec.grown = true
	_lights_dirty = true
	if site.kind == &"home":
		var first := v._hut_pois(rec, asset, false)
		v._compound(rec, false)
		v._clutter_home(rec)
		_plant_home(rec)
		_homes.append({id = site.id, asset = asset, building = bi, cluster = site.cluster, poi = first})
		v.site_changed.emit(_public(site))
		v.home_built.emit(first)
		if not _loading:
			_civic_check()  # (a save's log has the work buildings that followed)
	else:
		# a work building: its work spots, a granary's store, the lookout's lane
		if asset == "granary":
			v._granary_poi(rec)
		v._work_pois(rec)
		v.site_changed.emit(_public(site))


func _field_done(site: Dictionary) -> void:
	var along: Vector2 = site.along
	var across := along.orthogonal()
	var p: Vector2 = site.local
	var size: Vector2 = site.size
	v._occupied[site.occ] = Vector3(p.x, p.y, size.length() * 0.5 + 0.7)
	for ti: int in site.terraces:
		v._terraces[ti].kind = "tilled"
		v._mark_cell(v._terraces[ti].center)
	var xforms := {}
	for bed: Dictionary in site.beds:
		v._bed_crops(bed.c, bed.size, along, across, bed.a, bed.b, bed.top, xforms)
	# The crops come up over the next few minutes (the foliage shader grows them from their birth time).
	var birth := _now()
	for k: String in xforms:
		_crops(k, xforms[k], birth, site.seed)
	var first := v.pois.size()
	var hub := _hub(site.cluster)
	v._field_fence(p, size, along, hub)
	for pi in v._route_jobs(v._path_jobs):
		v._grow_lane(pi)
	v._path_jobs.clear()
	var plan := []
	for bed: Dictionary in site.beds:
		plan.append({c = bed.c, size = bed.size, a = bed.a, b = bed.b})
	var field_pois := []
	for i in range(first, v.pois.size()):
		if v.pois[i].type == TribeDefs.Poi.FIELD:
			field_pois.append(i)
	v._fields.append({center = p, size = size, along = along, beds = plan, pois = field_pois, kitchen = false,
		grown = true})
	_grown_fields += 1
	v.field_built.emit(field_pois[0] if not field_pois.is_empty() else first)
	if _grown_fields % 2 == 0 and not _loading:
		_begin_craft("granary")


## One crop kind's MultiMesh for a new field, growing in from `birth` (world_time; 0 = grown).
func _crops(id: String, xforms: Array, birth: float, seed: int) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = v.kit.mesh(id)
	mm.instance_count = xforms.size()
	var origin: Vector3 = (xforms[0] as Transform3D).origin
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		xf.origin -= origin
		mm.set_instance_transform(i, xf)
		var s := fposmod(seed * 0.1234 + i * 0.618034, 1.0) * 0.999
		mm.set_instance_custom_data(i, Color(150.0 + s + float(i % 7) * 9.0 if birth > 0.0 else s, 0.0, birth, 0.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Crops_%s_%d" % [id, seed & 0xffff]
	mmi.multimesh = mm
	mmi.visibility_range_end = 200.0
	mmi.visibility_range_end_margin = 20.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	v.add_child(mmi)
	mmi.global_position = origin


# --- Stage visuals ------------------------------------------------------------------------------

## The site as its stage shows it: the stage model (homes), the builders' piles, a fire, stakes, tools,
## seedlings. Visual only (a function of the site and its stage: a loaded save shows the same).
func _show_stage(site: Dictionary) -> void:
	_clear_stage(site)
	var st := int(site.stage)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(site.seed) + 7
	if site.kind == &"field":
		_show_field(site, st, rng)
		return
	var asset: String = site.asset
	var face: Vector2 = site.face
	var pr: float = site.plat_r
	var fa := face.angle()
	var up: Vector3 = (site.pos as Vector3).normalized()
	if site.kind == &"home":
		_node(site, "%s_s%d" % [asset, st], Transform3D(site.basis, site.pos))
		_prop(site, "site_poles", fa + 1.9, pr + 1.4, 0.8, PI * 0.5)
		if st >= 1:
			_fire(site, fa + 0.75, pr + 1.5)
		if st >= 2:
			_prop(site, "site_thatch", fa - 1.9, pr + 1.2, 0.8, PI * 0.5)
			var back := PI + rng.randf_range(-0.4, 0.4)
			_prop(site, "site_scaffold", fa + back, _wall_r(asset, back) + 0.7, 0.0, PI, true)
			_prop(site, "ladder", fa - 1.1, _wall_r(asset, -1.1) + (0.14 if st == 2 else 0.3), 0.0, 0.0, true)
	else:
		# a work building: staked out, then a pole scaffold over its frame
		var r := maxf(pr - 0.4, 0.8)
		if st == 0:
			for k in 4:
				_prop(site, "site_stake", fa + PI * 0.25 + k * PI * 0.5, r, 0.0, 0.0, true)
		else:
			_prop(site, "site_scaffold", fa + PI, maxf(r - 0.9, 0.3), 0.0, PI, true)
			_fire(site, fa + 0.75, pr + 1.4)
		_prop(site, "site_poles", fa + 1.9, pr + 1.3, 0.8, PI * 0.5)


func _show_field(site: Dictionary, st: int, rng: RandomNumberGenerator) -> void:
	var p: Vector2 = site.local
	var along: Vector2 = site.along
	var across := along.orthogonal()
	var size: Vector2 = site.size
	# Beds: bare earth when staked, then tilled.
	for ti: int in site.terraces:
		var kind := "earth" if st == 0 else "tilled"
		if v._terraces[ti].kind != kind:
			v._terraces[ti].kind = kind
			v._mark_cell(v._terraces[ti].center)
	# Stakes at the corners and halfway along, a cord between them.
	var fx := size.x * 0.5 + 0.5
	var fy := size.y * 0.5 + 0.5
	var ring := [Vector2(-fx, -fy), Vector2(0, -fy), Vector2(fx, -fy), Vector2(fx, 0), Vector2(fx, fy), Vector2(0, fy),
		Vector2(-fx, fy), Vector2(-fx, 0)]
	var tops: Array[Vector3] = []
	for c: Vector2 in ring:
		var q := p + along * c.x + across * c.y
		var d := v.dir_at(q)
		_node(site, "site_stake", Transform3D(v._basis_at(d, (q - p).normalized()), d * (v.data.radius + v.ground_h(q) - 0.03)))
		tops.append(d * (v.data.radius + v.ground_h(q) + 0.42))
	tops.append(tops[0])
	_cord(site, tops)
	# The tools, and seedlings in rows once it is sown.
	_prop(site, "field_tools", (-along).angle(), fx + 1.0, 0.6, 0.4)
	if st >= 2:
		var xforms := {}
		var saved := v._rng
		v._rng = rng
		for bed: Dictionary in site.beds:
			v._bed_crops(bed.c, bed.size, along, across, "crop_sprout", "crop_sprout", bed.top, xforms)
		v._rng = saved
		for k in xforms:
			var arr: Array = xforms[k]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = v.kit.mesh("crop_sprout")
			mm.instance_count = arr.size()
			var origin: Vector3 = (arr[0] as Transform3D).origin
			for i in arr.size():
				var xf: Transform3D = arr[i]
				xf.origin -= origin
				mm.set_instance_transform(i, xf)
				mm.set_instance_custom_data(i, Color(fposmod(i * 0.618034, 1.0) * 0.999, 0.0, 0.0, 0.0))
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Site%d_sprouts" % site.id
			mmi.multimesh = mm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = 160.0
			v.add_child(mmi)
			mmi.global_position = origin
			site.nodes.append(mmi)


func _clear_stage(site: Dictionary) -> void:
	for n: Node in site.nodes:
		if is_instance_valid(n):
			n.free()  # (now: the next stage's props take the same names)
	site.nodes.clear()
	if not (site.life_nodes as Array).is_empty():
		v.life.remove_nodes(site.life_nodes)
		site.life_nodes.clear()


## A kit model as a plain node of the site.
func _node(site: Dictionary, id: String, xf: Transform3D) -> MeshInstance3D:
	var m := v.kit.mesh(id)
	if m == null:
		return null
	var mi := MeshInstance3D.new()
	mi.name = "Site%d_%s" % [site.id, id]
	mi.mesh = m
	mi.set_instance_shader_parameter("variant", fposmod(float(site.seed) * 0.37, 1.0))
	v.add_child(mi)
	mi.global_transform = xf
	site.nodes.append(mi)
	return mi


## The wall's distance from a home's centre at `rel` radians from its front (its wall is an ellipse).
func _wall_r(asset: String, rel: float) -> float:
	var wall: Array = v.kit.info(asset).get("wall", [2.5, 2.5])
	var x := sin(rel) / float(wall[0])
	var y := cos(rel) / float(wall[1])
	return 1.0 / sqrt(x * x + y * y)


## Where a site prop may go: at angle `a` (local, round the site's centre), `dist` metres out, clear of
## buildings and lanes (it tries a few angles either side). INF if nowhere.
func _prop_spot(site: Dictionary, a: float, dist: float, r: float) -> Vector2:
	var c: Vector2 = site.local
	for d: float in [dist, dist - 0.5, dist + 0.8]:
		for k in 19:
			var aa := a + (0.0 if k == 0 else (0.33 * ((k + 1) / 2) * (1.0 if k % 2 else -1.0)))
			var q := c + Vector2(cos(aa), sin(aa)) * d
			if r <= 0.0:
				return q
			if _free_but(q, r, 0.1, int(site.get("occ", -1))) and not v._near_lane(q, r * 0.6) and v._dry(q, 0.0, WET_MAX):
				return q
	return Vector2.INF


## Village._free, leaving out one occupancy circle (a site's own).
func _free_but(p: Vector2, r: float, gap: float, skip: int) -> bool:
	for i in v._occupied.size():
		var o: Vector3 = v._occupied[i]
		if i != skip and p.distance_to(Vector2(o.x, o.y)) < r + o.z + gap:
			return false
	return true


## A site prop at angle `a` round the site, `dist` out; `yaw` turns it from facing outward; `on_plat`
## props stand on the platform (no clearance check).
func _prop(site: Dictionary, id: String, a: float, dist: float, r: float, yaw: float, on_plat := false) -> void:
	var q := _prop_spot(site, a, dist, 0.0 if on_plat else r)
	if q == Vector2.INF:
		return
	if site.kind == &"home" and v._in_parts({id = site.asset, basis = site.basis, local = site.local}, q, 0.5):
		return  # (into the second dome of a double home)
	var c: Vector2 = site.local
	var outv := (q - c).normalized().rotated(yaw)
	var d := v.dir_at(q)
	_node(site, id, Transform3D(v._basis_at(d, outv), d * (v.data.radius + v.ground_h(q) - 0.03)))


## The builders' cooking fire, its smoke and glow.
func _fire(site: Dictionary, a: float, dist: float) -> void:
	var q := _prop_spot(site, a, dist, 0.7)
	if q == Vector2.INF:
		return
	var d := v.dir_at(q)
	var pos := d * (v.data.radius + v.ground_h(q) - 0.03)
	_node(site, "site_fire", Transform3D(v._basis_at(d, Vector2.RIGHT), pos))
	site.life_nodes.append_array(v.life.add_site_fire(pos, d))


## A cord strung between stakes (the field's layout).
func _cord(site: Dictionary, pts: Array[Vector3]) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var origin: Vector3 = pts[0]
	var n := 0
	for i in range(1, pts.size()):
		var a: Vector3 = pts[i - 1]
		var b: Vector3 = pts[i]
		var up := ((a + b) * 0.5).normalized()
		for w: Vector3 in [(b - a).cross(up).normalized() * 0.01, up * 0.01]:
			for q: Vector3 in [a - w, a + w, b + w, b - w]:
				st.set_color(Color(0.95, 0.85, 0.6, 0.0))
				st.set_uv(Vector2.ZERO)
				st.set_normal(up)
				st.add_vertex(q - origin)
			st.add_index(n)
			st.add_index(n + 1)
			st.add_index(n + 2)
			st.add_index(n)
			st.add_index(n + 2)
			st.add_index(n + 3)
			n += 4
	var m := st.commit()
	m.surface_set_material(0, v.kit.materials.rope)
	var mi := MeshInstance3D.new()
	mi.name = "Site%d_cord" % site.id
	mi.mesh = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	v.add_child(mi)
	mi.global_position = origin
	site.nodes.append(mi)


## The household's planting: shrubs at the foot of its platform away from the door, flowers round the
## rim, coming up over a minute or so (none on a lane, a yard or another building).
func _plant_home(rec: Dictionary) -> void:
	var birth := _now()
	var pc: Vector2 = rec.plat_c
	var pr: float = rec.plat_r
	var door := v._flat((rec.basis as Basis) * Vector3(0, 0, -1))
	for k in v._rng.randi_range(2, 4):
		var a := door.angle() + PI + v._rng.randf_range(-1.7, 1.7)
		var q := pc + Vector2(cos(a), sin(a)) * (pr + v._rng.randf_range(0.6, 1.3))
		if v._free(q, 0.7, 0.0) and not v._near_lane(q, 0.7) and v._dry(q, 0.0, WET_MAX):
			v._veg_batch("bloom_bush_wide" if v._rng.randf() < 0.6 else "bloom_bush_round", v._veg_xf(q, 0.55, 0.85),
				birth, 60.0)
	for k in v._rng.randi_range(5, 9):
		var a := v._rng.randf() * TAU
		if absf(angle_difference(a, door.angle())) < 0.7:
			continue
		var q := pc + Vector2(cos(a), sin(a)) * (pr + v._rng.randf_range(0.35, 1.0))
		if v._free(q, 0.3, 0.0) and not v._near_lane(q, 0.5) and v._dry(q, 0.0, WET_MAX):
			v._veg_batch("bloom_flowers" if v._rng.randf() < 0.5 else "bloom_grass", v._veg_xf(q, 0.55, 0.9), birth, 30.0)


# --- Totems ------------------------------------------------------------------------------------

## The nearest free, dry, gentle spot to `at` for a totem (off platforms and lanes). INF if none within 8 m.
func _totem_spot(at: Vector2) -> Vector2:
	for ring in 9:
		var n := 1 if ring == 0 else ring * 6
		for k in n:
			var q := at + Vector2(cos(TAU * k / n), sin(TAU * k / n)) * ring * 0.9
			if not v._free(q, 1.0, 0.4) or not v._dry(q, 0.8, WET_MAX) or v._near_lane(q, 1.2):
				continue
			if v._ground_span(q, 1.0).x > 1.0 or v.ground_h(q) - v.height(q) > 0.05:
				continue
			return q
	return Vector2.INF


func _totem(op: Dictionary) -> void:
	var kind := String(op.kind)
	var at := _v2(op.at)
	var face := _v2(op.face)
	var cluster := _cluster_for(at)
	v._cluster = maxi(cluster, 0)
	var rec := v._place("totem_prayer" if kind == "prayer" else "totem_build", at, face, 1.0)
	var bi := v.buildings.size() - 1
	_lights_dirty = true
	var first := v.pois.size()
	if kind == "prayer":
		# Kneeling spots in an arc before it, facing it.
		for k in 5:
			var a := face.angle() + (k - 2) * 0.42
			var q := at + Vector2(cos(a), sin(a)) * (2.1 + 0.35 * absf(k - 2))
			v._poi(TribeDefs.Poi.TOTEM, q, at - q, 2, {kind = &"prayer", totem = int(op.id)})
		v._grow_disc(at + face * 1.9, 2.5, INF, 0.4)
		v._clear_garden(at + face * 1.9, 2.4)
		v._excl.append([v.dir_at(at + face * 1.9), 2.6])
		# a lane to it from the village, when it is near enough to walk to
		var hub := _hub(maxi(cluster, 0))
		if at.distance_to(hub) < 75.0:
			v._path_job(at + face * 3.4, hub, 1.1, hub)
			for pi in v._route_jobs(v._path_jobs):
				v._grow_lane(pi)
			v._path_jobs.clear()
	else:
		v._poi(TribeDefs.Poi.TOTEM, at + face * 1.5, -face, 1, {kind = &"build", totem = int(op.id)})
		v._grow_disc(at, 1.6, INF, 0.4)
	v._clear_garden(at, 1.6)
	_totems.append({id = int(op.id), kind = kind, at = op.at, dir = v.dir_at(at), poi = first, building = bi})
	v.totem_added.emit(first)


# --- Hamlets -----------------------------------------------------------------------------------

## Founds a hamlet: a small hearth on trodden ground with benches and a ring of FIRE POIs, its own lawn,
## the wild wood cleared round it, and a lane to the village.
func _hamlet(op: Dictionary) -> void:
	var at := _v2(op.at)
	var face := _v2(op.face)
	var idx := _hamlets.size() + 1
	v._cluster = idx
	var rec := v._place("hearth_small", at, face, 0.0, false)
	v._occupied.append(Vector3(at.x, at.y, 4.2))
	var up: Vector3 = rec.dir
	v.life.add_small_fire(rec.pos + up * 0.05, up)
	_lights_dirty = true
	for k in 8:
		var a := TAU * k / 8.0
		var q := at + Vector2(cos(a), sin(a)) * 1.9
		v._poi(TribeDefs.Poi.FIRE, q, at - q, 2, {hamlet = idx})
	for k in 2:
		var a := face.angle() + PI * 0.5 + k * PI + 0.3
		var q := at + Vector2(cos(a), sin(a)) * 2.9
		v._place("bench", q, at - q, 0.0, false)
		var seat_dir := (at - q).normalized()
		for off: float in [-0.6, 0.0, 0.6]:
			v._poi(TribeDefs.Poi.FIRE, q + seat_dir.orthogonal() * off + seat_dir * 0.35, at - q, 1, {sit = true, hamlet = idx})
	v._grow_disc(at, 4.4, INF, 0.6)
	v._excl.append([v.dir_at(at), 13.0])
	_hamlet_lawn(at, 22.0, idx)
	# The lane to the village: from the hearth's rim toward the plaza, joining a lane on the way.
	var toward := (-at).normalized()
	v._path_job(at + toward * 3.2, Vector2.ZERO, 1.6, Vector2.ZERO)
	for pi in v._route_jobs(v._path_jobs):
		v._grow_lane(pi)
		v._lane_edges_of(pi, 0)
		# lantern posts along the way, every twenty-odd metres
		var pts: Array = v._path_local[pi]
		var run := 0.0
		for i in range(1, pts.size() - 1):
			run += (pts[i] as Vector2).distance_to(pts[i - 1])
			if run < 22.0:
				continue
			run = 0.0
			var tangent: Vector2 = (pts[i + 1] - pts[i - 1]).normalized()
			for sgn: float in [1.0, -1.0]:
				var q: Vector2 = pts[i] + tangent.orthogonal() * sgn * 1.4
				# (height only: this runs when a save replays, and the live wetness will have changed)
				if v._free(q, 0.4, 0.2) and v.ground_h(q) - v.height(q) < 0.05 and v.height(q) > 0.9:
					v._place("lantern_post", q, -tangent.orthogonal() * sgn, 0.4)
					break
	v._path_jobs.clear()
	_hamlets.append({id = int(op.id), at = op.at, building = v.buildings.size() - 1, cluster = idx})


## The hamlet's meadow (the village's lawn material), fraying out into the wild, off water and rock.
func _hamlet_lawn(at: Vector2, r: float, idx: int) -> void:
	var step := 1.0
	var n := int(r * 2.0 / step) + 1
	var noise := FastNoiseLite.new()
	noise.seed = idx * 977
	noise.frequency = 0.07
	var dirs: Array = []
	var uvs := PackedVector2Array()
	var alpha := PackedFloat32Array()
	var wear := PackedFloat32Array()
	for j in n:
		for i in n:
			var p := at + Vector2(i * step - r, j * step - r)
			dirs.append(v.dir_at(p))
			uvs.append(p)
			var d := p.distance_to(at) + noise.get_noise_2d(p.x, p.y) * 5.0
			var a := 1.0 - smoothstep(r * 0.55, r * 0.95, d)
			if a > 0.0 and (v.height(p) < 0.9 or v.data.surface2_at(v.dir_at(p)).g > 0.85):
				a = 0.0
			alpha.append(a)
			wear.append(0.0)
	var md := v.dir_at(at)
	var origin := md * (v.data.radius + v.data.height_at(md))
	var g := VillageGround.new(v.data)
	g.lift = 0.06
	g.hug = 1.3  # M8 world: rides up out of hollows (see VillageGround.hollow)
	g.add_grid(dirs, uvs, alpha, wear, n, origin)
	var m := g.commit(VillageGround.lawn_material())
	if m:
		v._ground_node("HamletLawn_%d" % idx, m, origin, false)


## A hearth spot near `c`: the flattest dry, free ground within 10 m (INF if none).
func _hearth_spot(c: Vector2, rng: RandomNumberGenerator) -> Vector2:
	var best := Vector2.INF
	var best_score := INF
	for k in 30:
		var a := rng.randf() * TAU
		var q := c + Vector2(cos(a), sin(a)) * (0.0 if k == 0 else rng.randf_range(2.0, 10.0))
		if not _site_ok(q, 4.4, 1.5) or v._near_lane(q, 4.6):
			continue
		var score := v._ground_span(q, 4.4).x + q.distance_to(c) * 0.05
		if score < best_score:
			best_score = score
			best = q
	return best


## Good land for a new hamlet, further out: healed, gentle, near water, away from the village and the
## other hamlets. The best `count` spots, best first.
func _hamlet_sites(rng: RandomNumberGenerator, count: int) -> Array:
	var found := []
	for k in 240:
		var a := rng.randf() * TAU
		var q := Vector2(cos(a), sin(a)) * rng.randf_range(v.radius_m * 1.1, v.radius_m * 3.2)
		var far := true
		for h in _hamlets:
			if q.distance_to(_v2(h.at)) < HAMLET_DIST:
				far = false
		if not far or not _site_ok(q, 4.4, 1.5) or v._near_lane(q, 4.6):
			continue
		var life := _life(q, 10.0)
		if life < HEAL_MIN + 0.05:
			continue
		var score := life * 2.0 - v._ground_span(q, 8.0).x * 0.4 + (1.0 - clampf(_water_dist(q) / 45.0, 0.0, 1.0))
		found.append([score, q])
	found.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
	var out := []
	for f in found:
		var near := false
		for o: Vector2 in out:
			if o.distance_to(f[1]) < 20.0:
				near = true
		if not near:
			out.append(f[1])
		if out.size() >= count:
			break
	return out


# --- Helpers -----------------------------------------------------------------------------------

## A cluster's hearth (local): 0 = the village's plaza, k = hamlet k.
func _hub(cluster: int) -> Vector2:
	return Vector2.ZERO if cluster <= 0 else _v2(_hamlets[cluster - 1].at)


## [cluster, distance] of the nearest hearth.
func _nearest_cluster(p: Vector2) -> Array:
	var best := 0
	var best_d := p.length()
	for i in _hamlets.size():
		var d := p.distance_to(_v2(_hamlets[i].at))
		if d < best_d:
			best_d = d
			best = i + 1
	return [best, best_d]


## The cluster a point belongs to (-1: too far from every hearth: a new hamlet's ground).
func _cluster_for(p: Vector2) -> int:
	var nc := _nearest_cluster(p)
	var reach := v.radius_m * 1.0 if nc[0] == 0 else HAMLET_DIST
	return nc[0] if float(nc[1]) <= reach else -1


func _homes_in(cluster: int) -> int:
	var n := 0
	for b in v.buildings:
		if (b.id in Village.KIT_HUTS or b.id == "hall") and int(b.get("cluster", 0)) == cluster:
			n += 1
	for id in _sites:
		if _sites[id].kind == &"home" and int(_sites[id].cluster) == cluster:
			n += 1
	return n


func _count_sites(kind: StringName) -> int:
	var n := 0
	for id in _sites:
		if _sites[id].kind == kind:
			n += 1
	return n


## Mean life (surface .g) over a disc.
func _life(p: Vector2, r: float) -> float:
	var s := v.data.surface_at(v.dir_at(p)).g
	for k in 6:
		var a := TAU * k / 6.0
		s += v.data.surface_at(v.dir_at(p + Vector2(cos(a), sin(a)) * r * 0.75)).g
	return s / 7.0


## Metres to the nearest water: the wells, the sea, rivers and lakes (wet ground). INF beyond 40 m.
func _water_dist(p: Vector2) -> float:
	var best := INF
	if _wells_at != v.pois.size():
		_wells.clear()
		for w in v.pois_of(TribeDefs.Poi.WATER):
			_wells.append(v.local_of(w.pos))
		_wells_at = v.pois.size()
	for w in _wells:
		best = minf(best, p.distance_to(w))
	for ring: float in [6.0, 12.0, 20.0, 30.0, 40.0]:
		if ring >= best:
			break
		for k in 10:
			var q := p + Vector2(cos(TAU * k / 10.0), sin(TAU * k / 10.0)) * ring
			if v.height(q) < 0.6 or v.data.surface2_at(v.dir_at(q)).g > 0.4:
				return minf(best, ring)
	return best


static func _field_area(f: Dictionary) -> float:
	var a := 0.0
	for bed: Dictionary in f.beds:
		var s: Vector2 = bed.size
		a += s.x * s.y
	return a


static func _a2(p: Vector2) -> Array:
	return [p.x, p.y]


static func _v2(a) -> Vector2:
	if a is Vector2:
		return a
	return Vector2(float(a[0]), float(a[1]))


# --- Dev ---------------------------------------------------------------------------------------

## Dev (Shot args, wherever the village is built, main.tscn included):
##   --village-heal=R    heals the land within R metres of the heart (life and moisture on the CPU copy,
##                       uploaded to the GPU when there is one): what the player's rain and seeds do
##   --village-totems    a prayer totem near the plaza and a build totem out on good land (a hamlet)
##   --village-grow=N    builds N homes to completion (a field after every third, the work buildings
##                       the village raises as it grows)
##   --village-sites=K   then begins K more sites and leaves them at assorted stages
func dev_flags() -> void:
	var heal := float(Shot.arg("village-heal", "0"))
	if heal > 0.0:
		dev_heal(heal)
	if Shot.args.has("village-totems"):
		dev_totems()
	var n := int(Shot.arg("village-grow", "0"))
	var k := int(Shot.arg("village-sites", "0"))
	if n > 0 or k > 0:
		dev_grow(n, k)


func dev_heal(r: float) -> void:
	var step := 12.0
	var m := int(ceil(r / step))
	for j in range(-m, m + 1):
		for i in range(-m, m + 1):
			var p := Vector2(i, j) * step
			if p.length() > r:
				continue
			var d := v.dir_at(p)
			var fade := 1.0 - smoothstep(r * 0.7, r, p.length())
			v.data.debug_set_surface(d, step * 1.1, 1, maxf(v.data.surface_at(d).g, 0.85 * fade))
			v.data.debug_set_surface(d, step * 1.1, 2, maxf(v.data.surface_at(d).b, 0.5 * fade))
			v.data.debug_set_surface(d, step * 1.1, 0, minf(v.data.surface_at(d).r, 1.0 - fade))
	if RenderingServer.get_rendering_device() != null and v.data.surface_rid().is_valid():
		v.data.debug_upload_surface()
	print("village: dev healed %.0f m round the heart" % r)


func dev_totems() -> void:
	var t1 := add_totem(&"prayer", v.dir_at(Vector2(cos(1.0), sin(1.0)) * 24.0))
	# the build totem out where the land is best, 70-95 m away: a hamlet grows there
	var best := Vector2.INF
	var best_score := -INF
	for k in 72:
		var a := TAU * k / 72.0
		var q := Vector2(cos(a), sin(a)) * (76.0 + 10.0 * (k % 3))
		if not _site_ok(q, 4.4, 1.0) or _totem_spot(q) == Vector2.INF:
			continue
		var score := _life(q, 12.0) * 2.0 - v._ground_span(q, 10.0).x * 0.3
		if score > best_score:
			best_score = score
			best = q
	var t2 := add_totem(&"build", v.dir_at(best)) if best != Vector2.INF else -1
	print("village: dev totems: prayer poi %d, build poi %d" % [t1, t2])


func dev_grow(n: int, k: int) -> void:
	var t0 := Time.get_ticks_msec()
	var made := 0
	for i in n:
		var id := begin_site(&"home")
		if id < 0:
			print("village: dev grow: no plot for home %d" % (i + 1))
			break
		work_site(id, float(_sites[id].need))
		made += 1
		if i % 3 == 2:
			var f := begin_site(&"field")
			if f >= 0:
				work_site(f, float(_sites[f].need))
		for sid in _order.duplicate():
			if _sites.has(sid) and _sites[sid].kind == &"craft":
				work_site(sid, float(_sites[sid].need))
	var fr := [0.05, 0.3, 0.56, 0.86, 0.5]
	for i in k:
		var kind := &"field" if i % 4 == 3 else &"home"
		var id := begin_site(kind)
		if id >= 0:
			work_site(id, float(_sites[id].need) * fr[i % fr.size()])
	print("village: dev grew %d homes in %d ms: %d homes, %d sites, %d fields (yield %.1f a day), %d hamlets, %d totems" % [
		made, Time.get_ticks_msec() - t0, home_count(), _sites.size(), v._fields.size(), field_yield(), _hamlets.size(),
		_totems.size()])
