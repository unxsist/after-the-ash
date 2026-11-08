extends Node3D
## Village harness. Loads the real planet through main.tscn, builds the Bloom village at the first
## oasis and captures views of it; or (--kit) shows the building kit on a patch of ground at
## (0, 400, 0) without the planet (fast, for modelling and materials).
##
## Run from game/ (the Shot autoload must be active: frames are captured from its viewport):
##   XDG_DATA_HOME=/tmp/xdg-village godot --rendering-driver vulkan --fixed-fps 4 \
##       res://scenes/dev/village_test.tscn -- --shot=the working notes \
##       --shot-size=1280x720 [--views=overview,street,fire] [--hours=9,18.2,22] [--radius=60] [--frames=6]
## Saves <shot>_<view>_<hour>.jpg for every view and hour.
##   --view=V --hour=H   a single view / hour (same as --views / --hours with one entry)
##   views: game, game-far (Main's camera at its village presets: what the player sees), high (150 m),
##          overview (118 m), low (62 m), close (34 m), street, fire (eye level)
##   --kit [--hour=H]    the kit gallery (one image: <shot>_kit_<hour>.jpg)
##   --cpu               the real village on the real ground without the planet renderer: heights and
##                       life from the world cache (user://world_cache/, written by a normal run), a
##                       plain terrain patch, no wild scatter, Main's camera presets (game, game-far,
##                       game-plaza) and eye-level (fire). Light enough to run outside the render lock.
##   --kit-focus=ID      frame one kit asset up close

var main: Node3D
var data: PlanetData
var village: Village
var cam: Camera3D


func _ready() -> void:
	Shot.hold()  # never released: this script captures its own frames and quits
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.near = 0.1
	cam.far = 12000.0
	add_child(cam)
	if Shot.args.has("check"):
		# Compile check (headless, no planet): every village script and shader parses.
		for s in [Village, VillageKit, VillageLife, VillageGround]:
			print("village_test: ", (s as Script).resource_path, " ok")
		print("village_test: kit materials ", VillageKit.get_kit().materials.size())
		get_tree().quit()
		return
	if Shot.args.has("kit"):
		_kit_gallery()
		return
	if Shot.args.has("cpu"):
		_cpu_village()
		return
	for kv in [["view", "overview"], ["clouds", "0"]]:
		if not Shot.args.has(kv[0]):
			Shot.args[kv[0]] = kv[1]
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	main.data.generated.connect(_on_generated, CONNECT_DEFERRED)


func _on_generated() -> void:
	data = main.data
	var scatter: Scatter = main.get_node_or_null("Scatter")
	main.sky.paused = true
	if Shot.args.has("probe"):
		_probe()
		_exit()
		return
	var o := data.oases[0]
	if main.get("village") is Village:
		# Main builds the village (and the heroine) at the first oasis, like the real game.
		village = main.village
	else:
		village = Village.new()
		village.name = "Village"
		add_child(village)
		village.build(data, Vector3(o.x, o.y, o.z), float(Shot.arg("radius", "60")), scatter)
	print("village_test: scatter instances within 45 m of the heart: %d" % _trees_near(scatter, village.center, 45.0))
	_report()
	if Shot.args.has("layout-only"):
		_exit()
		return
	cam.make_current()
	if not Shot.args.has("ui"):
		_hide_ui.call_deferred()
	var views := String(Shot.arg("views", Shot.arg("view", "overview"))).split(",", false)
	var hours := String(Shot.arg("hours", Shot.arg("hour", "18.2"))).split(",", false)
	var base := String(Shot.arg("shot", "the working notes")).get_basename()
	for h in hours:
		for v in views:
			_set_view(v, float(h))
			await _capture("%s_%s_%s.jpg" % [base, v, h.replace(".", "")])
	_exit()


func _report() -> void:
	var counts := {}
	for p in village.pois:
		var k: String = TribeDefs.Poi.keys()[p.type]
		counts[k] = counts.get(k, 0) + 1
	var ids := {}
	for b in village.buildings:
		ids[b.id] = ids.get(b.id, 0) + 1
	print("village_test: pois ", counts)
	print("village_test: buildings ", ids)
	# Sanity: everything sits on the walking surface (terrain or its platform), sunk in a little.
	var worst := 0.0
	for b in village.buildings:
		var gh: float = data.radius + village.ground_h(b.local)
		var d: float = (b.pos as Vector3).length() - gh
		worst = maxf(worst, absf(d))
		if d > 0.05 or d < -0.6:
			print("village_test: %s sits %.2f m off the ground" % [b.id, d])
	print("village_test: worst base offset %.2f m" % worst)
	_census()
	if Shot.args.has("prop-check"):
		_prop_check(String(Shot.arg("prop-check", "pots_b,basket_tall,stool")).split(",", false))


## Props (send-back, decision 6): every placement of the given ids against every other placed thing.
## Each asset's footprint is its mesh's bounds on the ground (x, z), turned by its basis and shrunk 8% (the
## meshes are rounded); homes and halls are a circle of their wall; lanes are their polylines at half width.
func _prop_check(ids: PackedStringArray) -> void:
	prop_check(village, ids)


## (props wave 2b) Also used by village_grow_test on the grown village. Batched props are in `village.buildings` too (one
## record per placement), so they're checked like the rest. Besides things and lanes it now tests doors (a corridor 1 m wide
## from the threshold 1.1 m out; a mat may lie there), platform edges (a footprint half on, half off a terrace) and the
## places people stand (POIs, within 0.3 m). Returns {placements, overlapping}.
static func prop_check(village: Village, ids: PackedStringArray) -> Dictionary:
	var kit := VillageKit.get_kit()
	var doors := []  # [door, out] in the local plane
	for b in village.buildings:
		for d in kit.info(b.id).get("doors", []):
			doors.append([village.local_of((b.pos as Vector3) + (b.basis as Basis) * Village._v3(d.pos)),
				village._flat((b.basis as Basis) * Village._v3(d.out))])
	var stands := PackedVector2Array()
	var stand_kind := []
	for p in village.pois:
		if p.type == TribeDefs.Poi.SITE:
			continue  # (builders' spots: a home's yard is dressed when its building is done)
		stands.append(village.local_of(p.pos))
		stand_kind.append(TribeDefs.Poi.keys()[p.type])
	var polys := []
	for b in village.buildings:
		var m: Mesh = kit.mesh(b.id)
		var info: Dictionary = kit.info(b.id)
		var big := float(info.get("radius", 0.0)) >= 2.0
		var poly := PackedVector2Array()
		if m != null and not big:
			var bb := m.get_aabb()
			var c := bb.get_center()
			for s: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				var lp := Vector3(c.x + s.x * bb.size.x * 0.46, 0.0, c.z + s.y * bb.size.z * 0.46)
				poly.append(village.local_of((b.pos as Vector3) + (b.basis as Basis) * lp))
		polys.append({id = b.id, local = b.local, poly = poly, r = float((info.get("wall", [float(info.get("radius", 1.0)) * 0.8]) as Array)[0]) if big else 0.0})
	var counts := {}
	var bad := {}
	for i in polys.size():
		var a: Dictionary = polys[i]
		if not (String(a.id) in ids):
			continue
		counts[a.id] = counts.get(a.id, 0) + 1
		var hits := []
		for j in polys.size():
			if i == j:
				continue
			var o: Dictionary = polys[j]
			if (a.local as Vector2).distance_to(o.local) > 12.0:
				continue
			var hit := false
			if o.r > 0.0:
				# (into a home's wall by more than 12 cm: the walls lean in and props stand against them by design)
				var deepest := 0.0
				for q: Vector2 in a.poly:
					deepest = maxf(deepest, o.r - q.distance_to(o.local))
				hit = deepest > 0.12
				if hit:
					o = o.duplicate()
					o.id = "%s by %.2f m" % [o.id, deepest]
			elif not (o.poly as PackedVector2Array).is_empty():
				hit = not Geometry2D.intersect_polygons(a.poly, o.poly).is_empty()
			if hit:
				hits.append(o.id)
		for k in village._path_local.size():
			var pts: Array = village._path_local[k]
			var hw := float(village._path_widths[k]) * 0.5
			var on_lane := false
			for q: Vector2 in [a.local as Vector2] + Array(a.poly):
				for n in pts.size() - 1:
					on_lane = on_lane or Geometry2D.get_closest_point_to_segment(q, pts[n], pts[n + 1]).distance_to(q) < hw
			if on_lane and not (String(a.id) == "mats" and doors.any(func(dd: Array) -> bool: return (dd[0] as Vector2).distance_to(a.local) < 1.3)):
				hits.append("lane%d" % k)  # (a mat on the doorstep, where the lane ends, is fine)
		var near := (a.poly as PackedVector2Array).duplicate()
		near.append(a.local)
		if String(a.id) != "mats":
			for dd: Array in doors:
				var dp: Vector2 = dd[0]
				var dout: Vector2 = dd[1]
				if dp.distance_to(a.local) > 4.0:
					continue
				var side := dout.orthogonal()
				var corridor := PackedVector2Array([dp - dout * 0.2 - side * 0.5, dp - dout * 0.2 + side * 0.5,
					dp + dout * 1.1 + side * 0.5, dp + dout * 1.1 - side * 0.5])
				if not Geometry2D.intersect_polygons(a.poly, corridor).is_empty():
					hits.append("door")
		for t: Dictionary in village._terraces:
			if (t.center as Vector2).distance_to(a.local) > float(t.reach) + 2.0:
				continue
			var inside := 0
			for q: Vector2 in a.poly:
				inside += 1 if Village._inside(t.outline, q) else 0
			if inside > 0 and inside < (a.poly as PackedVector2Array).size():
				hits.append("terrace edge")
		for si in (stands.size() if String(a.id) != "mats" else 0):  # (people may stand on a mat)
			var s := stands[si]
			if s.distance_to(a.local) < 2.5 and (Geometry2D.is_point_in_polygon(s, a.poly) or _poly_dist(a.poly, s) < 0.3):
				hits.append("poi " + String(stand_kind[si]))
				break
		if not hits.is_empty():
			bad[a.id] = bad.get(a.id, 0) + 1
			print("village_test: prop-check %s at (%.1f, %.1f) overlaps %s" % [a.id, a.local.x, a.local.y, hits])
	var total := 0
	for k in bad:
		total += int(bad[k])
	print("village_test: prop-check placements ", counts, " overlapping ", bad, " (", total, " in all)")
	return {placements = counts, overlapping = bad}


static func _poly_dist(poly: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for n in poly.size():
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, poly[n], poly[(n + 1) % poly.size()]).distance_to(p))
	return best


## Triangles and draw surfaces the village adds (MultiMeshes count instances x mesh), by kind.
func _census() -> void:
	var by := {}
	var total := 0
	var surfaces := 0
	var instances := 0
	for n in village.find_children("*", "GeometryInstance3D", true, false):
		var mesh: Mesh = null
		var count := 1
		var key := String(n.name).get_slice("_", 0)
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
			key = String(n.name).rsplit("_", true, 1)[0]
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
			count = (n as MultiMeshInstance3D).multimesh.instance_count
			key = String(n.name)
			instances += count
		if mesh == null:
			continue
		var tris := 0
		for i in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(i)
			# (M8 world: a mesh without indices has null here)
			if arr[Mesh.ARRAY_INDEX] == null:
				print("village_test: census: no indices in %s surface %d, %d vertices" % [n.name, i, (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()])
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			tris += (idx.size() if idx.size() > 0 else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		surfaces += mesh.get_surface_count()
		by[key] = by.get(key, 0) + tris * count
		total += tris * count
	var keys := by.keys()
	keys.sort_custom(func(a, b) -> bool: return by[a] > by[b])
	var top := []
	for k in keys.slice(0, 14):
		top.append("%s %dk" % [k, by[k] / 1000])
	print("village_test: census %d k triangles, %d draw surfaces, %d multimesh instances; %s" % [total / 1000,
		surfaces, instances, ", ".join(top)])


## Camera for a named view at local hour `h`.
func _set_view(view: String, h: float) -> void:
	var c := village.center
	var up := c
	var heart := c * (data.radius + data.height_at(c))
	main.sky.set_local_hour(c, h)
	village.set_hour(h)
	village.life.snap()
	var heading := deg_to_rad(float(Shot.arg("heading", "30")))
	var north := (Vector3.UP - up * up.y).normalized().rotated(up, heading)
	match view:
		"game", "game-far", "game-plaza":
			# What the player sees: Main's own camera at its `village` / `village-far` / `plaza` presets,
			# framing the village heart with the default heading (as `main.tscn -- --view=...` does).
			var views: Dictionary = (main.get_script() as GDScript).get_script_constant_map().get("VIEWS", {})
			var key: String = {"game": "village", "game-far": "village-far", "game-plaza": "plaza"}[view]
			var preset: Array = views.get(key, [48.0, 6.0])
			main.sky.set_local_hour(c, h)
			main.camera.look_from(c, preset[0], deg_to_rad(float(Shot.arg("heading", "25"))), preset[1])
			main.camera.snap()
			main.camera.make_current()
			return
		"overview", "high", "low", "close":
			# God-camera views: three-quarter from ~120 m like the concept, steep from 150 m, 60 m, 34 m.
			var preset: Array = {"overview": [118.0, 42.0], "high": [150.0, 60.0], "low": [62.0, 36.0],
				"close": [34.0, 30.0]}[view]
			var dist := float(Shot.arg("dist", str(preset[0])))
			var elev := deg_to_rad(float(Shot.arg("elev", str(preset[1]))))
			var eye := heart - north * cos(elev) * dist + up * sin(elev) * dist
			var target := heart + north * (4.0 if dist > 100.0 else 1.0)
			cam.fov = 45.0
			cam.look_at_from_position(eye, target, up)
			cam.make_current()
			main.camera.look_from(c, dist, heading)
		"street":
			# Eye level on the way in, looking at the fire across the village.
			var from := _street_spot(12.5)
			var eye := from * (data.radius + village.ground_h(village.local_of(from))) + from * 2.1
			cam.fov = 55.0
			cam.look_at_from_position(eye, heart + up * 1.6, from)
			cam.make_current()
			main.camera.look_from(c, 14.0, heading)
		"fire":
			var from := _street_spot(5.6)
			var eye := from * (data.radius + village.ground_h(village.local_of(from))) + from * 1.7
			cam.fov = 50.0
			cam.look_at_from_position(eye, heart + up * 0.5, from)
			cam.make_current()
			main.camera.look_from(c, 8.0, heading)
		_:
			push_warning("unknown view " + view)
	main.camera.snap()


## A ground direction `dist` metres from the heart with a clear line of sight to it (no buildings
## near the line), preferring the camera heading.
func _street_spot(dist: float) -> Vector3:
	var best := village.dir_at(Vector2(dist, 0))
	var best_score := INF
	var pref := deg_to_rad(float(Shot.arg("street-angle", "-1000")))
	for k in 48:
		var a := TAU * k / 48.0
		var p := Vector2(cos(a), sin(a)) * dist
		var score := 0.0
		for b in village.buildings:
			var bl: Vector2 = b.local
			if bl.length() < 0.5:
				continue
			var r: float = b.radius
			# distance from the building to the segment heart..p
			var t := clampf(bl.dot(p) / p.length_squared(), 0.0, 1.0)
			var dd := bl.distance_to(p * t)
			if dd < r + 0.8:
				score += (r + 0.8 - dd) * (2.0 if t > 0.3 else 0.5)
		if pref > -100.0:
			score += absf(angle_difference(a, pref)) * 0.5
		if score < best_score:
			best_score = score
			best = village.dir_at(p)
	return best


func _capture(path: String) -> void:
	for i in int(Shot.arg("frames", "6")):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = Shot._vp.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path("res://").path_join("..").path_join(path).simplify_path()
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	img.save_jpg(abs_path, 0.9)
	print("village_test: saved ", abs_path)


# --- Kit gallery (no planet) -------------------------------------------------------------------

const R := 400.0
const KIT_ROWS := [
	["hall", "hut_large", "hut_medium", "hut_small"],
	["hut_double", "hut_annex", "hut_porch", "storehouse"],
	["shrine", "fire_ring", "bench", "well", "totem_round", "totem_plank", "lookout_tower"],
	["granary", "drying_shelter", "potter_yard", "weaver_shed", "woodpile", "chopping_block", "drying_rack"],
	["fence", "fence_gate", "fence_low", "fence_low_gate", "lantern_post", "carved_post", "canopy", "screen"],
	["pots_a", "pots_b", "pots_c", "pot_tall", "ladder", "tools", "mats", "planter_log", "trough", "path_edge"],
	["crop_grain", "crop_bean", "crop_squash", "crop_chard", "basket", "basket_tall", "jar", "jar_small", "stool",
		"meadow_grass", "meadow_daisy", "meadow_buttercup", "meadow_lupin"],
	# (M8 world: what the village grows: totems, building sites and a home's stages)
	["totem_prayer", "totem_build", "site_poles", "site_thatch", "site_fire", "site_scaffold", "site_stake", "field_tools",
		"hearth_small"],
	["hut_medium_s0", "hut_medium_s1", "hut_medium_s2", "hut_medium_s3"],
]


func _surface(x: float, z: float) -> Vector3:
	return Vector3(x, R, z).normalized() * R


func _upright(pos: Vector3, yaw: float) -> Transform3D:
	var up := pos.normalized()
	var fwd := up.cross(Vector3.RIGHT).normalized()
	var b := Basis(up.cross(fwd), up, -fwd).orthonormalized().rotated(up, yaw)
	return Transform3D(b, pos)


var _row_z: Array[Vector2] = []


func _kit_gallery() -> void:
	var h := float(Shot.arg("hour", "15"))
	_kit_sky(h)
	var kit := VillageKit.get_kit()
	var life := VillageLife.new()
	life.kit = kit
	add_child(life)
	LoadingScreen.call("_hide")  # (M8 world: the loading art covered the shot)
	var focus := String(Shot.arg("kit-focus", ""))
	var z := -26.0
	var placed := {}
	for row in KIT_ROWS:
		var widths: Array = row.map(func(id): return float(kit.info(id).get("radius", 1.0)) * 2.0 + 1.2)
		var total: float = widths.reduce(func(a, b): return a + b, 0.0)
		var x := -total * 0.5
		var depth: float = widths.max()
		_row_z.append(Vector2(z, z + depth))
		z += depth * 0.5
		for i in row.size():
			var id: String = row[i]
			x += widths[i] * 0.5
			var mi := MeshInstance3D.new()
			mi.mesh = kit.mesh(id)
			add_child(mi)
			# Fronts (Godot -Z) face the camera at +Z: turn 180 degrees.
			mi.global_transform = _upright(_surface(x, z), PI)
			placed[id] = mi.global_transform
			if id == "fire_ring":
				life.add_fire(mi.global_position + mi.global_basis.y * 0.05, mi.global_basis.y)
			if kit.info(id).has("chimney"):
				life.add_chimney(mi.global_transform * VillageTestUtil.v3(kit.info(id).chimney), mi.global_basis.y)
			x += widths[i] * 0.5
		z += depth * 0.5 + 1.0
	life.set_hour(h)
	life.snap()
	cam.make_current()
	if placed.has(focus):
		var xf: Transform3D = placed[focus]
		var info := kit.info(focus)
		var size := maxf(float(info.get("height", 2.0)), float(info.get("radius", 1.0)) * 2.0)
		var d := size * 1.3 + 1.5
		cam.look_at_from_position(xf.origin + Vector3(d * 0.45, size * 0.45 + d * 0.25, d),
			xf.origin + Vector3(0, size * 0.35, 0), Vector3.UP)
	elif Shot.args.has("kit-rows"):
		# Frame a range of rows: --kit-rows=FIRST,LAST (z extent recorded while laying them out).
		var rr := String(Shot.arg("kit-rows", "0,1")).split(",")
		var z0: float = _row_z[int(rr[0])].x
		var z1: float = _row_z[int(rr[1])].y
		var w := maxf(z1 - z0, 12.0)
		cam.fov = 50.0
		cam.look_at_from_position(_surface(0, z1 + w * 0.55) + Vector3.UP * w * 0.6,
			_surface(0, (z0 + z1) * 0.5) + Vector3.UP * 0.8, Vector3.UP)
	else:
		cam.fov = 55.0
		cam.look_at_from_position(_surface(0, 26) + Vector3.UP * 13.0, _surface(0, -6) + Vector3.UP * 1.0, Vector3.UP)
	var base := String(Shot.arg("shot", "the working notes")).get_basename()
	var tag := ("_" + focus) if focus != "" else (("_rows" + String(Shot.arg("kit-rows", "")).replace(",", "-")) if Shot.args.has("kit-rows") else "")
	await _capture("%s_kit%s_%s.jpg" % [base, tag, String(Shot.arg("hour", "15")).replace(".", "")])
	_exit()


# --- The village without the planet renderer -------------------------------------------------

func _cpu_village() -> void:
	data = PlanetData.new()
	var dir := DirAccess.open("user://world_cache/")
	var newest := ""
	var newest_t := 0
	if dir:
		for f in dir.get_files():
			var t := FileAccess.get_modified_time("user://world_cache/" + f)
			if f.ends_with(".bin") and t > newest_t:
				newest_t = t
				newest = f
	if newest == "":
		push_error("village_test --cpu: no world cache; run a normal render once")
		_exit()
		return
	var file := FileAccess.open_compressed("user://world_cache/" + newest, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	for v in file.get_var():
		data.oases.append(v)
	for face in 6:
		data._heights.append(file.get_var())
		data._surface.append(file.get_var())
	print("village_test: world from ", newest)
	var o := data.oases[0]
	village = Village.new()
	village.name = "Village"
	add_child(village)
	village.build(data, Vector3(o.x, o.y, o.z), float(Shot.arg("radius", "60")), null)
	_report()
	if Shot.args.has("layout-only"):
		_exit()
		return
	_cpu_ground(village.center, 150.0)
	var pc := PlanetCamera.new()
	pc.data = data
	add_child(pc)
	main = null
	var views := String(Shot.arg("views", Shot.arg("view", "game"))).split(",", false)
	var hours := String(Shot.arg("hours", Shot.arg("hour", "10"))).split(",", false)
	var base := String(Shot.arg("shot", "the working notes")).get_basename()
	var sky_nodes: Array[Node] = []
	for h in hours:
		for n in sky_nodes:
			n.queue_free()
		sky_nodes = _kit_sky(float(h), village.center, false)
		village.set_hour(float(h))
		village.life.snap()
		for v in views:
			var presets := {"game": [42.0, -22.0], "game-far": [95.0, -14.0], "game-plaza": [16.0, -42.0]}
			if presets.has(v):
				pc.look_from(village.center, presets[v][0], deg_to_rad(float(Shot.arg("heading", "25"))), presets[v][1])
				pc.snap()
				pc.make_current()
			elif v == "yard":
				# Eye level in front of a home (--yard=N picks the Nth): its yard, fence, pots, door.
				var homes := village.buildings.filter(func(b: Dictionary) -> bool: return b.id in Village.KIT_HUTS)
				var rec: Dictionary = homes[int(Shot.arg("yard", "0")) % homes.size()]
				var d0: Dictionary = village.kit.info(rec.id).doors[0]
				var door: Vector3 = (rec.pos as Vector3) + (rec.basis as Basis) * Vector3(d0.pos[0], d0.pos[1], d0.pos[2])
				var out: Vector3 = (rec.basis as Basis) * Vector3(d0.out[0], d0.out[1], d0.out[2])
				var up := door.normalized()
				var side := out.cross(up).normalized()
				var eye := door + out * 7.5 + side * 2.5 + up * 2.0
				cam.fov = 55.0
				cam.look_at_from_position(eye, door + up * 1.2, up)
				cam.make_current()
			else:
				var c := village.center
				var heart := c * (data.radius + data.height_at(c))
				var from := _street_spot(5.6 if v == "fire" else 12.5)
				var eye := from * (data.radius + village.ground_h(village.local_of(from))) + from * (1.7 if v == "fire" else 2.1)
				cam.fov = 50.0 if v == "fire" else 55.0
				cam.look_at_from_position(eye, heart + c * (0.5 if v == "fire" else 1.6), from)
				cam.make_current()
			await _capture("%s_%s_%s.jpg" % [base, v, h.replace(".", "")])
	_exit()


## A plain terrain patch round the village (green where the land lives, ash elsewhere) and the sea.
func _cpu_ground(c: Vector3, size: float) -> void:
	var t := c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	var b := c.cross(t)
	var n := 150
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var origin := c * data.radius
	for j in n + 1:
		for i in n + 1:
			var p := Vector2(i, j) / n * size - Vector2(size, size) * 0.5
			var d := (c + (t * p.x + b * p.y) / data.radius).normalized()
			var h := data.height_at(d)
			var s := data.surface_at(d)
			var green := Color(0.2, 0.3, 0.1).lerp(Color(0.25, 0.33, 0.12), s.b)
			var ash := Color(0.42, 0.4, 0.38)
			var col := ash.lerp(green, smoothstep(0.2, 0.5, s.g))
			if h < 0.6:
				col = Color(0.55, 0.5, 0.4)
			st.set_color(col)
			st.set_normal(d)
			st.add_vertex(d * (data.radius + h - 0.2) - origin)  # (under the village's own meadow)
	for j in n:
		for i in n:
			var k := j * (n + 1) + i
			st.add_index(k); st.add_index(k + n + 1); st.add_index(k + 1)
			st.add_index(k + 1); st.add_index(k + n + 1); st.add_index(k + n + 2)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mi.material_override = mat
	add_child(mi)
	mi.global_position = origin
	var sea := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = data.radius
	sm.height = data.radius * 2.0
	sm.radial_segments = 256
	sm.rings = 128
	sea.mesh = sm
	var wm := StandardMaterial3D.new()
	wm.albedo_color = Color(0.05, 0.16, 0.22)
	wm.roughness = 0.15
	sea.material_override = wm
	add_child(sea)


func _kit_sky(h: float, up := Vector3.UP, ground := true) -> Array[Node]:
	# The sun's elevation from the hour (equinox-like arc); azimuth swings east to west.
	var e := sin((h - 6.0) / 12.0 * PI) * 62.0
	var az := lerpf(-100.0, -260.0, (h - 6.0) / 12.0)
	# (directions in the local frame of `up`: the gallery stands at the top of its sphere, the village
	# wherever its oasis is)
	var frame := Basis.IDENTITY
	if not up.is_equal_approx(Vector3.UP):
		var ax := up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
		frame = Basis(ax, up, ax.cross(up)).orthonormalized()
	var sun_dir := frame * _dir(Vector2(e, az))
	var moon_dir := frame * _dir(Vector2(40.0, 20.0))
	var made: Array[Node] = []
	RenderingServer.global_shader_parameter_set("sun_direction", sun_dir)
	RenderingServer.global_shader_parameter_set("moon_direction", moon_dir)
	RenderingServer.global_shader_parameter_set("wind", Vector3(1.0, 0.0, 0.3))
	SpellFx.wind = Vector3(1.0, 0.0, 0.3)
	var warm := 1.0 - smoothstep(4.0, 25.0, e)
	var sun_col := Color(1.0, 0.96, 0.9).lerp(Color(1.0, 0.58, 0.32), warm)
	RenderingServer.global_shader_parameter_set("sun_color", sun_col)
	var sun := DirectionalLight3D.new()
	made.append(sun)
	sun.basis = Basis.looking_at(-sun_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = sun_col
	sun.light_energy = 1.3 * smoothstep(-3.0, 8.0, e)
	sun.visible = e > -2.0
	sun.shadow_enabled = true
	sun.shadow_blur = 1.2
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)
	var moon := DirectionalLight3D.new()
	made.append(moon)
	moon.basis = Basis.looking_at(-moon_dir, Vector3.UP if absf(moon_dir.y) < 0.99 else Vector3.FORWARD)
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.light_energy = 0.14
	moon.visible = e < 0.0
	add_child(moon)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.36, 0.47, 0.62).lerp(Color(0.02, 0.03, 0.06), smoothstep(5.0, -8.0, e))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.02, 0.025, 0.035)
	env.ambient_light_energy = 0.15
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = lerpf(0.9, 2.0, smoothstep(5.0, -8.0, e))
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.ssao_enabled = true
	env.ssao_radius = 1.5
	env.ssao_intensity = 1.4
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	made.append(we)
	if not ground:
		return made
	# Ground: a big sphere with the moss texture.
	var mesh := SphereMesh.new()
	mesh.radius = R
	mesh.height = R * 2.0
	mesh.radial_segments = 256
	mesh.rings = 128
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/village/village.gdshader")
	mat.set_shader_parameter("albedo_tex", load("res://assets/textures/vegetation/moss_surface.png"))
	mat.set_shader_parameter("triplanar", 0.5)
	mat.set_shader_parameter("tint", Color(0.8, 0.85, 0.7))
	mi.material_override = mat
	add_child(mi)
	return made


func _dir(elev_azi: Vector2) -> Vector3:
	var e := deg_to_rad(elev_azi.x)
	var a := deg_to_rad(elev_azi.y)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


class VillageTestUtil:
	static func v3(a) -> Vector3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))


## Hides the game UI (spell bar) in the shot viewport.
func _hide_ui() -> void:
	for c in Shot.ui_parent().get_children():
		if c is CanvasLayer:
			c.visible = false


## Prints a map of the ground around the first oasis: height (m) and slope class per 4 m cell.
func _probe() -> void:
	var o := data.oases[0]
	var c := Vector3(o.x, o.y, o.z)
	var v := Village.new()
	v.data = data
	v.center = c
	v._t = c.cross(Vector3.UP if absf(c.y) < 0.95 else Vector3.RIGHT).normalized()
	v._b = c.cross(v._t)
	print("probe: oasis radius %.0f m, centre height %.1f" % [o.w * data.radius, data.height_at(c)])
	var step := 4.0
	for j in range(-18, 19):
		var row := ""
		for i in range(-18, 19):
			var p := Vector2(i, -j) * step
			var h := v.height(p)
			var span := v._ground_span(p, 3.5)
			var life := data.surface_at(v.dir_at(p)).g
			var ch := "~" if h < 0.7 else ("#" if span.x > 1.6 else ("+" if span.x > 0.95 else ("." if life < 0.3 else "o")))
			row += ch
		print("probe: ", row, "   ", "%.0f" % v.height(Vector2(0, -j) * step))
	v.free()


## Live scatter instances (all kinds, not withering) within `r` metres of a direction, from the
## MultiMesh buffers; prints the kinds found.
func _trees_near(scatter: Scatter, dir: Vector3, r: float) -> int:
	if scatter == null:
		return -1
	var n := 0
	var kinds := {}
	for mmi in scatter.find_children("*", "MultiMeshInstance3D", true, false):
		var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
		if mm == null:
			continue
		var xf0: Transform3D = (mmi as Node3D).global_transform
		for i in mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count:
			var p: Vector3 = xf0 * mm.get_instance_transform(i).origin
			if p.normalized().angle_to(dir) * data.radius < r:
				if mm.use_custom_data and mm.get_instance_custom_data(i).a > 0.0:
					continue  # withering
				n += 1
				kinds[mmi.name] = kinds.get(mmi.name, 0) + 1
	if n > 0:
		print("village_test: live wild plants near the heart: ", kinds)
	return n


## Quits at once: a normal quit of the planet scene on lavapipe can hang for a long time (once for
## 36 minutes while holding the machine's render lock), like Shot's hard exit.
func _exit() -> void:
	if Shot.args.has("clean-quit"):
		get_tree().quit()
		return
	OS.kill(OS.get_process_id())
