extends Node
## Living-vegetation harness. Starts the planet through main.tscn, fakes a living-world change on the
## CPU copy (life raised and ash washed off in a patch at the edge of the first oasis), refreshes the
## scatter and captures the growth over time; then lets the patch die and captures the withering.
## The world clock is driven by hand, so the captured ages are exact.
##
## Run from game/ (the Shot autoload must be active: frames are captured from its viewport):
##   godot --rendering-driver vulkan res://scenes/dev/growth_test.tscn -- \
##       --shot=the working notes --shot-size=960x540 \
##       [--ages=0,3,8,18,30,50] [--wither=2,5,9] [--frames=8] [--patch=22] [--alt=16] [--tilt=DEG] [--heading=DEG]
## Saves <shot>_grow_<age>.jpg and <shot>_wither_<age>.jpg (age = seconds after the change).
##   --bench   measure refresh timings instead (prints them and quits)

var main: Node3D
var data: PlanetData
var scatter: Scatter


func _ready() -> void:
	Shot.hold()  # never released: this script captures its own frames and quits
	for kv in [["view", "low"], ["clouds", "0"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	main.data.generated.connect(_on_generated, CONNECT_DEFERRED)


func _on_generated() -> void:
	data = main.data
	scatter = main.get_node("Scatter")
	scatter.clock_running = false
	main.sky.paused = true
	var spot := _pick_spot()
	if Shot.args.has("bench"):
		_bench(spot)
		get_tree().quit()
		return
	var cam: PlanetCamera = main.camera
	cam.look_from(spot, float(Shot.arg("alt", "16")), deg_to_rad(float(Shot.arg("heading", "25"))),
		float(Shot.arg("tilt", "0")))
	cam.snap()
	main.sky.set_local_hour(spot, float(Shot.arg("hour", "9.5")))
	await _run(spot)
	get_tree().quit()


## A point just outside the living core of the first oasis: low, flat, ashen land.
func _pick_spot() -> Vector3:
	var o := data.oases[0]
	var c := Vector3(o.x, o.y, o.z)
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_score := INF
	for ring in [1.0, 1.15, 1.3]:
		for i in 24:
			var a := i * TAU / 24.0
			var d := c.rotated((t * cos(a) + b * sin(a)).normalized(), o.w * ring)
			var h := data.height_at(d)
			if h < 1.5 or h > 14.0 or data.surface_at(d).g > 0.15:
				continue
			# Flat ground around it reads best from a low camera.
			var rough := 0.0
			for k in 8:
				var off := (t * cos(k * TAU / 8.0) + b * sin(k * TAU / 8.0)) * 18.0 / data.radius
				rough += absf(data.height_at((d + off).normalized()) - h)
			if rough < best_score:
				best_score = rough
				best = d
	print("growth_test: spot at height %.1f m, roughness %.1f" % [data.height_at(best), best_score])
	return best


## Fakes what Seed and rain would do: life rises and the ash washes off in a rough disc (a few
## overlapping blobs make a ragged edge). Returns the touched regions.
func bloom_patch(center: Vector3, radius: float, life: float) -> Array:
	var regions := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var t := center.cross(Vector3.UP).normalized()
	var b := center.cross(t)
	for i in 7:
		var off := Vector2.ZERO if i == 0 else Vector2.from_angle(rng.randf() * TAU) * radius * rng.randf_range(0.35, 0.7)
		var d := (center + (t * off.x + b * off.y) / data.radius).normalized()
		var r := radius if i == 0 else radius * rng.randf_range(0.4, 0.65)
		for reg in data.debug_set_surface(d, r, 1, life):
			regions[reg] = true
		data.debug_set_surface(d, r, 0, (1.0 - life) * 0.3)
	return regions.keys()


## The patch dies (drought, fire): life gone, ash back.
func blight_patch(center: Vector3, radius: float) -> Array:
	var regions := data.debug_set_surface(center, radius, 1, 0.0)
	data.debug_set_surface(center, radius, 0, 0.8)
	return regions


func _run(spot: Vector3) -> void:
	var base := String(Shot.arg("shot", "the working notes")).get_basename()
	var radius := float(Shot.arg("patch", "22"))
	await _frames(3)
	var t0 := scatter.time
	var regions := bloom_patch(spot, radius, 0.92)
	data.debug_upload_surface()
	var us := Time.get_ticks_usec()
	scatter.refresh_regions(regions, true)
	print("growth_test: refresh of %d regions: %.2f ms, %s" % [regions.size(), (Time.get_ticks_usec() - us) / 1000.0, scatter.stats])
	for age in _floats(String(Shot.arg("ages", "0,3,8,18,30,50"))):
		_advance_to(t0 + age)
		await _capture("%s_grow_%02d.jpg" % [base, int(age)])
	if Shot.arg("wither", "2,5,9") == "":
		return
	var t1 := scatter.time
	scatter.refresh_regions(blight_patch(spot, radius * 1.4), true)
	data.debug_upload_surface()
	for age in _floats(String(Shot.arg("wither", "2,5,9"))):
		_advance_to(t1 + age)
		await _capture("%s_wither_%02d.jpg" % [base, int(age)])


## Steps the world clock (and the scatter's due work: sustained births, withered removals).
func _advance_to(t: float) -> void:
	while scatter.time < t - 0.001:
		scatter.time = minf(scatter.time + 0.5, t)
		scatter.update(INF)
	print("growth_test: t+%.1f s, %d instances" % [scatter.time, scatter.instance_count()])


func _capture(path: String) -> void:
	await _frames(int(Shot.arg("frames", "8")))
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	img.save_jpg(abs_path, 0.9)
	print("growth_test: saved ", abs_path)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


static func _floats(csv: String) -> Array[float]:
	var out: Array[float] = []
	for v in csv.split(",", false):
		out.append(float(v))
	return out


# --- Timings -----------------------------------------------------------------------------------

func _bench(spot: Vector3) -> void:
	scatter.stats.clear()
	var around: Array = []
	var focus_region := PlanetData.region_of(spot)
	for key in _neighbour_regions(spot, 10):
		around.append(key)
	print("bench: %d instances after setup; 10 regions around %s" % [scatter.instance_count(), focus_region])
	print("bench: counts ", _counts())
	# Setup again, on CPU time.
	var again := Scatter.new()
	add_child(again)
	var cpu0 := _cpu_ns()
	again.setup(data)
	print("bench: setup %.0f ms cpu %s" % [(_cpu_ns() - cpu0) / 1e6, again.stats])
	again.queue_free()
	# Placement cost on its own: the candidates of one grass-covered tile placed again.
	_time_place()
	# 1. Nothing changed: the cell signatures match, nothing is evaluated.
	_time("refresh 10 unchanged regions", func(): scatter.refresh_regions(around, true))
	_time("refresh 10 unchanged regions again", func(): scatter.refresh_regions(around, true))
	# 2. A seed-sized patch (22 m) at the oasis edge.
	var r1 := bloom_patch(spot, 22.0, 0.92)
	_time("refresh after a 22 m bloom patch (%d regions)" % r1.size(), func(): scatter.refresh_regions(r1, true))
	# 3. Due work: sustained births, a few seconds later.
	scatter.time += 15.0
	_time("due work 15 s later", func(): scatter.update(INF))
	# 4. Life everywhere around: blobs over the 10 regions (worst case: every cell changes).
	var big := {}
	for key in around:
		var k: Vector3i = key
		var d := PlanetData.cube_dir(k.x, (k.y + 0.5) / PlanetData.REGIONS, (k.z + 0.5) / PlanetData.REGIONS).normalized()
		for reg in data.debug_set_surface(d, 90.0, 1, 0.6):
			big[reg] = true
		data.debug_set_surface(d, 90.0, 0, 0.1)
	var keys := big.keys()
	_time("refresh %d regions after life rose everywhere (worst case)" % keys.size(), func(): scatter.refresh_regions(keys, true))
	# 5. The same worst case, time-sliced at the default budget.
	for key in keys:
		var k: Vector3i = key
		var d := PlanetData.cube_dir(k.x, (k.y + 0.5) / PlanetData.REGIONS, (k.z + 0.5) / PlanetData.REGIONS).normalized()
		data.debug_set_surface(d, 90.0, 1, 0.95)
	scatter.refresh_regions(keys)
	var frames := 0
	var worst := 0
	var total := 0
	while not scatter.is_idle():
		var cpu := _cpu_ns()
		scatter.update(scatter.budget_ms)
		var dt := _cpu_ns() - cpu
		worst = maxi(worst, dt)
		total += dt
		frames += 1
	print("bench: same worst case again, sliced at %.1f ms: %d frames, worst frame %.2f ms cpu, total %.1f ms cpu" % [
		scatter.budget_ms, frames, worst / 1e6, total / 1e6])
	# 6. Cell averages (paid once per refreshed tile).
	var cpu := _cpu_ns()
	for key in around:
		scatter._tile_blocks(scatter._tiles[key])
	print("bench: tile averages %.3f ms cpu per tile" % ((_cpu_ns() - cpu) / 1e6 / around.size()))
	print("bench: %d instances, stats %s" % [scatter.instance_count(), scatter.stats])


func _time(label: String, f: Callable) -> void:
	scatter.stats.clear()
	var us := Time.get_ticks_usec()
	var cpu := _cpu_ns()
	f.call()
	print("bench: %s: %.2f ms wall, %.2f ms cpu %s" % [label, (Time.get_ticks_usec() - us) / 1000.0,
		(_cpu_ns() - cpu) / 1e6, scatter.stats])


## CPU time of this thread (ns, Linux): wall time is useless on a loaded machine.
static func _cpu_ns() -> int:
	var f := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ)
	return int(f.get_line().split(" ")[0]) if f else 0


## The `count` regions nearest to a direction (by their centres).
func _neighbour_regions(dir: Vector3, count: int) -> Array:
	var all: Array = []
	for face in 6:
		for ry in PlanetData.REGIONS:
			for rx in PlanetData.REGIONS:
				var d := PlanetData.cube_dir(face, (rx + 0.5) / PlanetData.REGIONS, (ry + 0.5) / PlanetData.REGIONS).normalized()
				all.append([d.angle_to(dir), Vector3i(face, rx, ry)])
	all.sort_custom(func(a, b): return a[0] < b[0])
	return all.slice(0, count).map(func(e): return e[1])


func _counts() -> Dictionary:
	var counts := {}
	for key in scatter._tiles:
		for slot in scatter._tiles[key].slots:
			if slot:
				counts[slot.kind.id] = counts.get(slot.kind.id, 0) + slot.count()
	return counts


func _time_place() -> void:
	for key in scatter._tiles:
		var tile = scatter._tiles[key]
		for slot in tile.slots:
			if slot == null or slot.kind.id != "bloom_grass" or slot.count() < 2000:
				continue
			var hgt: PackedFloat32Array = data._heights[tile.face]
			var cpu := _cpu_ns()
			var placed := 0
			for cell in Scatter.CELL_COUNT:
				for j in maxi(slot.cell_count[cell], 0):
					if not scatter._place(tile, slot, cell, j, hgt).is_empty():
						placed += 1
			print("bench: _place x%d: %.1f us cpu each" % [placed, (_cpu_ns() - cpu) / 1000.0 / maxi(placed, 1)])
			var best := 0
			var most := -1
			for i in slot.chunks.size():
				if slot.chunks[i] and slot.chunks[i].cand.size() > most:
					best = i
					most = slot.chunks[i].cand.size()
			var ch = slot.chunks[best]
			cpu = _cpu_ns()
			scatter._flush(tile, slot, best)
			print("bench: flush of a chunk of %d instances: %.2f ms cpu" % [ch.cand.size(), (_cpu_ns() - cpu) / 1e6])
			return
