extends Node
## Dev (`--perf-views=SPEC`, Milestone 7 light): several screenshots from one run of main.tscn, so the
## planet loads once instead of once per picture (a load takes minutes on lavapipe).
##   SPEC         comma-separated shots: `view@hour[:quality][:frames][:tag+tag]`, for example
##                `village@6.4:2,village@22.5:2,village-far@17.6:3:20,low@11:2:40:rain+winter`
##                (quality -1 or left out = unchanged). M8: tags are rain (a storm over the view), winter, spring
##                and autumn (the season; summer is the default), wide (heading +180).
##   --views-out=DIR     where the pictures go (relative paths: the repo root), as <prefix>_<view>_<hour>_q<q>.png
##   --views-prefix=P    file name prefix (default "view")
##   --views-clean       M8: hide the HUD and save 95% JPGs instead of PNGs (the before and after pairs)
## Needs --shot=ANY (it only makes the offscreen viewport; this script saves the pictures and quits) and
## --timescale=0 (the hour holds still while the frames render). It kills itself after --views-timeout
## seconds (default 1800) whatever happens.

const VIEWS := {
	"orbit": [1900.0, 0.0],
	"high": [520.0, 0.0],
	"mid": [170.0, 0.0],
	"low": [55.0, 6.0],
	"ground": [14.0, 10.0],
	"close": [5.0, 12.0],
	"eye": [2.6, 14.0],
	"ash-eye": [2.6, 10.0],
	"ash-close": [7.0, -25.0],
	"ash-low": [30.0, -8.0],
	"shore": [9.0, -12.0],
	"shore-low": [28.0, -16.0],
	"cliff": [24.0, 4.0],
	"village": [42.0, -22.0],
	"plaza": [16.0, -42.0],
	"site": [30.0, -14.0],
	"village-far": [95.0, -14.0],
}

var main: Node
var _rain: Array = []
var _no_aura := false
var _still_wind := false
var _flutter_saved := {}
var _aim_r := 0.0


func _process(_d: float) -> void:
	if _still_wind:
		RenderingServer.global_shader_parameter_set("wind", Vector3.ZERO)  # (TimeOfDay rewrites it every frame)
	# (Weather rewrites the natural storms every frame.)
	if main.get("atmosphere"):
		main.get("atmosphere").natural_storms = _rain
	var hero: Node3D = main.get("heroine")
	if hero and hero.get("_aura"):
		(hero.get("_aura") as Decal).visible = not _no_aura


func _ready() -> void:
	process_priority = 100000
	Shot.hold()
	# Watchdog: a harness that hangs holds the heavy-job lock for everyone (--views-timeout, seconds).
	get_tree().create_timer(float(Shot.arg("views-timeout", "1800")), true, false, true).timeout.connect(func() -> void:
		push_error("perf-views: timed out")
		OS.kill(OS.get_process_id()))
	_run()


func _run() -> void:
	while main.get("caster") == null or main.get("camera") == null:
		await get_tree().process_frame
	var tribe: Node = main.get("tribe")
	while tribe != null and tribe.get("crowd") == null:
		await get_tree().process_frame
	await _frames(4)
	var clean := Shot.args.has("views-clean")
	var vp := Shot.ui_parent() as SubViewport
	var out := String(Shot.arg("views-out", "build/views"))
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join("..").path_join(out).simplify_path()
	DirAccess.make_dir_recursive_absolute(out)
	var prefix := String(Shot.arg("views-prefix", "view"))
	var camera: PlanetCamera = main.get("camera")
	var sky: TimeOfDay = main.get("sky")
	var atmo: AtmosphereEffect = main.get("atmosphere")
	var base_season: float = sky.season
	if clean and main.get("village"):
		var ids := {}
		for rec: Dictionary in main.get("village").get("buildings"):
			ids[rec.id] = int(ids.get(rec.id, 0)) + 1
		print("perf-views: buildings ", ids)
	for spec in String(Shot.arg("perf-views", "village@8.5")).split(",", false):
		var parts := spec.split(":")
		var vh := parts[0].split("@")
		var view := vh[0]
		var hour := float(vh[1]) if vh.size() > 1 else 8.5
		var q := int(parts[1]) if parts.size() > 1 else -1
		var frames := int(parts[2]) if parts.size() > 2 else int(Shot.arg("shot-frames", "18"))
		var tags: PackedStringArray = parts[3].split("+") if parts.size() > 3 else PackedStringArray()
		if q >= 0:
			GameSettings.set_quality(q)
			GameSettings.apply()
		var preset: Array = VIEWS.get(view, [42.0, -22.0])
		var focus: Vector3 = main.get("oasis_dir")
		_aim_r = 0.0
		var village: Node3D = main.get("village")
		var prop_rec := {}
		if view.begins_with("b-") and village:
			# M8: a close-up of a village building or prop by kit id (b-ID, or b-ID-N for its Nth copy), 10 m away.
			var want := view.substr(2)
			var nth := 0
			if want.get_slice("-", want.get_slice_count("-") - 1).is_valid_int():
				nth = int(want.get_slice("-", want.get_slice_count("-") - 1))
				want = want.substr(0, want.rfind("-"))
			for rec: Dictionary in village.get("buildings"):
				if rec.id == want:
					if nth == 0:
						focus = rec.dir
						break
					nth -= 1
			preset = [10.0, -16.0]
		elif view.begins_with("p-") and village:
			# premium props: p-ID or p-ID-N, the Nth copy of a kit piece nearest the plaza (batched props too), held in the middle of the picture.
			# Tags: altNN, tiltNN, headNN (heading, degrees: turn the camera round the prop), near.
			var want := view.substr(2)
			var nth := 0
			if want.get_slice("-", want.get_slice_count("-") - 1).is_valid_int():
				nth = int(want.get_slice("-", want.get_slice_count("-") - 1))
				want = want.substr(0, want.rfind("-"))
			var copies: Array = village.get("buildings").filter(func(r: Dictionary) -> bool: return r.id == want)
			copies.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return (a.local as Vector2).length() < (b.local as Vector2).length())
			print("perf-views: %d copies of %s" % [copies.size(), want])
			if not copies.is_empty():
				prop_rec = copies[mini(nth, copies.size() - 1)]
				focus = prop_rec.dir
			preset = [9.0, -12.0]
		elif view.begins_with("k-"):
			# premium stone and vegetation: k-ID or k-ID-N. Rocks: a close-up of the Nth scattered instance nearest to the oasis.
			# Plants: the Nth instance nearest to the village, planted or scattered, at the height the altNN and tiltNN tags give.
			var want := view.substr(2)
			var nth := 0
			if want.get_slice("-", want.get_slice_count("-") - 1).is_valid_int():
				nth = int(want.get_slice("-", want.get_slice_count("-") - 1))
				want = want.substr(0, want.rfind("-"))
			if want.begins_with("rock_"):
				focus = _kind_instance(want, nth, focus)
				preset = [13.0, -20.0]
				_aim_r = main.data.height_at(focus) + main.data.radius  # stone rollout: aim at the rock's own height (the centring below assumed 6 m above the sea)
			else:
				focus = _kind_dir(want, nth, focus)
		elif view.begins_with("stone-") and main.get("site"):
			# premium stone: a close-up of a stone of the ring by its index (SacredSite._stones order, the broken stone's top piece counts: 0, 5 fallen and 8 are site_stone_a).
			var st: Dictionary = main.get("site").get("_stones")[int(view.substr(6))]
			focus = (st.node as Node3D).global_position.normalized()
			preset = [11.0, -13.0]
		elif view in ["village", "village-far", "plaza"] and village:
			focus = (village.get("center") as Vector3).normalized()
		elif view == "site" and main.get("site"):
			focus = main.get("site_dir")
		elif view == "eye":
			focus = (main.get("heroine") as Node3D).global_position.normalized()
		elif view in ["ash-eye", "ash-close", "ash-low"]:
			focus = _ashiest(focus)
		elif view in ["shore", "shore-low"]:
			focus = _shore(focus)
		elif view.begins_with("beach"):
			focus = _beach(focus, int(view.trim_prefix("beach")) if view != "beach" else 0)
			preset = [11.0, -32.0]
		elif view == "cliff":
			focus = _steepest(focus)
		if "near" in tags:
			preset = [5.5, -24.0]
		if "hero" in tags:
			preset = [9.0, -38.0]  # premium stone: low, nearly level
		for s_t: String in tags:
			# premium vegetation: camera height (altNN) and tilt (tiltNN, degrees) for the k- views.
			if s_t.begins_with("alt"):
				preset = [float(s_t.substr(3)), preset[1]]
			elif s_t.begins_with("tilt"):
				preset = [preset[0], float(s_t.substr(4))]
		var heading := float(Shot.arg("heading", "25")) + (180.0 if "wide" in tags else 0.0)
		for s_h: String in tags:
			if s_h.begins_with("head"):  # stone rollout: walk round a rock (headNN, degrees)
				heading = float(s_h.substr(4))
		camera.look_from(focus, preset[0], deg_to_rad(heading), preset[1])
		camera.snap()
		if not prop_rec.is_empty():
			# premium props: move the camera until the prop's middle is in the middle of the picture.
			var want_p: Vector3 = prop_rec.pos
			want_p += want_p.normalized() * float(village.get("kit").info(prop_rec.id).get("height", 1.0)) * 0.45
			# frontNN: look at the prop's own front (the kit's -Z), NN degrees round it, whatever way it was placed.
			var d_f: Vector3 = prop_rec.dir
			var ahead: Vector3 = (prop_rec.basis as Basis) * Vector3(0, 0, 1)
			var aim_front := false
			for s_h: String in tags:
				if s_h.begins_with("front"):
					aim_front = true
					ahead = ahead.rotated(d_f, deg_to_rad(float(s_h.substr(5)) if s_h.length() > 5 else 0.0))
			for _it in 8:
				await get_tree().process_frame
				var hit_p := _screen_centre_at(camera, want_p.length())
				focus = (focus + want_p.normalized() - hit_p).normalized()
				if aim_front:
					var fwd := -camera.global_transform.basis.z
					heading -= rad_to_deg((fwd - d_f * fwd.dot(d_f)).signed_angle_to(ahead - d_f * ahead.dot(d_f), d_f))
				camera.look_from(focus, preset[0], deg_to_rad(heading), preset[1])
				camera.snap()
		if view.begins_with("k-"):
			# premium vegetation: move the camera until the plant is in the middle of the picture.
			var want_dir := focus
			for _it in 6:
				await get_tree().process_frame
				var hit := _screen_centre_dir(camera, main.data)
				focus = (focus + want_dir - hit).normalized()
				camera.look_from(focus, preset[0], deg_to_rad(heading), preset[1])
				camera.snap()
		sky.season = base_season
		for s: String in tags:
			match s:
				"winter":
					sky.season = 0.8
				"spring":
					sky.season = 0.05
				"autumn":
					sky.season = 0.55
		sky.set_local_hour(focus, hour)
		_rain = [{dir = focus, radius = 0.22, intensity = 0.8, flash = 0.0}] if "rain" in tags else []
		_no_aura = "noaura" in tags  # (Liora's ground glow off, to see what makes a light)
		if clean:
			main.get("caster").set("enabled", false)
			for n in get_tree().get_nodes_in_group(&"hud"):
				(n as CanvasItem).visible = false
		# premium vegetation, the wind test and the life cycle: tags nowind (no sway, no flutter, on everything that reads the wind), noflutter,
		# mvec (draw the motion vectors), growNN / witherNN (the kind in a k- view NN% through its growth or withering).
		_still_wind = "nowind" in tags
		_set_flutter(0.0 if _still_wind or "noflutter" in tags else -1.0)
		vp.debug_draw = Viewport.DEBUG_DRAW_MOTION_VECTORS if "mvec" in tags else Viewport.DEBUG_DRAW_DISABLED
		for s_g: String in tags:
			if view.begins_with("k-") and (s_g.begins_with("grow") or s_g.begins_with("wither")):
				_life_cycle(view.substr(2).get_slice("-", 0), s_g)
			# clearNN: Scatter.add_exclusion(), NN metres round the view's centre, as the village does: the plants go at once, near, far and shadow proxy alike.
			if s_g.begins_with("clear"):
				var scatter_c: Node = get_tree().root.find_child("Scatter", true, false)
				scatter_c.call("add_exclusion", focus, float(s_g.trim_prefix("clear")))
				scatter_c.call("flush_exclusions")
				_check_lod_buffers()
			# lifecycle: Scatter's real path: all life gone, withering, removal, life back, births. Stops with the new plants half grown.
			if s_g == "lifecycle":
				_lifecycle_check()
		var t0 := Time.get_ticks_msec()
		await _frames(frames)
		await RenderingServer.frame_post_draw
		if "lodcheck" in tags:
			_check_lod_buffers("after %d frames" % frames)  # (a clear reaches the buffers over the next frames)
		var tag :=("_" + "+".join(tags)) if not tags.is_empty() else ""
		for s_r: String in tags:
			# premium vegetation (decision 7, motion is judged in motion): recN = N consecutive frames in real time, as the game shows them, each with its time in ms; recNxK = every Kth frame (the slow sway). Pass --realtime.
			if s_r.begins_with("rec"):
				var seq: Array[Image] = []
				var stamps := PackedInt64Array()
				var rec_k := int(s_r.get_slice("x", 1)) if "x" in s_r else 1
				var rec_n := int(s_r.substr(3).get_slice("x", 0))
				var dolly := Vector2.ZERO  # dollyA_B: the camera's altitude goes from A to B over the sequence (the LOD hand-over, as a player zooms)
				for s_d: String in tags:
					if s_d.begins_with("dolly"):
						dolly = Vector2(float(s_d.substr(5).get_slice("_", 0)), float(s_d.substr(5).get_slice("_", 1)))
				for _f in rec_n:
					for _k in rec_k:
						if dolly != Vector2.ZERO:
							camera.look_from(focus, lerpf(dolly.x, dolly.y, float(_f) / maxf(rec_n - 1.0, 1.0)), deg_to_rad(heading), preset[1])
							camera.snap()
						await RenderingServer.frame_post_draw
					seq.append(vp.get_texture().get_image())
					stamps.append(Time.get_ticks_msec())
				for i_f in seq.size():
					seq[i_f].convert(Image.FORMAT_RGB8)
					seq[i_f].save_jpg(out.path_join("%s_%s_%s%s_f%02d.jpg" % [prefix, view, String.num(hour, 1), tag, i_f]), 0.92)
				print("perf-views: rec frames at ms ", stamps)
		var path := out.path_join("%s_%s_%s_q%d%s.%s" % [prefix, view, String.num(hour, 1), q, tag, "jpg" if clean else "png"])
		var img := vp.get_texture().get_image()
		if clean:
			img.convert(Image.FORMAT_RGB8)
			img.save_jpg(path, 0.95)
		else:
			img.save_png(path)
		print("perf-views: saved %s (%d frames, %.1f s) storms %s" % [path, frames, (Time.get_ticks_msec() - t0) / 1000.0, str(atmo.natural_storms)])
		# premium buildings: seqN saves N more frames in a row (motion: wind, a far mesh's switch); flyM moves the camera M metres of height per frame while it does.
		for s_q: String in tags:
			if s_q.begins_with("seq"):
				var fly := 0.0
				for s_f: String in tags:
					if s_f.begins_with("fly"):
						fly = float(s_f.substr(3))
				for f_i in int(s_q.substr(3)):
					if fly != 0.0:
						camera.look_from(focus, preset[0] + fly * (f_i + 1), deg_to_rad(heading), preset[1])
						camera.snap()
					await RenderingServer.frame_post_draw
					var img_q := vp.get_texture().get_image()
					img_q.convert(Image.FORMAT_RGB8)
					img_q.save_jpg(path.get_basename() + "_f%02d.jpg" % f_i, 0.9)
		# premium vegetation: what a frame draws (all passes, shadows included).
		print("perf-views: %s: %d draw calls, %d primitives, %d objects in the frame" % [view, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)])
	# Exit hard, like Shot: a clean quit of the planet on lavapipe can hold the heavy-job lock for minutes.
	OS.kill(OS.get_process_id())


## premium stone: the direction of the Nth instance of a scattered kind nearest to `from`.
func _kind_instance(id: String, nth: int, from: Vector3) -> Vector3:
	var sc: Node = main.get("_scatter")
	var pts: Array = []
	var tiles: Dictionary = sc.get("_tiles")
	for key in tiles:
		for slot in tiles[key].slots:
			if slot == null or slot.kind.id != id:
				continue
			for ch in slot.chunks:
				if ch == null or ch.mmi == null:
					continue
				var mm: MultiMesh = ch.mmi.multimesh
				var n: int = mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count
				for i in n:
					pts.append((ch.mmi.global_transform * mm.get_instance_transform(i)).origin.normalized())
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.dot(from) > b.dot(from))
	print("perf-views: %d instances of %s" % [pts.size(), id])
	return pts[mini(nth, pts.size() - 1)] if not pts.is_empty() else from


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## premium vegetation: a chunk's near, far and shadow MultiMeshes must hold the same plants, with the same life data. Prints how many disagree, and the totals.
func _check_lod_buffers(label := "") -> Dictionary:
	var chunks := {}
	for mmi: Node in get_tree().root.find_children("*", "MultiMeshInstance3D", true, false):
		var n := String(mmi.name)
		var stem := n.trim_suffix("_far").trim_suffix("_shadow")
		var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
		if mm and ["bloom_oak_", "bloom_bush_round_", "bloom_bush_wide_", "bloom_beech_"].any(func(k: String) -> bool: return n.begins_with(k)) and not n.begins_with("bloom_oak_giant"):
			if not chunks.has(stem):
				chunks[stem] = []
			chunks[stem].append(mm)
	var bad := 0
	var total := {plants = 0, withering = 0, growing = 0}
	var now: float = get_tree().root.find_child("Scatter", true, false).get("time")
	for stem: String in chunks:
		var first: MultiMesh = chunks[stem][0]
		var count := first.visible_instance_count if first.visible_instance_count >= 0 else first.instance_count
		for mm: MultiMesh in chunks[stem]:
			var c := mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count
			if c != count:
				bad += 1
				continue
			for i in c:
				if mm.get_instance_custom_data(i) != first.get_instance_custom_data(i):
					bad += 1
					break
		total.plants += count
		for i in count:
			var d := first.get_instance_custom_data(i)
			if d.a > 0.0:
				total.withering += 1
			elif d.b > 0.0 and now < d.b + floorf(maxf(d.r, 0.0)):
				total.growing += 1
	print("perf-views: LOD buffers %s: %d chunks, %d disagree, %d plants, %d withering, %d growing" % [label, chunks.size(), bad, total.plants, total.withering, total.growing])
	return total


func _lifecycle_check() -> void:
	var scatter: Node = get_tree().root.find_child("Scatter", true, false)
	var data: Object = scatter.get("data")
	var surface: Array = data.get("_surface")
	var saved := surface.duplicate()
	var tiles: Array = (scatter.get("_tiles") as Dictionary).keys()
	scatter.set("clock_running", false)
	var step := func(seconds: float) -> void:
		scatter.set("time", float(scatter.get("time")) + seconds)
		scatter.call("update", INF)
	_check_lod_buffers("start")
	for f in 6:
		var b: PackedByteArray = (saved[f] as PackedByteArray).duplicate()
		for i in range(1, b.size(), 4):
			b[i] = 0
		surface[f] = b
	scatter.call("refresh_regions", tiles, true)
	step.call(0.0)
	_check_lod_buffers("life gone")
	for j in 6:
		step.call(6.0)
	_check_lod_buffers("withered")
	for f in 6:
		surface[f] = saved[f]
	scatter.call("refresh_regions", tiles, true)
	for j in 6:
		step.call(6.0)
	_check_lod_buffers("life back")
	for j in 6:
		step.call(4.0)
	_check_lod_buffers("regrowing")


## premium vegetation: flutter off on every foliage material in the world (v < 0: back to what they had).
func _set_flutter(v: float) -> void:
	for mmi: Node in get_tree().root.find_children("*", "MultiMeshInstance3D", true, false):
		var mesh: Mesh = (mmi as MultiMeshInstance3D).multimesh.mesh if (mmi as MultiMeshInstance3D).multimesh else null
		if mesh == null:
			continue
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s) as ShaderMaterial
			if mat == null or mat.get_shader_parameter(&"flutter") == null:
				continue
			if not _flutter_saved.has(mat):
				_flutter_saved[mat] = mat.get_shader_parameter(&"flutter")
			mat.set_shader_parameter(&"flutter", _flutter_saved[mat] if v < 0.0 else v)


## premium vegetation: every instance of a kind `tag` through its life: "grow40" = 40% grown, "wither50" = half withered.
func _life_cycle(kind: String, tag: String) -> void:
	var scatter: Node = get_tree().root.find_child("Scatter", true, false)
	var now: float = scatter.get("time")
	var growing := tag.begins_with("grow")
	var frac := float(tag.trim_prefix("grow").trim_prefix("wither")) * 0.01
	for mmi: Node in get_tree().root.find_children("*", "MultiMeshInstance3D", true, false):
		var n := String(mmi.name)
		if not (n.begins_with("Garden_" + kind) or n.begins_with(kind + "_")):
			continue
		var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
		for i in mm.instance_count:
			var c := mm.get_instance_custom_data(i)
			var seed_f := fposmod(c.r, 1.0)
			if growing:
				mm.set_instance_custom_data(i, Color(20.0 + seed_f, 0.0, now - frac * 20.0, 0.0))
			else:
				mm.set_instance_custom_data(i, Color(c.r, 0.0, 0.0, now - frac * 8.0))
	scatter.set("clock_running", false)


## premium vegetation: the direction of the ground point in the middle of the picture.
## premium props: where the picture's centre ray meets the sphere of radius r.
func _screen_centre_at(cam: Camera3D, r: float) -> Vector3:
	var o := cam.global_position
	var d := -cam.global_transform.basis.z
	var b := o.dot(d)
	var disc := b * b - (o.dot(o) - r * r)
	if disc <= 0.0:
		return o.normalized()
	return (o + d * (-b - sqrt(disc))).normalized()


func _screen_centre_dir(cam: Camera3D, data: PlanetData) -> Vector3:
	var o := cam.global_position
	var d := -cam.global_transform.basis.z
	var r := _aim_r if _aim_r > 0.0 else data.radius + 6.0
	var b := o.dot(d)
	var c := o.dot(o) - r * r
	var disc := b * b - c
	if disc <= 0.0:
		return o.normalized()
	return (o + d * (-b - sqrt(disc))).normalized()


## premium vegetation: the direction of the Nth plant of a kind: first the garden's MultiMeshes (Garden_KIND), then Scatter's (KIND_...).
func _kind_dir(kind: String, nth: int, fallback: Vector3) -> Vector3:
	var found: Array[Vector3] = []
	var c: Vector3 = fallback
	var village: Node3D = main.get("village")
	if village:
		c = (village.get("center") as Vector3).normalized()
	for mmi: Node in get_tree().root.find_children("*", "MultiMeshInstance3D", true, false):
		var n := String(mmi.name)
		if n != "Garden_" + kind and not (n.begins_with(kind + "_") and not n.ends_with("_far") and not n.ends_with("_shadow")):
			continue
		var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
		for i in mm.instance_count:
			if mm.get_instance_transform(i).basis.get_scale().y < 0.01:
				continue  # (cleared by Village._clear_garden)
			found.append(((mmi as MultiMeshInstance3D).global_transform * mm.get_instance_transform(i).origin).normalized())
	found.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.dot(c) > b.dot(c))
	print("perf-views: %d of %s, nearest %s" % [found.size(), kind, str(found.slice(0, 6))])
	return found[mini(nth, found.size() - 1)] if not found.is_empty() else fallback


## Open ash on gentle ground, away from the village (as in perf_matrix.gd).
func _ashiest(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := -INF
	for i in 400:
		var a := i * 2.399963
		var r: float = (70.0 + 130.0 * sqrt(float(i) / 400.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		var su := data.surface_at(d)
		var flat := absf(data.height_at((d + t * 2.0 / data.radius).normalized()) - h)
		var s := su.r * 2.0 + su.a * 2.0 - su.g * 3.0 - flat
		if s > best_s and h > 3.0:
			best_s = s
			best = d
	return best


## A beach near the village.
func _shore(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := INF
	for i in 400:
		var a := i * 2.399963
		var r: float = (40.0 + 90.0 * sqrt(float(i) / 400.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var s := absf(data.height_at(d) - 0.6) + r
		if s < best_s:
			best_s = s
			best = d
	return best


## M8 world: a flat beach, the Nth best (`beach`, `beach1`, ...), on the waterline: the swash and foam up close.
func _beach(c: Vector3, nth: int) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var found: Array = []
	for i in 2600:
		var a := i * 2.399963
		var r: float = (20.0 + 520.0 * sqrt(float(i) / 2600.0)) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var h := data.height_at(d)
		if absf(h - 0.35) > 0.35:
			continue
		var g := 0.0
		for o: Vector3 in [t, -t, b, -b]:
			g = maxf(g, absf(data.height_at((d + o * 6.0 / data.radius).normalized()) - h))
		found.append([g, d])
	found.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var keep: Array[Vector3] = []
	for f: Array in found:
		var far := true
		for k in keep:
			far = far and k.angle_to(f[1]) > 40.0 / data.radius
		if far:
			keep.append(f[1])
		if keep.size() > nth:
			return keep[nth]
	return keep[-1] if not keep.is_empty() else c


## The steepest ground within about 150 m.
func _steepest(c: Vector3) -> Vector3:
	var data: PlanetData = main.data
	var t := c.cross(Vector3.UP).normalized()
	var b := c.cross(t)
	var best := c
	var best_s := -1.0
	for i in 500:
		var a := i * 2.399963
		var r: float = 150.0 * sqrt(float(i) / 500.0) / data.radius
		var d := (c + (t * cos(a) + b * sin(a)) * r).normalized()
		var dd := (d + t * 3.0 / data.radius).normalized()
		var ee := (d + b * 3.0 / data.radius).normalized()
		var s := absf(data.height_at(dd) - data.height_at(d)) + absf(data.height_at(ee) - data.height_at(d))
		if s > best_s and data.height_at(d) > 2.0:
			best_s = s
			best = d
	return best

