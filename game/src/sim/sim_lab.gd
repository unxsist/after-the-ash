extends Node
## Dynamics lab (Milestone 7, the plan of milestone 7): runs the live world simulation without 3D, the
## settlement or the caster, one scenario after another, and prints numbers against targets (PASS/FAIL).
## Spells are applied the way Caster._apply does it, from SpellPhysics. Run from game/:
##   godot --rendering-driver vulkan res://scenes/dev/sim_lab.tscn -- --lab=rain,spring [--seed=7]
## Scenarios: baseline, rain, rain3, spring, wetland, rootbind, bridge, quench, seed, spread, ash, fire.
## Each one starts from the generated world (the simulation is rebuilt between scenarios), and simulates only
## a window of the face around its spots (--win=TEXELS, default 256; --win=0 for the whole planet), which is
## what makes minutes of simulation affordable on a software GPU. Water leaving the window is lost.

const N := PlanetData.FACE_SIZE

var data: PlanetData
var world: WorldSim
var oasis := Vector3.UP
var oasis_r := 0.2
var _fails := 0
var _passes := 0


func _ready() -> void:
	get_viewport().disable_3d = true
	data = PlanetData.new()
	data.seed = float(Shot.arg("seed", "7"))
	data.generated.connect(_on_generated, CONNECT_DEFERRED)
	data.generate()


func _on_generated() -> void:
	# The scenarios happen around the oasis farthest from the cube's face edges (a window lives on one face).
	var best := -1.0
	for o in data.oases:
		var f := PlanetData.face_st(Vector3(o.x, o.y, o.z))
		var edge := minf(minf(f.y, 1.0 - f.y), minf(f.z, 1.0 - f.z))
		if edge > best:
			best = edge
			oasis = Vector3(o.x, o.y, o.z)
			oasis_r = o.w
	print("sim-lab: around the oasis at %s (%.0f texels from a face edge)" % [PlanetData.face_st(oasis), best * N])
	var names := String(Shot.arg("lab", "baseline,rain")).split(",")
	for s in names:
		print("\n=== %s ===" % s)
		var t0 := Time.get_ticks_msec()
		await call("_lab_" + s)
		print("(%s took %.0f s real)" % [s, (Time.get_ticks_msec() - t0) / 1000.0])
		await _reset()
	print("\nsim-lab: %d passed, %d failed" % [_passes, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


## A new simulation on the generated world (the height and surface are reloaded from the cache), simulating
## the window around `spots` (all on one face) unless --win=0.
func begin(spots: Array, size := 0) -> void:
	await _fresh_world(spots, size)


## Back to the generated world for the next scenario.
func _reset() -> void:
	if world == null:
		return
	world.queue_free()
	world = null
	await get_tree().process_frame
	await get_tree().process_frame
	data = PlanetData.new()
	data.seed = float(Shot.arg("seed", "7"))
	data.generate()
	await data.generated


func _fresh_world(spots: Array, want := 0) -> void:
	world = WorldSim.new()
	var size := int(Shot.arg("win", "256"))
	if want > 0 and size > 0:
		size = want
	if size > 0 and not spots.is_empty():
		var face := int(PlanetData.face_st(spots[0]).x)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		var same := true
		for d: Vector3 in spots:
			var f := PlanetData.face_st(d)
			same = same and int(f.x) == face
			lo = lo.min(Vector2(f.y, f.z) * N)
			hi = hi.max(Vector2(f.y, f.z) * N)
		var mid := (lo + hi) * 0.5
		var x0 := clampi(int(mid.x) - size / 2, 0, N - size) / 8 * 8
		var y0 := clampi(int(mid.y) - size / 2, 0, N - size) / 8 * 8
		var fits := same and lo.x - x0 > 24 and lo.y - y0 > 24 and x0 + size - hi.x > 24 and y0 + size - hi.y > 24
		if fits:
			world.window = Vector4i(face, x0, y0, size)
			print("  [window: face %d, %d,%d + %d texels]" % [face, x0, y0, size])
		else:
			print("  [the spots don't fit one window (face %d, %s..%s, x0 %d y0 %d, same %s): simulating the whole planet]" % [
				face, lo, hi, x0, y0, same])
	add_child(world)
	world.setup(data)
	await world.started


## Runs the simulation for `seconds` nominal game seconds (as fast as this GPU goes).
func run(seconds: float) -> void:
	var target := world.sim_clock + seconds
	world.fixed_steps_per_frame = int(Shot.arg("steps", "24"))
	var t0 := Time.get_ticks_msec()
	var s0 := world.sim_clock
	while world.sim_clock < target - 0.001:
		await get_tree().process_frame
	world.fixed_steps_per_frame = 0
	var steps := (world.sim_clock - s0) * world.steps_per_second
	if steps > 0:
		print("  [ran %.0f s: %.1f ms/step]" % [world.sim_clock - s0, (Time.get_ticks_msec() - t0) / steps])


func snap(names := ["water", "eco", "height", "velocity"]) -> Dictionary:
	return await world.debug_read(names)


# --- Sampling --------------------------------------------------------------------------------------

static func idx(d: Vector3) -> Vector2i:
	var f := PlanetData.face_st(d)
	return Vector2i(int(f.x), clampi(int(f.z * N), 0, N - 1) * N + clampi(int(f.y * N), 0, N - 1))


## Channel `c` of texture `name` at a direction (float textures: channels per texel from the format).
static func at(s: Dictionary, name: String, d: Vector3, c := 0) -> float:
	var i := idx(d)
	var a: Variant = s[name][i.x]
	var ch: int = {water = 1, flow = 1, height = 1, lava = 2}.get(name, 4)
	if a is PackedByteArray:
		return (a as PackedByteArray)[i.y * 4 + c] / 255.0
	return (a as PackedFloat32Array)[i.y * ch + c]


## Directions covering a disk of `r_m` meters (sunflower spiral).
func disk(c: Vector3, r_m: float, count := 400, r0_m := 0.0) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := c.cross(t)
	for k in count:
		var a := k * 2.399963
		var rr := sqrt(lerpf(r0_m * r0_m, r_m * r_m, (k + 0.5) / count)) / data.radius
		out.append((c + (t * cos(a) + b * sin(a)) * rr).normalized())
	return out


func mean(s: Dictionary, name: String, dirs: Array[Vector3], c := 0) -> float:
	var sum := 0.0
	for d in dirs:
		sum += at(s, name, d, c)
	return sum / maxf(dirs.size(), 1)


func maxv(s: Dictionary, name: String, dirs: Array[Vector3], c := 0) -> float:
	var m := -INF
	for d in dirs:
		m = maxf(m, at(s, name, d, c))
	return m


func frac(s: Dictionary, name: String, dirs: Array[Vector3], c: int, above: float) -> float:
	var k := 0
	for d in dirs:
		if at(s, name, d, c) > above:
			k += 1
	return float(k) / maxf(dirs.size(), 1)


## Whole planet: land texels with visible water (> 4 mm), the deepest water on land, water volume on land.
func land_water(s: Dictionary) -> Dictionary:
	var vis := 0
	var deep := 0.0
	var vol := 0.0
	var cell := PI * 0.5 * data.radius / N
	for f in 6:
		var w: PackedFloat32Array = s.water[f]
		var h: PackedFloat32Array = s.height[f]
		for i in range(0, w.size(), 3):
			if h[i] > 0.3:
				if w[i] > 0.004:
					vis += 3
				deep = maxf(deep, w[i])
				vol += w[i] * 3.0 * cell * cell
	return {visible = vis, deepest = deep, volume = vol}


## Where the extremes are in a disk around `c`: the deepest water and the deepest cut, each with the ground
## around it before (lowest texel 1 and 3 texels away) and its slope, to tell pits from cliffs and channels.
func extremes(s: Dictionary, s0: Dictionary, c: Vector3, r_m: float) -> void:
	var deep := [0.0, c]
	var cut := [0.0, c]
	for d in disk(c, r_m, 6000):
		var w := at(s, "water", d)
		if w > deep[0]:
			deep = [w, d]
		var dh := at(s, "height", d) - at(s0, "height", d)
		if dh < cut[0]:
			cut = [dh, d]
	for e: Array in [["deepest water", deep], ["deepest cut", cut]]:
		var d: Vector3 = e[1][1]
		var i := idx(d)
		var hs0: PackedFloat32Array = s0.height[i.x]
		var hs: PackedFloat32Array = s.height[i.x]
		var x := i.y % N
		var y := i.y / N
		var lo := [INF, INF]
		for k in 2:
			var o := 1 + 2 * k
			for v: Vector2i in [Vector2i(o, 0), Vector2i(-o, 0), Vector2i(0, o), Vector2i(0, -o)]:
				var q := clampi(y + v.y, 0, N - 1) * N + clampi(x + v.x, 0, N - 1)
				lo[k] = minf(lo[k], hs0[q])
		print("    %s %.3f m at %.0f m from the centre: ground %.2f -> %.2f m (lowest 1 texel away %.2f, 3 away %.2f), slope %.2f, water %.3f" % [
			e[0], e[1][0], c.angle_to(d) * data.radius, hs0[i.y], hs[i.y], lo[0], lo[1], slope_at(d), at(s, "water", d)])


func check(ok: bool, what: String) -> void:
	if ok:
		_passes += 1
	else:
		_fails += 1
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])


# --- Spells (as Caster._apply does) -------------------------------------------------------------------

func cast(id: String, d: Vector3, radius_m: float, duration := 15.0) -> int:
	var key := id.to_upper()
	var phys: Dictionary = (SpellPhysics as Script).get_script_constant_map().get(key, {})
	if phys.is_empty():
		push_error("no SpellPhysics.%s" % key)
		return -1
	var dur: float = phys.get("duration", 0.0)
	if dur == 0.0:
		# The spell's own duration (SpellDefs), as Caster._phys fills it in.
		dur = {"wetland": 12.0, "rootbind": 10.0}.get(id, duration)
	return world.add_effect(phys.brush, d, float(phys.get("radius_m", radius_m)), phys.amount, dur)


# --- Spots ---------------------------------------------------------------------------------------------

## The best-scoring direction around the oasis (`score(d, h, life, ring)` -> float, -INF to skip).
func spot(score: Callable, r_min := 0.04, r_max := 0.26) -> Vector3:
	var best := oasis
	var best_score := -INF
	var t := oasis.cross(Vector3.UP).normalized()
	var b := oasis.cross(t)
	for i in 600:
		var a := i * 0.618 * TAU
		var r := r_min + (r_max - r_min) * fmod(i * 0.381, 1.0)
		var d := (oasis + (t * cos(a) + b * sin(a)) * r).normalized()
		var sc: float = score.call(d, data.height_at(d), data.surface_at(d).g, r)
		if sc > best_score:
			best_score = sc
			best = d
	return best


func slope_at(d: Vector3) -> float:
	var t := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := d.cross(t)
	var e := 2.0 / data.radius
	var gx := data.height_at((d + t * e).normalized()) - data.height_at((d - t * e).normalized())
	var gy := data.height_at((d + b * e).normalized()) - data.height_at((d - b * e).normalized())
	return Vector2(gx, gy).length() / 4.0


## Dry ash on an open slope: the ground keeps falling at least 4 m over the 30 m downhill (no bowl to pool in).
func hillside(slope := 0.18) -> Vector3:
	return spot(func(d: Vector3, h: float, life: float, _r: float) -> float:
		if h < 8.0 or life > 0.05 or absf(slope_at(d) - slope) > 0.08:
			return -INF
		var drop := h - data.height_at(downhill(d, 30.0))
		return -absf(h - 16.0) * 0.2 - absf(slope_at(d) - slope) * 30.0 + minf(drop, 8.0) if drop > 4.0 else -INF)


## About `dist_m` downhill from `d`, by steepest descent in 3 m steps.
func downhill(d: Vector3, dist_m: float) -> Vector3:
	var p := d
	for i in int(dist_m / 3.0):
		var t := p.cross(Vector3.UP if absf(p.y) < 0.95 else Vector3.RIGHT).normalized()
		var best := p
		for k in 12:
			var e := p.rotated(t.rotated(p, k * TAU / 12.0), 3.0 / data.radius)
			if data.height_at(e) < data.height_at(best):
				best = e
		p = best
	return p


# --- Scenarios -----------------------------------------------------------------------------------------

## Nothing cast: the world must stay calm (no flooding, the oasis holds).
func _lab_baseline() -> void:
	await begin([oasis])
	var od := disk(oasis, oasis_r * data.radius * 0.6)
	var s0 := await snap()
	var lw0 := land_water(s0)
	print("  t=0   oasis life %.2f moist %.2f ash %.2f | land water: visible %d texels, deepest %.2f m, %.0f m3" % [
		mean(s0, "eco", od, 1), mean(s0, "eco", od, 2), mean(s0, "eco", od, 0), lw0.visible, lw0.deepest, lw0.volume])
	for k in 2:
		await run(60.0)
		var s := await snap()
		var lw := land_water(s)
		print("  t=%3d oasis life %.2f moist %.2f ash %.2f | land water: visible %d texels, deepest %.2f m, %.0f m3" % [
			60 * (k + 1), mean(s, "eco", od, 1), mean(s, "eco", od, 2), mean(s, "eco", od, 0), lw.visible, lw.deepest, lw.volume])
		if k == 1:
			check(mean(s, "eco", od, 1) > mean(s0, "eco", od, 1) * 0.9, "the oasis keeps its life over 2 minutes")
			check(lw.visible < 4000, "no water appears on land by itself")


## One rain cast on a dry hillside: a gentle soaking.
func _lab_rain() -> void:
	var c := hillside()
	await begin([c])
	var r := 20.0
	var inner := disk(c, r * 0.75)
	var ring := disk(c, r * 2.5, 600, r * 1.5)
	var s0 := await snap()
	print("  spot h=%.1f slope %.2f; before: moist %.2f ash %.2f" % [data.height_at(c), slope_at(c),
		mean(s0, "eco", inner, 2), mean(s0, "eco", inner, 0)])
	cast("rain", c, r, 15.0)
	await run(15.0)
	var s1 := await snap()
	print("  end of cast: moist %.2f, water max %.3f m, visible-water share %.0f%%, beyond 1.5r max %.3f m" % [
		mean(s1, "eco", inner, 2), maxv(s1, "water", disk(c, r)), 100.0 * frac(s1, "water", disk(c, r), 0, 0.004),
		maxv(s1, "water", ring)])
	await run(15.0)
	var s := await snap()
	var moist := mean(s, "eco", inner, 2)
	var deep := maxv(s, "water", disk(c, r * 1.5))
	var beyond := maxv(s, "water", ring)
	var ash0 := mean(s0, "eco", inner, 0)
	var ash := mean(s, "eco", inner, 0)
	print("  15 s later: moist %.2f, deepest puddle %.3f m, water beyond 1.5r %.3f m, ash %.2f -> %.2f (%.0f%%)" % [
		moist, deep, beyond, ash0, ash, 100.0 * (ash - ash0) / maxf(ash0, 0.01)])
	extremes(s, s0, c, r * 1.5)
	check(moist >= 0.6 and moist <= 0.85, "soil moisture 0.6-0.8 (%.2f)" % moist)
	check(deep < 0.12, "deepest puddle about 10 cm at most (%.3f)" % deep)
	check(beyond < 0.01, "no water beyond 1.5x the radius (%.3f)" % beyond)
	check(ash < ash0 * 0.92 and ash > ash0 * 0.78, "ash down 8-22%% (%.0f%%)" % (100.0 * (ash0 - ash) / maxf(ash0, 0.01)))


## Three rain casts in a row on the same hillside: the runoff gathers into a small stream.
func _lab_rain3() -> void:
	var c := hillside()
	await begin([c])
	var r := 20.0
	var s0 := await snap(["water", "eco", "height", "velocity", "flow"])
	print("  slope h=%.1f s=%.2f, falls %.1f m over the next 30 m" % [data.height_at(c), slope_at(c), data.height_at(c) - data.height_at(downhill(c, 30.0))])
	var st := {}
	for k in 3:
		cast("rain", c, r, 15.0)
		await run(11.0)
		var sk := await snap(["water", "eco", "height", "velocity", "flow"])
		st = _stream_report(sk, s0, c, r, "cast %d, 11 s in" % (k + 1))
		await run(4.0)
	check(st.running >= 12, "a small stream runs during the third cast (%d running texels)" % st.running)
	await run(20.0)
	var s := await snap(["water", "eco", "height", "velocity", "flow"])
	var st2 := _stream_report(s, s0, c, r, "20 s later")
	extremes(s, s0, c, r * 3.0)
	check(st2.flooded < 0.03, "no flood: under 3%% of the area under 10+ cm of water (%.1f%%)" % (100.0 * st2.flooded))


func _stream_report(s: Dictionary, s0: Dictionary, c: Vector3, r: float, label: String) -> Dictionary:
	var area := disk(c, r * 3.0, 4000)
	var running := 0
	var reach := 0.0
	var deep := 0.0
	var deep_at := c
	var cut := 0.0
	var flooded := 0
	var qmax := 0.0
	for d in area:
		var w := at(s, "water", d)
		if w > deep:
			deep = w
			deep_at = d
		if w > 0.1:
			flooded += 1
		var v := Vector3(at(s, "velocity", d, 0), at(s, "velocity", d, 1), at(s, "velocity", d, 2)).length()
		qmax = maxf(qmax, at(s, "flow", d))
		if w > 0.004 and v > 0.05:
			running += 1
			reach = maxf(reach, c.angle_to(d) * data.radius)
		cut = minf(cut, at(s, "height", d) - at(s0, "height", d))
	# Is the deepest water a pit in the ground (a closed hollow)?
	var rim := INF
	for q in disk(deep_at, 4.5, 24, 3.5):
		rim = minf(rim, at(s0, "height", q))
	print("  %s: running texels %d (reach %.0f m), deepest %.2f m (a hollow %.2f m deep, %.0f m away), flooded %.1f%%, discharge max %.3f m2/s, cut %.3f m, moist %.2f" % [
		label, running, reach, deep, rim - at(s0, "height", deep_at), c.angle_to(deep_at) * data.radius,
		100.0 * flooded / area.size(), qmax, cut, mean(s, "eco", disk(c, r * 0.75), 2)])
	return {running = running, flooded = float(flooded) / area.size(), deep = deep}


func _river_stats(s: Dictionary, s0: Dictionary, c: Vector3, r_m: float) -> Dictionary:
	var lowest := INF
	var wet := 0
	var deep := 0.0
	var cut := 0.0
	var fill := 0.0
	var lake := 0
	for d in disk(c, r_m, 24000, 6.0):
		var h := at(s0, "height", d)
		var w := at(s, "water", d)
		var dh := at(s, "height", d) - h
		cut = minf(cut, dh)
		fill = maxf(fill, dh)
		if h > 0.0 and w > 0.01:
			wet += 1
			lowest = minf(lowest, h)
			deep = maxf(deep, w)
			if w > 0.3:
				lake += 1
	return {lowest = lowest, wet = wet, deep = deep, cut = cut, fill = fill, lake = lake}


## A spring on high ground: its brook finds the sea (or fills a lake) within minutes, carving as it goes.
func _lab_spring() -> void:
	var c := spot(func(d: Vector3, h: float, life: float, r: float) -> float:
		return -absf(h - 24.0) - life * 10.0 - absf(r - 0.2) * 40.0 if h > 8.0 else -INF)
	print("  spring at h=%.1f" % data.height_at(c))
	await begin([c], 384)
	var s0 := await snap()
	cast("spring", c, 3.0, -1.0)
	var reached := -1.0
	var st := {}
	for k in 12:
		await run(30.0)
		var s := await snap()
		st = _river_stats(s, s0, c, 260.0)
		print("  t=%3ds: wet land %5d texels, lowest wet ground %.1f m, deepest %.2f m (lake texels %d), cut %.2f m, fan %+.2f m" % [
			30 * (k + 1), st.wet, st.lowest, st.deep, st.lake, st.cut, st.fill])
		if reached < 0.0 and (st.lowest < 0.8 or st.lake > 40):
			reached = 30.0 * (k + 1)
		if reached > 0.0 and k >= 5:
			break
	extremes(await snap(), s0, c, 260.0)
	check(reached > 0.0 and reached <= 300.0, "the brook reaches the sea or a lake within 5 minutes (%.0f s)" % reached)
	check(st.cut < -0.05, "it carves a channel (%.2f m)" % st.cut)
	check(st.wet < 9000, "no flood (%d wet texels)" % st.wet)


## Wetland on low, gentle ground: marsh with shallow pools that grows life fast and spreads a little.
func _lab_wetland() -> void:
	var c := spot(func(d: Vector3, h: float, life: float, r: float) -> float:
		return -absf(h - 4.0) - absf(slope_at(d) - 0.03) * 60.0 - absf(r - 0.14) * 20.0 if h > 1.5 else -INF)
	var r := 16.0
	await begin([c])
	var inner := disk(c, r * 0.75)
	var s0 := await snap(["water", "eco", "height", "velocity", "cover_f"])
	print("  spot h=%.1f slope %.2f; before: life %.2f moist %.2f" % [data.height_at(c), slope_at(c), mean(s0, "eco", inner, 1), mean(s0, "eco", inner, 2)])
	cast("wetland", c, r)
	await run(24.0)
	var s := await snap(["water", "eco", "height", "velocity", "cover_f"])
	var marsh := mean(s, "cover_f", inner, 0)
	var pools := frac(s, "water", disk(c, r), 0, 0.02)
	var deep := maxv(s, "water", disk(c, r))
	var area0 := frac(s, "cover_f", disk(c, r * 3.0, 3000), 0, 0.3)
	print("  after 24 s: marsh %.2f, pools %.0f%% (deepest %.2f m), life %.2f" % [marsh, 100.0 * pools, deep, mean(s, "eco", inner, 1)])
	await run(100.0)
	var s2 := await snap(["water", "eco", "height", "velocity", "cover_f"])
	var area1 := frac(s2, "cover_f", disk(c, r * 3.0, 3000), 0, 0.3)
	var life := mean(s2, "eco", inner, 1)
	var pools2 := frac(s2, "water", disk(c, r), 0, 0.005)
	print("  after 2 min: life %.2f, pools (water > 5 mm) %.0f%%, over 2 cm %.0f%%, marsh area x%.2f" % [life, 100.0 * pools2,
		100.0 * frac(s2, "water", disk(c, r), 0, 0.02), area1 / maxf(area0, 0.001)])
	check(marsh > 0.7, "marsh in the area (%.2f)" % marsh)
	check(pools2 > 0.12 and pools2 < 0.6 and deep < 0.4, "shallow pools hold (%.0f%%, deepest %.2f m)" % [100.0 * pools2, deep])
	check(life > 0.6, "life grows fast (%.2f after 2 min)" % life)
	check(area1 >= area0 and area1 < area0 * 2.0, "it spreads a little (x%.2f)" % (area1 / maxf(area0, 0.001)))


## Rootbind: the same heavy runoff over the same slope twice, bare and then rooted: the rooted run loses much
## less soil.
func _lab_rootbind() -> void:
	var a := hillside()
	print("  slope h=%.1f s=%.2f" % [data.height_at(a), slope_at(a)])
	var lost := []
	for rooted: bool in [false, true]:
		if rooted:
			await _reset()
		await begin([a])
		var s0 := await snap()
		if rooted:
			cast("rootbind", a, 14.0)
		await run(10.0)
		world.add_effect(WorldSim.Brush.WATER, a, 10.0, 0.006, 20.0)
		await run(40.0)
		var s := await snap(["water", "eco", "height", "velocity", "cover_f", "cover"])
		print("  %s: roots (float) %.2f, roots (published) %.2f, water max %.2f m" % ["rooted" if rooted else "bare",
			mean(s, "cover_f", disk(a, 11.0), 1), mean(s, "cover", disk(a, 11.0), 1), maxv(s, "water", disk(a, 11.0))])
		var sum := 0.0
		var big := 0.0
		for q in disk(a, 11.0, 2000):
			var dq := maxf(at(s0, "height", q) - at(s, "height", q), 0.0)
			sum += dq
			if dq > 0.2:
				big += dq
		lost.append(sum)
		print("    drops over 20 cm make %.0f%% of it" % (100.0 * big / maxf(sum, 0.001)))
		extremes(s, s0, a, 11.0)
	print("  soil lost (sum of drops within 11 m, the rooted area): bare %.2f, rooted %.2f (%.0f%%)" % [lost[0], lost[1], 100.0 * lost[1] / maxf(lost[0], 0.001)])
	check(lost[0] > 0.05 and lost[1] < lost[0] * 0.4, "roots bind the soil (rooted loses %.0f%% of bare)" % (100.0 * lost[1] / maxf(lost[0], 0.001)))


## Control for rootbind: the same slope with nothing cast at all (the ground must not move by itself).
func _lab_still() -> void:
	var a := hillside()
	await begin([a])
	var s0 := await snap()
	await run(50.0)
	var s := await snap()
	var sum := 0.0
	var rise := 0.0
	for q in disk(a, 11.0, 2000):
		sum += maxf(at(s0, "height", q) - at(s, "height", q), 0.0)
		rise += maxf(at(s, "height", q) - at(s0, "height", q), 0.0)
	print("  nothing cast, 50 s: sum of drops %.2f, of rises %.2f" % [sum, rise])
	extremes(s, s0, a, 11.0)
	check(sum < 1.0, "the ground keeps still without water (%.2f)" % sum)


## A root bridge from the shore out over the sea: a strip of rooted land about 0.5 m above the water.
func _lab_bridge() -> void:
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var t := oasis.cross(Vector3.UP).normalized()
	for i in 3000:
		var d := oasis.rotated(t.rotated(oasis, i * 0.618 * TAU), (0.05 + 0.6 * fmod(i * 0.381, 1.0)))
		var h := data.height_at(d)
		if h < 0.6 or h > 1.6:
			continue
		var tt := d.cross(Vector3.UP).normalized()
		for k in 16:
			var e := d.rotated(tt.rotated(d, k * TAU / 16.0), 30.0 / data.radius)
			if data.height_at(e) < -1.5 and data.height_at(d.slerp(e, 0.3)) < 0.0:
				from = d
				to = e
				break
		if from != Vector3.ZERO:
			break
	if from == Vector3.ZERO:
		check(false, "found a shore to bridge")
		return
	await begin([from, to])
	await run(3.0)  # a readback first: add_bridge reads the CPU copy
	var s0 := await snap(["height"])
	var id := world.add_bridge(from, to, SpellPhysics.BRIDGE.width_m, SpellPhysics.BRIDGE.duration)
	check(id >= 0, "add_bridge accepts shore -> sea (id %d)" % id)
	var inland := spot(func(d: Vector3, h: float, _l: float, _r: float) -> float: return -absf(h - 12.0))
	check(world.add_bridge(inland, inland.slerp(oasis, 0.2), 5.0, 12.0) == -1, "add_bridge refuses dry land")
	await run(16.0)
	var s := await snap(["water", "eco", "height", "velocity", "cover_f"])
	var lo := INF
	var hi := -INF
	var rooted := 0.0
	for k in 21:
		var d := from.slerp(to, 0.04 + 0.92 * k / 20.0)
		rooted += at(s, "cover_f", d, 1) / 21.0
		if at(s0, "height", d) > 0.0:
			continue  # the shore itself
		var h := at(s, "height", d)
		lo = minf(lo, h)
		hi = maxf(hi, h)
	print("  bridge %.0f m: deck %.2f..%.2f m above the sea, roots %.2f" % [from.angle_to(to) * data.radius, lo, hi, rooted])
	check(lo > 0.25 and hi < 1.0, "the deck stands 0.25-1.0 m above the water (%.2f..%.2f)" % [lo, hi])
	check(rooted > 0.6, "rooted along its length (%.2f)" % rooted)
	var saved: Array = world.save_state().effects
	check(saved.size() == 0 or saved.all(func(e: Dictionary) -> bool: return e.type != WorldSim.Brush.BRIDGE), "the finished bridge is ground now (no effect left)")


## Lava running into the sea: steam reactions, black rock, new land.
func _lab_quench() -> void:
	var c := spot(func(d: Vector3, h: float, _l: float, _r: float) -> float:
		var near_sea := 0.0
		var tt := d.cross(Vector3.UP).normalized()
		for k in 8:
			if data.height_at(d.rotated(tt.rotated(d, k * TAU / 8.0), 14.0 / data.radius)) < -0.5:
				near_sea = 1.0
		return -absf(h - 3.0) + near_sea * 20.0 if h > 1.0 else -INF, 0.03, 0.6)
	print("  vent at h=%.1f" % data.height_at(c))
	await begin([c])
	var steam := [0, 0.0]
	world.reacted.connect(func(ev: Array) -> void:
		for e: Dictionary in ev:
			if e.kind == &"steam":
				steam[0] += 1
				steam[1] = maxf(steam[1], e.intensity))
	var s0 := await snap(["height", "eco", "water", "velocity"])
	world.add_effect(SpellPhysics.VOLCANO_LAVA.brush, c, SpellPhysics.VOLCANO_LAVA.radius_m, SpellPhysics.VOLCANO_LAVA.amount, 20.0)
	await run(40.0)
	var s := await snap(["height", "eco", "water", "velocity", "surface2"])
	var basalt := 0
	var new_land := 0
	for d in disk(c, 40.0, 3000):
		if at(s, "surface2", d, 0) > 0.3:
			basalt += 1
		if at(s0, "height", d) < 0.0 and at(s, "height", d) > 0.0:
			new_land += 1
	print("  steam cells reported %d (strongest %.2f), basalt texels %d (of 3000 samples), new land %d" % [steam[0], steam[1], basalt, new_land])
	check(steam[0] > 0, "the sim reports steam where lava meets the sea")
	check(basalt > 50, "black rock where the lava set")


## Two dead, ashen spots side by side in kind: one soaked by rain first. Seeds grow a grove on the wet one
## and wither on the dry one.
func _dry_ash_spot(avoid: Vector3 = Vector3.ZERO) -> Vector3:
	return spot(func(d: Vector3, h: float, life: float, r: float) -> float:
		if h < 3.0 or life > 0.02 or (avoid != Vector3.ZERO and (d.angle_to(avoid) * data.radius < 70.0
				or d.angle_to(avoid) * data.radius > 130.0)):
			return -INF
		# Dead land: nothing alive within 32 m (a sunflower of 80 samples, about one per 40 m^2).
		var tt := d.cross(Vector3.UP).normalized()
		var bb := d.cross(tt)
		for k in 80:
			var a := k * 2.399963
			var rr := 32.0 * sqrt((k + 0.5) / 80.0) / data.radius
			if data.surface_at((d + (tt * cos(a) + bb * sin(a)) * rr).normalized()).g > 0.04:
				return -INF
		return -absf(slope_at(d) - 0.06) * 30.0 - data.surface_at(d).b * 10.0 - absf(r - 0.18) * 10.0, 0.08, 0.32)


func _lab_seed() -> void:
	var wet := _dry_ash_spot()
	var dry := _dry_ash_spot(wet)
	var r := 12.0
	await begin([wet, dry])
	cast("rain", wet, 20.0, 15.0)
	await run(16.0)
	for d: Vector3 in [wet, dry]:
		cast("seed", d, r)
	var s1 := await snap()
	print("  just seeded: wet life %.2f moist %.2f ash %.2f | dry life %.2f moist %.2f ash %.2f" % [
		mean(s1, "eco", disk(wet, r * 0.7), 1), mean(s1, "eco", disk(wet, r * 0.7), 2), mean(s1, "eco", disk(wet, r * 0.7), 0),
		mean(s1, "eco", disk(dry, r * 0.7), 1), mean(s1, "eco", disk(dry, r * 0.7), 2), mean(s1, "eco", disk(dry, r * 0.7), 0)])
	for k in 4:
		await run(45.0)
		var s := await snap()
		print("  t=%3ds: wet grove life %.2f (area >0.4: %.0f%% of 2r), dry life %.2f moist %.2f" % [45 * (k + 1),
			mean(s, "eco", disk(wet, r * 0.7), 1), 100.0 * frac(s, "eco", disk(wet, r * 2.0), 1, 0.4),
			mean(s, "eco", disk(dry, r * 0.7), 1), mean(s, "eco", disk(dry, r * 0.7), 2)])
		if k == 3:
			check(mean(s, "eco", disk(wet, r * 0.7), 1) > 0.75, "seeds on wet ground grow a dense grove")
			check(mean(s, "eco", disk(dry, r * 0.7), 1) < 0.25, "seeds on dry ash wither within 3 minutes")


## A living front: a seeded, well-watered patch creeps outward over wet ground, a few meters a minute.
func _lab_spread() -> void:
	var c := _dry_ash_spot()
	await begin([c])
	cast("wetland", c, 6.0)   # a permanent wet heart (ground water) for the meadow to spread from
	cast("rain", c, 22.0, 15.0)
	await run(8.0)
	cast("seed", c, 6.0)
	var radii := []
	for k in 5:
		await run(30.0)
		var s := await snap()
		var front := 0.0
		for ring in range(2, 40):
			if frac(s, "eco", disk(c, ring + 0.5, 60, ring - 0.5), 1, 0.4) > 0.5:
				front = ring
		radii.append(front)
		print("  t=%3ds: living front at %.0f m, moist at 20 m %.2f" % [30 * (k + 1), front, mean(s, "eco", disk(c, 20.5, 60, 19.5), 2)])
	var speed: float = (radii[4] - radii[0]) / 2.0
	check(speed >= 2.0 and speed <= 15.0, "a readable front: %.1f m per game minute" % speed)


## Rain-washed dead land far from life gathers drifting ash again, slowly.
func _lab_ash() -> void:
	var c := _dry_ash_spot()
	await begin([c])
	for k in 2:
		cast("rain", c, 20.0, 15.0)
		await run(15.0)
	var inner := disk(c, 10.0)
	var s0 := await snap()
	var a0 := mean(s0, "eco", inner, 0)
	print("  washed: ash %.2f moist %.2f" % [a0, mean(s0, "eco", inner, 2)])
	var a := a0
	for k in 4:
		await run(90.0)
		var s := await snap()
		a = mean(s, "eco", inner, 0)
		print("  t=%3ds: ash %.3f moist %.2f life %.2f" % [90 * (k + 1), a, mean(s, "eco", inner, 2), mean(s, "eco", inner, 1)])
	check(a > a0 + 0.003 and a < a0 + 0.12, "ash drifts back slowly over 6 minutes (%+.3f)" % (a - a0))


## Dev: where does life on washed dead land come from? Life, moisture, ash and marsh every 15 s after 2 rains.
func _lab_trace() -> void:
	var c := _dry_ash_spot()
	await begin([c])
	var inner := disk(c, 10.0)
	var names := ["water", "eco", "height", "velocity", "cover_f"]
	var s := await snap(names)
	print("  start: life mean %.3f max %.3f, moist %.2f, ash %.2f" % [mean(s, "eco", inner, 1), maxv(s, "eco", inner, 1), mean(s, "eco", inner, 2), mean(s, "eco", inner, 0)])
	for k in 2:
		cast("rain", c, 20.0, 15.0)
		await run(15.0)
	for k in 5:
		s = await snap(names)
		print("  +%2d s: life mean %.3f max %.3f, moist %.2f, ash %.2f, marsh max %.2f, roots max %.2f, water max %.3f" % [15 * k,
			mean(s, "eco", inner, 1), maxv(s, "eco", inner, 1), mean(s, "eco", inner, 2), mean(s, "eco", inner, 0),
			maxv(s, "cover_f", inner, 0), maxv(s, "cover_f", inner, 1), maxv(s, "water", inner)])
		await run(15.0)


## Fire: lava next to a dry grove and a wet grove. The dry one burns, the wet one holds, nothing beyond.
func _lab_fire() -> void:
	var dry := _dry_ash_spot()
	var wet := _dry_ash_spot(dry)
	await begin([dry, wet])
	cast("rain", wet, 20.0, 15.0)
	await run(16.0)
	for d: Vector3 in [dry, wet]:
		world.add_effect(WorldSim.Brush.LIFE, d, 14.0, 0.8, 0.4)
	await run(6.0)
	var s0 := await snap()
	var fires := [0]
	world.reacted.connect(func(ev: Array) -> void:
		for e: Dictionary in ev:
			if e.kind == &"fire":
				fires[0] += 1)
	var t := dry.cross(Vector3.UP).normalized()
	for d: Vector3 in [dry, wet]:
		var edge := d.rotated(t, 17.0 / data.radius)
		world.add_effect(WorldSim.Brush.LAVA, edge, 4.0, 0.15, 6.0)
	await run(40.0)
	var s := await snap()
	var burnt := []
	for d: Vector3 in [dry, wet]:
		var k := 0
		var n := 0
		for q in disk(d, 12.0):
			if at(s0, "eco", q, 1) > 0.4:
				n += 1
				if at(s, "eco", q, 1) < 0.15:
					k += 1
		burnt.append(float(k) / maxf(n, 1))
	print("  dry grove burnt %.0f%%, wet grove burnt %.0f%%, fire cells reported %d" % [100.0 * burnt[0], 100.0 * burnt[1], fires[0]])
	check(burnt[0] > 0.3, "fire spreads from lava into the dry grove (%.0f%%)" % (100.0 * burnt[0]))
	check(burnt[1] < 0.1, "the wet grove does not burn (%.0f%%)" % (100.0 * burnt[1]))
	check(fires[0] > 0, "the sim reports the fire")


## The generated terrain's closed hollows (no simulation): how many texels sit more than X below every texel
## two away, on land.
func _lab_pits() -> void:
	var counts := {0.3: 0, 1.0: 0, 2.0: 0, 4.0: 0}
	var land := 0
	for f in 6:
		var hs: PackedFloat32Array = data._heights[f]
		for y in range(2, N - 2, 2):
			for x in range(2, N - 2, 2):
				var h := hs[y * N + x]
				if h < 0.5:
					continue
				land += 1
				var m := INF
				for o: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 2), Vector2i(-2, -2), Vector2i(2, -2), Vector2i(-2, 2)]:
					m = minf(m, hs[(y + o.y) * N + x + o.x])
				for k: float in counts:
					if m - h > k:
						counts[k] += 1
	print("  land samples %d; pits deeper than 0.3 m: %d, 1 m: %d, 2 m: %d, 4 m: %d" % [land, counts[0.3], counts[1.0], counts[2.0], counts[4.0]])
